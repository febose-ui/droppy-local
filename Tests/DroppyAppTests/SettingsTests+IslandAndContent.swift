import AppKit
import Combine
import CoreAudio
import XCTest
@testable import DroppyApp

@MainActor
extension SettingsTests {
    func testPinnedAndFavoriteOrderFollowsTheSetting() {
        let plain = ClipboardItem(type: .all, text: "plain")
        let star = ClipboardItem(type: .all, text: "star", isStarred: true)
        let pin = ClipboardItem(type: .all, text: "pin", isPinned: true)
        let both = ClipboardItem(type: .all, text: "both", isStarred: true, isPinned: true)
        let items = [plain, star, pin, both]
        XCTAssertEqual(ClipboardService.ordered(items, pinnedFirst: true).map(\.text), ["both", "pin", "star", "plain"])
        XCTAssertEqual(ClipboardService.ordered(items, pinnedFirst: false).map(\.text), ["both", "star", "pin", "plain"])
    }

    func testClipsSavedBeforeSourcesAndTagsStillLoad() throws {
        let old = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","type":"all","text":"hi","date":0,"isStarred":false,"isPinned":false}"#
        let item = try JSONDecoder().decode(ClipboardItem.self, from: Data(old.utf8))
        XCTAssertEqual(item.text, "hi")
        XCTAssertNil(item.sourceBundleID)
        XCTAssertNil(item.tag)
    }

    func testIslandStartsFromTheShelfHeightSoNothingLooksLikeAShrink() {
        XCTAssertEqual(NotchPanel.restingHeight(shelfEnabled: true, current: 480), ShelfMetrics.windowHeight)
        XCTAssertEqual(NotchPanel.restingHeight(shelfEnabled: false, current: 480), 480)
    }

    func testVacatedAreaOnlyHoldsTheIslandBriefly() {
        let now = Date()
        XCTAssertTrue(NotchPanel.vacatedAreaHolds(lastInteraction: now.addingTimeInterval(-0.5), now: now))
        XCTAssertFalse(NotchPanel.vacatedAreaHolds(lastInteraction: now.addingTimeInterval(-2), now: now))
        XCTAssertFalse(NotchPanel.vacatedAreaHolds(lastInteraction: .distantPast, now: now))
    }

    func testHomeworkTitlesDropTheClassCode() {
        func title(_ raw: String) -> String {
            CalendarEntry(id: "x", title: raw, start: Date(), end: Date(), isAllDay: false, calendarName: "", colorHex: nil, location: nil).homeworkDisplayTitle
        }
        XCTAssertEqual(title("Homework 3: Worksheet  (11R/Geog-A/S) [Grade 11 A Level Geography]"), "Homework 3: Worksheet")
        XCTAssertEqual(title("Team Project Groups (11V/Gl Per-A/S)"), "Team Project Groups")
        XCTAssertEqual(title("Essay (draft two)"), "Essay (draft two)")
    }

    func testScheduleGroupsSortADayIntoCategories() {
        let today = Calendar.current.startOfDay(for: Date())
        func entry(_ id: String, _ title: String, _ category: String?) -> CalendarEntry {
            CalendarEntry(id: id, title: title, start: today.addingTimeInterval(9 * 3600), end: today.addingTimeInterval(10 * 3600),
                          isAllDay: false, calendarName: "School", colorHex: nil, location: nil, category: category)
        }
        let service = CalendarService()
        service.seedForPreview([
            entry("lunch", "Lunch", "sch-lunch"),
            entry("maths", "Maths", "sch-maths"),
            entry("tutor", "Tutor Time", "sch-tutor-time"),
            entry("essay", "Essay [Grade 11 Geography]", "canvas-homework"),
            entry("cycle", "Maths Cycle Test [Grade 11 Maths]", "canvas-homework"),
            entry("exam", "Paper 1", "exams"),
            entry("support", "Mathematics support lesson", "canvas-homework"),
            entry("dentist", "Dentist", nil),
        ])

        let groups = service.scheduleGroups(on: today)
        XCTAssertEqual(groups.map(\.category), [.test, .homework, .lesson, .breaks, .event])
        XCTAssertEqual(Set(groups[0].entries.map(\.id)), ["cycle", "exam"])
        XCTAssertEqual(groups[1].entries.map(\.id), ["essay"])
        XCTAssertEqual(Set(groups[2].entries.map(\.id)), ["maths", "support"])
        XCTAssertFalse(groups.flatMap(\.entries).contains { $0.id == "tutor" })
        XCTAssertTrue(service.scheduleGroups(on: today.addingTimeInterval(3 * 86400)).isEmpty)
    }

