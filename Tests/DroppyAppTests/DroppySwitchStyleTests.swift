import AppKit
import SwiftUI
import XCTest
@testable import DroppyApp

/// The lightweight settings switch must remain a real toggle, not only a
/// drawing: VoiceOver needs the toggle semantics/value and a keyboard user must
/// be able to change it without a mouse.
@MainActor
final class DroppySwitchStyleTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() async throws {
        windows.forEach { $0.orderOut(nil); $0.close() }
        windows.removeAll()
        try await super.tearDown()
    }

    private final class MutableState {
        var value = false
    }

    func testCustomSwitchKeepsToggleRoleKeyboardAndAXActivation() throws {
        let state = MutableState()
        let toggle = Toggle("", isOn: Binding(
            get: { state.value },
            set: { state.value = $0 }
        ))
        .labelsHidden()
        .toggleStyle(DroppySwitchStyle(width: 28, height: 16, accessibilityLabel: "Probe switch"))
        .accessibilityLabel("Probe switch")
        .padding(30)

        let hosting = NSHostingView(rootView: toggle)
        let size = NSSize(width: 120, height: 80)
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.title = "Droppy switch probe"
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = hosting
        window.orderFrontRegardless()
        windows.append(window)
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        for _ in 0..<6 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }

        window.recalculateKeyViewLoop()
        let keyViews = collectKeyViews(in: hosting)
        print("SWITCH_KEY_VIEWS " + keyViews.map { String(describing: type(of: $0)) }.joined(separator: ","))
        XCTAssertFalse(keyViews.isEmpty, "the custom switch must stay in the keyboard loop")
        if let first = keyViews.first {
            XCTAssertTrue(window.makeFirstResponder(first), "the custom switch must accept keyboard focus")
        }
        sendSpace(to: window)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertTrue(state.value, "Space on the focused custom switch must toggle it")

        let control = try XCTUnwrap(findSwitchControl(in: hosting), "the representable must host the lightweight control")
        XCTAssertEqual(control.accessibilityRole()?.rawValue, "AXSwitch")
        XCTAssertEqual(control.accessibilityTitle(), "Probe switch")
        XCTAssertEqual((control.accessibilityValue() as? NSNumber)?.intValue, 1)
        XCTAssertTrue(control.accessibilityPerformPress())
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertFalse(state.value, "the accessibility press action must toggle the custom switch off")
        XCTAssertEqual((control.accessibilityValue() as? NSNumber)?.intValue, 0)
        XCTAssertTrue(control.accessibilityPerformPress())
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertTrue(state.value, "a second accessibility press must toggle it on again")
        XCTAssertEqual((control.accessibilityValue() as? NSNumber)?.intValue, 1)
    }

    func testCustomCheckboxKeepsCheckboxRoleKeyboardAndAXActivation() throws {
        let state = MutableState()
        let checkbox = DroppyCheckboxRepresentable(isOn: Binding(
            get: { state.value },
            set: { state.value = $0 }
        ), title: "Probe checkbox")
        .fixedSize()
        .padding(30)

        let hosting = NSHostingView(rootView: checkbox)
        let size = NSSize(width: 180, height: 80)
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.title = "Droppy checkbox probe"
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = hosting
        window.orderFrontRegardless()
        windows.append(window)
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        for _ in 0..<4 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }

        let control = try XCTUnwrap(findCheckboxControl(in: hosting), "the representable must host the lightweight checkbox")
        XCTAssertGreaterThan(control.intrinsicContentSize.width, 60, "the checkbox hit target must include its visible label")
        window.recalculateKeyViewLoop()
        XCTAssertTrue(window.makeFirstResponder(control), "the custom checkbox must accept keyboard focus")
        sendSpace(to: window)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertTrue(state.value, "Space on the focused custom checkbox must toggle it")
        XCTAssertEqual(control.accessibilityRole(), .checkBox)
        XCTAssertEqual(control.accessibilityTitle(), "Probe checkbox")
        XCTAssertEqual((control.accessibilityValue() as? NSNumber)?.intValue, 1)
        XCTAssertTrue(control.accessibilityPerformPress())
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertFalse(state.value, "the accessibility press action must toggle the custom checkbox off")
        XCTAssertEqual((control.accessibilityValue() as? NSNumber)?.intValue, 0)
    }

    private func findCheckboxControl(in view: NSView) -> DroppyCheckboxControl? {
        if let control = view as? DroppyCheckboxControl { return control }
        for child in view.subviews {
            if let found = findCheckboxControl(in: child) { return found }
        }
        return nil
    }

    private func findSwitchControl(in view: NSView) -> DroppySwitchControl? {
        if let control = view as? DroppySwitchControl { return control }
        for child in view.subviews {
            if let found = findSwitchControl(in: child) { return found }
        }
        return nil
    }

    private func collectKeyViews(in view: NSView) -> [NSView] {
        var found: [NSView] = []
        func walk(_ candidate: NSView) {
            let typeName = String(describing: type(of: candidate))
            let isControl = (candidate as? NSControl)?.acceptsFirstResponder == true
            if (typeName == "KeyViewProxy" || isControl), !candidate.isHiddenOrHasHiddenAncestor,
               candidate.frame.width > 0, candidate.frame.height > 0 {
                found.append(candidate)
            }
            candidate.subviews.forEach(walk)
        }
        walk(view)
        return found
    }

    private func sendSpace(to window: NSWindow) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil,
                characters: " ", charactersIgnoringModifiers: " ",
                isARepeat: false, keyCode: 49
            ) else { continue }
            window.sendEvent(event)
        }
    }




}
