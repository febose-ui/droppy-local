import SwiftUI
import UniformTypeIdentifiers

/// Published while files are being dragged anywhere on the Mac.
@MainActor
final class FileDragState: ObservableObject {
    static let shared = FileDragState()
    @Published var isDragging = false
}

enum QuickActionDropAvailability: Equatable {
    case available
    case unknown
    case unavailable
}

enum QuickActionDropFeedback: Equatable {
    case idle
    case highlighted
    case unavailable

    static func make(isTargeted: Bool, availability: QuickActionDropAvailability) -> Self {
        guard isTargeted else { return .idle }
        return availability == .unavailable ? .unavailable : .highlighted
    }
}

enum QuickActionDropSupport {
    private static let opaqueTypeIdentifiers: Set<String> = [
        UTType.item.identifier,
        UTType.content.identifier,
        UTType.data.identifier,
        UTType.url.identifier,
        UTType.fileURL.identifier,
    ]

    static func availability(of action: QuickAction, providers: [NSItemProvider]) -> QuickActionDropAvailability {
        availability(of: action, providerTypes: providers.map(\.registeredTypeIdentifiers))
    }

    static func availability(of action: QuickAction, providerTypes: [[String]]) -> QuickActionDropAvailability {
        guard requiresTypedPayload(action) else { return .available }
        var sawUnknown = false
        var sawKnownUnsupported = false
        for identifiers in providerTypes {
            let types = knownContentTypes(in: identifiers)
            if types.isEmpty {
                sawUnknown = true
                continue
            }
            if types.contains(where: { supports(action, type: $0) }) { return .available }
            sawKnownUnsupported = true
        }
        if sawUnknown { return .unknown }
        return sawKnownUnsupported ? .unavailable : .unknown
    }

    static func supports(_ action: QuickAction, type: UTType) -> Bool {
        switch action {
        case .convert:
            type.conforms(to: .image) || type.conforms(to: .movie) || type.conforms(to: .audio)
        case .ocr:
            type.conforms(to: .image)
        case .clips, .shareLink, .airDrop, .mail, .messages, .copy, .reveal, .trash, .transform:
            true
        }
    }

    static func knownContentTypes(in identifiers: [String]) -> [UTType] {
        identifiers.compactMap(UTType.init).filter { !opaqueTypeIdentifiers.contains($0.identifier) }
    }

    private static func requiresTypedPayload(_ action: QuickAction) -> Bool {
        action == .convert || action == .ocr
    }
}

enum QuickActionTileMetrics {
    static let size = CGSize(width: 42, height: 32)
    static let spacing: CGFloat = 2
    static let chromePadding: CGFloat = 4

    static func rowWidth(tileCount: Int) -> CGFloat {
        guard tileCount > 0 else { return 0 }
        return CGFloat(tileCount) * size.width + CGFloat(tileCount - 1) * spacing
    }

    static func width(tileCount: Int) -> CGFloat {
        rowWidth(tileCount: tileCount) + chromePadding * 2
    }

    static func scale(for feedback: QuickActionDropFeedback, reduceMotion: Bool) -> CGFloat {
        feedback == .highlighted && !reduceMotion ? 1.08 : 1
    }
}

/// The tiles that appear in a basket or the tray while a drag is under way:
/// drop on one to act on the files instead of keeping them.
struct QuickActionsBar: View {
    @ObservedObject private var drag = FileDragState.shared
    @AppStorage("settings.general.quickActions", store: .droppy) private var isEnabled = true
    @AppStorage(QuickAction.storageKey, store: .droppy) private var stored = QuickAction.serialize(QuickAction.defaultTiles)

    var body: some View {
        let tiles = QuickAction.parse(stored)
        if isEnabled, drag.isDragging, !tiles.isEmpty {
            QuickActionsBarPresentation(tiles: tiles)
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
        }
    }
}

