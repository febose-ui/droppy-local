# Pass 3 regression — island + pill (2026-11-22)

Lane `pass3/reg-island`, branched from main `656ecc2` (pass-2 release, PR #42).
Fresh-eyes hunt for pass-2 merge breakage in the notch island, closed pill,
pager, Command Center menu popup and Live Activity surfaces.

Method: line-by-line review of `Views/Island*.swift`, `Views/NotchHUDView.swift`,
`Views/Shelf/**`, `Views/Live/**`, `Views/CommandCenter/**`, `Windows/NotchPanel*.swift`,
`Windows/IslandState.swift`, plus the first-parent diff of the pass-2 merge
(`4e531e8^1..4e531e8`) to isolate what the five merged lanes actually changed.
Verification is test- and source-based only; no real pointer/keyboard was driven
and no app was quit, per the lane rules.

Baseline: 729 tests, 1 skipped, 0 failures (debug and release) at `656ecc2`.

## Findings

| # | Severity | File:line | Verdict |
| --- | --- | --- | --- |
| F1 | P2 | `Views/CommandCenter/CommandCenterModel.swift:158`, `Views/CommandCenter/CommandCenterTiles.swift:319` | FIXED |
| F2 | P3 | `Services/Live/LiveActivityQueue.swift:15` (`ActivityAction`), `Views/Live/LiveActivityRail.swift:94` | FIXED |
| F3 | P3 | `Windows/NotchPanel+Pointer.swift:90` | OPEN |

### F1 — P2 — Command Center "Timers" tile still claimed no timer service (FIXED)

**Evidence.** Before the fix the tile model declared

```swift
case .timers:
    .init(status: .comingLater, label: "Coming later · no timer service in this build", isInteractive: false)
```

and `TimersCommandTile` drew nothing but the text `L10n.s("No timer service in this build")`
with no control. The pass-2 merge added a real, registered focus/break timer:
`DropletRegistry.swift:169` installs `TimerDropletService.shared`
(`Services/Droplets/TimerDroplet.swift`), pass 2 wired `TimerPillMirror` so its
live countdown already shows on the closed pill, and the pass-2 verification
doc records the droplet as resolved. The Command Center lane and the Droplets
lane were merged without reconciling this tile, so a reachable tile in the
menu popup's Tools page showed stale, provably false copy and offered no
control. The old test `testUnsupportedTilesAreLabelledNotSwitched` asserted the
`.comingLater` status, cementing the breakage.

**Fix.** `CommandTileID.timers.capability` is now `.live` / `isInteractive: true`
with an honest label, and `TimersCommandTile` observes `TimerDropletService.shared`
to show its real countdown and phase with a working start/pause button (the same
`toggle()` the pill uses). All user-facing text goes through `L10n.s`.

**Regression tests.** `CommandCenterTests.testUnsupportedTilesAreLabelledNotSwitched`
now lists `.timers` among the live, actionable tiles; new
`CommandCenterTests.testTimersTileReflectsTheRealDropletService` references the
real `TimerDropletService` and asserts the tile no longer says "coming later" or
"no timer service". Tests use a throwaway `TestDefaults` domain, so no real
preference is read and no real timer is started.

### F2 — P3 — Live Activity action buttons on the pill ignored pt-PT (FIXED)

**Evidence.** `LiveActivityActionButton.label` in `Views/Live/LiveActivityRail.swift`
returned the raw literals `"Eject"`, `"Settings"` and `"Stop"`. This button is
rendered on the closed pill by `LiveActivityDetail` (`IslandCompactPill.swift:446`),
and the same file's own eject button uses `L10n.s("Eject")` — an internal
inconsistency. All three keys exist in `Localizable.xcstrings` with pt-PT values
(`Ejetar`, `Definições`, `Parar`). The string-catalog scanner in
`LocalizationTests` only matches literals passed directly to `Text`/`.help`, so
a value returned from a computed `String` property escaped the pass-2 extraction
wave. Under a Portuguese locale the pill still showed English on those controls.

**Fix.** Added `ActivityAction.localizedLabel` (`Services/Live/LiveActivityQueue.swift`)
routing all three through `L10n.s`, and made the button use it.

**Regression test.** `LiveActivitiesTests.testLiveActivityActionLabelsFollowTheActiveLanguage`
asserts English fallback and that each label follows an applied `pt-PT` override
and differs from the English key. The override is cleared in `defer`.

### F3 — P3 — Vacated-area pointer test still uses `NSRect.contains` (OPEN)

**Evidence.** `NotchPanel+Pointer.swift:90`:

```swift
let inVacatedArea = (guardFrame?.contains(mouse) ?? false)
    && Self.vacatedAreaHolds(lastInteraction: island.lastInteraction, now: Date())
```

`AGENTS.md` explicitly says "Use `pointerHolds`, never `frame.contains`, for
pointer tests": `NSRect.contains` excludes the top edge, where a pointer pushed
against the top of the screen sits exactly. If a card shrinks on a tab switch
and the pointer ends up in the vacated strip on that boundary, the island can
collapse. The primary `Self.pointerHolds(mouse, frame: self.frame)` check on the
next line mitigates most cases, so the practical impact is small.

**Why OPEN.** Reproducing it requires driving the real pointer to an exact screen
edge, which this lane is forbidden from doing; a pure unit test cannot exercise
`NSEvent.mouseLocation` at that boundary. Recommended fix: use
`Self.pointerHolds(mouse, frame: guardFrame!)` for the vacated-area check too
(the static helper is inclusive on every edge with a configurable margin).
Not changed here because it is pre-existing code, not pass-2 merge breakage,
and cannot be proven under the lane's verification rules.

## Checked, clean

- **L10n format-specifier parity.** Audited all 1492 catalog entries: English
  and pt-PT values carry the same set of `%@`/`%lld`/`%d` specifiers in every
  entry (0 mismatches). Every `L10n.f` call in the pill/menu/Command Center
  passes a matching number and kind of `CVarArg`; no `String(format:)` crash or
  garbled Portuguese text from the merged extraction.
- **`%%` literal percent.** `L10n.f("Charging · %lld%%", …)` and its pt-PT value
  both keep `%%`, so the pill renders `85%`, not a stray format token.
- **Pill force unwraps.** `IslandCompactPill` uses `approval!.id` / `activity!.id`
  only inside ternaries guarded by the same optional's `!= nil` check in one
  synchronous body evaluation; no first-launch/empty-prefs trap.
- **Pill width fallback vs content priority.** `DroppyStore.compactExtraWidth`
  covers approval, live activity, agents, playback and charging consistently
  with the pill's wing priority; the Timer droplet has no dedicated fallback
  constant but its measured wing feeds `IslandState.compactWing`, which retargets
  the geometry on the next frame via `NotchPanel.wingObserver`.
- **Timer mirror freshness.** `TimerDropletService` fires `onTick` on start,
  pause, reset, phase change, adjust and every tick, so `TimerPillMirror.isRunning`
  cannot go stale after pause/reset.
- **Command Center Launcher tile is not dead.** It posts
  `.droppyCommandCenterLaunch`, observed in `AppDelegate.swift:128`; the tile's
  "request" badge is honest.
- **Command Center corruption paths.** `CommandCenterConfiguration.load` decodes
  with `try?` and falls back to `.default`, then `validated()` caps/repairs a
  saved board; empty and corrupt domains are covered by
  `testEmptyDomainLoadsDefaultBoard` / `testValidationRepairsCorruptedBoards`.
- **`.id(l10n.revision)` on view bodies does not reset `@State`.** In both
  `NotchHUDView` and `MenuBarPopupView` the modifier is applied to the view's
  *body subtree*, not to the owning view, so the selected tab and other `@State`
  survive a language switch; only the subtree re-renders. Verified by reading
  the modifier placement in both files.
- **Window level.** `NotchPanel` sets `level = statusBar + 1` *after*
  `isFloatingPanel = false`, so the island still sits above the menu bar.
- **Pager order and one-height invariant.** `NotchHUDView.Tab` declaration order
  remains the pager order, and every kept page uses `ShelfMetrics.pageHeight`
  (existing test `testEveryPageSharesOneHeightAndOnlyKeptPagesRemain`).
- **Dead code noted, not a defect.** `AgentPillOrbs` (`IslandCompactPill.swift:419`)
  has no call sites; `WorkingAgentIcons` superseded it. Harmless.
- **Catalog integrity** (`LocalizationTests`): 1492 keys, 0 missing/empty pt-PT,
  locale id `pt-PT` (no generic `pt`/`pt-BR`), interpolation placeholders preserved.
