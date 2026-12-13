import SwiftUI
import os

/// Measurement-only probe. SwiftUI can evaluate rows on more than one
/// worker while a test reads the totals, so every mutation and read takes
/// the same lock; the unchecked conformance is that lock invariant.
final class ClipRowBuildProbe: Sendable {
    private let storage = OSAllocatedUnfairLock(initialState: [UUID: Int]())

    var counts: [UUID: Int] { storage.withLock { $0 } }

    func record(_ id: UUID) {
        storage.withLock { $0[id, default: 0] += 1 }
    }

    var total: Int { storage.withLock { $0.values.reduce(0, +) } }
    func count(for id: UUID) -> Int { storage.withLock { $0[id] ?? 0 } }
    func reset() { storage.withLock { $0.removeAll() } }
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

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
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
