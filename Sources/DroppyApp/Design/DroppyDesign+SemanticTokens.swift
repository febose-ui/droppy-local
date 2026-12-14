import AppKit
import SwiftUI

// MARK: - Semantic and accessibility tokens
//
// Additive relay tokens used by island pages, settings panes and tests. Main's
// redesign keeps its base scale in DroppyDesign.swift; these members extend it
// without replacing any of its product surfaces.
extension DroppyUI {
    static let blueHex = "#1219ED"
    static let accentHex = "#6E7BF2"
    static let amberHex = "#FF9F0A"
    /// Work/sync in progress: one cyan across agents, files and status rows.
    static let activityHex = "#64D2FF"
    static let activity = Color(hex: activityHex)
    /// Informational blue used by schedule and usage status.
    static let infoHex = "#5B8DF6"
    static let info = Color(hex: infoHex)
    /// Successful completion, undo and active availability.
    static let successHex = "#34D399"
    static let success = Color(hex: successHex)
    /// Cautionary but not destructive states: pinned notes, cooling down, warnings.
    static let cautionHex = "#FBBF24"
    static let caution = Color(hex: cautionHex)
    /// Errors, destructive actions, tests and exams: one consistent red.
    static let dangerHex = "#FF6B6B"
    static let danger = Color(hex: dangerHex)
    static let agentStuck = Color(hex: "#FF8A65")

    /// Increased Contrast mirror — set from the island/Settings roots (system
    /// value via NSWorkspace) and by the snapshot matrix. Tokens below read
    /// it at evaluation time, so any body re-evaluation picks the state up.
    nonisolated(unsafe) static var increasedContrast = false

    /// The effective Increased Contrast state: the real workspace setting,
    /// or the snapshot-matrix override when rendered offscreen.
    @MainActor
    static func updateIncreasedContrast(snapshotOverride: Bool) {
        increasedContrast = snapshotOverride || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }

    static let textOpacity: Double = 0.96
    static let textSecondaryOpacity: Double = 0.56
    static let textTertiaryOpacity: Double = 0.5

    /// White foreground for quiet text and affordances on dark chrome. The
    /// default render is exactly `base`; Increased Contrast compresses the
    /// distance to opaque monotonically instead of adding a flat amount.
    static func whiteForeground(_ base: Double) -> Color {
        Color.white.opacity(increasedContrast ? 1.0 - (1.0 - base) * 0.35 : base)
    }

    /// Gentler lift for placeholder/prompt text, which must stay visibly
    /// quieter than entered text even under Increased Contrast.
    static func whitePlaceholder(_ base: Double) -> Color {
        Color.white.opacity(increasedContrast ? min(1.0, base + 0.35) : base)
    }

    enum Opacity {
        static let a035 = 0.035
        static let a04 = 0.04
        static let a045 = 0.045
        static let a06 = 0.06
        static let a07 = 0.07
        static let a08 = 0.08
        static let a10 = 0.1
        static let a12 = 0.12
        static let a13 = 0.13
        static let a14 = 0.14
        static let a16 = 0.16
        static let a22 = 0.22
        static let a25 = 0.25
        static let a28 = 0.28
        static let a48 = 0.48
        static let a55 = 0.55
        static let a70 = 0.7
        static let a75 = 0.75
        static let a80 = 0.8
        static let a85 = 0.85
        static let a90 = 0.9
        static let a92 = 0.92
    }

    static func blackForeground(_ base: Double) -> Color {
        Color.black.opacity(increasedContrast ? 1.0 - (1.0 - base) * 0.35 : base)
    }

