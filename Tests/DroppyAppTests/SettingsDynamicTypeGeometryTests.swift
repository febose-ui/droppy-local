import AppKit
import ApplicationServices
import SwiftUI
import XCTest
@testable import DroppyApp

/// Hosted geometry audit for accessibility-sized Settings type. The windows
/// stay far offscreen; the test reads the same self-pid AX frames exposed to
/// VoiceOver and checks the two layout failures a scrolling pane must never
/// have: horizontally clipped content and materially overlapping sibling text
/// or controls. Vertical scroll overflow is intentionally not a failure.
@MainActor
final class SettingsDynamicTypeGeometryTests: XCTestCase {
    @MainActor private static var didFinishLaunching = false
    @MainActor private static var sharedHost: (window: NSWindow, hosting: NSHostingView<AnyView>)?

    override func tearDown() async throws {
        TestDefaults.removeAll()
        try await super.tearDown()
    }

    func testSettingsPanesDoNotOverlapOrHorizontallyClipAtAccessibilityFive() async throws {
        try await HostedAXPreconditionProbe.skipUnlessReady()
        defer { Self.releaseHost() }
        if !Self.didFinishLaunching {
            NSApplication.shared.finishLaunching()
            Self.didFinishLaunching = true
        }

        let pair = TestDefaults.make()
        let store = DroppyStore(defaults: pair.defaults)
        let model = SettingsModel()

        // End-to-end mutation proof: this intentionally overlapping fixture
        // must be reported before the real panes are trusted as non-overlapping.
        let calibrationIssues = await audit(AnyView(
            ZStack {
                Text("Overlap calibration")
                Button("Overlap calibration action") {}
            }
            .frame(width: 240, height: 80)
        ), named: "overlap-calibration", size: CGSize(width: 260, height: 100))
        XCTAssertTrue(calibrationIssues.contains(where: { $0.contains("overlapping siblings") }),
                      "geometry audit did not detect its overlapping control fixture: \(calibrationIssues)")

        var failures: [String] = []
        for route in SettingsRoute.allCases {
            let pane = SettingsRootView.pane(route, model: model, store: store,
                                             version: "test", onReplayIntro: {})
            let view = AnyView(
                DynamicTypeHarness(content: AnyView(pane.environmentObject(model)))
                    .environment(\.dynamicTypeSize, .accessibility5)
                    .environment(\.colorScheme, .dark)
            )
            failures += await audit(view, named: "settings-\(route.rawValue)")
        }
        XCTAssertTrue(failures.isEmpty, failures.joined(separator: "\n"))
    }

    private struct DynamicTypeHarness: View {
        var displayPreferences = DroppyDisplayPreferences()
        let content: AnyView

        var body: some View {
            let _ = displayPreferences.apply()
            content
        }
    }

    private struct Node {
        let role: String
        let frame: CGRect
        let path: [Int]
        let label: String
    }

    private func audit(_ view: AnyView, named name: String,
                       size: CGSize = CGSize(width: 704, height: 760)) async -> [String] {
        var hosted: (window: NSWindow, hosting: NSHostingView<AnyView>)?
        return await HostedAXPolling.pollMaterialization(
            initial: ["\(name): AX surface never evaluated"],
            attempts: 2,
            pollsPerAttempt: 160,
            prepareAttempt: { attempt in
                if attempt > 0 { Self.releaseHost() }
                let pair = host(view, size: size)
                pair.0.title = "AXGeometry-\(name)"
                pair.0.setAccessibilityIdentifier(pair.0.title)
                hosted = (window: pair.0, hosting: pair.1)
            },
            refresh: { poll in
                guard let pair = hosted else { return }
                if poll.isMultiple(of: 10) { pair.window.orderBack(nil) }
                pair.hosting.layoutSubtreeIfNeeded()
                pair.window.displayIfNeeded()
            },
            evaluate: {
                guard let pair = hosted else { return ["\(name): hosted view has no window"] }
                return geometryIssues(in: pair.hosting, surface: name)
            },
            isTransient: { issues in
                issues.contains(where: { $0.contains("materialized") })
            }
        )
    }

    private static func releaseHost() {
        guard let sharedHost else { return }
        sharedHost.hosting.rootView = AnyView(EmptyView())
        sharedHost.window.orderOut(nil)
        sharedHost.window.contentView = nil
        Self.sharedHost = nil
    }

