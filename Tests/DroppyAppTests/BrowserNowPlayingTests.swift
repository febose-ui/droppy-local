import XCTest
@testable import DroppyApp

/// Pure parser, script and gating checks for opt-in browser tab metadata.
/// Nothing here scripts a browser, asks for Automation consent or drives the
/// pointer; live AppleScript delivery stays unverified by design.
@MainActor
final class BrowserNowPlayingTests: XCTestCase {
    override func tearDown() {
        TestDefaults.removeAll()
        super.tearDown()
    }

    private final class Box<T> {
        var value: T
        init(_ value: T) { self.value = value }
    }

    private func candidate(source: String = "Brave",
                           confidence: BrowserMetadataParser.Confidence = .medium) -> BrowserMetadataParser.Candidate {
        BrowserMetadataParser.Candidate(source: source, bundleID: "com.brave.Browser",
                                        title: "Song", artist: "Artist", site: "YouTube",
                                        confidence: confidence)
    }

    // MARK: - Site allowlist

    func testOnlyAllowlistedHttpMusicHostsAreAccepted() {
        XCTAssertEqual(BrowserMetadataParser.site(for: "https://music.youtube.com/watch?v=x")?.label, "YouTube Music")
        XCTAssertEqual(BrowserMetadataParser.site(for: "https://www.youtube.com/watch?v=x")?.label, "YouTube")
        XCTAssertEqual(BrowserMetadataParser.site(for: "https://youtu.be/x")?.label, "YouTube")
        XCTAssertNil(BrowserMetadataParser.site(for: "https://example.com/watch?v=x"))
        XCTAssertNil(BrowserMetadataParser.site(for: "https://vimeo.com/1"))
        XCTAssertNil(BrowserMetadataParser.site(for: "file:///Users/me/song.mp3"))
        XCTAssertNil(BrowserMetadataParser.site(for: "not a url"))
    }

    func testUnknownSiteNeverProducesMetadata() {
        XCTAssertNil(BrowserMetadataParser.parse(title: "Artist - Song (Official Video) - YouTube",
                                                 url: "https://vimeo.com/1"))
        XCTAssertNil(BrowserMetadataParser.parse(title: "Artist - Song", url: ""))
    }

    // MARK: - Title parsing

    func testYouTubeMusicDotFormIsHighConfidence() {
        let track = BrowserMetadataParser.parse(title: "Blinding Lights · The Weeknd - YouTube Music",
                                                url: "https://music.youtube.com/watch?v=x")
        XCTAssertEqual(track?.title, "Blinding Lights")
        XCTAssertEqual(track?.artist, "The Weeknd")
        XCTAssertEqual(track?.site, "YouTube Music")
        XCTAssertEqual(track?.confidence, .high)
    }

    func testYouTubeDashFormStripsSuffixAndAnnotations() {
        let track = BrowserMetadataParser.parse(title: "Daft Punk - Get Lucky (Official Audio) - YouTube",
                                                url: "https://www.youtube.com/watch?v=x")
        XCTAssertEqual(track?.artist, "Daft Punk")
        XCTAssertEqual(track?.title, "Get Lucky")
        XCTAssertEqual(track?.site, "YouTube")
        XCTAssertEqual(track?.confidence, .medium)
    }

    func testFeaturingIsKeptAndNonSongTitlesAreRejected() {
        let track = BrowserMetadataParser.parse(title: "Artist - Song (feat. Drake) (Official Video) - YouTube",
                                                url: "https://www.youtube.com/watch?v=x")
        XCTAssertEqual(track?.title, "Song (feat. Drake)")
        XCTAssertNil(BrowserMetadataParser.parse(title: "Just a title - YouTube",
                                                 url: "https://www.youtube.com/watch?v=x"))
        XCTAssertNil(BrowserMetadataParser.parse(title: "YouTube",
                                                 url: "https://www.youtube.com/watch?v=x"))
    }

    func testDotFormWinsOverAnEmbeddedDash() {
        let track = BrowserMetadataParser.parse(title: "Song - Remix · Artist - YouTube Music",
                                                url: "https://music.youtube.com/watch?v=x")
        XCTAssertEqual(track?.title, "Song - Remix")
        XCTAssertEqual(track?.artist, "Artist")
    }

    func testCandidateIsNilForANonMusicTab() {
        let info = BrowserMetadataParser.TabInfo(title: "Home - YouTube",
                                                 url: "https://www.youtube.com/")
        XCTAssertNil(BrowserMetadataParser.candidate(from: info, browser: BrowserRegistry.brave))
    }

    func testDetailNamesTheSourceAndConfidence() {
        XCTAssertTrue(BrowserMetadataParser.detail(for: candidate(confidence: .high)).contains("clear split"))
        XCTAssertTrue(BrowserMetadataParser.detail(for: candidate(confidence: .medium)).contains("best guess"))
        XCTAssertTrue(BrowserMetadataParser.detail(for: candidate()).contains("from the tab title"))
    }

    // MARK: - AppleScript and reply

