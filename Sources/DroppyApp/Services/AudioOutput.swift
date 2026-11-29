import CoreAudio
import Foundation

/// Reads and switches the system's default audio output device, for the Music
/// tab and Now Playing's output button.
enum AudioOutput {
    struct Device: Identifiable, Equatable, Sendable {
        let id: AudioDeviceID
        let name: String
        let transport: UInt32

        var symbol: String { AudioOutput.symbol(name: name, transport: transport) }
    }

    static func currentDeviceName() -> String? {
        currentDeviceID().flatMap(name(of:))
    }

    static func currentDevice() -> Device? {
        currentDeviceID().flatMap(device)
    }

    static func currentDeviceID() -> AudioDeviceID? {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = globalAddress(kAudioHardwarePropertyDefaultOutputDevice)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID) == noErr,
              deviceID != kAudioObjectUnknown else { return nil }
        return deviceID
    }

    /// Every device that can play sound, in the system's order.
    /// Output devices and the current one, read on a utility task so a view's
    /// appearance never waits on Core Audio IPC.
    static func snapshotOffMain() async -> ([Device], Device?) {
        await Task.detached(priority: .userInitiated) { (devices(), currentDevice()) }.value
    }

    /// The current output device, read on a utility task. Tooltips and view
    /// bodies must use this rather than `currentDevice()`: Core Audio property
    /// reads are synchronous IPC and can occasionally cost many frames.
    static func currentDeviceOffMain() async -> Device? {
        await Task.detached(priority: .utility) { currentDevice() }.value
    }

    /// Switches the default output off the caller's actor for the same reason.
    @discardableResult
    static func setDefaultOffMain(_ id: AudioDeviceID) async -> Bool {
        await Task.detached(priority: .userInitiated) { setDefault(id) }.value
    }

    static func devices() -> [Device] {
        var address = globalAddress(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter(hasOutput).compactMap(device)
    }

    @discardableResult
    static func setDefault(_ id: AudioDeviceID) -> Bool {
        var deviceID = id
        var address = globalAddress(kAudioHardwarePropertyDefaultOutputDevice)
        let size = UInt32(MemoryLayout<AudioDeviceID>.size)
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, size, &deviceID) == noErr
    }

    /// A short label for narrow tiles. The menu keeps the full Core Audio
    /// name; only generic built-in suffixes are elided because they carry no
    /// distinguishing information there.
    static func compactName(name: String, transport: UInt32) -> String {
        if transport == kAudioDeviceTransportTypeBuiltIn, name.hasSuffix(" Speakers") {
            return String(name.dropLast(" Speakers".count))
        }
        if transport == kAudioDeviceTransportTypeBuiltIn, name == "External Headphones" { return "Headphones" }
        return name
    }

    /// The glyph for a device: what it is by name first, then how it connects.
    static func symbol(name: String, transport: UInt32) -> String {
        let lowered = name.lowercased()
        if lowered.contains("airpods max") { return "airpodsmax" }
        if lowered.contains("airpods pro") { return "airpodspro" }
        if lowered.contains("airpods") { return "airpods" }
        if lowered.contains("homepod") { return "homepod.fill" }
        if lowered.contains("headphone") { return "headphones" }
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn:
            return lowered.contains("macbook") ? "laptopcomputer" : "desktopcomputer"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            return "headphones"
        case kAudioDeviceTransportTypeAirPlay:
            return "airplayaudio"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort, kAudioDeviceTransportTypeThunderbolt:
            return "display"
        default:
            return "hifispeaker.fill"
        }
    }

    private static func device(_ id: AudioDeviceID) -> Device? {
        guard let name = name(of: id) else { return nil }
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = globalAddress(kAudioDevicePropertyTransportType)
        _ = AudioObjectGetPropertyData(id, &address, 0, nil, &size, &transport)
        return Device(id: id, name: name, transport: transport)
    }

    private static func name(of id: AudioDeviceID) -> String? {
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var address = globalAddress(kAudioObjectPropertyName)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name) == noErr,
              let value = name?.takeRetainedValue() else { return nil }
        return value as String
    }

    private static func hasOutput(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr && size > 0
    }

    private static func globalAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    }
}
