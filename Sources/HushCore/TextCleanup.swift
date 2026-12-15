import Foundation

/// Rule-based cleanup, plus the safety check that decides whether the AI's version can be trusted.
public enum TextCleanup {
    static let fillers: Set<String> = ["um", "umm", "ummm", "uh", "uhh", "uhm", "er", "erm", "ah", "ahh", "hmm", "mm", "mhm"]
    /// Words the AI may also drop, because people use them as filler.
    static let softFillers: Set<String> = ["like", "you", "know", "so", "well", "okay", "ok", "right", "basically", "actually", "just", "i", "mean", "and", "the", "a", "that"]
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
        return w.count > 12 || hasCorrection(text) || w.contains { fillers.contains($0) } || zip(w, w.dropFirst()).contains { $0 == $1 }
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