    func testSafariScriptUsesFrontDocumentAndNoJavaScript() {
        let script = BrowserMetadataParser.script(for: BrowserRegistry.safari)
        XCTAssertTrue(script.contains("tell application \"Safari\""))
        XCTAssertTrue(script.contains("name of front document"))
        XCTAssertTrue(script.contains("URL of front document"))
        XCTAssertFalse(script.lowercased().contains("do javascript"))
    }

    func testChromiumScriptUsesActiveTabOfFrontWindow() {
        let script = BrowserMetadataParser.script(for: BrowserRegistry.brave)
        XCTAssertTrue(script.contains("tell application \"Brave Browser\""))
        XCTAssertTrue(script.contains("title of active tab of front window"))
        XCTAssertTrue(script.contains("URL of active tab of front window"))
        XCTAssertFalse(script.lowercased().contains("do javascript"))
    }

    func testTabOutputParsingRejectsErrorsAndPartialReplies() {
        let info = BrowserMetadataParser.parseTabOutput("Artist - Song|||https://www.youtube.com/watch?v=x")
        XCTAssertEqual(info?.title, "Artist - Song")
        XCTAssertEqual(info?.url, "https://www.youtube.com/watch?v=x")
        XCTAssertNil(BrowserMetadataParser.parseTabOutput(nil))
        XCTAssertNil(BrowserMetadataParser.parseTabOutput(""))
        XCTAssertNil(BrowserMetadataParser.parseTabOutput("only a title"))
        XCTAssertNil(BrowserMetadataParser.parseTabOutput(MediaScriptRunner.errorPrefix + "-1743"))
    }

    // MARK: - Registry and consent copy

    func testRegistryMapsSupportedBrowsersAndExcludesFirefox() {
        XCTAssertEqual(BrowserRegistry.target(forBundleID: "com.apple.Safari")?.kind, .safari)
        XCTAssertEqual(BrowserRegistry.target(forBundleID: "com.brave.Browser")?.scriptName, "Brave Browser")
        XCTAssertEqual(BrowserRegistry.target(forDisplayName: "Edge")?.bundleID, "com.microsoft.edgemac")
        XCTAssertNil(BrowserRegistry.target(forBundleID: "org.mozilla.firefox"))
        XCTAssertNil(BrowserRegistry.target(forBundleID: nil))
        XCTAssertTrue(BrowserNowPlaying.isBrowserSource("Safari"))
        XCTAssertFalse(BrowserNowPlaying.isBrowserSource("Music"))
    }

    func testConsentCopyIsHonestAndOffersSettingsUntilAllowed() {
        for state in [BrowserAutomationStatus.notDetermined, .denied, .unknown] {
            XCTAssertTrue(BrowserAutomationCopy.needsSettingsAction(state))
            XCTAssertTrue(BrowserAutomationCopy.detail(for: state, browser: "Brave").lowercased().contains("settings"))
        }
        XCTAssertFalse(BrowserAutomationCopy.needsSettingsAction(.authorized))
        XCTAssertTrue(BrowserAutomationCopy.detail(for: .authorized, browser: "Safari").contains("Automation allowed"))
        XCTAssertTrue(BrowserAutomationCopy.footnote.contains("Firefox"))
    }

