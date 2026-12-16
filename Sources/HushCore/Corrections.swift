import Foundation

/// "At five, no wait, six": the AI works out what that replaces, and these rules check its answer.
extension TextCleanup {
    private static let markers = [
        "no wait", "wait no", "scratch that", "actually no", "no sorry", "sorry i meant", "or rather",
    ].map(\.words)
    /// These are ordinary words too, as in "make that button bigger", so they only count after a pause.
    private static let markersAfterPause = ["i mean", "make that", "correction"].map(\.words)

    /// How many words before "no wait" the speaker could be taking back.
    private static let correctionReach = 8

    public static func hasCorrection(_ text: String) -> Bool { !corrections(in: Token.all(in: text)).isEmpty }

    /// Where the speaker says "no wait", "scratch that" and so on. At the very end, it corrects nothing.
    private static func corrections(in tokens: [Token]) -> [Range<Int>] {
        let words = tokens.map(\.word)
        return tokens.indices.compactMap { i in
            let isPaused = i > 0 && (tokens[i].commaBefore || tokens[i].startsSentence)
            let possible = isPaused ? markers + markersAfterPause : markers
            guard let marker = possible.first(where: { words.has($0, at: i) }), i + marker.count < words.count else {
                return nil
            }
            return i..<i + marker.count
        }
    }

    /// Turns the AI's answer into text that's safe to type, or nil if it can't be trusted at all.
    public static func vetted(original: String, ai: String) -> String? {
        let text = restoreDroppedWords(original: original, cleaned: ai)
        let before = original.words, after = text.words
        guard !after.isEmpty else { return nil }

        // No new words. This catches answers, rewrites and made-up text.
        var available = before.reduce(into: [:]) { $0[$1, default: 0] += 1 }
        for word in after {
            guard let count = available[word], count > 0 else { return nil }
            available[word] = count - 1
        }
        // The words right after "no wait" are the correction, so they must survive.
        // This is what stops "it's done, no wait, almost done" from turning into "it's done".
        // If the AI lost them, it misread the correction, and putting words back can't fix that.
        let kept = Set(ai.words), tokens = Token.all(in: original)
        for marker in corrections(in: tokens) {
            let correction = tokens[marker.upperBound...].prefix(2).filter { !subjects.contains($0.word) }
            guard correction.allSatisfy({ kept.contains($0.word) }) else { return nil }
        }
        return text
    }

    /// The AI may only remove a correction and the words just before it. Every other word it removed goes back
    /// where it was, so it can't quietly drop what you said. Its punctuation is kept.
    static func restoreDroppedWords(original: String, cleaned: String) -> String {
        let before = Token.all(in: original), after = Token.all(in: cleaned)
        guard !after.isEmpty else { return cleaned }
        let match = before.map(\.word).alignment(with: after.map(\.word))
        var removable = IndexSet()
        for marker in corrections(in: before) {
            removable.insert(integersIn: max(0, marker.lowerBound - correctionReach)..<marker.upperBound)
            // "The meeting is at ten. Scratch that, it's at eleven" can become "The meeting is at eleven".
            if subjects.contains(before[marker.upperBound].word) { removable.insert(marker.upperBound) }
        }
        let dropped = IndexSet(before.indices.filter { match[$0] == nil }).subtracting(removable)

        /// What came between this word and the next one when it was spoken.
        func gap(after i: Int) -> Substring {
            original[before[i].range.upperBound..<before[i + 1].range.lowerBound]
        }

        var result = cleaned
        // Backwards, so earlier positions in `result` stay valid.
        for run in dropped.rangeView.reversed() {
            let first = run.lowerBound, last = run.upperBound - 1
            let phrase = original[before[first].range.lowerBound..<before[last].range.upperBound]
            let left = before[..<first].indices.last { match[$0] != nil }
            let right = before[run.upperBound...].indices.first { match[$0] != nil }

            // Join the phrase to whichever neighbour it was closer to when it was spoken.
            let pausedBefore = first > 0 && gap(after: first - 1).contains { ",.!?".contains($0) }
            if let left, right == nil || !pausedBefore {
                // Keep the original comma, as in "today, not tomorrow".
                let space = left == first - 1 ? gap(after: left) : pausedBefore ? ", " : " "
                result.insert(contentsOf: space + phrase, at: after[match[left]!].range.upperBound)
            } else if let right {
                let space = right == last + 1 ? gap(after: last) : " "
                // The AI may have capitalized the next word because it thought a sentence started there.
                let next = original[before[right].range]
                result.replaceSubrange(after[match[right]!].range, with: phrase + space + next)
            }
        }
        return capitalizeSentences(result)
    }
}
