import Foundation

/// Where text is going, judged only by the name of the app in front.
public enum Place: Sendable, Equatable {
    case email, browser, document, chat, code, terminal, spreadsheet, other

    public init(appName: String?) {
        let name = (appName ?? "").lowercased()
        func isOne(of names: [String]) -> Bool { names.contains { name == $0 || name.hasPrefix($0 + " ") } }
        self = if isOne(of: ["mail", "gmail", "outlook", "microsoft outlook", "superhuman", "spark", "mimestream", "thunderbird", "airmail", "canary", "proton mail", "mailmate", "notion mail", "fastmail", "hey"]) { .email }
        else if isOne(of: ["safari", "google chrome", "chromium", "arc", "dia", "firefox", "microsoft edge", "brave browser", "opera", "vivaldi", "orion", "zen", "comet", "chatgpt atlas"]) { .browser }
        else if isOne(of: ["notes", "pages", "textedit", "microsoft word", "microsoft onenote", "bear", "ulysses", "craft"]) { .document }
        else if isOne(of: ["messages", "slack", "whatsapp", "telegram", "signal", "discord", "microsoft teams", "messenger", "google chat", "beeper", "facetime"]) { .chat }
        else if isOne(of: ["xcode", "code", "visual studio code", "cursor", "windsurf", "zed", "sublime text", "nova", "intellij idea", "webstorm", "pycharm", "android studio", "t3 code", "codex", "claude code", "conductor", "opencode", "antigravity", "kiro", "trae"]) { .code }
        else if isOne(of: ["terminal", "iterm", "iterm2", "ghostty", "warp", "kitty", "alacritty", "wezterm", "hyper", "herdr"]) { .terminal }
        else if isOne(of: ["microsoft excel", "numbers"]) { .spreadsheet }
        else { .other }
    }

    /// Chat stays short and code stays as spoken, so those only get the line breaks you ask for.
    var formatsItself: Bool { [.email, .browser, .document, .other].contains(self) }
    /// Documents number lists on their own as you type, which would number them twice.
    var takesLists: Bool { formatsItself && self != .document }
}

/// Line breaks: spoken ones, email greetings and sign-offs, lists and paragraphs.
/// Everything here is a rule. The AI only suggests where paragraphs start, and never supplies the words.
public struct Layout: Equatable, Sendable {
    public struct Block: Equatable, Sendable {
        public var text: String
        /// The line breaks before this block.
        public var lead: String
        /// Greetings, sign-offs and list items are finished. Everything else still needs cleaning up.
        public var isFinished = false
        /// Long enough that the topic could change along the way.
        public var wantsParagraphs = false
    }
    public private(set) var blocks: [Block] = []

    public static let longBody = 25
    private static let paragraph = "\n\n"

