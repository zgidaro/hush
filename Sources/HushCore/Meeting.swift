import CryptoKit
import Foundation

public struct Meeting: Codable, Identifiable, Equatable, Sendable {
    /// Whose sound it was: your microphone, or what the Mac was playing.
    public enum Speaker: String, Codable, Sendable { case me, them }

    /// Something one side said, with the time in seconds from the start.
    public struct Line: Codable, Equatable, Sendable {
        public var speaker: Speaker
        public var start: Double
        public var end: Double
        public var text: String

        public init(_ speaker: Speaker, start: Double, end: Double, text: String) {
            self.speaker = speaker
            self.start = start
            self.end = end
            self.text = text
        }
    }

    public var id = UUID()
    public var date: Date
    public var seconds = 0.0
    public var title = ""
    /// What you typed yourself.
    public var jottings = ""
    /// Everything that was heard, in the order it was transcribed. `conversation` is the readable version.
    public var lines: [Line] = []
    /// The finished notes, in Markdown. Nil until they're written.
    public var notes: String?

    public init(date: Date) { self.date = date }
}

/// Meetings on disk: one encrypted file each.
public final class MeetingFiles {
    private let folder: URL
    private let key: SymmetricKey

    public init(folder: URL, key: SymmetricKey) throws {
        self.folder = folder
        self.key = key
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    private func url(_ id: UUID) -> URL { folder.appending(path: id.uuidString + ".meeting") }

    /// Newest first. Files that can't be read are counted and left alone.
    public func load() throws -> (meetings: [Meeting], unreadable: Int) {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "meeting" }
        let meetings = files.compactMap { file -> Meeting? in
            guard let data = try? Data(contentsOf: file), let box = try? AES.GCM.SealedBox(combined: data),
                let plain = try? AES.GCM.open(box, using: key)
            else { return nil }
            return try? JSONDecoder().decode(Meeting.self, from: plain)
        }
        return (meetings.sorted { $0.date > $1.date }, files.count - meetings.count)
    }

    public func save(_ meeting: Meeting) throws {
        let box = try AES.GCM.seal(JSONEncoder().encode(meeting), using: key)
        let url = url(meeting.id)
        try box.combined!.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public func remove(_ id: UUID) throws {
        let url = url(id)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
}
