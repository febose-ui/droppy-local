import CoreAudio
import Foundation
import XCTest
@testable import DroppyApp

/// Pure checks for the media-parity layer: honest capability labels, cache IO
/// against temporary paths, lyric parsing/distribution and output filtering.
/// Nothing here touches the network, a real player or the machine's audio
/// hardware; the lead does the live check.
@MainActor
final class MediaParityTests: XCTestCase {
    override func tearDown() {
        TestDefaults.removeAll()
        super.tearDown()
    }

    // MARK: - Honest capability labels

    func testCapabilityStringsAreExactAndExplainThemselves() {
        XCTAssertEqual(MediaSourceSupport.youTubeMusicNote,
                       "Coming later \u{2014} this droplet isn't in this build. Browser playback is best effort: a music tab's title in Safari or Brave when you turn it on.")
        XCTAssertFalse(MediaSourceSupport.youTubeMusicNote.contains("no public API"))
        XCTAssertTrue(MediaSourceSupport.spotifyQueueDetail.contains("Web API"))
        XCTAssertTrue(MediaSourceSupport.spotifyQueueDetail.contains("account"))
        XCTAssertTrue(MediaSourceSupport.spotifyQueueDetail.contains("playlist"))
        XCTAssertEqual(MediaSourceSupport.youTubeMusic.title, "Coming later")
        XCTAssertEqual(MediaSourceSupport.youTubeMusic.detail, MediaSourceSupport.youTubeMusicNote)
    }

    func testBrowserPlaybackGetsComingLaterNotAFakeTrack() {
        for source in ["YouTube Music", "youtube music in a browser", "com.google.youtube-music", "YouTubeMusic"] {
            XCTAssertEqual(MediaSourceSupport.note(forSource: source), MediaSourceSupport.youTubeMusicNote,
                           "\(source) must report the honest note, never a track")
        }
        // The two sources this build really reads are never marked coming later.
        XCTAssertNil(MediaSourceSupport.note(forSource: "Music"))
        XCTAssertNil(MediaSourceSupport.note(forSource: "Spotify"))
        XCTAssertNil(MediaSourceSupport.note(forSource: ""))
    }

    func testQueueDetailNamesTheReasonForEachSource() {
        XCTAssertEqual(MediaSourceSupport.queueDetail(forSource: "Spotify"), MediaSourceSupport.spotifyQueueDetail)
        XCTAssertEqual(MediaSourceSupport.queueDetail(forSource: "Music"), MediaSourceSupport.genericQueueDetail)
        XCTAssertEqual(MediaSourceSupport.queueDetail(forSource: "Other"), MediaSourceSupport.genericQueueDetail)
        XCTAssertTrue(MediaSourceSupport.shuffleDetail.contains("Shuffle"))
    }

    // MARK: - LRC / plain lyric parsing

    func testLRCParserDropsMalformedAndEmptyTags() {
        XCTAssertTrue(LyricsService.parseLRC("").isEmpty)
        let lines = LyricsService.parseLRC("""
        [nan:00]bad
        [00:nan]bad
        [00:inf]bad
        [-1:00]bad
        [00:-1]bad
        [00:60]bad
        [00::01]bad
        just words without a tag
        [00:01.25]good
        [02:00]second
        """)
        XCTAssertEqual(lines.map(\.text), ["good", "second"])
        XCTAssertEqual(lines[0].time, 1.25, accuracy: 0.001)
        XCTAssertEqual(lines[1].time, 120, accuracy: 0.001)
        XCTAssertTrue(lines.allSatisfy { !$0.approximate })
    }

    func testMultipleTimeTagsProduceSortedLines() {
        let lines = LyricsService.parseLRC("[00:20]late\n[00:10][00:30]Chorus")
        XCTAssertEqual(lines.map(\.time), [10, 20, 30])
        XCTAssertEqual(lines.map(\.text), ["Chorus", "late", "Chorus"])
    }

    func testPlainLyricsBuildAsApproximateOnlyWhenSyncedIsMissing() {
        let plainOnly = LyricsService.Fetched(synced: nil, plain: "First\n\nSecond\nThird")
        let (lines, approximate) = LyricsService.buildLines(plainOnly, duration: 80)
        XCTAssertTrue(approximate)
        XCTAssertEqual(lines.map(\.text), ["First", "Second", "Third"])
        XCTAssertTrue(lines.allSatisfy(\.approximate))

        let both = LyricsService.Fetched(synced: "[00:05]Timed", plain: "Plain")
        let (timed, isApproximate) = LyricsService.buildLines(both, duration: 80)
        XCTAssertFalse(isApproximate)
        XCTAssertEqual(timed.map(\.text), ["Timed"])

        let nothing = LyricsService.Fetched(synced: nil, plain: nil)
        XCTAssertTrue(LyricsService.buildLines(nothing, duration: 80).0.isEmpty)
        XCTAssertTrue(LyricsService.buildLines(nil, duration: 80).0.isEmpty)
    }

