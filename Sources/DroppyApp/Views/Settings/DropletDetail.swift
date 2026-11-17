import Foundation

/// What a store row opens when it has a detail sheet. These six catalog names
/// are the ones the owner asked to make real. Each is honest about what this
/// build can actually do: three have working pieces, three can only explain
/// what is missing (public macOS APIs stop there).
enum DropletDetail: String, CaseIterable, Identifiable, Equatable {
    case aiStats
    case markets
    case audioControl
    case thaw
    case dockDoor
    case localSend

    var id: String { rawValue }

    var title: String {
        switch self {
        case .aiStats: "AI Stats"
        case .markets: "Stocks & Crypto"
        case .audioControl: "Audio Control"
        case .thaw: "Thaw"
        case .dockDoor: "DockDoor"
        case .localSend: "LocalSend"
        }
    }

    /// A plain one-line statement of what works and what does not.
    var summary: String {
        switch self {
        case .aiStats:
            "Totals from the agent activity already recorded on this Mac. No new reader, no account, nothing sent anywhere."
        case .markets:
            "Off until you switch it on. Quotes come from public endpoints and only the four symbols below are requested."
        case .audioControl:
            "You can switch the system output device here. Per-app volume sliders need a Core Audio process tap this build does not create."
        case .thaw:
            "You can hide Droppy's own menu bar icons here. macOS has no public API to hide other apps' icons."
        case .dockDoor:
            "A list of open windows is available with public APIs. Live previews on Dock hover need screen-recording access and a private Dock hook, so they are not in this build."
        case .localSend:
            "Files in Clips can be shared to nearby Macs with AirDrop, a public Apple API. The LocalSend peer protocol itself is not implemented here."
        }
    }

    /// The store name that opens this detail, so routing is testable.
    static func forStoreName(_ name: String) -> DropletDetail? {
        allCases.first { $0.title == name }
    }

    /// True when the detail offers at least one working control, not just an
    /// explanation. Used for honest row labels.
    var hasWorkingControl: Bool { self != .dockDoor && self != .localSend }
}
