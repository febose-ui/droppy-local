import AppKit
import SwiftUI
import XCTest
@testable import DroppyApp

/// Focused offscreen coverage for the Settings → Converter saved-recipe selector.
/// DropRecipeSavedSelectorTests — duplicate-name identity preservation and
/// the rename flow (validation, enter-to-save, cancel, callbacks).
extension DropRecipeSavedSelectorTests {
    func testDuplicateNamesKeepExactUUIDIdentityAndDisplayDoesNotMutateRecipesOrStagedJob() async throws {
        L10n.applyOverride("en")
        let defaults = TestDefaults.make().defaults
        seedEmptyRecipeEnvelope(in: defaults)
        let store = DropRecipeStore(defaults: defaults)
        let first = store.create(name: "Shared Name", maxEdge: 900, outputFormat: .png)
        let second = store.create(name: "Shared Name", maxEdge: 1800, outputFormat: .jpeg)
        let session = DropRecipeSession(store: store, revealOutputs: { _ in })
        session.selectRecipe(second.id)

        let recipesBefore = store.recipes
        let selectedBefore = store.selectedID
        let persistedBefore = defaults.data(forKey: DropRecipeStore.storageKey)

        let (window, hosting) = hostSelector(store: store, session: session, width: 770, height: 220)
        try await settle(hosting, in: window)

        XCTAssertEqual(store.recipes, recipesBefore, "rendering the selector must not rewrite recipes")
        XCTAssertEqual(store.selectedID, selectedBefore, "rendering the selector must not rewrite selection")
        XCTAssertEqual(defaults.data(forKey: DropRecipeStore.storageKey), persistedBefore,
                       "rendering the selector must not write the isolated recipe store")
        XCTAssertEqual(store.selectedRecipe?.id, second.id)

        let popupMeasurement = measureSelectorControls(
            in: hosting,
            widthName: "identity",
            width: 770,
            locale: "en",
            state: "duplicates"
        ).popup
        let popup = try XCTUnwrap(findPopup(in: hosting))
        XCTAssertEqual(popup.numberOfItems, 2)
        XCTAssertEqual(popup.itemTitle(at: 0), "Shared Name")
        XCTAssertEqual(popup.itemTitle(at: 1), "Shared Name")
        XCTAssertEqual(popup.indexOfSelectedItem, 1,
                       "the second visually identical recipe must stay selected by exact UUID, not collapse to the first match")
        XCTAssertNotNil(popupMeasurement)

        // Stage against the first recipe using only a never-created synthetic URL.
        // The path is deliberately absent; nothing is written or chmodded.
        session.selectRecipe(first.id)
        let syntheticInput = URL(fileURLWithPath: "/tmp/DroppySavedSelectorTests-never-created-\(UUID().uuidString).png")
        session.stageFiles([syntheticInput], for: first)
        let stagedBefore = try XCTUnwrap(session.stagedBatch)
        XCTAssertEqual(stagedBefore.approvedRecipe.id, first.id)

        session.selectRecipe(second.id)
        XCTAssertEqual(session.stagedBatch, stagedBefore,
                       "selecting another saved recipe must not replace the already staged job")
        guard case .selectionChanged(let selected) = session.stagedDrift else {
            return XCTFail("expected explicit selection drift after switching recipes, got \(String(describing: session.stagedDrift))")
        }
        XCTAssertEqual(selected.id, second.id)
        XCTAssertEqual(session.stagedBatch?.approvedRecipe.id, first.id)
        XCTAssertEqual(session.selectedRecipe?.shortSummary, "≤1800 px · JPEG · -web")

        // Switching via the popup menu between identical names must resolve by exact UUID
        // and update the selected preset's summary without replacing the staged batch.
        popup.menu?.performActionForItem(at: 0)
        try await settle(hosting, in: window)
        XCTAssertEqual(store.selectedRecipe?.id, first.id)
        XCTAssertEqual(session.selectedRecipe?.shortSummary, "≤900 px · PNG · -web")
        XCTAssertEqual(session.stagedBatch, stagedBefore)
    }

