import SwiftUI

final class ClipRowBuildProbe {
    private(set) var counts: [UUID: Int] = [:]

    func record(_ id: UUID) {
        counts[id, default: 0] += 1
    }

    var total: Int { counts.values.reduce(0, +) }
    func count(for id: UUID) -> Int { counts[id] ?? 0 }
    func reset() { counts.removeAll() }
}

private struct ClipRowBuildProbeKey: EnvironmentKey {
    static let defaultValue: ClipRowBuildProbe? = nil
}

extension EnvironmentValues {
    var clipRowBuildProbe: ClipRowBuildProbe? {
        get { self[ClipRowBuildProbeKey.self] }
        set { self[ClipRowBuildProbeKey.self] = newValue }
    }
}

struct ClipRowFingerprint: Equatable {
    let item: ClipboardItem
    let status: ClipFileAvailability
    let copied: Bool
    let keyboardSelected: Bool
    var showTitles: Bool = true
    let showTags: Bool
    let showSource: Bool
    let sourceRevision: UInt64
    let canLocate: Bool
    let nearbyAvailable: Bool
    let savesToNotes: Bool
    let reduceMotion: Bool

    var id: UUID { item.id }
}

/// Equatable row shell: inserting a clip changes one identity, while unchanged
/// rows keep the same fingerprint and SwiftUI does not re-evaluate their bodies.
struct ClipRowRender<Content: View>: View, Equatable {
    let fingerprint: ClipRowFingerprint
    let content: Content

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.fingerprint == rhs.fingerprint
    }

    @Environment(\.clipRowBuildProbe) private var probe

    init(fingerprint: ClipRowFingerprint, @ViewBuilder content: () -> Content) {
        self.fingerprint = fingerprint
        self.content = content()
    }

    var body: some View {
        probe?.record(fingerprint.id)
        return content
    }
}