    func testAgentsReadsClaudeSessions() async throws {
        let home = try agentHome()
        let now = Date()
        try writeClaudeSession(home: home, pid: 1, id: "busy", status: "busy", startedAt: now.addingTimeInterval(-3600), since: now.addingTimeInterval(-90))
        try writeClaudeSession(home: home, pid: 2, id: "idle", status: "idle", startedAt: now.addingTimeInterval(-7200), since: now.addingTimeInterval(-30))
        try writeClaudeSession(home: home, pid: 3, id: "gone", status: "busy", startedAt: now, since: now)
        try Data("not json".utf8).write(to: home.appendingPathComponent(".claude/sessions/1.abc.key"))

        let tool: [String: Any] = ["type": "tool_use", "name": "Edit", "input": ["file_path": "/a/b/ShelfPanel.swift"]]
        try writeLines([
            ["type": "assistant", "message": ["content": [tool]]],
            ["type": "assistant", "message": ["content": [["type": "text", "text": "Done with that."]]]],
            ["type": "last-prompt", "lastPrompt": "add an  agents\npage <t3_context version=\"1\">secret</t3_context> [Image: shot.png]"],
        ], to: home.appendingPathComponent(".claude/projects/-Users-x-my-app/busy.jsonl"))

        let reader = AgentActivityReader(home: home, isAlive: { $0 != 3 })
        let sessions = await reader.sessions(now: now)

        XCTAssertEqual(sessions.map(\.id), ["claude-busy", "claude-idle"])
        let busy = sessions[0]
        XCTAssertTrue(busy.isWorking)
        XCTAssertEqual(busy.project, "my.app")
        XCTAssertEqual(busy.task, "add an agents page")
        XCTAssertEqual(busy.activity, "Editing ShelfPanel.swift")
        XCTAssertEqual(busy.statusSince.timeIntervalSince1970, now.addingTimeInterval(-90).timeIntervalSince1970, accuracy: 0.01)
        XCTAssertEqual(busy.startedAt.timeIntervalSince1970, now.addingTimeInterval(-3600).timeIntervalSince1970, accuracy: 0.01)

        // No transcript: the session's own name stands in, and idle shows no activity.
        XCTAssertFalse(sessions[1].isWorking)
        XCTAssertEqual(sessions[1].task, "Auto title")
        XCTAssertNil(sessions[1].activity)
    }

    /// The transcript digest cache exists to skip re-parsing unchanged files,
    /// not to remember every session the app has ever seen. A finished Claude
    /// session disappears from the scan set, so its parsed digest must leave
    /// the cache too; otherwise a long-running app keeps one entry per session
    /// forever. Disk stays the source of truth, so a re-appearing session is
    /// simply parsed again.
    func testAgentTranscriptCacheForgetsSessionsNoLongerScanned() async throws {
        let home = try agentHome()
        let now = Date()
        try writeClaudeSession(home: home, pid: 1, id: "busy", status: "busy",
                               startedAt: now.addingTimeInterval(-3600), since: now.addingTimeInterval(-90))
        try writeLines([["type": "last-prompt", "lastPrompt": "hello"]],
                       to: home.appendingPathComponent(".claude/projects/-Users-x-my-app/busy.jsonl"))

        let reader = AgentActivityReader(home: home, isAlive: { _ in true })
        _ = await reader.sessions(now: now, tools: [.claude])
        let live = await reader.cachedTranscriptCount
        print("AGENT_TRANSCRIPT_CACHE live_sessions=1 cached_files=\(live)")
        XCTAssertEqual(live, 1, "a live session's parsed transcript is cached")

        // The session ends: its record file is gone, so the next scan no longer
        // reads the transcript.
        try FileManager.default.removeItem(at: home.appendingPathComponent(".claude/sessions/1.json"))
        _ = await reader.sessions(now: now, tools: [.claude])
        let after = await reader.cachedTranscriptCount
        print("AGENT_TRANSCRIPT_CACHE live_sessions=0 cached_files=\(after)")
        XCTAssertEqual(after, 0, "a finished session's parsed transcript must not stay cached forever")
    }

