import AppKit
import Combine
import CoreAudio
import Network

/// One consistent read of the audio hardware the Live Activities watcher
/// cares about. Core Audio property access is synchronous IPC, so these are
/// plain nonisolated functions which the main-actor center only calls inside
/// detached work.
struct LiveAudioSnapshot: Sendable {
    var outputID: AudioObjectID
    var outputName: String?
    var outputIsBluetooth: Bool
    var outputVolume: Float?
    var inputID: AudioObjectID
    var inputIsRunning: Bool
}

enum LiveAudioHardware {
    static let volumeSelector: AudioObjectPropertySelector = 0x766D_7663 /* 'vmvc', virtual main volume */

    static func snapshot() -> LiveAudioSnapshot {
        let output = AudioOutput.currentDevice()
        let outputID = output?.id ?? AudioObjectID(kAudioObjectUnknown)
        let inputID = defaultInputDevice()
        return LiveAudioSnapshot(
            outputID: outputID,
            outputName: output?.name,
            outputIsBluetooth: output.map {
                $0.transport == kAudioDeviceTransportTypeBluetooth || $0.transport == kAudioDeviceTransportTypeBluetoothLE
            } ?? false,
            outputVolume: volume(of: outputID),
            inputID: inputID,
            inputIsRunning: inputID == AudioObjectID(kAudioObjectUnknown) ? false : isRunning(inputID)
        )
    }

    static func volume(of device: AudioObjectID) -> Float? {
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        var property = address(volumeSelector, scope: kAudioDevicePropertyScopeOutput)
        guard AudioObjectGetPropertyData(device, &property, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    static func isRunning(_ device: AudioObjectID) -> Bool {
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var property = address(kAudioDevicePropertyDeviceIsRunningSomewhere)
        AudioObjectGetPropertyData(device, &property, 0, nil, &size, &running)
        return running != 0
    }

    static func defaultInputDevice() -> AudioObjectID {
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var property = address(kAudioHardwarePropertyDefaultInputDevice)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &size, &device)
        return device
    }

    static func address(_ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
}
