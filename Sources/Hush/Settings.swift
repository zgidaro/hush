import Foundation
import Observation
import ServiceManagement

@MainActor @Observable
final class Settings {
    var trigger = TriggerKey(rawValue: UserDefaults.standard.string(forKey: "trigger") ?? "") ?? .fn {
        didSet { UserDefaults.standard.set(trigger.rawValue, forKey: "trigger") }
    }
    var speechModel = SpeechModel(rawValue: UserDefaults.standard.string(forKey: "speechModel") ?? "") ?? .parakeet {
        didSet { UserDefaults.standard.set(speechModel.rawValue, forKey: "speechModel") }
    }
    var aiCleanup = UserDefaults.standard.object(forKey: "aiCleanup") as? Bool ?? true {
        didSet { UserDefaults.standard.set(aiCleanup, forKey: "aiCleanup") }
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
