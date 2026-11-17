import XCTest
@testable import DroppyApp

@MainActor
final class AuditLifecycleTests: XCTestCase {
    override func tearDown() {
        TestDefaults.removeAll()
        super.tearDown()
    }

    func testMalformedStoredShortcutsCannotCrashRegistration() {
        for stored in ["-1:0", "1:-1", "1:4294967296", "128:0", "1:garbage:2", "1::2", ":1:2"] {
            XCTAssertNil(KeyCombo(stored: stored), stored)
        }
        XCTAssertNotNil(KeyCombo(stored: "2:256"))
        let keys = HotKeyCenter()
        XCTAssertFalse(keys.register(keyCode: -1, modifiers: 0, action: {}))
        XCTAssertFalse(keys.register(keyCode: 1, modifiers: -1, action: {}))
    }

    func testClearBasketRejectsPendingProtectedCopyAndDeletesIt() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let copy = root.appendingPathComponent(UUID().uuidString).appendingPathComponent("file.txt")
        try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("copy".utf8).write(to: copy)
        let worker = SuspendedBasketCopy()
        let store = ShelfTrayStore(defaults: TestDefaults.make().defaults, copiesFolder: root, copyFiles: { _, _, _ in
            await worker.wait()
            return [ShelfTrayStore.Item(path: copy.path, source: "/original/file.txt")]
        })
        let task = Task { await store.addCopies(of: [URL(fileURLWithPath: "/original/file.txt")]) }
        while !(await worker.started) { await Task.yield() }
        // Create after the startup sweep, just as a real in-flight copy does.
        try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("copy".utf8).write(to: copy)
        store.clear()
        await worker.finish()
        await task.value
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
    }
}

private actor SuspendedBasketCopy {
    private(set) var started = false
    private var continuation: CheckedContinuation<Void, Never>?
    func wait() async {
        started = true
        await withCheckedContinuation { continuation = $0 }
    }
    func finish() { continuation?.resume(); continuation = nil }
}