    func testAgentsReadsRecentCodexSessionsOnly() async throws {
        let home = try agentHome()
        let now = Date()
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: now)
        let folder = home.appendingPathComponent(String(format: ".codex/sessions/%04d/%02d/%02d", parts.year!, parts.month!, parts.day!))
        let began = now.addingTimeInterval(-600), turn = now.addingTimeInterval(-60)

        func rollout(_ events: [[String: Any]]) -> [[String: Any]] {
            [["type": "session_meta", "timestamp": formatter.string(from: began), "payload": ["cwd": "/Users/x/proj", "timestamp": formatter.string(from: began)]],
             ["type": "response_item", "payload": ["type": "message", "role": "user", "content": [["type": "input_text", "text": "<environment_context>x</environment_context>"]]]],
             ["type": "response_item", "payload": ["type": "message", "role": "user", "content": [["type": "input_text", "text": "fix the bridge"]]]]] + events
        }
        let started: [String: Any] = ["type": "event_msg", "timestamp": formatter.string(from: turn), "payload": ["type": "task_started"]]
        let done: [String: Any] = ["type": "event_msg", "timestamp": formatter.string(from: turn), "payload": ["type": "task_complete"]]
        try writeLines(rollout([started]), to: folder.appendingPathComponent("rollout-working.jsonl"))
        try writeLines(rollout([started, done]), to: folder.appendingPathComponent("rollout-done.jsonl"))
        let old = folder.appendingPathComponent("rollout-old.jsonl")
        try writeLines(rollout([started]), to: old)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-3600)], ofItemAtPath: old.path)

        let sessions = await AgentActivityReader(home: home, isAlive: { _ in true }).sessions(now: now)

        XCTAssertEqual(sessions.count, 2)
        XCTAssertEqual(sessions[0].id, "codex-rollout-working")
        XCTAssertTrue(sessions[0].isWorking)
        XCTAssertEqual(sessions[0].tool, .codex)
        XCTAssertEqual(sessions[0].project, "proj")
        XCTAssertEqual(sessions[0].task, "fix the bridge")
        XCTAssertEqual(sessions[0].statusSince.timeIntervalSince1970, turn.timeIntervalSince1970, accuracy: 0.01)
        XCTAssertEqual(sessions[0].startedAt.timeIntervalSince1970, began.timeIntervalSince1970, accuracy: 0.01)
        XCTAssertFalse(sessions[1].isWorking)
    }

    func testAgentDurationsReadPlainly() {
        XCTAssertEqual(agentDuration(12), "12s")
        XCTAssertEqual(agentDuration(252), "4m 12s")
        XCTAssertEqual(agentDuration(252, showsSeconds: false), "4m")
        XCTAssertEqual(agentDuration(6120), "1h 42m")
        XCTAssertEqual(agentDuration(2 * 86400 + 3 * 3600), "2d 3h")
    }

    func testPlayingNextListsTheTracksAfterThisOne() {
        var scripts: [String] = []
        let player = NowPlayingService(automaticallyPoll: false, playerProvider: { "Music" }, scriptExecutor: { script, done in
            scripts.append(script)
            if script.contains("set t to current track") { done("Song|||Artist|||playing|||45|||200"); return }
            if script.contains("index of current track") { done("7|||Low Tide|||Harbor Lights\n8|||Violet Hour|||Nova Coast\n"); return }
            done(nil)
        })
        player.refresh()
        player.refreshQueue()
        XCTAssertEqual(player.upNext, [
            QueuedTrack(id: 7, name: "Low Tide", artist: "Harbor Lights"),
            QueuedTrack(id: 8, name: "Violet Hour", artist: "Nova Coast"),
        ])
        XCTAssertNil(player.upNextNote)

        player.play(player.upNext[1])
        XCTAssertTrue(scripts.contains("tell application \"Music\" to play track 8 of current playlist"))
    }

    func testPlayingNextSaysWhyThereIsNoQueue() {
        func player(_ app: String, queue: String?) -> NowPlayingService {
            let service = NowPlayingService(automaticallyPoll: false, playerProvider: { app }, scriptExecutor: { script, done in
                if script.contains("set t to current track") { done("Song|||Artist|||playing|||45|||200000"); return }
                done(script.contains("index of current track") ? queue : nil)
            })
            service.refresh()
            service.refreshQueue()
            return service
        }
        // Spotify is never asked: it has no queue to give.
        XCTAssertEqual(player("Spotify", queue: "1|||A|||B").upNextNote, "Spotify doesn't share what's next")
        XCTAssertTrue(player("Spotify", queue: "1|||A|||B").upNext.isEmpty)
        XCTAssertEqual(player("Music", queue: "shuffle").upNextNote, "Shuffle is on, so the order isn't known")
        XCTAssertEqual(player("Music", queue: "").upNextNote, "Nothing queued after this")
        XCTAssertEqual(player("Music", queue: nil).upNextNote, "Music isn't sharing what's next")
        XCTAssertTrue(NowPlayingService.parseQueue("x|||A|||B\n3|||only two\n").isEmpty)
    }

    /// NotchAgent Pass 1, the QoL Files page and pass 23: one shelf page (Music:
    /// Home was folded into it), the kept tabs, and one height for every page so
    /// switching never resizes the panel.
    func testEveryPageSharesOneHeightAndCurrentPagesRemain() {
        XCTAssertEqual(ShelfPage.allCases, [.nowPlaying])
        XCTAssertEqual(ShelfPage.nowPlaying.symbol, "music.note")
        XCTAssertEqual(NotchHUDView.Tab.allCases.map(\.rawValue), ["agents", "usage", "today", "homework", "notes", "files", "clipboard", "shelf"])
        for inset: CGFloat in [12, 30, 32, 38] {
            XCTAssertEqual(ShelfMetrics.pageHeight(topInset: inset), ShelfMetrics.schoolHeight(topInset: inset))
        }
        // The Music page's player, scrubber, controls and volume ruler plus at
        // least one Playing Next row fit even without a notch; longer queues
        // scroll inside instead of growing the page.
        let musicWithOneRow = ShelfMetrics.musicTop + 64 + 12 + 18 + 6 + 32 + 12 + 1 + 10 + 54 + 12 + 22 + HomeQueueState.rowHeight + 22
        XCTAssertLessThanOrEqual(musicWithOneRow, ShelfMetrics.pageHeight(topInset: 12))
        // Queue closed: the larger artwork and the controls at the foot fit with
        // room left for a two-line lyric (about 40 pt) between them.
        let musicClosed = ShelfMetrics.musicTop + 134 + 40 + 18 + 6 + 32 + 12 + 1 + 10 + 54 + 22
        XCTAssertLessThanOrEqual(musicClosed, ShelfMetrics.pageHeight(topInset: 12))
        XCTAssertEqual(QuickAction(rawValue: "tray"), .clips, "tiles saved before the Tray was removed still load")
        XCTAssertFalse(ShortcutAction.allCases.map(\.rawValue).contains("shelfTray"))
    }

    func testOutputTileCompactsOnlyGenericBuiltInNames() {
        XCTAssertEqual(AudioOutput.compactName(name: "MacBook Air Speakers", transport: kAudioDeviceTransportTypeBuiltIn), "MacBook Air")
        XCTAssertEqual(AudioOutput.compactName(name: "External Headphones", transport: kAudioDeviceTransportTypeBuiltIn), "Headphones")
        XCTAssertEqual(AudioOutput.compactName(name: "Kitchen Speakers", transport: kAudioDeviceTransportTypeAirPlay), "Kitchen Speakers",
                       "named remote speakers keep their distinguishing words")
        XCTAssertEqual(AudioOutput.compactName(name: "Sam's AirPods Pro", transport: kAudioDeviceTransportTypeBluetooth), "Sam's AirPods Pro")
        XCTAssertEqual(AudioOutput.compactName(name: "External Headphones", transport: kAudioDeviceTransportTypeBluetooth), "External Headphones",
                       "a remote device that happens to use the generic name keeps it")
    }

    func testOutputGlyphFollowsTheDevice() {
        XCTAssertEqual(AudioOutput.symbol(name: "MacBook Air Speakers", transport: kAudioDeviceTransportTypeBuiltIn), "laptopcomputer")
        XCTAssertEqual(AudioOutput.symbol(name: "Sam's AirPods Pro", transport: kAudioDeviceTransportTypeBluetooth), "airpodspro")
        XCTAssertEqual(AudioOutput.symbol(name: "WH-1000XM5", transport: kAudioDeviceTransportTypeBluetooth), "headphones")
        XCTAssertEqual(AudioOutput.symbol(name: "Studio Display", transport: kAudioDeviceTransportTypeThunderbolt), "display")
        XCTAssertEqual(AudioOutput.symbol(name: "Scarlett 2i2", transport: kAudioDeviceTransportTypeUSB), "hifispeaker.fill")
    }

    func testClipCardsNameLinksAndColours() {
        func kind(_ text: String, _ type: ClipboardItemType = .all) -> ClipKind {
            ClipKind.of(ClipboardItem(type: type, text: text))
        }
        XCTAssertEqual(kind("#6e7bf2"), .color(hex: "#6E7BF2"))
        XCTAssertEqual(kind(" #fa0 "), .color(hex: "#FFAA00"))
        XCTAssertEqual(kind("#6E7BF2").footnote(for: "#6E7BF2"), "RGB 110, 123, 242")
        XCTAssertEqual(kind("#hello!"), .text)
        XCTAssertEqual(kind("#1 priority"), .text)
        XCTAssertEqual(kind("https://getdroppy.app/blog"), .link)
        XCTAssertEqual(kind("see https://getdroppy.app"), .text)
        XCTAssertEqual(kind("ftp://example.com"), .text)
        XCTAssertEqual(kind("https://x.y", .code), .code)
        XCTAssertEqual(kind("/tmp/a.png", .images), .image)
        XCTAssertEqual(ClipKind.text.footnote(for: "Launch review"), "13 characters")
        XCTAssertEqual(ClipKind.code.footnote(for: "a\nb"), "2 lines")
        XCTAssertEqual(ClipKind.fileKind(forPath: "/tmp/Lookbook.pdf", isDirectory: false), "PDF")
    }

    func testClipAgeReadsLikeDroppys() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func ago(_ seconds: TimeInterval) -> String { ClipKind.ago(now.addingTimeInterval(-seconds), now: now) }
        XCTAssertEqual(ago(5), "Just now")
        XCTAssertEqual(ago(125), "2 min. ago")
        XCTAssertEqual(ago(3 * 3600 + 5), "3 hr. ago")
        XCTAssertEqual(ago(86400 + 60), "Yesterday")
        XCTAssertEqual(ago(3 * 86400), "3 days ago")
        XCTAssertEqual(ago(-30), "Just now")
    }

    func testGlassFinishesStayBlackAtTheNotchAndClearBelow() {
        func stops(_ finish: IslandFinish) -> [(location: CGFloat, opacity: Double)] {
            finish.blackStops(topInset: 32, height: 262)
        }
        func black(_ finish: IslandFinish, at location: CGFloat) -> Double {
            let all = stops(finish)
            guard let upper = all.firstIndex(where: { $0.location >= location }), upper > 0 else { return all[0].opacity }
            let a = all[upper - 1], b = all[upper]
            let t = Double((location - a.location) / max(0.0001, b.location - a.location))
            return a.opacity + (b.opacity - a.opacity) * t
        }
        let notch: CGFloat = 32.0 / 262.0
        for finish in IslandFinish.allCases {
            let all = stops(finish)
            XCTAssertEqual(all.first?.location, 0)
            XCTAssertEqual(all.last?.location, 1)
            XCTAssertEqual(all.map(\.location), all.map(\.location).sorted(), "\(finish)")
            XCTAssertEqual(all.map(\.opacity), all.map(\.opacity).sorted(by: >), "\(finish) only ever clears downward")
            // Solid black wherever the notch is, so the shape meets it without a seam.
            XCTAssertEqual(black(finish, at: notch), 1, "\(finish)")
        }
        // Dynamic Glass eases the whole way down: barely off black under the
        // notch, half melted near the middle, almost clear at the lip.
        XCTAssertGreaterThan(black(.dynamicGlass, at: 0.3), 0.95)
        XCTAssertEqual(black(.dynamicGlass, at: 0.58), 0.52, accuracy: 0.06)
        XCTAssertLessThan(black(.dynamicGlass, at: 1), 0.1)
        // No step anywhere a banded edge could show, and it starts and ends flat.
        for finish in IslandFinish.allCases {
            let all = stops(finish)
            let steps = zip(all, all.dropFirst()).map { $0.opacity - $1.opacity }
            XCTAssertLessThan(steps.max() ?? 1, 0.08, "\(finish)")
            let melt = steps.drop { $0 == 0 }
            XCTAssertLessThan(melt.first ?? 1, 0.005, "\(finish) begins without an edge")
        }
        // Liquid is the clearer of the two partway down; both beat the flat finishes at the lip.
        XCTAssertLessThan(black(.liquid, at: 0.4), black(.dynamicGlass, at: 0.4))
        XCTAssertLessThan(black(.liquid, at: 1), black(.dynamic, at: 1))
        XCTAssertEqual(black(.dynamic, at: 1), black(.solid, at: 1))
        XCTAssertEqual(IslandFinish.allCases.filter(\.isGlass), [.dynamicGlass, .liquid])
        // Charcoal's stored value is unchanged, so nobody's saved surface moves.
        XCTAssertEqual(IslandFinish.dynamic.rawValue, "dynamic")
        XCTAssertEqual(IslandFinish(rawValue: "liquid"), .liquid)
    }

    func testLegacyImportCopiesOnlyOurKeysOnce() {
        let defaults = freshDefaults()
        defaults.set("#123456", forKey: "accentHex")
        let legacy: [String: Any] = [
            "accentHex": "#34D399",              // already set here: kept as is
            "islandFinish": "dynamicGlass",
            "settings.shelf.size": "Large",
            "islandNotes.v1": Data([1, 2, 3]),
            "SUEnableAutomaticChecks": true,     // the official app's own
            "licenseKey": "not ours",
            "NSWindow Frame Settings": "0 0 1 1",
        ]
        XCTAssertEqual(AppIdentity.importLegacySettingsIfNeeded(into: defaults, legacy: legacy), 3)
        XCTAssertEqual(defaults.string(forKey: "accentHex"), "#123456")
        XCTAssertEqual(defaults.string(forKey: "islandFinish"), "dynamicGlass")
        XCTAssertEqual(defaults.string(forKey: "settings.shelf.size"), "Large")
        XCTAssertNil(defaults.object(forKey: "licenseKey"))
        XCTAssertNil(defaults.object(forKey: "SUEnableAutomaticChecks"))
        // A second launch imports nothing, even if the old domain has changed.
        XCTAssertEqual(AppIdentity.importLegacySettingsIfNeeded(into: defaults, legacy: ["focusMinutes": 50]), 0)
        XCTAssertNil(defaults.object(forKey: "focusMinutes"))
    }
}

