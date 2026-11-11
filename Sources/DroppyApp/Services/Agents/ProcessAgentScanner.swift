import Darwin
import Foundation

/// One process as the scanner sees it. Built from `sysctl`/`libproc` live,
/// or by hand in tests.
struct ProcessSnapshot: Equatable, Sendable {
    let pid: Int32
    let ppid: Int32
    /// The short command name (`p_comm`, at most 16 characters).
    let comm: String
    let argv: [String]
    let cwd: String?
    /// User + system CPU seconds so far.
    let cpu: TimeInterval
    let started: Date
}

/// Finds the observe-only agents: Gemini CLI, Cursor's agent CLI and GitHub
/// Copilot CLI. None of them report to Droppy, so they're seen from outside:
/// a matching process is a session, its working folder is the project, CPU
/// spent since the last look (or a child it's running) means it's working.
/// Claude Code and Codex are left to their own session records and hooks.
struct ProcessAgentScanner {
    /// CPU share over the last interval above which an agent counts as working.
    static let busyShare = 0.04

    private var samples: [Int32: (cpu: TimeInterval, at: Date, working: Bool, since: Date)] = [:]

    /// Which observe-only tool `argv` runs, if any. Node-based CLIs show up as
    /// `node <path to the package>`, so the package path decides; editor
    /// language servers (`@github/copilot-language-server`) don't match.
    static func tool(comm: String, argv: [String]) -> AgentSession.Tool? {
        let names = ([comm] + argv.prefix(3)).map { ($0 as NSString).lastPathComponent.lowercased() }
        let paths = argv.prefix(3).map { $0.lowercased() }
        if names.contains("gemini") || paths.contains(where: { $0.contains("/@google/gemini-cli/") }) { return .gemini }
        if names.contains("cursor-agent") || paths.contains(where: { $0.contains("/cursor-agent/") }) { return .cursor }
        if names.contains("copilot") || paths.contains(where: { $0.contains("/@github/copilot/") }) { return .copilot }
        return nil
    }

    /// Sessions for every matching process, with state from the CPU it used
    /// since the previous call. A CLI that relaunches itself as its own child
    /// counts once, as the parent.
    mutating func sessions(from processes: [ProcessSnapshot], now: Date, tools: Set<AgentSession.Tool>) -> [AgentSession] {
        var matched: [Int32: AgentSession.Tool] = [:]
        for process in processes {
            if let tool = Self.tool(comm: process.comm, argv: process.argv), tools.contains(tool) {
                matched[process.pid] = tool
            }
        }
        let children = Dictionary(grouping: processes, by: \.ppid)

        var result: [AgentSession] = []
        var seen: Set<Int32> = []
        for process in processes {
            guard let tool = matched[process.pid], matched[process.ppid] != tool else { continue }
            seen.insert(process.pid)
            // Its own relaunched copy isn't a tool run; anything else is.
            let running = (children[process.pid] ?? []).filter { matched[$0.pid] != tool }
            let previous = samples[process.pid]
            var busy = !running.isEmpty
            if let previous, now > previous.at {
                let share = (process.cpu - previous.cpu) / now.timeIntervalSince(previous.at)
                busy = busy || share >= Self.busyShare
            }
            let since = previous.map { $0.working == busy ? $0.since : now } ?? process.started
            samples[process.pid] = (process.cpu, now, busy, since)

            let project = process.cwd.map { ($0 as NSString).lastPathComponent } ?? tool.rawValue
            result.append(AgentSession(
                id: "proc-\(tool.idPrefix)-\(process.pid)",
                tool: tool,
                project: project,
                task: "Observing in \(project)",
                activity: busy ? Self.activity(running.first) : nil,
                isWorking: busy,
                startedAt: process.started,
                statusSince: since,
                processID: process.pid,
                repoPath: process.cwd
            ))
        }
        samples = samples.filter { seen.contains($0.key) }
        return result
    }

    private static func activity(_ child: ProcessSnapshot?) -> String {
        guard let child else { return "Thinking" }
        let name = child.comm.lowercased()
        if ["sh", "bash", "zsh", "fish", "dash"].contains(name) { return "Running a command" }
        return "Running \(child.comm)"
    }

    // MARK: Live processes

    /// This user's processes. Arguments and folders are read only for likely
    /// agent hosts (node, bun and the CLIs' own names), so a poll stays cheap.
    static func liveProcesses() -> [ProcessSnapshot] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(bitPattern: getuid())]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return [] }
        let stride = MemoryLayout<kinfo_proc>.stride
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 32)
        size = procs.count * stride
        guard sysctl(&mib, 4, &procs, &size, nil, 0) == 0 else { return [] }
        procs.removeLast(procs.count - size / stride)

        let hosts: Set<String> = ["node", "bun", "deno", "gemini", "cursor-agent", "copilot"]
        let scale = timebaseScale
        return procs.map { info in
            let pid = info.kp_proc.p_pid
            let comm = withUnsafeBytes(of: info.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let start = info.kp_proc.p_starttime
            let interesting = hosts.contains(comm.lowercased())
            return ProcessSnapshot(
                pid: pid,
                ppid: info.kp_eproc.e_ppid,
                comm: comm,
                argv: interesting ? arguments(of: pid) : [],
                cwd: interesting ? workingDirectory(of: pid) : nil,
                cpu: interesting ? cpuSeconds(of: pid, scale: scale) : 0,
                started: Date(timeIntervalSince1970: TimeInterval(start.tv_sec) + TimeInterval(start.tv_usec) / 1_000_000)
            )
        }
    }

    private static func arguments(of pid: Int32) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return [] }
        let argc = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        var index = MemoryLayout<Int32>.size
        // Skip the executable path and the NUL padding after it.
        while index < size, buffer[index] != 0 { index += 1 }
        while index < size, buffer[index] == 0 { index += 1 }
        var argv: [String] = []
        while argv.count < Int(argc), index < size {
            let start = index
            while index < size, buffer[index] != 0 { index += 1 }
            argv.append(String(decoding: buffer[start..<index], as: UTF8.self))
            index += 1
        }
        return argv
    }

    private static func workingDirectory(of pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return path.isEmpty ? nil : path
    }

    private static func cpuSeconds(of pid: Int32, scale: Double) -> TimeInterval {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else { return 0 }
        return Double(info.pti_total_user + info.pti_total_system) * scale / 1_000_000_000
    }

    /// Task CPU times are Mach ticks on Apple silicon; this turns them into ns.
    private static let timebaseScale: Double = {
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        return base.denom == 0 ? 1 : Double(base.numer) / Double(base.denom)
    }()
}
