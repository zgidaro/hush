import AppKit
import Carbon.HIToolbox

/// Types text at the cursor. It never reads the screen, the clipboard or the app being typed into.
@MainActor
enum Typist {
    private(set) static var isTyping = false
    private static var lastTyped: (keys: UInt32, clicks: UInt32, app: pid_t?)?

    static var isAllowed: Bool { CGPreflightPostEventAccess() || AXIsProcessTrusted() }

    /// A password field is focused somewhere.
    static var isPasswordField: Bool { IsSecureEventInputEnabled() }

    static var keyCount: UInt32 { CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown) }
    private static var clickCount: UInt32 { CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDown) }
    private static var frontApp: pid_t? { NSWorkspace.shared.frontmostApplication?.processIdentifier }

    static func type(_ text: String) async {
        isTyping = true
        defer { isTyping = false }
        // Two dictations in a row, with nothing typed or clicked in between, need a space between them.
        let continues = lastTyped.map { $0.keys == keyCount && $0.clicks == clickCount && $0.app == frontApp } ?? false
        let source = CGEventSource(stateID: .privateState)

        for piece in pieces(of: (continues ? " " : "") + text) {
            let units = Array(piece.utf16)
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
                event.flags = []  // You may still be holding the trigger key.
                event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                event.post(tap: .cghidEventTap)
            }
            try? await Task.sleep(for: .milliseconds(4))
        }
        try? await Task.sleep(for: .milliseconds(80))
        lastTyped = (keyCount, clickCount, frontApp)
    }

    /// macOS accepts up to 20 UTF-16 units per event. Emoji and accented letters are kept whole.
    static func pieces(of text: String) -> [String] {
        text.reduce(into: [String]()) { parts, ch in
            if let last = parts.last, last.utf16.count + ch.utf16.count <= 20 { parts[parts.count - 1].append(ch) }
            else { parts.append(String(ch)) }
        }
    }

    /// Replaces the clipboard, on this Mac only: it isn't shared with your other devices.
    static func copy(_ text: String) {
        NSPasteboard.general.prepareForNewContents(with: .currentHostOnly)
        NSPasteboard.general.setString(text, forType: .string)
    }
}
