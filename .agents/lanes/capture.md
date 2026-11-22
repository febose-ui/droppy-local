# Lane C — Capture studio + Text Capture marquee (pass 2)

Branch: `pass2/capture` (from 8148536). No build/test was run — the lead serializes builds.

## What this fixed

The audit found `captureArea`/`captureWindow` implemented with zero call sites, a recording Start button that resolved a display id from an empty catalogue before permission could ever load it, and a Text Capture droplet that read the whole display with a "Coming later" marquee label.

## Files changed

| File | Change |
| --- | --- |
| `Sources/DroppyApp/Services/Capture/CaptureService.swift` | `CaptureWindowSource` gained `frame`/`isOnScreen`/`windowLayer`/`ownerPID` (populated in `loadSources`). New pure helpers: `CaptureGeometry.quartzRect`/`quartzPoint` (AppKit→Quartz top-left global space), `pixelSize` (backing-scale output pixels), `WindowPickerFilter` (`pickable`/`topmost`/`next`). `captureArea` now excludes our own windows from the filter, validates the rect in display-local **points** (`display.frame.size` — `width/height` are native pixels), sets `sourceRect`, and outputs at `backingScaleFactor` (old code wrote half-resolution images on Retina). `captureWindow` sizes output by the best backing scale the window frame touches. `setStatus` added; `CaptureMessages`/`capabilityNote` wrapped in `L10n`. |
| `Sources/DroppyApp/Services/Capture/ScreenRecorder.swift` | New `RecordingStartPlan` (injectable `requestAccess` → `resolveDisplay` → `begin` seam; `.live` binds `CaptureService`). `start(preferredDisplayID:range:)` now resolves the display **after** access is granted and the catalogue is loaded — the old ordering resolved first and could never begin. `init(startPlan:)` test seam. All failure strings localized. `start(windowID:)` unchanged apart from the same permission gate. |
| `Sources/DroppyApp/Services/Capture/CaptureOverlayController.swift` (new) | The interactive overlay. One borderless transparent `NSPanel` per screen (level above screenSaver, `.canJoinAllSpaces/.stationary/.fullScreenAuxiliary`, flipped `NSView`). Region mode: drag a marquee — release confirms, click (under a 4pt threshold) selects the whole screen; esc/⌃C cancels; ↩ confirms an in-flight drag or the whole screen under the pointer. Window mode: hover hit-tests `SCWindow` frames in Quartz space, click confirms, arrows/Tab cycle front-to-back, ↩ confirms, esc/⌃C cancels. Key handling via a local `.keyDown` monitor (consume decision is synchronous, action hops via `onMain`); deactivation cancels. `MarqueeSelection.confirmed`/`dimmingRects` are the pure seam. |
| `Sources/DroppyApp/Services/Capture/CaptureCoordinator.swift` (new) | Single entry point: permission → overlay → `captureArea`/`captureWindow` → markup editor (`captureAreaInteractive`, `captureWindowInteractive`), plus image-returning variants (`captureRegionImage`, `captureWindowImage`) for OCR. Cancel/failure are distinct honest outcomes on `CaptureService.statusMessage`. |
| `Sources/DroppyApp/Services/Capture/MarkupCanvas.swift` | Tool `label`/`help` strings localized. |
| `Sources/DroppyApp/Views/Capture/CaptureStudioView.swift` | New "Still capture" section with Capture area / Capture window buttons reaching the coordinator. Start button now passes `preferredDisplayID` into `recorder.start` (resolution moved inside the gate). Display picker shows after the catalogue loads, with an honest note before then. All strings localized. |
| `Sources/DroppyApp/Views/Capture/MarkupEditorView.swift` | All strings localized; new Copy button (`AppRuntime.clipboard`); `rendered` is produced on appear so Save works on a fresh capture with zero annotations (previously `rendered` stayed nil and Save passed `baseImage` — already correct, now consistent); window title localized. |
| `Sources/DroppyApp/Views/ScreenshotHUDView.swift` | New camera "New capture" menu: Capture area… / Capture window… / Open Capture Studio. All strings localized. |
| `Sources/DroppyApp/Services/Droplets/TextCaptureDroplet.swift` | `requestScreenAccessAndCapture` routes through the coordinator's marquee when capture access already passes preflight (permission prompt still comes from the explicit "Allow and capture"); Vision OCR runs on the cropped `CGImage`. `.failed` keeps the `CGDisplayCreateImage` whole-display fallback. PDF stays page-1-only and now says so (`pageNote`). All status strings localized. |
| `Tests/DroppyAppTests/CaptureStudioTests.swift` | New pure/injected tests (below). No existing tests changed. |
| `.agents/i18n/lane-capture.json` | 82 keys with pt-PT values, glossary-conformant; notes list intentional non-localized stems. |

## Tests added (names)

- `testQuartzConversionFlipsSecondaryScreensIntoTopLeftSpace`
- `testPixelSizeAppliesBackingScaleAndFloorsAtOne`
- `testMarqueeDragConfirmsClippedRectAndClickConfirmsWholeScreen`
- `testDimmingRectsCoverEverythingButTheSelection`
- `testPickerDropsOwnWindowsOddLayersAndSlivers`
- `testPickerTopmostKeepsFrontToBackOrderAndCycles`
- `testStartResolvesDisplayOnlyAfterAccessIsGranted` — injects a catalogue that only fills when `requestAccess` runs; expects `["access", "resolve", "begin 7"]`.
- `testStartDeniedNeverTouchesResolution` — denied access never resolves or begins.
- `testStartFailsHonestlyWhenNoDisplaySurvives` — granted-but-empty catalogue → `.failed`, never begins.

## Open risks / not verified here

- **The interactive overlay cannot be driven headlessly** — marquee drag, window hit-testing, esc/⌃C/↩ and arrow cycling need a live check by the lead (drag on a Retina display, a secondary display at negative coordinates, cancel paths, arrow cycling past the ends).
- `SCScreenshotManager.captureImage` is always available at the macOS 14 floor, so no one-frame `SCStream` fallback exists; if it ever fails, the flow reports `.failed` honestly.
- `CaptureDisplay.localizedName` is never populated (pre-existing); the studio picker shows "Display <id>" — honest, could be improved by joining `NSScreen` names on the main actor after content loads.
- `start(windowID:)` still has no call site — window *recording* is not surfaced; window *still capture* is.
- `Views/Droplets/TextCaptureView.swift` (out of scope) still carries the old "Coming later … whole display" footer — the marquee is now real; its owning lane should update the copy.
- Recording `SCStreamConfiguration.width/height` keeps the pre-existing pixel semantics (native resolution), deliberately unchanged.
- pt-PT values are recorded in `.agents/i18n/lane-capture.json`; `Localizable.xcstrings` itself belongs to the lead's extraction pass, so untranslated keys fall back to the English key at runtime — by design.
