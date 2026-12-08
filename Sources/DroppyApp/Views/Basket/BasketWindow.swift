import AppKit
import SwiftUI

/// Counts direction changes of a dragged pointer. A shake is three quick
/// reversals, each travelling at least `minimumTravel` points.
struct ShakeDetector {
    var minimumTravel: CGFloat
    var requiredReversals = 3
    var window: TimeInterval = 0.6

    private var extreme: CGFloat?
    private var direction: CGFloat = 0
    private var reversals: [TimeInterval] = []

    init(minimumTravel: CGFloat) {
        self.minimumTravel = minimumTravel
    }

    /// Basket pane's Shake sensitivity, Gentle through Strong.
    static let sensitivityLabels = [L10n.s("Gentle"), L10n.s("Soft"), L10n.s("Balanced"), L10n.s("Firm"), L10n.s("Strong")]

    /// The pane's label must clamp like `travel` does. A saved value outside
    /// 0...4 (an older build, or an imported settings file) must not trap when
    /// the Basket pane draws its sensitivity chip.
    static func sensitivityLabel(for level: Int) -> String {
        sensitivityLabels[min(max(level, 0), sensitivityLabels.count - 1)]
    }

    static func travel(forSensitivity level: Int) -> CGFloat {
        [25, 40, 60, 90, 130][min(max(level, 0), 4)]
    }

    mutating func reset() {
        extreme = nil
        direction = 0
        reversals.removeAll()
    }

    /// True on the sample that completes a shake.
    mutating func feed(x: CGFloat, at time: TimeInterval) -> Bool {
        guard let last = extreme else {
            extreme = x
            return false
        }
        let delta = x - last
        guard delta != 0 else { return false }
        let heading: CGFloat = delta > 0 ? 1 : -1

        if direction == 0 {
            if abs(delta) >= minimumTravel {
                direction = heading
                extreme = x
            }
            return false
        }
        if heading == direction {
            extreme = x
            return false
        }
        guard abs(delta) >= minimumTravel else { return false }

        direction = heading
        extreme = x
        reversals.append(time)
        reversals.removeAll { time - $0 > window }
        guard reversals.count >= requiredReversals else { return false }
        reset()
        return true
    }
}

/// Which basket a shake should bring up.
enum BasketSlots {
    static let maximum = 4

    /// A slot's persisted list and private-copies folder, shared with
    /// `BasketDelivery` so both agree on where a slot lives.
    static func storeKey(forSlot slot: Int) -> String { "basket.slot\(slot).v1" }
    static func copiesFolderName(forSlot slot: Int) -> String { "BasketCopies\(slot)" }

    static func choose(visible: Set<Int>, filled: Set<Int>, multi: Bool) -> Int {
        guard multi else { return 0 }
        if let empty = visible.sorted().first(where: { !filled.contains($0) }) { return empty }
        if let parked = filled.subtracting(visible).min() { return parked }
        if let free = (0..<maximum).first(where: { !visible.contains($0) }) { return free }
        return visible.max() ?? 0
    }

    /// The stable user-facing name of one logical slot. Slots are one-based in
    /// copy because users never see the persisted zero-based key.
    static func label(forSlot slot: Int) -> String {
        L10n.f("Basket %lld", slot + 1)
    }
}

@MainActor
final class BasketModel: ObservableObject {
    @Published var store: ShelfTrayStore
    @Published var isTucked = false
    @Published var presentationScale: CGFloat = 1
    @Published var presentationOpacity: Double = 1

    var onClose: () -> Void = {}
    var onEmptied: () -> Void = {}
    var onPointer: (Bool) -> Void = { _ in }
    var onReviewInRecipes: ([ShelfTrayStore.Item], BasketSlotTopology, DropRecipeSession.BasketReviewScope, DropRecipe?) -> Task<DropRecipeSession.BasketReviewHandoff, Never> = { _, _, _, _ in
        Task { .changed }
    }
    var recipeStore: DropRecipeStore?
    var onCancelReview: () -> Void = {}

    init(store: ShelfTrayStore) {
        self.store = store
    }
}

@MainActor
final class BasketPanel: LazyContentPanel {
    static let fullSize = NSSize(width: 264, height: 180)
    static let tuckedSize = NSSize(width: 56, height: 56)
    private static let idleDelay: TimeInterval = 4

    let model: BasketModel
    private var isPointerInside = false
    private var tuckWorkItem: DispatchWorkItem?

