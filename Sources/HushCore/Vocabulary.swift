import Foundation

/// Fixes the spelling of your custom words after transcription: "air date" becomes "Airdate",
/// and "Versal" becomes "Vercel".
public enum Vocabulary {
    /// `isRealWord` protects ordinary words from being swapped for a custom word that merely sounds alike.
    public static func apply(_ words: [String], to text: String, isRealWord: (String) -> Bool) -> String {
        let targets = words.map { (spelling: $0, key: key($0)) }.filter { !$0.key.isEmpty }
        guard !targets.isEmpty else { return text }
        var ranges: [Range<String.Index>] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { _, r, _, _ in ranges.append(r) }

        var out = "", copied = text.startIndex, i = 0
        while i < ranges.count {
            var match: (spelling: String, length: Int, range: Range<String.Index>)?
            for length in [3, 2, 1] where i + length <= ranges.count {
                // Words only join up across spaces and hyphens, never across punctuation.
                let joined = (i..<i + length - 1).allSatisfy { text[ranges[$0].upperBound..<ranges[$0 + 1].lowerBound].allSatisfy { " -".contains($0) } }
                guard joined else { continue }
                var range = ranges[i].lowerBound..<ranges[i + length - 1].upperBound
                for ending in ["'s", "’s"] where text[range].hasSuffix(ending) { range = range.lowerBound..<text.index(range.upperBound, offsetBy: -2) }
                let heard = key(String(text[range]))
                if let t = targets.first(where: { $0.key == heard }) ?? (length == 1 ? targets.first { soundsAlike(heard, $0.key) && !isRealWord(heard) } : nil) {
                    match = (t.spelling, length, range)
                    break
                }
            }
            if let match {
                out += text[copied..<match.range.lowerBound] + match.spelling
                copied = match.range.upperBound
            }
            i += match?.length ?? 1
        }
        return out + text[copied...]
    }

    private static func key(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }

    static func soundsAlike(_ a: String, _ b: String) -> Bool {
        guard a.count >= 4, b.count >= 4, a != b else { return false }
        let d = distance(Array(a), Array(b))
        if d == 1 { return b.count >= 5 }
        let x = consonants(a)
        return d == 2 && b.count >= 5 && x.count >= 3 && x == consonants(b)
    }

    /// A rough sound key: consonants only, with soft and hard C, K, S and Z treated alike.
    private static func consonants(_ s: String) -> String {
        s.replacingOccurrences(of: "ph", with: "f").reduce(into: "") { out, c in
            if "aeiouyhw".contains(c) { return }
            let sound: Character = "ckqszx".contains(c) ? "s" : c
            if out.last != sound { out.append(sound) }
        }
    }

    private static func distance(_ a: [Character], _ b: [Character]) -> Int {
        var row = Array(0...b.count)
        for i in a.indices {
            var diagonal = row[0]
            row[0] = i + 1
            for j in b.indices {
                let above = row[j + 1]
                row[j + 1] = min(above + 1, row[j] + 1, diagonal + (a[i] == b[j] ? 0 : 1))
                diagonal = above
            }
        }
        return row[b.count]
    }
}
