# Lane: droplets (Area 10, pass 2)

Branch `pass2/droplets`, based on 8148536. Scope: `Services/Droplets/` (minus
TextCapture.swift), `Views/Droplets/`, `IslandCompactPill.swift`, droplet test
files, `.agents/i18n/lane-droplets.json`.

## Files

Modified:
- `Services/Droplets/ActionRingDroplet.swift` — `start/stop/settingsChanged` now
  arm/disarm `ActionRingTrigger`; `settingsChanged` hides the ring when the
  droplet is switched off.
- `Services/Droplets/BatteriesDroplet.swift` — injectable `UserDefaults`;
  `start()` calls `stop()` then returns unless `isEnabledHere`, so no 20s poll
  and no power-source read while disabled; `hasScheduledTimer` test seam.
- `Services/Droplets/BreatherDroplet.swift` — status strings localized.
- `Services/Droplets/CalculatorDroplet.swift` — `CalculatorError` descriptions
  localized (incl. `L10n.f("Can't use “%@”", ch)`).
- `Services/Droplets/CameraMirrorDroplet.swift` — status strings localized.
- `Services/Droplets/CleanerDroplet.swift` — new `.trash` allow-list root
  (exactly `.Trash` under home, rule ordered before the dot-file refusal);
  `collect(homePath:)` adds a Trash row (nil → legacy 3-row result, keeps the
  old tests valid); `scan` passes `AppRuntime.home`; `confirmDelete` empties
  Trash child-by-child via `emptyTrash(at:limit:)` (50k bound, locked/in-use
  counted as kept, `.Trash` itself never deleted); messages localized.
- `Services/Droplets/DropletRegistry.swift` — `registerAllIfNeeded` installs
  `DropletSurfaceWiring`; all service lookups route through `serviceKey(for:)`
  so both a settings key and a store name resolve (`ParityDropletsPane` passes
  `row.storeName` to `settingsChanged` — previously a silent miss);
  capability copy localized; Translate row still honestly gated by OS version.
- `Services/Droplets/EmojiPickerDroplet.swift` — skin-tone labels localized.
- `Services/Droplets/ObsidianDroplet.swift` — strings localized; new
  `messageIsSuccess` flag replaces the view's `hasPrefix("Vault")` tint check
  (broke under translation).
- `Services/Droplets/TeleprompterDroplet.swift` — strings localized.
- `Services/Droplets/TimerDroplet.swift` — `TimerPhase.label` localized.
- `Services/Droplets/TranslateDroplet.swift` — real gated path:
  `#if canImport(Translation)` import; `@available(macOS 15, *)
  translate(with: TranslationSession)` checks `LanguageAvailability().status`,
  calls `session.translate(text)`, publishes `response.targetText`; unsupported
  pair and failure are honest status lines. Pre-15 keeps the "Coming later"
  label and never claims output. `translator` closure stays as the test seam.
- `Services/Droplets/VoiceTranscribeDroplet.swift` — `start/stop/
  settingsChanged` re-arm `VoiceTranscribeTrigger`; labels localized.
- `Services/Droplets/WeatherService.swift` — condition/location strings
  localized.
- `Services/Droplets/WindowSnapDroplet.swift` — `start/settingsChanged`
  refresh `WindowSnapTrigger`, `stop` disarms; `SnapRegion.label` and status
  localized; `handleDrag` kept as the documented monitor entry point.
- `Views/IslandCompactPill.swift` — `@ObservedObject TimerPillMirror`; timer
  countdown wing: left wing shows when running (outranks music, behind
  approval/live/agents), right wing shows it when agents lead left; tap
  pauses/resumes via `TimerDropletService.shared.toggle()`; a11y + help via
  `L10n.f`.
- `Views/Droplets/ActionRingView.swift` — subtitle names the hold chord;
  action titles through `L10n.s`.
- `Views/Droplets/CameraMirrorView.swift` — `CameraMirrorLayout.mirrorTransform`
  (scaleX −1) applied to the `AVCaptureVideoPreviewLayer` in make+update;
  strings localized.
- `Views/Droplets/TranslateDropletView.swift` — macOS-15 path wraps the fields
  in `.translationTask(configuration)`; the button asks for a session
  (`Configuration(source:target:)`, `invalidate()` on repeat) instead of
  calling the no-output path.
