import CryptoKit
import Foundation

public struct Dictation: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var date: Date
    /// What was typed.
    public var text: String
    /// Exactly what was heard, before cleanup.
    public var original: String
    public var seconds: Double

    public init(date: Date, text: String, original: String, seconds: Double) {
        self.date = date
        self.text = text
        self.original = original
        self.seconds = seconds
    }
}

/// Dictations on disk: one encrypted entry per line, added to until the user clears it.
public final class HistoryFile {
    private let url: URL
    private let key: SymmetricKey
    public private(set) var items: [Dictation] = []

    public init(url: URL, key: SymmetricKey) throws {
        self.url = url
        self.key = key
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        items = lines.compactMap { line in
            guard let data = Data(base64Encoded: String(line)), let box = try? AES.GCM.SealedBox(combined: data),
                let plain = try? AES.GCM.open(box, using: key)
            else { return nil }
            return try? JSONDecoder().decode(Dictation.self, from: plain)
        }
        if items.isEmpty, !lines.isEmpty {
            // The key changed. Set the old file aside instead of overwriting it.
            let aside = url.deletingPathExtension().appendingPathExtension(
                "unreadable-\(Int(Date().timeIntervalSince1970))")
            try FileManager.default.moveItem(at: url, to: aside)
        }
    }

    private func seal(_ item: Dictation) throws -> Data {
        let box = try AES.GCM.seal(JSONEncoder().encode(item), using: key)
        return Data((box.combined!.base64EncodedString() + "\n").utf8)
    }

    public func add(_ item: Dictation) throws {
        let line = try seal(item)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
        } else {
            try line.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
        items.append(item)
    }

    public func remove(_ id: UUID) throws {
        let kept = items.filter { $0.id != id }
        try kept.reduce(into: Data()) { $0 += try seal($1) }.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        items = kept
    }

    public func clear() throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        items = []
    }
}
