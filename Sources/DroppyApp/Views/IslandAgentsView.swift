import SwiftUI

public struct IslandAgentsView: View {
    var onBack: (() -> Void)?
    @State private var selectedTab: String = "Agents"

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

            // Tabs (Projects and containers, Agents, Usage)
            HStack(spacing: 4) {
                Spacer()
                tabButton("Projects and containers")
                agentPillTab("Agents")
                usageTab("Usage")
            }
            .padding(.horizontal, 4)

            // Center Agent Card
            VStack(spacing: 16) {
                // Agent Logos Row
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

                    Text("Connect a coding agent in Settings.")
                        .font(DroppyUI.font(9.5))
                        .foregroundStyle(.white.opacity(0.5))
                }

                Button {} label: {
                    Text("Connect agents")
                        .font(DroppyUI.font(10.5, .semibold))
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

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func tabButton(_ title: String) -> some View {
        Button {
            selectedTab = title
        } label: {
            Text(title)
                .font(DroppyUI.font(9, .medium))
                .foregroundStyle(selectedTab == title ? .white : .white.opacity(0.5))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
        }
        .buttonStyle(DroppyPressStyle())
    }

    private func agentPillTab(_ title: String) -> some View {
        Button {
            selectedTab = title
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
            .background(Color.white.opacity(0.18), in: Capsule())
        }
        .buttonStyle(DroppyPressStyle())
    }

    private func usageTab(_ title: String) -> some View {
        Button {
            selectedTab = title
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "gearshape")
                    .font(.system(size: 8, weight: .medium))
                Text(title)
                    .font(DroppyUI.font(9, .medium))
            }
            .foregroundStyle(.white.opacity(0.5))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        }
        .buttonStyle(DroppyPressStyle())
    }

    private func agentLogo(icon: String, color: Color) -> some View {
        Image(systemName: icon)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(color)
            .frame(width: 26, height: 26)
    }
}
