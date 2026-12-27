import CryptoKit
import Foundation
import SQLite3
import XCTest
@testable import DroppyApp

/// R7 reproducible soak, corruption-fuzz and hostile-environment proofs, plus
/// R11 algorithmic/caching correctness invariants. Every test uses isolated
/// temporary folders, preferences, and fake services; nothing touches user
/// files, real pasteboards, live accounts or foreground windows.
@MainActor
final class Relay10SoakAndHostileEnvTests: XCTestCase {
    private var tempFolders: [URL] = []

    override func tearDown() {
        for folder in tempFolders {
            // Restore permissions before cleanup so chmod-000/500 fixtures delete cleanly.
            if let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) {
                for case let item as URL in enumerator {
                    try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: item.path)
                }
            }
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
        }
        tempFolders = []
        TestDefaults.removeAll()
        super.tearDown()
    }

    private func makeTempFolder(_ label: String = UUID().uuidString) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyR7-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempFolders.append(dir)
        return dir
    }

    private func sha256(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - 1. Read-only libsqlite3 corruption, unwritable dirs, and write refusal

    func testInProcessSQLiteRefusesWritesAndSurvivesCorruptAndReadOnlyFiles() throws {
        let dir = try makeTempFolder("sqlite-hostile")

        // Corrupt / truncated file pretending to be SQLite.
        let corruptDB = dir.appendingPathComponent("corrupt.sqlite3")
        try Data("not a valid sqlite database header \0\u{FF}".utf8).write(to: corruptDB)
        let corruptRows = SQLiteJSON.queryRows(corruptDB, "SELECT 1;")
        XCTAssertNil(corruptRows.rows, "corrupt SQLite file must fail closed rather than returning fake rows")
        XCTAssertFalse(corruptRows.timedOut)

        let studyCorrupt = StudyEnhancedStorage.readValues(matching: "cadence%", paths: [corruptDB.path])
        XCTAssertFalse(studyCorrupt.ok, "StudyEnhancedStorage must report ok=false for corrupt database")
        XCTAssertTrue(studyCorrupt.values.isEmpty)

        // Real minimal SQLite database: verify read-only mode rejects write SQL.
        let realDB = dir.appendingPathComponent("readonly.sqlite3")
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(realDB.path, &handle), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(handle, "CREATE TABLE ItemTable (key TEXT, value BLOB); INSERT INTO ItemTable VALUES ('cadence_test', X'68006900');", nil, nil, nil), SQLITE_OK)
        sqlite3_close(handle)

        let beforeHash = try sha256(realDB)
        let writeAttempt = SQLiteJSON.queryRows(realDB, "INSERT INTO ItemTable VALUES ('bad', X'00');")
        XCTAssertNil(writeAttempt.rows, "SQLITE_OPEN_READONLY must reject INSERT")
        let dropAttempt = SQLiteJSON.queryRows(realDB, "DROP TABLE ItemTable;")
        XCTAssertNil(dropAttempt.rows, "SQLITE_OPEN_READONLY must reject DROP TABLE")
        XCTAssertEqual(try sha256(realDB), beforeHash, "read-only queries must never alter database bytes")

        let readBack = StudyEnhancedStorage.readValues(matching: "cadence%", paths: [realDB.path])
        XCTAssertTrue(readBack.ok)
        XCTAssertEqual(readBack.values["cadence_test"], "hi")

        // Unwritable directory (0o500) with WAL-mode database: read-only / immutable fallback still reads cleanly.
        let roDir = dir.appendingPathComponent("ro-wal", isDirectory: true)
        try FileManager.default.createDirectory(at: roDir, withIntermediateDirectories: true)
        let walDB = roDir.appendingPathComponent("wal.sqlite3")
        var walHandle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(walDB.path, &walHandle), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(walHandle, "PRAGMA journal_mode=WAL; CREATE TABLE ItemTable (key TEXT, value TEXT); INSERT INTO ItemTable VALUES ('cadence_wal', 'ok');", nil, nil, nil), SQLITE_OK)
        sqlite3_close(walHandle)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: roDir.path)
        let roRead = StudyEnhancedStorage.readValues(matching: "cadence%", paths: [walDB.path])
        XCTAssertTrue(roRead.ok, "immutable fallback must read WAL DB even in an unwritable directory")
        XCTAssertEqual(roRead.values["cadence_wal"], "ok")

        // StudyEnhancedStorage.readRawValue (used by TimetableSource): exact key read,
        // missing key reports ok=true, corrupt file reports ok=false, unwritable WAL works.
        let rawBlob = StudyEnhancedStorage.readRawValue(forKey: "cadence_test", path: realDB.path)
        XCTAssertTrue(rawBlob.ok)
        XCTAssertEqual(rawBlob.data.flatMap(StudyEnhancedStorage.text(from:)), "hi")
        let rawMissing = StudyEnhancedStorage.readRawValue(forKey: "absent_key", path: realDB.path)
        XCTAssertTrue(rawMissing.ok)
        XCTAssertNil(rawMissing.data)
        let rawCorrupt = StudyEnhancedStorage.readRawValue(forKey: "cadence_test", path: corruptDB.path)
        XCTAssertFalse(rawCorrupt.ok)
        XCTAssertNil(rawCorrupt.data)
        let rawWAL = StudyEnhancedStorage.readRawValue(forKey: "cadence_wal", path: walDB.path)
        XCTAssertTrue(rawWAL.ok)
        XCTAssertEqual(rawWAL.data.flatMap(StudyEnhancedStorage.text(from:)), "ok")

        // SQLite URI escaping collapses leading double slashes (prevents URI authority parse error)
        // and escapes %, ?, # safely.
        XCTAssertEqual(SQLiteJSON.uriEscapedPath("//tmp/a%b?c#d.db"), "/tmp/a%25b%3Fc%23d.db")
        XCTAssertEqual(SQLiteJSON.uriEscapedPath("///var/db.sqlite3"), "/var/db.sqlite3")
    }

    // MARK: - 2. Hostile filesystem & permission failures preserve originals

    func testUnreadableSourceAndReadOnlyDestinationPreserveOriginals() async throws {
        let dir = try makeTempFolder("hostile-fs")
        let goodSource = dir.appendingPathComponent("good.txt")
        let unreadableSource = dir.appendingPathComponent("locked.txt")
        let originalBytes = Data("original-precious-content".utf8)
        try originalBytes.write(to: goodSource)
        try originalBytes.write(to: unreadableSource)
        let goodHashBefore = try sha256(goodSource)

        // Read-only destination folder: zip must fail cleanly and never touch the source.
        let roDest = dir.appendingPathComponent("readonly-out", isDirectory: true)
        try FileManager.default.createDirectory(at: roDest, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: roDest.path)

        var options = TransformRunner.Options()
        options.folder = roDest
        do {
            _ = try await TransformRunner.run(.zip, on: [goodSource], options: options)
            // If running as root this might succeed; otherwise it must throw cleanly.
            if geteuid() != 0 {
                XCTFail("writing into a 0o500 folder should fail cleanly")
            }
        } catch {
            // Expected failure path.
        }
        XCTAssertEqual(try sha256(goodSource), goodHashBefore, "source original must stay bit-for-bit intact on destination failure")

        // Unreadable source file (chmod 000) in DropRecipeRunner: must fail cleanly and never alter bytes.
        let writableDest = dir.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: writableDest, withIntermediateDirectories: true)
        let lockedPNG = dir.appendingPathComponent("locked.png")
        try originalBytes.write(to: lockedPNG)
        let lockedHashBefore = try sha256(lockedPNG)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: lockedPNG.path)

        let recipe = DropRecipe(name: "Hostile", destinationPath: writableDest.path)
        let plan = DropRecipePlanner.plan(recipe: recipe, inputs: DropRecipeInput.stage([lockedPNG]))
        let summary = await DropRecipeRunner.execute(plan: plan)
        XCTAssertEqual(summary.succeededCount, 0)

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: lockedPNG.path)
        XCTAssertEqual(try sha256(lockedPNG), lockedHashBefore, "unreadable original must stay untouched after recipe failure")
    }

    // MARK: - 3. Corrupt JSONL & transcript cache stability across repeated polls

    func testAgentReaderSurvivesCorruptJSONLAndCachesUnchangedCodexAndClaudeRollouts() async throws {
        let home = try makeTempFolder("agent-soak")
        let now = Date()
        let cal = Calendar.current
        let parts = cal.dateComponents([.year, .month, .day], from: now)
        let codexDir = home.appendingPathComponent(
            String(format: ".codex/sessions/%04d/%02d/%02d", parts.year ?? 2026, parts.month ?? 1, parts.day ?? 1),
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: codexDir, withIntermediateDirectories: true)

        // Valid Codex rollout with header + corrupt trailing garbage lines.
        let rollout = codexDir.appendingPathComponent("rollout-2026-12-26-11111111-2222-3333-4444-555555555555.jsonl")
        let iso = FastISO8601.string(from: now, fractionalSeconds: false)
        let lines = [
            #"{"type":"session_meta","timestamp":"\#(iso)","payload":{"cwd":"/tmp/shop","timestamp":"\#(iso)"}}"#,
            "{not valid json at all",
            #"{"type":"event_msg","timestamp":"\#(iso)","payload":{"type":"task_started"}}"#,
            #"{"type":"response_item","timestamp":"\#(iso)","payload":{"type":"message","role":"user","content":[{"type":"text","text":"Optimize parser"}]}}"#,
            "\u{0000}\u{0001}truncated-binary-line",
        ].joined(separator: "\n") + "\n"
        try Data(lines.utf8).write(to: rollout)

        let reader = AgentActivityReader(home: home, isAlive: { _ in false })
        for _ in 0..<5 {
            let sessions = await reader.sessions(now: now, pageVisible: true, tools: [.codex])
            XCTAssertEqual(sessions.count, 1)
            XCTAssertEqual(sessions[0].project, "shop")
            XCTAssertEqual(sessions[0].task, "Optimize parser")
            XCTAssertTrue(sessions[0].isWorking)
        }
        let parses = await reader.transcriptParseCountForTesting
        let cached = await reader.cachedTranscriptCount
        XCTAssertEqual(parses, 1, "5 polls of an unchanged Codex rollout must parse from disk exactly once (no cache-generation eviction thrash)")
        XCTAssertEqual(cached, 1)

        // Removing the file must evict its digest on the next pass.
        try FileManager.default.removeItem(at: rollout)
        let afterRemoval = await reader.sessions(now: now, pageVisible: true, tools: [.codex])
        XCTAssertTrue(afterRemoval.isEmpty)
        let cachedAfterRemoval = await reader.cachedTranscriptCount
        XCTAssertEqual(cachedAfterRemoval, 0, "pruning must drop removed transcripts cleanly")
    }

    // MARK: - 4. Corrupt clipboard persistence quarantine & 200-iteration soak

    func testClipboardCorruptPersistenceQuarantinesRawBytesAndSoakStaysBounded() {
        let (_, defaults) = TestDefaults.make("r7-clip-corrupt")
        let garbage = Data("{broken clipboard history payload".utf8)
        defaults.set(garbage, forKey: "droppy.clipboard.v1")

        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        XCTAssertTrue(service.historyUnavailable, "corrupt clipboard payload must surface historyUnavailable")
        XCTAssertEqual(defaults.data(forKey: ClipboardService.corruptedStorageKey), garbage,
                       "corrupt raw bytes must be quarantined intact for recovery")
        XCTAssertTrue(service.items.isEmpty)

        // Soak 200 churn iterations with bounded cap.
        let (_, soakDefaults) = TestDefaults.make("r7-clip-soak")
        soakDefaults.set(50, forKey: SettingsKey.historyLimit)
        let soak = ClipboardService(startMonitoring: false, defaults: soakDefaults, pasteboard: TestDefaults.pasteboard())
        for i in 0..<200 {
            soak.addItem(ClipboardItem(type: .all, text: "Soak clip \(i) alpha beta \(i % 11)"))
            soak.searchQuery = i.isMultiple(of: 2) ? "alpha" : "beta \(i % 11)"
            _ = soak.filteredItems
        }
        XCTAssertLessThanOrEqual(soak.items.count, 50)
        XCTAssertLessThanOrEqual(soak.searchDocumentCache.count, 50)
    }

    // MARK: - 5. R11 Search equivalence proofs (ASCII fast-path vs Unicode reference)

    func testLauncherASCIIFastPathMatchesReferenceScoringAcrossEdgeCases() {
        let candidates = [
            LauncherCandidate(id: "1", title: "Safari", subtitle: "com.apple.Safari", keywords: "browser web internet", symbol: "app", group: .apps, kind: .app, payload: .app(path: "/Applications/Safari.app")),
            LauncherCandidate(id: "2", title: "System Settings", subtitle: "Preferences", keywords: "control panel wifi bluetooth", symbol: "gear", group: .settings, kind: .settingsPane, payload: .settingsPane(route: "general")),
            LauncherCandidate(id: "3", title: "Visual Studio Code", subtitle: "Editor", keywords: "code ide dev", symbol: "app", group: .apps, kind: .app, payload: .app(path: "/Applications/VSCode.app")),
            LauncherCandidate(id: "4", title: "Café Música", subtitle: "Áudio", keywords: "háptico som", symbol: "music.note", group: .clips, kind: .clip, payload: .clip(id: "4")),
            LauncherCandidate(id: "5", title: "alpha beta gamma", subtitle: "delta epsilon", keywords: "zeta eta theta", symbol: "doc", group: .files, kind: .file, payload: .file(path: "/tmp/a")),
        ]
        let queries = [
            "safari", "saf", "settings", "set", "vsc", "code", "dev", "web",
            "panel", "wifi", "alpha gamma", "browser web", "zzzz", "cafe",
            "haptico", "mus", "s", "ss", "ag", "abg", "epsilon", "theta",
        ]
        for raw in queries {
            let normalized = LauncherRanking.NormalizedQuery(raw)
            for candidate in candidates {
                let fast = LauncherRanking.score(query: normalized, candidate: candidate)
                let reference = LauncherRanking.score(
                    query: raw,
                    title: candidate.title,
                    subtitle: candidate.subtitle,
                    keywords: candidate.keywords
                )
                XCTAssertEqual(fast, reference, "mismatch for query '\(raw)' on candidate '\(candidate.title)'")
            }
        }
    }

    func testClipboardBitmaskMemmemSearchMatchesDirectSearchTextEquivalence() {
        let (_, defaults) = TestDefaults.make("r11-clip-equiv")
        defaults.set(true, forKey: SettingsKey.noEntryLimit)
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())
        service.items = [
            ClipboardItem(type: .all, text: "Deploy Droppy release 2026", detail: "Terminal", tag: "Work"),
            ClipboardItem(type: .code, text: "let memmemFast = true // café", detail: "Xcode", tag: "School"),
            ClipboardItem(type: .all, text: "Résumé for Lisbon trip", detail: "Notes"),
            ClipboardItem(type: .files, text: "/tmp/a/report.pdf", detail: "Finder", filePaths: ["/tmp/a/report.pdf", "/tmp/b/summary.txt"]),
            ClipboardItem(type: .all, text: "日本語テスト hello world", detail: "Safari"),
        ]
        let queries = ["deploy", "WORK", "cafe", "resume", "summary", "hello", "日本語", "2026", "nonexistent", "memmem", "res"]
        for query in queries {
            service.searchQuery = query
            let actual = Set(service.filteredItems.map(\.id))
            let expected = Set(service.items.filter { item in
                var parts = [item.text]
                if let d = item.detail { parts.append(d) }
                if let t = item.tag { parts.append(t) }
                if let f = item.filePaths { parts.append(contentsOf: f) }
                return ClipboardService.searchText(parts.joined(separator: "\n"), contains: query)
            }.map(\.id))
            XCTAssertEqual(actual, expected, "clipboard fast search disagreed with reference for query '\(query)'")
        }
    }

    // MARK: - 6. Hostile numeric / timestamp boundaries never trap

    func testHostileTimestampsAndNonFiniteMetricsClampSafely() {
        XCTAssertEqual(DropRecipeOutputSignet.nanoseconds(for: .distantFuture), Int64.max)
        XCTAssertEqual(DropRecipeOutputSignet.nanoseconds(for: .distantPast), Int64.min)
        XCTAssertEqual(DropRecipeOutputSignet.nanoseconds(for: Date(timeIntervalSince1970: 1_700_000_000)), 1_700_000_000_000_000_000)

        for invalid in [-5.0, -.infinity, .infinity, .nan] {
            XCTAssertEqual(CallCard.clock(invalid), "0:00")
            XCTAssertEqual(UsageFormatting.minutes(invalid), "0 min")
        }
        XCTAssertEqual(CallCard.clock(125), "2:05")
        XCTAssertFalse(CallCard.clock(1e20).isEmpty)
        XCTAssertFalse(UsageFormatting.minutes(1e20).isEmpty)

        let hostileStats = AgentStatsSummary(agentMinutes: .infinity, handsOnMinutes: .nan, stepIns: 0, commits: 0, sessions: 1)
        XCTAssertNil(hostileStats.leverage)
        XCTAssertEqual(hostileStats.handsOnText, "\u{2014}")

        let extremePast = Date(timeIntervalSince1970: -1e25)
        let extremeFuture = Date(timeIntervalSince1970: 1e25)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertFalse(NoteDue.ago(extremePast, now: now).isEmpty)
        XCTAssertEqual(NoteDue.ago(extremeFuture, now: now), "just now")
        XCTAssertFalse(ClipKind.ago(extremePast, now: now).isEmpty)
        XCTAssertEqual(ClipKind.ago(extremeFuture, now: now), "Just now")
        for invalid in [-10.0, -.infinity, .infinity, .nan] {
            XCTAssertEqual(agentDuration(invalid), "0s")
            XCTAssertEqual(agentShortElapsed(invalid, finished: false), "<1m")
            XCTAssertFalse(IslandUsageView.freshness(forAge: invalid).stale)
            XCTAssertFalse(IslandUsageView.compactDuration(invalid).isEmpty)
        }
        XCTAssertFalse(agentDuration(1e20).isEmpty)
        XCTAssertFalse(agentShortElapsed(1e20, finished: true).isEmpty)
        XCTAssertTrue(IslandUsageView.freshness(forAge: 1e20).stale)
        XCTAssertFalse(IslandUsageView.compactDuration(1e20).isEmpty)
        XCTAssertFalse(SettingsUsagePane.compactAge(since: extremePast, now: now).isEmpty)
        XCTAssertEqual(SettingsUsagePane.compactAge(since: extremeFuture, now: now), "<1m")
        XCTAssertFalse(BreatherSchedule.statusText(intervalMinutes: 30, focusActive: false, nextDate: extremeFuture, now: now).isEmpty)
        XCTAssertTrue(DevinAgentReader.query(since: extremeFuture).contains("SELECT"))
    }

    func testDevinAgentReaderLockRejectsSymlinksAndOversizedFiles() throws {
        let home = try makeTempFolder("devin-lock")
        let locksDir = DevinAgentReader.locksDirectory(home: home)
        try FileManager.default.createDirectory(at: locksDir, withIntermediateDirectories: true)

        let outside = home.appendingPathComponent("outside.txt")
        try "4242".write(to: outside, atomically: true, encoding: .utf8)
        let symlinkLock = locksDir.appendingPathComponent("sym-session.lock")
        try FileManager.default.createSymbolicLink(at: symlinkLock, withDestinationURL: outside)
        XCTAssertNil(DevinAgentReader.lockPID(session: "sym-session", home: home),
                     "symlinked lock files must be rejected")

        let hugeLock = locksDir.appendingPathComponent("huge-session.lock")
        try Data(repeating: 0x31, count: 4096).write(to: hugeLock)
        XCTAssertNil(DevinAgentReader.lockPID(session: "huge-session", home: home),
                     "oversized lock files must be rejected")

        let validLock = locksDir.appendingPathComponent("good-session.lock")
        try "4242\n".write(to: validLock, atomically: true, encoding: .utf8)
        XCTAssertEqual(DevinAgentReader.lockPID(session: "good-session", home: home), 4242)
    }

    func testBatchedClipboardAddFilesPreservesOrderMetadataAndSingleRevision() throws {
        let dir = try makeTempFolder("batched-add-files")
        let files = (0..<12).map { dir.appendingPathComponent("doc-\($0).txt") }
        for (idx, file) in files.enumerated() {
            try "payload-\(idx)".write(to: file, atomically: true, encoding: .utf8)
        }
        let defaults = TestDefaults.make().defaults
        let service = ClipboardService(startMonitoring: false, defaults: defaults, pasteboard: TestDefaults.pasteboard())

        // Pre-seed one pinned + tagged file to ensure batched re-add preserves metadata.
        service.addFiles([files[3]])
        XCTAssertEqual(service.items.count, 1)
        service.togglePin(service.items[0])
        service.toggleStar(service.items[0])
        service.setTag("Work", on: service.items[0])

        let revisionBefore = service.itemsRevision
        service.addFiles(files + [files[0], files[3]])
        XCTAssertEqual(service.itemsRevision, revisionBefore + 1, "batched addFiles must mutate items once")
        XCTAssertEqual(service.items.map(\.text), files.map(\.path), "drop order must be preserved without duplicates")
        let readded = try XCTUnwrap(service.items.first { $0.text == files[3].path })
        XCTAssertTrue(readded.isPinned)
        XCTAssertTrue(readded.isStarred)
        XCTAssertEqual(readded.tag, "Work")
    }

    func testPinnedNoteCacheInvalidatesAcrossAllMutations() {
        let defaults = TestDefaults.make().defaults
        let store = DroppyStore(defaults: defaults)
        XCTAssertNil(store.pinnedNote)

        let first = store.addNote(text: "First important", isImportant: true)
        let second = store.addNote(text: "Second important", isImportant: true)
        XCTAssertEqual(store.pinnedNote?.id, first.id)

        store.pinnedNoteID = second.id
        XCTAssertEqual(store.pinnedNote?.id, second.id)

        store.toggleNoteCompleted(second.id)
        XCTAssertEqual(store.pinnedNote?.id, first.id)

        store.showPinnedNote = false
        XCTAssertNil(store.pinnedNote)

        store.showPinnedNote = true
        XCTAssertEqual(store.pinnedNote?.id, first.id)

        store.updateNote(id: first.id) { $0.text = "Updated first" }
        XCTAssertEqual(store.pinnedNote?.text, "Updated first")
    }

    func testCachedBlackGradientStopsMatchUnboundedCalculation() {
        for finish in IslandFinish.allCases {
            let expected = finish.blackStops(topInset: 32, height: 394)
            let cached = finish.cachedBlackGradientStops(topInset: 32, height: 394)
            XCTAssertEqual(cached.count, expected.count)
            for (stop, raw) in zip(cached, expected) {
                XCTAssertEqual(stop.location, raw.location, accuracy: 0.0001)
            }
        }
    }

    func testLightweightSettingsControlsRespectAXStateAndBindings() {
        let sw = DroppySwitchControl(width: 28, height: 16)
        sw.accessibilityTitle = "Auto-collapse"
        XCTAssertTrue(sw.isAccessibilityElement())
        XCTAssertEqual(sw.accessibilityRole(), .checkBox)
        XCTAssertEqual(sw.accessibilitySubrole(), .switch)
        XCTAssertEqual(sw.accessibilityValue() as? NSNumber, 0)
        var switchState = false
        sw.onToggle = { next in
            switchState = next
            return switchState
        }
        XCTAssertTrue(sw.accessibilityPerformPress())
        XCTAssertTrue(sw.isOn)
        XCTAssertEqual(sw.accessibilityValue() as? NSNumber, 1)

        // Rejected toggle (e.g. encryption failure) must keep visual/AX state synchronized.
        sw.onToggle = { _ in true }
        XCTAssertTrue(sw.accessibilityPerformPress())
        XCTAssertTrue(sw.isOn)

        sw.isEnabled = false
        XCTAssertFalse(sw.acceptsFirstResponder)
        XCTAssertFalse(sw.accessibilityPerformPress())

        let cb = DroppyCheckboxControl(title: "Menu bar icon")
        XCTAssertTrue(cb.isAccessibilityElement())
        XCTAssertEqual(cb.accessibilityRole(), .checkBox)
        XCTAssertEqual(cb.accessibilityTitle(), "Menu bar icon")
        XCTAssertGreaterThan(cb.intrinsicContentSize.width, DroppyCheckboxControl.boxSize)
        cb.isOn = true
        // Last-visibility-icon guard rejecting `false` must stay checked.
        cb.onToggle = { _ in true }
        XCTAssertTrue(cb.accessibilityPerformPress())
        XCTAssertTrue(cb.isOn)

        let f1 = DroppyFonts.nsFont(.inter, size: 12.5, weight: .regular)
        let f2 = DroppyFonts.nsFont(.inter, size: 12.5, weight: .regular)
        XCTAssertEqual(f1.fontName, f2.fontName)
        XCTAssertEqual(f1.pointSize, f2.pointSize)
    }

    func testAgentCLIPathCacheIsBoundedAndHonorsInvalidation() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyCLIPathCache-\(UUID().uuidString)", isDirectory: true)
        let binDir = dir.appendingPathComponent(".local/bin", isDirectory: true)
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: dir)
            AgentTerminalLauncher.invalidateCLIPathCache()
        }

        AgentTerminalLauncher.invalidateCLIPathCache()
        let exe = binDir.appendingPathComponent("claude")
        XCTAssertTrue(FileManager.default.createFile(
            atPath: exe.path,
            contents: Data("#!/bin/sh\n".utf8),
            attributes: [.posixPermissions: 0o755]
        ))

        let first = AgentTerminalLauncher.cliPath(for: .claude, home: dir)
        XCTAssertEqual(first, exe.path)

        // Removing the file while the TTL cache is hot still serves the cached path until invalidated.
        try FileManager.default.removeItem(at: exe)
        XCTAssertEqual(AgentTerminalLauncher.cliPath(for: .claude, home: dir), exe.path)

        // Explicit injectable `exists` predicate always bypasses the cache.
        XCTAssertNil(AgentTerminalLauncher.cliPath(for: .claude, home: dir, exists: { _ in false }))

        // After explicit invalidation, the removed executable is no longer returned from the isolated home.
        AgentTerminalLauncher.invalidateCLIPathCache()
        XCTAssertNotEqual(AgentTerminalLauncher.cliPath(for: .claude, home: dir), exe.path)
    }
}
