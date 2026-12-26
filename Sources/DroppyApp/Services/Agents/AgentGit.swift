import Foundation

/// Git helpers for agents: their own worktrees, and checkpoints taken before a
/// command runs. Nothing here touches the user's index, working tree, branch
/// or stash list, except "Undo to checkpoint", which first checkpoints what's
/// there now so it can be undone too.
enum AgentGit {
    struct Result: Equatable {
        let status: Int32
        let output: String
        var ok: Bool { status == 0 }
    }

    @discardableResult
    static func run(_ arguments: [String], in folder: String, environment: [String: String] = [:], trimOutput: Bool = true) -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", folder] + arguments
        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_OPTIONAL_LOCKS"] = "0"
        for (key, value) in environment { env[key] = value }
        process.environment = env
        let output = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        guard (try? process.run()) != nil else { return Result(status: -1, output: "") }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        return Result(status: process.terminationStatus, output: trimOutput ? text.trimmingCharacters(in: .whitespacesAndNewlines) : text)
    }

    /// The repository's top folder, or nil when `folder` isn't in one.
    static func topLevel(_ folder: String) -> String? {
        let result = run(["rev-parse", "--show-toplevel"], in: folder)
        return result.ok && !result.output.isEmpty ? result.output : nil
    }

    static func isRepo(_ url: URL) -> Bool { topLevel(url.path) != nil }
}

/// "Run in its own worktree": a separate checkout on a new branch, so two
/// agents never edit the same files.
enum AgentWorktrees {
    static func isGitRepo(_ url: URL) -> Bool { AgentGit.isRepo(url) }

    /// "Fix the double checkout!" → "fix-the-double-checkout".
    static func slug(_ task: String) -> String {
        let words = task.lowercased().split { !$0.isLetter && !$0.isNumber }.prefix(5)
        let joined = words.joined(separator: "-")
        return joined.isEmpty ? "task" : String(joined.prefix(40))
    }

    enum Failure: Error, Equatable { case notARepo, gitFailed(String) }

    /// Makes `~/.notchagent/worktrees/<repo>/<slug>` on branch `droppy/<slug>`
    /// from the current HEAD, and returns its folder.
    static func create(from folder: URL, task: String, home: URL = AppRuntime.home, now: Date = Date()) -> Swift.Result<URL, Failure> {
        guard let top = AgentGit.topLevel(folder.path) else { return .failure(.notARepo) }
        let repoName = URL(fileURLWithPath: top).lastPathComponent
        let rawTime = now.timeIntervalSince1970
        let safeTime = rawTime.isFinite ? min(Double(Int64.max / 2), max(Double(Int64.min / 2), rawTime)) : 0
        let stamp = String(abs(Int64(safeTime)) % 1_000_000, radix: 36)
        let name = "\(slug(task))-\(stamp)"
        let root = home.appendingPathComponent(".notchagent/worktrees/\(repoName)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let target = root.appendingPathComponent(name)
        let result = AgentGit.run(["worktree", "add", "-b", "droppy/\(name)", target.path, "HEAD"], in: top)
        guard result.ok else { return .failure(.gitFailed(result.output)) }
        // An agent started in a subfolder keeps that subfolder in the worktree.
        let relative = folder.standardizedFileURL.path.dropFirst(URL(fileURLWithPath: top).standardizedFileURL.path.count)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return .success(relative.isEmpty ? target : target.appendingPathComponent(relative))
    }
}

/// A snapshot of a repo's working tree taken before an approved command.
struct AgentCheckpoint: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let repo: String
    /// The snapshot commit (its tree holds tracked and untracked, not ignored, files).
    let commit: String
    let date: Date
    /// What was about to run: "Before: npm run migrate".
    let label: String
    var undone = false
}

enum AgentCheckpoints {
    static let refPrefix = "refs/droppy/checkpoints/"

