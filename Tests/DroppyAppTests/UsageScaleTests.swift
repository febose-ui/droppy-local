import AppKit
import SwiftUI
import XCTest
@testable import DroppyApp

@MainActor
final class UsageScaleTests: XCTestCase {
    func testManyAccountRefreshAndFirstFrames() async throws {
        let count = 120
        let files = (0..<count).map { index -> [String: Any] in
            ["name": "sample-\(index).json", "provider": "claude",
             "auth_index": "sample-\(index)", "supports_quota": true, "status": "active"]
        }
        let auth = try JSONSerialization.data(withJSONObject: ["files": files])
        let client = CLIProxyClient { request in
            let url = try XCTUnwrap(request.url)
            let payload: Data
            switch url.path {
            case "/v0/management/auth-files": payload = auth
            case "/v0/management/quota/providers":
                payload = Data(#"{"supported_providers":["claude"]}"#.utf8)
            case "/v0/management/quota/fetch":
                payload = Data(#"{"daily_quota_remaining_percent":50}"#.utf8)
            case "/v0/management/usage-queue": payload = Data("{}".utf8)
            default: throw CLIProxyError.unexpectedResponse
            }
            return (payload, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let store = CLIProxyStore(client: client, keychainLoad: { "fixture" }, cacheDefaults: nil)
        var updates = 0
        let observer = store.$snapshot.compactMap { $0 }.sink { _ in updates += 1 }
        defer { observer.cancel() }
        await store.refreshIfConfigured(force: false)
        XCTAssertNil(store.snapshot)
        let start = CACurrentMediaTime()
        await store.refreshIfConfigured(force: true)
        let elapsed = (CACurrentMediaTime() - start) * 1000
        let snapshot = try XCTUnwrap(store.snapshot)
        XCTAssertEqual(snapshot.accounts.count, count)
        XCTAssertEqual(store.completedFetchCount, count)
        XCTAssertGreaterThan(updates, 2, "large sweeps must still publish intermediate progress")
        XCTAssertLessThanOrEqual(updates, 26, "initial + at most 24 batches + final usage totals")
        XCTAssertTrue(store.loadingAccountIDs.isEmpty)
        XCTAssertTrue(snapshot.accounts.allSatisfy { $0.windows.first?.remainingPercent == 50 })
        let report = UsageReport.empty(window: .today)
        let model = SettingsModel()
        func render<V: View>(_ root: V, width: CGFloat, height: CGFloat) -> Double {
            let time = CACurrentMediaTime()
            let host = NSHostingView(rootView: root.environmentObject(model).frame(width: width, height: height))
            host.frame = NSRect(x: 0, y: 0, width: width, height: height)
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            return (CACurrentMediaTime() - time) * 1000
        }
        _ = render(Text("Warm"), width: 400, height: 300)
        let island = render(IslandUsageView(cliProxy: store, previewReport: report), width: 400, height: 380)
        let settings = render(SettingsUsagePane(cliProxy: store, previewReport: report), width: 704, height: 900)
        print("USAGE_SCALE accounts=\(count) updates=\(updates) refresh_ms=\(elapsed) island_ms=\(island) settings_ms=\(settings)")
    }
}