    /// With `automatic` off, only spoken line breaks are used.
    public init(_ text: String, for place: Place, automatic: Bool = true) {
        var parts = Self.spokenBreaks(text)
        let automatic = automatic && place.formatsItself
        var greeting: String?, signOff: String?

        if automatic {
            // "Thanks, new line, Zander" is one sign-off.
            if parts.count > 1, let name = parts.last?.text, case let before = parts[parts.count - 2],
               let end = Layout.sentences(of: before.text).last, let bye = Self.splitSignOff(end + " " + name, recipient: nil), bye.rest.isEmpty, bye.signOff.contains("\n") {
                parts.removeLast()
                parts[parts.count - 1].text += " " + name
            }
            let count = TextCleanup.words(text).count
            let start = parts.firstIndex { !$0.text.isEmpty }
            let hello = start.flatMap { Self.splitGreeting(parts[$0].text) }
            let bye = parts.last.flatMap { Self.splitSignOff($0.text, recipient: hello?.greeting) }
            let isEmail = place == .email
                ? hello != nil || bye != nil
                : hello != nil && (bye != nil || count >= (place == .browser ? 20 : Self.longBody))
            if isEmail {
                if let start, let hello { greeting = hello.greeting; parts[start].text = hello.rest }
                // Taken again, because the greeting and sign-off can be in the same part.
                if bye != nil, let last = parts.last, let bye = Self.splitSignOff(last.text, recipient: greeting) {
                    signOff = bye.signOff; parts[parts.count - 1].text = bye.rest
                }
            }
        }

        if let greeting { blocks.append(Block(text: greeting, lead: "", isFinished: true)) }
        for (n, part) in parts.enumerated() where !part.text.isEmpty {
            let lead = n == 0 || (greeting != nil && blocks.count == 1) ? (greeting == nil ? "" : Self.paragraph) : part.lead
            let list = automatic && place.takesLists ? Self.splitList(part.text) : nil
            if let list {
                if !list.intro.isEmpty { blocks.append(Block(text: list.intro, lead: lead)) }
                for (i, item) in list.items.enumerated() {
                    blocks.append(Block(text: "\(i + 1). " + item, lead: i > 0 ? "\n" : list.intro.isEmpty ? lead : "\n", isFinished: true))
                }
                if !list.rest.isEmpty { blocks.append(Block(text: list.rest, lead: Self.paragraph)) }
            } else { blocks.append(Block(text: part.text, lead: lead)) }
        }
        // "New paragraph" said at the very start or end still counts.
        if greeting == nil, let first = parts.first, first.text.isEmpty, !blocks.isEmpty { blocks[0].lead = parts.count > 1 ? parts[1].lead : "" }
        if signOff == nil, let last = parts.last, last.text.isEmpty { blocks.append(Block(text: "", lead: last.lead, isFinished: true)) }
        if let signOff { blocks.append(Block(text: signOff, lead: blocks.isEmpty ? "" : Self.paragraph, isFinished: true)) }

        if automatic {
            for i in blocks.indices where !blocks[i].isFinished {
                blocks[i].wantsParagraphs = TextCleanup.words(blocks[i].text).count >= Self.longBody && Self.sentences(of: blocks[i].text).count >= 3
            }
        }
        // "Hey Sam can you…" needs its comma wherever it goes.
        if greeting == nil, let i = blocks.firstIndex(where: { !$0.isFinished }), place != .code, place != .terminal,
           let hello = Self.splitGreeting(blocks[i].text), hello.greeting.contains(" "), !hello.rest.isEmpty,
           blocks[i].text.hasPrefix(hello.greeting.dropLast() + " ") {
            blocks[i].text.insert(",", at: blocks[i].text.index(blocks[i].text.startIndex, offsetBy: hello.greeting.count - 1))
        }
    }

    public func joined(_ texts: [String]) -> String {
        zip(blocks, texts).reduce(into: "") { $0 += $1.0.lead + $1.1 }
    }

    // MARK: "New line" and "new paragraph"

