import Foundation

/// A word and when it was said, in seconds.
public struct HeardWord: Equatable, Sendable {
    public var text: String
    public var start: Double
    public var end: Double

    public init(_ text: String, start: Double, end: Double) {
        self.text = text
        self.start = start
        self.end = end
    }
}

/// Turns what was heard on both sides of a meeting into one conversation.
extension Meeting {
    /// A pause this long ends a line, so the other person's answer can go in between.
    private static let pause = 0.8

    public static func lines(_ speaker: Speaker, from words: [HeardWord]) -> [Line] {
        words.reduce(into: []) { lines, word in
            if let last = lines.last, word.start - last.end < pause {
                lines[lines.count - 1].text += " " + word.text
                lines[lines.count - 1].end = max(last.end, word.end)
            } else {
                lines.append(Line(speaker, start: word.start, end: word.end, text: word.text))
            }
        }
    }

    /// Nothing came from the Mac's sound, so everyone was in the room and your microphone heard them all.
    public var isInPerson: Bool { !lines.contains { $0.speaker == .them } }

    /// Both sides in the order they spoke, without what your microphone picked up from the speakers.
    public var conversation: [Line] {
        let theirs = lines.filter { $0.speaker == .them }.sorted { $0.start < $1.start }
        let mine = lines.filter { $0.speaker == .me }.flatMap { Self.removeEcho(of: theirs, from: $0) }
        return (mine + theirs).sorted { $0.start < $1.start }.reduce(into: []) { turns, line in
            if let last = turns.last, last.speaker == line.speaker, line.start - last.end < 4, last.text.count < 500 {
                turns[turns.count - 1].text += " " + line.text
                turns[turns.count - 1].end = max(last.end, line.end)
            } else {
                turns.append(line)
            }
        }
    }

    /// Without headphones, your microphone hears the others too. Words of yours are an echo if they said the same
    /// ones, in the same order, at the same moment. What's left is what you said in between.
    private static func removeEcho(of theirs: [Line], from line: Line) -> [Line] {
        let nearby = theirs.filter { $0.start < line.end + 1.5 && $0.end > line.start - 1.5 }
        let tokens = Token.all(in: line.text)
        guard !tokens.isEmpty, !nearby.isEmpty else { return [line] }
        let match = tokens.map(\.word).alignment(with: nearby.flatMap { Token.all(in: $0.text).map(\.word) })
        // You can both say "I think" at once, so it takes three words in a row.
        let shortest = 3
        var mine = IndexSet(integersIn: tokens.indices), first = 0
        for i in tokens.indices {
            if i > 0, match[i] == nil || match[i - 1] == nil || match[i]! != match[i - 1]! + 1 { first = i }
            if match[i] != nil, i - first + 1 >= shortest { mine.remove(integersIn: first...i) }
        }
        // Most of a short line: an echo that was heard slightly differently.
        let missed = IndexSet(tokens.indices.filter { match[$0] == nil })
        if Double(missed.count) <= Double(tokens.count) * 0.3,
            !missed.rangeView.contains(where: { $0.count >= shortest })
        {
            return []
        }
        if mine.count == tokens.count { return [line] }
        // One or two words between echoes are usually the echo, misheard.
        return mine.rangeView.filter { $0.count >= shortest }.map { run in
            let first = tokens[run.lowerBound], last = tokens[run.upperBound - 1]
            let punctuation = last.after.prefix { !$0.isWhitespace }
            let perWord = (line.end - line.start) / Double(tokens.count)
            return Line(
                line.speaker,
                start: line.start + perWord * Double(run.lowerBound),
                end: line.start + perWord * Double(run.upperBound),
                text: String(line.text[first.range.lowerBound..<punctuation.endIndex]))
        }
    }
}

/// One side of a meeting while it's being recorded. Takes sound as it arrives and hands it out in pieces that are
/// ready to transcribe.
public struct LiveAudio {
    public struct Piece: Equatable, Sendable {
        /// In seconds from the start of the meeting.
        public let start: Double
        public let samples: [Float]
    }

    private let rate: Int
    private var waiting: [Float] = []
    /// How many samples came before `waiting`.
    private var handedOut = 0

    public init(rate: Int = 16_000) { self.rate = rate }

    /// `elapsed` is how long the meeting has been going. If sound went missing, as when you switch headphones,
    /// silence takes its place, so the two sides stay in step.
    public mutating func add(_ samples: [Float], elapsed: Double) {
        let missing = Int(elapsed * Double(rate)) - handedOut - waiting.count - samples.count
        if missing > rate / 2 { waiting += [Float](repeating: 0, count: missing) }
        waiting += samples
    }

    /// The pieces that are long enough to transcribe, cut at pauses. At the end, `isFinal` gets the rest.
    public mutating func take(isFinal: Bool = false) -> [Piece] {
        var parts = AudioSplitter.split(waiting, rate: rate, shortest: 8, longest: 16).map(Array.init)
        let rest = isFinal ? [] : parts.removeLast()
        waiting = rest
        return parts.filter { !$0.isEmpty }.map { part in
            defer { handedOut += part.count }
            return Piece(start: Double(handedOut) / Double(rate), samples: part)
        }
    }
}
