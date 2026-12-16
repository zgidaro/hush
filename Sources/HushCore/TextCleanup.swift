import Foundation

/// Rule-based cleanup, plus the safety check that decides whether the AI's version can be trusted.
public enum TextCleanup {
    static let fillers: Set<String> = [
        "um", "umm", "ummm", "uh", "uhh", "uhm", "er", "erm", "ah", "ahh", "hmm", "mm", "mhm",
    ]
    private static let correctionMarkers = [
        "no wait", "wait no", "scratch that", "i mean", "actually no", "no sorry", "sorry i meant", "or rather",
        "make that", "correction",
    ].map(\.words)

    /// "Can you make the, can you make the header smaller?"
    static let longestStutter = 6

    // MARK: Model output

    /// Speech models can mark sounds as "[BLANK_AUDIO]" or "(music)". Line breaks become spaces, because typing
    /// one could send a half-finished chat message or run a terminal command.
    public static func normalize(_ raw: String) -> String {
        let sounds = "music|silence|applause|laughter|laughs|coughs?|sighs?|clears throat|inaudible|blank[_ ]audio"
        let noise = #"\[[^\]]*\]|\((?i:"# + sounds + #")[^)]*\)|[♪♫]"#
        let invisible = CharacterSet.controlCharacters.union(.newlines)
        let text = raw.replacing(noise, with: " ").unicodeScalars.map { invisible.contains($0) ? " " : Character($0) }
        return String(text).collapsingSpaces
    }

    // MARK: Rules

    public static func removeFillers(_ text: String) -> String {
        let filler = "(?i:" + fillers.sorted { $0.count > $1.count }.joined(separator: "|") + ")"
        let text = removeHedges(text)
            // A filler that is its own sentence: "Hey. Um. Also" becomes "Hey. Also".
            .replacing("(^|[.!?…]\\s+)\(filler)[.!?…]+(?=\\s|$)", with: "$1")
            // A filler in the middle: "should, uh, move" becomes "should move".
            .replacing(",?\\s+\(filler)\\b(?!['’-])[,…]*(?=[\\s.!?]|$)", with: "")
            // A filler at the start of a sentence: "Um, so" becomes "so".
            .replacing("(^|[.!?]\\s+)\(filler)\\b(?!['’-])[,…]*\\s+", with: "$1")
            // "like" and "you know" with commas on both sides are filler: "it was, like, hard" becomes "it was hard".
            // Anything less clear-cut needs context, so it's left for the AI.
            .replacing(",\\s+(?i:like|you know),(?=\\s)", with: "")
            .replacing("(^|[.!?]\\s+)(?i:like|you know),\\s+", with: "$1")
        return capitalizeSentences(text.collapsingSpaces)
    }

    static func capitalizeSentences(_ text: String) -> String {
        var out = "", startsSentence = true, sentenceEnded = false
        for character in text {
            if character.isLetter || character.isNumber {
                out += startsSentence ? character.uppercased() : String(character)
                startsSentence = false
                sentenceEnded = false
            } else {
                if ".!?".contains(character) {
                    sentenceEnded = true
                } else if character.isWhitespace, sentenceEnded {
                    startsSentence = true
                }
                out.append(character)
            }
        }
        return out
    }

    /// The AI is only worth waiting for when there's something it's allowed to fix: filler, a stutter
    /// or a spoken correction. Everything else appears right away.
    public static func needsAI(_ text: String) -> Bool {
        let words = text.words, tokens = Token.all(in: text)
        return !corrections(in: words).isEmpty
            || words.contains { isFiller($0) }
            || tokens.indices.contains { tokens[$0].word == "like" && !likeHasMeaning(tokens, $0) }
            || text.localizedCaseInsensitiveContains("you know")
            || !hedges(in: tokens).isEmpty
            || (1...longestStutter).contains { !words.repeats(ofLength: $0).isEmpty }
    }

    static func isFiller(_ word: String) -> Bool { fillers.contains(word) || word == "basically" }

    /// Where the speaker says "no wait", "scratch that" and so on.
    static func corrections(in words: [String]) -> [Range<Int>] {
        correctionMarkers.flatMap { marker in
            words.indices.filter { words.has(marker, at: $0) }.map { $0..<$0 + marker.count }
        }
        // "I mean" at the very end corrects nothing.
        .filter { $0.upperBound < words.count }
    }

    // MARK: Safety check

    /// Turns the AI's answer into text that's safe to type, or nil if it can't be trusted at all.
    /// In that case the app uses `removeFillers` instead.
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
        let kept = Set(ai.words)
        for marker in corrections(in: before) {
            let correction = before[marker.upperBound...].filter { !fillers.contains($0) }.prefix(2)
            guard correction.allSatisfy(kept.contains) else { return nil }
        }
        return text
    }

    /// Treats the AI's answer as a suggestion: filler it removed stays removed, and every other word it
    /// removed goes back where it was. Its punctuation is kept. So the AI can't quietly drop what you said.
    static func restoreDroppedWords(original: String, cleaned: String) -> String {
        let before = Token.all(in: original), after = Token.all(in: cleaned)
        guard !after.isEmpty else { return cleaned }
        let match = before.map(\.word).alignment(with: after.map(\.word))
        let removable = removableWords(before, match)
        let dropped = IndexSet(before.indices.filter { match[$0] == nil && !removable.contains($0) })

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

extension String {
    /// `pattern` is a regular expression.
    fileprivate func replacing(_ pattern: String, with replacement: String) -> String {
        replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
    }

    fileprivate var collapsingSpaces: String {
        replacing(#"\s+"#, with: " ").trimmingCharacters(in: .whitespaces)
    }
}
