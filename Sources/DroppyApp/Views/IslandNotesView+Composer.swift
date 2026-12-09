import SwiftUI
import UniformTypeIdentifiers

extension IslandNotesView {
    var composer: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus.circle.fill")
                .font(DroppyUI.titleFont())
                .foregroundStyle(editing == .draft ? DroppyUI.caution : DroppyUI.whiteForeground(0.3))

            TextField("", text: $draft, prompt: Text(L10n.s("Add a note or to-do\u{2026}")).foregroundStyle(DroppyUI.whitePlaceholder(0.35)))
                .accessibilityLabel(L10n.s("Add a note or to-do"))
                .textFieldStyle(.plain)
                .font(DroppyUI.emphasisFont())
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
                        withAnimation(ListMotion.animation(.snappy(duration: 0.15), reduceMotion: reduceMotion)) { dismissedPhrase = match }
                    }
                }

            if let match = draftMatch {
                Button {
                    withAnimation(ListMotion.animation(.snappy(duration: 0.15), reduceMotion: reduceMotion)) { dismissedPhrase = match.phrase }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "calendar").font(DroppyUI.captionFont(.semibold))
                        Text(NoteDue.label(due: match.dueAt, hasTime: match.hasTime)).font(DroppyUI.bodyFont(.semibold))
                    }
                    .foregroundStyle(DroppyUI.amber)
                    .padding(.horizontal, DroppyUI.Space.sm)
                    .frame(height: 20)
                    .background(DroppyUI.amber.opacity(0.14), in: Capsule())
                    .fixedSize()
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(IslandAccessibility.suggestedDue(label: NoteDue.label(due: match.dueAt, hasTime: match.hasTime)))
                .accessibilityHint(L10n.s("Keeps the phrase as text instead of a due date"))
                .help(L10n.f("Due %@ from \u{201C}%@\u{201D}. Backspace or click to keep it as text.", NoteDue.label(due: match.dueAt, hasTime: match.hasTime), match.phrase))
                .transition(.scale.combined(with: .opacity))
            }

            Button { important.toggle() } label: {
                Image(systemName: important ? "star.fill" : "star")
                    .font(DroppyUI.emphasisFont())
                    .foregroundStyle(important ? DroppyUI.amber : DroppyUI.whiteForeground(0.3))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(DroppyPressStyle())
            .accessibilityLabel(IslandAccessibility.starToggle(isStarred: important, subject: ""))
            .accessibilityAddTraits(important ? .isSelected : [])
            .help(important ? L10n.s("Starred: shows in the island") : L10n.s("Star to show it in the island"))

            if !trimmedDraft.isEmpty {
                Button(action: addNote) {
                    Image(systemName: "arrow.up")
                        .font(DroppyUI.bodyFont(.bold))
                        .foregroundStyle(AgentInk.onBright)
                        .frame(width: 22, height: 22)
                        .background(DroppyUI.caution, in: Circle())
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(L10n.s("Add note"))
                .help(L10n.s("Add (Return)"))
                .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, DroppyUI.Space.m)
        .frame(height: 38)
        .background(.white.opacity(editing == .draft ? 0.07 : 0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(editing == .draft ? DroppyUI.caution.opacity(0.45) : .white.opacity(0.06), lineWidth: 1)
        }
        .animation(ListMotion.animation(.easeOut(duration: 0.15), reduceMotion: reduceMotion), value: editing == .draft)
        .animation(ListMotion.animation(.snappy(duration: 0.18), reduceMotion: reduceMotion), value: trimmedDraft.isEmpty)
        .animation(ListMotion.animation(.snappy(duration: 0.18), reduceMotion: reduceMotion), value: draftMatch?.phrase)
    }

    var searchRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(DroppyUI.bodyFont(.semibold))
                .foregroundStyle(DroppyUI.whiteForeground(editing == .search ? 0.7 : 0.35))
            TextField("", text: $query, prompt: Text(L10n.s("Search notes")).foregroundStyle(DroppyUI.whitePlaceholder(0.3)))
                .accessibilityLabel(L10n.s("Search notes"))
                .textFieldStyle(.plain)
                .font(DroppyUI.emphasisFont())
                .foregroundStyle(.white)
                .focused($editing, equals: .search)
                .onExitCommand {
                    if query.isEmpty { searchShown = false; enterList() } else { query = "" }
                }
                .onSubmit { enterList() }
            if let tagFilter {
                Button { withAnimation(ListMotion.animation(.snappy(duration: 0.15), reduceMotion: reduceMotion)) { self.tagFilter = nil } } label: {
                    HStack(spacing: 4) {
                        Text("#" + tagFilter).font(DroppyUI.bodyFont(.semibold))
                        Image(systemName: "xmark").font(DroppyUI.captionFont(.bold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(TagChip.tint)
                    .padding(.horizontal, DroppyUI.Space.sm)
                    .frame(height: 20)
                    .background(TagChip.tint.opacity(0.15), in: Capsule())
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(L10n.f("Remove #%@ filter", tagFilter))
                .help(L10n.s("Show every note"))
            }
            if !query.isEmpty {
                Text("\(ordered.pending.count + ordered.done.count)")
                    .font(DroppyUI.bodyFont(.semibold).monospacedDigit())
                    .foregroundStyle(DroppyUI.whiteForeground(0.4))
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(DroppyUI.bodyFont()).foregroundStyle(DroppyUI.whiteForeground(0.35))
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityLabel(L10n.s("Clear search"))
            }
        }
        .padding(.horizontal, DroppyUI.Space.m)
        .frame(height: 30)
        .background(.white.opacity(editing == .search ? 0.06 : 0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    var emptyState: some View {
        EmptyState(
            icon: "square.and.pencil",
            title: L10n.s("Nothing here yet"),
            subtitle: L10n.s("Type above and press Return. Add a time in plain words, like \u{201C}call mum tomorrow 5pm\u{201D}, \u{201C}fri\u{201D} or \u{201C}in 2h\u{201D}, and it becomes the due date.") + "\n" + L10n.s("Drop text, a link or a file here to keep it in a note. Star one to keep it on the closed notch."),
            actionTitle: L10n.s("Write a note"),
            action: {
                island.makeKey()
                editing = .draft
            },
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
                .foregroundStyle(DroppyUI.whiteForeground(0.5))
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(L10n.s("Clear completed notes"))
        .help(L10n.s("Remove finished notes"))
    }

}
