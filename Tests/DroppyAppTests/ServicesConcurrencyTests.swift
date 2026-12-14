import XCTest
@testable import DroppyApp

/// Concurrent stress coverage for service boundaries that finish on several
/// provider/system queues before publishing one ordered result.
@MainActor
final class ServicesConcurrencyTests: XCTestCase {
    func testDropLoadsSurviveOneThousandConcurrentCompletionsInOrder() async {
        let batches = 250
        let width = 4
        var starts: [[(Int, @Sendable (URL?) -> Void)]] = []
        starts.reserveCapacity(batches)
        let loaded = expectation(description: "all drop loads finished")
        loaded.expectedFulfillmentCount = batches

        for batch in 0..<batches {
            var batchStarts: [(Int, @Sendable (URL?) -> Void)] = []
            DropLoads.urls(count: width, start: { index, finish in
                batchStarts.append((index, finish))
            }, completion: { urls in
                XCTAssertEqual(urls, (0..<width).map { URL(fileURLWithPath: "/drop/\(batch)/\($0).txt") })
                loaded.fulfill()
            })
            starts.append(batchStarts)
        }

        let pending = starts.enumerated().flatMap { batch, batchStarts in
            batchStarts.map { (batch, $0.0, $0.1) }
        }
        XCTAssertEqual(pending.count, 1_000)
        DispatchQueue.concurrentPerform(iterations: pending.count) { index in
            let (batch, slot, finish) = pending[index]
            finish(URL(fileURLWithPath: "/drop/\(batch)/\(slot).txt"))
        }
        await fulfillment(of: [loaded], timeout: 10)
    }

    func testNoteCaptureFinishesManyInterleavedProviderLoads() async {
        let rounds = 100
        let loaded = expectation(description: "all note loads finished")
        loaded.expectedFulfillmentCount = rounds
        for round in 0..<rounds {
            let providers = [
                NSItemProvider(object: "note \(round)" as NSString),
                NSItemProvider(object: URL(string: "https://example.com/\(round)")! as NSURL),
            ]
            NoteCapture.load(providers) { draft in
                XCTAssertNotNil(draft)
                loaded.fulfill()
            }
        }
        await fulfillment(of: [loaded], timeout: 10)
    }

    func testLocalizationLookupSurvivesConcurrentOverrideSwitches() async {
        let key = "Settings"
        await withTaskGroup(of: Void.self) { group in
            for worker in 0..<8 {
                group.addTask {
                    if worker == 0 {
                        for round in 0..<125 {
                            L10n.applyOverride(round.isMultiple(of: 2) ? "pt-PT" : "en")
                        }
                    } else {
                        for _ in 0..<125 { _ = L10n.s(key) }
                    }
                }
            }
        }
        L10n.applyOverride(nil)
        XCTAssertEqual(L10n.overrideLocale, nil)
    }

    func testHangFormattingAndRecordingOwnershipSurviveConcurrentAccess() async {
        DispatchQueue.concurrentPerform(iterations: 1_000) { index in
            _ = HangStackRecorder.format(duration: Double(index) / 1000, frames: ["frame \(index)"])
            ScreenRecordingReader.ownsPubliclyStoppableStream = index.isMultiple(of: 2)
            _ = ScreenRecordingReader.ownsPubliclyStoppableStream
        }
        ScreenRecordingReader.ownsPubliclyStoppableStream = false
        XCTAssertFalse(ScreenRecordingReader.ownsPubliclyStoppableStream)
    }
}
