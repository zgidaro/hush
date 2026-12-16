import Foundation

/// Rule-based cleanup, plus the safety check that decides whether the AI's version can be trusted.
public enum TextCleanup {
    static let fillers: Set<String> = ["um", "umm", "ummm", "uh", "uhh", "uhm", "er", "erm", "ah", "ahh", "hmm", "mm", "mhm"]
    static let correctionMarkers = ["no wait", "wait no", "scratch that", "i mean", "actually no", "no sorry", "sorry i meant", "or rather", "make that", "correction"]

    // MARK: Model output

    /// Speech models can mark sounds as "[BLANK_AUDIO]" or "(music)". Line breaks become spaces, because typing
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

    /// The AI is only worth waiting for when there's something it's allowed to fix: filler, a stutter
    /// or a spoken correction. Everything else appears right away.
    public static func needsAI(_ text: String) -> Bool {
        let w = words(text)
        let t = tokens(text)
        return hasCorrection(text) || w.contains { fillers.contains($0) || $0 == "basically" }
            || t.indices.contains { t[$0].word == "like" && !likeHasMeaning(t, $0) }
            || text.localizedCaseInsensitiveContains("you know")
            || (1...3).contains { n in w.count >= n * 2 && (0...(w.count - n * 2)).contains { Array(w[$0..<$0 + n]) == Array(w[$0 + n..<$0 + n * 2]) } }
    }

    // MARK: Safety check

    public static func hasCorrection(_ text: String) -> Bool { !corrections(in: words(text)).isEmpty }

    /// Turns the AI's answer into text that's safe to type, or nil if it can't be trusted at all.
    /// In that case the app uses `removeFillers` instead.
    public static func vetted(original: String, ai: String) -> String? {
        let text = restoreDroppedWords(original: original, cleaned: ai)
        let before = words(original), after = words(text)
        guard !after.isEmpty else { return nil }

        // No new words. This catches answers, rewrites and made-up text.
        var available = counts(before)
        for w in after {
            guard let n = available[w], n > 0 else { return nil }
            available[w] = n - 1
        }
        // The words right after "no wait" ARE the correction, so they must survive.
        // This is what stops "it's done, no wait, almost done" from turning into "it's done".
        // If the AI lost them, it misread the correction, and putting words back can't fix that.
        let kept = Set(words(ai))
        for m in corrections(in: before) {
            if before[m.upperBound...].filter({ !fillers.contains($0) }).prefix(2).contains(where: { !kept.contains($0) }) { return nil }
        }
        return text
    }

    // MARK: "like" and "you know"

    private struct Token { let word: String, range: Range<String.Index>, commaBefore: Bool, commaAfter: Bool, startsSentence: Bool }

    /// Verbs and nouns that "like" belongs to: "looks like", "something like", "I'd like".
    private static let likePartners: Set<String> = [
        "look", "looks", "looked", "looking", "feel", "feels", "felt", "feeling", "sound", "sounds", "sounded", "sounding", "seem", "seems", "seemed",
        "smell", "smells", "taste", "tastes", "act", "acts", "acting", "acted", "works", "work", "behaves",
        "something", "anything", "nothing", "someone", "somebody", "things", "stuff", "words", "people", "more", "much", "exactly", "it", "one", "ones",
        "i", "you", "we", "they", "would", "i'd", "you'd", "we'd", "they'd", "he'd", "she'd", "don't", "didn't", "doesn't", "not", "really", "also", "to", "might", "may", "will", "do", "did",
    ]
    private static let beVerbs: Set<String> = ["is", "are", "was", "were", "be", "been", "being", "am", "it's", "that's", "he's", "she's", "i'm", "you're", "we're", "they're"]
    private static let articles: Set<String> = ["a", "an", "the", "my", "your", "his", "her", "our", "their", "this", "that", "what", "when"]
    /// "You know the answer" is a real statement. "You know, it's fine" isn't.
    private static let knowObjects: Set<String> = ["the", "a", "what", "that", "how", "who", "if", "why", "when", "where", "this", "him", "her", "them", "me", "my", "your", "about", "it", "nothing", "everything", "better"]

