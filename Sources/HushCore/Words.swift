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

    /// Where the same `length` words are said twice in a row.
    func repeats(ofLength length: Int) -> [(first: Range<Int>, second: Range<Int>)] {
        guard count >= length * 2 else { return [] }
        return (0...count - length * 2).compactMap { start in
            let first = start..<start + length, second = first.upperBound..<first.upperBound + length
            return self[first].elementsEqual(self[second]) ? (first, second) : nil
        }
    }

    /// For each word, where it ended up in `other` (longest common subsequence), or nil if it was dropped.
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
            if self[i] == other[j] {
                match[i] = j
                i += 1
                j += 1
            } else if best[i + 1][j] >= best[i][j + 1] {
                i += 1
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
    let commaBefore: Bool
    let commaAfter: Bool
    let startsSentence: Bool
    let followsQuestion: Bool

    static func all(in text: String) -> [Token] {
        let ranges = text.wordRanges
        return ranges.indices.map { i in
            let before = text[(i > 0 ? ranges[i - 1].upperBound : text.startIndex)..<ranges[i].lowerBound]
            let after = text[ranges[i].upperBound..<(i + 1 < ranges.count ? ranges[i + 1].lowerBound : text.endIndex)]
            return Token(
                word: text[ranges[i]].lowercased().replacingOccurrences(of: "’", with: "'"),
                range: ranges[i],
                commaBefore: before.contains(","),
                commaAfter: after.contains(","),
                startsSentence: i == 0 || before.contains { ".!?".contains($0) },
                followsQuestion: before.contains("?"))
        }
    }
}

/// A regular expression match. Groups that took no part in it are nil.
struct Match {
    private let text: NSString
    private let result: NSTextCheckingResult

    init?(_ expression: NSRegularExpression, in text: String) {
        guard let match = Match.all(expression, in: text).first else { return nil }
        self = match
    }

    private init(text: NSString, result: NSTextCheckingResult) {
        self.text = text
        self.result = result
    }

    static func all(_ expression: NSRegularExpression, in text: String) -> [Match] {
        let string = text as NSString
        return expression.matches(in: text, range: NSRange(location: 0, length: string.length))
            .map { Match(text: string, result: $0) }
    }

    var range: NSRange { result.range }
    var whole: String { text.substring(with: range) }
    var before: String { text.substring(to: range.location) }
    var after: String { text.substring(from: range.upperBound) }

    subscript(group: Int) -> String? {
        let range = result.range(at: group)
        return range.location == NSNotFound ? nil : text.substring(with: range)
    }
}