    /// Snapshots the working tree as it is right now, through a throwaway
    /// index, and keeps it under `refs/droppy/checkpoints/<id>`. Nil outside a repo.
    static func take(in folder: String, label: String, now: Date = Date()) -> AgentCheckpoint? {
        guard let top = AgentGit.topLevel(folder) else { return nil }
        let gitDir = AgentGit.run(["rev-parse", "--absolute-git-dir"], in: top)
        guard gitDir.ok else { return nil }
        let temporaryIndex = FileManager.default.temporaryDirectory.appendingPathComponent("droppy-index-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporaryIndex) }
        // Starting from a copy of the real index keeps git's stat cache, so this is quick.
        let realIndex = URL(fileURLWithPath: gitDir.output).appendingPathComponent("index")
        if FileManager.default.fileExists(atPath: realIndex.path) { try? FileManager.default.copyItem(at: realIndex, to: temporaryIndex) }
        let env = ["GIT_INDEX_FILE": temporaryIndex.path]
        guard AgentGit.run(["add", "-A", "--", "."], in: top, environment: env).ok else { return nil }
        let tree = AgentGit.run(["write-tree"], in: top, environment: env)
        guard tree.ok, !tree.output.isEmpty else { return nil }
        let head = AgentGit.run(["rev-parse", "--verify", "-q", "HEAD"], in: top)
        let parents = head.ok && !head.output.isEmpty ? ["-p", head.output] : []
        let identity = ["GIT_AUTHOR_NAME": "Droppy", "GIT_AUTHOR_EMAIL": "droppy@localhost",
                        "GIT_COMMITTER_NAME": "Droppy", "GIT_COMMITTER_EMAIL": "droppy@localhost"]
        let commit = AgentGit.run(["commit-tree", tree.output] + parents + ["-m", "Droppy checkpoint: \(label)"], in: top, environment: identity)
        guard commit.ok, !commit.output.isEmpty else { return nil }
        let id = "\(Int(now.timeIntervalSince1970 * 1000))-\(UUID().uuidString.prefix(6).lowercased())"
        guard AgentGit.run(["update-ref", refPrefix + id, commit.output], in: top).ok else { return nil }
        return AgentCheckpoint(id: id, repo: top, commit: commit.output, date: now, label: label)
    }

    /// Drops a checkpoint nobody needs (the command was denied).
    static func discard(_ checkpoint: AgentCheckpoint) {
        AgentGit.run(["update-ref", "-d", refPrefix + checkpoint.id], in: checkpoint.repo)
    }

    /// Puts the working tree back to the checkpoint: its files are written back
    /// and files that weren't there are removed (ignored files stay). What's
    /// there now is checkpointed first and returned, so this can be undone too.
    /// The index, branch and stash list are left alone.
    static func restore(_ checkpoint: AgentCheckpoint, now: Date = Date()) -> AgentCheckpoint? {
        guard let safety = take(in: checkpoint.repo, label: "Before undo to \(checkpoint.label)", now: now) else { return nil }
        let temporaryIndex = FileManager.default.temporaryDirectory.appendingPathComponent("droppy-index-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporaryIndex) }
        let env = ["GIT_INDEX_FILE": temporaryIndex.path]
        guard AgentGit.run(["read-tree", checkpoint.commit + "^{tree}"], in: checkpoint.repo, environment: env).ok,
              AgentGit.run(["checkout-index", "-a", "-f"], in: checkpoint.repo, environment: env).ok else { return nil }
        let then = Set(files(in: checkpoint.commit, repo: checkpoint.repo))
        for path in files(in: safety.commit, repo: checkpoint.repo) where !then.contains(path) {
            try? FileManager.default.removeItem(atPath: (checkpoint.repo as NSString).appendingPathComponent(path))
        }
        return safety
    }

    static func files(in commit: String, repo: String) -> [String] {
        let result = AgentGit.run(["ls-tree", "-r", "--name-only", "-z", commit], in: repo, trimOutput: false)
        return result.ok ? result.output.split(separator: "\0").map(String.init) : []
    }
}
