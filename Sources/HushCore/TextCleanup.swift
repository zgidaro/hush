import Foundation

/// Rule-based cleanup, plus the safety check that decides whether the AI's version can be trusted.
public enum TextCleanup {
    static let fillers: Set<String> = ["um", "umm", "ummm", "uh", "uhh", "uhm", "er", "erm", "ah", "ahh", "hmm", "mm", "mhm"]
    /// Words the AI may also drop, because people use them as filler. "like" and "you know" are only
    /// allowed here because `restoreMeaningfulWords` has already put back the ones that mattered.
    static let softFillers: Set<String> = ["like", "you", "know", "so", "well", "okay", "ok", "oh", "right", "basically", "actually", "literally", "just", "i", "mean", "and", "the", "a", "that"]
    static let correctionMarkers = ["no wait", "wait no", "scratch that", "i mean", "actually no", "no sorry", "sorry i meant", "or rather", "make that", "correction"]
    static let negations: Set<String> = ["no", "not", "never", "none", "nothing", "without", "cannot", "almost", "nearly", "barely", "hardly"]

    // MARK: Whisper output

    /// Whisper marks sounds as "[BLANK_AUDIO]" or "(music)". Line breaks become spaces, because typing
    /// one could send a half-finished chat message or run a terminal command.
    public static func normalize(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: #"\[[^\]]*\]|\((?i:music|silence|applause|laughter|laughs|coughs?|sighs?|clears throat|inaudible|blank[_ ]audio)[^)]*\)|[♪♫]"#, with: " ", options: .regularExpression)
        text = String(text.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) ? " " : Character($0) })
        return text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    // MARK: Rules

    public static func removeFillers(_ text: String) -> String {
        let f = fillers.sorted { $0.count > $1.count }.joined(separator: "|")
        var t = text
        // A filler that is its own sentence: "Hey. Um. Also" becomes "Hey. Also".
        t = t.replacingOccurrences(of: "(^|[.!?…]\\s+)(?i:\(f))[.!?…]+(?=\\s|$)", with: "$1", options: .regularExpression)
        // A filler in the middle: "should, uh, move" becomes "should move".
        t = t.replacingOccurrences(of: ",?\\s+(?i:\(f))\\b(?!['’-])[,…]*(?=[\\s.!?]|$)", with: "", options: .regularExpression)
        // A filler at the start of a sentence: "Um, so" becomes "so".
        t = t.replacingOccurrences(of: "(^|[.!?]\\s+)(?i:\(f))\\b(?!['’-])[,…]*\\s+", with: "$1", options: .regularExpression)
        // "like" and "you know" with commas on both sides are filler: "it was, like, hard" becomes "it was hard".
        // Anything less clear-cut needs context, so it's left for the AI.
        t = t.replacingOccurrences(of: ",\\s+(?i:like|you know),(?=\\s)", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "(^|[.!?]\\s+)(?i:like|you know),\\s+", with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        return capitalizeSentences(t)
    }

    static func capitalizeSentences(_ text: String) -> String {
        var out = "", startOfSentence = true, sawTerminator = false
        for ch in text {
            if ch.isLetter || ch.isNumber {
                out += startOfSentence ? ch.uppercased() : String(ch)
                startOfSentence = false; sawTerminator = false
            } else {
                if ".!?".contains(ch) { sawTerminator = true }
                else if ch.isWhitespace, sawTerminator { startOfSentence = true }
                out.append(ch)
            }
        }
        return out
    }

    /// Short, clean phrases skip the AI, so "Sounds good." appears without the extra wait.
    public static func needsAI(_ text: String) -> Bool {
        let w = words(text)
        return w.count > 12 || hasCorrection(text) || w.contains("like") || w.contains("basically") || text.localizedCaseInsensitiveContains("you know") || w.contains { fillers.contains($0) } || zip(w, w.dropFirst()).contains { $0 == $1 }
    }

    // MARK: Safety check

    public static func hasCorrection(_ text: String) -> Bool { !corrections(in: words(text)).isEmpty }

    /// True if the AI's version keeps the meaning as far as simple checks can tell. When it's false,
    /// the app falls back to `removeFillers`, which can't change meaning.
    public static func isFaithful(original: String, cleaned: String) -> Bool {
        let before = words(original), after = words(cleaned)
        guard !after.isEmpty else { return false }

        // 1. No new words. This catches answers, rewrites and made-up text.
        var available = counts(before)
        for w in after {
            guard let n = available[w], n > 0 else { return false }
            available[w] = n - 1
        }

        let markers = corrections(in: before)
        if markers.isEmpty {
            // 2. No correction was spoken, so only filler may go and every negation must stay.
            let dropped = available.filter { $0.value > 0 && !fillers.contains($0.key) }
            if dropped.contains(where: { isNegation($0.key) }) { return false }
            let content = dropped.filter { !softFillers.contains($0.key) && !isRepeat($0.key, in: before) }.values.reduce(0, +)
            return content <= before.count / 25
        }

        // 3. A correction was spoken. The words right after "no wait" ARE the correction, so they must survive.
        // This is what stops "it's done, no wait, almost done" from turning into "it's done".
        let afterSet = Set(after)
        for m in markers {
            let next = before[m.upperBound...].filter { !fillers.contains($0) }.prefix(2)
            if next.contains(where: { !afterSet.contains($0) }) { return false }
        }
        // 4. One correction shouldn't remove much more than one phrase.
        let markerWords = markers.reduce(0) { $0 + $1.count }
        let droppedCount = available.filter { !fillers.contains($0.key) }.values.reduce(0, +)
        return droppedCount - markerWords <= markers.count * 8 + before.count / 25
    }

    // MARK: "like" and "you know"

    private struct Token { let word: String, range: Range<String.Index>, commaBefore: Bool, commaAfter: Bool, startsSentence: Bool }

    /// Verbs and nouns that "like" belongs to: "looks like", "something like", "I'd like".
    private static let likePartners: Set<String> = [
        "look", "looks", "looked", "looking", "feel", "feels", "felt", "feeling", "sound", "sounds", "sounded", "sounding", "seem", "seems", "seemed",
        "smell", "smells", "taste", "tastes", "act", "acts", "acting", "acted", "works", "work", "behaves",
        "something", "anything", "nothing", "things", "stuff", "more", "much", "exactly", "it", "one", "ones",
        "i", "you", "we", "they", "people", "would", "i'd", "you'd", "we'd", "they'd", "he'd", "she'd", "don't", "didn't", "doesn't", "not", "really", "also", "to", "might", "may", "will", "do", "did",
    ]
    private static let beVerbs: Set<String> = ["is", "are", "was", "were", "be", "been", "being", "am", "it's", "that's", "he's", "she's", "i'm", "you're", "we're", "they're"]
    private static let articles: Set<String> = ["a", "an", "the", "my", "your", "his", "her", "our", "their", "this", "that", "what", "when"]
    /// "You know the answer" is a real statement. "You know, it's fine" isn't.
    private static let knowObjects: Set<String> = ["the", "a", "what", "that", "how", "who", "if", "why", "when", "where", "this", "him", "her", "them", "me", "my", "your", "about", "it", "nothing", "everything", "better"]

    /// Puts back any "like" or "you know" the AI removed that was carrying meaning, such as
    /// "she was like a sister" or "you know the answer". When it's unclear, the word stays.
    public static func restoreMeaningfulWords(original: String, cleaned: String) -> String {
        // Corrections remove whole phrases on purpose, so there's nothing reliable to line up against.
        guard !hasCorrection(original) else { return cleaned }
        let before = tokens(original), after = tokens(cleaned)
        let match = alignment(before.map(\.word), after.map(\.word))
        var insertions: [(at: Int, words: Range<Int>)] = []  // `at` is a position in `after`

        var i = 0
        while i < before.count {
            defer { i += 1 }
            guard match[i] == nil else { continue }
            var dropped: Range<Int>?
            if before[i].word == "like", likeHasMeaning(before, i) { dropped = i..<i + 1 }
            if before[i].word == "you", i + 2 < before.count, before[i + 1].word == "know", match[i + 1] == nil,
               !before[i + 1].commaAfter, knowObjects.contains(before[i + 2].word) { dropped = i..<i + 2 }
            guard let dropped else { continue }
            let previous = before[..<i].indices.last { match[$0] != nil }.map { match[$0]! + 1 } ?? 0
            insertions.append((previous, dropped))
            i = dropped.upperBound - 1
        }

        var result = cleaned
        for (at, words) in insertions.reversed() {
            let phrase = words.map { String(original[before[$0].range]) }.joined(separator: " ")
            if at > 0 { result.insert(contentsOf: " " + phrase, at: after[at - 1].range.upperBound); continue }
            guard let first = after.first else { return phrase }
            // The AI capitalized what it thought was the first word. Use the original's capitalization instead.
            let next = words.upperBound < before.count && before[words.upperBound].word == first.word ? String(original[before[words.upperBound].range]) : String(cleaned[first.range])
            result.replaceSubrange(first.range, with: phrase + " " + next)
        }
        return insertions.isEmpty ? result : capitalizeSentences(result)
    }

    private static func likeHasMeaning(_ t: [Token], _ i: Int) -> Bool {
        let like = t[i]
        if like.commaBefore || like.commaAfter || like.startsSentence || i == 0 { return false }
        // Two in a row: one of them is a stutter.
        if t[i - 1].word == "like" || (i + 1 < t.count && t[i + 1].word == "like") { return false }
        let previous = t[i - 1].word
        if likePartners.contains(previous) { return true }
        return beVerbs.contains(previous) && i + 1 < t.count && articles.contains(t[i + 1].word)
    }

    private static func tokens(_ text: String) -> [Token] {
        var out: [Token] = [], previousEnd = text.startIndex
        var ranges: [Range<String.Index>] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { _, r, _, _ in ranges.append(r) }
        for (n, r) in ranges.enumerated() {
            let gap = text[previousEnd..<r.lowerBound]
            let nextGap = text[r.upperBound..<(n + 1 < ranges.count ? ranges[n + 1].lowerBound : text.endIndex)]
            out.append(Token(word: text[r].lowercased().replacingOccurrences(of: "’", with: "'"), range: r, commaBefore: gap.contains(","), commaAfter: nextGap.contains(","),
                             startsSentence: n == 0 || gap.contains { ".!?".contains($0) }))
            previousEnd = r.upperBound
        }
        return out
    }

    /// For each word in `a`, where it ended up in `b` (longest common subsequence), or nil if it was dropped.
    private static func alignment(_ a: [String], _ b: [String]) -> [Int?] {
        var best = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in a.indices.reversed() { for j in b.indices.reversed() { best[i][j] = a[i] == b[j] ? best[i + 1][j + 1] + 1 : max(best[i + 1][j], best[i][j + 1]) } }
        var match = [Int?](repeating: nil, count: a.count), i = 0, j = 0
        while i < a.count, j < b.count {
            if a[i] == b[j] { match[i] = j; i += 1; j += 1 } else if best[i + 1][j] >= best[i][j + 1] { i += 1 } else { j += 1 }
        }
        return match
    }

    // MARK: Helpers

    public static func words(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "’", with: "'")
            .split { !($0.isLetter || $0.isNumber || $0 == "'") }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'")) }
            .filter { !$0.isEmpty }
    }

    private static func isNegation(_ w: String) -> Bool { negations.contains(w) || w.hasSuffix("n't") }

    private static func isRepeat(_ w: String, in all: [String]) -> Bool { zip(all, all.dropFirst()).contains { $0 == w && $1 == w } }

    private static func counts(_ w: [String]) -> [String: Int] { w.reduce(into: [:]) { $0[$1, default: 0] += 1 } }

    private static func corrections(in w: [String]) -> [Range<Int>] {
        var found: [Range<Int>] = []
        for marker in correctionMarkers.map({ $0.split(separator: " ").map(String.init) }) where w.count >= marker.count {
            for i in 0...(w.count - marker.count) where Array(w[i..<i + marker.count]) == marker {
                // "I mean" at the very end corrects nothing.
                if i + marker.count < w.count { found.append(i..<i + marker.count) }
            }
        }
        return found
    }
}
