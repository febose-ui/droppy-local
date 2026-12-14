import SwiftUI

/// Snapshot-matrix overrides for read-only accessibility environment values
/// (scripts/render-a11y-matrix.sh). Production leaves these false and the
/// views fall back to the real system values; the offscreen renderer injects
/// them per pass so the display-variant matrix can be rendered on any host.
struct SnapshotReduceTransparencyKey: EnvironmentKey {
    static let defaultValue = false
}

struct SnapshotIncreaseContrastKey: EnvironmentKey {
    static let defaultValue = false
}

/// Deterministic clock injected only by SnapshotRenderer. Production leaves
/// it nil and every view keeps using the real timeline clock.
struct SnapshotNowKey: EnvironmentKey {
    static let defaultValue: Date? = nil
}

extension EnvironmentValues {
    var snapshotReduceTransparency: Bool {
        get { self[SnapshotReduceTransparencyKey.self] }
        set { self[SnapshotReduceTransparencyKey.self] = newValue }
    }

    var snapshotIncreaseContrast: Bool {
        get { self[SnapshotIncreaseContrastKey.self] }
        set { self[SnapshotIncreaseContrastKey.self] = newValue }
    }

    var snapshotNow: Date? {
        get { self[SnapshotNowKey.self] }
        set { self[SnapshotNowKey.self] = newValue }
    }
}