    init(model: BasketModel) {
        self.model = model
        super.init(
            contentRect: NSRect(origin: .zero, size: Self.fullSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        isFloatingPanel = true
        // After `isFloatingPanel`, which resets the level.
        level = .statusBar
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        // Built on show, dropped on dismiss: four baskets wait hidden all day.
        makeContent = { NotchHostingView(rootView: BasketView(model: model)) }
        model.onPointer = { [weak self] inside in self?.pointerChanged(inside) }
    }

    override var canBecomeKey: Bool { true }

    func present(near point: NSPoint) {
        model.isTucked = false
        model.presentationScale = 1
        model.presentationOpacity = 1
        setFrame(Self.frame(of: Self.fullSize, centredOn: point), display: false)
        if !isVisible { alphaValue = 0 }
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            animator().alphaValue = 1
        }
    }

    /// Opens the floating tray as though it unfolded from the notch. The final
    /// frame is the ordinary basket frame; only the presentation morph starts
    /// small beneath the camera. Reduce Motion skips the travel.
    func presentUnfolding(from notchFrame: NSRect, near point: NSPoint) {
        model.isTucked = false
        let final = Self.frame(of: Self.fullSize, centredOn: point)
        setFrame(final, display: false)
        alphaValue = 1
        let reduce = IslandMotion.systemReduceMotion
        model.presentationScale = reduce ? 1 : Self.unfoldedPresentationScale
        model.presentationOpacity = reduce ? 1 : 0
        orderFrontRegardless()
        guard !reduce else { return }
        withAnimation(.timingCurve(0.18, 0.9, 0.24, 1, duration: 0.26)) {
            model.presentationScale = 1
            model.presentationOpacity = 1
        }
    }

    nonisolated static var unfoldedPresentationScale: CGFloat { 0.22 }

    func dismiss() {
        tuckWorkItem?.cancel()
        orderOut(nil)
    }

    /// Auto-hide's idle clock. A basket under the pointer never tucks.
    func scheduleTuck() {
        tuckWorkItem?.cancel()
        guard isVisible, !isPointerInside, !model.isTucked, !model.store.items.isEmpty,
              SettingsKey.bool(SettingsKey.basketAutoHide, default: false) else { return }
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.setTucked(true) }
        }
        tuckWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.idleDelay, execute: item)
    }

    private func pointerChanged(_ inside: Bool) {
        isPointerInside = inside
        if inside {
            tuckWorkItem?.cancel()
            if model.isTucked { setTucked(false) }
        } else {
            scheduleTuck()
        }
    }

    private func setTucked(_ tucked: Bool) {
        guard tucked != model.isTucked else { return }
        let centre = NSPoint(x: frame.midX, y: frame.midY)
        model.isTucked = tucked
        let target = Self.frame(of: tucked ? Self.tuckedSize : Self.fullSize, centredOn: centre)
        setFrame(target, display: false)
    }

    /// The screen containing the point, picked with the inclusive
    /// `pointerHolds` — `NSMouseInRect` leaves out a display's min-Y edge, so
    /// a pointer parked at the very bottom of a screen matched nothing and
    /// the basket fell back to the main display.
    static func screenIndex(containing point: NSPoint, in frames: [NSRect]) -> Int? {
        NotchDetector.frameIndex(containing: point, in: frames)
    }

    /// Centred on the point and kept fully on that display.
    private static func frame(of size: NSSize, centredOn point: NSPoint) -> NSRect {
        let screens = NSScreen.screens
        let bounds = screenIndex(containing: point, in: screens.map(\.frame)).map { screens[$0].visibleFrame }
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(origin: .zero, size: size)
        return NSRect(
            x: min(max(point.x - size.width / 2, bounds.minX), bounds.maxX - size.width),
            y: min(max(point.y - size.height / 2, bounds.minY), bounds.maxY - size.height),
            width: size.width,
            height: size.height
        )
    }
}

/// Watches for file drags from any app. The drag pasteboard needs no
/// permission, unlike an event tap, which an ad-hoc signed build would lose
/// on every rebuild.
@MainActor
final class BasketController {
    private let ownStores: [ShelfTrayStore]
    private var panels: [BasketPanel?]
    private let dragBoard = AppRuntime.dragBoard
    private let recipeSession: DropRecipeSession
    private let recipesController: DropRecipesWindowController?
    private let defaults: UserDefaults
    private var lastChange: Int
    private var idleTicker: BackgroundTicker?
    private var dragMonitors: [Any] = []
    private var lastDragProbe: TimeInterval = 0
    private var dragTimer: Timer?
    private var detector = ShakeDetector(minimumTravel: 60)

    /// The running controller, so deliveries from outside the app write
    /// through the stores it owns: an open basket updates in place and each
    /// slot key keeps a single writer.
    private(set) static weak var active: BasketController?

    init(defaults: UserDefaults = .droppy,
         recipeSession: DropRecipeSession? = nil,
         recipesController: DropRecipesWindowController? = nil) {
        self.defaults = defaults
        self.recipeSession = recipeSession ?? .shared
        self.recipesController = recipesController
        lastChange = dragBoard.changeCount
        ownStores = (0..<BasketSlots.maximum).map {
            ShelfTrayStore(defaults: defaults, key: BasketSlots.storeKey(forSlot: $0),
                           copiesFolderName: BasketSlots.copiesFolderName(forSlot: $0))
        }
        panels = Array(repeating: nil, count: BasketSlots.maximum)
        Self.active = self
    }

    func store(forSlot slot: Int) -> ShelfTrayStore {
        ownStores[slot]
    }

    private func panel(forSlot slot: Int) -> BasketPanel {
        if let panel = panels[slot] { return panel }
        let model = BasketModel(store: store(forSlot: slot))
        model.recipeStore = recipeSession.store
        model.onCancelReview = { [recipeSession] in recipeSession.cancelBasketReview() }
        model.onReviewInRecipes = { [weak self] items, topology, scope, recipe in
            guard let self else { return Task { .changed } }
            return self.reviewInRecipes(slot: slot, items: items, topology: topology, scope: scope, recipe: recipe,
                                        recipeSession: self.recipeSession, recipesController: self.recipesController)
        }
        let panel = BasketPanel(model: model)
        model.onClose = { [weak panel] in
            guard let panel else { return }
            panel.model.store.clear()
            panel.dismiss()
        }
        model.onEmptied = { [weak self, weak panel] in
            guard let self, let panel, self.dragTimer == nil else { return }
            panel.dismiss()
        }
        panels[slot] = panel
        return panel
    }

