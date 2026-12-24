import AppKit
import CryptoKit
import SwiftUI

/// Owns the floating everyday Drop Recipes panel launched from the menu-bar
/// popup. The panel tears down its SwiftUI view tree when closed while the
/// single app-owned `DropRecipeSession` keeps any running job or finished
/// result alive across close and reopen, and `DropRecipeHistoryStore` persists
/// bounded Recent Batches across full app relaunches.
@MainActor
final class DropRecipesWindowController: NSObject, NSWindowDelegate {
    static let shared = DropRecipesWindowController()

    let store: DropRecipeStore
    let session: DropRecipeSession
    let historyStore: DropRecipeHistoryStore
    var onOpenSettings: () -> Void

    private var panel: NSPanel?
    private var requestedInitialTab: DropRecipesQuickView.Tab = .run
    private var requestedExpandedBatchID: UUID?

    init(
        store: DropRecipeStore? = nil,
        session: DropRecipeSession? = nil,
        historyStore: DropRecipeHistoryStore? = nil,
        onOpenSettings: @escaping () -> Void = {
            NotificationCenter.default.post(name: .droppyOpenSettings, object: SettingsRoute.converter)
        }
    ) {
        let resolvedStore = store ?? .shared
        let resolvedSession = session ?? .shared
        self.store = resolvedStore
        self.session = resolvedSession
        self.historyStore = historyStore ?? resolvedSession.historyStore
        self.onOpenSettings = onOpenSettings
        super.init()
    }

    var isVisible: Bool {
        panel?.isVisible == true
    }

    func makeRootView(initialTab: DropRecipesQuickView.Tab = .run, initialExpandedBatchID: UUID? = nil) -> DropRecipesQuickView {
        DropRecipesQuickView(
            store: store,
            session: session,
            historyStore: historyStore,
            initialTab: initialTab,
            initialExpandedBatchID: initialExpandedBatchID,
            onOpenSettings: onOpenSettings,
            onClose: { [weak self] in self?.close() }
        )
    }

    func show(activate: Bool = true) {
        prepare()
        if activate {
            panel?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            panel?.orderFrontRegardless()
        }
    }

    /// Creates the panel and attaches the root SwiftUI view without ordering
    /// it on screen so lifecycle tests can exercise close and teardown offline.
    func prepare() {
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
            created.titlebarSeparatorStyle = .none
            created.isMovableByWindowBackground = true
            created.appearance = NSAppearance(named: .darkAqua)
            created.backgroundColor = NSColor(srgbRed: 0.094, green: 0.094, blue: 0.094, alpha: 1)
            created.minSize = NSSize(width: 360, height: 380)
            created.level = .floating
            created.tabbingMode = .disallowed
            created.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            created.delegate = self
            created.center()
            panel = created
        }
        let root = makeRootView(initialTab: requestedInitialTab, initialExpandedBatchID: requestedExpandedBatchID)
        requestedInitialTab = .run
        requestedExpandedBatchID = nil
        panel?.contentViewController = NSHostingController(rootView: root)
    }

    /// Opens the exact durable Recent batch when it is still represented in the
    /// bounded archive; returns false rather than opening a misleading fallback.
    @discardableResult
    func showRecentBatch(_ id: UUID, activate: Bool = true) -> Task<Bool, Never> {
        Task { @MainActor in
            await historyStore.ensureLoaded()
            guard historyStore.batches.contains(where: { $0.id == id }) else { return false }
            requestedInitialTab = .recent
            requestedExpandedBatchID = id
            show(activate: activate)
            return true
        }
    }

    func close() {
        guard let panel else { return }
        panel.performClose(nil)
        if self.panel != nil && !panel.isVisible {
            tearDownPanel()
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSPanel === panel else { return }
        tearDownPanel()
    }

    private func tearDownPanel() {
        let existing = panel
        panel = nil
        existing?.delegate = nil
        existing?.contentViewController = nil
    }
}
