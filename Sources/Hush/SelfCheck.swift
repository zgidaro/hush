import Foundation
import HushCore
import Security

/// `Hush --check` proves what the app can and can't do, from inside the running app. Nothing is typed or saved.
///
/// It can also clean up something for you to look at:
/// - 16 kHz mono 16-bit audio on standard input, with custom words in `HUSH_WORDS`, separated by commas
/// - text in `HUSH_TEXT`, one dictation per line
@MainActor
enum SelfCheck {
    private static var passed = true

    static func run() async -> Never {
        setvbuf(stdout, nil, _IONBF, 0)
        checkAccess()
        if let text = ProcessInfo.processInfo.environment["HUSH_TEXT"] {
            let cleaner = Cleaner()
            for line in text.split(separator: "\n") {
                print(await cleaner.clean(String(line), useAI: true, automaticLayout: true))
            }
        } else if isatty(STDIN_FILENO) == 0 {
            let input = FileHandle.standardInput.readDataToEndOfFile()
            let samples = input.withUnsafeBytes { $0.bindMemory(to: Int16.self).map { Float($0) / 32768 } }
            if !samples.isEmpty { await transcribe(samples) }
        }
        exit(passed ? 0 : 1)
    }

    private static func report(_ name: String, _ pass: Bool, _ detail: String) {
        passed = passed && pass
        print(pass ? "PASS" : "FAIL", name + ":", detail)
    }

    private static func checkAccess() {
        let allowed: Set = ["com.apple.security.app-sandbox", "com.apple.security.device.audio-input"]
        let granted = entitlements()
        report("Permissions built into the app", granted == allowed, granted.sorted().joined(separator: ", "))

        let error = errorFromConnecting()
        report("Internet", error == EPERM, "connecting out gives “\(String(cString: strerror(error)))”")

        // The sandbox gives the app its own home folder, inside the real one.
        let home = FileManager.default.homeDirectoryForCurrentUser.path
            .components(separatedBy: "/Library/Containers")[0]
        let documents = try? FileManager.default.contentsOfDirectory(atPath: home + "/Documents")
        report("Your files", documents == nil, "reading Documents is \(documents == nil ? "refused" : "allowed")")
    }

    private static func transcribe(_ samples: [Float]) async {
        let words = ProcessInfo.processInfo.environment["HUSH_WORDS"]?.split(separator: ",").map(String.init) ?? []
        let engine = ParakeetEngine(), cleaner = Cleaner()
        do {
            // The app loads both models while you talk, so loading isn't part of the times below.
            cleaner.prepare()
            try await engine.prepare()
            try await Task.sleep(for: .seconds(1))

            let start = Date.now
            let heard = TextCleanup.normalize(try await engine.transcribe(samples))
            let heardAt = Date.now
            let spelled = SpellCheck.applyCustomWords(words, to: heard)
            let text = await cleaner.clean(spelled, useAI: true, automaticLayout: true)
            let cleanedAt = Date.now

            let seconds = Double(samples.count) / Recorder.sampleRate
            print(String(format: "Loudness %.4f, %.1f s of audio", Recorder.peakLoudness(samples), seconds))
            print(String(format: "Heard   (%.2f s): ", heardAt.timeIntervalSince(start)) + heard)
            print(String(format: "Cleaned (%.2f s): ", cleanedAt.timeIntervalSince(heardAt)) + text)
        } catch {
            report("Speech", false, error.localizedDescription)
        }
        await engine.unload()
    }

    private static func entitlements() -> Set<String> {
        var code: SecCode?, file: SecStaticCode?, info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSRequirementInformation)
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
            SecCodeCopyStaticCode(code, [], &file) == errSecSuccess, let file,
            SecCodeCopySigningInformation(file, flags, &info) == errSecSuccess,
            let entitlements = (info as? [String: Any])?[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        else { return [] }
        return Set(entitlements.keys)
    }

    private static func errorFromConnecting() -> Int32 {
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(443).bigEndian
        address.sin_addr.s_addr = inet_addr("1.1.1.1")
        let connection = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(connection) }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(connection, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0 ? 0 : errno
    }
}