    /// "Add a new line of products" is a sentence, not a command. A command stands alone: there's a pause or
    /// the start of a sentence before it, or nothing that makes it part of a phrase around it.
    static func spokenBreaks(_ text: String) -> [(text: String, lead: String)] {
        let command = try! NSRegularExpression(pattern: #"(?i)(^|[.!?,;:…]\s*|\s)(?:new ?line|next line|line break|(?:start a )?new paragraph|next paragraph)\b([.!?,;:…]*)(?=\s|$)"#)
        let s = text as NSString
        var parts: [(text: String, lead: String)] = [], from = 0, lead = ""
        for m in command.matches(in: text, range: NSRange(location: 0, length: s.length)) {
            let before = s.substring(with: m.range(at: 1)), after = s.substring(with: m.range(at: 2))
            let pausedBefore = m.range.location == 0 || !before.trimmingCharacters(in: .whitespaces).isEmpty
            guard pausedBefore, !after.isEmpty || m.range.upperBound == s.length || s.substring(from: m.range.upperBound).dropFirst().first?.isUppercase == true else { continue }
            let end = before.trimmingCharacters(in: .whitespaces)
            parts.append((finish(s.substring(with: NSRange(location: from, length: m.range.location - from)), with: end), lead))
            lead = s.substring(with: m.range).localizedCaseInsensitiveContains("paragraph") ? paragraph : "\n"
            from = m.range.upperBound
        }
        parts.append((capitalized(s.substring(from: from).trimmingCharacters(in: .whitespaces)), lead))
        return parts
    }

    /// A comma before "new line" was only the pause, unless it ends a greeting or sign-off.
    private static func finish(_ text: String, with end: String) -> String {
        let t = text.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? "" : capitalized(t + (end == ";" ? "," : end))
    }

    private static func capitalized(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    // MARK: Emails

    private static let name = #"(?:(?!I\b|I['’])\p{Lu}[\p{L}'’.-]*[\p{L}])"#
    private static let hello = try! NSRegularExpression(pattern:
        #"^(?:(?i:um|uh|so|okay|ok)[,.]?\s+)*((?i:hi|hey|hello|dear|good morning|good afternoon|good evening)(?:,?\s+(?:(?i:there|everyone|everybody|all|team|folks|guys)|(?:(?:Dr|Mr|Mrs|Ms|Prof)\.?\s+)?"# + name + #"(?:\s+(?:and\s+)?"# + name + #"){0,2}))?)([,.!:]|\s+[-–—])?(?=\s|$)"#)

    static func splitGreeting(_ text: String) -> (greeting: String, rest: String)? {
        let s = text as NSString
        guard let m = hello.firstMatch(in: text, range: NSRange(location: 0, length: s.length)) else { return nil }
        let words = s.substring(with: m.range(at: 1)).replacingOccurrences(of: ",", with: ""), mark = m.range(at: 2).location == NSNotFound ? "" : s.substring(with: m.range(at: 2))
        // "Hello world is a program" and a bare "Hey" aren't greetings unless there's a pause after them.
        let rest = s.substring(from: m.range.upperBound).trimmingCharacters(in: .whitespaces)
        if mark.isEmpty, !rest.isEmpty {
            let next = TextCleanup.words(rest).first ?? ""
            if !words.contains(" ") || ["is", "was", "has", "had", "are", "were"].contains(next) || words.lowercased() == "good morning" { return nil }
        }
        return (capitalized(words) + (mark == "!" ? "!" : ","), capitalized(rest))
    }

    private static let bye = try! NSRegularExpression(pattern:
        #"(?:^|(?<=[.!?,…])\s+)((?i:(?:many |warm |best |kind |kindest |warmest )?(?:thanks|regards|wishes)|thank you|thanks (?:again|so much|a lot|in advance)|thank you (?:again|so much|very much|in advance)|best|all the best|cheers|sincerely|yours truly|yours sincerely|respectfully|talk soon|speak soon|take care|love))([,.!]?)(?:\s+("# + name + #"(?:\s+"# + name + #"){0,2}))?[.!,?]?$"#)

    static func splitSignOff(_ text: String, recipient: String?) -> (rest: String, signOff: String)? {
        let s = text as NSString
        guard let m = bye.firstMatch(in: text, range: NSRange(location: 0, length: s.length)) else { return nil }
        let words = s.substring(with: m.range(at: 1)), mark = s.substring(with: m.range(at: 2))
        let signer = m.range(at: 3).location == NSNotFound ? nil : s.substring(with: m.range(at: 3))
        let isThanks = words.lowercased().contains("thank")
        // "Thanks, Sarah" in an email to Sarah is part of the message.
        if let signer, let recipient, TextCleanup.words(recipient).contains(TextCleanup.words(signer).first ?? "") { return nil }
        if signer == nil, ["love", "best", "cheers"].contains(words.lowercased()), mark.isEmpty { return nil }
        var rest = s.substring(to: m.range.location).trimmingCharacters(in: .whitespaces)
        if rest.hasSuffix(",") { rest = rest.dropLast() + "." }
        let sign = signer.map { ",\n" + $0 } ?? (isThanks ? (mark == "," || mark.isEmpty ? "." : mark) : ",")
        return (rest, capitalized(words) + sign)
    }

    // MARK: Lists

    private static let ordinals = [["first", "firstly", "number one", "number 1", "one"], ["second", "secondly", "number two", "number 2", "two"], ["third", "thirdly", "number three", "number 3", "three"],
                                   ["fourth", "fourthly", "number four", "number 4", "four"], ["fifth", "number five", "number 5", "five"], ["sixth", "number six", "number 6", "six"], ["seventh", "number seven", "number 7", "seven"]]

    /// "First milk, second eggs, and third some bread." needs at least three items, each after a pause.
    /// "The first is the price" isn't a list item.
    static func splitList(_ text: String) -> (intro: String, items: [String], rest: String)? {
        let s = text as NSString
        for style in 0..<5 {
            var marks: [NSRange] = [], from = 0
            for words in ordinals where style < words.count {
                let pattern = #"(?i)(?:^|[.!?,:;]\s+)(?:and\s+|then\s+|and then\s+)?"# + words[style] + #"\b[,:.]?\s+(?!(?:of|is|was|thing|one|time|day|week|month|quarter|half|person|option|reason|i['’]d say|or|and|to|hundred|thousand|percent)\b)"#
                guard let r = try? NSRegularExpression(pattern: pattern).rangeOfFirstMatch(in: text, range: NSRange(location: from, length: s.length - from)), r.location != NSNotFound else { break }
                marks.append(r); from = r.upperBound
            }
            guard marks.count >= 3 else { continue }
            var items: [String] = [], rest = ""
            for (i, m) in marks.enumerated() {
                var item = s.substring(with: NSRange(location: m.upperBound, length: (i + 1 < marks.count ? marks[i + 1].location : s.length) - m.upperBound))
                if i + 1 == marks.count, let end = item.range(of: #"[.!?](?=\s)"#, options: .regularExpression) {
                    rest = item[end.upperBound...].trimmingCharacters(in: .whitespaces)
                    item = String(item[..<end.lowerBound])
                }
                items.append(TextCleanup.removeFillers(capitalized(item.trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:")))))
            }
            guard items.allSatisfy({ !$0.isEmpty }) else { continue }
            var intro = s.substring(to: marks[0].location).trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:"))
            if !intro.isEmpty { intro += ":" }
            return (intro, items, rest)
        }
        return nil
    }

    // MARK: Paragraphs

    /// Puts paragraph breaks into `text` where the AI put them in its own version. Only the positions are used,
    /// so it doesn't matter if the AI also changed some words. Breaks only go between sentences.
    /// Nil means the answer is no use. A short text can come back as one paragraph, but a long one shouldn't.
    public static func copyParagraphs(from ai: String, to text: String) -> String? {
        let paragraphs = ai.components(separatedBy: .newlines).map(TextCleanup.words).filter { !$0.isEmpty }
        let sentences = sentences(of: text)
        guard !paragraphs.isEmpty, sentences.count > 1 else { return nil }
        let match = TextCleanup.alignment(sentences.flatMap(TextCleanup.words), paragraphs.flatMap { $0 })
        // The model sometimes stops halfway. Then it says nothing about where the rest should break.
        guard match.count(where: { $0 != nil }) * 10 >= match.count * 6 else { return nil }
        let owner = paragraphs.enumerated().flatMap { n, words in words.map { _ in n } }
        var position = 0, current = 0, out = ""
        for (i, sentence) in sentences.enumerated() {
            let count = TextCleanup.words(sentence).count
            // A sentence belongs to the paragraph that most of its words ended up in.
            let homes = match[position..<position + count].compactMap { $0.map { owner[$0] } }
            let home = Dictionary(grouping: homes, by: { $0 }).max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }?.key ?? current
            if i > 0 { out += home > current ? paragraph : " " }
            current = max(current, home)
            out += sentence
            position += count
        }
        return out.contains(paragraph) || match.count < 80 ? out : nil
    }

    private static let topicChange = #"^(?i:as for|also|separately|anyway|another thing|one more thing|on (?:the|a|another) \w+ (?:side|note|front)|on a separate note|in other news|next|finally|lastly|regarding|while you're)\b"#

    /// Without the AI: a new paragraph when a sentence announces another topic, or after three sentences.
    public static func simpleParagraphs(_ text: String) -> String {
        let all = sentences(of: text)
        var out = "", length = 0
        for (i, sentence) in all.enumerated() {
            let announced = length >= 2 && sentence.range(of: topicChange, options: .regularExpression) != nil
            let breaks = announced || (length >= 3 && all.count - i >= 2)
            if i > 0 { out += breaks ? paragraph : " " }
            length = breaks ? 1 : length + 1
            out += sentence
        }
        return out
    }

    static func sentences(of text: String) -> [String] {
        var out: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { s, _, _, _ in
            if let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { out.append(s) }
        }
        return out
    }
}
