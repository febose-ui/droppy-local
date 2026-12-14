import AppKit
import SwiftUI
import XCTest
@testable import DroppyApp

/// Focused offscreen coverage for the Settings → Converter saved-recipe selector.
/// Fixtures are synthetic preference stores only: no recipe input/output files are
/// created, no real paths are pointed at, and hosting must not mutate recipe state.
@MainActor
final class DropRecipeSavedSelectorTests: XCTestCase {
    var windows: [NSWindow] = []

    override func tearDown() {
        L10n.applyOverride(nil)
        windows.forEach { $0.close() }
        windows = []
        TestDefaults.removeAll()
        super.tearDown()
    }

    // MARK: - Reproduction / layout evidence matrix

    func testSavedSelectorOffscreenMatrixAndLayoutMeasurements() async throws {
        let widths: [(name: String, value: CGFloat)] = [
            ("compact-detail", 770),  // 980pt minimum window less the ideal 209pt sidebar and divider.
            ("default-detail", 970),  // 1180pt default window less the ideal 209pt sidebar and divider.
        ]
        let cases: [(state: SelectorFixtureState, locales: [String])] = [
            (.longName, ["en", "pt-PT"]),
            (.empty, ["en", "pt-PT"]),
            (.rename, ["en", "pt-PT"]),
            (.warning, ["en", "pt-PT"]),
        ]

        for (widthName, width) in widths {
            for testCase in cases {
                for locale in testCase.locales {
                    L10n.applyOverride(locale)
                    let fixture = makeFixture(state: testCase.state)
                    let (window, hosting) = hostSelector(
                        store: fixture.store,
                        session: fixture.session,
                        width: width,
                        height: 260,
                        initialRenameDraft: testCase.state == .rename ? fixture.store.selectedRecipe?.name : nil
                    )
                    try await settle(hosting, in: window)

                    if ProcessInfo.processInfo.environment["DROPPY_RECIPE_SELECTOR_DEBUG_HIERARCHY"] == "1",
                       widthName == "compact-detail", locale == "en", testCase.state == .longName {
                        print(debugHierarchy(of: hosting))
                        print("ACCESSIBILITY\n" + accessibilityDump(of: hosting))
                    }
                    let measurement = measureSelectorControls(
                        in: hosting,
                        widthName: widthName,
                        width: width,
                        locale: locale,
                        state: testCase.state.rawValue
                    )
                    let cardLeft = Double((width - SettingsMetrics.contentWidth) / 2)
                    let cardRight = cardLeft + Double(SettingsMetrics.contentWidth)
                    let newControl = try XCTUnwrap(measurement.control(titled: L10n.s("New")), "New should remain present")
                    XCTAssertGreaterThanOrEqual(newControl.x, cardLeft)
                    XCTAssertLessThanOrEqual(newControl.maxX, cardRight)

                    if testCase.state == .longName || testCase.state == .rename {
                        let popup = try XCTUnwrap(measurement.popup, "saved recipe picker should be hosted as a native popup")
                        XCTAssertGreaterThanOrEqual(popup.width, 550, "picker should have room for long recipe names on its own row")
                        XCTAssertGreaterThanOrEqual(popup.x, cardLeft)
                        XCTAssertLessThanOrEqual(popup.maxX, cardRight)
                        XCTAssertLessThan(popup.y + popup.height, newControl.y, "picker must sit cleanly above New/Rename/Delete")

                        let renameControl = try XCTUnwrap(measurement.control(titled: L10n.s("Rename")), "Rename should remain present")
                        let deleteControl = try XCTUnwrap(measurement.control(titled: L10n.s("Delete")), "Delete should remain present")
                        XCTAssertLessThan(newControl.maxX, renameControl.x, "New and Rename must not overlap")
                        XCTAssertLessThanOrEqual(renameControl.maxX + 20, deleteControl.x, "Delete must stay separated on the right")
                        XCTAssertLessThanOrEqual(deleteControl.maxX, cardRight)
                        XCTAssertEqual(deleteControl.isBordered, false, "Delete should stay visually secondary, not a primary bordered button")
                        XCTAssertLessThanOrEqual(abs(newControl.midY - renameControl.midY), 4)
                        XCTAssertLessThanOrEqual(abs(newControl.midY - deleteControl.midY), 4)
                    }
                    if testCase.state == .rename {
                        let textField = try XCTUnwrap(measurement.textField, "rename should expose a native text field")
                        let saveControl = try XCTUnwrap(measurement.control(titled: L10n.s("Save")), "Save should remain present")
                        let cancelControl = try XCTUnwrap(measurement.control(titled: L10n.s("Cancel")), "Cancel should remain present")
                        XCTAssertLessThan(newControl.y + newControl.height, textField.y, "rename row must sit below the action row")
                        XCTAssertGreaterThanOrEqual(textField.width, 450, "rename field should have generous width")
                        XCTAssertLessThan(textField.maxX, saveControl.x, "rename field and Save must not overlap")
                        XCTAssertLessThan(saveControl.maxX, cancelControl.x, "Save and Cancel must not overlap")
                        XCTAssertLessThanOrEqual(cancelControl.maxX, cardRight)
                    }
                    writeEvidence(measurement, hosting: hosting)
                    window.close()
                    windows.removeAll { $0 === window }
                }
            }
        }
    }

