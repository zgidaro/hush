import AppKit
import Carbon.HIToolbox
import HushCore

/// Types text at the cursor. It never reads the screen, the clipboard or the app being typed into.
/// All it knows about that app is its name.
@MainActor
enum Typist {
    private(set) static var isTyping = false
    private static var lastTyped: (keys: UInt32, clicks: UInt32, app: pid_t?, endedLine: Bool)?

    static var isAllowed: Bool { CGPreflightPostEventAccess() || AXIsProcessTrusted() }

    /// A password field is focused somewhere.
    static var isPasswordField: Bool { IsSecureEventInputEnabled() }

    static var keyCount: UInt32 { CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown) }
    private static var clickCount: UInt32 { CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDown) }
    private static var frontApp: pid_t? { NSWorkspace.shared.frontmostApplication?.processIdentifier }

    static var lineBreaksAreSafe: Bool { Layout.lineBreaksAreSafe(inAppNamed: NSWorkspace.shared.frontmostApplication?.localizedName) }

    static func type(_ text: String) async {
        isTyping = true
        defer { isTyping = false }
        // Two dictations in a row, with nothing typed or clicked in between, need a space between them.
        let continues = lastTyped.map { $0.keys == keyCount && $0.clicks == clickCount && $0.app == frontApp && !$0.endedLine } ?? false
        let source = CGEventSource(stateID: .privateState)

        let newline = newlineModifier, text = newline == nil ? text.split(whereSeparator: \.isNewline).joined(separator: " ") : text

        for piece in pieces(of: (continues && text.first?.isNewline != true ? " " : "") + text) {
            let isNewline = piece == "\n", units = Array((isNewline ? "\r" : piece).utf16)  // Native apps ignore Return without its character.
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: isNewline ? CGKeyCode(kVK_Return) : 0, keyDown: down) else { continue }
                event.flags = isNewline ? newline ?? [] : []  // You may still be holding the trigger key.
                event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                event.post(tap: .cghidEventTap)
            }
            try? await Task.sleep(for: .milliseconds(isNewline ? 12 : 4))
        }
        try? await Task.sleep(for: .milliseconds(80))
        lastTyped = (keyCount, clickCount, frontApp, text.last?.isNewline == true)
    }

    /// Return alone sends the message in most chat boxes, so it's never pressed on its own: ⇧Return adds a line
    /// without sending, and ⌥Return does the same in Messages and in Hush. Nil means a line break isn't safe here,
    /// because it would run a command or jump to another cell.
    private static var newlineModifier: CGEventFlags? {
        guard lineBreaksAreSafe else { return nil }
        let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        return id == "com.apple.MobileSMS" || id == Bundle.main.bundleIdentifier ? .maskAlternate : .maskShift
    }

    /// Line breaks are separate, because each one is a key press. macOS accepts up to 20 UTF-16 units per event. Emoji and accented letters are kept whole.
    static func pieces(of text: String) -> [String] {
        text.reduce(into: [String]()) { parts, ch in
            if ch != "\n", let last = parts.last, last != "\n", last.utf16.count + ch.utf16.count <= 20 { parts[parts.count - 1].append(ch) }
            else { parts.append(String(ch)) }
        }
    }

    /// Replaces the clipboard, on this Mac only: it isn't shared with your other devices.
    static func copy(_ text: String) {
        NSPasteboard.general.prepareForNewContents(with: .currentHostOnly)
        NSPasteboard.general.setString(text, forType: .string)
    }
}