    /// Words that say nothing when they open a sentence: "Okay, so the plan is…".
    private static let openers: Set<String> = ["so", "okay", "ok", "well", "oh", "right", "like"]
    /// How many words before "no wait" the speaker could be taking back.
    private static let correctionReach = 8

    /// Treats the AI's answer as a suggestion: filler it removed stays removed, and every other word it
    /// removed goes back where it was. Its punctuation is kept. So the AI can't quietly drop what you said.
    static func restoreDroppedWords(original: String, cleaned: String) -> String {
        let before = tokens(original), after = tokens(cleaned)
        guard !after.isEmpty else { return cleaned }
        let match = alignment(before.map(\.word), after.map(\.word))
        let removable = removableWords(before, match)

        var result = cleaned
        // Work backwards so earlier positions in `result` stay valid.
        var end = before.count
        while end > 0 {
            guard match[end - 1] == nil, !removable.contains(end - 1) else { end -= 1; continue }
            var start = end - 1
            while start > 0, match[start - 1] == nil, !removable.contains(start - 1) { start -= 1 }
            let phrase = String(original[before[start].range.lowerBound..<before[end - 1].range.upperBound])
            let left = before[..<start].indices.last { match[$0] != nil }
            let right = before[end...].indices.first { match[$0] != nil }

            // Join the phrase to whichever neighbour it was closer to when it was spoken.
            let pausedBefore = start > 0 && original[before[start - 1].range.upperBound..<before[start].range.lowerBound].contains { ",.!?".contains($0) }
            if let left, right == nil || !pausedBefore {
                // Keep the original comma, as in "today, not tomorrow".
                let gap = left == start - 1 ? String(original[before[left].range.upperBound..<before[start].range.lowerBound]) : pausedBefore ? ", " : " "
                result.insert(contentsOf: gap + phrase, at: after[match[left]!].range.upperBound)
            } else if let right {
                let next = after[match[right]!].range
                // The AI may have capitalized this word because it thought a sentence started here.
                result.replaceSubrange(next, with: phrase + " " + original[before[right].range])
            }
            end = start
        }
        return capitalizeSentences(result)
    }

    /// The positions the AI is allowed to remove.
    private static func removableWords(_ t: [Token], _ match: [Int?]) -> Set<Int> {
        let w = t.map(\.word)
        var out = Set<Int>(), opening = true
        for i in w.indices {
            if t[i].startsSentence { opening = true }
            if fillers.contains(w[i]) || w[i] == "basically" { out.insert(i) }
            else if w[i] == "like" { if !likeHasMeaning(t, i) { out.insert(i) } }
            else if w[i] == "you", i + 1 < w.count, w[i + 1] == "know" {
                let hasObject = !t[i + 1].commaAfter && i + 2 < w.count && !t[i + 2].startsSentence && knowObjects.contains(w[i + 2])
                let hasAsker = i > 0 && !t[i].commaBefore && ["do", "did", "if", "let", "don't", "as"].contains(w[i - 1])
                if !hasObject && !hasAsker { out.formUnion([i, i + 1]) }
            } else if opening, openers.contains(w[i]) { out.insert(i) }
            if !openers.contains(w[i]), !fillers.contains(w[i]), !out.contains(i) { opening = false }
        }
        // Stutters and restarts: "the the", "I think I think". One copy has to survive.
        for length in 1...3 where w.count >= length * 2 {
            for i in 0...(w.count - length * 2) where Array(w[i..<i + length]) == Array(w[i + length..<i + length * 2]) {
                let first = i..<i + length, second = i + length..<i + length * 2
                if second.allSatisfy({ match[$0] != nil }) { out.formUnion(first) }
                else if first.allSatisfy({ match[$0] != nil }) { out.formUnion(second) }
            }
        }
        for marker in corrections(in: w) { out.formUnion(max(0, marker.lowerBound - correctionReach)..<marker.upperBound) }
        return out
    }

    private static func likeHasMeaning(_ t: [Token], _ i: Int) -> Bool {
        let like = t[i]
        if like.commaBefore || like.commaAfter || like.startsSentence || i == 0 { return false }
        // Two in a row: the first one is a stutter.
        if i + 1 < t.count, t[i + 1].word == "like" { return false }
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
    static func alignment(_ a: [String], _ b: [String]) -> [Int?] {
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
