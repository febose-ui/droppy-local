import AppKit
import Darwin
import os

/// Measures busy main-run-loop turns without a timer. It cannot report an
/// unrecovered deadlock; the existing watchdog and macOS reports cover those.
@MainActor
final class MainRunLoopMonitor {
    static let shared = MainRunLoopMonitor()
    private let log = OSLog(subsystem: AppIdentity.bundleID, category: "MainRunLoop")
    private var observer: CFRunLoopObserver?
    private var began: TimeInterval?
    private var beganWallClock: TimeInterval?
    let threshold: TimeInterval
    private let onStall: (TimeInterval) -> Void

    init(threshold: TimeInterval = 0.1, onStall: @escaping (TimeInterval) -> Void = { elapsed in
        DispatchQueue.global(qos: .utility).async {
            MainThreadWatchdog.shared.write(String(format: "main run-loop turn %.3fs", elapsed))
        }
    }) {
        self.threshold = threshold
        self.onStall = onStall
    }

    nonisolated static func stallValidationFields(duration: TimeInterval, began: TimeInterval, ended: TimeInterval) -> [String: String] {
        [
            "durationMilliseconds": String(duration * 1000),
            "began": String(began),
            "ended": String(ended),
        ]
    }

    func start() {
        guard observer == nil else { return }
        began = ProcessInfo.processInfo.systemUptime
        beganWallClock = Date().timeIntervalSince1970
        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, 0) { [weak self] _, activity in
            onMain { self?.observed(activity) }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        // Opt-in stack diagnostics. This is one Bool read when the key is off;
        // the Mach call is inside the closure so it is never made while off.
        HangInstrumentation.shared.startIfEnabled { mach_thread_self() }
    }

    func stop() {
        if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
        observer = nil
        began = nil
        beganWallClock = nil
    }

    private func observed(_ activity: CFRunLoopActivity) {
        let now = ProcessInfo.processInfo.systemUptime
        let wallNow = Date().timeIntervalSince1970
        if activity == .afterWaiting {
            began = now
            beganWallClock = wallNow
            return
        }
        guard let began, let beganWallClock else { return }
        self.began = nil
        self.beganWallClock = nil
        let elapsed = now - began
        if elapsed >= threshold {
            ValidationRecorder.event("main-run-loop-turn", fields: Self.stallValidationFields(
                duration: elapsed,
                began: beganWallClock,
                ended: wallNow
            ))
            os_signpost(.event, log: log, name: "Main thread stall", "%.1f ms", elapsed * 1000)
            onStall(elapsed)
        }
    }
}

// MARK: - Opt-in hang stack instrumentation

/// The exact key that turns stack sampling on. Only a Bool `true` enables it;
/// missing, false or a non-Bool value all leave the disabled path untouched.
/// Documented in docs/hang-analysis.md.
struct HangCapturePolicy {
    static let key = "settings.diagnostics.hangStacks"
    static let logFileName = "hang-stacks.log"

    let enabled: Bool

    init(defaults: UserDefaults = .droppy) {
        enabled = defaults.bool(forKey: Self.key)
    }
}

/// Reads the state of the blocked (main) thread from a background thread with
/// public Mach APIs, then symbolizes each program counter with `dladdr`. This
/// is a best-effort sample: a stalled thread is sampled repeatedly, and the
/// frame-pointer walk degrades to the single PC when frames are omitted (as
/// optimized Swift often does). No private API and no pause of the target.
enum MainThreadStackSampler {
    static func sampleStack(_ thread: thread_t) -> [String] {
        var pc: UInt64 = 0
        var fp: UInt64 = 0
        #if arch(x86_64)
        var state = x86_thread_state64_t()
        let count = mach_msg_type_number_t(MemoryLayout<x86_thread_state64_t>.size / MemoryLayout<UInt32>.size)
        var used = count
        let flavor: thread_state_flavor_t = x86_THREAD_STATE64
        let kr = withUnsafeMutablePointer(to: &state) { sp in
            sp.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { ip in
                thread_get_state(thread, flavor, ip, &used)
            }
        }
        if kr == KERN_SUCCESS { pc = state.__rip; fp = state.__rbp }
        #elseif arch(arm64)
        var state = arm_thread_state64_t()
        let count = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<UInt32>.size)
        var used = count
        let flavor: thread_state_flavor_t = ARM_THREAD_STATE64
        let kr = withUnsafeMutablePointer(to: &state) { sp in
            sp.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { ip in
                thread_get_state(thread, flavor, ip, &used)
            }
        }
        if kr == KERN_SUCCESS { pc = state.__pc; fp = state.__fp }
        #endif

