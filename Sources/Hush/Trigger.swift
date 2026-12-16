import AppKit
import Carbon.HIToolbox
import HushCore

enum TriggerKey: String, CaseIterable, Identifiable {
    case fn, rightOption, rightCommand
    var id: Self { self }
    var name: String {
        switch self {
        case .fn: "Fn (Globe)"
        case .rightOption: "Right Option"
        case .rightCommand: "Right Command"
        }
    }
    var short: String { self == .fn ? "Fn" : name }

    /// Reads whether this one key is down. This needs no permission and says nothing about other keys.
    var isDown: Bool {
        switch self {
        case .fn: CGEventSource.flagsState(.combinedSessionState).contains(.maskSecondaryFn)
        case .rightOption: CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_RightOption))
        case .rightCommand: CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_RightCommand))
        }
    }
}

/// Checks the trigger key 40 times a second. There is no keyboard listener anywhere in Hush.
@MainActor
final class TriggerMonitor {
    var key = TriggerKey.fn { didSet { if key != oldValue { gesture = TriggerGesture() } } }
    var onCommand: ((TriggerGesture.Command) -> Void)?
    var onKeyChange: ((Bool) -> Void)?

    private var gesture = TriggerGesture()
    private var timer: DispatchSourceTimer?
    private var wasDown = false
    private var activity: NSObjectProtocol?

    func start() {
        // Without this, macOS slows down timers in apps that have no window open.
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Waiting for the dictation key")
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .milliseconds(25), leeway: .milliseconds(5))
        timer.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.poll() } }
        timer.resume()
        self.timer = timer
    }

    private func poll() {
        let down = key.isDown, count = Typist.keyCount
        if down != wasDown {
            wasDown = down
            onKeyChange?(down)
        }
        if Typist.isTyping { gesture.ignoreKeys(upTo: count) }
        if let command = gesture.update(isDown: down, keyCount: count, now: ProcessInfo.processInfo.systemUptime) {
            onCommand?(command)
        }
    }

    func enterHandsFree() { gesture.enterHandsFree() }
    func reset() { gesture.reset() }
}

/// Makes Esc cancel a dictation. Registered only while recording, and needs no permission.
@MainActor
final class EscapeKey {
    private var hotKey: EventHotKeyRef?
    private static var action: (() -> Void)?

    init(action: @escaping () -> Void) {
        Self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let handler: EventHandlerUPP = { _, _, _ in
            MainActor.assumeIsolated { EscapeKey.action?() }
            return noErr
        }
        InstallEventHandler(GetEventDispatcherTarget(), handler, 1, &spec, nil, nil)
    }

    var isActive = false {
        didSet {
            guard isActive != oldValue else { return }
            if isActive {
                let id = EventHotKeyID(signature: 0x4855_5348, id: 1)  // "HUSH"
                RegisterEventHotKey(UInt32(kVK_Escape), 0, id, GetEventDispatcherTarget(), 0, &hotKey)
            } else if let hotKey {
                UnregisterEventHotKey(hotKey)
                self.hotKey = nil
            }
        }
    }
}
