import Foundation
import Observation
import ServiceManagement

@MainActor @Observable
final class Settings {
    var trigger = TriggerKey(rawValue: UserDefaults.standard.string(forKey: "trigger") ?? "") ?? .fn {
        didSet { UserDefaults.standard.set(trigger.rawValue, forKey: "trigger") }
    }
    var aiCleanup = UserDefaults.standard.object(forKey: "aiCleanup") as? Bool ?? true {
        didSet { UserDefaults.standard.set(aiCleanup, forKey: "aiCleanup") }
    }
    var automaticLayout = UserDefaults.standard.object(forKey: "automaticLayout") as? Bool ?? true {
        didSet { UserDefaults.standard.set(automaticLayout, forKey: "automaticLayout") }
    }
    var muteAudio = UserDefaults.standard.object(forKey: "muteAudio") as? Bool ?? true {
        didSet { UserDefaults.standard.set(muteAudio, forKey: "muteAudio") }
    }
    var customWords = UserDefaults.standard.string(forKey: "customWords") ?? "" {
        didSet { UserDefaults.standard.set(customWords, forKey: "customWords") }
    }
    var vocabulary: [String] {
        customWords.split(whereSeparator: { $0 == "," || $0.isNewline }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var launchAtLogin = SMAppService.mainApp.status == .enabled {
        didSet {
            guard launchAtLogin != oldValue else { return }
            do { try launchAtLogin ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() }
            catch { launchAtLogin = oldValue }
        }
    }
}