    private var createdPanels: [BasketPanel] {
        panels.compactMap { $0 }
    }

    var createdPanelCount: Int {
        createdPanels.count
    }

    /// Invokes the exact wired model action used by the panel button. The
    /// probe uses this rather than reselecting scope or bypassing the model.
    func invokeReviewInRecipesFromBasketAction(
        slot: Int,
        items: [ShelfTrayStore.Item]? = nil,
        topology: BasketSlotTopology? = nil,
        scope: DropRecipeSession.BasketReviewScope = .basket,
        recipe: DropRecipe? = nil
    ) -> Task<DropRecipeSession.BasketReviewHandoff, Never> {
        let model = panel(forSlot: slot).model
        return model.onReviewInRecipes(
            items ?? store(forSlot: slot).items,
            topology ?? BasketSlotTopology.current(defaults: defaults),
            scope,
            recipe
        )
    }

    /// The exact controller route used by the Basket button. Kept here so an
    /// isolated probe invokes the same scope validation and presentation path
    /// rather than reaching into the recipe planner directly.
    func reviewInRecipes(
        slot: Int,
        items: [ShelfTrayStore.Item],
        topology: BasketSlotTopology,
        scope: DropRecipeSession.BasketReviewScope = .basket,
        recipe: DropRecipe? = nil,
        recipeSession: DropRecipeSession? = nil,
        recipesController: DropRecipesWindowController? = nil
    ) -> Task<DropRecipeSession.BasketReviewHandoff, Never> {
        let recipeSession = recipeSession ?? self.recipeSession
        return Task { @MainActor in
            let outcome = await recipeSession.reviewBasketItems(
                store: store(forSlot: slot), expectedItems: items, topology: topology, scope: scope, recipe: recipe
            )
            if case .staged = outcome { (recipesController ?? .shared).show(activate: false) }
            return outcome
        }
    }

    /// The domain this controller's stores persist to. A delivery for another
    /// domain skips the controller rather than leak into the app's slots.
    var deliveryDomain: UserDefaults { defaults }

    /// Files delivered from outside the app — the URL command, Finder's
    /// service, tracked folders or an MCP client — park where a shake would
    /// put them: a visible empty basket, then a parked one, then a free one.
    @discardableResult
    func deliver(_ files: [URL]) -> BasketDelivery.Result {
        let visible = Set(panels.indices.filter { panels[$0]?.isVisible == true })
        let filled = Set(ownStores.indices.filter { !ownStores[$0].items.isEmpty })
        return BasketDelivery.deliver(files, into: ownStores, visible: visible, filled: filled, defaults: defaults)
    }

    /// Stores and slot choice used by an in-process delivery. Exposed inside
    /// the module so verified output publication can write through these same
    /// stores without presenting or activating a panel.
    func deliveryStores() -> [ShelfTrayStore] { ownStores }

    func preferredDeliverySlot() -> Int {
        let visible = Set(panels.indices.filter { panels[$0]?.isVisible == true })
        let filled = Set(ownStores.indices.filter { !ownStores[$0].items.isEmpty })
        return BasketSlots.choose(visible: visible, filled: filled,
                                  multi: defaults.object(forKey: SettingsKey.basketMulti) as? Bool ?? true)
    }

