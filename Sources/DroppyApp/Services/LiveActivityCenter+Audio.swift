import AppKit
import Combine
import CoreAudio
import Network

extension LiveActivityCenter {
    func address(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    func watchAudio() {
        // App-lifetime Core Audio registration: the center is a singleton, callbacks capture it weakly, and detached registration keeps startup IPC off the main actor.
        Task.detached(priority: .utility) { [weak self] in
            let queue = DispatchQueue.main
            var output = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &output, queue) { [weak self] _, _ in
                onMain { self?.refreshAudio(announceOutput: true) }
            }
            var input = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultInputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &input, queue) { [weak self] _, _ in
                onMain { self?.refreshAudio(announceOutput: false) }
            }
            await self?.refreshAudio(announceOutput: false)
        }
    }

    /// Reads the output/input state as one detached snapshot, then applies it
    /// on the main actor. Core Audio property reads are synchronous IPC: they
    /// are usually sub-millisecond here, but a measured cold read on this Mac
    /// once took 73 ms, so they must never sit in startup, view rendering or a
    /// device-change callback on the main thread.
    func refreshAudio(announceOutput: Bool) {
        audioSnapshotGeneration &+= 1
        audioAnnouncementPending = audioAnnouncementPending || announceOutput
        let generation = audioSnapshotGeneration
        Task { [weak self] in
            let snapshot = await StructuredOffMain.immediate(priority: .utility) { LiveAudioHardware.snapshot() }
            self?.applyAudioSnapshot(snapshot, generation: generation)
        }
    }

    func applyAudioSnapshot(_ snapshot: LiveAudioSnapshot, generation: UInt64) {
        guard generation == audioSnapshotGeneration else { return }
        let shouldAnnounce = audioAnnouncementPending
        audioAnnouncementPending = false

        if snapshot.outputID != outputDevice {
            outputDevice = snapshot.outputID
            lastVolume = snapshot.outputVolume
            let watched = snapshot.outputID
            outputWatch.watch(snapshot.outputID, address(LiveAudioHardware.volumeSelector, scope: kAudioDevicePropertyScopeOutput)) { [weak self] _, _ in
                onMain { self?.volumeChanged(on: watched) }
            }
            if shouldAnnounce, snapshot.outputIsBluetooth {
                let name = snapshot.outputName ?? L10n.s("Headphones")
                post("airpods", symbol: name.localizedCaseInsensitiveContains("airpods") ? "airpods" : "headphones", tint: "#FFFFFF", title: name, detail: L10n.s("Connected"))
            }
        }

        guard snapshot.inputID != inputDevice, snapshot.inputID != AudioObjectID(kAudioObjectUnknown) else { return }
        inputDevice = snapshot.inputID
        micRunning = snapshot.inputIsRunning
        let watchedInput = snapshot.inputID
        inputWatch.watch(snapshot.inputID, address(kAudioDevicePropertyDeviceIsRunningSomewhere)) { [weak self] _, _ in
            onMain { self?.micChanged(on: watchedInput) }
        }
    }

    func volumeChanged(on device: AudioObjectID) {
        guard device == outputDevice else { return }
        volumeReadGeneration &+= 1
        let generation = volumeReadGeneration
        Task { [weak self] in
            let level = await StructuredOffMain.immediate(priority: .utility) { LiveAudioHardware.volume(of: device) }
            self?.applyVolume(level, on: device, generation: generation)
        }
    }

    func applyVolume(_ level: Float?, on device: AudioObjectID, generation: UInt64) {
        guard generation == volumeReadGeneration, device == outputDevice,
              let level, level != lastVolume else { return }
        lastVolume = level
        post("volume", symbol: level == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill", tint: "#FFFFFF", title: L10n.s("Volume"), level: Double(level), duration: 1.4)
    }

    func micChanged(on device: AudioObjectID) {
        guard device == inputDevice else { return }
        micReadGeneration &+= 1
        let generation = micReadGeneration
        Task { [weak self] in
            let running = await StructuredOffMain.immediate(priority: .utility) { LiveAudioHardware.isRunning(device) }
            self?.applyMicRunning(running, on: device, generation: generation)
        }
    }

    func applyMicRunning(_ running: Bool, on device: AudioObjectID, generation: UInt64) {
        guard generation == micReadGeneration, device == inputDevice, running != micRunning else { return }
        micRunning = running
        post("recording", symbol: running ? "mic.fill" : "mic.slash.fill", tint: running ? "#FF9F0A" : "#8E8E93", title: L10n.s("Microphone"), detail: running ? L10n.s("In use") : L10n.s("Off"))
    }

}