extension SettingsTests {
    /// The clipboard-appearance mock in Settings bleeds past the banner at the
    /// default scale, as in the reference capture. At larger type the scaled
    /// labels would be pushed outside the blue banner, so the mock stays inside
    /// it instead.
    func testClipboardAppearanceMockStopsBleedingBelowItsBannerAtLargeType() {
        XCTAssertTrue(ClipCardsMock.bleedsBelowBanner(scale: 1.0))
        XCTAssertFalse(ClipCardsMock.bleedsBelowBanner(scale: DroppyUI.typeScale(for: .xLarge)))
        XCTAssertFalse(ClipCardsMock.bleedsBelowBanner(scale: DroppyUI.typeScale(for: .accessibility3)))
    }
}

extension SettingsTests {
    /// Store blurbs and the "New" chip follow Dynamic Type: one line and a
    /// 15pt chip at the default scale, two lines and a taller chip at
    /// accessibility type.
    func testDropletStoreRowLayoutFollowsTypeScale() {
        XCTAssertEqual(DropletStoreLayout.blurbLineLimit(scale: 1.0), 1)
        XCTAssertEqual(DropletStoreLayout.blurbLineLimit(scale: DroppyUI.typeScale(for: .xLarge)), 1)
        XCTAssertEqual(DropletStoreLayout.blurbLineLimit(scale: DroppyUI.typeScale(for: .accessibility3)), 2)
        XCTAssertEqual(DropletStoreLayout.newChipHeight(scale: 1.0), 15)
        XCTAssertEqual(DropletStoreLayout.newChipHeight(scale: 1.47), 15 * 1.47, accuracy: 0.001)
    }
}
