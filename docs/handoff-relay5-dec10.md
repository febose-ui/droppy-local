# Relay 5 handoff — 2026-12-10

Branch `relay5/droppy-dec10`. Local commits only, nothing pushed. Continues from `relay4/droppy-dec09` (`d7506675d`).

## Area A — Performance

- **R5-1: Clips card grid reuse (`ClipRowRender`), `ClipKind.isLink` fast-path, and single-source `ClipArtwork` thumbnail loading.**
  - **What changed:**
    - Added `showTitles` to `ClipRowFingerprint` in `Sources/DroppyApp/Views/ClipRowRender.swift` and wrapped `clipCard` (`Sources/DroppyApp/Views/IslandClipboardView+Cards.swift`) in `ClipRowRender(fingerprint:)` (`Equatable`), matching `clipRow` so inserting a clip or flashing `copiedID` no longer rebuilds unchanged visible cards in the `"New clipboard"` grid.
    - Gated `nearbyAvailable` in both `clipCard` and `clipRow` on file/image clips with non-missing status so text-only Clips views never query `ClipNearbyCapability.isAvailable`.
    - Added an ASCII `'h'`/`'H'` prefix fast-path and conditional trim to `ClipKind.of` / `ClipKind.isLink` (`Sources/DroppyApp/Views/ClipKind.swift`) to avoid `URL(string:)` parsing on ordinary text clips.
    - Added `ImageDownsampler.imageAndPixelSize(atPath:maxPixels:)` (`Sources/DroppyApp/Design/ImageDownsampler.swift`) and `ClipArtwork.loadSync(path:)` (`Sources/DroppyApp/Views/IslandClipboardView.swift`) so `ClipThumbnailStore.load(path:)` (`Sources/DroppyApp/Views/ClipThumbnails.swift`) reads original dimensions and decodes the display thumbnail from a single `CGImageSource` inside a single utility task instead of opening the file twice across nested detached tasks.
  - **Before / After measurements:**
    - `ClipboardRowReuseTests.testClipCardGridInsertAndClipKindThroughput` (500-card hosted grid, 20 inserts + 5×5,000 `ClipKind.of` passes):
      - Before: `insert20_ms=163.72`, `clipkind_5x5k_ms=18.38`, existing cards rebuilt on every insert (no `ClipRowRender` guard).
      - After: `insert20_ms=100.24` (-38.8%), `clipkind_5x5k_ms=8.61` (-53.2%), `rebuilt_existing=0` (every inserted card builds once, 0 existing cards rebuilt).
  - **Verification:** `swift test --filter "ClipboardRowReuseTests|ClipboardImageMemoryTests|ClipsAuditTests|ClipAvailabilityTests"` — 21/21 passed in 3.954s; `LocalisationAndLoggingEnforcementTests` (3/3) and `ReduceMotionEnforcementTests` (1/1) passed.
