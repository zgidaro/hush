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
    private static var clickCount: UInt32 {
        CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDown)
    }
    private static var frontApp: pid_t? { NSWorkspace.shared.frontmostApplication?.processIdentifier }

    static var lineBreaksAreSafe: Bool {
        Layout.lineBreaksAreSafe(inAppNamed: NSWorkspace.shared.frontmostApplication?.localizedName)
    }

    static func type(_ text: String) async {
        isTyping = true
        defer { isTyping = false }
        let newline = newlineModifier
        var text = newline == nil ? text.split(whereSeparator: \.isNewline).joined(separator: " ") : text
        if continuesLastDictation, text.first?.isNewline != true { text = " " + text }

        let source = CGEventSource(stateID: .privateState)
        for piece in pieces(of: text) {
            let isNewline = piece == "\n"
            // Native apps ignore Return without its character.
            let units = Array((isNewline ? "\r" : piece).utf16)
            let key = isNewline ? CGKeyCode(kVK_Return) : 0
            for isDown in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: isDown) else {
                    continue
                }
                // Always set, because you may still be holding the trigger key.
                event.flags = isNewline ? newline ?? [] : []
                event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                event.post(tap: .cghidEventTap)
            }
            try? await Task.sleep(for: .milliseconds(isNewline ? 12 : 4))
        }
        try? await Task.sleep(for: .milliseconds(80))
        lastTyped = (keyCount, clickCount, frontApp, text.last?.isNewline == true)
    }

    /// Two dictations in a row, with nothing typed or clicked in between, need a space between them.
    private static var continuesLastDictation: Bool {
        guard let last = lastTyped, !last.endedLine else { return false }
        return last.keys == keyCount && last.clicks == clickCount && last.app == frontApp
    }

    /// Return alone sends the message in most chat boxes, so it's never pressed on its own: ⇧Return adds a line
    /// without sending, and ⌥Return does the same in Messages and in Hush. Nil means a line break isn't safe here,
    /// because it would run a command or jump to another cell.
    private static var newlineModifier: CGEventFlags? {
        guard lineBreaksAreSafe else { return nil }
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        return app == "com.apple.MobileSMS" || app == Bundle.main.bundleIdentifier ? .maskAlternate : .maskShift
    }

    /// One piece per key press. macOS accepts up to 20 UTF-16 units in each, and a line break needs its own.
    /// Emoji and accented letters are kept whole.
    private static func pieces(of text: String) -> [String] {
        text.reduce(into: []) { pieces, character in
            let fits = pieces.last.map { $0 != "\n" && $0.utf16.count + character.utf16.count <= 20 } ?? false
            if fits, character != "\n" {
                pieces[pieces.count - 1].append(character)
            } else {
                pieces.append(String(character))
            }
        }
    }

    /// Replaces the clipboard, on this Mac only: it isn't shared with your other devices.
    static func copy(_ text: String) {
        NSPasteboard.general.prepareForNewContents(with: .currentHostOnly)
        NSPasteboard.general.setString(text, forType: .string)
    }
}
