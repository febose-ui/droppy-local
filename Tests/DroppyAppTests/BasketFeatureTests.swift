import AppKit
import SwiftUI
import XCTest
@testable import DroppyApp

/// F1 — Basket mass drag-out and per-slot clear-after-drop.
/// Pure store logic only; the physical drag session is owner-exercised.
@MainActor
final class BasketFeatureTests: XCTestCase {
    override func tearDown() {
        TestDefaults.removeAll()
        super.tearDown()
    }

    // MARK: - Per-slot flag

    // MARK: - Clear on deliver

    // MARK: - Mass drag URL assembly

    // MARK: - Pinned missing-file relink

    // MARK: - Locate File feedback flow

    // MARK: - Path replacement



    func captureReviewWorkflowIfRequested(session: DropRecipeSession, recipes: DropRecipeStore, history: DropRecipeHistoryStore) {
        guard let dir = ProcessInfo.processInfo.environment["DROPPY_BASKET_REVIEW_SHOT_DIR"] else { return }
        for (language, name) in [("en", "basket-review-recipes-en.png"), ("pt-PT", "basket-review-recipes-pt.png")] {
            L10n.applyOverride(language)
            let host = NSHostingView(rootView: DropRecipesQuickView(store: recipes, session: session, historyStore: history, initialTab: .run, onOpenSettings: {}))
            host.frame = NSRect(origin: .zero, size: CGSize(width: 420, height: 520))
            let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: 420, height: 520), styleMask: .borderless, backing: .buffered, defer: false)
            window.alphaValue = 0; window.ignoresMouseEvents = true; window.contentView = host; window.orderFrontRegardless()
            host.layoutSubtreeIfNeeded(); window.displayIfNeeded()
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                if let png = rep.representation(using: .png, properties: [:]) {
                    let root = URL(fileURLWithPath: dir, isDirectory: true)
                    try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                    try? png.write(to: root.appendingPathComponent(name), options: .atomic)
                }
            }
            window.contentView = NSView(); window.close()
        }
        L10n.applyOverride(nil)
    }


    // MARK: - Helpers

    func makeFolders() throws -> (URL, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let copies = root.appendingPathComponent("copies", isDirectory: true)
        try FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return (root, copies)
    }
}

extension BasketFeatureTests {
    /// The Basket's floating window was a fixed 264×180; at accessibility type
    /// the tile names and "Drag all" were clipped. It now scales with the type
    /// size, capped at 1.5× so it cannot take over the screen.
    @MainActor
    func testBasketWindowSizeFollowsTypeScale() {
        let previous = DroppyUI.typeScale
        defer { DroppyUI.typeScale = previous }

        DroppyUI.typeScale = 1.0
        XCTAssertEqual(BasketPanel.fullSize.width, 264)
        XCTAssertEqual(BasketPanel.fullSize.height, 180)

        DroppyUI.typeScale = 1.47
        XCTAssertEqual(BasketPanel.fullSize.width, 264 * 1.47, accuracy: 0.001)
        XCTAssertEqual(BasketPanel.fullSize.height, 180 * 1.47, accuracy: 0.001)

        DroppyUI.typeScale = 2.0
        XCTAssertEqual(BasketPanel.fullSize.width, 264 * 1.5, accuracy: 0.001)
        XCTAssertEqual(BasketPanel.fullSize.height, 180 * 1.5, accuracy: 0.001)
    }
}
