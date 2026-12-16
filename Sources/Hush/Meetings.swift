import AVFoundation
import HushCore
import Observation

/// Records meetings, transcribes them while they happen and writes the notes at the end.
@MainActor @Observable
final class Meetings {
    enum State: Equatable { case idle, recording(UUID), finishing(UUID) }

    /// Newest first.
    private(set) var items: [Meeting] = []
    private(set) var state = State.idle
    /// The notes being written now, as far as they've come.
    private(set) var writing: (id: UUID, text: String)?
    private(set) var problem: String?
    /// A minute has passed without any sound from the Mac.
    private(set) var othersAreSilent = false

    /// Called when a meeting ends, so the speech model's memory can be given back.
    @ObservationIgnored var onEnd: (() -> Void)?

    @ObservationIgnored private let transcriber: Transcriber
    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private let writer: NotesWriter = GemmaWriter()
    @ObservationIgnored private let microphone = Recorder()
    @ObservationIgnored private let systemAudio = SystemAudio()
    @ObservationIgnored private var files: MeetingFiles?
    @ObservationIgnored private var listening: Task<Void, Never>?
    @ObservationIgnored private var writingTasks: [Task<Void, Never>] = []
    @ObservationIgnored private var unsaved: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var mine = LiveAudio()
    @ObservationIgnored private var theirs = LiveAudio()
    @ObservationIgnored private var began = ContinuousClock.now
    @ObservationIgnored private var lastHeard = 0.0

    private static let longestMeeting = 4.0 * 3600
    /// After this long without a word, you forgot to stop it.
    private static let longestSilence = 15.0 * 60

    init(transcriber: Transcriber, settings: Settings) {
        self.transcriber = transcriber
        self.settings = settings
    }

    var isRecording: Bool { if case .recording = state { true } else { false } }
    var isActive: Bool { state != .idle }

    subscript(id: UUID) -> Meeting? { items.first { $0.id == id } }

    func load() {
        do {
            let files = try MeetingFiles(folder: Storage.folder().appending(path: "Meetings"), key: Storage.key())
            self.files = files
            let (meetings, unreadable) = try files.load()
            items = meetings
            if unreadable > 0 { problem = "\(unreadable) saved meetings couldn't be read" }
        } catch { problem = "Meetings can't be saved: \(error.localizedDescription)" }
    }

    // MARK: Recording

    /// Returns the new meeting, or nil if one is already running. Needs access to the microphone.
    func start() -> UUID? {
        guard state == .idle else { return nil }
        let meeting = Meeting(date: .now)
        items.insert(meeting, at: 0)
        state = .recording(meeting.id)
        problem = nil
        othersAreSilent = false
        mine = LiveAudio()
        theirs = LiveAudio()
        lastHeard = 0
        began = .now
        listening = Task { await listen(meeting.id) }
        return meeting.id
    }

    /// Transcribes what's left and writes the notes.
    func stop(writeNotes: Bool = true) async {
        guard case .recording(let id) = state else { return }
        state = .finishing(id)
        listening?.cancel()
        await listening?.value
        listening = nil
        // The last syllable is still on its way.
        try? await Task.sleep(for: .milliseconds(150))
        collect(id)
        _ = await microphone.stop()
        await systemAudio.stop()
        await transcribe(id, isFinal: true)
        state = .idle
        othersAreSilent = false
        onEnd?()

        guard let meeting = self[id] else { return }
        if meeting.lines.isEmpty, meeting.jottings.isEmpty {
            remove(id)
            problem = "Didn't hear anything, so there's nothing to save"
        } else {
            save(id)
            if writeNotes, !meeting.lines.isEmpty { self.writeNotes(id) }
        }
    }

