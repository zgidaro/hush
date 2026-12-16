import CoreAudio
import Foundation

/// Mutes the Mac's sound while you talk, so music and videos don't end up in your dictation.
/// It mutes instead of pausing: macOS only offers a play/pause switch, and can't reliably say whether
/// something is playing, so "pausing" could start a video you had already stopped.
@MainActor
enum OtherAudio {
    /// The muted output's ID, saved so a crash can't leave the Mac silent.
    private static let key = "mutedOutput"

    static func mute() {
        let defaults = UserDefaults.standard
        guard defaults.string(forKey: key) == nil, let device = defaultOutput(), let id = uid(of: device) else {
            return
        }
        // Already muted by you: leave it that way.
        guard isMuted(device) == false else { return }
        defaults.set(id, forKey: key)
        if !setMuted(device, true) { defaults.removeObject(forKey: key) }
    }

    /// Only undoes Hush's own mute. Also called at launch, in case Hush didn't get to do it last time.
    static func unmute() {
        guard let id = UserDefaults.standard.string(forKey: key) else { return }
        UserDefaults.standard.removeObject(forKey: key)
        // The same output, even if you've plugged in headphones since.
        if let device = devices().first(where: { uid(of: $0) == id }) { _ = setMuted(device, false) }
    }

    // MARK: Core Audio

    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private static let defaultOutputAddress = address(kAudioHardwarePropertyDefaultOutputDevice)
    private static let devicesAddress = address(kAudioHardwarePropertyDevices)
    private static let uidAddress = address(kAudioDevicePropertyDeviceUID)
    private static let muteAddress = address(kAudioDevicePropertyMute, scope: kAudioObjectPropertyScopeOutput)

    private static func address(
        _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// Reads one property into `value`. Returns whether that worked.
    private static func read<Value>(
        _ address: AudioObjectPropertyAddress, of object: AudioObjectID, into value: inout Value
    ) -> Bool {
        var address = address, size = UInt32(MemoryLayout<Value>.size)
        return withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) == noErr
        }
    }

    private static func defaultOutput() -> AudioObjectID? {
        var device = AudioObjectID(kAudioObjectUnknown)
        return read(defaultOutputAddress, of: system, into: &device) && device != kAudioObjectUnknown ? device : nil
    }

    private static func devices() -> [AudioObjectID] {
        var address = devicesAddress, size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var devices = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        return AudioObjectGetPropertyData(system, &address, 0, nil, &size, &devices) == noErr ? devices : []
    }

    private static func uid(of device: AudioObjectID) -> String? {
        var uid: Unmanaged<CFString>?
        return read(uidAddress, of: device, into: &uid) ? uid?.takeRetainedValue() as String? : nil
    }

    /// Nil if this output has no mute, as with some HDMI displays.
    private static func isMuted(_ device: AudioObjectID) -> Bool? {
        var isMuted: UInt32 = 0
        return read(muteAddress, of: device, into: &isMuted) ? isMuted != 0 : nil
    }

    private static func setMuted(_ device: AudioObjectID, _ muted: Bool) -> Bool {
        var address = muteAddress, value: UInt32 = muted ? 1 : 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectSetPropertyData(device, &address, 0, nil, size, &value) == noErr
    }
}
