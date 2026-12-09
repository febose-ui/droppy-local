import AppKit
import SwiftUI

/// Consolidated local usage dashboard inside Settings: live CLIProxyAPI
/// account quota limits, AI token consumption, agent laps, and Droppy workspace totals.
struct SettingsUsagePane: View {
    @EnvironmentObject var model: SettingsModel
    @ObservedObject var cliProxy: CLIProxyStore
    @State var window: UsageWindow = .sevenDays
    @State var report: UsageReport
    @State var isLoading: Bool
    @State var showAllModels = false
    @State var showAllProjects = false
    @State var managementKeyDraft = ""
    @State var urlDraft: String
    let previewReport: UsageReport?

    @MainActor
    init(
        store: DroppyStore? = nil,
        cliProxy: CLIProxyStore? = nil,
        previewReport: UsageReport? = nil
    ) {
        let resolvedProxy = cliProxy ?? .shared
        self.previewReport = previewReport
        self.cliProxy = resolvedProxy
        self.notesProvider = { store?.notes ?? [] }
        _report = State(initialValue: previewReport ?? .empty(window: .sevenDays))
        _isLoading = State(initialValue: previewReport == nil)
        _urlDraft = State(initialValue: resolvedProxy.baseURL)
    }

    let notesProvider: @MainActor () -> [IslandNote]

    var body: some View {
        SPage {
            SHero(route: .usage, subtitle: L10n.s("Account limits, tokens, and local activity on this Mac"))

            toolbarRow

            accountLimitsSection
            overviewSection
            agentsSection
            modelsSection
            projectsSection
            workspaceSection
            footnote
        }
        .task(id: window) {
            guard previewReport == nil else { return }
            async let refreshReport: Void = reload(window: window)
            async let refreshProxy: Void = cliProxy.refreshIfConfigured()
            _ = await (refreshReport, refreshProxy)
        }
    }

    // MARK: - Controls

    var toolbarRow: some View {
        HStack(spacing: 8) {
            Picker(L10n.s("Time range"), selection: $window) {
                ForEach(UsageWindow.allCases) { option in
                    Text(L10n.s(option.rawValue)).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 340)

            Spacer(minLength: 8)

            if isLoading || cliProxy.isLoading {
                ProgressView()
                    .controlSize(.small)
            }

            Button {
                guard previewReport == nil else { return }
                Task {
                    async let refreshReport: Void = reload(window: window)
                    async let refreshProxy: Void = cliProxy.refreshIfConfigured()
                    _ = await (refreshReport, refreshProxy)
                }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(DroppyUI.emphasisFont(.semibold))
                    .frame(width: 28, height: 26)
                    .background(SettingsMetrics.chip, in: RoundedRectangle(cornerRadius: SettingsMetrics.chipRadius, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isLoading || cliProxy.isLoading || previewReport != nil)
            .help(L10n.s("Refresh usage"))
            .accessibilityLabel(L10n.s("Refresh usage"))

            Button {
                let text = UsageFormatting.markdown(report, accountLimits: cliProxy.snapshot)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                model.show(L10n.s("Usage report copied"))
            } label: {
                Label(L10n.s("Copy report"), systemImage: "doc.on.doc")
                    .font(DroppyUI.emphasisFont(.medium))
                    .padding(.horizontal, DroppyUI.Space.m)
                    .frame(height: 26)
                    .background(SettingsMetrics.chip, in: RoundedRectangle(cornerRadius: SettingsMetrics.chipRadius, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(L10n.s("Copy a Markdown summary without local file paths"))
        }
        .padding(.bottom, DroppyUI.Space.xl)
    }
}
