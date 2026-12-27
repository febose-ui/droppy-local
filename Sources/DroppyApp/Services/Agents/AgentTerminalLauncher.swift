import AppKit
import Darwin
import Foundation
import os

/// A session Droppy started in Terminal: which agent, where, when, and how to
/// find it again (Claude takes a session id up front; the others are found by
/// folder and start time).
struct AgentLaunch: Codable, Equatable, Sendable {
    var tool: String
    var folder: String
    var launchedAt: Date
    var sessionID: String?
    /// The repo it was started from when it runs in its own worktree.
    var worktreeOf: String?
}

/// Starts and resumes Claude Code, Codex and OpenCode in Terminal, and brings a
/// running session's terminal tab to the front. Used by New agent, Resume, the
/// Notes hand-off and Hand to.
enum AgentTerminalLauncher {
    static let tools: [AgentSession.Tool] = [.claude, .codex, .opencode]

    static func binary(for tool: AgentSession.Tool) -> String? {
        switch tool {
        case .claude: "claude"
        case .codex: "codex"
        case .opencode: "opencode"
        default: nil
        }
    }

    private struct CLIPathCacheKey: Hashable, Sendable {
        let tool: AgentSession.Tool
        let homePath: String
    }

    private struct CLIPathCacheEntry: Sendable {
        let path: String?
        let expiresAt: Date
    }

    private static let cliPathCache = OSAllocatedUnfairLock(
        initialState: BoundedCache<CLIPathCacheKey, CLIPathCacheEntry>(maximumEntries: 16)
    )
    private static let cliPathTTL: TimeInterval = 30

    static func invalidateCLIPathCache() {
        cliPathCache.withLock { $0.removeAll() }
    }

    /// Where the CLIs install themselves; the app doesn't get the shell's PATH.
    /// Default filesystem lookups are cached for 30s (bounded to 16 entries) so
    /// SwiftUI sheets and hand-off choosers do not stat PATH on every redraw.
    static func cliPath(for tool: AgentSession.Tool, home: URL = AppRuntime.home) -> String? {
        guard binary(for: tool) != nil else { return nil }
        let key = CLIPathCacheKey(tool: tool, homePath: home.path)
        let now = Date()
        if let cached = cliPathCache.withLock({ $0[key] }), cached.expiresAt > now {
            return cached.path
        }
        let found = cliPath(for: tool, home: home) { FileManager.default.isExecutableFile(atPath: $0) }
        cliPathCache.withLock { $0.insert(CLIPathCacheEntry(path: found, expiresAt: now.addingTimeInterval(cliPathTTL)), forKey: key) }
        return found
    }

    /// Uncached CLI lookup using a caller-supplied predicate (used by tests and custom probes).
    static func cliPath(for tool: AgentSession.Tool, home: URL = AppRuntime.home,
                        exists: (String) -> Bool) -> String? {
        guard let name = binary(for: tool) else { return nil }
        let folders = [".local/bin", ".opencode/bin", ".claude/local", ".bun/bin", ".npm-global/bin", ".volta/bin",
                       ".local/share/mise/shims", ".asdf/shims"].map { home.appendingPathComponent($0).path }
            + ["/opt/homebrew/bin", "/usr/local/bin"]
        return folders.map { "\($0)/\(name)" }.first(where: exists)
    }

    /// A new session with a task.
    static func startArguments(for tool: AgentSession.Tool, task: String, sessionID: String?) -> [String] {
        switch tool {
        case .claude: (sessionID.map { ["--session-id", $0] } ?? []) + [task]
        case .opencode: ["--prompt", task]
        default: [task]
        }
    }

    /// The same conversation again; nil when the agent can't be resumed by id.
    static func resumeArguments(for tool: AgentSession.Tool, sessionID: String) -> [String]? {
        switch tool {
        case .claude: ["--resume", sessionID]
        case .codex: ["resume", sessionID]
        case .opencode: ["--session", sessionID]
        default: nil
        }
    }

    static func shellQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// A one-shot Terminal script: it deletes itself, moves to the folder and
    /// starts the agent there.
    static func script(cli: String, arguments: [String], folder: String) -> String {
        """
        #!/bin/zsh -l
        rm -f -- "$0"
        cd -- \(shellQuote(folder)) || { echo \(shellQuote("Droppy: can't open " + folder)); exit 1; }
        exec \(([cli] + arguments).map(shellQuote).joined(separator: " "))

        """
    }

    enum StartError: Error, Equatable { case notInstalled, folderMissing, couldNotWrite, notResumable, worktreeFailed(String) }

