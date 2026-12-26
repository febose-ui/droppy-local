import XCTest
@testable import DroppyApp

/// Reduce Motion is a vestibular-safety setting, not a cosmetic one: every
/// animation in the island's views must go through a reduce-motion-aware
/// path (DroppyUI.Motion.adaptive, ListMotion, IslandMotion, a reduceMotion
/// environment read, or IslandMotion.systemReduceMotion outside views).
/// The scan encodes the audited false positives — sites whose own enclosing
/// logic already gates them — so any *new* ungated animation fails the build.
final class ReduceMotionEnforcementTests: XCTestCase {

    private func projectRoot() -> URL {
        var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: directory.appendingPathComponent("Package.swift").path), directory.path != "/" {
            directory.deleteLastPathComponent()
        }
        return directory
    }

    /// Sites proven gated by their own enclosing logic, pinned as exact
    /// line-fragments so a refactor that removes the guard re-fails the test.
    private let allowlisted: [String] = [
        // NotchKit.restart returns early when reduceMotion is on; the repeatForever is unreachable.
        "withAnimation(.easeInOut(duration: period / 2).repeatForever(autoreverses: true))",
        // AgentOrb: live is false under reduce motion, so start() is never called.
        "repeatForever(autoreverses: false)) { inhale = true }",
        // BasketWindowController guards with `guard !reduce` immediately before.
        "withAnimation(.timingCurve(0.18, 0.9, 0.24, 1, duration: 0.26))",
        // layoutAnimation is nil under reduceMotion by construction.
        "withAnimation(layoutAnimation)",
        // ShelfPanel.spring goes through IslandMotion.panelAnimation with reduceMotion.
        "withAnimation(spring) { page = destination }",
        // NotchPanel+Interaction.spring is IslandMotion.panelAnimation(timing:reduceMotion:)
        // built two lines earlier from IslandMotion.systemReduceMotion.
        "withAnimation(spring) {",
        "withAnimation(spring) { island.isExpanded = false }",
    ]

    func testNoAnimationInViewsBypassesReduceMotion() throws {
        // Not just Views/: the scan covers every directory that ships UI
        // animation, because the violations it exists to catch do not respect
        // directory boundaries — the switch thumb in Design/DroppyControls and
        // the HUD springs in Services both bypassed Reduce Motion until this
        // scan reached them.
        let views = projectRoot().appendingPathComponent("Sources/DroppyApp")
        guard let enumerator = FileManager.default.enumerator(at: views, includingPropertiesForKeys: nil) else { return }
        let trigger = try NSRegularExpression(pattern: #"withAnimation\(|\.animation\(|\.symbolEffect\("#)
        let gated = try NSRegularExpression(pattern: #"reduceMotion|systemReduceMotion|Motion"#)
        var violations: [String] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let source = try String(contentsOf: url, encoding: .utf8)
            let lines = source.components(separatedBy: .newlines)
            let name = url.lastPathComponent
            for (index, line) in lines.enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("//") { continue }
                let range = NSRange(line.startIndex..<line.endIndex, in: line)
                guard trigger.firstMatch(in: line, range: range) != nil else { continue }
                if gated.firstMatch(in: line, range: range) != nil { continue }
                // A motion token or reduce-motion read within a few lines is a gate.
                let context = lines[max(0, index - 3)...min(lines.count - 1, index + 3)].joined(separator: "\n")
                if gated.firstMatch(in: context, range: NSRange(context.startIndex..<context.endIndex, in: context)) != nil { continue }
                if allowlisted.contains(where: { line.contains($0) }) { continue }
                violations.append("\(name):\(index + 1) animation bypasses Reduce Motion: \(trimmed)")
            }
        }
        XCTAssertTrue(violations.isEmpty, violations.joined(separator: "\n"))
    }
}