    // MARK: - On-disk lyrics cache

    func testCacheRoundTripWritesPrivateFileAndSafeKey() {
        let directory = tempCacheDirectory("roundtrip")
        defer { try? FileManager.default.removeItem(at: directory) }
        let key = LyricsCacheStore.key(track: "Song", artist: "Artist")
        let entry = LyricsCacheEntry(track: "Song", artist: "Artist",
                                     syncedLyrics: "[00:01]hi", plainLyrics: "hi", savedAt: Date())
        XCTAssertTrue(LyricsCacheStore.save(entry, key: key, directory: directory))
        XCTAssertEqual(LyricsCacheStore.load(key: key, directory: directory), entry)
        let file = LyricsCacheStore.fileURL(in: directory, key: key)
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        let permissions = (attributes?[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(permissions, 0o600)
        XCTAssertNil(LyricsCacheStore.load(key: "missing", directory: directory))
        XCTAssertFalse(LyricsCacheStore.key(track: "../etc/passwd", artist: "x").contains("/"))
        XCTAssertEqual(LyricsCacheStore.key(track: "Song", artist: "Artist"), key)
    }

    func testCacheEvictionIsOldestFirstAndBounded() {
        let base = Date()
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyMediaParity-evict-\(UUID().uuidString)", isDirectory: true)
        let urls = ["a", "b", "c", "d"].map { root.appendingPathComponent("\($0).json") }
        let files = zip(urls, [-3.0, -2.0, -1.0, 0.0]).map {
            (url: $0.0, modified: base.addingTimeInterval($0.1))
        }
        XCTAssertEqual(LyricsCacheStore.evictable(files, limit: 2), [urls[0], urls[1]])
        XCTAssertTrue(LyricsCacheStore.evictable(files, limit: 4).isEmpty)
        XCTAssertTrue(LyricsCacheStore.evictable(files, limit: -1).isEmpty)

        let directory = tempCacheDirectory("bounded")
        defer { try? FileManager.default.removeItem(at: directory) }
        for index in 0..<6 {
            let entry = LyricsCacheEntry(track: "Song\(index)", artist: "A",
                                         syncedLyrics: nil, plainLyrics: "line", savedAt: base)
            let key = LyricsCacheStore.key(track: "Song\(index)", artist: "A")
            XCTAssertTrue(LyricsCacheStore.save(entry, key: key, directory: directory, limit: 3))
        }
        let count = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil))?.count ?? 0
        XCTAssertLessThanOrEqual(count, 3)
    }

    func testInMemoryLyricsCacheIsBoundedAndDropsRawAfterBuilding() {
        var cache = LyricsMemoryCache(limit: 3)
        let raw = LyricsService.Fetched(synced: "[00:01]line", plain: nil)
        let lines = [LyricsService.Line(time: 1, text: "line")]

        cache.storeRaw(raw, for: "partial")
        XCTAssertEqual(cache.entry(for: "partial")?.raw, raw,
                       "a cancelled build can resume from the raw fetch")
        cache.storeLines(lines, approximate: false, for: "partial")
        XCTAssertNil(cache.entry(for: "partial")?.raw,
                     "built lines replace the larger raw lyric payload")
        XCTAssertEqual(cache.entry(for: "partial")?.lines, lines)

        for index in 0..<3 {
            cache.storeLines(lines, approximate: false, for: "song\(index)")
        }
        XCTAssertEqual(cache.count, 3)
        XCTAssertNil(cache.entry(for: "partial"), "the oldest unheard entry leaves at the cap")
        XCTAssertNotNil(cache.entry(for: "song0"))

        _ = cache.entry(for: "song0")
        cache.storeLines(lines, approximate: false, for: "song3")
        XCTAssertNotNil(cache.entry(for: "song0"), "replaying a song makes it recently used")
        XCTAssertNil(cache.entry(for: "song1"), "the never-replayed song is evicted first")
        XCTAssertNotNil(cache.entry(for: "song2"))
        XCTAssertNotNil(cache.entry(for: "song3"))
    }

