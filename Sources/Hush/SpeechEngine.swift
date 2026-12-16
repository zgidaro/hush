import CParakeet
import Foundation
import HushCore

/// A speech-to-text model. To use another one (Apple's, say), write a type that conforms to this
/// and create it in `Transcriber`. Nothing else in the app knows which model is running.
protocol SpeechEngine: Sendable {
    /// Loads the model. Called when recording starts, so it's ready by the time you stop talking.
    func prepare() async throws
    /// `samples` is 16 kHz mono audio.
    func transcribe(_ samples: [Float]) async throws -> String
    /// The same, with the time of each word. Meetings need it to put both sides in order.
    func words(_ samples: [Float]) async throws -> [HeardWord]
    /// Frees the model's memory.
    func unload() async
}

enum SpeechError: LocalizedError {
    case modelMissing, modelFailed
    var errorDescription: String? {
        switch self {
        case .modelMissing: "The speech model is missing from the app"
        case .modelFailed: "The speech model couldn't process that"
        }
    }
}

/// Parakeet Ultra: NVIDIA's Parakeet TDT 0.6B v3 with more training by Moondream. It takes no word list, so
/// `Vocabulary` fixes names afterwards.
final class ParakeetEngine: SpeechEngine, @unchecked Sendable {
    // Every use of `context` happens on this queue.
    private let queue = DispatchQueue(label: "hush.parakeet", qos: .userInitiated)
    private var context: OpaquePointer?

    func prepare() async throws { try await onQueue { try self.load() } }

    func unload() async {
        try? await onQueue {
            if let c = self.context { parakeet_free(c) }
            self.context = nil
        }
    }

    func transcribe(_ samples: [Float]) async throws -> String {
        try await onQueue {
            try self.load()
            return try AudioSplitter.split(samples).map { try self.run($0).text }.joined(separator: " ")
        }
    }

    func words(_ samples: [Float]) async throws -> [HeardWord] {
        try await onQueue {
            try self.load()
            return try AudioSplitter.split(samples).flatMap { part in
                let offset = Double(part.startIndex) / Recorder.sampleRate
                return try self.run(part).words.map {
                    HeardWord($0.text, start: $0.start + offset, end: $0.end + offset)
                }
            }
        }
    }

    private func onQueue<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { c in queue.async { c.resume(with: Result(catching: work)) } }
    }

    private func load() throws {
        guard context == nil else { return }
        guard let path = Bundle.main.path(forResource: "ggml-parakeet-ultra-q8_0", ofType: "bin") else {
            throw SpeechError.modelMissing
        }
        parakeet_log_set({ _, _, _ in }, nil)
        context = parakeet_init_from_file_with_params(path, parakeet_context_default_params())
        if context == nil { throw SpeechError.modelFailed }
    }

    private func run(_ samples: ArraySlice<Float>) throws -> (text: String, words: [HeardWord]) {
        // Pad very short clips with silence.
        var audio = Array(samples)
        if audio.count < 17_600 { audio += [Float](repeating: 0, count: 17_600 - audio.count) }
        var p = parakeet_full_default_params(PARAKEET_SAMPLING_GREEDY)
        p.n_threads = Int32(max(2, min(6, ProcessInfo.processInfo.activeProcessorCount - 2)))
        p.no_context = true
        guard parakeet_full(context, p, audio, Int32(audio.count)) == 0 else { throw SpeechError.modelFailed }
        let segments = 0..<parakeet_full_n_segments(context)
        let text = segments.compactMap { parakeet_full_get_segment_text(context, $0).map { String(cString: $0) } }
        return (text.joined(), segments.flatMap(words))
    }

    /// The model hears pieces of words. A new word starts with a "▁".
    private func words(inSegment segment: Int32) -> [HeardWord] {
        (0..<parakeet_full_n_tokens(context, segment)).reduce(into: []) { words, i in
            guard let raw = parakeet_full_get_token_text(context, segment, i) else { return }
            let piece = String(cString: raw)
            if piece.hasPrefix("<") { return }  // A control token, like <unk>.
            let token = parakeet_full_get_token_data(context, segment, i)
            // In hundredths of a second.
            let start = Double(token.t0) / 100, end = Double(token.t1) / 100
            if piece.hasPrefix("▁") || words.isEmpty {
                words.append(HeardWord(piece.replacingOccurrences(of: "▁", with: ""), start: start, end: end))
            } else {
                words[words.count - 1].text += piece
                words[words.count - 1].end = max(end, words[words.count - 1].end)
            }
        }
    }
}
