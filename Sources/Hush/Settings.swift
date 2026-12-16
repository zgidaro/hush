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
    /// Saved as one text, separated by commas.
    private(set) var customWords = Settings.words(in: defaults.string(forKey: "customWords") ?? "") {
        didSet { defaults.set(customWords.joined(separator: ", "), forKey: "customWords") }
    }

    /// `text` can hold several words, separated by commas or line breaks. Adding a word again changes its capitals.
    func addCustomWords(_ text: String) {
        let new = Self.words(in: text)
        customWords = customWords.filter { old in !new.contains { Self.isSame($0, old) } } + new
    }

    func removeCustomWord(_ word: String) { customWords.removeAll { $0 == word } }

    private static func words(in text: String) -> [String] {
        text.split { $0 == "," || $0.isNewline }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .reduce(into: []) { words, word in
                if !words.contains(where: { isSame($0, word) }) { words.append(word) }
            }
    }

    private static func isSame(_ a: String, _ b: String) -> Bool { a.caseInsensitiveCompare(b) == .orderedSame }

    var launchAtLogin = SMAppService.mainApp.status == .enabled {
        didSet {
            guard launchAtLogin != oldValue else { return }
            let app = SMAppService.mainApp
            do { try launchAtLogin ? app.register() : app.unregister() } catch { launchAtLogin = oldValue }
        }
    }
}
