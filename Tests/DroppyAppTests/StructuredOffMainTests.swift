import XCTest
@testable import DroppyApp

final class StructuredOffMainTests: XCTestCase {
    @MainActor
    func testImmediateWorkRunsOffTheMainActorAndReturnsInOrder() async {
        let mainBefore = pthread_main_np() != 0
        let ranOnMain = await StructuredOffMain.immediate(priority: .userInitiated) {
            pthread_main_np() != 0
        }
        let mainAfter = pthread_main_np() != 0
        XCTAssertTrue(mainBefore)
        XCTAssertFalse(ranOnMain, "migrated CPU work must not occupy the main actor")
        XCTAssertTrue(mainAfter)
    }

    func testThrowingImmediateWorkPropagatesItsError() async {
        struct Probe: Error {}
        do {
            _ = try await StructuredOffMain.immediate(priority: .userInitiated) { () throws -> Int in
                throw Probe()
            }
            XCTFail("the throwing operation must propagate")
        } catch is Probe {
            // Expected.
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }
}
