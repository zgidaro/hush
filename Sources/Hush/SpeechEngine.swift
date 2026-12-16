import CWhisper
import Foundation
import HushCore

/// A speech-to-text model. To add another one (Apple's, say), write a type that conforms to this
/// and add it to `SpeechModel`. Nothing else in the app knows which model is running.
protocol SpeechEngine: Sendable {
    /// Loads the model. Called when recording starts, so it's ready by the time you stop talking.
    func prepare() async throws
    /// `samples` is 16 kHz mono audio. `vocabulary` is names and terms to listen for, if the model can use them.
    func transcribe(_ samples: [Float], vocabulary: [String]) async throws -> String
    /// Frees the model's memory.
    func unload() async
}

enum SpeechModel: String, CaseIterable, Identifiable {
    case parakeet, whisper
    var id: Self { self }
    var name: String {
        switch self {
        case .parakeet: "Parakeet (faster, more accurate)"
        case .whisper: "Whisper"
        }
    }
    func makeEngine() -> SpeechEngine {
        switch self {
        case .parakeet: ParakeetEngine()
        case .whisper: WhisperEngine()
        }
    }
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

/// NVIDIA's Parakeet TDT 0.6B v3. It takes no word list, so `Vocabulary` fixes names afterwards.
final class ParakeetEngine: SpeechEngine, @unchecked Sendable {
    // Every use of `context` happens on this queue.
    private let queue = ModelQueue("hush.parakeet")
    private var context: OpaquePointer?

    func prepare() async throws { try await queue.run { try self.load() } }

    func unload() async {
        try? await queue.run {
            if let c = self.context { parakeet_free(c) }
            self.context = nil
        }
    }

    func transcribe(_ samples: [Float], vocabulary: [String]) async throws -> String {
        try await queue.run {
            try self.load()
            return try AudioSplitter.split(samples).map(self.run).joined(separator: " ")
        }
    }

    private func load() throws {
        guard context == nil else { return }
        guard let path = Bundle.main.path(forResource: "ggml-parakeet-tdt-0.6b-v3-q8_0", ofType: "bin") else { throw SpeechError.modelMissing }
        parakeet_log_set({ _, _, _ in }, nil)
        context = parakeet_init_from_file_with_params(path, parakeet_context_default_params())
        if context == nil { throw SpeechError.modelFailed }
    }

    private func run(_ samples: ArraySlice<Float>) throws -> String {
        // Pad very short clips with silence.
        var audio = Array(samples)
        if audio.count < 17_600 { audio += [Float](repeating: 0, count: 17_600 - audio.count) }
        var p = parakeet_full_default_params(PARAKEET_SAMPLING_GREEDY)
        p.n_threads = modelThreads
        p.no_context = true
        guard parakeet_full(context, p, audio, Int32(audio.count)) == 0 else { throw SpeechError.modelFailed }
        return (0..<parakeet_full_n_segments(context)).compactMap { parakeet_full_get_segment_text(context, $0).map { String(cString: $0) } }.joined()
    }
}

/// OpenAI's Whisper large-v3-turbo.
final class WhisperEngine: SpeechEngine, @unchecked Sendable {
    // Every use of `context` happens on this queue.
    private let queue = ModelQueue("hush.whisper")
    private var context: OpaquePointer?

    func prepare() async throws { try await queue.run { try self.load() } }

    func unload() async {
        try? await queue.run {
            if let c = self.context { whisper_free(c) }
            self.context = nil
        }
    }

    func transcribe(_ samples: [Float], vocabulary: [String]) async throws -> String {
        try await queue.run {
            try self.load()
            return try self.run(samples, vocabulary: vocabulary)
        }
    }

    private func load() throws {
        guard context == nil else { return }
        guard let path = Bundle.main.path(forResource: "ggml-large-v3-turbo-q5_0", ofType: "bin") else { throw SpeechError.modelMissing }
        whisper_log_set({ _, _, _ in }, nil)
        var params = whisper_context_default_params()
        params.use_gpu = true
        params.flash_attn = true
        context = whisper_init_from_file_with_params(path, params)
        if context == nil { throw SpeechError.modelFailed }
    }

    private func run(_ samples: [Float], vocabulary: [String]) throws -> String {
        // Whisper needs at least one second of audio, so pad short clips with silence.
        var audio = samples
        if audio.count < 17_600 { audio += [Float](repeating: 0, count: 17_600 - audio.count) }

        var p = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        p.n_threads = modelThreads
        p.no_timestamps = true
        p.no_context = true
        p.suppress_nst = true
        p.print_progress = false
        p.print_realtime = false
        p.print_timestamps = false
        p.print_special = false

        let prompt = vocabulary.isEmpty ? "" : "Glossary: " + vocabulary.joined(separator: ", ") + "."
        let status = "en".withCString { lang in
            prompt.withCString { prompt -> Int32 in
                p.language = lang
                p.initial_prompt = prompt
                p.carry_initial_prompt = true
                return whisper_full(context, p, audio, Int32(audio.count))
            }
        }
        guard status == 0 else { throw SpeechError.modelFailed }

        return (0..<whisper_full_n_segments(context)).compactMap { i -> String? in
            // Whisper invents phrases like "Thank you." when nobody is speaking.
            guard whisper_full_get_segment_no_speech_prob(context, i) < 0.8 else { return nil }
            return whisper_full_get_segment_text(context, i).map { String(cString: $0) }
        }.joined()
    }
}

private let modelThreads = Int32(max(2, min(6, ProcessInfo.processInfo.activeProcessorCount - 2)))

/// Runs slow model work off the main thread, one job at a time.
private struct ModelQueue {
    private let queue: DispatchQueue
    init(_ label: String) { queue = DispatchQueue(label: label, qos: .userInitiated) }

    func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { c in queue.async { c.resume(with: Result(catching: work)) } }
    }
}
