import Foundation

extension String {
    /// Lowercase words with straight apostrophes and no punctuation.
    var words: [String] {
        lowercased().replacingOccurrences(of: "’", with: "'")
            .split { !($0.isLetter || $0.isNumber || $0 == "'") }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'")) }
            .filter { !$0.isEmpty }
    }

    var wordRanges: [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        enumerateSubstrings(in: startIndex..., options: .byWords) { _, range, _, _ in ranges.append(range) }
        return ranges
    }

    public var sentences: [String] {
        var sentences: [String] = []
        enumerateSubstrings(in: startIndex..., options: .bySentences) { sentence, _, _, _ in
            let sentence = (sentence ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !sentence.isEmpty { sentences.append(sentence) }
        }
        return sentences
    }

    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

extension [String] {
    func has(_ phrase: [String], at start: Int) -> Bool {
        start >= 0 && start + phrase.count <= count && self[start..<start + phrase.count].elementsEqual(phrase)
    }

    /// For each word, where it ended up in `other` (longest common subsequence), or nil if it was dropped.
    /// If a word was said twice and kept once, the later one counts, because a correction comes last.
    func alignment(with other: [String]) -> [Int?] {
        var best = [[Int]](repeating: [Int](repeating: 0, count: other.count + 1), count: count + 1)
        for i in indices.reversed() {
            for j in other.indices.reversed() {
                best[i][j] = self[i] == other[j] ? best[i + 1][j + 1] + 1 : Swift.max(best[i + 1][j], best[i][j + 1])
            }
        }
        var match = [Int?](repeating: nil, count: count)
        var i = 0, j = 0
        while i < count, j < other.count {
            if best[i][j] == best[i + 1][j] {
                i += 1
            } else if self[i] == other[j] {
                match[i] = j
                i += 1
                j += 1
            } else {
                j += 1
            }
        }
        return match
    }
}

/// A word, where it is in the text, and the punctuation around it.
struct Token {
    /// Lowercase, with straight apostrophes.
    let word: String
    let range: Range<String.Index>
    /// What's between this word and the ones next to it.
    let before: Substring
    let after: Substring

    var commaBefore: Bool { before.contains(",") }
    var commaAfter: Bool { after.contains(",") }
    var startsSentence: Bool { before.startIndex == before.base.startIndex || before.contains { ".!?".contains($0) } }
    var endsSentence: Bool { after.endIndex == after.base.endIndex || after.contains { ".!?".contains($0) } }

    static func all(in text: String) -> [Token] {
        let ranges = text.wordRanges
        return ranges.indices.map { i in
            Token(
                word: text[ranges[i]].lowercased().replacingOccurrences(of: "’", with: "'"),
                range: ranges[i],
                before: text[(i > 0 ? ranges[i - 1].upperBound : text.startIndex)..<ranges[i].lowerBound],
                after: text[ranges[i].upperBound..<(i + 1 < ranges.count ? ranges[i + 1].lowerBound : text.endIndex)])
        }
    }
}
