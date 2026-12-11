import AppKit
import SwiftUI

/// The keyboard-first Pulse surface. Results are compact, grouped, and always
/// reachable without the pointer; every row has a real activation behind it.
struct LauncherView: View {
    @ObservedObject var center: LauncherCenter
    var onClose: (() -> Void)? = nil
    @ObservedObject private var l10n = L10n.shared
    @FocusState private var isSearching: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The panel and this view share one size, so the window can never be
    /// smaller than the content it hosts.
    static let contentSize = CGSize(width: 640, height: 460)

    /// A query publishes local results first and the merged file index
    /// second. Counting those publishes keeps "No matches" from flashing
    /// while the slower index is still answering.
    @State private var publishCount = 0
    /// Set only by ↑/↓: keyboard moves scroll their row into view, while
    /// pointer hover selection leaves the list where the reader put it.
    @State private var scrollTarget: String?

    private func dismiss() {
        onClose?()
        center.close()
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let failure = center.actionFailure {
                Divider().background(DroppyUI.stroke)
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(DroppyUI.amber)
                    Text(failure)
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(DroppyUI.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            if let evaluation = center.evaluation {
                Divider().background(DroppyUI.stroke)
                answerRow(evaluation)
            }
            Divider().background(DroppyUI.stroke)
            results
            footer
        }
        .id(l10n.revision)
        .frame(width: Self.contentSize.width, height: Self.contentSize.height)
        .background(Color(hex: "#0B0B0E"))
        .clipShape(RoundedRectangle(cornerRadius: DroppyUI.rWindow, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: DroppyUI.rWindow, style: .continuous)
                .strokeBorder(DroppyUI.stroke, lineWidth: 1)
        }
        // `placeAndShow` mounts this content before it makes the panel key.
        // A task runs after the mount turn, so the field really takes the
        // keyboard instead of focusing into a window that isn't key yet.
        .task { isSearching = true }
        // Re-entering an already-mounted panel (the Command Center's Pulse
        // tile) still puts the caret back in search.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if note.object is LauncherPanel { isSearching = true }
        }
        .onChange(of: center.query) { _, _ in publishCount = 0 }
        .onChange(of: center.resultsVersion) { _, _ in publishCount += 1 }
        .onExitCommand { center.close() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(DroppyUI.font(16, .medium))
                .foregroundStyle(DroppyUI.textSecondary)
                .accessibilityHidden(true)
            TextField(L10n.s("Search Pulse — apps, files, settings, clips…"), text: Binding(
                get: { center.query },
                set: { center.setQuery($0) }
            ))
            .textFieldStyle(.plain)
            .font(DroppyUI.titleFont())
            .foregroundStyle(DroppyUI.text)
            .accessibilityLabel(placeholder)
            .focused($isSearching)
            .onSubmit { submit() }
            .onKeyPress(.upArrow) { moveSelection(-1); return .handled }
            .onKeyPress(.downArrow) { moveSelection(1); return .handled }
            .onKeyPress(.return) { submit(); return .handled }
            .onKeyPress(.escape) { center.close(); return .handled }
            // A real target for the key cap: the glyph stays small, but the
            // click area is a full pointer-sized square.
            Button { center.close() } label: {
                Text(L10n.s("esc"))
                    .font(DroppyUI.font(9.5, .semibold))
                    .foregroundStyle(DroppyUI.textTertiary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(DroppyUI.card, in: Capsule(style: .continuous))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.s("Close"))
            .help(L10n.s("Close (Esc)"))
        }
        .padding(.horizontal, 18)
        .frame(height: 58)
    }

    private func moveSelection(_ delta: Int) {
        center.moveSelection(delta)
        scrollTarget = center.selectedID
    }

    /// Return follows the top card: rows keep their launch/activation meaning,
    /// and the evaluator answer is copied only when there are no rows.
    private func submit() {
        if center.sections.isEmpty,
           let evaluation = center.evaluation,
           !Self.isError(evaluation) {
            center.copyEvaluation()
        } else {
            center.activateSelected()
        }
    }

    private static func isError(_ evaluation: LauncherEvaluation) -> Bool {
        if case .error = evaluation { return true }
        return false
    }

    @ViewBuilder
    private func answerRow(_ evaluation: LauncherEvaluation) -> some View {
        let display = LauncherEvaluator.display(evaluation)
        if Self.isError(evaluation) {
            answerCard(title: display.title, detail: display.detail, isError: true)
                .help(display.title)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        } else {
            Button { center.copyEvaluation() } label: {
                answerCard(title: display.title, detail: display.detail, isError: false)
            }
            .buttonStyle(DroppyPressStyle())
            .accessibilityHint(L10n.s("Copy"))
            .help(display.title)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private func answerCard(title: String, detail: String?, isError: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "equal.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(isError ? DroppyUI.test : DroppyUI.accent)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(DroppyUI.display(15, .semibold))
                    .foregroundStyle(isError ? DroppyUI.test : DroppyUI.text)
                    // An error explains itself; a result stays one line.
                    .lineLimit(isError ? 2 : 1)
                    .truncationMode(.tail)
                if let detail {
                    Text(detail)
                        .font(DroppyUI.font(9.5))
                        .foregroundStyle(DroppyUI.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            Spacer(minLength: 0)
            if !isError {
                Text(L10n.s("↵ copy"))
                    .font(DroppyUI.captionFont())
                    .foregroundStyle(DroppyUI.textTertiary)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .notchSurface(corner: DroppyUI.rSmall)
        .accessibilityElement(children: .combine)
    }

    private var results: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(center.sections) { section in
                        sectionHeader(section.group)
                        ForEach(section.items) { item in
                            resultRow(item)
                                .id(item.id)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .overlay {
                if showsEmptyState {
                    emptyState
                        // Informational only: it must not swallow scrolling
                        // or clicks meant for the list underneath.
                        .allowsHitTesting(false)
                }
            }
            .onChange(of: scrollTarget) { _, id in
                guard let id else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                    proxy.scrollTo(id, anchor: .center)
                }
            }
        }
    }

    private var showsEmptyState: Bool {
        guard center.sections.isEmpty, center.evaluation == nil else { return false }
        let trimmed = center.query.trimmingCharacters(in: .whitespacesAndNewlines)
        // An empty field has nothing to wait for; a typed query waits for the
        // file index's second publish before claiming there are no matches.
        return trimmed.isEmpty || publishCount >= 2
    }

    private func sectionHeader(_ group: LauncherGroup) -> some View {
        HStack(spacing: 6) {
            Image(systemName: group.symbol)
                .font(DroppyUI.captionFont())
            Text(group.title.uppercased())
                .font(DroppyUI.captionFont(.semibold))
            Spacer()
        }
        .foregroundStyle(DroppyUI.textTertiary)
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(group.title))
        .accessibilityAddTraits(.isHeader)
    }

    private func resultRow(_ item: LauncherItem) -> some View {
        let selected = item.id == center.selectedID
        return Button { center.activate(item) } label: {
            HStack(spacing: 10) {
                Image(systemName: item.symbol)
                    .font(DroppyUI.titleFont())
                    .foregroundStyle(selected ? DroppyUI.accent : DroppyUI.textSecondary)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .font(DroppyUI.emphasisFont(.medium))
                        .foregroundStyle(DroppyUI.text)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if let subtitle = item.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(DroppyUI.captionFont())
                            .foregroundStyle(DroppyUI.textTertiary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                Spacer(minLength: 0)
                // Reserve the return-key slot in both states: selecting a row
                // must never change how much width its title has.
                Image(systemName: "return")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(DroppyUI.textTertiary)
                    .frame(width: 14)
                    .opacity(selected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
            .notchSurface(highlighted: selected, corner: DroppyUI.rSmall)
        }
        .buttonStyle(DroppyPressStyle())
        .onHover { hovering in if hovering { center.select(item) } }
        .help(item.title)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: center.query.isEmpty ? "bolt.horizontal.circle" : "magnifyingglass")
                .font(DroppyUI.font(26))
                .foregroundStyle(DroppyUI.textTertiary)
                .accessibilityHidden(true)
            Text(center.query.isEmpty ? L10n.s("Type to search with Pulse") : L10n.f("No matches for “%@”", center.query))
                .font(DroppyUI.emphasisFont())
                .foregroundStyle(DroppyUI.textSecondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .truncationMode(.tail)
                .frame(maxWidth: 420)
            if center.query.isEmpty {
                Text(L10n.s("Try an app, a file, a setting, or maths like 12 * (3 + 4)."))
                    .font(DroppyUI.captionFont())
                    .foregroundStyle(DroppyUI.textTertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 24)
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        HStack(spacing: 14) {
            hint(L10n.s("↑↓"), L10n.s("navigate"))
            hint(L10n.s("↩"), L10n.s("open"))
            hint(L10n.s("esc"), L10n.s("close"))
            Spacer()
            Text(L10n.s("Pulse"))
                .font(DroppyUI.captionFont(.semibold))
                .foregroundStyle(DroppyUI.textTertiary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 18)
        .frame(height: 34)
        .background(DroppyUI.cardSunken)
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(DroppyUI.captionFont(.semibold))
                .foregroundStyle(DroppyUI.textSecondary)
            Text(label)
                .font(DroppyUI.captionFont())
                .foregroundStyle(DroppyUI.textTertiary)
        }
        .accessibilityElement(children: .combine)
    }
}