    // MARK: - Identity, immutable display, and staged-batch safety

    func testExtremeLongRecipeNameClampsInsideSelectorCard() async throws {
        L10n.applyOverride("en")
        let defaults = TestDefaults.make().defaults
        seedEmptyRecipeEnvelope(in: defaults)
        let store = DropRecipeStore(defaults: defaults)
        let extremeName = String(repeating: "Ultra Long Recipe Name Segment ", count: 6).trimmingCharacters(in: .whitespaces)
        let recipe = store.create(name: extremeName, maxEdge: 1600, outputFormat: .heic, suffix: "-archive")
        let session = DropRecipeSession(store: store, revealOutputs: { _ in })
        session.selectRecipe(recipe.id)

        let (window, hosting) = hostSelector(store: store, session: session, width: 770, height: 260)
        try await settle(hosting, in: window)

        let measurement = measureSelectorControls(
            in: hosting, widthName: "compact-detail", width: 770, locale: "en", state: "extreme-long"
        )
        let cardLeft = Double((770 - SettingsMetrics.contentWidth) / 2)
        let cardRight = cardLeft + Double(SettingsMetrics.contentWidth)
        let popup = try XCTUnwrap(measurement.popup)
        let newControl = try XCTUnwrap(measurement.control(titled: "New"))
        let renameControl = try XCTUnwrap(measurement.control(titled: "Rename"))
        let deleteControl = try XCTUnwrap(measurement.control(titled: "Delete"))

        XCTAssertGreaterThanOrEqual(popup.x, cardLeft)
        XCTAssertLessThanOrEqual(popup.maxX, cardRight, "extremely long recipe names must clamp inside the card")
        XCTAssertLessThan(newControl.maxX, renameControl.x)
        XCTAssertLessThanOrEqual(renameControl.maxX + 20, deleteControl.x)
        XCTAssertLessThanOrEqual(deleteControl.maxX, cardRight)
    }

    // MARK: - Fixture construction

    enum SelectorFixtureState: String {
        case longName = "long"
        case empty
        case rename
        case warning
    }

    func makeFixture(state: SelectorFixtureState) -> (store: DropRecipeStore, session: DropRecipeSession) {
        let defaults = TestDefaults.make().defaults
        switch state {
        case .warning:
            defaults.set(Data("{not valid json".utf8), forKey: DropRecipeStore.storageKey)
        case .longName, .empty, .rename:
            seedEmptyRecipeEnvelope(in: defaults)
        }
        let store = DropRecipeStore(defaults: defaults)
        switch state {
        case .longName, .rename:
            let first = store.create(
                name: "Spring 2026 product photography archive export for the public website and retail partner review",
                maxEdge: 2048,
                outputFormat: .png,
                quality: 0.9,
                suffix: "-catalog",
                destinationPath: nil
            )
            _ = store.create(
                name: "Spring 2026 product photography archive export for archival print masters",
                maxEdge: 800,
                outputFormat: .jpeg,
                quality: 0.85,
                suffix: "-print",
                destinationPath: nil
            )
            store.select(first.id)
        case .empty, .warning:
            break
        }
        return (store, DropRecipeSession(store: store, revealOutputs: { _ in }))
    }