    private func listen(_ id: UUID) async {
        // Without this, macOS could slow Hush down or put the Mac to sleep during a long meeting.
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled], reason: "Taking meeting notes")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        do {
            try await microphone.start()
        } catch {
            problem = error.localizedDescription
            Task { await stop() }
            return
        }
        do { try await systemAudio.start() } catch {
            problem = "Only your side is being transcribed. \(error.localizedDescription)"
        }
        while !Task.isCancelled {
            collect(id)
            await transcribe(id)
            let elapsed = elapsed
            othersAreSilent = elapsed > 60 && !systemAudio.hasHeardSomething
            if elapsed > Self.longestMeeting || elapsed - lastHeard > Self.longestSilence {
                Task { await stop() }
                return
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private var elapsed: Double { (ContinuousClock.now - began) / .seconds(1) }

    /// Moves what was recorded since the last time into the two sides.
    private func collect(_ id: UUID) {
        let elapsed = elapsed
        mine.add(microphone.take(), elapsed: elapsed)
        theirs.add(systemAudio.take(), elapsed: elapsed)
        update(id) { $0.seconds = elapsed }
    }

    /// The sound is gone once it's transcribed. It's never saved.
    private func transcribe(_ id: UUID, isFinal: Bool = false) async {
        let pieces =
            theirs.take(isFinal: isFinal).map { (Meeting.Speaker.them, $0) }
            + mine.take(isFinal: isFinal).map { (Meeting.Speaker.me, $0) }
        for (speaker, piece) in pieces where Recorder.peakLoudness(piece.samples) > 0.002 {
            do {
                let lines = try await transcriber.lines(
                    speaker, piece.samples, offset: piece.start, customWords: settings.customWords)
                guard !lines.isEmpty else { continue }
                lastHeard = piece.start
                update(id) { $0.lines += lines }
            } catch { problem = error.localizedDescription }
        }
        if !pieces.isEmpty { save(id) }
    }

    // MARK: Notes

    /// Writes the notes, or writes them again. One meeting at a time.
    func writeNotes(_ id: UUID) {
        guard writing?.id != id else { return }
        let previous = writingTasks.last
        let task = Task {
            await previous?.value
            guard !Task.isCancelled, let meeting = self[id], !meeting.conversation.isEmpty else { return }
            writing = (id, "")
            problem = nil
            defer { writing = nil }
            do {
                let answer = try await writer.write(
                    instructions: MeetingNotes.instructions, prompt: MeetingNotes.prompt(for: meeting)
                ) { text in
                    DispatchQueue.main.async { if self.writing?.id == id { self.writing?.text = text } }
                }
                let (title, body) = MeetingNotes.split(answer)
                update(id) {
                    $0.notes = body
                    if $0.title.isEmpty { $0.title = title }
                }
                save(id)
            } catch is CancellationError {
            } catch { problem = "The notes couldn't be written. \(error.localizedDescription)" }
        }
        writingTasks.append(task)
    }

    /// Before quitting: keeps the last words. Unfinished notes can be written next time.
    func shutDown() async {
        await stop(writeNotes: false)
        while isActive { try? await Task.sleep(for: .milliseconds(50)) }
        writingTasks.forEach { $0.cancel() }
        for task in writingTasks { await task.value }
        saveEdits()
    }

    // MARK: Changes

    func rename(_ id: UUID, to title: String) { edit(id) { $0.title = title } }
    func dismissProblem() { problem = nil }
    func jot(_ id: UUID, _ text: String) { edit(id) { $0.jottings = text } }

    func remove(_ id: UUID) {
        guard state != .recording(id), state != .finishing(id) else { return }
        unsaved.removeValue(forKey: id)?.cancel()
        items.removeAll { $0.id == id }
        attempt { try files?.remove(id) }
    }

    /// Typing changes a meeting many times a second, so it's saved once you pause.
    private func edit(_ id: UUID, _ change: (inout Meeting) -> Void) {
        update(id, change)
        unsaved[id]?.cancel()
        unsaved[id] = Task {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { save(id) }
        }
    }

    private func saveEdits() { for id in unsaved.keys { save(id) } }

    private func update(_ id: UUID, _ change: (inout Meeting) -> Void) {
        if let i = items.firstIndex(where: { $0.id == id }) { change(&items[i]) }
    }

    private func save(_ id: UUID) {
        unsaved.removeValue(forKey: id)?.cancel()
        guard let meeting = self[id] else { return }
        attempt { try files?.save(meeting) }
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { problem = "The meeting couldn't be saved: \(error.localizedDescription)" }
    }
}
