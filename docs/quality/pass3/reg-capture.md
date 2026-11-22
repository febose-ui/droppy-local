# Pass 3 regression — capture, droplets, transform, basket (`reg-capture`)

Baseline: main `656ecc2` (pass-2 release / PR #42, 729 tests, 1 skipped, 0
failures in debug and release). Worktree `pass3/reg-capture`. Method: fresh-eyes
review of every pass-2 seam in this area against its implementation and tests,
plus two new regression tests. No app was launched, no real pointer/keyboard
input was driven, and no transform fixture touched a user file.

## Findings

### 1. FIXED — Retina capture annotations land at half scale in the markup editor

- **Severity:** high (silent wrong output on every 2× display).
- **Evidence:** `Services/Capture/CaptureCoordinator.swift:98-101` builds the
  editor's image as `NSImage(cgImage: image, size: pointSize)`, where the
  `CGImage` from `captureArea`/`captureWindow` is at `backingScaleFactor`
  (2× pixels) but `pointSize` is the display-local **point** rect. The editor
  authors strokes in `baseImage.size` space (`Views/Capture/MarkupEditorView.swift:75-95`),
  while `MarkupRenderer.rendered` draws in CGImage **pixel** space
  (`Services/Capture/MarkupCanvas.swift:177-196`). On a Retina display a stroke
  the owner drew at point (100, 100) was painted at pixel (100, 100) — half the
  intended position, with a region half the intended size — and the saved PNG
  kept that displacement. The screenshot-HUD path is unaffected because its
  file-backed `NSImage` has `size == pixels`; only the new capture → editor
  path regressed.
- **Fix:** added pure `MarkupCanvasLayout.pixelStrokes(_:from:to:)` and applied
  it in `MarkupEditorView.reRender()`. Coordinates and bounds scale by the
  point→pixel ratio; 1× images pass through unchanged. Renderer stroke
  constants stay in pixel space, matching the existing HUD path.
- **Regression tests:** `CaptureStudioTests.testRetinaStrokesScaleFromPointSpaceIntoPixelSpace`
  (coords/bounds/1× no-op) and `testRetinaHighlightLandsAtDoubleScaleInTheRenderedImage`
  (samples the rendered pixel: the scaled band reaches it, the unscaled one does not).

### 2. FIXED — pt-PT missing on the tray tile's pin/preview help and accessibility strings

- **Severity:** medium (user-facing help/VoiceOver on the Basket and Clips file
  tiles stays English in pt-PT).
- **Evidence:** `Views/Shelf/TrayFileTile.swift:47-48,107-108` passed raw
  literals to `.help`, `.accessibilityLabel`, `setAccessibilityLabel` and
  `setAccessibilityHelp`. The i18n literal scanner only matches a direct
  `.help("…")` / `.accessibilityLabel("…")` call; a ternary or an interpolation
  slips past it, so these strings were never added to the catalog while every
  neighbouring row was translated.
- **Fix:** routed all seven through `L10n.s` / `L10n.f` and added their en +
  pt-PT entries to `Resources/Localizable.xcstrings` (catalog 1492 → 1499 keys).
- **Regression test:** `LocalizationTests.testTrayTileAccessibilityStringsAreLocalized`
  (keys present and pt-PT formatting resolves with `%@` / `%lld`).

### 3. OPEN — store toggle label can go stale after an out-of-band setting change

- **Severity:** low (cosmetic; no effect on behaviour or stored data).
- **Evidence:** `Views/Settings/DropletStorePane.swift:277-287` seeds
  `DropletRow.toggledOn` from `UserDefaults` in `init` and only mutates it from
  the row's own button. Turning a permission-free droplet off in Settings ›
  Droplets leaves the store row showing "Remove" until the pane is rebuilt.
  The service and the stored key stay correct. Left unchanged: making `@State`
  mirror external defaults writes would need a broad observer across every
  store row, which is outside a regression-fix diff.
- **Follow-up:** observe `UserDefaults.didChangeNotification` per row (or drive
  `isInstalled` from `SettingsModel`) in a dedicated polish change.

### 4. OPEN (owner-only) — interactive overlay not live-verified

- **Severity:** informational. The marquee/window picker and recording Start
  are exercised by pure geometry/order tests (`CaptureStudioTests`), but the
  actual screen-spanning panel and permission dialog need the owner's Mac and
  real input. No agent drove a pointer or keyboard. The pass-2 parity doc
  records the same limitation.

## Checked, clean

- **Capture entry points:** all four sites (Capture Studio ×2, Screenshot HUD
  menu ×2) call `CaptureCoordinator.captureAreaInteractive` /
  `captureWindowInteractive`; Text Capture uses `captureRegionImage`. The
  coordinator requests permission before the pick and reaches `captureArea` /
  `captureWindow` on image outcomes (`CaptureCoordinator.swift:31-81`).
- **Retina capture geometry:** `captureArea` validates the rect in
  display-local points against `display.frame.size` and sizes output with
  `pixelSize(forPoints:scale:)` using the matched `NSScreen.backingScaleFactor`;
  `captureWindow` uses the best scale of the screens the frame touches
  (`CaptureService.swift:334-405`). Tests cover the point→pixel math.
- **Recording permission order:** `RecordingStartPlan` is access → resolve →
  begin; tests prove the catalogue is empty at resolve time and a denial never
  touches resolution (`ScreenRecorder.swift:71-109`, `CaptureStudioTests`).
- **Transform unique destinations:** every writer (archive, image, GIF, PDF,
  metadata, background removal, media, `FileConverter`) checks `fileExists`
  and numbers a fresh path; `unzip` uses `-n`; split pages and cutouts are all
  uniquely named. No clobber path found.
- **Progress threading:** every `TransformRunner` branch forwards the handler;
  `AVAssetExportSession.exportReportingProgress` reports only on completion,
  and `ProgressGate.flush()` drains queued main-actor hops before `.done`/`.failed`.
- **Droplet toggles:** store names in `DropletCatalog` all resolve through
  `DropletRegistry.capabilities`, `DropletsParityB.registryContribution` or
  `DropletDetail`; `serviceKey(for:)` accepts both a settings key and a store
  name; permission-free rows toggle their own `settings.droplet.*` key and
  notify their service. No availability/key mismatch found.
- **Translation gate:** `DropletRegistry` uses
  `majorVersion >= 15` for both the store row and the summary; `TranslateService`
  shows the honest "Coming later" label below macOS 15 and only emits text a
  real `TranslationSession` produced on 15+.
- **Basket persistence:** per-slot keys `basket.slotN.v1` + `.clearAfterDrop`,
  copy generation and orphan sweep, and `clearAfterDelivery` requiring
  copy/move (a cancelled `.none` keeps files) all read as intended
  (`ShelfTrayStore.swift`).
- **ShakeDetector lifecycle:** one 60 Hz drag timer guarded by `dragTimer == nil`,
  monitors added/removed symmetrically in `applySettings`, `tuckWorkItem`
  cancelled on dismiss (`BasketWindow.swift:199-372`). No leak found.
- **pt-PT on panes:** Capture Studio, Markup editor, Basket and Droplet Store
  literals resolve through `L10n`; no catalog key has mismatched en/pt-PT
  format specifiers (checked all 1492 keys before the fix).

## Verification

`swift test` and `swift test -c release` in this worktree both ran
**732 tests, 1 skipped, 0 failures** (baseline 729 + 3 new regression tests).
The filtered `CaptureStudioTests|LocalizationTests` run is green in 36 tests.
No app was launched; no pointer/keyboard input or permission prompt was driven.
