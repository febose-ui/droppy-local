import XCTest
@testable import DroppyApp

/// The isolated tray route must refuse to run unless isolation is certain.
/// Temporary folders only; nothing is launched.
final class ReviewTrayRouteTests: XCTestCase {
    private var temp: URL!

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReviewTrayRouteTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temp)
    }

    private func makeRoot(_ names: [String] = []) throws -> (URL, UUID) {
        let id = UUID()
        let root = temp.appendingPathComponent("DroppyReview-\(id.uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        for name in names {
            if name.contains(".") { try Data("[]".utf8).write(to: root.appendingPathComponent(name)) }
            else { try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: false) }
        }
        return (root, id)
    }

    private let route = [ReviewTrayRoute.flag: "1"]

    func testFixtureNamesAreAllowedOnlyWithTheRoute() throws {
        let (root, _) = try makeRoot(["Fixtures", "tray-seed.json", "CFHome"])
        XCTAssertThrowsError(try IsolatedReviewConfiguration(root: root, temporaryDirectory: temp, environment: [:]))
        XCTAssertNoThrow(try IsolatedReviewConfiguration(root: root, temporaryDirectory: temp, environment: route))
    }

    func testOtherNamesAreRefusedEvenWithTheRoute() throws {
        let (root, _) = try makeRoot(["Fixtures", "Preferences.plist"])
        XCTAssertThrowsError(try IsolatedReviewConfiguration(root: root, temporaryDirectory: temp, environment: route))
    }

    func testResumeNeedsTheRootsOwnMarker() throws {
        let (root, id) = try makeRoot(["Fixtures", "Preferences.plist"])
        var env = route
        env[ReviewTrayRoute.resumeFlag] = "1"
        // No marker, a marker naming another root, and a symlinked marker are refused.
        XCTAssertThrowsError(try IsolatedReviewConfiguration(root: root, temporaryDirectory: temp, environment: env))
        let marker = root.appendingPathComponent(ReviewTrayRoute.ownerMarker)
        try Data(UUID().uuidString.utf8).write(to: marker)
        XCTAssertThrowsError(try IsolatedReviewConfiguration(root: root, temporaryDirectory: temp, environment: env))
        try FileManager.default.removeItem(at: marker)
        let elsewhere = temp.appendingPathComponent("marker")
        try Data(id.uuidString.utf8).write(to: elsewhere)
        try FileManager.default.createSymbolicLink(at: marker, withDestinationURL: elsewhere)
        XCTAssertThrowsError(try IsolatedReviewConfiguration(root: root, temporaryDirectory: temp, environment: env))
        try FileManager.default.removeItem(at: marker)
        try Data(id.uuidString.utf8).write(to: marker)
        XCTAssertNoThrow(try IsolatedReviewConfiguration(root: root, temporaryDirectory: temp, environment: env))
        // Resume without the route is an ordinary isolated launch: refused, since the root isn't fresh.
        XCTAssertThrowsError(try IsolatedReviewConfiguration(root: root, temporaryDirectory: temp,
                                                             environment: [ReviewTrayRoute.resumeFlag: "1"]))
    }

    func testPlanRefusesAnythingShortOfFullIsolation() throws {
        let (root, id) = try makeRoot(["Fixtures", "CFHome"])
        let review = try IsolatedReviewConfiguration(root: root, temporaryDirectory: temp, environment: route)
        let reviewID = ReviewTrayRoute.reviewBundleID(for: id)
        var env = route
        env["CFFIXED_USER_HOME"] = root.appendingPathComponent("CFHome").path
        env[ReviewTrayRoute.labelKey] = "launch1"

        XCTAssertNil(ReviewTrayRoute.plan(environment: [:], review: review, bundleID: reviewID), "off unless asked")
        XCTAssertEqual(ReviewTrayRoute.plan(environment: env, review: nil, bundleID: reviewID), .failure(.notIsolated))
        XCTAssertEqual(ReviewTrayRoute.plan(environment: env, review: review, bundleID: AppIdentity.bundleID),
                       .failure(.productionIdentity))
        XCTAssertEqual(ReviewTrayRoute.plan(environment: env, review: review, bundleID: nil), .failure(.productionIdentity))
        XCTAssertEqual(ReviewTrayRoute.plan(environment: env, review: review,
                                            bundleID: ReviewTrayRoute.reviewBundleID(for: UUID())),
                       .failure(.productionIdentity), "an identity bound to another root")
        var noHome = env
        noHome["CFFIXED_USER_HOME"] = nil
        XCTAssertEqual(ReviewTrayRoute.plan(environment: noHome, review: review, bundleID: reviewID), .failure(.homeNotRedirected))
        noHome["CFFIXED_USER_HOME"] = NSHomeDirectory()
        XCTAssertEqual(ReviewTrayRoute.plan(environment: noHome, review: review, bundleID: reviewID), .failure(.homeNotRedirected))
        for label in ["", "../x", "Launch1", String(repeating: "a", count: 33), "a b"] {
            var bad = env
            bad[ReviewTrayRoute.labelKey] = label
            XCTAssertEqual(ReviewTrayRoute.plan(environment: bad, review: review, bundleID: reviewID), .failure(.badLabel), label)
        }
        for target in ["../a.txt", "Moved/a.txt", "..", "", "a b.txt"] {
            var bad = env
            bad[ReviewTrayRoute.targetKey] = target
            XCTAssertEqual(ReviewTrayRoute.plan(environment: bad, review: review, bundleID: reviewID), .failure(.badLabel), target)
        }
        var targeted = env
        targeted[ReviewTrayRoute.targetKey] = "a.txt"
        if case .success(let plan) = ReviewTrayRoute.plan(environment: targeted, review: review, bundleID: reviewID) {
            XCTAssertEqual(plan.target, "a.txt")
        } else { XCTFail("a plain target name is accepted") }
        guard case .success(let plan) = ReviewTrayRoute.plan(environment: env, review: review, bundleID: reviewID) else {
            return XCTFail("a fully isolated launch is accepted")
        }
        XCTAssertEqual(plan.label, "launch1")
        XCTAssertFalse(plan.resume)
        XCTAssertNotEqual(reviewID, AppIdentity.bundleID)
        XCTAssertTrue(reviewID.hasPrefix(AppIdentity.bundleID + ".review."))
    }

    func testTrayPathsMustStayInsideFixtures() throws {
        let (root, _) = try makeRoot(["Fixtures"])
        let fixtures = root.appendingPathComponent("Fixtures")
        let inside = fixtures.appendingPathComponent("a.txt").path
        XCTAssertNil(ReviewTrayRoute.validate(paths: [inside], fixtures: fixtures))
        XCTAssertNil(ReviewTrayRoute.validate(paths: [fixtures.appendingPathComponent("Moved/a.txt").path], fixtures: fixtures))
        let outside = [NSHomeDirectory() + "/Desktop/a.txt",
                       fixtures.path + "/../Preferences.plist",
                       fixtures.path,
                       fixtures.path + "-evil/a.txt"]
        for path in outside {
            XCTAssertEqual(ReviewTrayRoute.validate(paths: [inside, path], fixtures: fixtures), .pathOutsideFixtures(path), path)
        }
        // A link inside Fixtures that points out of it is refused.
        let link = fixtures.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: temp)
        let escaped = link.appendingPathComponent("x.txt").path
        XCTAssertEqual(ReviewTrayRoute.validate(paths: [escaped], fixtures: fixtures), .pathOutsideFixtures(escaped))
        // So is a dangling link, which can't be shown to stay inside.
        let dangling = fixtures.appendingPathComponent("dangling")
        try FileManager.default.createSymbolicLink(atPath: dangling.path, withDestinationPath: "/nonexistent/x")
        XCTAssertEqual(ReviewTrayRoute.validate(paths: [dangling.path], fixtures: fixtures), .pathOutsideFixtures(dangling.path))
    }
}
