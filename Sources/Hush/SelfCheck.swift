import Foundation
import HushCore
import Security

/// `Hush --check` proves what the app can and can't do, from inside the running app.
/// Add 16 kHz mono 16-bit audio on standard input and it also transcribes it. Nothing is typed or saved.
@MainActor
enum SelfCheck {
    static func run() async -> Never {
        setvbuf(stdout, nil, _IONBF, 0)
        var ok = true
        func report(_ name: String, _ pass: Bool, _ detail: String) { ok = ok && pass; print(pass ? "PASS" : "FAIL", name + ":", detail) }

        let allowed: Set = ["com.apple.security.app-sandbox", "com.apple.security.device.audio-input"]
        let granted = entitlements()
        report("Permissions built into the app", granted == allowed, granted.sorted().joined(separator: ", "))
        report("Internet", errorFromConnecting() == EPERM, "connecting out gives “\(String(cString: strerror(errorFromConnecting())))”")
        let home = FileManager.default.homeDirectoryForCurrentUser.path.components(separatedBy: "/Library/Containers").first!
        report("Your files", (try? FileManager.default.contentsOfDirectory(atPath: home + "/Documents")) == nil, "reading Documents is refused")

        if let text = ProcessInfo.processInfo.environment["HUSH_TEXT"] {
            let cleaner = Cleaner()
            for line in text.split(separator: "\n") { print(await cleaner.clean(String(line), useAI: true, automaticLayout: true)) }
        } else if isatty(STDIN_FILENO) == 0 {
            let data = FileHandle.standardInput.readDataToEndOfFile()
            let samples = data.withUnsafeBytes { $0.bindMemory(to: Int16.self).map { Float($0) / 32768 } }
            if !samples.isEmpty {
                let words = ProcessInfo.processInfo.environment["HUSH_WORDS"]?.split(separator: ",").map(String.init) ?? []
                let engine = ParakeetEngine(), cleaner = Cleaner()
                do {
                    cleaner.prepare()
                    try await engine.prepare()
                    try await Task.sleep(for: .seconds(1))
                    let t0 = Date.now
                    let heard = TextCleanup.normalize(try await engine.transcribe(samples))
                    let t1 = Date.now
                    let text = await cleaner.clean(SpellCheck.applyCustomWords(words, to: heard), useAI: true, automaticLayout: true)
                    let t2 = Date.now
                    print(String(format: "Loudness %.4f, %.1f s of audio", Recorder.peakLoudness(samples), Double(samples.count) / Recorder.sampleRate))
                    print(String(format: "Heard   (%.2f s): ", t1.timeIntervalSince(t0)) + heard)
                    print(String(format: "Cleaned (%.2f s): ", t2.timeIntervalSince(t1)) + text)
                } catch { report("Speech", false, error.localizedDescription) }
                await engine.unload()
            }
        }
        exit(ok ? 0 : 1)
    }

    private static func entitlements() -> Set<String> {
        var code: SecCode?, info: CFDictionary?, file: SecStaticCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code, SecCodeCopyStaticCode(code, [], &file) == errSecSuccess, let file,
              SecCodeCopySigningInformation(file, SecCSFlags(rawValue: kSecCSRequirementInformation), &info) == errSecSuccess,
              let dict = (info as? [String: Any])?[kSecCodeInfoEntitlementsDict as String] as? [String: Any] else { return [] }
        return Set(dict.keys)
    }

    private static func errorFromConnecting() -> Int32 {
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(443).bigEndian
        address.sin_addr.s_addr = inet_addr("1.1.1.1")
        let s = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(s) }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        return result == 0 ? 0 : errno
    }
}
