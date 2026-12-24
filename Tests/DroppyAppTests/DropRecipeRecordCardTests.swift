import AppKit
import SwiftUI
import XCTest
@testable import DroppyApp

/// Regression coverage for the split Drop Recipes record cards
/// (`DropRecipeStatusCards`, `DropRecipeWorkflowUI`, `DropRecipeSession`, and
/// `DropRecipeReceiptView`). Set `DROPPY_RECORD_CARD_SHOT_DIR` to write
/// offscreen captures when running on macOS.
@MainActor
final class DropRecipeRecordCardTests: XCTestCase {
    private var folders: [URL] = []

    override func tearDown() {
        L10n.applyOverride(nil)
        folders.forEach { try? FileManager.default.removeItem(at: $0) }
        folders = []
        TestDefaults.removeAll()
        super.tearDown()
    }

    func testCardsRenderInEveryStateSizeAndLanguage() async throws {
        let long = "Marketing screenshots for the public website and the press kit"
        let saved = try await session(name: long, state: .saved)
        let unreadable = try await session(name: long, state: .unreadable)
        let transfer = try await session(name: long, state: .transfer)
        let transferUnreadable = try await session(name: long, state: .transferUnreadable)

        for (language, width) in [("en", 360.0), ("en", 640.0), ("pt-PT", 360.0)] {
            L10n.applyOverride(language)
            for dark in [true, false] {
                let suffix = "\(language)-\(Int(width))-\(dark ? "dark" : "light")"
                for (name, session) in [("saved", saved), ("unreadable", unreadable),
                                        ("transfer", transfer), ("transfer-unreadable", transferUnreadable)] {
                    let size = try render(VStack(spacing: 12) {
                        DropRecipeTransferCard(session: session)
                        DropRecipeSavedDraftCard(session: session)
                    }, width: width, dark: dark, name: "\(name)-\(suffix)")
                    XCTAssertGreaterThan(size.height, 90, "\(name) \(suffix) drew no card")
                }
                for compact in [true, false] {
                    _ = try render(DropRecipeDropZone(recipeName: long + " " + long, compact: compact,
                                                      isTargeted: .constant(!dark), onDrop: { _ in false },
                                                      onChooseFiles: {}),
                                   width: width, dark: dark, name: "zone-\(compact ? "compact" : "regular")-\(suffix)")
                }
                _ = try render(DropRecipeNoticeBanner(
                    notice: .init(kind: .warning, message: L10n.s(DropRecipeDraftError.stale.messageKey)), onDismiss: {}),
                    width: width, dark: dark, name: "notice-\(suffix)")
            }
        }
    }

    /// Opening a draft disables its buttons while every file is checked, so the
    /// card has to say why, and stop saying it once the preview is up.
    func testOpeningADraftReportsTheFileCheckUntilThePreviewAppears() async throws {
        let session = try await session(name: "Web", state: .saved)
        guard case .saved(let draft) = session.draftState else { return XCTFail("no saved draft") }
        XCTAssertNil(session.recordCheckLabel, "loading the record is not a file check")

        let opening = Task { await session.openDraft(draft) }
        let deadline = ContinuousClock.now + .seconds(5)
        while !session.isReviewingPart, session.stagedBatch == nil, ContinuousClock.now < deadline { await Task.yield() }
        XCTAssertTrue(session.isReviewingPart)
        XCTAssertFalse(session.canDiscardDraft)
        XCTAssertEqual(session.recordCheckLabel, L10n.s("Checking files and output names…"))

        await opening.value
        XCTAssertNotNil(session.stagedBatch)
        XCTAssertNil(session.recordCheckLabel)
    }

    func testUncheckedDraftCardNeverClaimsReadyToSaveAndReceiptAvoidsDefaultActionCopy() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let cardsSource = try String(
            contentsOf: repoRoot.appendingPathComponent("Sources/DroppyApp/Views/Transform/DropRecipeStatusCards.swift"),
            encoding: .utf8
        )
        XCTAssertFalse(cardsSource.contains("Ready to save"),
                       "unchecked saved-draft and interrupted-part cards must never claim Ready to save")
        XCTAssertTrue(cardsSource.contains("state == .unreadable ? DroppyUI.amber : DroppyUI.mint"))
        XCTAssertTrue(cardsSource.contains("state == .unreadable ? L10n.s(\"Needs review\") : nil"))

        let receiptSource = try String(
            contentsOf: repoRoot.appendingPathComponent("Sources/DroppyApp/Views/Transform/DropRecipeReceiptView.swift"),
            encoding: .utf8
        )
        XCTAssertFalse(receiptSource.contains("Copy receipt\") { copyReceipt() }\n                .buttonStyle(.borderedProminent)\n                .tint(accentColor)\n                .controlSize(.small)\n                .disabled(!isCurrent)\n                .keyboardShortcut(.defaultAction)"),
                       "pressing Return in a receipt must not silently replace the clipboard")
    }

    // MARK: - Fixtures

    private enum Record { case saved, unreadable, transfer, transferUnreadable }

    private func session(name: String, state: Record) async throws -> DropRecipeSession {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DropRecipeRecordCard-\(UUID().uuidString)", isDirectory: true)
        folders.append(root)
        let destination = root.appendingPathComponent("Exports", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let files = try (0..<3).map { index in
            let url = root.appendingPathComponent("shot-\(index).png")
            try Data("png".utf8).write(to: url)
            return url
        }
        let storage = DropRecipeHistoryStorage(fileURL: root.appendingPathComponent("recent-batches.v1.json"))
        let recipe = DropRecipe(name: name, destinationPath: destination.path)
        let inputs = DropRecipeInput.stage(files)
        let identity = FileIdentity.current(for: destination)
        _ = try await storage.saveDraft(recipe: recipe, destinationIdentity: identity, inputs: inputs,
                                        limit: 500, replacing: nil)
        switch state {
        case .saved: break
        case .unreadable: try Data("not json".utf8).write(to: storage.draftURL)
        case .transfer:
            let transfer = try DropRecipePartTransfer.make(batchID: UUID(), recipe: recipe, destinationIdentity: identity,
                                                           inputs: [inputs[0]], limit: 1)
            try JSONEncoder().encode(transfer).write(to: storage.transferURL)
        case .transferUnreadable: try Data("not json".utf8).write(to: storage.transferURL)
        }
        let session = DropRecipeSession(store: DropRecipeStore(defaults: TestDefaults.make().defaults),
                                        historyStore: DropRecipeHistoryStore(storage: storage), revealOutputs: { _ in })
        await session.ensureDraftLoaded()
        return session
    }

    /// Lays the view out at a fixed width and its natural height, in a window
    /// that is never shown.
    private func render<V: View>(_ view: V, width: CGFloat, dark: Bool, name: String) throws -> CGSize {
        let host = NSHostingView(rootView: view.padding(12).frame(width: width)
            .background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(x: -30000, y: -30000, width: width, height: 100),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        defer { window.contentView = NSView(); window.close() }
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        window.setContentSize(size)
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        if let folder = ProcessInfo.processInfo.environment["DROPPY_RECORD_CARD_SHOT_DIR"] {
            let url = URL(fileURLWithPath: folder, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                .write(to: url.appendingPathComponent(name + ".png"))
        }
        return size
    }
}
