import XCTest
@testable import DroppyApp

final class MeetingLinksTests: XCTestCase {
    func testRecognisesKnownProvidersAndTheirSubdomains() {
        XCTAssertEqual(MeetingLinks.provider(for: url("https://zoom.us/j/123")), "Zoom")
        XCTAssertEqual(MeetingLinks.provider(for: url("https://us02web.zoom.us/j/123")), "Zoom")
        XCTAssertEqual(MeetingLinks.provider(for: url("https://meet.google.com/abc-defg-hij")), "Google Meet")
        XCTAssertEqual(MeetingLinks.provider(for: url("https://teams.microsoft.com/l/meetup-join/1")), "Microsoft Teams")
        XCTAssertEqual(MeetingLinks.provider(for: url("https://teams.live.com/meet/123")), "Microsoft Teams")
        XCTAssertEqual(MeetingLinks.provider(for: url("https://company.webex.com/meet/me")), "Webex")
    }

    func testRejectsLookalikeHostsAndNonWebSchemes() {
        XCTAssertNil(MeetingLinks.provider(for: url("https://notzoom.us/j/123")))
        XCTAssertNil(MeetingLinks.provider(for: url("https://meet.google.com.evil.test/x")))
        XCTAssertNil(MeetingLinks.provider(for: url("https://example.com/meet.google.com")))
        XCTAssertNil(MeetingLinks.provider(for: url("ftp://zoom.us/j/123")))
        XCTAssertNil(MeetingLinks.provider(for: url("javascript:alert(1)")))
    }

    func testFindsMeetingLinkInsidePastedInviteText() {
        let invite = "Standup moved to https://meet.google.com/abc-defg-hij. Notes in the shared folder."
        XCTAssertEqual(MeetingLinks.meetingURL(in: invite)?.host, "meet.google.com")
        XCTAssertEqual(MeetingLinks.meetingURL(in: "Join <https://zoom.us/j/99>")?.host, "zoom.us")
        XCTAssertNil(MeetingLinks.meetingURL(in: "See https://example.com/agenda for details"))
        XCTAssertNil(MeetingLinks.meetingURL(in: "No link here"))
    }

    private func url(_ string: String) -> URL {
        URL(string: string)!
    }
}
