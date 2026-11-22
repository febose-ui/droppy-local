# Lane: transform-live (Pass 2, Area 3 File Transform)

Branch: `pass2/transform-live` · Base: `8148536` (parity/finish-2026-11-21)
Goal: prove every transform produces real output on real fixtures, add run progress,
wrap the scope's strings in L10n, and carry forward the still-valid PR 37 fixes.

## Files touched

**Services/Transform/**
- `TransformKind.swift` — all titles/details/error descriptions → `L10n.s`; section names stay
  catalog keys resolved by the sheet (`L10n.s(section)`).
- `TransformRunner.swift` — NEW `TransformProgress` (`.started`/`.of(_,_:)`/`.finished`,
  `fraction: Double?`) + `TransformProgressHandler`; `run(_:on:options:progress:)` forwards a
  progress callback to every service.
- `ArchiveService.swift` — PR37: `sourcesByParent(_:)` groups sources per parent folder and
  runs each tool with `currentDirectoryURL` + bare `./`-prefixed names so archives store
  relative paths, never absolute ones; same-named files in different folders fall back to a
  shared ancestor (`./one/a.png`, `./two/a.png`); TAR now uses `-C`. `run(executable:)` gained
  `currentDirectory:`; stderr is drained before `waitUntilExit` (pipe-block fix). Progress:
  zip reports per-source fractions, tar/unzip/untar/extract report start+finish.
  `comingLaterLabel` is now a computed `L10n.s` string.
- `ImageTransform.swift` — PR37: `uprightImage(from:)` applies EXIF orientation via
  `CGImageSourceCreateThumbnailAtIndex` + `kCGImageSourceCreateThumbnailWithTransform`;
  resize/rotate load through it and take `progress:`; `ResizeMode.title` localized; notes via
  `L10n.f`.
- `MediaCompress.swift` — image compression loads via `uprightImage` (orientation bug carried
  through compression before); image+video paths report progress; localized preset labels;
  video note now `"~%.1f Mbps"` (was integer Mbps, could print `~0`).
- `VideoTransform.swift` — progress via `ExportProgress`; localized trim note.
- `ExportProgress.swift` — NEW: polls `AVAssetExportSession.progress` on a utility task while
  `export()` is awaited; sends `.finished` only on `.completed`.
- `GifMaker.swift` — PR37: frames decode with `CreateThumbnailWithTransform` (oriented frames);
  per-frame progress; localized note.
- `PdfTransform.swift` — PR37: page ranges clamp to `[1, pageCount]` before iterating
  ("1-999999999" no longer loops a billion times); combine/split/compress report progress;
  localized notes. **New fix found by the live test design:** compressed pages now keep the
  original point size (`PDFPage(image: NSImage(size: bounds.size))`) — before, the 2× render
  size became the mediaBox, so compressed PDFs doubled their page dimensions.
- `MetadataStripper.swift` — progress + localized notes (`"No metadata found"` / `"Removed %@"`).
- `BackgroundRemover.swift` — `unsupportedLabel` localized, progress, localized cutout note.
  Unchanged: honest `notAvailable` on < macOS 14 and `exportFailed` when Vision finds nothing
  maskable.

**Views/Transform/**
- `TransformRun.swift` — NEW `@MainActor ObservableObject`: `phase` (idle/running/done/failed),
  `progress`, `progressHistory`, `options`, `start(_:folder:) -> Task`, `reset()`. This is the
  exact run path `TransformSheet` invokes, so a headless test drives the same code the button
  does, including the `LiveActivityCenter` announce on success.
- `TransformSheet.swift` — rewritten around `run`: determinate `ProgressView` when a fraction
  exists (spinner otherwise), result/failure phases with "Try again"/"Done", all literals
  localized incl. `L10n.f("Run %@", kind.title)`.
- `TransformWindowController.swift` — `panel.title` localized.

**Other scope files**
- `Services/FileActions.swift` — `QuickAction.title` + all announce/detail strings localized
  (convert count uses `Converted 1 file`/`Converted %lld files` instead of `file(s)` hack).
- `Views/Basket/QuickActionsBar.swift` — menu labels/help localized (`Change to %@`, `Remove`,
  `Add a tile`).

**Tests**
- `Tests/DroppyAppTests/FileTransformTests.swift` — PR37 test changes incorporated: zip args now
  `(destination, names)`, `sourcesByParent` grouping + same-name collision coverage, TAR `-C`
  args, real `testZipAndTarStoreBareNamesNotTheSourceFolderPath` round trip,
  `testImageTransformsApplyTheOrientationTag` (compress of an EXIF-6 JPEG yields portrait),
  `testHugePageRangeIsClampedToThePageCount`.
- `Tests/DroppyAppTests/TransformLiveRunTests.swift` — NEW, 18 tests, all on real fixtures in
  `FileManager.temporaryDirectory` with cleanup.

## Live-run tests (all assert on produced files)

| Test | Asserts |
| --- | --- |
| `testZipThenUnzipRoundTripProducesRealFiles` | zip >0 B; unzip yields `one.txt`/`two.txt`/`sub/three.txt` byte-exact; source untouched |
| `testTarThenUntarRoundTripProducesRealFiles` | tar >0 B; untar yields both files |
| `testZippingSameNamedFilesFromTwoFoldersKeepsBoth` | both `same.txt` survive under `folderA/`/`folderB/` |
| `testUnzipTwiceNeverOverwritesTheFirstExtraction` | `Archive` + `Archive 2` both exist |
| `testExtract7zRARRunsOrReportsTheMissingToolHonestly` | tool absent here → `notAvailable("Coming later — install a 7z/RAR tool")`, and `unavailableReason` agrees with the run path |
| `testCompressImageProducesASmallerJPEGUnderTarget` | 900×600 noise PNG (≈1.6 MB) → JPEG ≤ 400 000 B, still 900 px wide |
| `testCompressImageFallsBackToLowestQualityWhenTargetIsImpossible` | 1-byte target → lowest quality, real file, honest `JPEG quality 10%` note |
| `testResizeImageProducesExactPixelDimensions` | fit → 100×50, fill → 100×100, exact → 100×100; three unique outputs |
| `testRotateImageSwapsDimensionsAndReallyTurnsPixels` | 40×20 → 20×40 and the red/blue halves swap to a vertical split |
| `testOrientedJPEGResizesInDisplayedDirection` | EXIF-6 JPEG 40×20 stored → resize fit 20² → 10×20 (not the sideways 20×10) |
| `testTrimVideoProducesAssetOfExpectedDuration` | AVAssetWriter h264 2.0 s fixture → 0.5–1.5 s trim → ~1.0 s ±0.25, video track present |
| `testCompressVideoProducesPlayableOutput` | 1.5 s fixture → playable mp4, duration ~1.5 s ±0.35 |
| `testMakeGIFProducesARealAnimatedGIF` | 3× 640×400 PNGs → `com.compuserve.gif`, 3 frames, each 480×300, delay 0.1 s |
| `testCombinePDFProducesRealPageCount` | 2-page + 3-page → 5 pages |
| `testSplitPDFProducesOneFilePerSelectedPage` | `"1-2"` of a 4-page doc → `doc-page1.pdf`/`doc-page2.pdf`, 1 page each |
| `testCompressPDFProducesASmallerRealPDF` | 2 heavy pages (~1600×1200 noise/page) → smaller valid PDF, page size preserved (new fix) |
| `testStripImageRemovesEXIFAndGPSAndKeepsPixels` | EXIF+GPS+TIFF in → none of the five metadata keys out; 100×80 px intact |
| `testStripPDFRemovesDocumentInfo` | Title/Author removed from output; original keeps them |
| `testSplitPDFRejectsAnInvalidRangeHonestly` | `"abc, 99"` → `invalidRange`, no file produced |
| `testRemoveBackgroundProducesCutoutOrHonestFailure` | masked PNG 200×150 with corner alpha <64, OR a `TransformError` (no maskable subject / unavailable) — never a faked pass |
| `testSheetRunFiresProgressAndLandsRealOutputs` | `TransformRun` (the sheet's own call): events non-empty, fractions sorted, last == 1.0, output exists, originals byte-identical, `reset()` → idle |
| `testSheetRunSurfacesAnHonestFailure` | missing input → `.failed(nonEmpty)`; `reset()` → idle |
| `testRunsNeverOverwriteEarlierOutputs` | two compress runs → `photo.jpg` + `photo 2.jpg`, first untouched |

## Expected live-run numbers (asserted in the tests; measured values pending the lead's run)

- Image compress: fixture ≈ 900×600 noise PNG ≈ 1.6–1.9 MB → output ≤ 400 KB target, JPEG q≤0.9.
- Video trim: 2.0 s fixture → ~1.0 s output (±0.25 s for key-frame alignment).
- GIF: 480×300×3 → typically 60–120 KB, loop count 0, delay 10 cs/frame.
- PDF compress: ~2 heavy pages (JPEG-reencoded) → expect several-MB → <1 MB, page size 400×300 pt preserved.
- Zip progress for a 3-file run in one folder: `[0, 1]` — zip runs one process per source
  *folder group*, so same-folder files report at group granularity (honest fractions).

## Progress path

`TransformRunner.run(kind,on:options,progress:)` → service reports `.started`/`.of(n,total)`/
`.finished` → `TransformRun.start` hops each event to the main actor (`onMain`) →
`progress`/`progressHistory` → sheet shows a linear bar when `fraction != nil`, a spinner
otherwise. Video ops poll `AVAssetExportSession.progress` every 80 ms.

## PR 37 incorporation

`gh pr diff 37` (OPEN, head `devin/1795274867-transform-launcher-fixes`) — transform files all
still valid on this base and incorporated: archive path storage (grouped `-C`/`./` names +
same-name ancestor fallback + stderr drain), EXIF orientation decode (compress/resize/rotate/
GIF), PDF huge-range clamp, and its four `FileTransformTests` updates. Not incorporated (out
of lane scope, noted for the lead): Pulse hotkey unregister-before-guard, launcher number
formatting, launcher metadata observer storage.

## Localization

`.agents/i18n/lane-transform.json` — 95 keys, scope `transform`, every `L10n.s`/`L10n.f` literal
in the scope files + the five section keys resolved dynamically; proper nouns/units flagged.
Sheet angle options stay `Text("\($0)°")` (glyph only, allow-listed).

## Open risks / for the lead

- **Not compiled here** (builds are serialized): `swift test` must run on the lead's lock;
  `TransformLiveRunTests` is the first real exercise of several code paths.
- Vision's `VNGenerateForegroundInstanceMaskRequest` on a synthetic circle-subject fixture may
  return no maskable subject — the test accepts the honest `TransformError` in that case; if
  it succeeds it also verifies a transparent corner. Either outcome is a real result.
- `ExportProgress` polls `session.progress` from a detached task — the documented pattern for
  this API; if the lead sees a strict-concurrency diagnostic, the `ExportSessionBox` box is the
  place to adjust.
- `TransformRun` serializes progress hops through a `ProgressGate` (each event its own
  `@MainActor` task, `flush()` before `.done`/`.failed`) — a plain `onMain` hop could let the
  completion land before the last queued event, which a test asserting on `progressHistory`
  would catch intermittently.
- `/usr/bin/zip` writes `Archive.zip` next to the first source when sources span folders —
  extraction destinations are still fresh folders; same-named inputs archive under a shared
  ancestor (asserted).
- Sheet's `folder` argument overrides `options.folder` entirely — intended (custom folder vs
  same-as-source), but `start()` ignores `options.folder` when `folder` is nil.
