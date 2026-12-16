import Foundation

/// Line breaks. What you said decides the layout, not the app: a message that starts with a greeting or ends with
/// your name is laid out like an email, and anything else stays one paragraph.
/// Everything here is a rule. The AI only suggests where paragraphs start, and never supplies the words.
public struct Layout {
    public struct Block {
        public var text: String
        /// The line breaks before this block.
        public var lead: String
        /// Greetings, sign-offs and list items are finished. Everything else still needs cleaning up.
        public var isFinished = false
        /// Long enough that the topic could change along the way.
        public var wantsParagraphs = false
    }
    public private(set) var blocks: [Block] = []

    static let newLine = "\n"
    static let newParagraph = "\n\n"

    /// In these, a line break would run a command or jump to another cell, so they never get one.
    private static let appsWithoutLineBreaks = [
        "terminal", "iterm", "iterm2", "ghostty", "warp", "kitty", "alacritty", "wezterm", "hyper", "herdr",
        "microsoft excel", "numbers",
    ]

    public static func lineBreaksAreSafe(inAppNamed name: String?) -> Bool {
        let name = (name ?? "").lowercased()
        return !appsWithoutLineBreaks.contains { name == $0 || name.hasPrefix($0 + " ") }
    }

    /// With `automatic` off, only spoken line breaks are used.
    public init(_ text: String, automatic: Bool = true) {
        var parts = Self.spokenBreaks(in: text)
        let (greeting, signOff) = automatic ? Self.takeEnvelope(from: &parts) : (nil, nil)
        let isEmail = greeting != nil || signOff != nil

        if let greeting { blocks.append(Block(text: greeting, lead: "", isFinished: true)) }
        for part in parts where !part.text.isEmpty {
            let followsGreeting = greeting != nil && blocks.count == 1
            let lead = followsGreeting ? Self.newParagraph : part.lead
            if isEmail, let list = Self.splitList(part.text) {
                blocks += Self.blocks(for: list, lead: lead)
            } else {
                blocks.append(Block(text: part.text, lead: lead))
            }
        }
        if let signOff {
            blocks.append(Block(text: signOff, lead: blocks.isEmpty ? "" : Self.newParagraph, isFinished: true))
        } else if let last = parts.last, last.text.isEmpty {
            // "New paragraph" said at the very end still counts.
            blocks.append(Block(text: "", lead: last.lead, isFinished: true))
        }

        guard isEmail else { return }
        for i in blocks.indices where !blocks[i].isFinished {
            blocks[i].wantsParagraphs = blocks[i].text.words.count >= 25 && blocks[i].text.sentences.count >= 3
        }
    }

    private static func blocks(for list: List, lead: String) -> [Block] {
        var blocks: [Block] = []
        if !list.intro.isEmpty { blocks.append(Block(text: list.intro, lead: lead)) }
        for (i, item) in list.items.enumerated() {
            let lead = blocks.isEmpty ? lead : newLine
            blocks.append(Block(text: "\(i + 1). \(item)", lead: lead, isFinished: true))
        }
        if !list.rest.isEmpty { blocks.append(Block(text: list.rest, lead: newParagraph)) }
        return blocks
    }

    /// The finished text. `texts` are the blocks' texts after cleaning up.
    public func joined(_ texts: [String]) -> String {
        zip(blocks, texts).map { $0.lead + $1 }.joined()
    }
}
