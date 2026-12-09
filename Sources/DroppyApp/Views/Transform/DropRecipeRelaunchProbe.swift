import AppKit
import CryptoKit
import SwiftUI

/// Strictly isolated two-process full-restart verification driver invoked only
/// via `DroppyApp --drop-recipe-verify <phase1|phase2> <tempRoot>`. Runs with
/// `.prohibited` activation policy (never takes focus or touches real Finder,
/// real clipboard, or real ~/Library preferences/Application Support).
@MainActor
enum DropRecipeRelaunchProbe {
    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        guard let flagIdx = args.firstIndex(of: "--drop-recipe-verify"),
              args.count > flagIdx + 2 else { return false }
        let phase = args[flagIdx + 1]
        let rootURL = URL(fileURLWithPath: args[flagIdx + 2], isDirectory: true).resolvingSymlinksInPath().standardizedFileURL
        let tempRoot = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL
        guard rootURL.path.hasPrefix(tempRoot.path + "/") else {
            fputs("DropRecipeRelaunchProbe refused non-temporary root.\n", stderr)
            exit(2)
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let prefsPath = rootURL.appendingPathComponent("Preferences").path
        guard let defaults = UserDefaults(suiteName: prefsPath) else { exit(3) }
        let historyURL = rootURL
            .appendingPathComponent("ApplicationSupport", isDirectory: true)
            .appendingPathComponent("DropRecipes", isDirectory: true)
            .appendingPathComponent("recent-batches.v1.json")

        let droppyStore = DroppyStore(defaults: defaults)
        let recipeStore = DropRecipeStore(defaults: defaults)
        let historyStore = DropRecipeHistoryStore(fileURL: historyURL)
        var revealed: [[String]] = []
        let session = DropRecipeSession(
            store: recipeStore,
            historyStore: historyStore,
            revealOutputs: { urls in revealed.append(urls.map(\.lastPathComponent)) }
        )
        let controller = DropRecipesWindowController(
            store: recipeStore,
            session: session,
            historyStore: historyStore,
            onOpenSettings: {}
        )

        Task { @MainActor in
            let code = await execute(
                phase: phase,
                root: rootURL,
                droppyStore: droppyStore,
                recipeStore: recipeStore,
                historyStore: historyStore,
                session: session,
                controller: controller,
                revealed: { revealed }
            )
            exit(code)
        }
        app.run()
        return true
    }

    /// Offscreen measurement windows must outlive their close: releasing an
    /// NSWindow while a transform animation is still registered makes a later
    /// CoreAnimation commit dealloc the animation against a dangling pointer
    /// (_NSWindowTransformAnimation) and crash the probe process. The probe
    /// exits moments later, so retaining them costs nothing.
    static var retainedMeasurementWindows: [NSWindow] = []

