import Foundation

/// Removes words that mean nothing. When a rule isn't sure, the word stays.
extension TextCleanup {
    private typealias Rule = ([Token], String) -> [Cut]

    private struct Cut {
        let words: Range<Int>
        /// "It's odd, I don't know, I think…" keeps its comma. "Blue or, I don't know, green" doesn't.
        var keepsComma = false
    }

    public static func removeFillers(_ text: String) -> String {
        // In this order, because one rule can uncover work for the next: "I, um, I think".
        let rules: [Rule] = [hesitations, likes, youKnows, hedges, stutters, restarts]
        return rules.reduce(text) { text, rule in
            let tokens = Token.all(in: text)
            return remove(rule(tokens, text), from: text, tokens)
        }
    }

    private static func remove(_ cuts: [Cut], from text: String, _ tokens: [Token]) -> String {
        let removed = IndexSet(cuts.flatMap(\.words))
        if removed.isEmpty { return text }
        let keepsComma = Set(cuts.filter(\.keepsComma).map(\.words.lowerBound))
        var result = text
        // Backwards, so earlier positions in `result` stay valid.
        for run in removed.rangeView.reversed() {
            let first = tokens[run.lowerBound], last = tokens[run.upperBound - 1]
            let gap: String
            if first.startsSentence {
                gap = String(first.before)
            } else if last.endsSentence {
                gap = String(last.after)
            } else {
                let next = tokens[run.upperBound].word
                let wantsComma =
                    !last.commaAfter || keepsComma.contains(run.lowerBound)
                    || ["but", "so", "because", "which"].contains(next)
                gap = first.commaBefore && wantsComma ? ", " : " "
            }
            result.replaceSubrange(first.before.startIndex..<last.after.endIndex, with: gap)
        }
        return capitalizeSentences(result.trimmingCharacters(in: .whitespaces))
    }

    // MARK: "Um"

    private static let sounds: Set<String> = [
        "um", "umm", "ummm", "uh", "uhh", "uhm", "er", "erm", "ah", "ahh", "hmm", "mm", "mhm",
    ]

    private static func hesitations(_ tokens: [Token], _ text: String) -> [Cut] {
        tokens.indices.filter { sounds.contains(tokens[$0].word) && isLoose(tokens[$0]) }.map {
            Cut(words: $0..<$0 + 1)
        }
    }

    /// Not part of "uh-huh", and not quoted.
    static func isLoose(_ token: Token) -> Bool {
        (token.before + token.after).allSatisfy { " ,.!?…;:".contains($0) }
    }

    // MARK: "Like"

    private static func likes(_ tokens: [Token], _ text: String) -> [Cut] {
        fillerLikes(tokens, text).map { Cut(words: $0..<$0 + 1) }
    }

    // MARK: "You know"

    /// "You know, it's fine" and "more modern, you know." Not "you know the answer" or "do you know".
    private static func youKnows(_ tokens: [Token], _ text: String) -> [Cut] {
        let words = tokens.map(\.word)
        return tokens.indices.filter { i in
            guard words.has(["you", "know"], at: i) else { return false }
            let you = tokens[i], know = tokens[i + 1], previous = i > 0 ? words[i - 1] : ""
            // "If you know, you know."
            guard you.startsSentence || (you.commaBefore && previous != "know") || be.contains(previous) else {
                return false
            }
            return know.commaAfter || (you.commaBefore && know.endsSentence)
        }
        .map { Cut(words: $0..<$0 + 2) }
    }

    // MARK: "I don't know"

    /// A sentence can't end on these, so "I don't know" right after one means the speaker gave up on it.
    private static let unfinished: Set<String> = [
        "be", "is", "are", "was", "were", "the", "a", "an", "to", "of", "should", "would", "could", "can", "will",
        "must", "might", "have", "has", "for", "with", "in", "on", "at", "my", "your", "our", "their", "its", "it's",
        "just", "like",
    ]