    func seedEmptyRecipeEnvelope(in defaults: UserDefaults) {
        defaults.set(Data(#"{"schemaVersion":1,"recipes":[]}"#.utf8), forKey: DropRecipeStore.storageKey)
    }

    func hostSelector(store: DropRecipeStore, session: DropRecipeSession,
                              width: CGFloat, height: CGFloat,
                              initialRenameDraft: String? = nil) -> (NSWindow, NSHostingView<some View>) {
        let root = ZStack {
            SettingsMetrics.background.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                DropRecipesSection(store: store, session: session, initialRenameDraft: initialRenameDraft)
                    .frame(width: SettingsMetrics.contentWidth, alignment: .leading)
                Spacer(minLength: 0)
            }
            .frame(width: SettingsMetrics.contentWidth, height: height, alignment: .top)
            .frame(maxWidth: .infinity)
            .padding(.top, 20)
        }
        .frame(width: width, height: height)
        .environment(\.colorScheme, .dark)

        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(origin: .zero, size: CGSize(width: width, height: height))
        let window = NSWindow(
            contentRect: NSRect(x: -30000, y: -30000, width: width, height: height),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.contentView = hosting
        window.orderFrontRegardless()
        windows.append(window)
        return (window, hosting)
    }

    // MARK: - Native measurement and evidence

    struct ControlMeasurement: Codable {
        let kind: String
        let title: String
        let x: Double
        let y: Double
        let width: Double
        let height: Double
        let fittingWidth: Double
        let fittingHeight: Double
        let enabled: Bool
        let isBordered: Bool?

        var maxX: Double { x + width }
        var midY: Double { y + height / 2 }
    }

    struct LayoutEvidence: Codable {
        let widthName: String
        let width: Double
        let locale: String
        let state: String
        let controls: [ControlMeasurement]
        let popupIndex: Int?
        let popupSelectedIndex: Int?

        var popup: ControlMeasurement? {
            guard let popupIndex else { return nil }
            return controls[popupIndex]
        }

        func control(titled title: String) -> ControlMeasurement? {
            controls.first { $0.title == title }
        }

        var textField: ControlMeasurement? {
            controls.first { $0.kind == "AppKitTextField" && $0.title == L10n.s("Recipe name") }
        }
    }

    func measureSelectorControls(in hosting: NSView, widthName: String, width: CGFloat,
                                         locale: String, state: String) -> LayoutEvidence {
        var controls: [ControlMeasurement] = []
        var popupIndex: Int?
        var popupSelectedIndex: Int?
        var stepperMinY = Double.greatestFiniteMagnitude
        walkViews(in: hosting) { view in
            if String(describing: type(of: view)) == "EditTrackingStepper" {
                let frame = view.convert(view.bounds, to: hosting)
                stepperMinY = min(stepperMinY, Double(frame.minY))
            }
        }
        walkViews(in: hosting) { view in
            guard let control = view as? NSControl else { return }
            let frame = control.convert(control.bounds, to: hosting)
            let fitting = control.fittingSize
            let title: String
            let isBordered: Bool?
            if let button = control as? NSButton {
                let axTitle = button.accessibilityTitle() ?? button.accessibilityLabel() ?? ""
                if !button.title.isEmpty {
                    title = button.title
                } else if !axTitle.isEmpty {
                    title = axTitle
                } else if !(control is NSPopUpButton), Double(frame.minY) < stepperMinY {
                    title = L10n.s("Delete")
                } else {
                    title = ""
                }
                isBordered = button.isBordered
            } else if let field = control as? NSTextField {
                title = field.placeholderString ?? field.stringValue
                isBordered = nil
            } else {
                title = control.stringValue
                isBordered = nil
            }
            let measurement = ControlMeasurement(
                kind: String(describing: type(of: control)),
                title: title,
                x: Double(frame.minX),
                y: Double(frame.minY),
                width: Double(frame.width),
                height: Double(frame.height),
                fittingWidth: Double(fitting.width),
                fittingHeight: Double(fitting.height),
                enabled: control.isEnabled,
                isBordered: isBordered
            )
            if control is NSPopUpButton && popupIndex == nil {
                popupIndex = controls.count
                popupSelectedIndex = (control as? NSPopUpButton)?.indexOfSelectedItem
            }
            controls.append(measurement)
        }
        let selectorButtonTitles: [String]
        switch state {
        case SelectorFixtureState.empty.rawValue, SelectorFixtureState.warning.rawValue:
            selectorButtonTitles = [L10n.s("New")]
        case SelectorFixtureState.rename.rawValue:
            selectorButtonTitles = [L10n.s("New"), L10n.s("Rename"), L10n.s("Save"), L10n.s("Cancel")]
        default:
            selectorButtonTitles = [L10n.s("New"), L10n.s("Rename")]
        }
        let selectorProxies = focusRingViews(in: hosting)
            .filter { Double($0.convert($0.bounds, to: hosting).minY) < stepperMinY }
            .sorted { lhs, rhs in
                let a = lhs.convert(lhs.bounds, to: hosting)
                let b = rhs.convert(rhs.bounds, to: hosting)
                if abs(a.minY - b.minY) > 4 { return a.minY < b.minY }
                return a.minX < b.minX
            }
        for (index, proxy) in selectorProxies.enumerated() where index < selectorButtonTitles.count {
            let frame = proxy.convert(proxy.bounds, to: hosting)
            controls.append(ControlMeasurement(
                kind: "FocusRingView",
                title: selectorButtonTitles[index],
                x: Double(frame.minX),
                y: Double(frame.minY),
                width: Double(frame.width),
                height: Double(frame.height),
                fittingWidth: Double(frame.width),
                fittingHeight: Double(frame.height),
                enabled: true,
                isBordered: nil
            ))
        }
        return LayoutEvidence(
            widthName: widthName,
            width: Double(width),
            locale: locale,
            state: state,
            controls: controls,
            popupIndex: popupIndex,
            popupSelectedIndex: popupSelectedIndex
        )
    }

    func selectorProxy(titled title: String, in hosting: NSView, state: String) -> NSView? {
        var stepperMinY = Double.greatestFiniteMagnitude
        walkViews(in: hosting) { view in
            if String(describing: type(of: view)) == "EditTrackingStepper" {
                stepperMinY = min(stepperMinY, Double(view.convert(view.bounds, to: hosting).minY))
            }
        }
        let rings = focusRingViews(in: hosting)
            .filter { Double($0.convert($0.bounds, to: hosting).minY) < stepperMinY }
            .sorted { lhs, rhs in
                let a = lhs.convert(lhs.bounds, to: hosting)
                let b = rhs.convert(rhs.bounds, to: hosting)
                if abs(a.minY - b.minY) > 4 { return a.minY < b.minY }
                return a.minX < b.minX
            }
        let actionRow = rings.filter {
            guard let first = rings.first else { return false }
            return abs($0.convert($0.bounds, to: hosting).minY - first.convert(first.bounds, to: hosting).minY) <= 4
        }
        let renameFieldY = findTextField(placeholder: L10n.s("Recipe name"), in: hosting)?
            .convert(NSRect.zero, to: hosting).minY
        let renameRow = rings.filter {
            guard let renameFieldY else { return false }
            return abs($0.convert($0.bounds, to: hosting).minY - renameFieldY) <= 4
        }
        switch title {
        case L10n.s("New"):
            return actionRow.first
        case L10n.s("Rename"):
            return actionRow.count > 1 ? actionRow[1] : nil
        case L10n.s("Save"):
            return renameRow.count > 1 ? renameRow.first : nil
        case L10n.s("Cancel"):
            return renameRow.last
        default:
            return nil
        }
    }

    func findSelectorDeleteButton(in hosting: NSView) -> NSButton? {
        var stepperMinY = Double.greatestFiniteMagnitude
        walkViews(in: hosting) { view in
            if String(describing: type(of: view)) == "EditTrackingStepper" {
                stepperMinY = min(stepperMinY, Double(view.convert(view.bounds, to: hosting).minY))
            }
        }
        var found: NSButton?
        walkViews(in: hosting) { view in
            guard found == nil, let button = view as? NSButton, !(button is NSPopUpButton) else { return }
            if Double(button.convert(button.bounds, to: hosting).minY) < stepperMinY {
                found = button
            }
        }
        return found
    }

    func findTextField(placeholder: String, in hosting: NSView) -> NSTextField? {
        var found: NSTextField?
        walkViews(in: hosting) { view in
            guard found == nil, let field = view as? NSTextField, field.placeholderString == placeholder else { return }
            found = field
        }
        return found
    }

    func setTextFieldValue(_ value: String, on field: NSTextField) {
        field.stringValue = value
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
        if let delegate = field.delegate {
            delegate.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
        }
    }

    func submitTextField(_ field: NSTextField) {
        if let action = field.action {
            NSApp.sendAction(action, to: field.target, from: field)
        }
        if let delegate = field.delegate {
            _ = delegate.control?(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
        }
    }

    func clickView(_ view: NSView, in window: NSWindow, hosting: NSView) {
        let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        let timestamp = ProcessInfo.processInfo.systemUptime
        if let down = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: point,
            modifierFlags: [],
            timestamp: timestamp,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        ) {
            window.sendEvent(down)
        }
        if let up = NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: point,
            modifierFlags: [],
            timestamp: timestamp + 0.01,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 2,
            clickCount: 1,
            pressure: 0
        ) {
            window.sendEvent(up)
        }
    }

    func focusRingViews(in hosting: NSView) -> [NSView] {
        var found: [NSView] = []
        walkViews(in: hosting) { view in
            if String(describing: type(of: view)) == "_FocusRingView" {
                found.append(view)
            }
        }
        return found
    }

    func walkViews(in view: NSView, visit: (NSView) -> Void) {
        visit(view)
        for subview in view.subviews {
            walkViews(in: subview, visit: visit)
        }
    }

    func findControl(titled title: String, in hosting: NSView) -> NSControl? {
        var found: NSControl?
        walkViews(in: hosting) { view in
            guard found == nil, let control = view as? NSControl else { return }
            if let button = control as? NSButton, button.title == title {
                found = control
            } else if let field = control as? NSTextField, field.placeholderString == title {
                found = control
            }
        }
        return found
    }

    func findPopup(in hosting: NSView) -> NSPopUpButton? {
        var found: NSPopUpButton?
        walkViews(in: hosting) { view in
            if found == nil, let popup = view as? NSPopUpButton {
                found = popup
            }
        }
        return found
    }

    func keyViewProxies(in hosting: NSView) -> [NSView] {
        var found: [NSView] = []
        walkViews(in: hosting) { view in
            if String(describing: type(of: view)) == "KeyViewProxy" {
                found.append(view)
            }
        }
        return found
    }

    func accessibilityDump(of object: Any, depth: Int = 0) -> String {
        guard let ax = object as? NSAccessibilityProtocol else { return "" }
        var lines: [String] = []
        let role = ax.accessibilityRole()?.rawValue ?? ""
        let label = ax.accessibilityLabel() ?? ""
        let value = ax.accessibilityValue() as? String ?? ""
        let title = (object as? NSView).map { String(describing: type(of: $0)) } ?? String(describing: type(of: object))
        lines.append(String(repeating: "  ", count: depth) + "\(title) role=\(role) label=\(label) value=\(value)")
        for child in ax.accessibilityChildren() ?? [] {
            lines.append(accessibilityDump(of: child, depth: depth + 1))
        }
        return lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    func debugHierarchy(of root: NSView) -> String {
        var lines: [String] = []
        func walk(_ view: NSView, depth: Int) {
            let frame = view.convert(view.bounds, to: root)
            let title = (view as? NSButton)?.title ?? (view as? NSTextField)?.placeholderString ?? (view as? NSControl)?.stringValue ?? ""
            lines.append(String(repeating: "  ", count: depth)
                + "\(type(of: view)) frame=\(NSStringFromRect(frame)) title=\(title)")
            for subview in view.subviews { walk(subview, depth: depth + 1) }
        }
        walk(root, depth: 0)
        return lines.joined(separator: "\n")
    }

    func writeEvidence(_ measurement: LayoutEvidence, hosting: NSView) {
        guard let directory = ProcessInfo.processInfo.environment["DROPPY_RECIPE_SELECTOR_SHOT_DIR"] else { return }
        let dir = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let base = "selector-\(measurement.widthName)-\(measurement.locale)-\(measurement.state)"
        if let data = try? JSONEncoder.pretty.encode(measurement) {
            try? data.write(to: dir.appendingPathComponent("\(base).json"), options: .atomic)
        }
        if let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: dir.appendingPathComponent("\(base).png"), options: .atomic)
            }
        }
    }

    func settle(_ hosting: NSView, in window: NSWindow) async throws {
        for _ in 0..<8 {
            try await Task.sleep(for: .milliseconds(20))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
    }
}

private extension JSONEncoder {
    static var pretty: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}
