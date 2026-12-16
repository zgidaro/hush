import AppKit
import AVFoundation
import HushCore
import Observation

/// Runs a dictation from key press to typed text.
@MainActor @Observable
final class Controller {
    enum Pill: Equatable { case hidden, listening(handsFree: Bool), working, message(String) }

    private(set) var pill = Pill.hidden
    private(set) var triggerWasSeen = false
    private(set) var lastText: String?
    private(set) var micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
    private(set) var canType = Typist.isAllowed

    let settings = Settings()
    let history = HistoryStore()
    let meter = LevelMeter()
    let meetings: Meetings

    @ObservationIgnored var needsSetup: (() -> Void)?
    @ObservationIgnored private let transcriber: Transcriber
    @ObservationIgnored private let recorder = Recorder()
    @ObservationIgnored private let trigger = TriggerMonitor()
    @ObservationIgnored private var escape: EscapeKey?
    @ObservationIgnored private var queue: Task<Void, Never>?
    @ObservationIgnored private var waiting = 0
    @ObservationIgnored private var unload: Task<Void, Never>?
    @ObservationIgnored private var hideMessage: Task<Void, Never>?
    @ObservationIgnored private var timeLimit: Task<Void, Never>?

    private static let longestDictation = Duration.seconds(15 * 60)

    var isRecording: Bool { if case .listening = pill { true } else { false } }

    init() {
        transcriber = Transcriber()
        meetings = Meetings(transcriber: transcriber, settings: settings)
    }

    func launch() {
        history.load()
        meetings.load()
        meetings.onEnd = { [weak self] in self?.scheduleUnload() }
        OtherAudio.unmute()
        escape = EscapeKey { [weak self] in
            self?.cancel()
            self?.trigger.reset()
        }
        recorder.onLevel = { [weak self] level in
            DispatchQueue.main.async { self?.meter.hear(level) }
        }
        trigger.key = settings.trigger
        trigger.onKeyChange = { [weak self] isDown in
            if isDown { self?.triggerWasSeen = true }
        }
        trigger.onCommand = { [weak self] command in
            switch command {
            case .start(let handsFree): self?.start(handsFree: handsFree)
            case .finish: self?.finish()
            case .cancel: self?.cancel()
            }
        }
        trigger.start()
    }

    func triggerChanged() {
        trigger.key = settings.trigger
        triggerWasSeen = false
    }

    func refreshPermissions() {
        micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        canType = Typist.isAllowed
    }

    // MARK: Dictation

    /// The menu bar's Start and Stop.
    func toggleFromMenu() {
        if isRecording {
            trigger.reset()
            finish()
        } else {
            trigger.enterHandsFree()
            start(handsFree: true)
        }
    }

    /// Returns the new meeting, or nil if it couldn't start.
    func startMeeting() -> UUID? {
        refreshPermissions()
        guard micStatus == .authorized else {
            needsSetup?()
            return nil
        }
        unload?.cancel()
        return meetings.start()
    }

    private func start(handsFree: Bool) {
        guard !isRecording else { return }
        refreshPermissions()
        guard micStatus == .authorized else {
            trigger.reset()
            needsSetup?()
            return
        }

        unload?.cancel()
        hideMessage?.cancel()
        meter.reset()
        pill = .listening(handsFree: handsFree)
        escape?.isActive = true
        // In a meeting, muting would silence the others, for you and for the transcript.
        if settings.muteAudio, !meetings.isActive { OtherAudio.mute() }
        Task {
            do {
                try await recorder.start()
            } catch {
                trigger.reset()
                endRecording()
                OtherAudio.unmute()
                show(error.localizedDescription)
            }
        }
        Task { try? await transcriber.prepare(useAI: settings.aiCleanup) }

        timeLimit = Task { [weak self] in
            try? await Task.sleep(for: Self.longestDictation)
            guard !Task.isCancelled else { return }
            self?.trigger.reset()
            self?.finish()
        }
    }

    private func endRecording() {
        timeLimit?.cancel()
        escape?.isActive = false
        showProgress()
    }

    private func showProgress() { pill = waiting > 0 ? .working : .hidden }

    private func stopRecorder() async -> [Float] {
        let samples = await recorder.stop()
        // You may already be dictating again.
        if !isRecording { OtherAudio.unmute() }
        return samples
    }

    private func cancel() {
        guard isRecording else { return }
        endRecording()
        Task { _ = await stopRecorder() }
        scheduleUnload()
    }

    private func finish() {
        guard isRecording else { return }
        waiting += 1
        endRecording()
        let previous = queue
        let audio = Task { () -> [Float] in
            // The last syllable is still on its way from the microphone.
            try? await Task.sleep(for: .milliseconds(120))
            return await stopRecorder()
        }
        // One at a time, so dictations are typed in the order you said them.
        queue = Task {
            await previous?.value
            let problem = await process(await audio.value)
            waiting -= 1
            if let problem { show(problem) } else if !isRecording { showProgress() }
            scheduleUnload()
        }
    }

    /// Returns a message to show if nothing was typed.
    private func process(_ samples: [Float]) async -> String? {
        let nothingHeard = "Didn't hear anything"
        let seconds = Double(samples.count) / Recorder.sampleRate
        guard seconds > 0.3, Recorder.peakLoudness(samples) > 0.002 else { return nothingHeard }
        do {
            let original = try await transcriber.hear(samples)
            guard original.contains(where: { $0.isLetter || $0.isNumber }) else { return nothingHeard }
            let text = await transcriber.finish(
                original, customWords: settings.customWords, useAI: settings.aiCleanup,
                automaticLayout: settings.automaticLayout && Typist.lineBreaksAreSafe)
            guard !text.isEmpty else { return nothingHeard }

            if !Typist.isPasswordField {
                lastText = text
                history.add(Dictation(date: .now, text: text, original: original, seconds: seconds))
            }
            refreshPermissions()
            guard canType else {
                Typist.copy(text)
                return "Copied. Press ⌘V to paste"
            }
            await Typist.type(text)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func show(_ message: String) {
        guard !isRecording else { return }
        pill = .message(message)
        hideMessage?.cancel()
        hideMessage = Task {
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled, case .message = pill { pill = .hidden }
        }
    }

    /// Gives the model's memory back after five quiet minutes.
    private func scheduleUnload() {
        unload?.cancel()
        unload = Task { [transcriber, meetings] in
            try? await Task.sleep(for: .seconds(300))
            // A meeting still needs it. This starts again when the meeting ends.
            if !Task.isCancelled, !meetings.isActive { await transcriber.unload() }
        }
    }
}
