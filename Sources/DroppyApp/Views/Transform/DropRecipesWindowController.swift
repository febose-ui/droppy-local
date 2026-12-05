import AppKit
import SwiftUI

/// Owns the floating everyday Drop Recipes panel launched from the menu-bar
/// popup. The panel tears down its SwiftUI view tree when closed while the
/// single app-owned `DropRecipeSession` keeps any running job or finished
/// result alive across close and reopen.
@MainActor
final class DropRecipesWindowController: NSObject, NSWindowDelegate {
    static let shared = DropRecipesWindowController()

    let store: DropRecipeStore
    let session: DropRecipeSession
    var onOpenSettings: () -> Void

    private var panel: NSPanel?

    init(
        store: DropRecipeStore? = nil,
        session: DropRecipeSession? = nil,
        onOpenSettings: @escaping () -> Void = {
            NotificationCenter.default.post(name: .droppyOpenSettings, object: SettingsRoute.converter)
        }
    ) {
        let resolvedStore = store ?? .shared
        self.store = resolvedStore
        self.session = session ?? .shared
        self.onOpenSettings = onOpenSettings
        super.init()
    }

    var isVisible: Bool {
        panel?.isVisible == true
    }

    func makeRootView() -> DropRecipesQuickView {
        DropRecipesQuickView(
            store: store,
            session: session,
            onOpenSettings: onOpenSettings
        )
    }

    func show(activate: Bool = true) {
        if panel == nil {
            let frame = NSRect(x: 0, y: 0, width: 420, height: 520)
            let created = NSPanel(
                contentRect: frame,
                styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            created.isReleasedWhenClosed = false
            created.title = L10n.s("Drop Recipes")
            created.titleVisibility = .hidden
            created.titlebarAppearsTransparent = true
            created.isMovableByWindowBackground = true
            created.appearance = NSAppearance(named: .darkAqua)
            created.backgroundColor = NSColor(srgbRed: 0.094, green: 0.094, blue: 0.094, alpha: 1)
            created.minSize = NSSize(width: 360, height: 380)
            created.level = .floating
            created.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            created.delegate = self
            created.center()
            panel = created
        }
        panel?.contentViewController = NSHostingController(rootView: makeRootView())
        if activate {
            panel?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            panel?.orderFrontRegardless()
        }
    }

    func close() {
        guard let panel else { return }
        panel.performClose(nil)
        // Headless/offscreen panels may not fire windowWillClose synchronously.
        if self.panel != nil && !panel.isVisible {
            tearDownPanel()
        }
    }

    func windowWillClose(_ notification: Notification) {
        tearDownPanel()
    }

    private func tearDownPanel() {
        panel?.contentViewController = nil
        panel = nil
    }
}

/// Compact everyday surface for staging, previewing, running, and revealing
/// saved Drop Recipes without opening Settings. Settings → Converter remains
/// the recipe editor.
struct DropRecipesQuickView: View {
    @ObservedObject var store: DropRecipeStore
    @ObservedObject var session: DropRecipeSession
    @ObservedObject private var l10n = L10n.shared
    let onOpenSettings: () -> Void