struct QuickActionsBarPresentation: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.snapshotReduceTransparency) private var snapshotReduceTransparency
    let tiles: [QuickAction]
    let syntheticFeedback: [QuickAction: QuickActionDropFeedback]?
    let reduceMotionOverride: Bool?
    @State private var liveFeedback: [QuickAction: QuickActionDropFeedback] = [:]
    @Environment(\.colorScheme) private var colorScheme

    init(tiles: [QuickAction], syntheticFeedback: [QuickAction: QuickActionDropFeedback]? = nil, reduceMotionOverride: Bool? = nil) {
        self.tiles = tiles
        self.syntheticFeedback = syntheticFeedback
        self.reduceMotionOverride = reduceMotionOverride
    }

    var body: some View {
        VStack(spacing: 1) {
            HStack(spacing: QuickActionTileMetrics.spacing) {
                ForEach(tiles) { action in
                    if let syntheticFeedback {
                        QuickActionTileVisual(action: action, feedback: syntheticFeedback[action] ?? .idle, reduceMotionOverride: reduceMotionOverride)
                    } else {
                        QuickActionTile(action: action, feedback: liveBinding(for: action))
                    }
                }
            }
            Text(captionText)
                .font(DroppyUI.captionFont(.medium))
                .foregroundStyle(captionColor)
                .lineLimit(1)
                .truncationMode(.tail)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 11)
                .padding(.horizontal, 5)
        }
        .padding(QuickActionTileMetrics.chromePadding)
        .frame(width: QuickActionTileMetrics.width(tileCount: tiles.count))
        .background((reduceTransparency || snapshotReduceTransparency) ? AnyShapeStyle(DroppyUI.panel) : AnyShapeStyle(.ultraThinMaterial), in: RoundedRectangle(cornerRadius: DroppyUI.rWindow, style: .continuous))
        .background(chromeFill, in: RoundedRectangle(cornerRadius: DroppyUI.rWindow, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: DroppyUI.rWindow, style: .continuous)
                .strokeBorder(chromeStroke, lineWidth: 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: DroppyUI.rWindow, style: .continuous))
    }

    private var chromeFill: Color {
        colorScheme == .dark ? .black.opacity(0.55) : .white.opacity(0.68)
    }

    private var chromeStroke: Color {
        colorScheme == .dark ? .white.opacity(0.22) : .black.opacity(0.16)
    }

    private var activeFeedback: (action: QuickAction, state: QuickActionDropFeedback)? {
        for action in tiles {
            let state = feedback(for: action)
            if state != .idle { return (action, state) }
        }
        return nil
    }

    private var captionText: String {
        guard let activeFeedback else { return L10n.s("Drop on an action") }
        switch activeFeedback.state {
        case .idle:
            return L10n.s("Drop on an action")
        case .highlighted:
            return activeFeedback.action.title
        case .unavailable:
            return L10n.f("%@ · %@", activeFeedback.action.title, L10n.s("Unavailable"))
        }
    }

    private var captionColor: Color {
        if colorScheme == .dark {
            return Color.white.opacity(activeFeedback == nil ? 0.65 : 0.94)
        }
        return Color.black.opacity(activeFeedback == nil ? 0.62 : 0.88)
    }

    private func feedback(for action: QuickAction) -> QuickActionDropFeedback {
        syntheticFeedback?[action] ?? liveFeedback[action] ?? .idle
    }

    private func liveBinding(for action: QuickAction) -> Binding<QuickActionDropFeedback> {
        Binding(
            get: { liveFeedback[action] ?? .idle },
            set: { liveFeedback[action] = $0 }
        )
    }
}

struct QuickActionTileVisual: View {
    let action: QuickAction
    let feedback: QuickActionDropFeedback
    var reduceMotionOverride: Bool?
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    private var reduceMotion: Bool { reduceMotionOverride ?? systemReduceMotion }

