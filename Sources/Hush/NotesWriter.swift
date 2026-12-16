import CLlama
import Foundation
import HushCore

/// A language model that writes meeting notes. To use another one, write a type that conforms to this and create it
/// in `Meetings`.
protocol NotesWriter: Sendable {
    /// `onText` gets everything written so far, again and again, until it's done.
    func write(
        instructions: String, prompt: String, onText: @escaping @Sendable (String) -> Void
    ) async throws -> String
}

enum NotesError: LocalizedError {
    case modelMissing, modelFailed, tooLong
    var errorDescription: String? {
        switch self {
        case .modelMissing: "The notes model is missing from the app"
        case .modelFailed: "The notes model ran into a problem"
        case .tooLong: "This meeting is too long for the notes model"
        }
    }
}

/// Google's Gemma 4 E4B, run by llama.cpp on the GPU. It reads the whole meeting at once. It takes about 6 GB of
/// memory, so it's loaded for one set of notes and then freed.
final class GemmaWriter: NotesWriter, @unchecked Sendable {
    private static let longestAnswer = 2_000
    private static let mostTokens = 100_000
    /// Small enough that quitting doesn't have to wait long.
    private static let batch = 512

    private let queue = DispatchQueue(label: "hush.notes", qos: .userInitiated)

    func write(
        instructions: String, prompt: String, onText: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        let isCancelled = Flag()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                queue.async {
                    c.resume(
                        with: Result { try Self.run(instructions, prompt, isCancelled: isCancelled, onText: onText) })
                }
            }
        } onCancel: {
            isCancelled.set()
        }
    }

    private static func run(
        _ instructions: String, _ prompt: String, isCancelled: Flag, onText: (String) -> Void
    ) throws -> String {
        if isCancelled.isSet { throw CancellationError() }
        guard let path = Bundle.main.path(forResource: "gemma-4-E4B_q4_0-it", ofType: "gguf") else {
            throw NotesError.modelMissing
        }
        llama_log_set({ _, _, _ in }, nil)
        guard let model = llama_model_load_from_file(path, llama_model_default_params()) else {
            throw NotesError.modelFailed
        }
        defer { llama_model_free(model) }
        let vocab = llama_model_get_vocab(model)

        // The model's own chat layout.
        var tokens = [llama_vocab_bos(vocab)] + tokenize("<|turn>system\n", vocab, isLayout: true)
        tokens += tokenize(instructions, vocab)
        tokens += tokenize("<turn|>\n<|turn>user\n", vocab, isLayout: true) + tokenize(prompt, vocab)
        tokens += tokenize("<turn|>\n<|turn>model\n", vocab, isLayout: true)
        guard tokens.count <= mostTokens else { throw NotesError.tooLong }

        var settings = llama_context_default_params()
        settings.n_ctx = UInt32(tokens.count + longestAnswer)
        settings.n_batch = UInt32(batch)
        guard let context = llama_init_from_model(model, settings) else { throw NotesError.modelFailed }
        defer { llama_free(context) }
        // Always the likeliest word: notes should be accurate, not creative.
        guard let sampler = llama_sampler_init_greedy() else { throw NotesError.modelFailed }
        defer { llama_sampler_free(sampler) }

        func read(_ tokens: [llama_token]) throws {
            if isCancelled.isSet { throw CancellationError() }
            var tokens = tokens
            let result = tokens.withUnsafeMutableBufferPointer {
                llama_decode(context, llama_batch_get_one($0.baseAddress, Int32($0.count)))
            }
            guard result == 0 else { throw NotesError.modelFailed }
        }

        for start in stride(from: 0, to: tokens.count, by: batch) {
            try read(Array(tokens[start..<min(start + batch, tokens.count)]))
        }
        // A letter or emoji can be split over several tokens, so collect bytes, not text.
        var bytes: [UInt8] = []
        for _ in 0..<longestAnswer {
            let token = llama_sampler_sample(sampler, context, -1)
            if llama_vocab_is_eog(vocab, token) { break }
            var piece = [CChar](repeating: 0, count: 256)
            let length = llama_token_to_piece(vocab, token, &piece, Int32(piece.count), 0, false)
            bytes += piece.prefix(Int(max(0, length))).map { UInt8(bitPattern: $0) }
            onText(String(decoding: bytes, as: UTF8.self))
            try read([token])
        }
        let answer = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty else { throw NotesError.modelFailed }
        return answer
    }

    /// Only the layout may contain the model's control words. In a transcript they're ordinary text.
    private static func tokenize(_ text: String, _ vocab: OpaquePointer?, isLayout: Bool = false) -> [llama_token] {
        let length = Int32(text.utf8.count)
        var tokens = [llama_token](repeating: 0, count: Int(length) + 8)
        let count = llama_tokenize(vocab, text, length, &tokens, Int32(tokens.count), false, isLayout)
        return Array(tokens.prefix(Int(max(0, count))))
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}
