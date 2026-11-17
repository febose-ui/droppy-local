import XCTest
@testable import DroppyApp

/// Worktrees and checkpoints against throwaway repositories only.
final class AgentGitTests: XCTestCase {
    private var repo: URL!
    private var home: URL!

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("agent-git-\(UUID().uuidString)")
        repo = base.appendingPathComponent("shop")
        home = base.appendingPathComponent("home")
        try FileManager.default.createDirectory(at: repo.appendingPathComponent("src"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        git("init", "-q", "-b", "main")
        git("config", "user.email", "t@example.com")
        git("config", "user.name", "T")
        try write("a.txt", "one\n")
        try write(".gitignore", "build/\n")
        git("add", ".")
        git("commit", "-q", "-m", "first")
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: repo.deletingLastPathComponent()) }

    @discardableResult
    private func git(_ arguments: String...) -> String { AgentGit.run(arguments, in: repo.path).output }
    private func write(_ path: String, _ text: String) throws {
        try text.write(to: repo.appendingPathComponent(path), atomically: true, encoding: .utf8)
    }
    private func read(_ path: String) -> String? { try? String(contentsOf: repo.appendingPathComponent(path), encoding: .utf8) }

    func testCheckpointLeavesTheUsersWorkAloneAndUndoBringsItBack() throws {
        // The user's own uncommitted work: a staged change, an unstaged one, an untracked file.
        try write("a.txt", "one\ntwo\n")
        git("add", "a.txt")
        try write("a.txt", "one\ntwo\nthree\n")
        try write("notes.md", "mine\n")
        try FileManager.default.createDirectory(at: repo.appendingPathComponent("build"), withIntermediateDirectories: true)
        try write("build/out.o", "ignored\n")
        let statusBefore = git("status", "--porcelain")
        let stagedBefore = git("diff", "--cached")

        let checkpoint = try XCTUnwrap(AgentCheckpoints.take(in: repo.path, label: "Before: npm run migrate"))
        XCTAssertEqual(git("status", "--porcelain"), statusBefore, "the working tree and index are as they were")
        XCTAssertEqual(git("diff", "--cached"), stagedBefore)
        XCTAssertEqual(git("stash", "list"), "", "no stash entry")
        XCTAssertEqual(git("rev-parse", "--abbrev-ref", "HEAD"), "main")
        XCTAssertTrue(git("for-each-ref", AgentCheckpoints.refPrefix).contains(checkpoint.commit))
        XCTAssertEqual(Set(AgentCheckpoints.files(in: checkpoint.commit, repo: checkpoint.repo)), [".gitignore", "a.txt", "notes.md"])

        // The agent's command runs: it edits, deletes and adds files.
        try write("a.txt", "wrecked\n")
        try FileManager.default.removeItem(at: repo.appendingPathComponent("notes.md"))
        try write("src/new.swift", "x\n")

        let safety = try XCTUnwrap(AgentCheckpoints.restore(checkpoint))
        XCTAssertEqual(read("a.txt"), "one\ntwo\nthree\n")
        XCTAssertEqual(read("notes.md"), "mine\n")
        XCTAssertNil(read("src/new.swift"), "files the command added are removed")
        XCTAssertEqual(read("build/out.o"), "ignored\n", "ignored files are never touched")
        XCTAssertEqual(git("diff", "--cached"), stagedBefore, "the index is left alone")
        XCTAssertTrue(AgentCheckpoints.files(in: safety.commit, repo: safety.repo).contains("src/new.swift"), "the undo can be undone")
    }

    func testCheckpointKeepsLeadingWhitespaceInFileNames() throws {
        try write(" leading.txt", "before")
        let checkpoint = try XCTUnwrap(AgentCheckpoints.take(in: repo.path, label: "Whitespace"))
        XCTAssertTrue(AgentCheckpoints.files(in: checkpoint.commit, repo: checkpoint.repo).contains(" leading.txt"))
        try write("  added.txt", "after")
        _ = try XCTUnwrap(AgentCheckpoints.restore(checkpoint))
        XCTAssertEqual(read(" leading.txt"), "before")
        XCTAssertNil(read("  added.txt"))
    }

    func testDiscardRemovesTheRefAndOutsideARepoThereIsNoCheckpoint() throws {
        let checkpoint = try XCTUnwrap(AgentCheckpoints.take(in: repo.appendingPathComponent("src").path, label: "Before: ls"))
        XCTAssertEqual(checkpoint.repo, AgentGit.topLevel(repo.path))
        AgentCheckpoints.discard(checkpoint)
        XCTAssertEqual(git("for-each-ref", AgentCheckpoints.refPrefix), "")
        XCTAssertNil(AgentCheckpoints.take(in: home.path, label: "x"))
    }

    func testOwnWorktreeIsANewBranchOutsideTheRepo() throws {
        try write("a.txt", "uncommitted\n")
        let folder = try AgentWorktrees.create(from: repo.appendingPathComponent("src"), task: "Fix the double checkout!", home: home,
                                               now: Date(timeIntervalSince1970: 1_800_000_000)).get()
        XCTAssertTrue(folder.path.hasPrefix(home.appendingPathComponent(".notchagent/worktrees/shop").path))
        XCTAssertEqual(folder.lastPathComponent, "src", "starts in the same subfolder")
        let top = folder.deletingLastPathComponent()
        XCTAssertTrue(top.lastPathComponent.hasPrefix("fix-the-double-checkout-"))
        XCTAssertEqual(AgentGit.run(["rev-parse", "--abbrev-ref", "HEAD"], in: top.path).output, "droppy/" + top.lastPathComponent)
        XCTAssertEqual(try String(contentsOf: top.appendingPathComponent("a.txt"), encoding: .utf8), "one\n", "a clean checkout of HEAD")
        XCTAssertEqual(read("a.txt"), "uncommitted\n", "the user's checkout is untouched")
        XCTAssertEqual(AgentWorktrees.slug("  "), "task")
        if case .failure(.notARepo) = AgentWorktrees.create(from: home, task: "x", home: home) {} else { XCTFail("not a repo") }
    }
}
