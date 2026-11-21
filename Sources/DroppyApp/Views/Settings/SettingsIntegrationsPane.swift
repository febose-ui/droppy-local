import AppKit
import SwiftUI

/// Settings page for Area 11. The lead registers this view against a new
/// `SettingsRoute`; it is intentionally self-contained and off by default.
struct IntegrationsPane: View {
    @AppStorage(IntegrationSettings.mcpEnabledKey, store: .droppy) private var enabled = false
    @ObservedObject private var server = MCPServer.shared

    var body: some View {
        SPage {
            header
            SSection(title: "Local MCP server", subtitle: "Your Mac, your approval") {
                SCard {
                    SToggleRow("Enable local MCP server", key: IntegrationSettings.mcpEnabledKey, on: false,
                               subtitle: "Off by default. Start the server only when you need it.",
                               help: "A small JSON-RPC server for local tools. It never connects to the internet.",
                               symbol: "network")
                    if enabled && server.isRunning {
                        SRow(title: "Address", subtitle: "Loopback only") {
                            Text(server.port.map { "127.0.0.1:\($0)" } ?? "Not listening")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(SettingsMetrics.secondary)
                                .textSelection(.enabled)
                        }
                        SRow(title: "Session token", subtitle: "New on every launch · never saved") {
                            HStack(spacing: 8) {
                                Text(server.token ?? "—")
                                    .font(.system(size: 10, design: .monospaced))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .foregroundStyle(SettingsMetrics.secondary)
                                    .textSelection(.enabled)
                                Button {
                                    if let token = server.token {
                                        AppRuntime.clipboard.clearContents()
                                        AppRuntime.clipboard.setString(token, forType: .string)
                                    }
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                        .font(.system(size: 11))
                                }
                                .buttonStyle(.plain)
                                .help("Copy session token")
                                .accessibilityLabel("Copy session token")
                            }
                        }
                    }
                }
                Text("The server binds only to 127.0.0.1 and accepts a request only with this token. "
                     + "Every tool that changes something — adding tray files, copying a clip or starting a timer — "
                     + "waits for your approval in the notch. Reads need no approval. The token stays in memory and is never logged.")
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsMetrics.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
            }

            SSection(title: "Other integrations", subtitle: "Always available, no account needed") {
                SCard {
                    SRow(title: "URL scheme", subtitle: "droppy-local://open, /add or /copy",
                         help: "Open the island or Settings, open a page, add local files to the tray, or copy text.",
                         symbol: "link")
                        { EmptyView() }
                    SRow(title: "Finder Service", subtitle: IntegrationServiceConfiguration.serviceMenuItem,
                         help: "Right-click files in Finder and choose Quick Actions. Files go to the Droppy Local tray.",
                         symbol: "folder.badge.gearshape")
                        { EmptyView() }
                }
                Text("Nothing here signs in to a service or sends data off this Mac.")
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsMetrics.secondary)
                    .padding(.horizontal, 10)
            }
        }
        .onAppear {
            if enabled { server.startIfEnabled() } else { server.stop() }
        }
        .onChange(of: enabled) { _, newValue in
            if newValue { server.start() } else { server.stop() }
        }
    }

    private var header: some View {
        VStack(spacing: 0) {
            Image(systemName: "network")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(DroppyUI.accent)
                .frame(width: 64, height: 64)
                .background(SettingsMetrics.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            Text("Integrations")
                .font(.system(size: 24, weight: .bold))
                .padding(.top, 13)
            Text("Local ways into your notch")
                .font(.system(size: 13))
                .foregroundStyle(SettingsMetrics.secondary)
                .padding(.top, 5)
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 60)
    }
}
