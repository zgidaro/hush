import AVFoundation
import CoreAudio

/// Records what the Mac is playing into memory: the other people in a meeting. Only used for meeting notes.
final class SystemAudio: @unchecked Sendable {
    // Everything below is only used on this queue, except `samples`, which has a lock.
    private let queue = DispatchQueue(label: "hush.system-audio", qos: .userInteractive)
    private let lock = NSLock()
    private var samples: [Float] = []
    private var heardSomething = false
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private var outputListener: AudioObjectPropertyListenerBlock?

    /// False while everything has been pure silence. macOS gives apps silence, not an error, if you refuse access.
    var hasHeardSomething: Bool { lock.withLock { heardSomething } }

    func start() async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            queue.async {
                self.lock.withLock {
                    self.samples = []
                    self.heardSomething = false
                }
                c.resume(with: Result { try self.open() })
            }
        }
    }

    func stop() async {
        await withCheckedContinuation { c in
            queue.async {
                self.close()
                c.resume()
            }
        }
    }

    /// What was recorded since the last time.
    func take() -> [Float] {
        lock.withLock {
            defer { samples = [] }
            return samples
        }
    }

    private func open() throws {
        closeTap()
        do { try openTap() } catch {
            closeTap()
            throw error
        }
        guard outputListener == nil else { return }
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.reopen() }
        outputListener = listener
        var address = Self.defaultOutputAddress
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, listener)
    }

    /// If you switch to headphones mid-meeting, carry on with the new output. It can take a moment to be ready.
    private func reopen(attempts: Int = 5) {
        guard outputListener != nil else { return }
        do { try open() } catch {
            guard attempts > 1 else { return }
            queue.asyncAfter(deadline: .now() + 1) { [weak self] in self?.reopen(attempts: attempts - 1) }
        }
    }

    private func openTap() throws {
        let description = CATapDescription(monoGlobalTapButExcludeProcesses: [])
        description.name = "Hush meeting notes"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(description, &tap))

        var format = AudioStreamBasicDescription()
        var address = Self.address(kAudioTapPropertyFormat), size = UInt32(MemoryLayout.size(ofValue: format))
        try check(AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format))
        guard let format = AVAudioFormat(streamDescription: &format), let resampler = Resampler(from: format) else {
            throw SystemAudioError.unavailable(kAudioHardwareUnsupportedOperationError)
        }
        // Bluetooth headphones change their format when a call starts. This goes away with the tap.
        AudioObjectAddPropertyListenerBlock(tap, &address, queue) { [weak self] _, _ in self?.reopen() }

        // A tap can only be read through a device. This one is private to Hush and goes away with it.
        let output = try Self.defaultOutputUID()
        let settings: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Hush meeting notes",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceMainSubDeviceKey: output,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output]],
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]
            ],
        ]
        try check(AudioHardwareCreateAggregateDevice(settings as CFDictionary, &device))
        try check(
            AudioDeviceCreateIOProcIDWithBlock(&proc, device, queue) { [weak self] _, input, _, _, _ in
                self?.receive(input, format: format, resampler: resampler)
            })
        try check(AudioDeviceStart(device, proc))
    }

    private func receive(_ input: UnsafePointer<AudioBufferList>, format: AVAudioFormat, resampler: Resampler) {
        // A headset's own microphone can come first. The tap is always last.
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard let last = buffers.last else { return }
        var list = AudioBufferList(mNumberBuffers: 1, mBuffers: last)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: &list),
            let (new, loudness) = resampler.convert(buffer)
        else { return }
        lock.withLock {
            samples += new
            if loudness > 0 { heardSomething = true }
        }
    }

    private func close() {
        if let outputListener {
            var address = Self.defaultOutputAddress
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject), &address, queue, outputListener)
        }
        outputListener = nil
        closeTap()
    }

    private func closeTap() {
        if let proc {
            AudioDeviceStop(device, proc)
            AudioDeviceDestroyIOProcID(device, proc)
        }
        proc = nil
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
        device = AudioObjectID(kAudioObjectUnknown)
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        tap = AudioObjectID(kAudioObjectUnknown)
    }

    // MARK: Core Audio

    private static let defaultOutputAddress = address(kAudioHardwarePropertyDefaultOutputDevice)

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func defaultOutputUID() throws -> String {
        var device = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = defaultOutputAddress
        try check(
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device))
        var uid: Unmanaged<CFString>?
        address = Self.address(kAudioDevicePropertyDeviceUID)
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        try check(AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid))
        guard let uid else { throw SystemAudioError.unavailable(kAudioHardwareBadDeviceError) }
        return uid.takeRetainedValue() as String
    }
}

private func check(_ status: OSStatus) throws {
    guard status == noErr else { throw SystemAudioError.unavailable(status) }
}

enum SystemAudioError: LocalizedError {
    case unavailable(OSStatus)
    var errorDescription: String? {
        switch self {
        case .unavailable(let status): "macOS didn't share the Mac's sound (error \(status))"
        }
    }
}
