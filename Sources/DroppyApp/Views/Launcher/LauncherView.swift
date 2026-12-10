import AppKit
import SwiftUI

/// The keyboard-first Pulse surface. Results are compact, grouped, and always
/// reachable without the pointer; every row has a real activation behind it.
struct LauncherView: View {
    @ObservedObject var center: LauncherCenter
    var onClose: (() -> Void)? = nil
    @ObservedObject private var l10n = L10n.shared
    @FocusState private var isSearching: Bool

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
        .frame(width: 640, height: 460)
        .background(DroppyUI.Palette.launcherBackground)
        .clipShape(RoundedRectangle(cornerRadius: DroppyUI.rWindow, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: DroppyUI.rWindow, style: .continuous)
                .strokeBorder(DroppyUI.stroke, lineWidth: 1)
        }
        .onAppear { isSearching = true }
        .onExitCommand { dismiss() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(DroppyUI.font(16, .medium))
                .foregroundStyle(DroppyUI.textSecondary)
            let placeholder = L10n.s("Search Pulse — apps, files, settings, clips…")
            TextField(placeholder, text: Binding(
                get: { center.query },
                set: { center.setQuery($0) }
            ))
            .textFieldStyle(.plain)
            .font(DroppyUI.titleFont())
            .foregroundStyle(DroppyUI.text)
            .accessibilityLabel(placeholder)
            .focused($isSearching)
            .onSubmit { submit() }
            .onKeyPress(.upArrow) { center.moveSelection(-1); return .handled }
            .onKeyPress(.downArrow) { center.moveSelection(1); return .handled }
            .onKeyPress(.return) { submit(); return .handled }
            .onKeyPress(.escape) { dismiss(); return .handled }
            Button { dismiss() } label: {
                Text(L10n.s("esc"))
                    .font(DroppyUI.captionFont(.semibold))
                    .foregroundStyle(DroppyUI.textTertiary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(DroppyUI.card, in: Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel(L10n.s("Close"))
        }
        .padding(.horizontal, 18)
        .frame(height: 58)
    }

    private func submit() {
        if center.evaluation != nil && center.flatItems.isEmpty {
            center.copyEvaluation()
        } else {
            center.activateSelected()
        }
    }

    private func answerRow(_ evaluation: LauncherEvaluation) -> some View {
        let display = LauncherEvaluator.display(evaluation)
        return Button { center.copyEvaluation() } label: {
            HStack(spacing: 12) {
                Image(systemName: "equal.circle.fill")
                    .font(DroppyUI.font(18))
                    .foregroundStyle(DroppyUI.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(display.title)
                        .font(DroppyUI.display(15, .semibold))
                        .foregroundStyle(DroppyUI.text)
                        .lineLimit(1)
                    if let detail = display.detail {
                        Text(detail)
                            .font(DroppyUI.captionFont())
                            .foregroundStyle(DroppyUI.textSecondary)
                    }
                }
                Spacer(minLength: 0)
                Text(L10n.s("↵ copy"))
                    .font(DroppyUI.captionFont())
                    .foregroundStyle(DroppyUI.textTertiary)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
            .notchSurface(corner: DroppyUI.rSmall)
        }
        .buttonStyle(DroppyPressStyle())
    }

    private var results: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 4) {
                if center.sections.isEmpty {
                    emptyState
                } else {
                    ForEach(center.sections) { section in
                        sectionHeader(section.group)
                        ForEach(section.items) { item in
                            resultRow(item)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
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
    }

    private func resultRow(_ item: LauncherItem) -> some View {
        let selected = item.id == center.selectedID
        return Button { center.activate(item) } label: {
            HStack(spacing: 10) {
                Image(systemName: item.symbol)
                    .font(DroppyUI.titleFont())
                    .foregroundStyle(selected ? DroppyUI.accent : DroppyUI.textSecondary)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .font(DroppyUI.emphasisFont(.medium))
                        .foregroundStyle(DroppyUI.text)
                        .lineLimit(1)
                    if let subtitle = item.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(DroppyUI.captionFont())
                            .foregroundStyle(DroppyUI.textTertiary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "return")
                        .font(DroppyUI.bodyFont(.semibold))
                        .foregroundStyle(DroppyUI.textTertiary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
            .notchSurface(highlighted: selected, corner: DroppyUI.rSmall)
        }
        .buttonStyle(DroppyPressStyle())
        .onHover { hovering in if hovering { center.select(item) } }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: center.query.isEmpty ? "bolt.horizontal.circle" : "magnifyingglass")
                .font(DroppyUI.font(26))
                .foregroundStyle(DroppyUI.textTertiary)
            Text(center.query.isEmpty ? L10n.s("Type to search with Pulse") : L10n.f("No matches for “%@”", center.query))
                .font(DroppyUI.emphasisFont())
                .foregroundStyle(DroppyUI.textSecondary)
            if center.query.isEmpty {
                Text(L10n.s("Try an app, a file, a setting, or maths like 12 * (3 + 4)."))
                    .font(DroppyUI.captionFont())
                    .foregroundStyle(DroppyUI.textTertiary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 70)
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
    }
}
