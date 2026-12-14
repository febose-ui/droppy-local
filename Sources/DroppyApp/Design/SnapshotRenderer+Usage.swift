import SwiftUI

extension SnapshotRenderer {
    enum UsageScene: String, CaseIterable {
        case disconnected, stopped, loading, empty, exhausted, failed, offline, many, longName

        @MainActor func store(now: Date) -> CLIProxyStore {
            switch self {
            case .disconnected: return .preview(snapshot: nil, hasKey: false)
            case .stopped: return .preview(snapshot: nil, error: .unreachable("localhost"))
            case .loading: return .preview(snapshot: nil, loading: true)
            default: break
            }
            let count = self == .many ? 500 : self == .empty ? 0 : 1
            let accounts = (0..<count).map { index in
                CLIProxyAccountLimit(
                    id: "sample-\(index)", authIndex: nil, rawName: "",
                    displayName: self == .longName ? String(repeating: "Design Studio North ", count: 6) : "Workspace \(index + 1)",
                    provider: index.isMultiple(of: 2) ? "Codex" : "Claude",
                    plan: "Team", status: .active, windows: [
                        CLIProxyLimitWindow(id: "weekly", label: "7d limit", remainingFraction: self == .exhausted ? 0 : 0.6,
                                            resetAt: now.addingTimeInterval(7200), remainingSeconds: 7200)
                    ], quotaError: nil)
            }
            let error: CLIProxyError? = switch self {
            case .failed: .unexpectedResponse
            case .offline: .unreachable(L10n.s("Offline"))
            default: nil
            }
            let snapshot = CLIProxySnapshot(fetchedAt: error == nil ? now : now.addingTimeInterval(-3600),
                                            baseURL: CLIProxySettings.defaultBaseURL, accounts: accounts,
                                            proxyRequests: nil, proxyTokens: nil)
            return .preview(snapshot: snapshot, error: error)
        }
    }

    static func renderUsageStates(to url: URL) {
        let now = SnapshotRenderer.fixtureNow
        for state in UsageScene.allCases {
            let proxy = state.store(now: now)
            let size = CGSize(width: ShelfMetrics.schoolWidth, height: IslandPageMetrics.totalHeight + 32)
            render(
                IslandUsageView(cliProxy: proxy, previewReport: .empty(window: .today))
                    .padding(.horizontal, ShelfMetrics.schoolInset).padding(.vertical, 16)
                    .frame(width: size.width, height: size.height).background(Color.black),
                size: size, to: url.appendingPathComponent("usage-\(state.rawValue).png")
            )
            render(
                SettingsUsagePane(cliProxy: proxy, previewReport: .empty(window: .sevenDays))
                    .environmentObject(SettingsModel()).background(SettingsMetrics.background),
                size: CGSize(width: 704, height: 900), colorScheme: .dark,
                to: url.appendingPathComponent("settings-usage-\(state.rawValue).png")
            )
        }
    }
}
