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
        guard UserDefaults.standard.string(forKey: key) == nil, let device = defaultOutput(), let id = uid(of: device),
              isMuted(device) == false else { return }  // Already muted by you: leave it that way.
        UserDefaults.standard.set(id, forKey: key)
        if !setMuted(device, true) { UserDefaults.standard.removeObject(forKey: key) }
    }

    /// Only undoes Hush's own mute. Also called at launch, in case Hush didn't get to do it last time.
    static func unmute() {
        guard let id = UserDefaults.standard.string(forKey: key) else { return }
        UserDefaults.standard.removeObject(forKey: key)
        // The same output, even if you've plugged in headphones since.
        if let device = devices().first(where: { uid(of: $0) == id }) { _ = setMuted(device, false) }
    }

    // MARK: Core Audio

    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func defaultOutput() -> AudioObjectID? {
        var at = address(kAudioHardwarePropertyDefaultOutputDevice), id = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &at, 0, nil, &size, &id)
        return status == noErr && id != kAudioObjectUnknown ? id : nil
    }

    private static func devices() -> [AudioObjectID] {
        var at = address(kAudioHardwarePropertyDevices), size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &at, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        return AudioObjectGetPropertyData(system, &at, 0, nil, &size, &ids) == noErr ? ids : []
    }

    private static func uid(of device: AudioObjectID) -> String? {
        var at = address(kAudioDevicePropertyDeviceUID), value: Unmanaged<CFString>?, size = UInt32(MemoryLayout<CFString?>.size)
        return AudioObjectGetPropertyData(device, &at, 0, nil, &size, &value) == noErr ? value?.takeRetainedValue() as String? : nil
    }

    /// Nil if this output has no mute, as with some HDMI displays.
    private static func isMuted(_ device: AudioObjectID) -> Bool? {
        var at = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput), value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &at, 0, nil, &size, &value) == noErr ? value != 0 : nil
    }

    private static func setMuted(_ device: AudioObjectID, _ muted: Bool) -> Bool {
        var at = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput), value: UInt32 = muted ? 1 : 0
        return AudioObjectSetPropertyData(device, &at, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }
}
