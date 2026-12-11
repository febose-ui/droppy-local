import SwiftUI

// MARK: - Quick add
//
// The one-line task composer: plain words for the title, a time phrase for
// the due date, a #tag for the subject. Lives apart from the list so the
// parsing-adjacent UI reads on its own.

extension IslandHomeworkView {
    // MARK: Quick add

    var trimmedDraft: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    static func composerStacks(scale: CGFloat = DroppyUI.typeScale) -> Bool {
        DroppyUI.isLargeType(scale: scale)
    }

    var composer: some View {
        Group {
            if Self.composerStacks() {
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        plusIcon
                        composerField
                    }
                    HStack(spacing: 6) {
                        duePreview
                        Spacer(minLength: 0)
                        addButton
                    }
                }
                .padding(.vertical, 6)
            } else {
                HStack(spacing: 6) {
                    plusIcon
                    composerField
                    duePreview
                    addButton
                }
                .frame(height: 28)
            }
        }
        .padding(.horizontal, DroppyUI.Space.m)
        .frame(minHeight: 28)
        .background(Color.white.opacity(composing ? 0.08 : 0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onChange(of: draft) { _, _ in island.lastInteraction = Date() }
        // Typing a task with the pointer off the panel used to let the island
        // collapse and take the half-typed task with it; every other field
        // in the island holds it open the same way.
        .onChange(of: composing) { _, focused in island.isEditingText = focused }
        .onDisappear { island.isEditingText = false }
    }

    private var plusIcon: some View {
        Image(systemName: "plus")
            .font(DroppyUI.bodyFont(.bold))
            .foregroundStyle(DroppyUI.textTertiary)
            .accessibilityHidden(true)
    }

    private var composerField: some View {
        TextField(L10n.s("Add a task \u{2014} \u{201C}Essay plan fri #Geography\u{201D}"), text: $draft)
            .accessibilityLabel(L10n.s("Add homework task"))
            .textFieldStyle(.plain)
            .font(DroppyUI.emphasisFont())
            .focused($composing)
            .onSubmit(add)
    }

    @ViewBuilder
    private var duePreview: some View {
        if let preview = HomeworkBoard.parseQuickAdd(trimmedDraft, now: Date()) {
            Text(islandDueLabel(preview.due))
                .font(DroppyUI.bodyFont())
                .monospacedDigit()
                .foregroundStyle(DroppyUI.textSecondary)
                .lineLimit(1)
                .fixedSize()
        }
    }

    private var addButton: some View {
        Button(action: add) {
            Text(L10n.s("Add"))
                .font(DroppyUI.captionFont(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, DroppyUI.Space.sm)
                .padding(.vertical, DroppyUI.Space.xs)
                .background(DroppyUI.amber.opacity(trimmedDraft.isEmpty ? 0.25 : 0.85), in: Capsule())
        }
        .buttonStyle(DroppyPressStyle())
        .disabled(trimmedDraft.isEmpty)
    }

    func add() {
        guard !trimmedDraft.isEmpty else { return }
        withAnimation(ListMotion.animation(.spring(response: 0.26, dampingFraction: 0.82), reduceMotion: reduceMotion)) {
            if store.addLocalTask(from: trimmedDraft) != nil { draft = "" }
        }
        island.lastInteraction = Date()
    }
}
