import AppKit
import ApplicationServices
import CoreGraphics
import SwiftUI
import XCTest

/// Whether this test process can materialise a real self-pid accessibility
/// tree. The audits must never pass vacuously, but they also must not fail a
/// host (for example a locked console) that cannot expose AX at all.
enum HostedAXPrecondition: Equatable {
    case ready
    case unavailable(String)
}

/// The facts behind a precondition decision, kept separate from AppKit so the
/// decision table can be unit-tested with simulated hosts.
struct HostedAXSnapshot: Equatable {
    var screenIsLocked: Bool
    var processTrusted: Bool
    var activationPolicy: String
    var axWindowCount: Int
    var probeWindowFound: Bool
    var probeDescendantCount: Int
    var probeHasControl: Bool
}

@MainActor
enum HostedAXPreconditionProbe {
    private static var cached: HostedAXPrecondition?

    nonisolated static func evaluate(snapshot: HostedAXSnapshot) -> HostedAXPrecondition {
        if snapshot.screenIsLocked {
            return .unavailable("WindowServer withholds self-pid AX windows while the session screen is locked")
        }
        guard snapshot.processTrusted else {
            return .unavailable("AXIsProcessTrusted is false for the test process")
        }
        guard snapshot.probeWindowFound else {
            return .unavailable("probe window did not appear in the self-pid AX window list after 20 s (policy=\(snapshot.activationPolicy), axWindows=\(snapshot.axWindowCount))")
        }
        guard snapshot.probeDescendantCount > 0 else {
            return .unavailable("probe window appeared but exposed no AX children after 20 s")
        }
        guard snapshot.probeHasControl else {
            return .unavailable("probe window exposed AX children but no control after 20 s")
        }
        return .ready
    }

    static func skipUnlessReady() async throws {
        switch await current() {
        case .ready:
            return
        case .unavailable(let reason):
            throw XCTSkip(reason)
        }
    }

