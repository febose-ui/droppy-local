import SwiftUI

public struct IslandClipboardView: View {
    @ObservedObject var clipboard = ClipboardService.shared
    var onBack: (() -> Void)?

    public init(onBack: (() -> Void)? = nil) {
        self.onBack = onBack
    }

    public var body: some View {
        VStack(spacing: 8) {
            // Header
            HStack(spacing: 8) {
                if let onBack {
                    Button(action: onBack) {
                        Image(systemName: "arrow.left")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white.opacity(0.8))
                            .frame(width: 24, height: 24)
                            .background(Color.white.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(DroppyPressStyle())
                }

                Image(systemName: "doc.on.clipboard.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)

                Text("Clipboard")
                    .font(DroppyUI.font(13, .bold))
                    .foregroundStyle(.white)

                Spacer()

                Button {} label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.06), in: Circle())
                }
                .buttonStyle(DroppyPressStyle())

                Button {} label: {
                    Image(systemName: "pin")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.06), in: Circle())
                }
                .buttonStyle(DroppyPressStyle())
            }
            .padding(.horizontal, 4)

            // Search Bar & Action icons
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.35))
                    TextField("Search copied items", text: $clipboard.searchQuery)
                        .textFieldStyle(.plain)
                        .font(DroppyUI.font(10))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                // Small quick action icons
                HStack(spacing: 4) {
                    quickIcon("arrow.up.left.and.arrow.down.right") {}
                    quickIcon("square.grid.2x2") {}
                    quickIcon("checkmark.circle") {}
                    quickIcon(clipboard.isPaused ? "play.fill" : "pause.fill") {
                        clipboard.isPaused.toggle()
                    }
                    quickIcon("trash") {
                        clipboard.clearAll()
                    }
                }
            }

            // Filter Chips
            HStack(spacing: 6) {
                ForEach(ClipboardItemType.allCases, id: \.self) { type in
                    let isSelected = clipboard.selectedFilter == type
                    Button {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                            clipboard.selectedFilter = type
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(type.rawValue.capitalized)
                                .font(DroppyUI.font(9, isSelected ? .bold : .medium))
                            Text("\(clipboard.count(for: type))")
                                .font(DroppyUI.font(8, .bold))
                                .foregroundStyle(isSelected ? .black.opacity(0.6) : .white.opacity(0.4))
                        }
                        .foregroundStyle(isSelected ? .black : .white.opacity(0.75))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4.5)
                        .background(
                            isSelected ? Color.white : Color.white.opacity(0.08),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(DroppyPressStyle())
                }
                Spacer()
            }

            // Subtitle
            HStack {
                Text("Kept across restarts · Drag an item out to drop it anywhere")
                    .font(DroppyUI.font(8))
                    .foregroundStyle(.white.opacity(0.35))
                Spacer()
            }

            // Cards Carousel
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(clipboard.filteredItems) { item in
                        clipboardCard(item)
                    }
                }
                .padding(.vertical, 4)
            }
            .frame(maxHeight: .infinity)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func quickIcon(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.65))
                .frame(width: 24, height: 24)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(DroppyPressStyle())
    }

    private func clipboardCard(_ item: ClipboardItem) -> some View {
        VStack(spacing: 6) {
            // Preview area
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.1), lineWidth: 0.5)
                    )

                if item.type == .images {
                    VStack(spacing: 4) {
                        Image(systemName: "photo")
                            .font(.system(size: 24))
                            .foregroundStyle(.white.opacity(0.4))
                        Text(item.text)
                            .font(DroppyUI.font(8, .medium))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                } else if item.type == .code {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.text)
                            .font(.system(size: 8, weight: .regular, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(5)
                        Spacer(minLength: 0)
                    }
                    .padding(8)
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.text)
                            .font(DroppyUI.font(9, .medium))
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(4)
                        if let detail = item.detail {
                            Text(detail)
                                .font(DroppyUI.font(7.5))
                                .foregroundStyle(.white.opacity(0.4))
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(8)
                }
            }
            .frame(width: 100, height: 105)

            // Bottom card actions
            HStack(spacing: 5) {
                cardActionIcon("doc.on.doc") {
                    clipboard.copyToPasteboard(item)
                }
                cardActionIcon("arrow.up.right.square") {}
                cardActionIcon(item.isStarred ? "star.fill" : "star") {
                    clipboard.toggleStar(item)
                }
                cardActionIcon(item.isPinned ? "pin.fill" : "pin") {
                    clipboard.togglePin(item)
                }
                cardActionIcon("trash") {
                    clipboard.deleteItem(item)
                }
            }
        }
        .frame(width: 100)
    }

    private func cardActionIcon(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 7.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                .frame(width: 16, height: 16)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 3.5, style: .continuous))
        }
        .buttonStyle(DroppyPressStyle())
    }
}