    /// Starts `tool` in Terminal in `folder` with `task`.
    @MainActor
    static func start(tool: AgentSession.Tool, task: String, folder: URL, ownWorktree: Bool = false, now: Date = Date()) -> Result<AgentLaunch, StartError> {
        guard let cli = cliPath(for: tool) else { return .failure(.notInstalled) }
        guard isFolder(folder) else { return .failure(.folderMissing) }
        var workFolder = folder
        var worktreeOf: String?
        if ownWorktree {
            // A separate checkout on a new branch; the user's checkout is untouched.
            switch AgentWorktrees.create(from: folder, task: task, now: now) {
            case .success(let made):
                workFolder = made
                worktreeOf = AgentGit.topLevel(folder.path)
            case .failure(let failure):
                return .failure(.worktreeFailed(String(describing: failure)))
            }
        }
        let sessionID = tool == .claude ? UUID().uuidString.lowercased() : nil
        let text = script(cli: cli, arguments: startArguments(for: tool, task: task, sessionID: sessionID), folder: workFolder.path)
        guard openInTerminal(text) else { return .failure(.couldNotWrite) }
        return .success(AgentLaunch(tool: tool.rawValue, folder: workFolder.path, launchedAt: now, sessionID: sessionID, worktreeOf: worktreeOf))
    }

    /// Opens the session again where it ran.
    @MainActor
    static func resume(_ session: AgentSession, now: Date = Date()) -> Result<AgentLaunch, StartError> {
        guard let cli = cliPath(for: session.tool) else { return .failure(.notInstalled) }
        guard let id = session.nativeSessionID, let folder = session.repoPath,
              let arguments = resumeArguments(for: session.tool, sessionID: id) else { return .failure(.notResumable) }
        guard isFolder(URL(fileURLWithPath: folder)) else { return .failure(.folderMissing) }
        guard openInTerminal(script(cli: cli, arguments: arguments, folder: folder)) else { return .failure(.couldNotWrite) }
        return .success(AgentLaunch(tool: session.tool.rawValue, folder: folder, launchedAt: now, sessionID: id))
    }

    static func canResume(_ session: AgentSession) -> Bool {
        !session.isWorking && session.nativeSessionID != nil && session.repoPath != nil
            && resumeArguments(for: session.tool, sessionID: "x") != nil && cliPath(for: session.tool) != nil
    }

    static func isFolder(_ url: URL) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) && isFolder.boolValue
    }

    /// Writes the script under ~/.notchagent/handoff (0700) and opens it in Terminal.
    @MainActor
    private static func openInTerminal(_ text: String) -> Bool {
        let directory = AppRuntime.home.appendingPathComponent(".notchagent/handoff", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = directory.appendingPathComponent("\(UUID().uuidString).command")
        guard FileManager.default.createFile(atPath: file.path, contents: Data(text.utf8), attributes: [.posixPermissions: 0o700]) else { return false }
        let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        NSWorkspace.shared.open([file], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if error != nil { try? FileManager.default.removeItem(at: file) }
        }
        return true
    }

    // MARK: Open terminal

    /// Brings the session's own terminal tab to the front (Terminal or iTerm,
    /// matched by the agent's tty), else its app; false when nothing was found.
    @MainActor
    @discardableResult
    static func openTerminal(pid: Int32?) -> Bool {
        guard let pid, pid > 1 else { return false }
        if let tty = ttyName(of: pid) {
            for app in NSWorkspace.shared.runningApplications {
                switch app.bundleIdentifier {
                case "com.apple.Terminal":
                    if runAppleScript(terminalScript(tty: tty)) { return true }
                case "com.googlecode.iterm2":
                    if runAppleScript(itermScript(tty: tty)) { return true }
                default: break
                }
            }
        }
        return AgentLauncher.activateOwner(of: pid)
    }

    /// "/dev/ttys004" for a process with a controlling terminal.
    static func ttyName(of pid: Int32) -> String? {
        var info = proc_bsdinfo()
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return nil }
        guard let device = terminalDevice(info.e_tdev), let name = devname(device, S_IFCHR) else { return nil }
        return "/dev/" + String(cString: name)
    }

    /// The controlling terminal's device number, or nil when there is none.
    /// A process without a terminal (one started by T3 or a desktop app)
    /// reports NODEV, 0xFFFFFFFF. `dev_t` is a signed Int32, so converting
    /// that with `dev_t(_:)` trapped and took the whole app down when Open
    /// terminal was clicked; check the raw value, then keep the bits.
    static func terminalDevice(_ raw: UInt32) -> dev_t? {
        guard raw != UInt32.max, raw != 0 else { return nil }
        return dev_t(bitPattern: raw)
    }

    static func terminalScript(tty: String) -> String {
        """
        tell application "Terminal"
            repeat with w in windows
                repeat with t in tabs of w
                    if tty of t is "\(tty)" then
                        set selected of t to true
                        set index of w to 1
                        activate
                        return "ok"
                    end if
                end repeat
            end repeat
        end tell
        return "none"
        """
    }

    static func itermScript(tty: String) -> String {
        """
        tell application "iTerm2"
            repeat with w in windows
                repeat with t in tabs of w
                    repeat with s in sessions of t
                        if tty of s is "\(tty)" then
                            select t
                            select w
                            activate
                            return "ok"
                        end if
                    end repeat
                end repeat
            end repeat
        end tell
        return "none"
        """
    }

    @MainActor
    private static func runAppleScript(_ source: String) -> Bool {
        var error: NSDictionary?
        return NSAppleScript(source: source)?.executeAndReturnError(&error).stringValue == "ok"
    }
}
