import SwiftUI
import UniformTypeIdentifiers

extension IslandNotesView {
    var composer: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus.circle.fill")
                .font(.system(size: 15))
                .foregroundStyle(editing == .draft ? DroppyUI.caution : .white.opacity(0.3))

            TextField("", text: $draft, prompt: Text(L10n.s("Add a note or to-do\u{2026}")).foregroundStyle(.white.opacity(0.35)))
                .accessibilityLabel(L10n.s("Add a note or to-do"))
                .textFieldStyle(.plain)
                .font(DroppyUI.emphasisFont())
                .frame(height: DroppyUI.scaled(15))
                .foregroundStyle(.white)
                .focused($editing, equals: .draft)
                .onSubmit(addNote)
                .onExitCommand { enterList() }
                .onKeyPress(.downArrow) {
                    enterList()
                    return .handled
                }
                .onChange(of: draft) { old, text in
                    if text.isEmpty { dismissedPhrase = nil }
                    // The first Backspace at the end after a date was found turns the date
                    // down and keeps the words. (The field's editor takes the key before
                    // SwiftUI's key handlers, so it's read from the text.)
                    if let match = Self.dateTurnedDown(old: old, new: text, dismissed: dismissedPhrase) {
                        draft = old
                        withAnimation(ListMotion.animation(.snappy(duration: 0.15), reduceMotion: reduceMotion)) {
                            dismissedPhrase = match
                        }
                    }
                }

            if let match = draftMatch {
                Button {
                    withAnimation(ListMotion.animation(.snappy(duration: 0.15), reduceMotion: reduceMotion)) {
                        dismissedPhrase = match.phrase
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "calendar")
                            .font(.system(size: 9.5, weight: .semibold))
                            .accessibilityHidden(true)
                        Text(NoteDue.label(due: match.dueAt, hasTime: match.hasTime, now: clockNow))
                            .font(DroppyUI.bodyFont(.semibold))
                    }
                    .foregroundStyle(DroppyUI.amber)
                    .padding(.horizontal, 8)
                    .frame(height: 21)
                    .liquidGlassPill(in: Capsule(style: .continuous), tint: DroppyUI.amber, interactive: true, darkVeil: 0.18)
                    .fixedSize()
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(IslandAccessibility.suggestedDue(label: NoteDue.label(due: match.dueAt, hasTime: match.hasTime, now: clockNow)))
                .accessibilityHint(L10n.s("Keeps the phrase as text instead of a due date"))
                .help(L10n.f("Due %@ from \u{201C}%@\u{201D}. Backspace or click to keep it as text.", NoteDue.label(due: match.dueAt, hasTime: match.hasTime, now: clockNow), match.phrase))
                .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
            }

            Button { important.toggle() } label: {
                Image(systemName: important ? "star.fill" : "star")
                    .font(.system(size: 12))
                    .foregroundStyle(important ? DroppyUI.amber : .white.opacity(0.3))
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(DroppyPressStyle())
            .accessibilityLabel(IslandAccessibility.starToggle(isStarred: important, subject: ""))
            .accessibilityAddTraits(important ? .isSelected : [])
            .help(important ? L10n.s("Starred: shows in the island") : L10n.s("Star to show it in the island"))

            if !trimmedDraft.isEmpty {
                Button(action: addNote) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(AgentInk.onBright)
                        .frame(width: 22, height: 22)
                        .background(DroppyUI.caution, in: Circle())
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(L10n.s("Add note"))
                .help(L10n.s("Add (Return)"))
                .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background {
            Capsule(style: .continuous)
                .fill(Color.black.opacity(editing == .draft ? 0.36 : 0.26))
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(
                            editing == .draft ? LiquidGlassRim.pill(tint: DroppyUI.caution) : LiquidGlassRim.card(),
                            lineWidth: 0.6
                        )
                }
        }
        .animation(ListMotion.animation(.easeOut(duration: 0.15), reduceMotion: reduceMotion), value: editing == .draft)
        .animation(ListMotion.animation(.snappy(duration: 0.18), reduceMotion: reduceMotion), value: trimmedDraft.isEmpty)
        .animation(ListMotion.animation(.snappy(duration: 0.18), reduceMotion: reduceMotion), value: draftMatch?.phrase)
    }

    var searchRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(editing == .search ? 0.7 : 0.35))
            TextField("", text: $query, prompt: Text(L10n.s("Search notes")).foregroundStyle(.white.opacity(0.3)))
                .accessibilityLabel(L10n.s("Search notes"))
                .textFieldStyle(.plain)
                .font(DroppyUI.emphasisFont())
                .frame(height: DroppyUI.scaled(15))
                .foregroundStyle(.white)
                .focused($editing, equals: .search)
                .onExitCommand {
                    if query.isEmpty { searchShown = false; enterList() } else { query = "" }
                }
                .onSubmit { enterList() }
            if let tagFilter {
                Button {
                    withAnimation(ListMotion.animation(.snappy(duration: 0.15), reduceMotion: reduceMotion)) {
                        self.tagFilter = nil
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("#" + tagFilter).font(DroppyUI.bodyFont(.semibold))
                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(TagChip.tint)
                    .padding(.horizontal, 8)
                    .frame(height: 21)
                    .liquidGlassPill(in: Capsule(style: .continuous), tint: TagChip.tint, interactive: true, darkVeil: 0.18)
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(L10n.f("Remove #%@ filter", tagFilter))
                .help(L10n.s("Show every note"))
            }
            if !query.isEmpty {
                Text("\(ordered.pending.count + ordered.done.count)")
                    .font(DroppyUI.bodyFont(.semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.4))
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(.white.opacity(0.35))
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(L10n.s("Clear search"))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background {
            Capsule(style: .continuous)
                .fill(Color.black.opacity(editing == .search ? 0.36 : 0.26))
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(
                            editing == .search ? LiquidGlassRim.pill(tint: DroppyUI.caution) : LiquidGlassRim.card(),
                            lineWidth: 0.6
                        )
                }
        }
    }

    var emptyState: some View {
        EmptyState(
            icon: "square.and.pencil",
            title: L10n.s("Nothing here yet"),
            subtitle: L10n.s("Type above and press Return. Add a time in plain words, like \u{201C}call mum tomorrow 5pm\u{201D}, \u{201C}fri\u{201D} or \u{201C}in 2h\u{201D}, and it becomes the due date.")
                + "\n\n"
                + L10n.s("Drop text, a link or a file here to keep it in a note. Star one to keep it on the closed notch."),
            iconTint: DroppyUI.caution.opacity(0.8),
            subtitleWidth: 320
        )
    }

    var clearDoneButton: some View {
        Button {
            mutate { store.clearCompletedNotes() }
        } label: {
            Text(L10n.s("Clear"))
                .font(DroppyUI.bodyFont(.medium))
                .foregroundStyle(.white.opacity(0.5))
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(L10n.s("Clear completed notes"))
        .help(L10n.s("Remove finished notes"))
    }

    // MARK: Actions

    /// Note changes animate their rows in and out; typing stays instant.
}
