import Foundation

/// "I don't know", said while thinking out loud.
extension TextCleanup {
    struct Hedge {
        /// The words "I don't know".
        let range: Range<Int>
        /// The sentence before it was left unfinished: "It should be I don't know, I think it should…".
        let abandons: Bool
    }

    private static let phrases = [["i", "don't", "know"], ["i", "dunno"]]

    /// A sentence can't end on these, so "I don't know" right after one means the speaker gave up on it.
    private static let unfinished: Set<String> = [
        "be", "is", "are", "was", "were", "the", "a", "an", "to", "of", "should", "would", "could", "can", "will",
        "must", "might", "have", "has", "for", "with", "in", "on", "at", "my", "your", "our", "their", "its", "it's",
        "just",
    ]

    /// Cuts "I don't know" where it clearly says nothing: "I don't know, I think…", "blue or, I don't know, green".
    /// Also cuts the unfinished sentence before it when the same words start again: "it should be I don't know,
    /// I think it should…". Anything less clear is the AI's job.
    public static func removeHedges(_ text: String) -> String {
        let tokens = Token.all(in: text)
        var result = text
        // Backwards, so earlier positions in `result` stay valid.
        var cut = text.endIndex
        for hedge in hedges(in: tokens).reversed() {
            let next = hedge.range.upperBound, end = tokens[next].range.lowerBound
            guard end <= cut else { continue }  // Already gone with the one after it.

            var start = tokens[hedge.range.lowerBound].range.lowerBound, replacement = ""
            if hedge.abandons {
                guard let clause = restartedClause(tokens, hedge) else { continue }
                start = tokens[clause].range.lowerBound
            } else if hedge.range.lowerBound > 0, !tokens[next].startsSentence,
                case let previous = tokens[hedge.range.lowerBound - 1],
                ["or", "and", "about", "maybe"].contains(previous.word)
            {
                start = previous.range.upperBound
                replacement = " "
            } else if !startsOpinion(tokens, next) {
                continue
            }
            result.replaceSubrange(start..<end, with: replacement)
            cut = start
        }
        return result == text ? text : capitalizeSentences(result)
    }

    /// Where "I don't know" is thinking out loud. Not when it answers a question, says what isn't known
    /// ("I don't know if…"), or comes last.
    static func hedges(in tokens: [Token]) -> [Hedge] {
        let words = tokens.map(\.word)
        return tokens.indices.compactMap { i -> Hedge? in
            guard let phrase = phrases.first(where: { words.has($0, at: i) }) else { return nil }
            let next = i + phrase.count
            guard next < tokens.count, !tokens[i].followsQuestion,
                tokens[next - 1].commaAfter || tokens[next].startsSentence || startsOpinion(tokens, next)
            else { return nil }

            let previous = i > 0 ? words[i - 1] : ""
            let abandons = !tokens[i].startsSentence && unfinished.contains(previous)
            let joins = ["but", "and", "so"].contains(previous) && startsOpinion(tokens, next)
            guard abandons || joins || tokens[i].startsSentence || tokens[i].commaBefore else { return nil }
            return Hedge(range: i..<next, abandons: abandons)
        }
    }

    /// Where the unfinished clause before "I don't know" starts, if its words come straight back after it.
    private static func restartedClause(_ tokens: [Token], _ hedge: Hedge) -> Int? {
        let words = tokens.map(\.word), end = hedge.range.lowerBound
        let again = hedge.range.upperBound + openingLength(tokens, hedge.range.upperBound)
        guard again + 1 < tokens.count else { return nil }

        var start = end
        while start > 0, end - start < correctionReach {
            let startsClause = start < end && (tokens[start].startsSentence || tokens[start].commaBefore)
            if startsClause || (start < end && ["and", "but", "so", "because"].contains(words[start - 1])) { break }
            start -= 1
        }
        let comesBack = (start..<end).dropLast().contains { words.has(Array(words[again...again + 1]), at: $0) }
        return comesBack ? start : nil
    }

    /// How many words "I think", "maybe" or "let's" takes up at `i`, or 0.
    static func openingLength(_ tokens: [Token], _ i: Int) -> Int {
        guard startsOpinion(tokens, i) else { return 0 }
        return tokens[i].word == "i" ? 2 : 1
    }

    /// "I think", "maybe", "let's": what follows already says it's only an opinion.
    private static func startsOpinion(_ tokens: [Token], _ i: Int) -> Bool {
        func word(_ i: Int) -> String { i < tokens.count ? tokens[i].word : "" }
        guard word(i) == "i" else { return ["maybe", "probably", "perhaps", "let's"].contains(word(i)) }
        return ["think", "feel", "guess", "just", "would"].contains(word(i + 1))
            || (word(i + 1) == "don't" && ["think", "really", "feel"].contains(word(i + 2)))
    }
}
