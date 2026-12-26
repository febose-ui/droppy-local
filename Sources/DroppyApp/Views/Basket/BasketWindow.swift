import AppKit
import SwiftUI
import UniformTypeIdentifiers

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

    /// This basket's zero-based slot. The header names the basket and offers
    /// the other slots only while more than one is actually wired up.
    var slot = 0
    /// Every basket store, so the header can say what the siblings hold.
    /// Empty in reviews and previews, which only ever have the one store.
    var slotStores: [ShelfTrayStore] = []

    var onClose: () -> Void = {}
    var onEmptied: () -> Void = {}
    var onPointer: (Bool) -> Void = { _ in }
    var onReviewInRecipes: ([ShelfTrayStore.Item], BasketSlotTopology, DropRecipeSession.BasketReviewScope, DropRecipe?) -> Task<DropRecipeSession.BasketReviewHandoff, Never> = { _, _, _, _ in
        Task { .changed }
    }
    var recipeStore: DropRecipeStore?
    var onCancelReview: () -> Void = {}
    /// The header's slot control asks the controller to show another slot in
    /// place. Each slot keeps its own panel and store, so this only changes
    /// which panel is on screen.
    var onSelectSlot: (Int) -> Void = { _ in }

    init(store: ShelfTrayStore) {
        self.store = store
    }
}

@MainActor
final class BasketPanel: LazyContentPanel {
    /// The Basket's window follows Dynamic Type like the other floating
    /// surfaces; cap the window scale so accessibility type cannot take over
    /// the screen.
    static var fullSize: NSSize {
        let scale = DroppyUI.windowScale()
        return NSSize(width: 264 * scale, height: 180 * scale)
    }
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
        setFrame(Self.frame(of: Self.fullSize, centredOn: point, isolated: AppRuntime.isIsolated), display: false)
        if AppRuntime.isIsolated {
            alphaValue = 0
            hasShadow = false
            ignoresMouseEvents = true
            orderBack(nil)
            return
        }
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
        let final = Self.frame(of: Self.fullSize, centredOn: point, isolated: AppRuntime.isIsolated)
        setFrame(final, display: false)
        if AppRuntime.isIsolated {
            alphaValue = 0
            hasShadow = false
            ignoresMouseEvents = true
            model.presentationScale = 1
            model.presentationOpacity = 1
            orderBack(nil)
            return
        }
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
        orderOut(nil)
    }

    override func orderOut(_ sender: Any?) {
        tuckWorkItem?.cancel()
        tuckWorkItem = nil
        // A hidden panel is not under the pointer. Leaving a stale `true`
        // here would silently disable Auto-hide the next time this slot is
        // shown somewhere the pointer never enters.
        isPointerInside = false
        super.orderOut(sender)
    }

    override func close() {
        tuckWorkItem?.cancel()
        tuckWorkItem = nil
        isPointerInside = false
        super.close()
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
        let target = Self.frame(of: tucked ? Self.tuckedSize : Self.fullSize, centredOn: centre, isolated: AppRuntime.isIsolated)
        setFrame(target, display: false)
    }

    /// The screen containing the point, picked with the inclusive
    /// `pointerHolds` — `NSMouseInRect` leaves out a display's min-Y edge, so
    /// a pointer parked at the very bottom of a screen matched nothing and
    /// the basket fell back to the main display.
    static func screenIndex(containing point: NSPoint, in frames: [NSRect]) -> Int? {
        NotchDetector.frameIndex(containing: point, in: frames)
    }

    /// Centred on the point and kept fully on that display. Isolated reviews
    /// use the same offscreen origin as the island: opening the real basket
    /// path for measurement must never put a window over the owner's desktop.
    static func frame(of size: NSSize, centredOn point: NSPoint, isolated: Bool = false) -> NSRect {
        let screens = NSScreen.screens
        let bounds = screenIndex(containing: point, in: screens.map(\.frame)).map { screens[$0].visibleFrame }
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(origin: .zero, size: size)
        var frame = NSRect(
            x: min(max(point.x - size.width / 2, bounds.minX), bounds.maxX - size.width),
            y: min(max(point.y - size.height / 2, bounds.minY), bounds.maxY - size.height),
            width: size.width,
            height: size.height
        )
        if isolated { frame.origin = NSPoint(x: -10000, y: -10000) }
        return frame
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

    isolated deinit {
        idleTicker?.cancel()
        idleTicker = nil
        dragTimer?.invalidate()
        dragTimer = nil
        dragMonitors.forEach(NSEvent.removeMonitor)
        dragMonitors.removeAll()
        createdPanels.forEach { $0.dismiss() }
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
        model.slot = slot
        model.slotStores = ownStores
        model.onSelectSlot = { [weak self, weak panel] target in
            guard let self, let panel else { return }
            // Let the menu finish closing before its window changes slots.
            Task { @MainActor in self.presentSlot(target, replacing: panel) }
        }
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

    /// Shows another slot's panel where the current one sits. Nothing is
    /// moved, cleared or remapped: every slot keeps its own panel, store,
    /// delivery target and prefs, so switching is purely which panel shows.
    private func presentSlot(_ slot: Int, replacing source: BasketPanel) {
        guard (0..<BasketSlots.maximum).contains(slot), slot != source.model.slot else { return }
        let centre = NSPoint(x: source.frame.midX, y: source.frame.midY)
        let target = panel(forSlot: slot)
        source.dismiss()
        target.present(near: centre)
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
        let rawSensitivity = SettingsKey.double(SettingsKey.basketShake, default: 2)
        let sensitivity = rawSensitivity.isFinite ? Int(min(max(rawSensitivity, 0), 4)) : 2
        detector.minimumTravel = ShakeDetector.travel(forSensitivity: sensitivity)
        if SettingsKey.bool(SettingsKey.basketInstant, default: false), !createdPanels.contains(where: \.isVisible) {
            presentBasket()
        }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sampleDrag() }
        }
        RunLoop.main.add(timer, forMode: .common)
        RuntimeTimerRegistry.shared.track(timer, label: "timer.basket.drag-sample")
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
