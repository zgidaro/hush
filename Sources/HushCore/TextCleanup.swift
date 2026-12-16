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

    /// Cuts "I don't know" where it clearly says nothing: "I don't know, I think…", "blue or, I don't know, green".
    /// Also cuts the unfinished sentence before it when the same words start again: "it should be I don't know,
    /// I think it should…". Anything less clear is the AI's job.
    public static func removeHedges(_ text: String) -> String {
        let t = tokens(text)
        var result = text
        for h in hedges(in: t).reversed() {
            if h.abandons {
                if let start = restartedClause(t, h) { result.removeSubrange(t[start].range.lowerBound..<t[h.range.upperBound].range.lowerBound); continue }
                guard !startsOpinion(t, h.range.upperBound) else { continue }
            }
            let next = h.range.upperBound, start = t[h.range.lowerBound].range.lowerBound
            let joins = h.range.lowerBound > 0 && !t[next].startsSentence && ["or", "and", "about", "maybe"].contains(t[h.range.lowerBound - 1].word)
            if joins { result.replaceSubrange(t[h.range.lowerBound - 1].range.upperBound..<t[next].range.lowerBound, with: " ") }
            else if startsOpinion(t, next) { result.removeSubrange(start..<t[next].range.lowerBound) }
        }
        return result == text ? text : capitalizeSentences(result)
    }

    public static func removeFillers(_ text: String) -> String {
        let f = fillers.sorted { $0.count > $1.count }.joined(separator: "|")
        var t = removeHedges(text)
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
            || !hedges(in: t).isEmpty
            || (1...longestStutter).contains { n in w.count >= n * 2 && (0...(w.count - n * 2)).contains { Array(w[$0..<$0 + n]) == Array(w[$0 + n..<$0 + n * 2]) } }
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

    private struct Token { let word: String, range: Range<String.Index>, commaBefore: Bool, commaAfter: Bool, startsSentence: Bool, followsQuestion: Bool }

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

    /// "Can you make the, can you make the header smaller?"
    private static let longestStutter = 6

    // MARK: "I don't know"

    private struct Hedge {
        /// The words "I don't know".
        let range: Range<Int>
        /// The sentence before it was left unfinished: "It should be I don't know, I think it should…".
        let abandons: Bool
    }

    /// A sentence can't end on these, so "I don't know" right after one means the speaker gave up on it.
    private static let unfinished: Set<String> = ["be", "is", "are", "was", "were", "the", "a", "an", "to", "of", "should", "would", "could", "can", "will", "must", "might", "have", "has", "for", "with", "in", "on", "at", "my", "your", "our", "their", "its", "it's", "just"]

    /// Where "I don't know" is thinking out loud. Not when it answers a question, says what isn't known
    /// ("I don't know if…"), or comes last.
    private static func hedges(in t: [Token]) -> [Hedge] {
        var out: [Hedge] = []
        for phrase in [["i", "don't", "know"], ["i", "dunno"]] where t.count > phrase.count {
            for i in 0..<(t.count - phrase.count) where t[i..<i + phrase.count].map(\.word) == phrase && !t[i].followsQuestion {
                let next = i + phrase.count
                guard t[next - 1].commaAfter || t[next].startsSentence || startsOpinion(t, next) else { continue }
                let abandons = i > 0 && !t[i].startsSentence && unfinished.contains(t[i - 1].word)
                let joined = i > 0 && ["but", "and", "so"].contains(t[i - 1].word) && startsOpinion(t, next)
                if abandons || joined || t[i].startsSentence || t[i].commaBefore { out.append(Hedge(range: i..<next, abandons: abandons)) }
            }
        }
        return out.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// Where the unfinished clause before "I don't know" starts, if its words come straight back after it.
    private static func restartedClause(_ t: [Token], _ h: Hedge) -> Int? {
        let again = h.range.upperBound + openingLength(t, h.range.upperBound)
        guard again + 1 < t.count else { return nil }
        let pair = [t[again].word, t[again + 1].word]
        var start = h.range.lowerBound, found = false
        while start > 0, h.range.lowerBound - start < correctionReach {
            if start < h.range.lowerBound, t[start].startsSentence || t[start].commaBefore || ["and", "but", "so", "because"].contains(t[start - 1].word) { break }
            start -= 1
            if start + 1 < h.range.lowerBound, [t[start].word, t[start + 1].word] == pair { found = true }
        }
        return found ? start : nil
    }

    /// How many words "I think", "maybe" or "let's" takes up at `i`, or 0.
    private static func openingLength(_ t: [Token], _ i: Int) -> Int { !startsOpinion(t, i) ? 0 : t[i].word == "i" ? 2 : 1 }

    /// A phrase said again after a few words that went nowhere: "the settings page, it needs, I think the settings
    /// page needs…". Every word in between has to come back too, so "the red one, the blue one" is left alone.
    private static func restarts(in w: [String]) -> [(first: Range<Int>, second: Range<Int>)] {
        let empty: Set<String> = ["i", "it", "it's", "think", "feel", "guess", "like", "is", "that", "this", "just", "so", "well", "maybe"]
        var out: [(Range<Int>, Range<Int>)] = []
        for p in w.indices {
            for q in stride(from: p + 3, through: min(p + correctionReach, w.count - 2), by: 1) where w[p] == w[q] && w[p + 1] == w[q + 1] {
                var n = 2
                while p + n < q, q + n < w.count, w[p + n] == w[q + n] { n += 1 }
                let after = w[(q + n)..<min(w.count, q + n + correctionReach)]
                if w[(p + n)..<q].allSatisfy({ empty.contains($0) || after.contains($0) }) { out.append((p..<p + n, q..<q + n)) }
            }
        }
        return out
    }

    /// "I think", "maybe", "let's": what follows already says it's only an opinion.
    private static func startsOpinion(_ t: [Token], _ i: Int) -> Bool {
        if ["maybe", "probably", "perhaps", "let's"].contains(t[i].word) { return true }
        return t[i].word == "i" && i + 1 < t.count && ["think", "feel", "guess", "just", "would"].contains(t[i + 1].word)
            || t[i].word == "i" && i + 2 < t.count && t[i + 1].word == "don't" && ["think", "really", "feel"].contains(t[i + 2].word)
    }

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
                let gap = right == end ? String(original[before[end - 1].range.upperBound..<before[right].range.lowerBound]) : " "
                result.replaceSubrange(next, with: phrase + gap + original[before[right].range])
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
        for length in 1...longestStutter where w.count >= length * 2 {
            for i in 0...(w.count - length * 2) where Array(w[i..<i + length]) == Array(w[i + length..<i + length * 2]) {
                let first = i..<i + length, second = i + length..<i + length * 2
                if second.allSatisfy({ match[$0] != nil }) { out.formUnion(first) }
                else if first.allSatisfy({ match[$0] != nil }) { out.formUnion(second) }
            }
        }
        for (first, second) in restarts(in: w) {
            if second.allSatisfy({ match[$0] != nil }) { out.formUnion(first.lowerBound..<second.lowerBound) }
            else if first.allSatisfy({ match[$0] != nil }) {
                out.formUnion(first.upperBound..<second.upperBound)
                // A word in between that was kept stands in for the same word later on.
                for i in first.upperBound..<second.lowerBound where match[i] != nil {
                    if let later = w[second.upperBound...].prefix(correctionReach).firstIndex(of: w[i]), match[later] == nil { out.insert(later) }
                }
            }
        }
        for h in hedges(in: t) {
            out.formUnion(h.range)
            guard h.abandons else { continue }
            // The unfinished sentence can go, and so can the words that start it again. The AI keeps one of the two.
            let start = t[..<h.range.lowerBound].lastIndex { $0.startsSentence } ?? 0
            let old = max(start, h.range.lowerBound - correctionReach)..<h.range.lowerBound
            var again = h.range.upperBound
            again += openingLength(t, again)
            while again < w.count, w[old].contains(w[again]) { again += 1 }
            out.formUnion(old)
            out.formUnion(h.range.upperBound..<again)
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
                             startsSentence: n == 0 || gap.contains { ".!?".contains($0) }, followsQuestion: gap.contains("?")))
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