    @State private var isDropTargeted = false
    @State private var selectedValidationIssues: [DropRecipe.ValidationIssue] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().opacity(0.25)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 14) {
                    content
                }
                .padding(16)
            }
        }
        .foregroundStyle(DroppyUI.text)
        .background(SettingsMetrics.background)
        .frame(minWidth: 360, minHeight: 380)
        .id(l10n.revision)
        .preferredColorScheme(.dark)
        .task(id: session.selectedRecipe) {
            guard let recipe = session.selectedRecipe else {
                selectedValidationIssues = []
                return
            }
            let issues = await Task.detached(priority: .userInitiated) {
                recipe.validationIssues()
            }.value
            if !Task.isCancelled {
                selectedValidationIssues = issues
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "wand.and.stars")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(DroppyUI.mint)
                .frame(width: 34, height: 34)
                .background(DroppyUI.mint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.s("Drop Recipes"))
                    .font(.system(size: 15, weight: .semibold))
                Text(L10n.s("Run saved image batches without opening Settings."))
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsMetrics.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Button(action: onOpenSettings) {
                Label(L10n.s("Edit Recipes…"), systemImage: "slider.horizontal.3")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(L10n.s("Open Drop Recipes in Settings"))
            .accessibilityLabel(L10n.s("Edit recipes in Settings"))
        }
        .padding(.horizontal, 16)
        .padding(.top, 28)
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private var content: some View {
        switch session.phase {
        case .running(let job):
            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.s("Active job"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(SettingsMetrics.secondary)
                    .textCase(.uppercase)
                DropRecipeRunningCard(
                    job: job,
                    differsFromSelection: session.activeJobDiffersFromSelection,
                    onCancel: { session.cancelRun() }
                )
            }

        case .finished(let summary):
            DropRecipeSummaryCard(
                summary: summary,
                compact: true,
                onReveal: { session.revealSucceededOutputs() },
                onDone: { session.clearBatch() }
            )

        case .idle:
            if let warning = store.loadWarning {
                warningBanner(warning)
            }
            if let recipe = session.selectedRecipe {
                recipeSelectorCard(recipe)
                if let plan = session.plan {
                    DropRecipePreviewCard(
                        plan: plan,
                        drift: session.stagedDrift,
                        compact: true,
                        onOpenEditor: onOpenSettings,
                        onApplySelected: { session.applySelectedRecipeToStagedBatch() },
                        onClear: { session.clearBatch() },
                        onRun: { session.startRun() }
                    )
                } else if !recipe.hasDestinationPath || !selectedValidationIssues.isEmpty {
                    setupGuidanceCard(recipe: recipe, issues: selectedValidationIssues)
                }
                DropRecipeDropZone(
                    recipeName: recipe.name,
                    compact: true,
                    isTargeted: $isDropTargeted,
                    onDropURLs: { session.stageFiles($0) },
                    onChooseFiles: { session.chooseInputFiles() }
                )
            } else {
                emptyGuidanceCard
                if let plan = session.plan {
                    DropRecipePreviewCard(
                        plan: plan,
                        drift: session.stagedDrift,
                        compact: true,
                        onOpenEditor: onOpenSettings,
                        onApplySelected: { session.applySelectedRecipeToStagedBatch() },
                        onClear: { session.clearBatch() },
                        onRun: { session.startRun() }
                    )
                }
            }
        }
    }

    private func warningBanner(_ warning: String) -> some View {
        SCard {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(DroppyUI.amber)
                Text(warning)
                    .font(.system(size: 11.5))
                    .foregroundStyle(DroppyUI.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func recipeSelectorCard(_ recipe: DropRecipe) -> some View {
        SCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(L10n.s("Recipe"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(SettingsMetrics.secondary)
                    Picker(L10n.s("Recipe"), selection: Binding(
                        get: { store.selectedID ?? store.recipes.first?.id },
                        set: { session.selectRecipe($0) }
                    )) {
                        ForEach(store.recipes) { item in
                            Text(item.name).tag(Optional(item.id))
                        }
                    }
                    .labelsHidden()
                    .accessibilityLabel(L10n.s("Selected recipe"))
                    Spacer(minLength: 4)
                }

                HStack(spacing: 6) {
                    Text(recipe.shortSummary)
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsMetrics.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let dest = recipe.destinationURL {
                        Label(dest.lastPathComponent, systemImage: "folder")
                            .font(.system(size: 11))
                            .foregroundStyle(SettingsMetrics.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(dest.path)
                    } else {
                        Text(L10n.s("Not selected"))
                            .font(.system(size: 11))
                            .foregroundStyle(DroppyUI.amber)
                    }
                }
            }
            .padding(12)
        }
    }

    private func setupGuidanceCard(recipe: DropRecipe, issues: [DropRecipe.ValidationIssue]) -> some View {
        SCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "folder.badge.gearshape")
                        .font(.system(size: 13))
                        .foregroundStyle(DroppyUI.amber)
                    Text(recipe.hasDestinationPath
                         ? L10n.s("Destination needs attention")
                         : L10n.s("Choose a destination folder to get started"))
                        .font(.system(size: 12.5, weight: .semibold))
                }

                if !recipe.hasDestinationPath {
                    Text(L10n.s("Set an output folder in Settings → Converter once. Then drop or pick screenshots here to preview names and export copies safely."))
                        .font(.system(size: 11))
                        .foregroundStyle(SettingsMetrics.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(issues, id: \.self) { issue in
                        Text(issue.message)
                            .font(.system(size: 11))
                            .foregroundStyle(DroppyUI.amber)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Button(L10n.s("Open Recipe Editor…"), action: onOpenSettings)
                    .buttonStyle(.borderedProminent)
                    .tint(DroppyUI.mint)
                    .controlSize(.small)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var emptyGuidanceCard: some View {
        SCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 13))
                        .foregroundStyle(DroppyUI.mint)
                    Text(L10n.s("Create your first Drop Recipe"))
                        .font(.system(size: 12.5, weight: .semibold))
                }
                Text(L10n.s("Save your resize limit, output format, suffix, and destination folder in Settings → Converter, then run batches here anytime."))
                    .font(.system(size: 11))
                    .foregroundStyle(SettingsMetrics.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(L10n.s("Open Recipe Editor…"), action: onOpenSettings)
                    .buttonStyle(.borderedProminent)
                    .tint(DroppyUI.mint)
                    .controlSize(.small)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
