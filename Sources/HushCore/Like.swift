import Foundation
import NaturalLanguage

/// Tells filler "like" from "like" with a meaning, by the words around it and what kind of words they are.
/// When no rule matches, it stays.
extension TextCleanup {
    static func fillerLikes(_ tokens: [Token], _ text: String) -> [Int] {
        let candidates = tokens.indices.filter { tokens[$0].word == "like" && isLoose(tokens[$0]) }
        if candidates.isEmpty { return [] }
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = text
        return candidates.filter { isFillerLike(tokens, $0, tagger) }
    }

    static let be: Set<String> = [
        "is", "are", "was", "were", "be", "been", "am", "it's", "that's", "he's", "she's", "i'm", "you're", "we're",
        "they're", "there's",
    ]
    static let subjects: Set<String> = [
        "i", "we", "you", "he", "she", "they", "it", "i'm", "we're", "you're", "he's", "she's", "they're", "it's",
        "that's", "there's", "i'll", "we'll", "you'll", "i've", "we've", "let's",
    ]
    /// "I like", "we don't like", "more like": after these it's never filler.
    private static let keepsLike: Set<String> = [
        "i", "we", "you", "they", "who", "don't", "doesn't", "didn't", "would", "wouldn't", "might", "i'd", "we'd",
        "you'd", "he'd", "she'd", "they'd", "really", "also", "still", "always", "never", "people", "everyone",
        "all", "more",
    ]
    private static let modals: Set<String> = ["can", "could", "should", "will", "must", "gonna"]
    private static let senses: Set<String> = ["look", "feel", "felt", "sound", "seem", "smell", "taste", "act", "work"]
    private static let openers: Set<String> = ["oh", "and", "but", "so", "then", "because", "well", "yeah", "okay"]
    private static let intensifiers: Set<String> = [
        "really", "so", "too", "super", "very", "pretty", "totally", "kind", "sort", "actually", "not", "never",
        "maybe", "probably", "literally", "basically", "more", "right",
    ]
    private static let amounts: Set<String> = [
        "bit", "lot", "few", "couple", "ton", "bunch", "hundred", "thousand", "million", "minute", "hour", "day",
        "week", "month", "year", "time",
    ]

    /// "Looks like", "I like it" and "tools like this" mean something. "It's like really slow" doesn't.
    private static func isFillerLike(_ tokens: [Token], _ i: Int, _ tagger: NLTagger) -> Bool {
        func word(_ i: Int) -> String { tokens.indices.contains(i) ? tokens[i].word : "" }
        func kind(_ i: Int) -> NLTag? {
            guard tokens.indices.contains(i) else { return nil }
            return tagger.tag(at: tokens[i].range.lowerBound, unit: .word, scheme: .lexicalClass).0
        }
        let like = tokens[i], previous = word(i - 1), next = word(i + 1), afterNext = word(i + 2)

        if like.commaAfter {
            return like.commaBefore || like.startsSentence || previous == "to" || openers.contains(previous)
        }
        if like.endsSentence { return false }

        let isOpener = like.startsSentence || openers.contains(previous)
        if isOpener { return startsNewThought(tokens, i, kind) }

        // "To like move the button", "can we like ship it". Not "to like it" or "to like cooking".
        let isAfterModal = modals.contains(previous) || (modals.contains(word(i - 2)) && subjects.contains(previous))
        if isAfterModal || previous == "to" || previous == "just" {
            let takesObject = [.determiner, .pronoun].contains(kind(i + 2)) && kind(i + 1) == .noun
            if next == "not" || ((kind(i + 1) == .verb || takesObject) && !next.hasSuffix("ing")) { return true }
        }

        // "It like crashed". Not "did it like".
        if ["it", "he", "she"].contains(previous), kind(i + 1) == .verb, !next.hasSuffix("ing") {
            return !["does", "did", "would", "make"].contains(word(i - 2))
        }

        // "Kids like", "words like".
        let followsPlural = kind(i - 1) == .noun && previous.hasSuffix("s") && !like.commaBefore
        if followsPlural || keepsLike.contains(previous) || senses.contains(where: previous.hasPrefix) {
            return false
        }
        if next == "like" { return true }
        if previous == "or" { return !["this", "that", "it"].contains(next) }

        // "Like really slow", "like five people", "like a bit smaller", "like every day".
        if intensifiers.contains(next) { return true }
        if ["a", "an", "every"].contains(next) {
            if amounts.contains(afterNext) || afterNext == "really" { return true }
            if afterNext == "little", word(i + 3) == "bit" || word(i + 3).hasSuffix("er") { return true }
        }
        if next == "all", afterNext == "the", word(i + 3) == "time" { return true }
        if kind(i + 1) == .number, next != "one", kind(i - 1) != .noun { return true }

        // "There's like no reason", "no like extra things", "a like bigger one". Not "a like button".
        if previous == "no" || previous == "there's" || (be.contains(previous) && word(i - 2) == "there") {
            return true
        }
        if ["a", "an", "the", "my", "your", "our"].contains(previous) { return kind(i + 1) != .noun }
        // "It's like broken". Not "it's like a toy" or "it's like new".
        if be.contains(previous) { return [.adjective, .verb, .adverb].contains(kind(i + 1)) && next != "new" }
        // "We need like a better way".
        if ["need", "needs", "want", "wants", "have", "has", "had", "got", "get", "add"].contains(previous) {
            return kind(i + 1) == .determiner || kind(i + 1) == .adjective
        }
        return kind(i - 1) == .verb && ["for", "from", "with", "at", "by", "about"].contains(next)
    }

    /// "Like this should be bigger", "so like what now". Not "like I said", "like we planned, it ships Friday" or
    /// "like the old one".
    private static func startsNewThought(_ tokens: [Token], _ i: Int, _ kind: (Int) -> NLTag?) -> Bool {
        let after = tokens[(i + 1)...].prefix(3), words = after.map(\.word)
        guard words.count >= 2, !tokens[i + 1].commaAfter else { return false }
        let startsSentence = tokens[i].startsSentence
        if ["if", "when", "what", "how", "why", "where", "for"].contains(words[0]) { return !startsSentence }
        let compares = [
            "say", "said", "says", "mentioned", "told", "discussed", "talked", "always", "do", "does", "did",
        ]
        if words.contains(where: compares.contains) { return false }
        if startsSentence, after.dropFirst().contains(where: \.commaAfter) { return false }
        if subjects.contains(words[0]) { return true }
        if ["this", "that", "the"].contains(words[0]) { return kind(i + 2) == .verb || kind(i + 3) == .verb }
        // "And like move it to the left."
        if !startsSentence, kind(i + 1) == .verb, !words[0].hasSuffix("ing") { return true }
        return intensifiers.contains(words[0])
    }
}
