import XCTest
@testable import DroppyApp

/// Fixture tests for the osascript wire-format parsing. Every input here is a
/// recorded-shape example of what Music and Spotify actually print, including
/// the decimal-comma numbers many locales produce. No player, no process.
final class NowPlayingParsingTests: XCTestCase {

    // MARK: Track readout

    func testTrackReadoutParsesSixFieldsWithVolume() {
        let readout = NowPlayingService.parseTrackReadout("Rivers|||Geese|||playing|||61.5|||233|||47")
        XCTAssertEqual(readout, NowPlayingService.TrackReadout(
            name: "Rivers", artist: "Geese", state: "playing",
            positionSeconds: 61.5, rawDuration: 233, volumePercent: 47))
    }

    func testTrackReadoutParsesFiveFieldsWithoutVolume() {
        let readout = NowPlayingService.parseTrackReadout("Rivers|||Geese|||paused|||0|||233")
        XCTAssertEqual(readout?.volumePercent, nil)
        XCTAssertEqual(readout?.state, "paused")
    }

    func testTrackReadoutAcceptsDecimalCommaLocaleNumbers() {
        // osascript prints with the locale decimal separator; a pt-PT machine
        // emits "61,5" where a US machine emits "61.5".
        let readout = NowPlayingService.parseTrackReadout("Rivers|||Geese|||playing|||61,5|||233,25|||47")
        XCTAssertEqual(readout?.positionSeconds, 61.5)
        XCTAssertEqual(readout?.rawDuration, 233.25)
    }

    func testTrackReadoutRejectsMalformedFieldCounts() {
        XCTAssertNil(NowPlayingService.parseTrackReadout(""))
        XCTAssertNil(NowPlayingService.parseTrackReadout("only|||three|||fields"))
        XCTAssertNil(NowPlayingService.parseTrackReadout("a|||b|||c|||d"))
        XCTAssertNil(NowPlayingService.parseTrackReadout("too|||many|||fields|||in|||this|||wire|||format"))
    }

    func testTrackReadoutClampsGarbageAndNegativeNumbersToZero() {
        let readout = NowPlayingService.parseTrackReadout("A|||B|||playing|||missing|||bogus|||50")
        XCTAssertEqual(readout?.positionSeconds, 0)
        XCTAssertEqual(readout?.rawDuration, 0)
        let negative = NowPlayingService.parseTrackReadout("A|||B|||playing|||-3|||-1|||50")
        XCTAssertEqual(negative?.positionSeconds, 0)
        XCTAssertEqual(negative?.rawDuration, 0)
    }

    func testTrackReadoutKeepsNamesWithSeparatorAdjacentText() {
        // Track names containing the separator cannot survive a wire format
        // built on it; the parser must not invent fields. What it must do is
        // keep ordinary unicode and spacing intact.
        let readout = NowPlayingService.parseTrackReadout("Säväyksia (live at Rödåsund – version 2)|||Múm|||playing|||12|||200|||50")
        XCTAssertEqual(readout?.name, "Säväyksia (live at Rödåsund – version 2)")
        XCTAssertEqual(readout?.artist, "Múm")
    }

    // MARK: Queue parsing

    func testParseQueueReadsIndexNameArtistLines() {
        let output = "5|||Song One|||Artist A\n6|||Song Two|||Artist B\n"
        XCTAssertEqual(NowPlayingService.parseQueue(output), [
            QueuedTrack(id: 5, name: "Song One", artist: "Artist A"),
            QueuedTrack(id: 6, name: "Song Two", artist: "Artist B"),
        ])
    }

    func testParseQueueToleratesWhitespacePaddedIndicesAndEmptyArtist() {
        let output = " 7|||Song||| \n8|||No artist|||\n"
        let tracks = NowPlayingService.parseQueue(output)
        XCTAssertEqual(tracks.count, 2)
        XCTAssertEqual(tracks[0].id, 7)
        XCTAssertEqual(tracks[1].artist, "")
    }

    func testParseQueueDropsMalformedLinesRatherThanGuessing() {
        let output = "notanumber|||A|||B\n9|||\n10|||Only two\n11|||Good|||Line\n"
        XCTAssertEqual(NowPlayingService.parseQueue(output), [
            QueuedTrack(id: 11, name: "Good", artist: "Line"),
        ])
    }

    func testParseQueueEmptyOutputYieldsEmptyQueue() {
        XCTAssertEqual(NowPlayingService.parseQueue(""), [])
        XCTAssertEqual(NowPlayingService.parseQueue("\n\n"), [])
    }

    // MARK: Playing state

    func testReportsPlayingOnlyForThePlayingState() {
        XCTAssertTrue(NowPlayingService.reportsPlaying("A|||B|||playing|||0|||10"))
        XCTAssertTrue(NowPlayingService.reportsPlaying("A|||B|||Playing"))
        XCTAssertFalse(NowPlayingService.reportsPlaying("A|||B|||paused|||0|||10"))
        XCTAssertFalse(NowPlayingService.reportsPlaying("A|||B|||stopped"))
        XCTAssertFalse(NowPlayingService.reportsPlaying("malformed"))
        XCTAssertFalse(NowPlayingService.reportsPlaying(nil))
        XCTAssertFalse(NowPlayingService.reportsPlaying(""))
    }

    // MARK: Seconds

    func testSecondsParsesBothDecimalSeparatorsAndRejectsGarbage() {
        XCTAssertEqual(NowPlayingService.seconds("123,5"), 123.5)
        XCTAssertEqual(NowPlayingService.seconds("123.5"), 123.5)
        XCTAssertEqual(NowPlayingService.seconds("0"), 0)
        for invalid in ["", "abc", "--1", "1.2.3", "NaNq", "infzzz"] {
            XCTAssertEqual(NowPlayingService.seconds(invalid), 0, invalid)
        }
        XCTAssertEqual(NowPlayingService.seconds("-40"), 0)
    }
}
