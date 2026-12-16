import Foundation
import Observation
import ServiceManagement

private let defaults = UserDefaults.standard

@MainActor @Observable
final class Settings {
    var trigger = TriggerKey(rawValue: defaults.string(forKey: "trigger") ?? "") ?? .fn {
        didSet { defaults.set(trigger.rawValue, forKey: "trigger") }
    }
    var aiCleanup = defaults.object(forKey: "aiCleanup") as? Bool ?? true {
        didSet { defaults.set(aiCleanup, forKey: "aiCleanup") }
    }
    var automaticLayout = defaults.object(forKey: "automaticLayout") as? Bool ?? true {
        didSet { defaults.set(automaticLayout, forKey: "automaticLayout") }
    }
    var muteAudio = defaults.object(forKey: "muteAudio") as? Bool ?? true {
        didSet { defaults.set(muteAudio, forKey: "muteAudio") }
    }
    var customWords = defaults.string(forKey: "customWords") ?? "" {
        didSet { defaults.set(customWords, forKey: "customWords") }
    }
    /// `customWords` as a list.
    var vocabulary: [String] {
        customWords.split { $0 == "," || $0.isNewline }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    var launchAtLogin = SMAppService.mainApp.status == .enabled {
        didSet {
            guard launchAtLogin != oldValue else { return }
            let app = SMAppService.mainApp
            do { try launchAtLogin ? app.register() : app.unregister() } catch { launchAtLogin = oldValue }
        }
    }
}
