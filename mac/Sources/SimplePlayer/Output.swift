import CoreAudio
import Foundation

// Which output the Mac is playing through.
enum Output {
    static func onHeadphones() -> Bool {
        var device = AudioDeviceID(0)
        guard get(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, &device) else { return false }
        var source = UInt32(0)                               // the headphone jack
        if get(device, kAudioDevicePropertyDataSource, kAudioDevicePropertyScopeOutput, &source), source == 0x6864706E { return true }     // 'hdpn'
        var name: Unmanaged<CFString>?
        guard get(device, kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal, &name), let text = name?.takeRetainedValue() as String? else { return false }
        return text.range(of: "headphone|headset|airpods|earphone|earbud|buds|beats", options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func get<T>(_ object: AudioObjectID, _ what: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope, _ value: inout T) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: what, mScope: scope, mElement: kAudioObjectPropertyElementMain), size = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) == noErr }
    }

    static func whenChanged(_ action: @escaping () -> Void) {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { _, _ in action() }
    }
}
