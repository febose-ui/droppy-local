import AppKit
import SwiftUI

/// Settings page for Area 11. The lead registers this view against a new
/// `SettingsRoute`; it is intentionally self-contained and off by default.
struct IntegrationsPane: View {
    @AppStorage(IntegrationSettings.mcpEnabledKey, store: .droppy) private var enabled = false
    @ObservedObject private var server = MCPServer.shared

    var body: some View {
        SPage {
            SHero(route: .integrations, subtitle: L10n.s("Local ways into your notch"))

            SSection(title: L10n.s("Local MCP server"), subtitle: L10n.s("Your Mac, your approval")) {
                SCard {
                    SToggleRow(L10n.s("Enable local MCP server"), key: IntegrationSettings.mcpEnabledKey, on: false,
                               subtitle: toggleSubtitle,
                               help: L10n.s("A small JSON-RPC server for local tools. It never connects to the internet."),
                               symbol: "network")
                    if enabled && server.isRunning {
                        SRow(title: L10n.s("Address"), subtitle: L10n.s("Loopback only")) {
                            Text(server.port.map { "127.0.0.1:\($0)" } ?? L10n.s("Not listening"))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(SettingsMetrics.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(maxWidth: 190, alignment: .trailing)
                                .textSelection(.enabled)
                                .help(server.port.map { "127.0.0.1:\($0)" } ?? L10n.s("Not listening"))
                        }
                        SRow(title: L10n.s("Session token"), subtitle: L10n.s("New on every launch · never saved")) {
                            HStack(spacing: 6) {
                                Text(server.token ?? "—")
                                    .font(.system(size: 10, design: .monospaced))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .frame(maxWidth: 220, alignment: .trailing)
                                    .foregroundStyle(SettingsMetrics.secondary)
                                    .textSelection(.enabled)
                                    .help(server.token ?? L10n.s("Not listening"))
                                    .accessibilityLabel(L10n.s("Session token"))
                                    .accessibilityValue(server.token ?? "—")
                                Button {
                                    if let token = server.token {
                                        AppRuntime.clipboard.clearContents()
                                        AppRuntime.clipboard.setString(token, forType: .string)
                                    }
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                        .font(.system(size: 11))
                                        .frame(width: 24, height: 24)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(server.token == nil)
                                .help(L10n.s("Copy session token"))
                                .accessibilityLabel(L10n.s("Copy session token"))
                            }
                        }
                    }
                }
                Text(L10n.s("The server binds only to 127.0.0.1 and accepts a request only with this token. Every tool that changes something — adding basket files, copying a clip or starting a timer — waits for your approval in a small floating panel on screen. Reads need no approval. The token stays in memory and is never logged."))
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsMetrics.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
            }

            SSection(title: L10n.s("Other integrations"), subtitle: L10n.s("Always available, no account needed")) {
                SCard {
                    SRow(title: L10n.s("URL scheme"), subtitle: L10n.s("droppy-local://open, /add or /copy"),
                         help: L10n.s("Open the island or Settings, open a page, park local files in the Basket, or copy text."),
                         symbol: "link")
                        { EmptyView() }
                    SRow(title: L10n.s("Finder Service"), subtitle: L10n.s(IntegrationServiceConfiguration.serviceMenuItem),
                         help: L10n.s("Right-click files in Finder and choose Quick Actions. Files park in the Droppy Local Basket."),
                         symbol: "folder.badge.gearshape")
                        { EmptyView() }
                }
                Text(L10n.s("Nothing here signs in to a service or sends data off this Mac."))
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsMetrics.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
            }
        }
        .onAppear {
            if MCPServer.shouldStopOnPaneAppear(enabled: enabled,
                                                hasStdioSession: server.isStdioSession) {
                server.stop()
            } else if enabled {
                server.startIfEnabled()
            }
        }
        .onChange(of: enabled) { _, newValue in
            if newValue { server.start() } else { server.stop() }
        }
    }

    /// The switch's subtitle reports the live loopback state instead of
    /// repeating the "off by default" line after it is already on.
    private var toggleSubtitle: String {
        guard enabled else { return L10n.s("Off by default. Start the server only when you need it.") }
        return L10n.s(server.isRunning ? "Droppy is listening" : "Droppy isn't listening")
    }
}
