import Foundation

/// The words the AI is allowed to remove. Anything else it drops is put back.
extension TextCleanup {
    /// How many words before "no wait" the speaker could be taking back.
    static let correctionReach = 8

    /// `match` says where each word ended up in the AI's version, or nil if it was dropped.
    static func removableWords(_ tokens: [Token], _ match: [Int?]) -> Set<Int> {
        let words = tokens.map(\.word)
        var removable = fillerWords(tokens)
        removable.formUnion(stutters(words, match))
        removable.formUnion(restarts(words, match))
        for hedge in hedges(in: tokens) { removable.formUnion(hedgeWords(tokens, hedge)) }
        for marker in corrections(in: words) {
            removable.formUnion(max(0, marker.lowerBound - correctionReach)..<marker.upperBound)
        }
        return removable
    }

    // MARK: "like" and "you know"

    /// Words that say nothing when they open a sentence: "Okay, so the plan is…".
    private static let openers: Set<String> = ["so", "okay", "ok", "well", "oh", "right", "like"]

    /// Verbs and nouns that "like" belongs to: "looks like", "something like", "I'd like".
    private static let likePartners: Set<String> = [
        "look", "looks", "looked", "looking", "feel", "feels", "felt", "feeling", "sound", "sounds", "sounded",
        "sounding", "seem", "seems", "seemed", "smell", "smells", "taste", "tastes", "act", "acts", "acting", "acted",
        "works", "work", "behaves",
        "something", "anything", "nothing", "someone", "somebody", "things", "stuff", "words", "people", "more", "much",
        "exactly", "it", "one", "ones",
        "i", "you", "we", "they", "would", "i'd", "you'd", "we'd", "they'd", "he'd", "she'd", "don't", "didn't",
        "doesn't", "not", "really", "also", "to", "might", "may", "will", "do", "did",
    ]
    private static let beVerbs: Set<String> = [
        "is", "are", "was", "were", "be", "been", "being", "am", "it's", "that's", "he's", "she's", "i'm", "you're",
        "we're", "they're",
    ]
    private static let articles: Set<String> = [
        "a", "an", "the", "my", "your", "his", "her", "our", "their", "this", "that", "what", "when",
    ]
    /// "You know the answer" is a real statement. "You know, it's fine" isn't.
    private static let knowObjects: Set<String> = [
        "the", "a", "what", "that", "how", "who", "if", "why", "when", "where", "this", "him", "her", "them", "me",
        "my", "your", "about", "it", "nothing", "everything", "better",
    ]

    private static func fillerWords(_ tokens: [Token]) -> Set<Int> {
        var out = Set<Int>(), opening = true
        for (i, token) in tokens.enumerated() {
            if token.startsSentence { opening = true }
            switch token.word {
            case let word where isFiller(word): out.insert(i)
            case "like": if !likeHasMeaning(tokens, i) { out.insert(i) }
            case "you" where i + 1 < tokens.count && tokens[i + 1].word == "know":
                if !youKnowHasMeaning(tokens, i) { out.formUnion([i, i + 1]) }
            case let word where opening && openers.contains(word): out.insert(i)
            default: break
            }
            if !openers.contains(token.word), !out.contains(i) { opening = false }
        }
        return out
    }

    static func likeHasMeaning(_ tokens: [Token], _ i: Int) -> Bool {
        let like = tokens[i], next = i + 1 < tokens.count ? tokens[i + 1].word : ""
        if i == 0 || like.commaBefore || like.commaAfter || like.startsSentence { return false }
        // Two in a row: the first one is a stutter.
        if next == "like" { return false }
        let previous = tokens[i - 1].word
        return likePartners.contains(previous) || (beVerbs.contains(previous) && articles.contains(next))
    }

    /// `i` is the "you" in "you know".
    private static func youKnowHasMeaning(_ tokens: [Token], _ i: Int) -> Bool {
        let hasAsker =
            i > 0 && !tokens[i].commaBefore
            && ["do", "did", "if", "let", "don't", "as"].contains(tokens[i - 1].word)
        let hasObject =
            i + 2 < tokens.count && !tokens[i + 1].commaAfter && !tokens[i + 2].startsSentence
            && knowObjects.contains(tokens[i + 2].word)
        return hasAsker || hasObject
    }

    // MARK: Words said twice

    /// "the the", "I think I think". One copy has to survive.
    private static func stutters(_ words: [String], _ match: [Int?]) -> Set<Int> {
        var out = Set<Int>()
        for (first, second) in (1...longestStutter).flatMap(words.repeats) {
            if second.allSatisfy({ match[$0] != nil }) {
                out.formUnion(first)
            } else if first.allSatisfy({ match[$0] != nil }) {
                out.formUnion(second)
            }
        }
        return out
    }

    /// A phrase said again after a few words that went nowhere: "the settings page, it needs, I think the settings
    /// page needs…". One copy has to survive.
    private static func restarts(_ words: [String], _ match: [Int?]) -> Set<Int> {
        var out = Set<Int>()
        for (first, second) in restartedPhrases(words) {
            if second.allSatisfy({ match[$0] != nil }) {
                out.formUnion(first.lowerBound..<second.lowerBound)
            } else if first.allSatisfy({ match[$0] != nil }) {
                out.formUnion(first.upperBound..<second.upperBound)
                // A word in between that was kept stands in for the same word later on.
                for i in first.upperBound..<second.lowerBound where match[i] != nil {
                    let later = words[second.upperBound...].prefix(correctionReach).firstIndex(of: words[i])
                    if let later, match[later] == nil { out.insert(later) }
                }
            }
        }
        return out
    }

    /// Every word between the two copies has to come back too, so "the red one, the blue one" is left alone.
    private static func restartedPhrases(_ words: [String]) -> [(first: Range<Int>, second: Range<Int>)] {
        let empty: Set<String> = [
            "i", "it", "it's", "think", "feel", "guess", "like", "is", "that", "this", "just", "so", "well", "maybe",
        ]
        var out: [(first: Range<Int>, second: Range<Int>)] = []
        for i in words.indices {
            let reach = min(i + correctionReach, words.count - 2)
            for j in stride(from: i + 3, through: reach, by: 1) where words.has([words[i], words[i + 1]], at: j) {
                var length = 2
                while i + length < j, j + length < words.count, words[i + length] == words[j + length] { length += 1 }
                let between = words[(i + length)..<j], after = words[(j + length)...].prefix(correctionReach)
                if between.allSatisfy({ empty.contains($0) || after.contains($0) }) {
                    out.append((i..<i + length, j..<j + length))
                }
            }
        }
        return out
    }

    // MARK: "I don't know"

    /// The unfinished sentence can go, and so can the words that start it again. The AI keeps one of the two.
    private static func hedgeWords(_ tokens: [Token], _ hedge: Hedge) -> Range<Int> {
        guard hedge.abandons else { return hedge.range }
        let sentence = tokens[..<hedge.range.lowerBound].lastIndex { $0.startsSentence } ?? 0
        let start = max(sentence, hedge.range.lowerBound - correctionReach)
        let unfinished = tokens[start..<hedge.range.lowerBound].map(\.word)
        var end = hedge.range.upperBound + openingLength(tokens, hedge.range.upperBound)
        while end < tokens.count, unfinished.contains(tokens[end].word) { end += 1 }
        return start..<end
    }
}
