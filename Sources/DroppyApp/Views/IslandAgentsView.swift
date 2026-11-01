import SwiftUI
import AppKit

public struct IslandAgentsView: View {
    var onBack: (() -> Void)?
    @State private var selectedTab: String = "Agents"
    @State private var isPinned: Bool = false
    @State private var isSearching: Bool = false
    @State private var searchText: String = ""

    public init(onBack: (() -> Void)? = nil) {
        self.onBack = onBack
    }

    public var body: some View {
        VStack(spacing: 12) {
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

                HStack(spacing: 3) {
                    Circle().fill(Color(hex: 0xEF4444)).frame(width: 5, height: 5)
                    Circle().fill(Color(hex: 0x3B82F6)).frame(width: 5, height: 5)
                    Circle().fill(Color(hex: 0x10B981)).frame(width: 5, height: 5)
                    Circle().fill(Color(hex: 0xF59E0B)).frame(width: 5, height: 5)
                }

                Text("Agents")
                    .font(DroppyUI.font(13, .bold))
                    .foregroundStyle(.white)

                Spacer()

                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                        isSearching.toggle()
                    }
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isSearching ? .white : .white.opacity(0.6))
                        .frame(width: 24, height: 24)
                        .background(isSearching ? Color.white.opacity(0.2) : Color.white.opacity(0.06), in: Circle())
                }
                .buttonStyle(DroppyPressStyle())

                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                        isPinned.toggle()
                    }
                } label: {
                    Image(systemName: isPinned ? "pin.fill" : "pin")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isPinned ? Color(hex: 0xF59E0B) : .white.opacity(0.6))
                        .frame(width: 24, height: 24)
                        .background(isPinned ? Color(hex: 0xF59E0B).opacity(0.2) : Color.white.opacity(0.06), in: Circle())
                }
                .buttonStyle(DroppyPressStyle())
            }
            .padding(.horizontal, 4)

            if isSearching {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 9))
                        .foregroundStyle(DroppyUI.textTertiary)
                    TextField("Search agents and containers\u{2026}", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(DroppyUI.font(10))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            }

            // Tabs (Projects and containers, Agents, Usage)
            HStack(spacing: 4) {
                Spacer()
                tabButton("Projects")
                agentPillTab("Agents")
                usageTab("Usage")
            }
            .padding(.horizontal, 4)

            // Center Content Card
            Group {
                if selectedTab == "Projects" {
                    projectsCard
                } else if selectedTab == "Usage" {
                    usageCard
                } else {
                    agentsCard
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var agentsCard: some View {
        VStack(spacing: 16) {
            HStack(spacing: 14) {
                agentLogo(icon: "sparkles", color: Color(hex: 0xD97706)) // Claude
                agentLogo(icon: "message.fill", color: Color(hex: 0x3B82F6)) // Chat
                agentLogo(icon: "macwindow", color: Color(hex: 0x9CA3AF)) // Window/Cursor
                agentLogo(icon: "terminal.fill", color: Color(hex: 0xEC4899)) // Terminal
                agentLogo(icon: "atom", color: Color(hex: 0x10B981)) // Atom/Raycast
                agentLogo(icon: "triangle.fill", color: Color(hex: 0x8B5CF6)) // Triangle/Vercel
                agentLogo(icon: "cube.fill", color: Color(hex: 0x6B7280)) // Cube/Docker
            }
            .padding(.top, 12)

            VStack(spacing: 4) {
                Text("No agent sessions yet")
                    .font(DroppyUI.font(13, .bold))
                    .foregroundStyle(.white)

                Text("Connect a coding agent in Settings or Terminal.")
                    .font(DroppyUI.font(9.5))
                    .foregroundStyle(.white.opacity(0.5))
            }

            Button {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"))
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "terminal")
                        .font(.system(size: 9, weight: .bold))
                    Text("Connect agents")
                        .font(DroppyUI.font(10.5, .semibold))
                }
                .foregroundStyle(.white.opacity(0.9))
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
                .background(
                    Color.white.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
            }
            .buttonStyle(DroppyPressStyle())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(
                    LinearGradient(
                        stops: [
                            .init(color: Color(hex: 0x1E1E38).opacity(0.7), location: 0),
                            .init(color: Color(hex: 0x0E0F14).opacity(0.8), location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
                )
        )
    }

    private var projectsCard: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Color(hex: 0x3B82F6))
                Text("Active Workspace")
                    .font(DroppyUI.font(11, .bold))
                    .foregroundStyle(.white)
                Spacer()
                Text("Local")
                    .font(DroppyUI.font(8, .bold))
                    .foregroundStyle(DroppyUI.mint)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(DroppyUI.mint.opacity(0.15), in: Capsule())
            }

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("droppy")
                        .font(DroppyUI.font(11, .semibold))
                        .foregroundStyle(.white)
                    Text("macOS Swift Dynamic Island HUD")
                        .font(DroppyUI.font(8.5))
                        .foregroundStyle(DroppyUI.textTertiary)
                }
                Spacer()
                Button {
                    NSWorkspace.shared.open(URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
                } label: {
                    Image(systemName: "arrow.up.forward.square")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.8))
                }
                .buttonStyle(DroppyPressStyle())
            }
            .padding(10)
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
        }
        .frame(maxWidth: .infinity)
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
                )
        )
    }

    private var usageCard: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Agent Usage Today")
                    .font(DroppyUI.font(11, .bold))
                    .foregroundStyle(.white)
                Spacer()
                Text("0 queries")
                    .font(DroppyUI.font(8.5, .medium))
                    .foregroundStyle(DroppyUI.textTertiary)
            }

            HStack(spacing: 8) {
                usageTile(title: "Tokens", value: "0k", icon: "brain")
                usageTile(title: "Runtime", value: "0m", icon: "clock")
                usageTile(title: "Tools", value: "0", icon: "wrench.and.screwdriver")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
                )
        )
    }

    private func usageTile(title: String, value: String, icon: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 10))
                .foregroundStyle(Color(hex: 0xF59E0B))
            Text(value)
                .font(DroppyUI.font(12, .bold))
                .foregroundStyle(.white)
            Text(title)
                .font(DroppyUI.font(7.5))
                .foregroundStyle(DroppyUI.textTertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
    }

    private func tabButton(_ title: String) -> some View {
        Button {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                selectedTab = title
            }
        } label: {
            Text(title)
                .font(DroppyUI.font(9, .medium))
                .foregroundStyle(selectedTab == title ? .white : .white.opacity(0.5))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(selectedTab == title ? Color.white.opacity(0.12) : Color.clear, in: Capsule())
        }
        .buttonStyle(DroppyPressStyle())
    }

    private func agentPillTab(_ title: String) -> some View {
        Button {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                selectedTab = title
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "sparkle")
                    .font(.system(size: 8, weight: .bold))
                Text(title)
                    .font(DroppyUI.font(9, .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 4.5)
            .background(selectedTab == title ? Color.white.opacity(0.24) : Color.white.opacity(0.12), in: Capsule())
        }
        .buttonStyle(DroppyPressStyle())
    }

    private func usageTab(_ title: String) -> some View {
        Button {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                selectedTab = title
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "chart.bar.xaxis")
                    .font(.system(size: 8, weight: .medium))
                Text(title)
                    .font(DroppyUI.font(9, .medium))
            }
            .foregroundStyle(selectedTab == title ? .white : .white.opacity(0.5))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(selectedTab == title ? Color.white.opacity(0.12) : Color.clear, in: Capsule())
        }
        .buttonStyle(DroppyPressStyle())
    }

    private func agentLogo(icon: String, color: Color) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .frame(width: 26, height: 26)
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(color)
        }
    }
}