        guard pc != 0 else { return [] }
        var frames: [String] = []
        if let first = symbolize(pc) { frames.append(first) }

        // Best-effort frame-pointer chain: return address at fp+8, caller fp
        // at fp (both arm64 and x86_64). A bogus or omitted chain just stops.
        var depth = 0
        while fp != 0, depth < 24, frames.count < 24 {
            defer { depth += 1 }
            guard let returnAddress = readWord(fp + 8), returnAddress != 0,
                  let line = symbolize(returnAddress) else { break }
            frames.append(line)
            guard let caller = readWord(fp), caller > fp, (caller - fp) <= (1 << 20) else { break }
            fp = caller
        }
        return frames
    }

    /// Reads one 64-bit word from the sampled thread's stack. `vm_read_overwrite`
    /// returns an error instead of crashing the process on a stale address.
    private static func readWord(_ address: UInt64) -> UInt64? {
        var value: UInt64 = 0
        var out: vm_size_t = 8
        let kr = withUnsafeMutableBytes(of: &value) { buffer in
            vm_read_overwrite(mach_task_self_, vm_address_t(address), vm_size_t(8),
                              vm_address_t(bitPattern: buffer.baseAddress!), &out)
        }
        return kr == KERN_SUCCESS && out == 8 ? value : nil
    }

    static func symbolize(_ address: UInt64) -> String? {
        guard let pointer = UnsafeRawPointer(bitPattern: UInt(address)) else { return nil }
        var info = Dl_info()
        guard dladdr(pointer, &info) != 0 else { return "0x\(String(address, radix: 16))" }
        let image = info.dli_fname.map { (String(cString: $0) as NSString).lastPathComponent } ?? "?"
        let base = UInt64(UInt(bitPattern: info.dli_fbase))
        let offset = address >= base ? address - base : 0
        if let symbol = info.dli_sname {
            let name = String(cString: symbol)
            let symbolAddress = UInt64(UInt(bitPattern: info.dli_saddr))
            let symbolOffset = address >= symbolAddress ? address - symbolAddress : 0
            return "\(image) \(name) + \(symbolOffset)"
        }
        return "\(image) + \(offset)"
    }
}

/// Turns sampled frames and a duration into one log entry. Sampling and writing
/// are injected so the format and lifecycle are testable without a real stall.
final class HangStackRecorder: Sendable {
    typealias FrameSampler = @Sendable () -> [String]
    typealias LineWriter = @Sendable (String) -> Void


    private let sampleFrames: FrameSampler
    private let writeLine: LineWriter
    private let maxFrames: Int
    private let frames = OSAllocatedUnfairLock(initialState: [String]())

    init(sampleFrames: @escaping FrameSampler, writeLine: @escaping LineWriter, maxFrames: Int = 24) {
        self.sampleFrames = sampleFrames
        self.writeLine = writeLine
        self.maxFrames = maxFrames
    }

    func reset() { frames.withLock { $0.removeAll(keepingCapacity: true) } }

    /// Snapshot of frames collected so far, for tests and logging diagnostics.
    var collectedFrames: [String] { frames.withLock { $0 } }