    func applySettings() {
        for slot in panels.indices {
            guard let panel = panels[slot] else { continue }
            let store = store(forSlot: slot)
            if panel.model.store !== store { panel.model.store = store }
        }
        if SettingsKey.bool(SettingsKey.basketEnabled, default: true) {
            guard idleTicker == nil, dragMonitors.isEmpty else { return }
            lastChange = dragBoard.changeCount
            let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged]
            let handler: (NSEvent) -> Void = { [weak self] _ in
                onMain {
                    guard let self else { return }
                    let now = ProcessInfo.processInfo.systemUptime
                    guard now - self.lastDragProbe >= 0.1 else { return }
                    self.lastDragProbe = now
                    self.checkForDrag()
                }
            }
            if AppRuntime.isIsolated { return }
            let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: handler)
            if let global { dragMonitors.append(global) }
            if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { handler($0); return $0 }) {
                dragMonitors.append(local)
            }
            // Only fall back to sampling when the global mouse monitor failed.
            if global == nil {
                idleTicker = BackgroundTicker(label: "droppy.basket.drag", interval: 2, leeway: 0.5) { [weak self] in
                    guard NSEvent.pressedMouseButtons & 1 != 0 else { return }
                    Task { @MainActor in self?.checkForDrag() }
                }
            }
        } else {
            idleTicker?.cancel()
            idleTicker = nil
            dragMonitors.forEach(NSEvent.removeMonitor)
            dragMonitors.removeAll()
            endDrag()
            createdPanels.forEach { $0.dismiss() }
        }
    }

    private func checkForDrag() {
        guard dragTimer == nil, NSEvent.pressedMouseButtons & 1 != 0 else { return }
        let change = dragBoard.changeCount
        guard change != lastChange else { return }
        lastChange = change
        guard TrayDragSource.activeDrags == 0, dragBoard.types?.contains(.fileURL) == true else { return }
        beginDrag()
    }

    /// The Keyboard shortcuts rows: call one up, make another, put them away.
    func callToPointer() {
        guard SettingsKey.bool(SettingsKey.basketEnabled, default: true) else { return }
        presentBasket()
    }

    /// Presents the primary floating tray by unfolding it from the notch on the
    /// pointer's display. Shake-created baskets still appear at the pointer.
    func presentFromNotch() {
        guard SettingsKey.bool(SettingsKey.basketEnabled, default: true) else { return }
        let point = NSEvent.mouseLocation
        let screen = NotchDetector.screen(containing: point) ?? NSScreen.main
        let notch = screen.map { NotchDetector.geometry(for: $0).compactFrame } ?? NSRect(x: point.x - 100, y: point.y, width: 200, height: 32)
        let visible = Set(panels.indices.filter { panels[$0]?.isVisible == true })
        let filled = Set(ownStores.indices.filter { !ownStores[$0].items.isEmpty })
        let slot = BasketSlots.choose(visible: visible, filled: filled, multi: SettingsKey.bool(SettingsKey.basketMulti, default: true))
        let target = NSPoint(x: notch.midX, y: notch.minY - 120)
        panel(forSlot: slot).presentUnfolding(from: notch, near: target)
    }

    func newAtPointer() {
        guard SettingsKey.bool(SettingsKey.basketEnabled, default: true),
              let free = panels.indices.first(where: { panels[$0]?.isVisible != true && ownStores[$0].items.isEmpty })
        else { return }
        panel(forSlot: free).present(near: NSEvent.mouseLocation)
    }

    func gatherAtPointer() {
        let point = NSEvent.mouseLocation
        for (index, panel) in createdPanels.filter(\.isVisible).enumerated() {
            panel.present(near: NSPoint(x: point.x + CGFloat(index) * 28, y: point.y - CGFloat(index) * 28))
        }
    }

    func putAway() {
        createdPanels.forEach { $0.dismiss() }
    }

    private func beginDrag() {
        FileDragState.shared.isDragging = true
        detector.reset()
        detector.minimumTravel = ShakeDetector.travel(forSensitivity: Int(SettingsKey.double(SettingsKey.basketShake, default: 2)))
        if SettingsKey.bool(SettingsKey.basketInstant, default: false), !createdPanels.contains(where: \.isVisible) {
            presentBasket()
        }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sampleDrag() }
        }
        RunLoop.main.add(timer, forMode: .common)
        dragTimer = timer
    }

    private func sampleDrag() {
        guard NSEvent.pressedMouseButtons & 1 != 0 else {
            endDrag()
            return
        }
        if detector.feed(x: NSEvent.mouseLocation.x, at: ProcessInfo.processInfo.systemUptime) {
            presentBasket()
        }
    }

    private func endDrag() {
        guard dragTimer != nil else { return }
        dragTimer?.invalidate()
        dragTimer = nil
        FileDragState.shared.isDragging = false
        // Dropped files arrive asynchronously, so give them a moment.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            Task { @MainActor in
                guard let self, self.dragTimer == nil else { return }
                for panel in self.createdPanels where panel.isVisible {
                    if panel.model.store.items.isEmpty { panel.dismiss() } else { panel.scheduleTuck() }
                }
            }
        }
    }

    private func presentBasket() {
        let point = NSEvent.mouseLocation
        // Inclusive edges, same rule as the island's pointer tests — a panel
        // parked against the screen's top edge still counts as under the
        // pointer, so we don't open a second basket on top of it.
        guard !createdPanels.contains(where: {
            $0.isVisible && NotchPanel.pointerHolds(point, frame: $0.frame, margin: 0)
        }) else { return }
        let visible = Set(panels.indices.filter { panels[$0]?.isVisible == true })
        let filled = Set(ownStores.indices.filter { !ownStores[$0].items.isEmpty })
        let slot = BasketSlots.choose(
            visible: visible,
            filled: filled,
            multi: SettingsKey.bool(SettingsKey.basketMulti, default: true)
        )
        panel(forSlot: slot).present(near: point)
    }
}

// MARK: - View

struct BasketView: View {
    @ObservedObject var model: BasketModel
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        BasketContent(model: model, store: model.store)
            .id(l10n.revision)
    }
}

private struct BasketContent: View {
    @ObservedObject var model: BasketModel
    @ObservedObject var store: ShelfTrayStore
    @State private var isDropTargeted = false
    @State private var selectedIDs: Set<UUID> = []
    @State private var actionBusy = false
    @State private var reviewFeedback: String?
    @State private var checkingEvidence = false
    @State private var reviewInProgress = false
    @State private var chosenRecipe: DropRecipe?
    /// The folder header currently under the pointer during a file drop.
    @State private var folderDropTarget: String?

    private let shape = RoundedRectangle(cornerRadius: DroppyUI.rPanel, style: .continuous)
    private let well = RoundedRectangle(cornerRadius: DroppyUI.rTile, style: .continuous)