    private func host(_ view: AnyView, size: CGSize) -> (NSWindow, NSHostingView<AnyView>) {
        if let shared = Self.sharedHost {
            shared.hosting.rootView = view
            shared.hosting.frame = NSRect(origin: .zero, size: size)
            shared.window.setFrame(NSRect(x: -32000, y: -32000, width: size.width, height: size.height), display: false)
            return shared
        }
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(
            contentRect: NSRect(x: -32000, y: -32000, width: size.width, height: size.height),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = hosting
        Self.sharedHost = (window, hosting)
        return (window, hosting)
    }

    private func geometryIssues(in root: NSView, surface: String) -> [String] {
        guard AXIsProcessTrusted() else {
            return ["\(surface): self-pid accessibility query is unavailable"]
        }
        guard let window = root.window else {
            return ["\(surface): hosted view has no window"]
        }
        let app = AXUIElementCreateApplication(getpid())
        let windows = axChildren(app, attribute: kAXWindowsAttribute)
        guard let axWindow = windows.first(where: { axString($0, kAXTitleAttribute) == window.title }) else {
            return ["\(surface): no AX windows materialized for the requested fixture"]
        }
        guard let viewport = axFrame(axWindow) else {
            return ["\(surface): AX window has no frame"]
        }

        let controlledRoles: Set<String> = [
            "AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXSlider",
            "AXIncrementor", "AXTextField", "AXComboBox", "AXSwitch", "AXMenuButton",
        ]
        var nodes: [Node] = []

        func walk(_ element: AXUIElement, path: [Int], insideChrome: Bool, depth: Int) {
            guard depth < 80 else { return }
            let role = axString(element, kAXRoleAttribute)
            let chrome = insideChrome || role == "AXScrollBar"
            let children = axChildren(element)
            if !chrome, role == "AXStaticText" || controlledRoles.contains(role), let frame = axFrame(element), !frame.isEmpty {
                let label = [axString(element, kAXTitleAttribute), axString(element, kAXDescriptionAttribute), axValueText(element)]
                    .first { !$0.isEmpty } ?? ""
                nodes.append(Node(role: role, frame: frame, path: path, label: label))
            }
            for (index, child) in children.enumerated() {
                walk(child, path: path + [index], insideChrome: chrome, depth: depth + 1)
            }
        }
        walk(axWindow, path: [0], insideChrome: false, depth: 0)

        var issues: [String] = []
        let horizontalTolerance: CGFloat = 2
        for node in nodes {
            // Vertical overflow is the scroll path promised by the pane. A
            // horizontal escape is never scrollable in Settings and means the
            // enlarged row no longer fits the content column.
            if node.frame.minX < viewport.minX - horizontalTolerance
                || node.frame.maxX > viewport.maxX + horizontalTolerance {
                issues.append("\(surface): horizontally clipped \(node.role) \(describe(node)) frame=\(short(node.frame)) viewport=\(short(viewport))")
            }
        }

        func visible(_ frame: CGRect) -> CGRect {
            frame.intersection(viewport)
        }
        func isPrefix(_ prefix: [Int], of path: [Int]) -> Bool {
            prefix.count < path.count && path.starts(with: prefix)
        }
        func overlaps(_ lhs: Node, _ rhs: Node) -> Bool {
            if isPrefix(lhs.path, of: rhs.path) || isPrefix(rhs.path, of: lhs.path) { return false }
            let a = visible(lhs.frame)
            let b = visible(rhs.frame)
            if a.isNull || b.isNull || a.isEmpty || b.isEmpty { return false }
            let intersection = a.intersection(b)
            guard !intersection.isNull, !intersection.isEmpty else { return false }
            let area = intersection.width * intersection.height
            let minimumArea = min(a.width * a.height, b.width * b.height)
            return intersection.width > 2 && intersection.height > 2 && area > 12 && area > minimumArea * 0.04
        }

        var reportedPairs = Set<String>()
        for lhsIndex in nodes.indices {
            for rhsIndex in nodes.indices.dropFirst(lhsIndex + 1) {
                let lhs = nodes[lhsIndex]
                let rhs = nodes[rhsIndex]
                guard overlaps(lhs, rhs) else { continue }
                let key = "\(lhs.path)->\(rhs.path)"
                guard reportedPairs.insert(key).inserted else { continue }
                issues.append("\(surface): overlapping siblings \(describe(lhs)) / \(describe(rhs)) frames \(short(lhs.frame)) / \(short(rhs.frame))")
            }
        }
        print("SETTINGS_A5_GEOMETRY surface=\(surface) nodes=\(nodes.count) issues=\(issues.count)")
        if nodes.isEmpty {
            issues.append("\(surface): no geometry nodes materialized; audit would be vacuous")
        }
        return Array(Set(issues)).sorted()
    }

    private func describe(_ node: Node) -> String {
        let label = node.label.replacingOccurrences(of: "\n", with: " ").prefix(48)
        return "\(node.role)[\(label)]"
    }

    private func short(_ rect: CGRect) -> String {
        "(\(Int(rect.minX)),\(Int(rect.minY)),\(Int(rect.width))x\(Int(rect.height)))"
    }

    private func axValue(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    private func axChildren(_ element: AXUIElement, attribute: String = kAXChildrenAttribute) -> [AXUIElement] {
        axValue(element, attribute) as? [AXUIElement] ?? []
    }

    private func axString(_ element: AXUIElement, _ attribute: String) -> String {
        (axValue(element, attribute) as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func axValueText(_ element: AXUIElement) -> String {
        switch axValue(element, kAXValueAttribute) {
        case let text as String: text.trimmingCharacters(in: .whitespacesAndNewlines)
        case let number as NSNumber: number.stringValue
        case let attributed as NSAttributedString: attributed.string.trimmingCharacters(in: .whitespacesAndNewlines)
        default: ""
        }
    }

    private func axFrame(_ element: AXUIElement) -> CGRect? {
        guard let positionValue = axValue(element, kAXPositionAttribute),
              let sizeValue = axValue(element, kAXSizeAttribute) else { return nil }
        let positionAX = unsafeDowncast(positionValue, to: AXValue.self)
        let sizeAX = unsafeDowncast(sizeValue, to: AXValue.self)
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetType(positionAX) == .cgPoint,
              AXValueGetValue(positionAX, .cgPoint, &position),
              AXValueGetType(sizeAX) == .cgSize,
              AXValueGetValue(sizeAX, .cgSize, &size) else { return nil }
        return CGRect(origin: position, size: size)
    }
}
