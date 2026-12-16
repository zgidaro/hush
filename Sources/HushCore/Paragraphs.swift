import Foundation

extension Layout {
    /// Puts paragraph breaks into `text` where the AI put them in its own version. Only the positions are used,
    /// so it doesn't matter if the AI also changed some words. Breaks only go between sentences.
    /// Nil means the answer is no use. A short text can come back as one paragraph, but a long one shouldn't.
    public static func copyParagraphs(from ai: String, to text: String) -> String? {
        let paragraphs = ai.components(separatedBy: .newlines).map(\.words).filter { !$0.isEmpty }
        let sentences = text.sentences
        guard !paragraphs.isEmpty, sentences.count > 1 else { return nil }

        let match = sentences.flatMap(\.words).alignment(with: paragraphs.flatMap { $0 })
        // The model sometimes stops halfway. Then it says nothing about where the rest should break.
        guard match.count(where: { $0 != nil }) * 10 >= match.count * 6 else { return nil }

        /// Which paragraph each of the AI's words is in.
        let paragraphOfWord = paragraphs.enumerated().flatMap { n, words in words.map { _ in n } }
        var out = "", position = 0, current = 0
        for sentence in sentences {
            let words = position..<position + sentence.words.count
            position = words.upperBound
            // A sentence belongs to the paragraph that most of its words ended up in, or the first of those.
            let votes = match[words].compactMap { $0 }.reduce(into: [:]) { $0[paragraphOfWord[$1], default: 0] += 1 }
            let paragraph = votes.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? current
            if !out.isEmpty { out += paragraph > current ? newParagraph : " " }
            current = max(current, paragraph)
            out += sentence
        }
        return out.contains(newParagraph) || match.count < 80 ? out : nil
    }

    private static let topicChange =
        #"^(?i:as for|also|separately|anyway|another thing|one more thing|on (?:the|a|another) \w+ (?:side|note|front)"#
        + #"|on a separate note|in other news|next|finally|lastly|regarding|while you're)\b"#

    /// Without the AI: a new paragraph when a sentence announces another topic, or after three sentences.
    public static func simpleParagraphs(_ text: String) -> String {
        let sentences = text.sentences
        var out = "", length = 0
        for (i, sentence) in sentences.enumerated() {
            let changesTopic = length >= 2 && sentence.range(of: topicChange, options: .regularExpression) != nil
            let isFull = length >= 3 && sentences.count - i >= 2
            if changesTopic || isFull {
                out += newParagraph
                length = 0
            } else if i > 0 {
                out += " "
            }
            out += sentence
            length += 1
        }
        return out
    }
}