    static func measureMenuBarOpenFSChecks(
        droppyStore: DroppyStore,
        recipeStore: DropRecipeStore,
        session: DropRecipeSession
    ) -> Int {
        final class Box: @unchecked Sendable {
            private let lock = NSLock()
            var count = 0
            func inc() { lock.lock(); count += 1; lock.unlock() }
            func value() -> Int { lock.lock(); defer { lock.unlock() }; return count }
        }
        let box = Box()
        DropRecipeFS.setAccessProbe { _ in box.inc() }
        defer { DropRecipeFS.setAccessProbe(nil) }

        let size = CGSize(width: 360, height: 560)
        let hosting = NSHostingView(rootView: MenuBarPopupView(
            store: droppyStore,
            displays: DisplaySummary(),
            recipeStore: recipeStore,
            recipeSession: session,
            onShowNotch: {},
            onQuit: {}
        ))
        hosting.frame = NSRect(origin: .zero, size: size)
        let win = NSWindow(
            contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        win.alphaValue = 0
        win.ignoresMouseEvents = true
        win.contentView = hosting
        retainedMeasurementWindows.append(win)
        win.orderFrontRegardless()
        hosting.layoutSubtreeIfNeeded()
        win.displayIfNeeded()
        win.contentView = NSView()
        win.close()
        return box.value()
    }

    private static func execute(
        phase: String,
        root: URL,
        droppyStore: DroppyStore,
        recipeStore: DropRecipeStore,
        historyStore: DropRecipeHistoryStore,
        session: DropRecipeSession,
        controller: DropRecipesWindowController,
        revealed: @escaping () -> [[String]]
    ) async -> Int32 {
        if phase == "basket-evidence-seed" || phase == "basket-evidence-check" {
            return await executeBasketEvidence(phase: phase, root: root, droppyStore: droppyStore, recipeStore: recipeStore, historyStore: historyStore, session: session, controller: controller, revealed: revealed)
        }

        if phase == "basket-review-smoke" || phase == "basket-review-smoke-c" || phase == "basket-review-smoke-d" || phase == "basket-review-scoped" || phase == "basket-review-recipe-stale" || phase == "basket-review-cancel" {
            return await executeBasketReview(phase: phase, root: root, droppyStore: droppyStore, recipeStore: recipeStore, historyStore: historyStore, session: session, controller: controller, revealed: revealed)
        }

        if phase == "basket-add-smoke" {
            return await executeBasketAdd(phase: phase, root: root, droppyStore: droppyStore, recipeStore: recipeStore, historyStore: historyStore, session: session, controller: controller, revealed: revealed)
        }

        if phase == "search-smoke" {
            return await executeSearchSmoke(phase: phase, root: root, droppyStore: droppyStore, recipeStore: recipeStore, historyStore: historyStore, session: session, controller: controller, revealed: revealed)
        }

        if phase == "receipt-seed" || phase == "receipt-verify" {
            return await executeReceipt(phase: phase, root: root, droppyStore: droppyStore, recipeStore: recipeStore, historyStore: historyStore, session: session, controller: controller, revealed: revealed)
        }

        if phase == "basket-roundtrip-seed" || phase == "basket-roundtrip-first" || phase == "basket-roundtrip-resume" {
            return await executeBasketRoundtrip(phase: phase, root: root, droppyStore: droppyStore, recipeStore: recipeStore, historyStore: historyStore, session: session, controller: controller, revealed: revealed)
        }

        if phase.hasPrefix("filetray-draft-") {
            return await executeFileTrayDraft(phase: phase, root: root, droppyStore: droppyStore, recipeStore: recipeStore, historyStore: historyStore, session: session, controller: controller, revealed: revealed)
        }

        if phase.hasPrefix("draft-") {
            return await executeDraftRecovery(phase: phase, root: root, droppyStore: droppyStore, recipeStore: recipeStore, historyStore: historyStore, session: session, controller: controller, revealed: revealed)
        }

        if phase == "phase1" {
            return await executeOriginalPhaseOne(phase: phase, root: root, droppyStore: droppyStore, recipeStore: recipeStore, historyStore: historyStore, session: session, controller: controller, revealed: revealed)
        }

        if phase == "phase2" {
            return await executeOriginalPhaseTwo(phase: phase, root: root, droppyStore: droppyStore, recipeStore: recipeStore, historyStore: historyStore, session: session, controller: controller, revealed: revealed)
        }

        if phase == "interrupt-between" {
            return await executeInterruptBetween(phase: phase, root: root, droppyStore: droppyStore, recipeStore: recipeStore, historyStore: historyStore, session: session, controller: controller, revealed: revealed)
        }

        if phase == "recover-between" {
            return await executeRecoverBetween(phase: phase, root: root, droppyStore: droppyStore, recipeStore: recipeStore, historyStore: historyStore, session: session, controller: controller, revealed: revealed)
        }

        if phase == "interrupt-publish" {
            return await executeInterruptPublish(phase: phase, root: root, droppyStore: droppyStore, recipeStore: recipeStore, historyStore: historyStore, session: session, controller: controller, revealed: revealed)
        }

        if phase == "recover-publish" {
            return await executeRecoverPublish(phase: phase, root: root, droppyStore: droppyStore, recipeStore: recipeStore, historyStore: historyStore, session: session, controller: controller, revealed: revealed)
        }

        if phase == "interrupt-after-handoff" {
            return await executeInterruptAfterHandoff(phase: phase, root: root, droppyStore: droppyStore, recipeStore: recipeStore, historyStore: historyStore, session: session, controller: controller, revealed: revealed)
        }

        if phase == "recover-after-handoff" {
            return await executeRecoverAfterHandoff(phase: phase, root: root, droppyStore: droppyStore, recipeStore: recipeStore, historyStore: historyStore, session: session, controller: controller, revealed: revealed)
        }

        return 99
    }
}

final class FSProbeCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}
