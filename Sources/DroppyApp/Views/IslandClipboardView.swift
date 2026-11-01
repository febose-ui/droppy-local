import SwiftUI

struct IslandClipboardView: View {
    @ObservedObject var clipboard = ClipboardService.shared
    var onBack: (() -> Void)?

    init(onBack: (() -> Void)? = nil) {
        self.onBack = onBack
    }

    var body: some View {
        IslandPageTemplate(
            icon: "doc.on.clipboard.fill",
            iconTint: Color(hex: 0x06B6D4),
            title: "Clipboard History",
            subtitle: "\(clipboard.items.count) items \u{00B7} Kept across restarts",
            trailingHeader: {
                HStack(spacing: 6) {
                    if let onBack {
                        Button(action: onBack) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.white.opacity(0.8))
                                .frame(width: 24, height: 24)
                                .background(Color.white.opacity(0.08), in: Circle())
                        }
                        .buttonStyle(DroppyPressStyle())
                    }

                    Button {
                        clipboard.isPaused.toggle()
                    } label: {
                        Image(systemName: clipboard.isPaused ? "play.fill" : "pause.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(clipboard.isPaused ? Color(hex: 0xF59E0B) : DroppyUI.textTertiary)
                            .frame(width: 24, height: 24)
                            .background(Color.white.opacity(0.06), in: Circle())
                    }
                    .buttonStyle(DroppyPressStyle())
                    .help(clipboard.isPaused ? "Resume clipboard history" : "Pause clipboard tracking")

                    Button {
                        clipboard.clearAll()
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(DroppyUI.textTertiary)
                            .frame(width: 24, height: 24)
                            .background(Color.white.opacity(0.06), in: Circle())
                    }
                    .buttonStyle(DroppyPressStyle())
                    .help("Clear clipboard history")
                }
            },
            hero: {
                if let latest = clipboard.filteredItems.first {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            HStack(spacing: 5) {
                                Circle().fill(Color(hex: 0x06B6D4)).frame(width: 5, height: 5)
                                Text("LATEST CLIPPING \u{00B7} \(latest.type.rawValue.uppercased())")
                                    .font(DroppyUI.font(7.5, .bold))
                                    .tracking(0.7)
                                    .foregroundStyle(Color(hex: 0x06B6D4))
                            }
                            Spacer()
                            Text(latest.timeFormatted)
                                .font(DroppyUI.font(8, .medium))
                                .foregroundStyle(DroppyUI.textTertiary)
                        }

                        Text(latest.previewText)
                            .font(DroppyUI.font(10.5, .medium))
                            .foregroundStyle(.white)
                            .lineLimit(3)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        Spacer(minLength: 0)

                        HStack(spacing: 8) {
                            Button {
                                clipboard.copyToClipboard(latest)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "doc.on.doc.fill")
                                        .font(.system(size: 8.5, weight: .bold))
                                    Text("Copy Again")
                                        .font(DroppyUI.font(9, .bold))
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color(hex: 0x06B6D4), in: Capsule())
                            }
                            .buttonStyle(DroppyPressStyle())

                            Button {
                                clipboard.togglePin(latest)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: latest.isPinned ? "pin.fill" : "pin")
                                        .font(.system(size: 8.5))
                                    Text(latest.isPinned ? "Pinned" : "Pin")
                                        .font(DroppyUI.font(9, .medium))
                                }
                                .foregroundStyle(latest.isPinned ? Color(hex: 0x06B6D4) : DroppyUI.textSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(Color.white.opacity(0.06), in: Capsule())
                            }
                            .buttonStyle(DroppyPressStyle())

                            Spacer()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else {
                    VStack(spacing: 6) {
                        Spacer(minLength: 0)
                        Image(systemName: "doc.on.clipboard")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(DroppyUI.textTertiary)
                        Text("Clipboard is empty")
                            .font(DroppyUI.font(11, .semibold))
                            .foregroundStyle(.white)
                        Text("Copy any text, link, or image to see it here")
                            .font(DroppyUI.font(9))
                            .foregroundStyle(DroppyUI.textTertiary)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            },
            secondary: {
                VStack(spacing: 8) {
                    // Category Filter Pills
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
                                        .font(DroppyUI.font(8.5, isSelected ? .bold : .medium))
                                    Text("\(clipboard.count(for: type))")
                                        .font(DroppyUI.font(7.5, .bold))
                                        .foregroundStyle(isSelected ? .black.opacity(0.7) : DroppyUI.textTertiary)
                                }
                                .foregroundStyle(isSelected ? .black : .white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(
                                    isSelected ? Color.white : Color.white.opacity(0.06),
                                    in: Capsule()
                                )
                            }
                            .buttonStyle(DroppyPressStyle())
                        }
                        Spacer()
                    }

                    // Search input
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 9))
                            .foregroundStyle(DroppyUI.textTertiary)
                        TextField("Search copied history…", text: $clipboard.searchQuery)
                            .textFieldStyle(.plain)
                            .font(DroppyUI.font(9.5))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))

                    // Scrollable list of clips
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 4) {
                            ForEach(clipboard.filteredItems.dropFirst().prefix(10)) { item in
                                clipRow(item)
                            }
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        )
    }

    private func clipRow(_ item: ClipboardItem) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(item.isPinned ? Color(hex: 0x06B6D4) : Color.white.opacity(0.2))
                .frame(width: 4, height: 4)

            Text(item.previewText)
                .font(DroppyUI.font(9))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)

            Spacer()

            Text(item.timeFormatted)
                .font(DroppyUI.font(7.5))
                .foregroundStyle(DroppyUI.textTertiary)

            Button {
                clipboard.copyToClipboard(item)
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 8))
                    .foregroundStyle(DroppyUI.textSecondary)
            }
            .buttonStyle(DroppyPressStyle())
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
    }
}
