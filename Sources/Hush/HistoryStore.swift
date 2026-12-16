import CryptoKit
import Foundation
import HushCore
import Observation
import Security

/// Dictations, newest first. Encrypted on disk with a key kept in your Mac's Keychain.
@MainActor @Observable
final class HistoryStore {
    private(set) var items: [Dictation] = []
    private(set) var error: String?
    @ObservationIgnored private var file: HistoryFile?

    func load() {
        do {
            file = try HistoryFile(url: Storage.folder().appending(path: "history.log"), key: Storage.key())
            refresh()
        } catch { self.error = "History is off: \(error.localizedDescription)" }
    }

    func add(_ item: Dictation) { perform { try $0.add(item) } }
    func remove(_ id: UUID) { perform { try $0.remove(id) } }
    func clear() { perform { try $0.clear() } }

    private func perform(_ work: (HistoryFile) throws -> Void) {
        guard let file else { return }
        do {
            try work(file)
            error = nil
        } catch {
            self.error = "History couldn't be saved: \(error.localizedDescription)"
        }
        refresh()
    }

    private func refresh() { items = file?.items.reversed() ?? [] }
}

/// Where Hush keeps what it saves, and the key that encrypts it.
enum Storage {
    static func folder() throws -> URL {
        try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ).appending(path: "Hush")
    }

    static func key() throws -> SymmetricKey {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "Hush history",
            kSecAttrAccount: "encryption key",
        ]
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found)
        if status == errSecSuccess, let data = found as? Data { return SymmetricKey(data: data) }
        // Only make a new key if there really isn't one. A refused prompt must not orphan the old history.
        guard status == errSecItemNotFound else { throw KeychainError(status: status) }
        let key = SymmetricKey(size: .bits256)
        let data = key.withUnsafeBytes { Data($0) }
        let added = SecItemAdd(query.merging([kSecValueData: data]) { $1 } as CFDictionary, nil)
        guard added == errSecSuccess else { throw KeychainError(status: added) }
        return key
    }
}

struct KeychainError: LocalizedError {
    let status: OSStatus
    var errorDescription: String? {
        "Keychain: " + (SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)")
    }
}
