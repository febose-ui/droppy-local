# Relay 8C Swift file review

Counts cover native macOS sources and tests. The table includes every file over 450 lines before or after extraction, plus smaller destinations. A dash means the path was absent at that point.

| File | Before | After |
|---|---:|---:|
| `Sources/DroppyApp/Views/Transform/DropRecipesView.swift` | 4920 | — |
| `Sources/DroppyApp/Views/Transform/DropRecipesWindowController.swift` | 3429 | 123 |
| `Sources/DroppyApp/Views/IslandUsageView.swift` | 1710 | 1710 |
| `Sources/DroppyApp/Services/CLIProxyService.swift` | 1633 | 255 |
| `Sources/DroppyApp/Views/Basket/BasketWindow.swift` | 1427 | 569 |
| `Sources/DroppyApp/Views/Settings/SettingsUsagePane.swift` | 1304 | 1304 |
| `Sources/DroppyApp/Views/IslandNotesView.swift` | 1291 | 840 |
| `Sources/DroppyApp/Views/IslandAgentsView.swift` | 1239 | 642 |
| `Sources/DroppyApp/Views/IslandClipboardView.swift` | 1111 | 1041 |
| `Sources/DroppyApp/Services/AgentMonitor.swift` | 942 | 145 |
| `Sources/DroppyApp/Views/IslandCalendarView.swift` | 938 | — |
| `Sources/DroppyApp/Services/UsageReport.swift` | 869 | 281 |
| `Sources/DroppyApp/Views/Settings/SettingsComponents.swift` | 849 | 171 |
| `Sources/DroppyApp/Design/DroppyDesign.swift` | 762 | 404 |
| `Sources/DroppyApp/Views/Settings/SettingsLockAndShortcutsPanes.swift` | 745 | — |
| `Sources/DroppyApp/Views/IslandFilesView.swift` | 589 | 589 |
| `Sources/DroppyApp/Views/IslandHomeworkView.swift` | 551 | 551 |
| `Sources/DroppyApp/Services/CalendarService.swift` | 548 | 548 |
| `Sources/DroppyApp/Views/IslandCompactPill.swift` | 547 | 547 |
| `Sources/DroppyApp/Views/CommandCenter/CommandCenterTiles.swift` | 543 | 543 |
| `Sources/DroppyApp/Views/AgentSessionSheet.swift` | 529 | 529 |
| `Sources/DroppyApp/Windows/FloatingPlayerPanel.swift` | 516 | 516 |
| `Sources/DroppyApp/Views/Shelf/ShelfPanel.swift` | 515 | 515 |
| `Sources/DroppyApp/Views/Transform/TransformSheet.swift` | 514 | 514 |
| `Sources/DroppyApp/Views/Shelf/ShelfMusicPage.swift` | 495 | 495 |
| `Sources/DroppyApp/Views/Transform/DropRecipeReceiptView.swift` | 493 | 493 |
| `Sources/DroppyApp/Views/CommandCenter/CommandCenterBoard.swift` | 483 | 483 |
| `Sources/DroppyApp/Views/Droplets/DropletChrome.swift` | 483 | 483 |
| `Sources/DroppyApp/Views/NoteEditorCard.swift` | 466 | 466 |
| `Sources/DroppyApp/Views/Basket/QuickActionsBar.swift` | 456 | 456 |
| `Sources/DroppyApp/Design/DroppyControls.swift` | — | 151 |
| `Sources/DroppyApp/Design/DroppyDesign+Utilities.swift` | — | 38 |
| `Sources/DroppyApp/Design/DroppyPlayerBits.swift` | — | 118 |
| `Sources/DroppyApp/Design/DroppyStates.swift` | — | 59 |
| `Sources/DroppyApp/Services/AgentActivityReader.swift` | — | 797 |
| `Sources/DroppyApp/Services/CLIProxyClient.swift` | — | 1020 |
| `Sources/DroppyApp/Services/CLIProxyStore.swift` | — | 360 |
| `Sources/DroppyApp/Services/CalendarService+Island.swift` | — | 51 |
| `Sources/DroppyApp/Services/UsageReader.swift` | — | 589 |
| `Sources/DroppyApp/Views/AgentApprovalRow.swift` | — | 336 |
| `Sources/DroppyApp/Views/AgentListRow.swift` | — | 263 |
| `Sources/DroppyApp/Views/Basket/BasketReview.swift` | — | 32 |
| `Sources/DroppyApp/Views/Basket/BasketView.swift` | — | 832 |
| `Sources/DroppyApp/Views/ClipArtwork.swift` | — | 72 |
| `Sources/DroppyApp/Views/IslandDayList.swift` | — | 889 |
| `Sources/DroppyApp/Views/NoteRow.swift` | — | 453 |
| `Sources/DroppyApp/Views/Settings/SettingsLockScreenPane.swift` | — | 96 |
| `Sources/DroppyApp/Views/Settings/SettingsRows.swift` | — | 282 |
| `Sources/DroppyApp/Views/Settings/SettingsSelectionRows.swift` | — | 402 |
| `Sources/DroppyApp/Views/Settings/SettingsShortcutsPane.swift` | — | 652 |
| `Sources/DroppyApp/Views/Transform/DropRecipePreviewCard.swift` | — | 600 |
| `Sources/DroppyApp/Views/Transform/DropRecipeRecentSearchView.swift` | — | 1283 |
| `Sources/DroppyApp/Views/Transform/DropRecipeRelaunchProbe.swift` | — | 2267 |
| `Sources/DroppyApp/Views/Transform/DropRecipeReportList.swift` | — | 124 |
| `Sources/DroppyApp/Views/Transform/DropRecipeSession.swift` | — | 1606 |
| `Sources/DroppyApp/Views/Transform/DropRecipeStatusCards.swift` | — | 280 |
| `Sources/DroppyApp/Views/Transform/DropRecipeSummaryCard.swift` | — | 402 |
| `Sources/DroppyApp/Views/Transform/DropRecipeWorkflowUI.swift` | — | 175 |
| `Sources/DroppyApp/Views/Transform/DropRecipesQuickView.swift` | — | 1045 |
| `Sources/DroppyApp/Views/Transform/DropRecipesSection.swift` | — | 471 |
| `Tests/DroppyAppTests/CLIProxyServiceTests.swift` | 1205 | 1205 |
| `Tests/DroppyAppTests/Relay5AccessibilityAndKeyboardTests.swift` | 833 | 833 |
| `Tests/DroppyAppTests/DropRecipeSurfaceTests.swift` | 729 | 729 |
| `Tests/DroppyAppTests/NotesTests.swift` | 709 | 709 |
| `Tests/DroppyAppTests/DropRecipeReceiptTests+JobReceipts.swift` | 707 | 707 |
| `Tests/DroppyAppTests/TransformLiveRunTests.swift` | 692 | 692 |
| `Tests/DroppyAppTests/TrayRelinkHarnessTests.swift` | 687 | 687 |
| `Tests/DroppyAppTests/BasketFeatureTests+ReviewWorkflows.swift` | 664 | 664 |
| `Tests/DroppyAppTests/LauncherTests.swift` | 664 | 664 |
| `Tests/DroppyAppTests/DropRecipeDraftTests.swift` | 660 | 660 |
| `Tests/DroppyAppTests/ClipAvailabilityTests+HostedRowsAndIcons.swift` | 657 | 657 |
| `Tests/DroppyAppTests/DropRecipeHistoryTests.swift` | 639 | 639 |
| `Tests/DroppyAppTests/CommandCenterTests.swift` | 628 | 628 |
| `Tests/DroppyAppTests/TrayMoveRecoveryTests.swift` | 624 | 624 |
| `Tests/DroppyAppTests/DropRecipeFileTrayWorkflowTests.swift` | 608 | 608 |
| `Tests/DroppyAppTests/RegressionTests.swift` | 600 | 600 |
| `Tests/DroppyAppTests/ClipLocateOriginalTests.swift` | 584 | 584 |
| `Tests/DroppyAppTests/DropRecipeSavedSelectorTests.swift` | 574 | 574 |
| `Tests/DroppyAppTests/BasketFeatureTests+RetentionAndRelink.swift` | 565 | 565 |
| `Tests/DroppyAppTests/DropRecipeReceiptTests+ReceiptCore.swift` | 550 | 550 |
| `Tests/DroppyAppTests/DropRecipeReceiptTests+RemovalAndScopes.swift` | 532 | 532 |
| `Tests/DroppyAppTests/DropRecipeRecentSearchTests+EvidenceAndDrag.swift` | 532 | 532 |
| `Tests/DroppyAppTests/DropRecipeTests.swift` | 515 | 515 |
| `Tests/DroppyAppTests/Pass4Tests.swift` | 487 | 487 |
| `Tests/DroppyAppTests/DropRecipeRecentSearchTests+BasketDelivery.swift` | 481 | 481 |
| `Tests/DroppyAppTests/ClipAvailabilityTests+AvailabilityCore.swift` | 474 | 474 |
| `Tests/DroppyAppTests/ScreenshotMonitorTests.swift` | 471 | 471 |
| `Tests/DroppyAppTests/DropRecipeRecentSearchTests+ReviewWorkflows.swift` | 452 | 452 |

## Scope of the extractions

- The Drop Recipes session now owns the staged batch and lifecycle. Cards, search, reports, Settings editor, quick view and the isolated relaunch verification driver each have their own files. The driver still contains the multi-stage end-to-end fixture. Its shared local variables and cleanup belong to one run.
- The proxy model, transport and observable store are separate. Usage transcript reading is separate from the report. Agent monitoring is separate from reading, list rows and approval controls. The Basket window, view and review fixture are separate.
- Notes rows, day queries, clip artwork, Settings rows and shortcuts, shared player bits, controls and empty states now live alongside their callers. Source guards follow the moved declarations.
- The inventory is a review threshold. Large single views with shared private state, especially the redesigned Usage views, stayed intact. The same applies to the single-purpose services and XCTest suites with shared setup. No test cases were moved or removed. CLIProxyServiceTests is unchanged.
