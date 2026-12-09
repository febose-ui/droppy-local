import AppKit
import CoreText
import SwiftUI

// MARK: - Colour tokens
//
// Everything here is pulled from getdroppy.app: the electric blue (#1219ED),
// the near-black glass surfaces, tight tracking, 18-22pt continuous corners and
// white-on-black type. The app should feel like the marketing site stood up.
// Type lives in DroppyDesign+Type.swift, spacing/radius/motion in
// DroppyDesign+Layout.swift; the token tests pin every scale.

enum DroppyUI {
    // Brand
    static let blueHex = "#1219ED"
    static let blue = Color(hex: blueHex)
    static let accentHex = "#6E7BF2"
    static let accent = Color(hex: accentHex)
    static let pink = Color(hex: "#FF2D92")
    static let mint = Color(hex: "#32D74B")
    static let amberHex = "#FF9F0A"
    static let amber = Color(hex: amberHex)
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

    // Surfaces
    static let windowRGB: UInt32 = 0x08080B
    static let window = Color(hex: windowRGB)
    static let panel = Color(hex: "#101015")
    /// Cards sit a little proud of the black island. Lifted from 0.045/0.075
    /// so rows read as separate panes without changing any layout.
    static let card = Color.white.opacity(0.065)
    static let cardRaised = Color.white.opacity(0.105)
    static let cardSunken = Color.black.opacity(0.35)
    /// Increased Contrast mirror — set from the island/Settings roots (system
    /// value via NSWorkspace) and by the snapshot matrix. Tokens below read
    /// it at evaluation time, so any body re-evaluation picks the state up.
    nonisolated(unsafe) static var increasedContrast = false

    /// The effective Increased Contrast state: the real workspace setting,
    /// or the snapshot-matrix override when rendered offscreen. Production
    /// never passes the override; the setting rarely changes at runtime, so
    /// the workspace value is read on appear rather than observed.
    @MainActor
    static func updateIncreasedContrast(snapshotOverride: Bool) {
        increasedContrast = snapshotOverride || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }

    /// Borders jump from decorative hairlines to deliberate edges under
    /// Increased Contrast, mirroring what the system does to its own chrome.
    static var stroke: Color { Color.white.opacity(increasedContrast ? 0.42 : 0.12) }
    static var strokeStrong: Color { Color.white.opacity(increasedContrast ? 0.6 : 0.2) }

    // Type
    static let textOpacity: Double = 0.96
    static let textSecondaryOpacity: Double = 0.56
    static let textTertiaryOpacity: Double = 0.5
    static var text: Color { Color.white.opacity(increasedContrast ? 1.0 : textOpacity) }
    /// Secondary text is the readability failure Increased Contrast exists
    /// for: 0.56/0.5 opacities on near-black fail even nominal contrast, so
    /// they climb to 0.85/0.78 when the setting is on.
    static var textSecondary: Color { Color.white.opacity(increasedContrast ? 0.85 : textSecondaryOpacity) }
    static var textTertiary: Color { Color.white.opacity(increasedContrast ? 0.78 : textTertiaryOpacity) }

    /// White foreground for quiet text and affordances on dark chrome, for
    /// the surfaces that predate the tokens. The default render is exactly
    /// `base`. Increased Contrast compresses the distance to opaque
    /// (0.3→0.76, 0.5→0.83, 0.7→0.9, 0.9→0.97) rather than adding a flat
    /// amount, because the lift must be monotonic: state pairs like
    /// `available ? 0.95 : 0.35` have to keep their ordering and never
    /// collapse to the same value or invert.
    static func whiteForeground(_ base: Double) -> Color {
        Color.white.opacity(increasedContrast ? 1.0 - (1.0 - base) * 0.35 : base)
    }

    /// Gentler lift for placeholder/prompt text, which must stay visibly
    /// quieter than entered text even under Increased Contrast.
    static func whitePlaceholder(_ base: Double) -> Color {
        Color.white.opacity(increasedContrast ? min(1.0, base + 0.35) : base)
    }
}

extension DroppyUI {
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
        static let lightSuccessGreen = Color(hex: "#1F8A3A")
        static let lightWarningOrange = Color(hex: "#9A4E00")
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
    }
}
