import Foundation

/// Turns "is the trigger key down?" into dictation commands: hold to talk, or double-tap for hands-free.
///
/// It only ever sees whether the trigger key is down and how many keys have been pressed in total.
/// It never learns which keys those were.
public struct TriggerGesture {
    public enum Command: Equatable { case start(handsFree: Bool), finish, cancel }

    /// The microphone stays off until the key has been held this long, so Fn+arrow and quick taps don't open it.
    public static let holdDelay = 0.15
    /// Let go sooner than this and it counts as a tap, not a dictation.
    public static let tapLimit = 0.35
    public static let doubleTapWindow = 0.4
    /// Another key pressed this soon after the trigger means a keyboard shortcut, not a dictation.
    public static let shortcutWindow = 1.0

    private enum Phase {
        case idle, blocked
        case pressed(since: TimeInterval), holding(since: TimeInterval), tapped(at: TimeInterval)
        case handsFreeKeyDown, handsFree
    }

    private var phase = Phase.idle
    private var lastKeyCount: UInt32?

    public init() {}

    public mutating func update(isDown: Bool, keyCount: UInt32, now: TimeInterval) -> Command? {
        let otherKeyPressed = lastKeyCount.map { $0 != keyCount } ?? false
        lastKeyCount = keyCount

        switch phase {
        case .idle:
            if isDown { phase = otherKeyPressed ? .blocked : .pressed(since: now) }
        case .blocked:
            if !isDown { phase = .idle }
        case .pressed(let since):
            if otherKeyPressed {
                phase = isDown ? .blocked : .idle
            } else if !isDown {
                phase = .tapped(at: now)
            } else if now - since >= Self.holdDelay {
                phase = .holding(since: since)
                return .start(handsFree: false)
            }
        case .holding(let since):
            if otherKeyPressed, now - since < Self.shortcutWindow {
                phase = isDown ? .blocked : .idle
                return .cancel
            }
            if !isDown {
                let isTap = now - since < Self.tapLimit
                phase = isTap ? .tapped(at: now) : .idle
                return isTap ? .cancel : .finish
            }
        case .tapped(let at):
            if otherKeyPressed {
                phase = isDown ? .blocked : .idle
            } else if isDown, now - at <= Self.doubleTapWindow {
                phase = .handsFreeKeyDown
                return .start(handsFree: true)
            } else if isDown {
                phase = .pressed(since: now)
            } else if now - at > Self.doubleTapWindow {
                phase = .idle
            }
        case .handsFreeKeyDown:
            if !isDown { phase = .handsFree }
        case .handsFree:
            if isDown {
                phase = .blocked
                return .finish
            }
        }
        return nil
    }

    /// Hush itself just typed something, so those key presses shouldn't count as the user's.
    public mutating func ignoreKeys(upTo keyCount: UInt32) { lastKeyCount = keyCount }

    /// Dictation was started from the menu, so the next trigger press should finish it.
    public mutating func enterHandsFree() { phase = .handsFree }

    /// Dictation ended some other way (Esc, menu, time limit). Ignore the key until it's released.
    public mutating func reset() { phase = .blocked }
}