    /// Sample the blocked thread once. Only ever called from the sampler queue.
    func capture() {
        frames.withLock { frames in
            guard frames.count < maxFrames else { return }
            for frame in sampleFrames() where frames.count < maxFrames {
                if !frames.contains(frame) { frames.append(frame) }
            }
        }
    }

    /// Complete a stall: write duration + sampled frames to the dedicated log,
    /// then clear so samples from one stall never leak into the next.
    func finish(duration: TimeInterval) {
        let collected = frames.withLock { frames in
            defer { frames.removeAll(keepingCapacity: true) }
            return frames
        }
        writeLine(Self.format(duration: duration, frames: collected))
    }

    static func format(duration: TimeInterval, frames: [String]) -> String {
        let stamp = Date().ISO8601Format()
        let body = frames.isEmpty ? ["  <no frames sampled>"] : frames.map { "  \($0)" }
        return "\(stamp) main thread stalled \(String(format: "%.3f", duration))s\n"
            + body.joined(separator: "\n") + "\n"
    }
}

/// Opt-in background sampler. While a ping to the main queue is unanswered it
/// samples the main thread's stack every `sampleInterval`; once answered it
/// writes one entry (duration + frames) to `hang-stacks.log`. Nothing runs here
/// unless the defaults key is on, and no sampling or file IO happens on main.
final class HangInstrumentation: @unchecked Sendable {
    static let shared = HangInstrumentation()

    private let queue = DispatchQueue(label: "droppy.hang.sampler", qos: .utility)
    private let sampleInterval: TimeInterval
    private let stallThreshold: TimeInterval
    private let logURL: URL
    private var timer: DispatchSourceTimer?
    private var pendingSince: Date?
    private var recorder: HangStackRecorder?
    private var isRunning = false

    init(sampleInterval: TimeInterval = 0.1, stallThreshold: TimeInterval = 0.1,
         logURL: URL = AppRuntime.home
            .appendingPathComponent("Library/Logs/DroppyLocal/\(HangCapturePolicy.logFileName)")) {
        self.sampleInterval = sampleInterval
        self.stallThreshold = stallThreshold
        self.logURL = logURL
    }

    static func shouldStart(defaults: UserDefaults = .droppy) -> Bool {
        HangCapturePolicy(defaults: defaults).enabled
    }

    /// Called from MainRunLoopMonitor.start() on the main thread. `mainThread`
    /// is evaluated only after the key check, so the disabled path does zero
    /// stack work: no Mach call, no queue, no timer, no file.
    func startIfEnabled(mainThread: @escaping @Sendable () -> thread_t, defaults: UserDefaults = .droppy) {
        guard HangCapturePolicy(defaults: defaults).enabled else { return }
        let thread = mainThread()
        queue.async { [self] in
            guard !isRunning else { return }
            isRunning = true
            let recorder = HangStackRecorder(
                sampleFrames: { MainThreadStackSampler.sampleStack(thread) },
                writeLine: { [weak self] line in self?.append(line) }
            )
            self.recorder = recorder
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + sampleInterval, repeating: sampleInterval,
                           leeway: .milliseconds(20))
            timer.setEventHandler { [weak self] in self?.tick() }
            timer.resume()
            self.timer = timer
        }
    }

    func stop() {
        queue.async { [self] in
            guard isRunning else { return }
            isRunning = false
            timer?.cancel()
            timer = nil
            recorder = nil
            pendingSince = nil
        }
    }

    private func tick() {
        if pendingSince != nil {
            // Main queue has not answered the ping: the main thread is busy.
            recorder?.capture()
            return
        }
        let sent = Date()
        pendingSince = sent
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.queue.async {
                guard let since = self.pendingSince else { return }
                let duration = Date().timeIntervalSince(since)
                if duration >= self.stallThreshold { self.recorder?.finish(duration: duration) }
                else { self.recorder?.reset() }
                self.pendingSince = nil
            }
        }
    }

    private func append(_ line: String) {
        let folder = logURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let handle = try? FileHandle(forWritingTo: logURL) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: logURL)
        }
    }
}