    var body: some View {
        Group {
            if model.isTucked { tucked } else { full }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .scaleEffect(model.presentationScale, anchor: .top)
        .opacity(model.presentationOpacity)
        .background(DroppySurfaceBackdrop(mode: .solid, cornerRadius: DroppyUI.rPanel))
        .overlay { shape.strokeBorder(.white.opacity(isDropTargeted ? 0.4 : 0.12), lineWidth: 1) }
        .contentShape(shape)
        .onHover { model.onPointer($0) }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { store.accept($0) }
        .onChange(of: isDropTargeted) { _, targeted in
            if targeted { model.onPointer(true) }
        }
        .onChange(of: store.items.isEmpty) { _, empty in
            if empty { model.onEmptied() }
        }
        // Explicit use only: the Basket appearing is the moment the user is
        // about to act on parked rows, so the bounded evidence comparison runs
        // here — never on a timer, never in idle/notch/menu/search paths.
        .task { await store.refreshParkedEvidence() }
        .environment(\.colorScheme, .dark)
    }

    private var tucked: some View {
        ZStack(alignment: .topTrailing) {
            Image(systemName: "basket.fill")
                .font(.system(size: 20))
                .foregroundStyle(.white.opacity(0.8))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Text("\(store.items.count)")
                .font(DroppyUI.font(.caption, .bold))
                .foregroundStyle(DroppyUI.text)
                .frame(minWidth: 16, minHeight: 16)
                .background(DroppyUI.blue, in: Circle())
                .padding(DroppyUI.Space.s)
        }
    }

    private var full: some View {
        VStack(spacing: 8) {
            header
            if !selectedItems.isEmpty { selectionActions }
            well
                .stroke(.white.opacity(0.2), style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
                .overlay {
                    if store.items.isEmpty { emptyState } else { files }
                }
            // Beside the well, not on it: a basket opens under the pointer, and
            // a file let go there must land in the basket, not on a tile.
            QuickActionsBar()
            if !store.items.isEmpty { reviewInRecipesControl }
        }
        .padding(10)
    }

    private var header: some View {
        let dragURLs = store.massDragURLs()
        return HStack(spacing: DroppyUI.Space.s) {
            Image(systemName: "basket.fill").font(DroppyUI.font(.body))
            Text(store.items.isEmpty ? L10n.s("Basket") : L10n.f(store.items.count == 1 ? "%lld file" : "%lld files", store.items.count))
                .font(DroppyUI.font(.body, .semibold))
            Spacer()
            if store.canUndoClear {
                Button {
                    store.undoClear()
                    LiveActivityCenter.shared.announce(L10n.s("Tray clear undone"), symbol: "arrow.uturn.backward", tint: "#34D399")
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(DroppyUI.font(.caption, .bold))
                        .frame(width: 20, height: 20)
                        .background(.white.opacity(0.12), in: Circle())
                }
                .buttonStyle(DroppyPressStyle())
                .keyboardShortcut("z", modifiers: .command)
                .help(L10n.s("Undo clear · ⌘Z"))
            }
            if !store.items.isEmpty {
                // No chips on an empty slot: a drag or a toggle that does
                // nothing is not drawn at all.
                if !dragURLs.isEmpty { dragAllChip(dragURLs) }
                clearAfterDropToggle
            }
            Button(action: model.onClose) {
                Image(systemName: "xmark")
                    .font(DroppyUI.font(.micro, .bold))
                    .frame(width: 20, height: 20)
                    .background(.white.opacity(0.12), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(DroppyPressStyle())
            .keyboardShortcut("w", modifiers: .command)
            .help(L10n.s("Clear and close · ⌘W"))
        }
        .foregroundStyle(.white.opacity(0.8))
        .padding(.horizontal, 4)
        .frame(height: 22)
        .background { WindowDragHandle() }
    }

    /// One drag carrying every distinct, still-existing file in this slot.
    /// The source sits on the header chip, not the well: a file let go in the
    /// basket must still land in it, and the rest of the header still moves it.
    private func dragAllChip(_ urls: [URL]) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "square.and.arrow.up")
            Text(L10n.s("Drag all"))
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(.white.opacity(0.72))
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.white.opacity(0.10), in: Capsule())
        .contentShape(Capsule())
        .overlay {
            TrayDragSource(
                url: urls[0],
                additionalURLs: Array(urls.dropFirst()),
                onDragEnded: { operation in store.clearAfterDelivery(operation) },
                // Re-run the fresh per-item checks at gesture time: files
                // moved or replaced since the header rendered drop out of
                // the drag instead of dispatching a stale path.
                urlProvider: { store.massDragURLs() }
            ) {
                if SettingsKey.bool(SettingsKey.autoRemove, default: false) {
                    let paths = Set(urls.map(\.path))
                    for item in store.items where paths.contains(item.path) {
                        store.removeAfterDrag(item)
                    }
                }
            }
        }
        .help(L10n.f("Drag all %lld files out", urls.count))
    }

    private var clearAfterDropToggle: some View {
        Button { store.clearAfterDrop.toggle() } label: {
            Image(systemName: store.clearAfterDrop ? "trash.circle.fill" : "trash.circle")
                .font(DroppyUI.font(.callout))
                .foregroundStyle(.white.opacity(store.clearAfterDrop ? 0.95 : 0.5))
                .frame(width: 20, height: 20)
        }
        .buttonStyle(DroppyPressStyle())
        .help(store.clearAfterDrop ? L10n.s("Clear after drop · On") : L10n.s("Clear after drop · Off"))
    }

    private func startReview(items: [ShelfTrayStore.Item], scope: DropRecipeSession.BasketReviewScope, label: String) {
        guard !reviewInProgress else { return }
        reviewInProgress = true
        guard let chosenRecipe else {
            reviewFeedback = label + ": " + L10n.s("Choose a recipe first.")
            reviewInProgress = false
            return
        }
        reviewFeedback = L10n.f("Preparing %@ with %@…", label, chosenRecipe.name)
        let task = model.onReviewInRecipes(items, BasketSlotTopology.current(defaults: store.defaultsDomain), scope, chosenRecipe)
        Task { @MainActor in
            let outcome = await task.value
            reviewFeedback = label + " · " + chosenRecipe.name + ": " + reviewFeedbackText(outcome)
            if outcome == .recipeChanged { self.chosenRecipe = nil }
            reviewInProgress = false
        }
    }

    private var reviewInRecipesControl: some View {
        VStack(alignment: .leading, spacing: 3) {
            Menu {
                let recipes = model.recipeStore?.recipes ?? []
                if recipes.isEmpty {
                    Button(L10n.s("No saved recipes yet")) {}
                        .disabled(true)
                } else {
                    ForEach(recipes) { recipe in
                        Button {
                            chosenRecipe = recipe
                        } label: {
                            HStack {
                                Text(recipe.name)
                                if chosenRecipe?.id == recipe.id { Image(systemName: "checkmark") }
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "slider.horizontal.3")
                    Text(chosenRecipe?.name ?? L10n.s("Choose recipe"))
                        .lineLimit(1)
                    Spacer()
                }
                .font(DroppyUI.font(.caption, .medium))
                .padding(.vertical, 3)
                .padding(.horizontal, 5)
                .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: DroppyUI.rXS, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.s("Choose recipe"))
            Button {
                startReview(items: store.items, scope: .basket, label: L10n.s("Whole Basket"))
            } label: {
                Label(L10n.s("Review in Drop Recipes"), systemImage: "wand.and.sparkles")
                    .font(DroppyUI.font(.caption, .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, DroppyUI.Space.xs)
                    .background(DroppyUI.mint.opacity(0.18), in: RoundedRectangle(cornerRadius: DroppyUI.rXS, style: .continuous))
            }
            .buttonStyle(.plain)
            .foregroundStyle(DroppyUI.mint)
            .accessibilityLabel(L10n.s("Review in Drop Recipes"))
            .disabled(reviewInProgress)
            if reviewInProgress {
                Button(L10n.s("Cancel review")) {
                    model.onCancelReview()
                    reviewFeedback = L10n.s("Review cancelled.")
                    reviewInProgress = false
                }
                .font(DroppyUI.font(.micro, .semibold))
                .buttonStyle(.plain)
                .foregroundStyle(DroppyUI.amber)
                .accessibilityLabel(L10n.s("Cancel review"))
            }
            if let reviewFeedback {
                Text(reviewFeedback)
                    .font(DroppyUI.font(.micro))
                    .foregroundStyle(DroppyUI.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func reviewFeedbackText(_ outcome: DropRecipeSession.BasketReviewHandoff) -> String {
        switch outcome {
        case .staged(let plan):
            var text = L10n.f("%lld staged · %lld skipped", plan.readyCount, plan.unsupportedCount)
            let reasons = Dictionary(grouping: plan.items.compactMap { item -> DropRecipeSkipReason? in
                if case .unsupported(let reason) = item.outcome { return reason }
                return nil
            }, by: { $0 })
            let detail = DropRecipeSkipReason.allCases.compactMap { reason in
                reasons[reason].map { "\(reason.message): \($0.count)" }
            }.joined(separator: " · ")
            if !detail.isEmpty { text += " · " + detail }
            return text
        case .busy: return L10n.s("Drop Recipes already has unfinished work. Review or clear it there first.")
        case .empty: return L10n.s("No files can be reviewed.")
        case .changed: return L10n.s("Basket changed. Review it again.")
        case .noRecipe: return L10n.s("No recipe is selected.")
        case .recipeChanged: return L10n.s("Recipe changed. Choose it again.")
        case .cancelled: return L10n.s("Review cancelled.")
        }
    }

    private var emptyState: some View {
        VStack(spacing: 5) {
            Image(systemName: "basket.fill").font(.system(size: 21))
            Text(L10n.s("Drop files here")).font(DroppyUI.font(.body, .semibold))
        }
        .foregroundStyle(DroppyUI.textTertiary)
    }

    private var files: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(sections) { section in
                    if let folder = section.folder {
                        folderHeader(folder, members: section.items.count)
                    }
                    LazyVGrid(columns: columns, spacing: 6) {
                        ForEach(section.items) { item in
                            TrayFileTile(item: item, tray: store, isSelected: selectedIDs.contains(item.id), onSelect: {
                                toggleSelection(item)
                            }, reviewInRecipes: {
                                startReview(items: [item], scope: .file(item.id, name: item.name), label: item.name)
                            })
                        }
                    }
                }
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 4)
        }
        .clipShape(well)
    }

    private var selectedItems: [ShelfTrayStore.Item] {
        store.items.filter { selectedIDs.contains($0.id) }
    }

    private var selectionHasMissing: Bool {
        selectedItems.contains { $0.isMissing() }
    }

    private var selectionActions: some View {
        HStack(spacing: 6) {
            Text(L10n.f(selectedItems.count == 1 ? "%lld selected" : "%lld selected", selectedItems.count))
                .font(DroppyUI.font(.micro, .medium))
                .foregroundStyle(DroppyUI.textSecondary)
            Spacer()
            trayAction("checkmark.shield", checkingEvidence ? L10n.s("Checking…") : L10n.s("Check selected files")) { checkSelected() }
                .disabled(actionBusy || checkingEvidence || !selectedItems.contains(where: { $0.outputSignet != nil }))
            trayAction("link", L10n.f("Copy local link · %@ · %@ · ⇧⌘S", LocalShareLink.limitsSummary, LocalShareLink.expirySummary)) { perform(.share) }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(actionBusy || selectionHasMissing)
            trayAction("doc.zipper", L10n.s("Zip · ⇧⌘Z")) { perform(.zip) }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(actionBusy || selectionHasMissing)
            trayAction("archivebox", L10n.s("Unzip · ⇧⌘U")) { perform(.unzip) }
                .keyboardShortcut("u", modifiers: [.command, .shift])
                .disabled(actionBusy || selectionHasMissing)
            trayAction("folder.badge.plus", L10n.s("Pack · ⇧⌘P")) { perform(.pack) }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(actionBusy || selectionHasMissing)
            Button(L10n.s("Clear")) { selectedIDs.removeAll() }
                .font(DroppyUI.font(.micro, .semibold))
                .buttonStyle(DroppyPressStyle())
                .keyboardShortcut(.escape, modifiers: [])
                .disabled(actionBusy)
        }
        .padding(.horizontal, 4)
    }

    /// The explicit drag-safety path: platform drag cannot await, so the user
    /// can ask for a bounded evidence check of the selected rows first. The
    /// result updates the same stale set the drag provider consults — honest
    /// at check time, never a guarantee about a later drag.
    private func checkSelected() {
        let rows = selectedItems.filter { $0.outputSignet != nil }
        guard !rows.isEmpty, !checkingEvidence else { return }
        checkingEvidence = true
        Task { @MainActor in
            defer { checkingEvidence = false }
            var drifted = 0
            for row in rows {
                if Task.isCancelled { return }
                if case .failure = await TrayShare.preflight(row, in: store) { drifted += 1 }
            }
            if drifted == 0 {
                LiveActivityCenter.shared.announce(
                    L10n.f("All %lld checked files match their review", rows.count),
                    symbol: "checkmark.circle.fill", tint: "#34D399")
            } else {
                LiveActivityCenter.shared.announce(
                    L10n.f("%lld of %lld files changed since review", drifted, rows.count),
                    symbol: "exclamationmark.triangle.fill", tint: "#FF9F0A")
            }
        }
    }

    private func trayAction(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(DroppyUI.font(.caption, .semibold))
                .frame(width: 22, height: 20)
                .background(.white.opacity(0.1), in: Capsule())
        }
        .buttonStyle(DroppyPressStyle())
        .help(help)
        .accessibilityLabel(help)
    }

    private enum TrayBatchAction { case share, zip, unzip, pack }

    private func toggleSelection(_ item: ShelfTrayStore.Item) {
        if selectedIDs.contains(item.id) { selectedIDs.remove(item.id) } else { selectedIDs.insert(item.id) }
    }

    private func perform(_ action: TrayBatchAction) {
        let selected = selectedItems
        guard !selected.isEmpty, !actionBusy, !selected.contains(where: { $0.isMissing() }) else { return }
        actionBusy = true
        Task { @MainActor in
            defer { actionBusy = false }
            // Rows carrying reviewed evidence are preflighted before anything
            // reads their content: drifted rows are excluded and surface as
            // Changed, the unaffected rows still act, and the selection keeps
            // the excluded rows so the user can decide about them. Nothing is
            // silently dropped — the announcement carries exact counts.
            var usable: [ShelfTrayStore.Item] = []
            var excludedIDs: Set<UUID> = []
            for row in selected {
                if row.outputSignet != nil {
                    if case .success = await TrayShare.preflight(row, in: store) {
                        usable.append(row)
                    } else { excludedIDs.insert(row.id) }
                } else {
                    usable.append(row)
                }
            }
            let urls = usable.map(\.url)
            let excluded = excludedIDs.count
            if !urls.isEmpty, excluded > 0 {
                LiveActivityCenter.shared.announce(
                    L10n.f("%lld of %lld files used · %lld changed since review", urls.count, selected.count, excluded),
                    symbol: "exclamationmark.triangle.fill", tint: "#FF9F0A")
            }
            guard !urls.isEmpty else {
                if excluded > 0 {
                    LiveActivityCenter.shared.announce(
                        L10n.s("Changed files were not used. Review them again first."),
                        symbol: "exclamationmark.triangle.fill", tint: "#FF9F0A")
                }
                return
            }
            do {
                let outputs: [URL]
                let message: String
                switch action {
                case .share:
                    let result = await ShareLinks.zipAndCopyLocalLink(urls: urls)
                    guard let archive = result.archive else {
                        if case .failure(let failure) = result { throw NSError(domain: "DroppyShare", code: 1, userInfo: [NSLocalizedDescriptionKey: failure]) }
                        throw TransformError.exportFailed
                    }
                    outputs = [archive]
                    message = L10n.s("Local link copied")
                case .zip:
                    outputs = [try await TrayFileActions.zip(urls)]
                    message = L10n.s("Zip made")
                case .unzip:
                    outputs = try await TrayFileActions.unzip(urls)
                    message = L10n.s("Archive unpacked")
                case .pack:
                    outputs = [try TrayFileActions.packIntoFolder(urls)]
                    message = L10n.s("Packed into a folder")
                }
                store.add(outputs)
                // Excluded rows keep their selection: they still need the
                // user's decision. A clean run clears as it always did.
                selectedIDs = excludedIDs
                LiveActivityCenter.shared.announce(message, symbol: "checkmark.circle.fill", tint: "#34D399")
            } catch {
                LiveActivityCenter.shared.announce(error.localizedDescription, symbol: "exclamationmark.triangle.fill", tint: "#FF9F0A")
            }
        }
    }

    private let columns = Array(repeating: GridItem(.fixed(72), spacing: 6), count: 3)

    private var sections: [TrayFolderGrouping.Section] {
        TrayFolderGrouping.sections(folders: store.folders, items: store.items)
    }

    /// A folder's group header: name, member count, keep/remove in the menu,
    /// and a drop target that files land inside the group.
    private func folderHeader(_ folder: ShelfTrayStore.Folder, members: Int) -> some View {
        let pinned = store.pinnedFolders.contains(folder.path)
        return HStack(spacing: 5) {
            Image(systemName: "folder.fill").font(DroppyUI.font(.caption))
            Text(folder.name)
                .font(DroppyUI.font(.caption, .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            Text(String(members))
                .font(DroppyUI.font(.micro))
                .foregroundStyle(DroppyUI.textTertiary)
            Spacer()
            if pinned {
                Image(systemName: "pin.fill")
                    .font(DroppyUI.font(.micro))
                    .foregroundStyle(DroppyUI.amber)
            }
        }
        .foregroundStyle(DroppyUI.textSecondary)
        .padding(.horizontal, DroppyUI.Space.s)
        .padding(.vertical, DroppyUI.Space.xs)
        .background(.white.opacity(folderDropTarget == folder.id ? 0.14 : 0.04),
                    in: RoundedRectangle(cornerRadius: DroppyUI.rXS, style: .continuous))
        .contentShape(Rectangle())
        .contextMenu {
            Button(L10n.s("Review folder in Drop Recipes")) {
                let members = store.items(inFolder: folder.id)
                startReview(items: members, scope: .folder(id: folder.id, name: folder.name), label: folder.name)
            }
            Button(pinned ? L10n.s("Stop keeping folder") : L10n.s("Keep folder")) { store.togglePinnedFolder(folder.path) }
            Button(L10n.s("Remove folder"), role: .destructive) { store.removeFolder(folder.id) }
        }
        .onDrop(of: [.fileURL], isTargeted: folderDropBinding(for: folder.id)) { store.accept($0, intoFolder: folder.id) }
        .help(Text(L10n.s("Drop a file here to add it to the folder")))
    }

    private func folderDropBinding(for id: String) -> Binding<Bool> {
        Binding(
            get: { folderDropTarget == id },
            set: { folderDropTarget = $0 ? id : nil }
        )
    }
}

/// Drags the borderless window, without making its file tiles drag it too.
private struct WindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> HandleView { HandleView() }
    func updateNSView(_ view: HandleView, context: Context) {}

    final class HandleView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
}

// MARK: - Review

@MainActor
enum BasketReview {
    /// `DROPPY_BASKET_REVIEW=empty|files|tucked`, from fixtures, never live files.
    static func runIfRequested() -> Bool {
        guard let mode = ProcessInfo.processInfo.environment["DROPPY_BASKET_REVIEW"] else { return false }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let domain = AppRuntime.review?.root.appendingPathComponent("DroppyApp.BasketReview").path ?? "DroppyApp.BasketReview"
        let defaults = UserDefaults(suiteName: domain)!
        defaults.removePersistentDomain(forName: domain)
        let store = ShelfTrayStore(defaults: defaults)
        if mode != "empty" {
            store.add(["/System/Applications/Notes.app", "/System/Applications/Mail.app", "/etc/hosts", "/etc/ssh/ssh_config"].map(URL.init(fileURLWithPath:)))
        }

        let model = BasketModel(store: store)
        model.isTucked = mode == "tucked"
        let panel = BasketPanel(model: model)
        panel.level = .normal
        panel.setFrame(NSRect(origin: NSPoint(x: 40, y: 40), size: mode == "tucked" ? BasketPanel.tuckedSize : BasketPanel.fullSize), display: false)
        panel.orderBack(nil)
        withExtendedLifetime(panel) { app.run() }
        return true
    }
}