    var body: some View {
        Image(systemName: action.symbol)
            .font(DroppyUI.emphasisFont(feedback == .highlighted ? .bold : .semibold))
            .foregroundStyle(iconColor.opacity(iconOpacity))
            .frame(width: QuickActionTileMetrics.size.width, height: QuickActionTileMetrics.size.height)
            .background(Color.primary.opacity(fillOpacity), in: Capsule())
            .overlay {
                Capsule().strokeBorder(
                    Color.primary.opacity(strokeOpacity),
                    style: StrokeStyle(lineWidth: feedback == .highlighted ? 1.5 : 1,
                                       dash: feedback == .unavailable ? [3, 2] : [])
                )
            }
            .clipShape(Capsule())
            .overlay(alignment: .bottom) {
                if feedback == .highlighted {
                    Capsule()
                        .fill(Color.primary.opacity(0.9))
                        .frame(width: 16, height: 2.5)
                        .padding(.bottom, DroppyUI.Space.xs)
                }
            }
            .overlay(alignment: .topTrailing) {
                if feedback == .unavailable {
                    Image(systemName: "slash.circle.fill")
                        .font(DroppyUI.captionFont(.bold))
                        .foregroundStyle(Color.primary.opacity(0.72))
                        .padding(3)
                }
            }
            .scaleEffect(QuickActionTileMetrics.scale(for: feedback, reduceMotion: reduceMotion))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: feedback)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(action.title)
            .accessibilityHint(helpText)
            .help(helpText)
    }

    private var iconColor: Color {
        action == .transform && feedback != .unavailable ? DroppyUI.accent : .primary
    }

    private var iconOpacity: Double {
        switch feedback {
        case .idle: 0.86
        case .highlighted: 1
        case .unavailable: 0.48
        }
    }

    private var fillOpacity: Double {
        switch feedback {
        case .idle: 0.06
        case .highlighted: 0.18
        case .unavailable: 0.03
        }
    }

    private var strokeOpacity: Double {
        switch feedback {
        case .idle: 0.13
        case .highlighted: 0.78
        case .unavailable: 0.38
        }
    }

    private var helpText: String {
        feedback == .unavailable
            ? L10n.f("%@ · %@", action.title, L10n.s("Not available for these files"))
            : action.title
    }
}

struct QuickActionTile: View {
    let action: QuickAction
    @Binding var feedback: QuickActionDropFeedback

    var body: some View {
        QuickActionTileVisual(action: action, feedback: feedback)
            .contentShape(Capsule())
            .onDrop(of: [.fileURL], delegate: QuickActionTileDropDelegate(action: action, feedback: $feedback))
    }
}

struct QuickActionTileDropDelegate: DropDelegate {
    let action: QuickAction
    @Binding var feedback: QuickActionDropFeedback

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [UTType.fileURL.identifier])
    }

    func dropEntered(info: DropInfo) {
        let availability = QuickActionDropSupport.availability(
            of: action,
            providers: info.itemProviders(for: [UTType.fileURL.identifier])
        )
        feedback = QuickActionDropFeedback.make(isTargeted: true, availability: availability)
    }

    func dropExited(info: DropInfo) {
        feedback = .idle
    }

    func performDrop(info: DropInfo) -> Bool {
        feedback = .idle
        let tile = action
        let providers = info.itemProviders(for: [UTType.fileURL.identifier])
        return providers.loadFileURLs { FileActions.perform(tile, on: $0) }
    }
}

/// General pane's editor, in the same capsule the tiles appear in.
struct QuickTilesEditor: View {
    @AppStorage(QuickAction.storageKey, store: .droppy) private var stored = QuickAction.serialize(QuickAction.defaultTiles)

    private var tiles: [QuickAction] { QuickAction.parse(stored) }

    private var unused: [QuickAction] { QuickAction.allCases.filter { !tiles.contains($0) } }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(tiles.enumerated()), id: \.element) { index, tile in
                Menu {
                    Text(tile.title)
                    ForEach(unused) { other in
                        Button(L10n.f("Change to %@", other.title)) { replace(index, with: other) }
                    }
                    Divider()
                    Button(L10n.s("Remove"), role: .destructive) { remove(index) }
                } label: {
                    icon(tile.symbol, opacity: 1)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .help(tile.title)
            }
            if tiles.count < QuickAction.maximumTiles, !unused.isEmpty {
                Menu {
                    ForEach(unused) { other in
                        Button(other.title) { add(other) }
                    }
                } label: {
                    icon("plus", opacity: 0.55)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .help(L10n.s("Add a tile"))
            }
        }
        .padding(.horizontal, DroppyUI.Space.xxs)
        .background(.white.opacity(0.14), in: Capsule())
        .overlay { Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 1) }
        .clipShape(Capsule())
    }

    private func icon(_ symbol: String, opacity: Double) -> some View {
        Image(systemName: symbol)
            .font(DroppyUI.font(17, .semibold))
            .foregroundStyle(DroppyUI.whiteForeground(opacity))
            .frame(width: 60, height: 50)
            .contentShape(Rectangle())
    }

    private func replace(_ index: Int, with action: QuickAction) {
        var list = tiles
        list[index] = action
        stored = QuickAction.serialize(list)
    }

    private func remove(_ index: Int) {
        var list = tiles
        list.remove(at: index)
        stored = QuickAction.serialize(list)
    }

    private func add(_ action: QuickAction) {
        stored = QuickAction.serialize(tiles + [action])
    }
}
