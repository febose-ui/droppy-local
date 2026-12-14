import SwiftUI

/// The design fonts wrap NSFont and the palette uses computed colours. Read
/// the actual window environment before constructing either on the first frame.
/// Reading these values inside body also invalidates it on system changes.
struct DroppyDisplayPreferences: DynamicProperty {
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.snapshotIncreaseContrast) private var snapshotContrast

    @MainActor func apply() {
        DroppyUI.updateTypeScale(size)
        DroppyUI.updateIncreasedContrast(snapshotOverride: snapshotContrast || contrast == .increased)
    }
}