- `Views/Droplets/{Timer,Breather,Calculator,Weather,EmojiPicker,Batteries,
  Cleaner,Obsidian,Teleprompter,TextCapture}View.swift` — i18n wraps.

New:
- `Services/Droplets/DropletHotKeyCenter.swift` — Carbon registrar on
  signature "DRPD" (HotKeyCenter's "DRPY" would cross-fire), press AND release
  callbacks, token unregister; handler hops to main via `onMain` like
  `HotKeyCenter`.
- `Services/Droplets/WindowSnapTrigger.swift` — ⌃⌥← left, ⌃⌥→ right,
  ⌃⌥↩ maximize; pure `regionChords`/`maximizeChord` table; registers only when
  enabled + `DropletTriggerGate.registrationAllowed`.
- `Services/Droplets/ActionRingTrigger.swift` — hold ⌃⌥R opens the ring under
  the pointer, release commits the hovered item (`ActionRingOverlay.finish`).
- `Services/Droplets/VoiceTranscribeTrigger.swift` — push-to-talk ⌃⌥T
  (press starts, release stops).
- `Services/Droplets/DropletSurfaceWiring.swift` — `TimerPillMirror`
  (published pill state), `attach(timer:mirror:)` as the `onTick` consumer,
  `onPhaseComplete`/`onReminder` → `LiveActivityCenter.post` ("timerPhase",
  "breather" keys), `onSelect` → `DropletRingAction.perform`, defaults-change
  observer re-arming triggers, `DropletTriggerGate` (no registration under
  XCTest or isolated review).
- `Views/Droplets/ActionRingOverlay.swift` — borderless non-activating panel
  under the pointer; `RingOverlayLayout` (pure frame/point mapping, y-flip),
  release-to-select via `RingGeometry.nearest`.
- `Views/Droplets/VoiceTranscribeView.swift` — record/stop button gated on
  `availability == .onDeviceReady`, transcript surface, honest status line,
  shows the ⌃⌥T chord.
- `Tests/DroppyAppTests/DropletsWiringTests.swift` — see tests below.
- `.agents/i18n/lane-droplets.json` — 226 keys with pt-PT values + notes.

## Work item mapping

1. Timer countdown: `onTick` consumed by `DropletSurfaceWiring.attach` →
   `TimerPillMirror` → `IslandCompactPill` wing; `onPhaseComplete` posts a
   Live Activity.
2. Window Snap: `snap`/`maximize` get production callers via
   `WindowSnapTrigger` (⌃⌥←/→/↩); `handleDrag` resolves edge→region and is the
   entry for any future monitor — edge-drag is NOT globally wired (can't see
   other apps' drags without entitlements) and the UI stays honest about it.
3. Voice Transcribe: `VoiceTranscribeView` + ⌃⌥T push-to-talk trigger reach
   `toggleRecording`/`startRecording`; Speech is asked only by the explicit
   `requestPermission` on enable (strings already in Info.plist).
4. Action Ring: `ActionRingTrigger` (hold ⌃⌥R) + `ActionRingOverlay` panel;
   `onSelect` → `DropletRingAction.perform` — notes/schedule/clips open real
   island pages via `.droppyOpenPage`, "copy" re-copies the newest clip,
   unknown ids announce "Nothing runs for X yet" (no dead tap).
5. Quick Translate: real `#available(macOS 15, *)` path above; below 15 the
   label stays honest and `outputText` is cleared — never reports ready.
6. Camera mirror: `scaleX: −1` transform, factored as `CameraMirrorLayout`.
7. Breather: `onReminder` → `LiveActivityCenter.post("breather", …)`.
8. Cleaner: Trash measured (bounded `directorySize`, symlink refusal) and the
   confirm→`confirmDelete` path empties it child-by-child under the allow-list.
9. Batteries: `start()` gated on `isEnabledHere`.
10. Store rows: specs below (catalog files untouched per instructions).

## Test names

New `Tests/DroppyAppTests/DropletsWiringTests.swift`:
`testTimerTickFeedsThePillMirror`, `testTimerDisabledDropletNeverRunsTheMirror`,
`testDropletTriggerGateRefusesRegistrationInTests`,
`testWindowSnapChordsCoverLeftRightAndMaximize`,
`testHoldAndTalkChordsAreDistinctAndModified`,
`testRingActionMappingOpensRealPagesOrCopies`,
`testRingSelectionRoutesThroughOnSelect`,
`testRingOverlayIndexMatchesTheDrawnLayout`,
`testRingOverlayPointConversionFlipsScreenY`,
`testCameraMirrorTransformIsAHorizontalFlip`,
`testTrashIsTheOnlyExtraAllowedRoot`,
`testTrashRowIsMeasuredAndEmptiedWithinBounds`,
`testEmptyTrashKeepsLockedOrUnreadableItems`,
`testBatteriesStartSchedulesNothingWhileDisabled`,
`testBatteriesStartArmsOnlyWhenEnabled`,
`testSurfaceCopyIsHonestAndLocalized`,
`testRegistryResolvesStoreNamesAndSettingsKeys`.

Existing suites untouched and still valid: `DropletsParityATests`,
`DropletsParityBTests` (`collect` defaults `homePath` to nil → 3 targets),
`DropletFeatureTests`, `TimerInputTests`.

## Store-row specs (for the lead; catalog NOT edited)

| id | name (storeName) | one-liner | settings key |
|----|------------------|-----------|--------------|
| `timer` | Timer | A Pomodoro countdown with focus and break phases. | `settings.droplet.timer` |
| `calculator` | Calculator | A safe calculator that never evaluates arbitrary code. | `settings.droplet.calculator` |
| `translate` | Translate | macOS 15+: "On-device translation between common languages."; below: "Coming later — on-device Translation needs macOS 15." (gate `availability` on `TranslateDroplet.supportsOnDeviceTranslation` / `DropletCapability.isAvailableOnThisMac`). | `settings.droplet.translate` |
| `cleaner` | Cleaner | See the size of this app's own caches, protected copies and the Trash, then remove only what you confirm. No system files or other apps' data are touched. | `settings.droplet.cleaner` |

`storeName` must match `DropletRegistry.capabilities`/`DropletsParityB` exactly
so `serviceKey(for:)` and `capability(for:)` resolve the row.

## Open risks / lead follow-ups

- `Views/Settings/ParityDropletsPane.swift` (settings lane, untouched) maps the
  `voiceTranscribe` row to a text stub — needs `return AnyView(VoiceTranscribeView(service: VoiceTranscribeService.shared))`
  style routing so the new view is reachable from the store pane.
- Window Snap relies on AX trust at call time; the hot-key path needs no
  permission to register but `snap` no-ops until trusted — status line says so.
  No global edge-drag monitor was added (not honest without entitlements).
- `LiveActivityCenter.post` keys `timerPhase` and `breather` are new; no
  `settings.live.*` rows were added (settings lane). `enabled` defaults on for
  unknown keys, so both post by default — add rows if users should toggle them.
- `ActionRingOverlay` polls the pointer at 20 Hz via `TimelineView` only while
  the panel is mounted; `LazyContentPanel` keeps the view tree unmounted
  otherwise.
- `DropletSurfaceWiring.install()` runs inside `registerAllIfNeeded` — the
  first registry touch wires the pill/Live Activity/ring handlers. If the lead
  wants the countdown live without any pane open, call
  `DropletRegistry.shared.startAll()` at launch (it already does).
- Translate: `.translationTask` presents the system's translation UI/download
  flow; `LanguageAvailability` refusal is surfaced as a status line, and
  `outputText` only ever carries `response.targetText`.
- Voice Transcribe needs both Speech and Microphone grants at first record;
  `NSSpeechRecognitionUsageDescription` + `NSMicrophoneUsageDescription` are
  already in `Resources/Info.plist`.
- Not compile-verified in this lane (lead serializes builds): new files are
  picked up by SwiftPM target discovery; Swift 6 review points addressed —
  `DropletHotKeyCenter` reads `bindings` on the main actor via `fire`, all
  assigned `on*` closures hop with `onMain`, `DropletRingAction.perform` is
  `@MainActor`, non-`@Sendable` trailing closures in triggers inherit the
  enclosing `@MainActor` context.
