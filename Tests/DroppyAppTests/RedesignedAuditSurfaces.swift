import SwiftUI
import XCTest
@testable import DroppyApp

/// Exercise populated quotas and the file transform picker in both audits.
/// The existing recipe-runner case covers the separate Drop Recipes view.
@MainActor
enum RedesignedAuditSurfaces {
    static func make(in test: XCTestCase) throws -> [(String, AnyView, CGSize)] {
        let now = Date()
        let accounts = ["Codex", "Codex", "Claude"].enumerated().map { index, provider in
            CLIProxyAccountLimit(id: "fixture-\(index)", authIndex: nil, rawName: "",
                displayName: "Sample \(index)", provider: provider, plan: "Plus", status: .active,
                windows: [
                    CLIProxyLimitWindow(id: "short", label: "5h limit", remainingFraction: 0.1,
                                        resetAt: now.addingTimeInterval(600), remainingSeconds: 600),
                    CLIProxyLimitWindow(id: "long", label: "7d limit", remainingFraction: 0.7,
                                        resetAt: now.addingTimeInterval(3600), remainingSeconds: 3600)
                ], quotaError: nil)
        }
        let proxy = CLIProxyStore.preview(snapshot: CLIProxySnapshot(fetchedAt: now,
            baseURL: CLIProxySettings.defaultBaseURL, accounts: accounts, proxyRequests: nil, proxyTokens: nil))
        let report = UsageReport.empty(window: .today)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Audit-\(UUID().uuidString).txt")
        try Data("fixture".utf8).write(to: url)
        test.addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return [
            ("usage-groups", AnyView(IslandUsageView(cliProxy: proxy, previewReport: report)),
             CGSize(width: 400, height: 380)),
            ("settings-quotas", AnyView(SettingsUsagePane(cliProxy: proxy, previewReport: report)
                .environmentObject(SettingsModel())), CGSize(width: 704, height: 900)),
            ("transform-sheet", AnyView(TransformSheet(urls: [url], onClose: {})), CGSize(width: 480, height: 560))
        ]
    }
}