    func testRenameFlowValidationEnterToSaveCancelAndCallbacks() async throws {
        L10n.applyOverride("en")
        let defaults = TestDefaults.make().defaults
        seedEmptyRecipeEnvelope(in: defaults)
        let store = DropRecipeStore(defaults: defaults)
        let first = store.create(name: "Shared Name", maxEdge: 1280, outputFormat: .png, suffix: "-one")
        let second = store.create(name: "Shared Name", maxEdge: 2048, outputFormat: .heic, suffix: "-two")
        let session = DropRecipeSession(store: store, revealOutputs: { _ in })
        session.selectRecipe(second.id)

        // Stage a synthetic batch on `first` so rename/new/delete/cancel never replace it.
        let syntheticInput = URL(fileURLWithPath: "/tmp/DroppySavedSelectorRenameTest-\(UUID().uuidString).png")
        session.stageFiles([syntheticInput], for: first)
        let stagedBefore = try XCTUnwrap(session.stagedBatch)

        let (window, hosting) = hostSelector(store: store, session: session, width: 770, height: 260)
        try await settle(hosting, in: window)

        // 1. Click Rename -> inline text field appears prefilled with selected recipe's name.
        let renameProxy = try XCTUnwrap(selectorProxy(titled: "Rename", in: hosting, state: "long"))
        clickView(renameProxy, in: window, hosting: hosting)
        try await settle(hosting, in: window)

        let field = try XCTUnwrap(findTextField(placeholder: L10n.s("Recipe name"), in: hosting))
        XCTAssertEqual(field.stringValue, "Shared Name")

        // 2. Whitespace-only input disables Save and refuses both Save-click and Enter-to-save.
        setTextFieldValue("   \t  ", on: field)
        try await settle(hosting, in: window)
        if let saveProxy = selectorProxy(titled: L10n.s("Save"), in: hosting, state: "rename") {
            clickView(saveProxy, in: window, hosting: hosting)
            try await settle(hosting, in: window)
        }
        submitTextField(field)
        try await settle(hosting, in: window)
        XCTAssertNotNil(findTextField(placeholder: L10n.s("Recipe name"), in: hosting),
                        "whitespace Save/Enter must keep rename open rather than committing empty")
        XCTAssertEqual(store.recipes.first(where: { $0.id == second.id })?.name, "Shared Name")

        // 3. Valid trimmed name enables Save and Enter-to-save renames ONLY the exact selected UUID.
        setTextFieldValue("  Print Masters  ", on: field)
        try await settle(hosting, in: window)
        submitTextField(field)
        try await settle(hosting, in: window)

        XCTAssertNil(findTextField(placeholder: L10n.s("Recipe name"), in: hosting),
                     "Enter-to-save must close the rename row")
        XCTAssertEqual(store.recipes.first(where: { $0.id == second.id })?.name, "Print Masters")
        XCTAssertEqual(store.recipes.first(where: { $0.id == first.id })?.name, "Shared Name",
                       "duplicate-named sibling must remain unchanged")
        XCTAssertEqual(session.stagedBatch, stagedBefore)

        // 4. Open Rename again, edit draft, click Cancel -> discards draft cleanly.
        let renameProxyAgain = try XCTUnwrap(selectorProxy(titled: "Rename", in: hosting, state: "long"))
        clickView(renameProxyAgain, in: window, hosting: hosting)
        try await settle(hosting, in: window)
        let fieldAgain = try XCTUnwrap(findTextField(placeholder: L10n.s("Recipe name"), in: hosting))
        setTextFieldValue("Discarded Draft", on: fieldAgain)
        try await settle(hosting, in: window)
        let cancelProxy = try XCTUnwrap(selectorProxy(titled: "Cancel", in: hosting, state: "rename"))
        clickView(cancelProxy, in: window, hosting: hosting)
        try await settle(hosting, in: window)
        XCTAssertNil(findTextField(placeholder: L10n.s("Recipe name"), in: hosting))
        XCTAssertEqual(store.recipes.first(where: { $0.id == second.id })?.name, "Print Masters")

        // 5. Open Rename again and click Save button with a new valid name.
        let renameProxyThird = try XCTUnwrap(selectorProxy(titled: "Rename", in: hosting, state: "long"))
        clickView(renameProxyThird, in: window, hosting: hosting)
        try await settle(hosting, in: window)
        let fieldThird = try XCTUnwrap(findTextField(placeholder: L10n.s("Recipe name"), in: hosting))
        setTextFieldValue("Catalog Final", on: fieldThird)
        try await settle(hosting, in: window)
        let saveProxyThird = try XCTUnwrap(selectorProxy(titled: "Save", in: hosting, state: "rename"))
        clickView(saveProxyThird, in: window, hosting: hosting)
        try await settle(hosting, in: window)
        XCTAssertNil(findTextField(placeholder: L10n.s("Recipe name"), in: hosting))
        XCTAssertEqual(store.recipes.first(where: { $0.id == second.id })?.name, "Catalog Final")
        XCTAssertEqual(store.recipes.first(where: { $0.id == first.id })?.name, "Shared Name")

        // 6. New and Delete callbacks preserve expected store transitions without touching stagedBatch.
        let newProxy = try XCTUnwrap(selectorProxy(titled: "New", in: hosting, state: "long"))
        clickView(newProxy, in: window, hosting: hosting)
        try await settle(hosting, in: window)
        XCTAssertEqual(store.recipes.count, 3)
        let createdID = try XCTUnwrap(store.selectedID)
        XCTAssertNotEqual(createdID, first.id)
        XCTAssertNotEqual(createdID, second.id)

        let deleteButton = try XCTUnwrap(findSelectorDeleteButton(in: hosting))
        deleteButton.performClick(nil)
        try await settle(hosting, in: window)
        XCTAssertEqual(store.recipes.count, 2)
        XCTAssertFalse(store.recipes.contains(where: { $0.id == createdID }))
        XCTAssertEqual(session.stagedBatch, stagedBefore)
    }
}
