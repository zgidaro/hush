import Foundation

/// Finds the parts of a message: spoken line breaks, greetings, sign-offs and lists.
extension Layout {
    private static func regex(_ pattern: String) -> NSRegularExpression { try! NSRegularExpression(pattern: pattern) }

    // MARK: "New line" and "new paragraph"

    typealias Part = (text: String, lead: String)

    private static let command = regex(
        #"(?i)(^|[.!?,;:…]\s*|\s)"#
            + #"(?:new ?line|next line|line break|(?:start a )?new paragraph|next paragraph)\b([.!?,;:…]*)(?=\s|$)"#)

    /// "Add a new line of products" is a sentence, not a command. A command stands alone: there's a pause
    /// before it, and a pause or the start of a sentence after it.
    static func spokenBreaks(in text: String) -> [Part] {
        let string = text as NSString
        var parts: [Part] = [], start = 0, lead = ""
        for match in Match.all(command, in: text) {
            let pause = (match[1] ?? "").trimmingCharacters(in: .whitespaces)
            let pausedBefore = match.range.location == 0 || !pause.isEmpty
            let pausedAfter =
                match[2]?.isEmpty == false || match.after.isEmpty
                || match.after.dropFirst().first?.isUppercase == true
            guard pausedBefore, pausedAfter else { continue }

            let range = NSRange(location: start, length: match.range.location - start)
            let said = string.substring(with: range).trimmingCharacters(in: .whitespaces)
            let end = pause == ";" ? "," : pause
            parts.append((said.isEmpty ? "" : said.capitalizedFirst + end, lead))
            lead = match.whole.localizedCaseInsensitiveContains("paragraph") ? newParagraph : newLine
            start = match.range.upperBound
        }
        let rest = string.substring(from: start).trimmingCharacters(in: .whitespaces)
        return parts + [(rest.capitalizedFirst, lead)]
    }

    // MARK: Emails

    /// Takes the greeting and sign-off out of `parts` if this is laid out like an email.
    static func takeEnvelope(from parts: inout [Part]) -> (greeting: String?, signOff: String?) {
        joinSplitSignOff(in: &parts)
        let last = parts.count - 1
        let start = parts.firstIndex { !$0.text.isEmpty }
        let hello = start.flatMap { splitGreeting(parts[$0].text) }
        let bye = splitSignOff(parts[last].text, recipient: hello?.greeting)

        // "Hey, can you fix this?" greets nobody in particular, so it needs a signature too.
        let isOnlyGreeting = hello?.rest.isEmpty == true && parts.count == 1
        let greetsSomeone = hello?.greeting.contains(" ") == true && !isOnlyGreeting
        let isSigned = bye.map { $0.isSigned && !$0.rest.isEmpty } ?? false
        guard greetsSomeone || isSigned else { return (nil, nil) }

        if let start, let hello { parts[start].text = hello.rest }
        // Split again, because the greeting and sign-off can be in the same part.
        guard bye != nil, let bye = splitSignOff(parts[last].text, recipient: hello?.greeting) else {
            return (hello?.greeting, nil)
        }
        parts[last].text = bye.rest
        return (hello?.greeting, bye.signOff)
    }

    /// "Thanks, new line, Zander" is one sign-off.
    private static func joinSplitSignOff(in parts: inout [Part]) {
        guard parts.count > 1, let name = parts.last?.text,
            let end = parts[parts.count - 2].text.sentences.last,
            let bye = splitSignOff(end + " " + name, recipient: nil), bye.rest.isEmpty, bye.isSigned
        else { return }
        parts.removeLast()
        parts[parts.count - 1].text += " " + name
    }

    private static let name = #"(?:(?!I\b|I['’])\p{Lu}[\p{L}'’.-]*[\p{L}])"#

    private static let hello = regex(
        #"^(?:(?i:um|uh|so|okay|ok)[,.]?\s+)*"#
            + #"((?i:hi|hey|hello|dear|good morning|good afternoon|good evening)"#
            + #"(?:,?\s+(?:(?i:there|everyone|everybody|all|team|folks|guys)"#
            + #"|(?:(?:Dr|Mr|Mrs|Ms|Prof)\.?\s+)?\#(name)(?:\s+(?:and\s+)?\#(name)){0,2}))?)"#
            + #"([,.!:]|\s+[-–—])?(?=\s|$)"#)

    static func splitGreeting(_ text: String) -> (greeting: String, rest: String)? {
        guard let match = Match(hello, in: text), let said = match[1] else { return nil }
        let greeting = said.replacingOccurrences(of: ",", with: "")
        let rest = match.after.trimmingCharacters(in: .whitespaces)
        // "Hello world is a program" and a bare "Hey" aren't greetings unless there's a pause after them.
        if match[2] == nil, !rest.isEmpty {
            let isSubject = ["is", "was", "has", "had", "are", "were"].contains(rest.words.first)
            if isSubject || !greeting.contains(" ") || greeting.lowercased() == "good morning" { return nil }
        }
        return (greeting.capitalizedFirst + (match[2] == "!" ? "!" : ","), rest.capitalizedFirst)
    }

    private static let bye = regex(
        #"(?:^|(?<=[.!?,…])\s+)"#
            + #"((?i:(?:many |warm |best |kind |kindest |warmest )?(?:thanks|regards|wishes)"#
            + #"|thank you|thanks (?:again|so much|a lot|in advance)"#
            + #"|thank you (?:again|so much|very much|in advance)"#
            + #"|best|all the best|cheers|sincerely|yours truly|yours sincerely|respectfully"#
            + #"|talk soon|speak soon|take care|love))"#
            + #"([,.!]?)(?:\s+(\#(name)(?:\s+\#(name)){0,2}))?[.!,?]?$"#)

    static func splitSignOff(_ text: String, recipient: String?) -> (rest: String, signOff: String, isSigned: Bool)? {
        guard let match = Match(bye, in: text), let words = match[1] else { return nil }
        let signer = match[3], mark = match[2] ?? ""
        if let signer {
            // "Thanks, Sarah" in an email to Sarah is part of the message.
            if let recipient, recipient.words.contains(signer.words.first ?? "") { return nil }
        } else if mark.isEmpty, ["love", "best", "cheers"].contains(words.lowercased()) {
            return nil
        }

        var rest = match.before.trimmingCharacters(in: .whitespaces)
        if rest.hasSuffix(",") { rest = rest.dropLast() + "." }
        let end =
            if let signer {
                ",\n" + signer
            } else if words.lowercased().contains("thank") {
                mark == "!" ? "!" : "."
            } else {
                ","
            }
        return (rest, words.capitalizedFirst + end, signer != nil)
    }

    // MARK: Lists

    typealias List = (intro: String, items: [String], rest: String)

    private static let listMarkers = [
        ["first", "second", "third", "fourth", "fifth", "sixth", "seventh"],
        ["firstly", "secondly", "thirdly", "fourthly", "fifthly", "sixthly", "seventhly"],
        ["number one", "number two", "number three", "number four", "number five", "number six", "number seven"],
        ["number 1", "number 2", "number 3", "number 4", "number 5", "number 6", "number 7"],
        ["one", "two", "three", "four", "five", "six", "seven"],
    ].map { $0.map(listMarker) }

    /// A marker comes after a pause. "The first is the price" isn't a list item.
    private static func listMarker(_ word: String) -> NSRegularExpression {
        regex(
            #"(?i)(?:^|[.!?,:;]\s+)(?:and\s+|then\s+|and then\s+)?"# + word + #"\b[,:.]?\s+"#
                + #"(?!(?:of|is|was|thing|one|time|day|week|month|quarter|half|person|option|reason|i['’]d say"#
                + #"|or|and|to|hundred|thousand|percent)\b)"#)
    }

    /// "First milk, second eggs, and third some bread." It takes at least three items to make a list.
    static func splitList(_ text: String) -> List? {
        listMarkers.lazy.compactMap { splitList(text, markers: $0) }.first
    }

    private static func splitList(_ text: String, markers: [NSRegularExpression]) -> List? {
        let string = text as NSString, separators = CharacterSet(charactersIn: " ,.;:")
        var found: [NSRange] = []
        for marker in markers {
            let start = found.last?.upperBound ?? 0
            let range = marker.rangeOfFirstMatch(
                in: text, range: NSRange(location: start, length: string.length - start))
            if range.location == NSNotFound { break }
            found.append(range)
        }
        guard found.count >= 3 else { return nil }

        let ends = found.dropFirst().map(\.location) + [string.length]
        var items = zip(found, ends).map { marker, end in
            string.substring(with: NSRange(location: marker.upperBound, length: end - marker.upperBound))
        }
        // The last item ends with its sentence. What comes after it is the rest of the message.
        var rest = ""
        if let last = items.last, let end = last.range(of: #"[.!?](?=\s)"#, options: .regularExpression) {
            rest = last[end.upperBound...].trimmingCharacters(in: .whitespaces)
            items[items.count - 1] = String(last[..<end.lowerBound])
        }
        items = items.map { TextCleanup.removeFillers($0.trimmingCharacters(in: separators).capitalizedFirst) }
        guard !items.contains("") else { return nil }

        let intro = string.substring(to: found[0].location).trimmingCharacters(in: separators)
        return (intro.isEmpty ? "" : intro + ":", items, rest)
    }
}

/// A regular expression match. Groups that took no part in it are nil.
private struct Match {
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
