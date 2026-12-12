import AppKit
import Combine
import SwiftUI

/// Per-display island state, so each screen opens and closes independently.
@MainActor
final class IslandState: ObservableObject {
    @Published var isExpanded = false
    /// Stays true through the close, so the open panel can retract into the
    /// notch instead of being cut off when the window shrinks.
    @Published var isPanelMounted = false
    /// The closed pill's size; the window can be larger while it animates.
    @Published var compactSize = CGSize(width: 340, height: 32)
    /// One wing's width as the closed pill measured it (content plus padding);
    /// nil until it has. The window hugs this rather than a fixed allowance.
    @Published var compactWing: CGFloat?
    /// Something other than the hover asked for a particular place to open.
    @Published var destination: NotchHUDView.Destination? {
        didSet { destinationGeneration &+= 1 }
    }
    /// Incremented even when the same destination is requested twice, so a
    /// delayed cleanup cannot erase a newer rapid request with equal value.
    var destinationGeneration: UInt64 = 0
    /// Set by the "New note" shortcut: Notes takes the keyboard in its add field.
    @Published var composeNote = false
    /// Timestamp of the last in-panel interaction. The panel shrinks when you
    /// switch tabs, so hold it open briefly instead of collapsing under the pointer.
    var lastInteraction = Date.distantPast {
        didSet { interactionDidChange?() }
    }
    /// Owned by the display's panel; lets interaction deadlines be rechecked
    /// without a frame-rate polling timer.
    var interactionDidChange: (@MainActor () -> Void)?
    /// True while a text field in the island (a note, or the Clips search) has focus.
    /// It keeps the island open while typing.
    var isEditingText = false {
        didSet {
            if oldValue != isEditingText { interactionDidChange?() }
        }
    }
    /// Gives the island the keyboard, for a field that focuses itself.
    var makeKey: () -> Void = {}
}