    private static func isScreenLocked() -> Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return (session?["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue ?? false
    }

    /// Probes one minimal SwiftUI button window through the same HIServices
    /// self-pid path VoiceOver uses. The result is cached for an unlocked
    /// session, while screen-lock state is re-checked live so an idle lock
    /// mid-suite skips cleanly instead of stalling 160 s on locked WindowServer.
    static func current() async -> HostedAXPrecondition {
        if isScreenLocked() {
            let policy = String(describing: NSApplication.shared.activationPolicy())
            let trusted = AXIsProcessTrusted()
            let snapshot = HostedAXSnapshot(screenIsLocked: true, processTrusted: trusted,
                                            activationPolicy: policy, axWindowCount: 0,
                                            probeWindowFound: false, probeDescendantCount: 0,
                                            probeHasControl: false)
            return evaluate(snapshot: snapshot)
        }
        if let cached { return cached }
        let result = await probe()
        cached = result
        return result
    }

    private static func probe() async -> HostedAXPrecondition {
        NSApplication.shared.finishLaunching()
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        let locked = (session?["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue ?? false
        let policy = String(describing: NSApplication.shared.activationPolicy())
        let trusted = AXIsProcessTrusted()
        if locked || !trusted {
            let snapshot = HostedAXSnapshot(screenIsLocked: locked, processTrusted: trusted,
                                            activationPolicy: policy, axWindowCount: 0,
                                            probeWindowFound: false, probeDescendantCount: 0,
                                            probeHasControl: false)
            let result = evaluate(snapshot: snapshot)
            print("HOSTED_AX_PROBE policy=\(policy) locked=\(locked) trusted=\(trusted) axWindows=0 children=0 result=\(result)")
            return result
        }

        let hosting = NSHostingView(rootView: AnyView(Button("AX probe") {}))
        hosting.frame = NSRect(x: 0, y: 0, width: 120, height: 44)
        let window = NSWindow(
            contentRect: NSRect(x: -30_000, y: -30_000, width: 120, height: 44),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.title = "HostedAXPreconditionProbe"
        window.setAccessibilityIdentifier("HostedAXPreconditionProbe")
        window.contentView = hosting
        defer {
            hosting.rootView = AnyView(EmptyView())
            window.orderOut(nil)
            window.contentView = nil
        }

        let app = AXUIElementCreateApplication(getpid())
        var lastWindowCount = 0
        var found = false
        var descendants = 0
        var hasControl = false
        // 800 × 25 ms is exactly the bounded 20-second environmental probe.
        for _ in 0..<800 {
            window.orderBack(nil)
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            try? await Task.sleep(for: .milliseconds(25))
            var windowsRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windowsRef) == .success,
                  let windows = windowsRef as? [AXUIElement] else { continue }
            lastWindowCount = windows.count
            guard let probeWindow = windows.first(where: { axString($0, "AXIdentifier") == "HostedAXPreconditionProbe" || axString($0, kAXTitleAttribute) == "HostedAXPreconditionProbe" }) else { continue }
            found = true
            descendants = descendantCount(probeWindow)
            hasControl = containsControl(probeWindow)
            if descendants > 0, hasControl { break }
        }

        let snapshot = HostedAXSnapshot(screenIsLocked: false, processTrusted: true,
                                        activationPolicy: policy, axWindowCount: lastWindowCount,
                                        probeWindowFound: found, probeDescendantCount: descendants,
                                        probeHasControl: hasControl)
        let result = evaluate(snapshot: snapshot)
        print("HOSTED_AX_PROBE policy=\(policy) locked=false trusted=true axWindows=\(lastWindowCount) probeFound=\(found) children=\(descendants) control=\(hasControl) result=\(result)")
        return result
    }

    private static func axValue(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    private static func axString(_ element: AXUIElement, _ attribute: String) -> String {
        axValue(element, attribute) as? String ?? ""
    }

    private static func axChildren(_ element: AXUIElement) -> [AXUIElement] {
        axValue(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func descendantCount(_ element: AXUIElement, depth: Int = 0) -> Int {
        guard depth < 20 else { return 0 }
        let children = axChildren(element)
        return children.count + children.reduce(0) { $0 + descendantCount($1, depth: depth + 1) }
    }

    private static func containsControl(_ element: AXUIElement, depth: Int = 0) -> Bool {
        guard depth < 20 else { return false }
        let role = axString(element, kAXRoleAttribute)
        if ["AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXTextField", "AXSlider"].contains(role) { return true }
        return axChildren(element).contains { containsControl($0, depth: depth + 1) }
    }
}


/// Shared bounded materialisation loop for hosted AX surfaces. Callers own
/// what a surface means and how it is inspected; this owns the timing,
/// re-order/layout pass, optional fresh-window retry, and the rule that a
/// transient "not materialised yet" answer is never treated as a final audit.
@MainActor
enum HostedAXPolling {
    static func pollMaterialization<Result>(
        initial: Result,
        attempts: Int,
        pollsPerAttempt: Int,
        prepareAttempt: (Int) -> Void,
        refresh: (Int) -> Void,
        evaluate: () -> Result,
        isTransient: (Result) -> Bool
    ) async -> Result {
        var result = initial
        for attempt in 0..<max(1, attempts) {
            prepareAttempt(attempt)
            for poll in 0..<max(1, pollsPerAttempt) {
                refresh(poll)
                try? await Task.sleep(for: .milliseconds(25))
                guard poll > 0 else { continue }
                result = evaluate()
                if !isTransient(result) { return result }
            }
        }
        return result
    }
}

final class HostedAXPreconditionTests: XCTestCase {
    private func snapshot(locked: Bool = false, trusted: Bool = true, windows: Int = 1,
                          found: Bool = true, descendants: Int = 2, control: Bool = true) -> HostedAXSnapshot {
        HostedAXSnapshot(screenIsLocked: locked, processTrusted: trusted,
                         activationPolicy: "regular", axWindowCount: windows,
                         probeWindowFound: found, probeDescendantCount: descendants,
                         probeHasControl: control)
    }

    func testPreconditionReturnsUnavailableForSimulatedLockedSession() {
        XCTAssertEqual(HostedAXPreconditionProbe.evaluate(snapshot: snapshot(locked: true)),
                       .unavailable("WindowServer withholds self-pid AX windows while the session screen is locked"))
    }

    func testPreconditionReturnsReadyForSimulatedGoodHost() {
        XCTAssertEqual(HostedAXPreconditionProbe.evaluate(snapshot: snapshot()), .ready)
    }

    func testPreconditionNamesMissingTrustWindowChildrenAndControl() {
        XCTAssertNotEqual(HostedAXPreconditionProbe.evaluate(snapshot: snapshot(trusted: false)), .ready)
        XCTAssertNotEqual(HostedAXPreconditionProbe.evaluate(snapshot: snapshot(found: false)), .ready)
        XCTAssertNotEqual(HostedAXPreconditionProbe.evaluate(snapshot: snapshot(descendants: 0)), .ready)
        XCTAssertNotEqual(HostedAXPreconditionProbe.evaluate(snapshot: snapshot(control: false)), .ready)
    }

    @MainActor
    func testMinimalProbeLogsRealHostEnvironment() async {
        // This intentionally does not fail an unavailable host; the audits
        // consume the same cached answer and either skip with the reason or
        // run their real assertions. The printed line is the required evidence.
        _ = await HostedAXPreconditionProbe.current()
    }
}
