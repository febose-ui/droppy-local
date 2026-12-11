import AppKit
import Combine
import SwiftUI

// MARK: - Overlay geometry (pure)

/// Fixed radial layout for the floating ring panel. The window is a fixed
/// size, so item positions are computable without a view — which is what lets
/// the hold chord's release pick the hovered action.
enum RingOverlayLayout {
    static let size = CGSize(width: 260, height: 260)
    static let radius: CGFloat = 92
    static var center: CGPoint { CGPoint(x: size.width / 2, y: size.height / 2) }

    /// Panel frame centred on the pointer, clamped inside the pointer's
    /// screen so the ring never opens half off the edge. `NSScreen` is main
    /// actor API, and the only caller (`sync`) already runs there.
    @MainActor static func frame(centeredOn point: NSPoint) -> NSRect {
        let screen = NotchDetector.screen(containing: point) ?? NSScreen.main
        let bounds = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let margin: CGFloat = 6
        let x = min(max(point.x - size.width / 2, bounds.minX + margin), bounds.maxX - size.width - margin)
        let y = min(max(point.y - size.height / 2, bounds.minY + margin), bounds.maxY - size.height - margin)
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// A pointer location in AppKit screen coordinates (y-up) as a point in
    /// the panel's SwiftUI coordinate space (y-down), matching where the view
    /// draws the items.
    static func pointInRing(mouse: NSPoint, in frame: NSRect) -> CGPoint {
        CGPoint(x: mouse.x - frame.minX, y: frame.maxY - mouse.y)
    }
}

// MARK: - Overlay controller

/// Presents the radial panel while `ActionRingService.isVisible` is on, under
/// the pointer. `finish()` is the hold chord's release: it runs whichever
/// action the pointer rests on, or dismisses.
@MainActor
final class ActionRingOverlay {
    static let shared = ActionRingOverlay()

    private var panel: ActionRingPanel?
    private var cancellable: AnyCancellable?

    private init() {
        cancellable = ActionRingService.shared.$isVisible
            .sink { [weak self] visible in
                Task { @MainActor in self?.sync(visible) }
            }
    }

    /// The ring item under the pointer right now, or nil over the centre /
    /// past every item. Nil in `finish()` means dismiss without acting.
    var hoveredIndex: Int? {
        guard let panel, panel.isVisible else { return nil }
        return Self.index(
            at: RingOverlayLayout.pointInRing(mouse: NSEvent.mouseLocation, in: panel.frame),
            count: ActionRingService.shared.actions.count)
    }

    /// Item index for a point in view coordinates. Shared by the hover
    /// highlight and the release commit; pure so tests can drive it.
    static func index(at point: CGPoint, count: Int) -> Int? {
        let points = (0..<count).compactMap {
            RingGeometry.point(index: $0, count: count, radius: RingOverlayLayout.radius, center: RingOverlayLayout.center)
        }
        return RingGeometry.nearest(points: points, to: point, center: RingOverlayLayout.center)
    }

    /// Key-up on the hold chord: commit the hovered action or dismiss.
    func finish() {
        let service = ActionRingService.shared
        guard service.isVisible else { return }
        if let index = hoveredIndex, service.actions.indices.contains(index) {
            service.select(service.actions[index])
        } else {
            service.hide()
        }
    }

    private func sync(_ visible: Bool) {
        if visible {
            let service = ActionRingService.shared
            if panel == nil { panel = ActionRingPanel(service: service) }
            panel?.setFrame(RingOverlayLayout.frame(centeredOn: NSEvent.mouseLocation), display: true)
            panel?.orderFrontRegardless()
        } else {
            panel?.orderOut(nil)
        }
    }
}

// MARK: - Panel

/// Borderless, non-activating and lazily mounted like the Basket panel: no
/// focus stolen, and the ring's view tree exists only while it shows.
private final class ActionRingPanel: LazyContentPanel {
    init(service: ActionRingService) {
        super.init(
            contentRect: NSRect(origin: .zero, size: RingOverlayLayout.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        isFloatingPanel = true
        level = .statusBar
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        makeContent = { NotchHostingView(rootView: ActionRingOverlayView(service: service)) }
    }
}

// MARK: - Ring view

/// Items sit at the same fixed positions `RingOverlayLayout` describes, so
/// the pointer's release position maps straight to an action. The hover
/// highlight polls the pointer — cheap, and only while the panel is up.
private struct ActionRingOverlayView: View {
    @ObservedObject var service: ActionRingService

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.05)) { _ in
            let hovered = ActionRingOverlay.shared.hoveredIndex
            ZStack {
                Circle()
                    .fill(.black.opacity(0.86))
                Circle()
                    .stroke(.white.opacity(0.12), lineWidth: 1)
                    .frame(width: RingOverlayLayout.radius * 2, height: RingOverlayLayout.radius * 2)
                    .accessibilityHidden(true)

                VStack(spacing: 3) {
                    Text(L10n.s("Ring"))
                        .font(DroppyUI.bodyFont(.semibold))
                        .foregroundStyle(DroppyUI.text)
                    Text(L10n.s("Release to choose"))
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(DroppyUI.textTertiary)
                }

                ForEach(service.actions.indices, id: \.self) { index in
                    let action = service.actions[index]
                    if let point = RingGeometry.point(
                        index: index, count: service.actions.count,
                        radius: RingOverlayLayout.radius, center: RingOverlayLayout.center
                    ) {
                        Button { service.select(action) } label: {
                            VStack(spacing: 3) {
                                Image(systemName: action.symbol)
                                    .font(DroppyUI.titleFont(.semibold))
                                Text(L10n.s(action.title))
                                    .font(DroppyUI.captionFont())
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                            .frame(width: 52, height: 46)
                            .foregroundStyle(hovered == index ? .white : DroppyUI.text)
                            .background(.white.opacity(hovered == index ? 0.22 : 0.08),
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(DroppyPressStyle())
                        .position(point)
                        .help(L10n.s(action.title))
                        .accessibilityLabel(Text(L10n.s(action.title)))
                        .accessibilityHint(Text(L10n.s(DropletRingAction.isCopyAction(action) ? "Copy" : "Open")))
                    }
                }
            }
            .frame(width: RingOverlayLayout.size.width, height: RingOverlayLayout.size.height)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(L10n.s("Ring")))
        }
    }
}
