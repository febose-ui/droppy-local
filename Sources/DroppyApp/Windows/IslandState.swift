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
    /// Something other than the hover asked for a particular place to open.
    @Published var destination: NotchHUDView.Destination?
    /// Horizontal trackpad swipes over the shelf: -1 back, +1 forward.
    let swipes = PassthroughSubject<Int, Never>()
    /// Timestamp of the last in-panel interaction. The panel shrinks when you
    /// switch tabs, so hold it open briefly instead of collapsing under the pointer.
    var lastInteraction = Date.distantPast
    /// True while a text field in the island (a note, or the Clips search) has focus.
    /// It keeps the island open while typing.
    var isEditingText = false
    /// Gives the island the keyboard, for a field that focuses itself.
    var makeKey: () -> Void = {}
}
