import CParakeet
import Foundation
import HushCore

/// A speech-to-text model. To use another one (Apple's, say), write a type that conforms to this
/// and create it in `Controller` and `SelfCheck`. Nothing else in the app knows which model is running.
protocol SpeechEngine: Sendable {
    /// Loads the model. Called when recording starts, so it's ready by the time you stop talking.
    func prepare() async throws
    /// `samples` is 16 kHz mono audio.
    func transcribe(_ samples: [Float]) async throws -> String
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

/// Parakeet Ultra: NVIDIA's Parakeet TDT 0.6B v3 with more training by Moondream. It takes no word list, so `Vocabulary` fixes names afterwards.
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

    func transcribe(_ samples: [Float]) async throws -> String {
        try await queue.run {
            try self.load()
            return try AudioSplitter.split(samples).map(self.run).joined(separator: " ")
        }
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

    private func run(_ samples: ArraySlice<Float>) throws -> String {
        // Pad very short clips with silence.
        var audio = Array(samples)
        if audio.count < 17_600 { audio += [Float](repeating: 0, count: 17_600 - audio.count) }
        var p = parakeet_full_default_params(PARAKEET_SAMPLING_GREEDY)
        p.n_threads = modelThreads
        p.no_context = true
        guard parakeet_full(context, p, audio, Int32(audio.count)) == 0 else { throw SpeechError.modelFailed }
        return (0..<parakeet_full_n_segments(context)).compactMap {
            parakeet_full_get_segment_text(context, $0).map { String(cString: $0) }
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