    /// "I don't know, I think…" and "blue or, I don't know, green". Not when it answers a question, says what isn't
    /// known ("I don't know if…"), or comes last.
    private static func hedges(_ tokens: [Token], _ text: String) -> [Cut] {
        let words = tokens.map(\.word), phrases = [["i", "don't", "know"], ["i", "dunno"]]
        return tokens.indices.compactMap { i -> Cut? in
            guard let phrase = phrases.first(where: { words.has($0, at: i) }) else { return nil }
            let next = i + phrase.count, first = tokens[i], previous = i > 0 ? words[i - 1] : ""
            guard next < tokens.count, !first.before.contains("?") else { return nil }
            let hasPause = tokens[next - 1].commaAfter, hasOpinion = opinionLength(words, next) > 0

            if !first.startsSentence, hasPause || hasOpinion, unfinished.contains(previous) {
                let clause = restartedClause(tokens, words, before: i, after: next)
                return Cut(words: (clause ?? i)..<next, keepsComma: clause != nil || hasOpinion)
            }
            if hasPause, ["or", "and", "about", "maybe"].contains(previous) { return Cut(words: i..<next) }
            let isAside = first.startsSentence || first.commaBefore || ["but", "and", "so"].contains(previous)
            return hasOpinion && isAside ? Cut(words: i..<next, keepsComma: true) : nil
        }
    }

    /// "It should be I don't know, I think it should…": where the unfinished clause starts, if its words come
    /// straight back.
    private static func restartedClause(_ tokens: [Token], _ words: [String], before end: Int, after next: Int) -> Int?
    {
        let again = next + opinionLength(words, next)
        guard again + 1 < words.count else { return nil }
        var start = end - 1
        while start > 0, end - start < 8, !tokens[start].startsSentence, !tokens[start].commaBefore,
            !["and", "but", "so", "because"].contains(words[start - 1])
        {
            start -= 1
        }
        // "I think we should, I don't know, I guess we can wait."
        if subjects.contains(words[start]), subjects.contains(words[again]) { return start }
        let comesBack = (start..<end - 1).contains { words.has(Array(words[again...again + 1]), at: $0) }
        return comesBack ? start : nil
    }

    /// How many words "I think", "maybe" or "let's" takes up at `i`, or 0. What follows is only an opinion.
    private static func opinionLength(_ words: [String], _ i: Int) -> Int {
        if ["maybe", "probably", "perhaps", "let's"].contains(words[i]) { return 1 }
        let openings = [
            "i think", "i feel", "i guess", "i just", "i would", "i don't think", "i don't really", "i don't feel",
        ]
        return openings.contains { words.has($0.components(separatedBy: " "), at: i) } ? 2 : 0
    }

    // MARK: Words said twice

    /// Nobody says these twice on purpose, unlike "very very" or "no no".
    private static let neverDoubled: Set<String> = [
        "i", "we", "you", "he", "she", "they", "it", "the", "a", "an", "to", "of", "for", "with", "at", "and", "but",
        "if", "my", "your", "our", "this", "because", "when", "i'm", "it's", "we're", "you're", "they're", "there's",
    ]

    /// "The the", "can you make the, can you make the header smaller?" Not "I hate it, I hate it."
    private static func stutters(_ tokens: [Token], _ text: String) -> [Cut] {
        let words = tokens.map(\.word)
        return (1...6).flatMap { length in
            tokens.indices.filter { i in
                let again = i + length
                guard again + length <= words.count, isOneSentence(tokens[i..<again + length]) else { return false }
                let phrase = Array(words[i..<again])
                guard words.has(phrase, at: again), phrase.contains(where: neverDoubled.contains) else { return false }
                // "If it fits you, you should keep it."
                if length == 1 { return !(tokens[i].commaAfter && ["you", "it", "this"].contains(words[i])) }
                // "Again and again and again."
                return !tokens[again + length - 1].endsSentence && !(length == 2 && phrase.contains("and"))
            }
            .map { Cut(words: $0..<$0 + length) }
        }
    }

    /// "The settings page, it needs, I think the settings page needs to be simpler."
    private static func restarts(_ tokens: [Token], _ text: String) -> [Cut] {
        let words = tokens.map(\.word)
        return words.indices.compactMap { i in
            (i + 4..<max(i + 4, min(i + 9, words.count - 1))).first { again in
                words.has([words[i], words[i + 1]], at: again)
                    && ["i think", "i feel", "i guess", "i mean"].contains(
                        words[(again - 2)..<again].joined(separator: " "))
                    && isOneSentence(tokens[i..<again + 2])
            }
            .map { Cut(words: i..<$0) }
        }
    }

    private static func isOneSentence(_ tokens: ArraySlice<Token>) -> Bool {
        !tokens.dropFirst().contains { $0.startsSentence }
    }
}
