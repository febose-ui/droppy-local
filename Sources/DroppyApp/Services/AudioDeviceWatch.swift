import AppKit
import Combine
import CoreAudio
import Network

/// One CoreAudio property listener on one audio device. `watch` removes the
/// previous registration before adding the new one, so switching the default
/// output or input device cannot pile up listeners in the audio server the
/// way the bare add-only calls used to. The HAL calls are injectable so the
/// swap semantics are testable without real devices.
@MainActor
final class AudioDeviceWatch {
    typealias Add = (AudioObjectID, UnsafePointer<AudioObjectPropertyAddress>, DispatchQueue, @escaping AudioObjectPropertyListenerBlock) -> OSStatus
    typealias Remove = (AudioObjectID, UnsafePointer<AudioObjectPropertyAddress>, DispatchQueue, @escaping AudioObjectPropertyListenerBlock) -> OSStatus

    let queue: DispatchQueue
    let add: Add
    let remove: Remove
    var watched: (device: AudioObjectID, property: AudioObjectPropertyAddress, listener: AudioObjectPropertyListenerBlock)?
    /// The device a listener is currently registered on; nil when none is.
    var device: AudioObjectID?

    init(queue: DispatchQueue = .main,
         add: @escaping Add = AudioObjectAddPropertyListenerBlock,
         remove: @escaping Remove = AudioObjectRemovePropertyListenerBlock) {
        self.queue = queue
        self.add = add
        self.remove = remove
    }

    /// Registers `listener` for `property` on `device`, first removing the
    /// listener registered by an earlier `watch`, if any. A failed add leaves
    /// the watch empty: nothing was registered, so nothing is removed later.
    func watch(_ device: AudioObjectID, _ property: AudioObjectPropertyAddress, listener: @escaping AudioObjectPropertyListenerBlock) {
        unwatch()
        var property = property
        guard add(device, &property, queue, listener) == noErr else { return }
        watched = (device, property, listener)
        self.device = device
    }

    /// Removes the registered listener, if there is one.
    func unwatch() {
        guard let old = watched else { return }
        watched = nil
        device = nil
        var property = old.property
        _ = remove(old.device, &property, queue, old.listener)
    }
}