    func testInMemoryLyricsCacheDefaultMatchesTheDiskCacheLimit() {
        var cache = LyricsMemoryCache()
        let lines = [LyricsService.Line(time: 0, text: "line")]
        for index in 0..<200 {
            cache.storeLines(lines, approximate: false, for: "track\(index)")
        }
        XCTAssertEqual(cache.count, LyricsCacheStore.defaultLimit,
                       "a 200-track session retains only the bounded recent set, not every song")
        XCTAssertNotNil(cache.entry(for: "track199"))
        XCTAssertNil(cache.entry(for: "track149"),
                     "entries older than the 50-track cache are gone")
    }

    func testCacheDisableKeyIsRawOnByDefault() {
        let (_, defaults) = TestDefaults.make()
        XCTAssertEqual(LyricsService.cacheEnabledKey, "settings.media.lyrics.cache")
        XCTAssertTrue(LyricsService.cacheEnabled(in: defaults))
        defaults.set(false, forKey: LyricsService.cacheEnabledKey)
        XCTAssertFalse(LyricsService.cacheEnabled(in: defaults))
    }

    // MARK: - Unsynced line distribution

    func testUnsyncedLinesAreEvenSpacedBoundedAndLabelled() {
        let texts = ["One", "Two", "Three", "Four"]
        let lines = LyricsService.distribute(texts, duration: 100)
        XCTAssertEqual(lines.map(\.text), texts)
        XCTAssertEqual(lines.map(\.time), [0, 25, 50, 75])
        XCTAssertTrue(lines.allSatisfy { $0.time >= 0 && $0.time < 100 })
        XCTAssertTrue(lines.allSatisfy(\.approximate))
        XCTAssertEqual(LyricsService.unsyncedLabel, "Unsynced")

        XCTAssertTrue(LyricsService.distribute(texts, duration: 0).isEmpty)
        XCTAssertTrue(LyricsService.distribute(texts, duration: -5).isEmpty)
        XCTAssertTrue(LyricsService.distribute([], duration: 100).isEmpty)
        XCTAssertNil(LyricsService.line(in: lines, at: -1))
        XCTAssertEqual(LyricsService.line(in: lines, at: 30), "Two")
    }

    // MARK: - Output device filtering

    func testOutputDevicesFilterBlankDuplicateAndCurrentFirst() {
        let builtIn = AudioOutput.Device(id: 1, name: "MacBook Pro Speakers",
                                         transport: UInt32(kAudioDeviceTransportTypeBuiltIn))
        let airPods = AudioOutput.Device(id: 2, name: "  AirPods  ",
                                         transport: UInt32(kAudioDeviceTransportTypeBluetooth))
        let blank = AudioOutput.Device(id: 3, name: "   ", transport: 0)
        let duplicate = AudioOutput.Device(id: 1, name: "Duplicate", transport: 0)
        let input = [builtIn, blank, airPods, duplicate]

        let withCurrent = OutputDeviceSupport.filtered(input, currentID: 2)
        XCTAssertEqual(withCurrent.map(\.id), [2, 1])
        XCTAssertEqual(OutputDeviceSupport.displayName(withCurrent[0]), "AirPods")
        XCTAssertEqual(OutputDeviceSupport.filtered(input, currentID: nil).map(\.id), [1, 2])
        XCTAssertEqual(OutputDeviceSupport.filtered(input, currentID: 99).map(\.id), [1, 2])
        XCTAssertTrue(OutputDeviceSupport.filtered([blank], currentID: nil).isEmpty)
        XCTAssertEqual(AudioOutput.symbol(name: "HomePod", transport: UInt32(kAudioDeviceTransportTypeAirPlay)), "homepod.fill")
    }

    func testOutputPickerListHeightHugsRowsAndScalesForLargeType() {
        XCTAssertEqual(OutputDeviceSupport.rowHeight(scale: 1), 28, accuracy: 0.001)
        XCTAssertEqual(OutputDeviceSupport.rowHeight(scale: 1.47), 36.4, accuracy: 0.001,
                       "accessibility rows grow, capped at the floating-window scale")
        XCTAssertEqual(OutputDeviceSupport.listHeight(forCount: 3, scale: 1), 92, accuracy: 0.001,
                       "three default rows hug their content instead of filling the island")
        XCTAssertEqual(OutputDeviceSupport.listHeight(forCount: 3, scale: 1.47), 117.2, accuracy: 0.001)
        XCTAssertEqual(OutputDeviceSupport.listHeight(forCount: 8, scale: 1), 176, accuracy: 0.001,
                       "long hardware lists still scroll at the default size")
        XCTAssertEqual(OutputDeviceSupport.listHeight(forCount: 8, scale: 1.47), 228.8, accuracy: 0.001,
                       "the scroll cap scales with the rows so the same number remain visible")
    }