    func testStatusCenterProbeDoesNotBlockTheMainActor() async throws {
        final class ProbeLog: @unchecked Sendable {
            private let lock = NSLock()
            private var sawMainThread = false
            func record() {
                lock.lock()
                sawMainThread = sawMainThread || Thread.isMainThread
                lock.unlock()
            }
            var usedMainThread: Bool {
                lock.lock()
                defer { lock.unlock() }
                return sawMainThread
            }
        }

        let log = ProbeLog()
        let center = BrowserPlaybackStatusCenter(probe: { browser in
            log.record()
            Thread.sleep(forTimeInterval: 0.1)
            return browser.kind == .safari ? .authorized : .denied
        })
        let targets = [BrowserRegistry.safari, BrowserRegistry.brave]
        let refreshCPUMs = PerfBudget.measureThreadCPUMs {
            center.refresh(browsers: targets, force: true)
        }
        print(String(format: "BROWSER_STATUS_REFRESH_CPU_MS %.3f", refreshCPUMs))
        XCTAssertLessThan(refreshCPUMs, PerfBudget.loadScaledMilliseconds(10), "a slow Automation probe must not block the Settings frame")
        XCTAssertTrue(center.isChecking)
        XCTAssertNil(center.statuses[BrowserRegistry.safari])

        for _ in 0..<100 where center.statuses.count < targets.count {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(center.statuses[BrowserRegistry.safari], .authorized)
        XCTAssertEqual(center.statuses[BrowserRegistry.brave], .denied)
        XCTAssertFalse(center.isChecking)
        XCTAssertFalse(log.usedMainThread, "the Apple-events probe itself must run off-main")
    }

    func testEnabledKeyIsOffByDefault() {
        XCTAssertEqual(BrowserNowPlaying.enabledKey, "settings.live.browserNowPlaying")
        let (_, defaults) = TestDefaults.make()
        XCTAssertFalse(BrowserNowPlaying.enabled(in: defaults))
        defaults.set(true, forKey: BrowserNowPlaying.enabledKey)
        XCTAssertTrue(BrowserNowPlaying.enabled(in: defaults))
    }

    // MARK: - Gating and source priority (injected, no live scripting)

    func testBrowserCandidateFillsTheCardWhenNoPlayerIsRunning() {
        let scripts = Box<[String]>([])
        let browser = BrowserNowPlaying(
            enabledProvider: { true },
            frontBundleIDProvider: { "com.brave.Browser" },
            scriptRunner: { script, done in
                scripts.value.append(script)
                done("Daft Punk - Get Lucky (Official Audio)|||https://www.youtube.com/watch?v=x")
            }
        )
        let player = NowPlayingService(automaticallyPoll: false, playersProvider: { [] }, browserSource: browser)
        player.refresh()
        XCTAssertEqual(player.source, "Brave")
        XCTAssertEqual(player.trackName, "Get Lucky")
        XCTAssertEqual(player.artistName, "Daft Punk")
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(scripts.value.count, 1)
        XCTAssertTrue(scripts.value[0].contains("active tab of front window"))
        XCTAssertTrue(player.browserDetail?.contains("best guess") == true)
    }

    func testMusicAlwaysWinsOverBrowserAndSkipsTheProbe() {
        let scripts = Box<[String]>([])
        let browser = BrowserNowPlaying(
            enabledProvider: { true },
            frontBundleIDProvider: { "com.brave.Browser" },
            scriptRunner: { script, done in scripts.value.append(script); done("Artist - Song|||https://youtube.com/x") }
        )
        let player = NowPlayingService(
            automaticallyPoll: false,
            playersProvider: { ["Music"] },
            scriptExecutor: { _, done in done("Song|||Artist|||playing|||1|||200") },
            browserSource: browser
        )
        player.refresh()
        XCTAssertEqual(player.source, "Music")
        XCTAssertEqual(player.trackName, "Song")
        XCTAssertTrue(scripts.value.isEmpty)
        XCTAssertNil(player.browserDetail)
    }

    func testDisabledFeatureAndNonBrowserFrontAppNeverScript() {
        let disabledCalls = Box<[String]>([])
        let disabled = BrowserNowPlaying(
            enabledProvider: { false },
            frontBundleIDProvider: { "com.brave.Browser" },
            scriptRunner: { _, done in disabledCalls.value.append("called"); done(nil) }
        )
        let first = NowPlayingService(automaticallyPoll: false, playersProvider: { [] }, browserSource: disabled)
        first.refresh()
        XCTAssertNil(first.source)
        XCTAssertTrue(disabledCalls.value.isEmpty)

        let otherCalls = Box<[String]>([])
        let other = BrowserNowPlaying(
            enabledProvider: { true },
            frontBundleIDProvider: { "com.apple.Terminal" },
            scriptRunner: { _, done in otherCalls.value.append("called"); done(nil) }
        )
        let second = NowPlayingService(automaticallyPoll: false, playersProvider: { [] }, browserSource: other)
        second.refresh()
        XCTAssertNil(second.source)
        XCTAssertTrue(otherCalls.value.isEmpty)
    }

    func testNonMusicTabClearsTheCard() {
        let reply = Box<String?>("Daft Punk - Get Lucky|||https://www.youtube.com/watch?v=x")
        let browser = BrowserNowPlaying(
            enabledProvider: { true },
            frontBundleIDProvider: { "com.brave.Browser" },
            scriptRunner: { _, done in done(reply.value) }
        )
        let player = NowPlayingService(automaticallyPoll: false, playersProvider: { [] }, browserSource: browser)
        player.refresh()
        XCTAssertEqual(player.source, "Brave")
        reply.value = "Latest headlines - News||||https://example.com/news"
        player.refresh()
        XCTAssertNil(player.source)
        XCTAssertEqual(player.trackName, "Nothing playing")
        XCTAssertNil(player.browserDetail)
    }

    func testTransportCommandsNeverTargetABrowser() {
        let commands = Box<[String]>([])
        let browser = BrowserNowPlaying(
            enabledProvider: { true },
            frontBundleIDProvider: { "com.apple.Safari" },
            scriptRunner: { _, done in done("Artist - Song|||https://www.youtube.com/watch?v=x") }
        )
        let player = NowPlayingService(
            automaticallyPoll: false,
            playersProvider: { [] },
            scriptExecutor: { script, done in commands.value.append(script); done(nil) },
            browserSource: browser
        )
        player.refresh()
        XCTAssertEqual(player.source, "Safari")
        let before = commands.value.count
        player.playPause()
        player.next()
        player.previous()
        player.setVolume(0.2)
        player.seek(toFraction: 0.5)
        XCTAssertEqual(commands.value.count, before)
        XCTAssertEqual(player.volume, 0.5)
    }
}
