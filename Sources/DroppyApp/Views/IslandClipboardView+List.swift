import SwiftUI
import ImageIO
import UniformTypeIdentifiers

extension IslandClipboardView {
    // MARK: Card

    var cardContent: some View {
        let filtered = clipboard.filteredItems
        return VStack(spacing: 8) {
            searchField
            if showFilters { filterPills }
            if clipboard.historyUnavailable {
                ClipboardHistoryRecoveryState(retry: clipboard.reloadHistory)
            } else if clipboard.items.isEmpty {
                emptyState
            } else if filtered.isEmpty {
                EmptyState(icon: "magnifyingglass", title: L10n.s("No matching clips"), subtitle: L10n.s("Try another search or filter"))
            } else if (layoutOverride ?? layout) == "New clipboard" {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(filtered) { clipCard($0) }
                    }
                    .padding(DroppyUI.Space.xxs)
                }
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 4) {
                        ForEach(filtered) { item in
                            clipRow(item)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(DroppyUI.captionFont())
                .foregroundStyle(Color.secondary)
            TextField(L10n.s("Search clips"), text: $clipboard.searchQuery)
                .accessibilityLabel(L10n.s("Search clips"))
                .textFieldStyle(.plain)
                .font(DroppyUI.captionFont())
                .foregroundStyle(Color.primary)
                .focused($searchFocused)
        }
        .padding(.horizontal, DroppyUI.Space.sm)
        .padding(.vertical, DroppyUI.Space.xs)
        .background(Color.primary.opacity(searchFocused ? 0.08 : 0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Self.tint.opacity(searchFocused ? 0.5 : 0), lineWidth: 1)
        }
        .animation(ListMotion.animation(.easeOut(duration: 0.15), reduceMotion: reduceMotion), value: searchFocused)
    }

    var filterPills: some View {
        HStack(spacing: 6) {
            ForEach(ClipboardItemType.allCases, id: \.self) { type in
                let isSelected = clipboard.selectedFilter == type
                Button {
                    let oldIndex = ClipboardItemType.allCases.firstIndex(of: clipboard.selectedFilter) ?? 0
                    let newIndex = ClipboardItemType.allCases.firstIndex(of: type) ?? 0
                    filterInsertion = newIndex >= oldIndex ? .trailing : .leading
                    filterRemoval = newIndex >= oldIndex ? .leading : .trailing
                    withAnimation(ListMotion.animation(.spring(response: 0.25, dampingFraction: 0.8), reduceMotion: reduceMotion)) {
                        clipboard.selectedFilter = type
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(type.rawValue.capitalized)
                            .font(DroppyUI.captionFont(isSelected ? .bold : .medium))
                        Text("\(clipboard.count(for: type))")
                            .font(DroppyUI.captionFont(.bold))
                            .foregroundStyle(isSelected ? Self.inverseInk.opacity(0.7) : Color.secondary)
                    }
                    .foregroundStyle(isSelected ? Self.inverseInk : Color.primary)
                    .padding(.horizontal, DroppyUI.Space.sm)
                    .padding(.vertical, DroppyUI.Space.xs)
                    .background(isSelected ? Color.primary : Color.primary.opacity(0.06), in: Capsule())
                }
                .buttonStyle(DroppyPressStyle())
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            Spacer()
        }
    }

    var emptyState: some View {
        VStack(spacing: 7) {
            Spacer(minLength: 0)
            Image(systemName: "tray.and.arrow.down")
                .font(DroppyUI.font(24, .light))
                .foregroundStyle(Color.secondary)
            Text(L10n.s("Nothing here yet"))
                .font(DroppyUI.bodyFont(.semibold))
                .foregroundStyle(Color.primary)
            Text(L10n.s("Copy text or an image, or drop files on this page"))
                .font(DroppyUI.captionFont())
                .foregroundStyle(Color.secondary)
            Button(action: chooseFiles) {
                Text(L10n.s("Choose files…"))
                    .font(DroppyUI.captionFont(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, DroppyUI.Space.ml)
                    .padding(.vertical, DroppyUI.Space.xs)
                    .background(Self.tint, in: Capsule())
            }
            .buttonStyle(DroppyPressStyle())
            .accessibilityLabel(L10n.s("Choose files…"))
            .accessibilityHint(L10n.s("Opens a file picker and adds the selected files to Clips."))
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var dropHint: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(Self.tint, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            .background(
                Color(nsColor: .windowBackgroundColor).opacity(0.72),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay {
                VStack(spacing: 6) {
                    Image(systemName: "arrow.down.doc.fill")
                        .font(DroppyUI.font(18, .semibold))
                    Text(L10n.s("Drop to add to Clips"))
                        .font(DroppyUI.bodyFont(.semibold))
                }
                .foregroundStyle(Self.tint)
            }
            .padding(DroppyUI.Space.xs)
            .allowsHitTesting(false)
    }

}