    // MARK: - Queue notes stay wired to the honest strings

    func testSpotifyQueueKeepsShortLabelAndAddsHonestDetail() {
        let player = NowPlayingService(automaticallyPoll: false, playerProvider: { "Spotify" },
                                       scriptExecutor: { _, done in done("Song|||Artist|||playing|||1|||200|||50") })
        player.refresh()
        XCTAssertEqual(player.source, "Spotify")
        player.refreshQueue()
        XCTAssertEqual(player.upNextNote, "Spotify doesn't share what's next")
        XCTAssertEqual(player.queueDetail, MediaSourceSupport.spotifyQueueDetail)
    }

    func testShuffleQueueExplainsWhyTheOrderIsUnknown() {
        let player = NowPlayingService(automaticallyPoll: false, playerProvider: { "Music" },
                                       scriptExecutor: { script, done in
            if script.contains("shuffle enabled") { done("shuffle") }
            else if script.contains("current track") { done("Song|||Artist|||playing|||1|||200") }
            else { done(nil) }
        })
        player.refresh()
        XCTAssertEqual(player.source, "Music")
        player.refreshQueue()
        XCTAssertEqual(player.upNextNote, "Shuffle is on, so the order isn't known")
        XCTAssertEqual(player.queueDetail, MediaSourceSupport.shuffleDetail)
    }

    func testSpotifyArtworkURLAllowlistRejectsNonHTTP() {
        XCTAssertTrue(NowPlayingService.isAllowedArtworkURL(URL(string: "https://i.scdn.co/image/abc")!))
        XCTAssertTrue(NowPlayingService.isAllowedArtworkURL(URL(string: "http://example.com/cover.jpg")!))
        XCTAssertFalse(NowPlayingService.isAllowedArtworkURL(URL(string: "file:///etc/passwd")!))
        XCTAssertFalse(NowPlayingService.isAllowedArtworkURL(URL(string: "ftp://example.com/cover.jpg")!))
        XCTAssertFalse(NowPlayingService.isAllowedArtworkURL(URL(string: "https:///missing-host")!))
    }

    func testLyricsCacheLoadRejectsSymlinksTraversalAndOversizedFiles() throws {
        let directory = tempCacheDirectory("safe-load")
        defer { try? FileManager.default.removeItem(at: directory) }
        let entry = LyricsCacheEntry(track: "Song", artist: "Artist",
                                     syncedLyrics: "[00:01]hi", plainLyrics: "hi", savedAt: Date())
        let data = try JSONEncoder().encode(entry)
        let target = directory.appendingPathComponent("target.json")
        try data.write(to: target)
        let link = LyricsCacheStore.fileURL(in: directory, key: "linked")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertNil(LyricsCacheStore.load(key: "linked", directory: directory))
        XCTAssertNil(LyricsCacheStore.load(key: "../target", directory: directory))

        let oversized = LyricsCacheStore.fileURL(in: directory, key: "oversized")
        try Data(repeating: 0x20, count: LyricsCacheStore.maxEntryBytes + 1).write(to: oversized)
        XCTAssertNil(LyricsCacheStore.load(key: "oversized", directory: directory))
    }

    @MainActor
    func testClearTrackToNilClearsStaleQueue() {
        var players = ["Music"]
        let player = NowPlayingService(automaticallyPoll: false, playersProvider: { players },
                                       scriptExecutor: { script, done in
            if script.contains("shuffle enabled") { done("2|||Next|||Artist") }
            else if script.contains("player state is stopped") { done("Song|||Artist|||playing|||1|||200|||50") }
            else { done(nil) }
        })
        player.refresh()
        player.refreshQueue()
        XCTAssertEqual(player.upNext.count, 1)

        players = []
        player.refresh()
        XCTAssertNil(player.source)
        XCTAssertTrue(player.upNext.isEmpty)
        XCTAssertEqual(player.upNextNote, "Nothing playing")
    }

    // MARK: - Helpers

    private func tempCacheDirectory(_ label: String) -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("DroppyMediaParity-\(UUID().uuidString)-\(label)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
