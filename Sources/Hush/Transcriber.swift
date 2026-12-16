import AppKit
import HushCore

/// Turns a recording into finished text: hear it, fix the spelling of your custom words, clean it up.
@MainActor
final class Transcriber {
    private let engine: SpeechEngine = ParakeetEngine()
    private let cleaner = Cleaner()

    /// Loads both models. Called when you start talking, so they're ready when you stop.
    func prepare(useAI: Bool) async throws {
        if useAI { cleaner.prepare() }
        try await engine.prepare()
    }

    /// Exactly what was said, filler included.
    func hear(_ samples: [Float]) async throws -> String {
        TextCleanup.normalize(try await engine.transcribe(samples))
    }

    /// What one side of a meeting said, starting `offset` seconds into it.
    func lines(
        _ speaker: Meeting.Speaker, _ samples: [Float], offset: Double, customWords: [String]
    ) async throws -> [Meeting.Line] {
        let words = try await engine.words(samples).map {
            HeardWord($0.text, start: $0.start + offset, end: $0.end + offset)
        }
        return Meeting.lines(speaker, from: words).compactMap { line in
            var line = line
            let spelled = Vocabulary.apply(
                customWords, to: TextCleanup.normalize(line.text), isRealWord: Self.isRealWord)
            line.text = TextCleanup.removeFillers(spelled)
            return line.text.contains { $0.isLetter || $0.isNumber } ? line : nil
        }
    }

    func finish(_ heard: String, customWords: [String], useAI: Bool, automaticLayout: Bool) async -> String {
        let spelled = Vocabulary.apply(customWords, to: heard, isRealWord: Self.isRealWord)
        return await cleaner.clean(spelled, useAI: useAI, automaticLayout: automaticLayout)
    }

    /// Gives the speech model's memory back.
    func unload() async { await engine.unload() }

    private static func isRealWord(_ word: String) -> Bool {
        NSSpellChecker.shared.checkSpelling(
            of: word, startingAt: 0, language: "en", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil
        ).location == NSNotFound
    }
}