    enum Palette {
        static let canvasBlack = Color(hex: "#050506")
        static let lessonBlue = Color(hex: "#3B82F6")
        static let actionBlue = Color(hex: "#3B5BFF")
        static let clipCyan = Color(hex: "#06B6D4")
        static let clipboardPeriwinkle = Color(hex: "#6E8BF2")
        static let filesPurple = Color(hex: "#BF5AF2")
        static let noteChrome = Color(hex: "#1C1C1F")
        static let usageInk = Color(hex: "#0D0D10")
        static let usageSky = Color(hex: "#38BDF8")
        static let launcherBackground = Color(hex: "#0B0B0E")
        static let attachmentBlue = Color(hex: "#7CC4FA")
        static let editorRed = Color(hex: "#E5484D")
        static let handoffSurface = Color(hex: "#141416")
        static let hudSurface = Color(hex: "#1E1E22")
        static let hudDeepSurface = Color(hex: "#0E0F12")
        static let recessedPanel = Color(hex: "#1A1A1A")
        static let prominentBlue = Color(hex: "#1070FD")
        static let positiveGreen = Color(hex: "#34C759")
        static let updateOrange = Color(hex: "#F08A24")
        static let storeBadgeIndigo = Color(hex: "#4A3FD8")
        static let screenshotBlue = Color(hex: "#60A5FA")
        static let speedBlue = Color(hex: "#0A6CE8")
        static let selectionBlue = Color(hex: "#0A84FF")
        static let darkControl = Color(hex: "#1C1C1E")
        static let settingsCard = Color(hex: "#1C1C1C")
        static let settingsChip = Color(hex: "#2A2A2A")
        static let liveGreen = Color(hex: "#30D158")
        static let lockScreenBlue = Color(hex: "#1414E8")
        static let settingsLightPage = Color(hex: "#F2F2F5")
        static let lightSuccessGreenHex = "#1F8739"
        static let lightSuccessGreen = Color(hex: lightSuccessGreenHex)
        static let lightWarningOrangeHex = "#9A4E00"
        static let lightWarningOrange = Color(hex: lightWarningOrangeHex)
        static let disabledGray = Color(hex: "#8E8E93")
        static let integrationLavender = Color(hex: "#A78BFA")
        static let musicPink = Color(hex: "#EC4899")
        static let missingFileRed = Color(hex: "#FF453A")
        static let tagLavender = Color(hex: "#C4A7FF")
        static let audioOrange = Color(hex: "#FB923C")
        static let audioDeepOrange = Color(hex: "#C2410C")
        static let thawOrange = Color(hex: "#EA8A0B")
        static let dockDoorIce = Color(hex: "#BFE3F5")
        static let dockDoorSand = Color(hex: "#F5D9A8")
        static let dropletTile = Color(hex: "#2B2B2E")
        static let dropletDeepTile = Color(hex: "#111113")
        static let deepCardSurface = Color(hex: "#0F1116")
        static let floatingChipSurface = Color(hex: "#0B0C10")
        static let shelfGlassFloor = Color(hex: "#08090C")
        static let shelfPagerSurface = Color(hex: "#0A0B0E")
        static let scheduleBlueHex = "#5B8DEF"
        static let scheduleBlue = Color(hex: scheduleBlueHex)
        static let scheduleToday = Color(hex: "#78A6FF")
        static let scheduleTodayText = Color(hex: "#8BB4FF")
        static let scheduleSelection = Color(hex: "#4C82F7")
        static let providerClaude = Color(hex: "#E88D67")
        static let providerCodex = Color(hex: "#7C8CFF")
        static let providerDevin = Color(hex: "#2DD4BF")
        static let errorText = Color(hex: "#FF8A8A")
    }

    enum Motion {
        static let quick = Animation.snappy(duration: 0.2)
        static let rowReorder = Animation.spring(response: 0.38, dampingFraction: 0.86)
        static let fade = Animation.easeInOut(duration: 0.25)

        static func adaptive(_ animation: Animation, reduceMotion: Bool) -> Animation? {
            reduceMotion ? nil : animation
        }
    }
}

extension DroppyUI.Space {
    static let xxs: CGFloat = 2
    static let sm: CGFloat = 8
    static let ml: CGFloat = 12
    static let xl: CGFloat = 20
    static let xxl: CGFloat = 24
}

/// A restrained loading state for fixed-height island panels: visible enough
/// that the page is never blank, quiet enough not to compete with the content.
struct QuietLoadingState: View {
    let title: String

    var body: some View {
        HStack(spacing: DroppyUI.Space.s) {
            ProgressView().controlSize(.small)
            Text(title)
                .font(DroppyUI.font(11))
                .foregroundStyle(DroppyUI.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
    }
}

/// WCAG colour maths used by the accessibility tests.
enum WCAGContrast {
    static func compositedWhite(alpha: Double, over background: UInt32) -> (red: Double, green: Double, blue: Double) {
        let back = rgb(background)
        return (
            alpha + (1 - alpha) * back.red,
            alpha + (1 - alpha) * back.green,
            alpha + (1 - alpha) * back.blue
        )
    }

    static func compositedBlack(alpha: Double, over background: UInt32) -> (red: Double, green: Double, blue: Double) {
        let back = rgb(background)
        return ((1 - alpha) * back.red, (1 - alpha) * back.green, (1 - alpha) * back.blue)
    }

    static func ratio(foreground: (red: Double, green: Double, blue: Double), background: UInt32) -> Double {
        let fg = luminance(foreground)
        let bg = luminance(rgb(background))
        return (max(fg, bg) + 0.05) / (min(fg, bg) + 0.05)
    }

    static func rgb(_ hex: UInt32) -> (red: Double, green: Double, blue: Double) {
        (
            Double((hex >> 16) & 0xFF) / 255,
            Double((hex >> 8) & 0xFF) / 255,
            Double(hex & 0xFF) / 255
        )
    }

    static func luminance(_ color: (red: Double, green: Double, blue: Double)) -> Double {
        func channel(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(color.red) + 0.7152 * channel(color.green) + 0.0722 * channel(color.blue)
    }
}
