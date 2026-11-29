# Smoothness measurements — 2026-11-27

Branch: `smooth/base-2026-11-27`, based on `qol/08-real-app-packaging` (`cfdda10`). Worktree: `/Users/ops/droppy/.worktrees/qol-20261127`.

## Method notes

`xctrace record --template 'Animation Hitches'` was attempted three times against `DROPPY_ISLAND_REVIEW=1 .build/release/DroppyApp`. The target ran and finished, but xctrace never completed saving a usable trace (`Document Missing Template Error` after extended waits). Do not keep retrying it unchanged. The useful baseline so far is the app's own island-review frame log.

Baseline review command:

```sh
DROPPY_ISLAND_REVIEW=1 .build/release/DroppyApp
```

## Round 0 baseline observations

| Flow | Current number | Target | Status |
|---|---:|---:|---|
| Launch/compact pill width settle | about 12–15 logged width changes over ~0.36s, width path 347→319→345 in the first captured run | no visible flicker/layout jump | below target |
| First programmatic open | open requested at 1.00s; expanded frame first logged at 1.18s (~180ms) | <150ms | below target |
| Reopen while closing | requested 2.60s; expanded frame logged 2.62s (~20ms) | interruptible/no snap | good in this probe |
| Close/unmount | close at 2.50s; compact frame returned at 5.02s in first probe | no flicker/jump | needs instrumentation; not necessarily a dropped-frame problem |
| Idle CPU/wakeups | not yet measured this run | <1% CPU, no wakeups | unmeasured |
| Animation Hitches export | unusable trace export | numeric hitch ratio | blocked by xctrace save/export failure |

Important evidence logs in `/tmp` may not survive reboot: `/tmp/droppy-round0-island.stdout` was overwritten by a retry and is no longer a valid baseline; `/tmp/droppy-round1-island.stdout` is from an experiment that was reverted.


## Optimisation round 3 — compact pill settling fix

Root cause found: the first pill measurement was not stable truth. Battery
state began as an empty `BatterySnapshot` even though the power-source read is
sub-millisecond, and calendar facts also arrive asynchronously. The pill
therefore measured a temporary half-empty fallback, shrank, then expanded as
real battery/calendar content appeared. Coalescing only the measurement had
hidden the symptom without removing that content-state cascade.

Fixes on `optimise/03-compact-pill-settling`:

- initialise the battery snapshot synchronously (measured at about 0.067ms per
  power-source read on this machine), while keeping injected readers for tests;
- during a 1.5s launch/display-rebuild settling window, allow the measured
  compact wing to grow beyond the first allowance but never shrink below it;
- after that window the pill hugs the real measurement normally.

Verification probe:

```text
before:  width changed repeatedly through launch (roughly 12–15 logged frame
         changes over ~0.36s in the original baseline; the later reproduction
         showed 357→279→345 over ~0.8s)
after:   no compact-width geometry changes before the programmatic open;
         the first captured line stayed at 347x32 until the island opened
```

Permanent evidence copies:

- `backups/qol-evidence-20261127/smoothness/compact-before.log`
- `backups/qol-evidence-20261127/smoothness/compact-battery-only.log`
- `backups/qol-evidence-20261127/smoothness/compact-after-settling.log`

This fixes the launch width oscillation, not first-open latency. First open
remains the next measured target.

## Round 1 experiment, reverted before commit

Experiment: coalescing/snapping `compactWing` geometry updates in `NotchPanel` reduced logged compact geometry lines from 26 to 10 in one probe, but did not fix the root visual pop: other service observers still animated the compact width down to ~273–287pt before the delayed wing measurement snapped it back to 345pt. The change was reverted and must not be committed as-is.

Likely root cause to investigate next: compact width is a feedback loop among service-state observers (`NowPlaying`, `LiveActivityCenter`, `AgentMonitor`, charging) and measured wing width. During launch the fallback `compactExtraWidth` changes as asynchronous service state arrives, while the measured wing width is also changing. Freezing only the wing measurement is insufficient. Investigate holding a single launch-time compact width until both service state and measured wing width have settled, or separating content measurement from service-state fallback sizing so width convergence is monotonic.

## Optimisation round 4 — asynchronous frame display

Stage timing showed the cold open's synchronous `setFrame(..., display: true)`
forced the first expanded SwiftUI layout/display inside `updateGeometry`: about
95ms of the open path in one instrumented run. `display: false` now lets the
ordinary Core Animation commit present the new frame instead of forcing a
synchronous display flush during every frame update. This also affects compact
width animation frames, not just opening.

Probe numbers on this machine (4s after launch, cold first open followed by
warm opens): first committed open improved in one controlled probe from
166.63ms to 84.14ms; warm committed opens stayed about 6–12ms. A later clean
repeat under changing host/startup load measured 176.24ms cold, so cold-open
latency is improved but remains variable and is not yet guaranteed below the
150ms goal. The remaining cold cost is first expanded-view layout; prewarming
is the next candidate and must not merely hide the cost inside launch.

Verification evidence:

- `/tmp/droppy-open-opt3-baseline.open-latency.json`
- `/tmp/droppy-open-displayfalse.open-latency.json`
- `/tmp/droppy-open-opt4-final.open-latency.json`

## Optimisation round 7 — first-open prewarm and lazy droplets

Probe correction first: the open-latency driver documented a 250ms cadence but
actually posted the next toggle as soon as the previous shortcut was
acknowledged. A close trigger could therefore land before the first open's
commit and the nearest-preceding-trigger parser could under-report that cold
committed sample. The driver now waits for the requested cadence. Round 7
numbers below use the corrected driver; earlier committed-open numbers should
be treated as less reliable for the first sample.

Fixes on `optimise/07-startup-warmup`:

- after launch, one island host briefly builds its expanded content invisibly
  (700ms after launch, for 120ms). It is suppressed from height reporting,
  cannot be hit-tested, is cancelled by a real open, and only one panel claims
  the warm-up in a multi-display launch. This warms SwiftUI/font/layout state
  without using the rejected separate offscreen-window experiment;
- optional droplets no longer all instantiate/start during deferred startup.
  The registry starts only droplets whose enable keys are on, while direct
  store/service lookups still resolve lazily by name or settings key. The
  parity-B droplets use the same enabled-only launch gate;
- the probe cadence fix above keeps close/open pairs from corrupting the
  first committed measurement.

Controlled A/B probe on the same release binary, corrected driver, 8 opens per
run, first sample kept:

| Prewarm | first open→committed | later committed opens | committed p95 | Result |
|---|---:|---:|---:|---|
| off (`DROPPY_ISLAND_PREWARM=0`) | **87.07ms** | 5.06–10.10ms | 60.13ms | first open much slower |
| on (default) | **44.82ms** | 8.65–9.60ms | 32.49ms | about **49% faster** first commit |

The smaller round-7 controlled launch also recorded `startup-ready` at
**108.3ms**; a repeat of the exact final binary under ordinary host noise
recorded **173.1ms**, still well below the 500ms target, with first committed
open **42.11ms** and warm committed p50 **8.12ms**. Two ~123ms main-run-loop
turns still occurred inside initial process/launch setup before the island was
interactive in the quieter run; they are cold application/SwiftUI startup work,
not a post-ready deferred-service hitch. No additional stall was logged at the
700ms prewarm point in that run.

Evidence copies:

- `backups/qol-evidence-20261127/smoothness/round7-prewarm-off.open-latency.json`
- `backups/qol-evidence-20261127/smoothness/round7-prewarm-on.open-latency.json`
- `backups/qol-evidence-20261127/smoothness/round7-final.open-latency.json`

Caveats: the probe still excludes Darwin-notification transit and WindowServer
compositing. Only one panel is prewarmed, so a first open on another display
may retain more cold cost; even the warmed-panel first commit is about 45ms
rather than the ~9ms warm-open steady state. Both are comfortably under the
150ms target, but not yet “weightless” in the strictest sense.

## Command Center Liquid Glass scrolling — 2026-11-28

Branch: `feat/glass-command-center`, stacked on PR #77 (`optimise/02-command-center-fit`). Fixture: `DROPPY_COMMAND_CENTER_PERF=1`, release binary, isolated preferences, all eight tiles placed on one grid page, three programmed vertical scroll passes. Host: MacBook Air, macOS 26.6.1, built-in 60 Hz display (not ProMotion). No real pointer or keyboard input was driven.

### Animation Hitches before/after

Before means the PR #77 board plus the same isolated scroll fixture, without the glass overlay. After means the Liquid Glass implementation.

| Metric over the 1.0–7.0 s scroll window | Before | After |
|---|---:|---:|
| Instruments `hitches` rows after 1 s | **1 × 216.7 ms** at 1.016 s | **0** |
| Frame-lifetime p50 | 16.11 ms | **16.12 ms** |
| Frame-lifetime p95 | 33.34 ms | **33.33 ms** |
| Frame-lifetime max | 41.47 ms | **48.52 ms** |
| Surface swaps in window | 332 (55.3/s) | **353 (58.8/s)** |
| Frame-start gap p95 | 33.34 ms | **16.79 ms** |

Per-pass after numbers: down 58.9 swaps/s, up 57.8 swaps/s, down 59.4 swaps/s. Median frame lifetime stayed at one 60 Hz display interval. Some glass frames have two/three-interval lifetimes (p95 33.33 ms, max 48.52 ms), but Instruments did not classify any post-startup frame as a hitch. The 120 fps ProMotion target could not be verified on this 60 Hz MacBook Air; the implementation adds no production timer, polling loop or per-frame state write, so refresh-rate scaling is left to the system compositor.

A SwiftUI-template recording was also attempted. Instruments 16.0 / Xcode 26 completed the trace but reported **“Trace file had no SwiftUI data”**, matching the currently broken SwiftUI instrument on macOS 26.6; no SwiftUI lane numbers are available from this toolchain.

Evidence captures are in `docs/evidence/command-center-glass/`; raw Instruments exports remain outside the repository in `/Users/ops/droppy/backups/glass-evidence-20261128/`. The bitmap captures prove layout/scroll position but do not include WindowServer-composited Liquid Glass; literal composited screenshots or video need Screen Recording permission.

### Glass refinement and integration note

After the first successful measurement, the pinned header/pager controls were refined into one continuous glass canopy covering the full pinned inset, and the pinned controls were sorted before scrolled tiles for accessibility. `feat/glass-command-center-integrated` then merged that refined glass branch into the optimisation stack through PR #86 without force-pushing or discarding either side. Final integrated release validation passed 855 tests in both configurations. A fresh final Animation Hitches recording was attempted twice: xctrace once segfaulted while saving and once failed to produce a complete trace before the host timeout, so the numerical table above remains the nearest successful measurement of the same scrolling architecture immediately before the union refinement. Final mode captures were regenerated from the integrated release binary and are the files in `docs/evidence/command-center-glass/`.


## Brightness watcher push notifications — 2026-11-28

A five-second, 1 ms-interval `sample` of the installed pre-change integrated app (pid 33067) captured ten main-thread stacks inside `LiveActivityCenter.brightnessTick()`; eight of them were synchronously waiting in `DisplayServicesGetBrightness` → CoreBrightness XPC. That was the legacy 4 Hz timer path, so the main thread repeatedly paid a blocking service round trip even while the app was idle.

The watcher now first registers for DisplayServices' brightness-change callback and only uses a 1 Hz tolerance-aware timer when registration is unavailable. On this macOS 26.6.1 host the registration symbols are present, `DisplayServicesCanChangeBrightness(1)` returns true, and a throwaway-process probe returned success (`0`) for register/unregister; its callback fired on registration. The first registration callback establishes the baseline without posting a spurious Live Activity. This removes the previous 4 Hz idle polling path in the normal enabled case while preserving the Live Activities off switch.

Two related synchronous reads were removed as well: availability no longer performs a brightness XPC at launch, and the Command Center Brightness tile no longer calls `BrightnessReader.level()` from its view body. Tiles render from `BrightnessState`, whose cold read is detached from the main thread and whose later values arrive through the event-driven watcher. This matters to scrolling because lazy tile recomposition must never wait on CoreBrightness.

Post-install validation on the optimized app (pid 81965, five seconds at 1 ms intervals after startup settle) found **zero** `brightnessTick` stacks, **zero** `DisplayServicesGetBrightness` stacks, and **zero** fired-run-loop-timer stacks. The process was at 0.0% CPU in the immediate post-sample check. This is an idle-cost removal measurement, not a new scrolling-frame measurement; the scrolling architecture is unchanged from the validated zero-hitch implementation.

## Command Center scroll main-thread reduction — 2026-11-28

A second pass reduced the amount of work that can be scheduled while tiles move under the glass:

- The pinned header and pager rows now have fixed 26 pt frames; together with their explicit 2/4 pt padding and 6 pt row spacing they exactly fill the existing 64 pt scroll inset. The canopy still uses one continuous native glass surface, but the unnecessary `GlassEffectContainer` wrapper around that single effect was removed.
- `ScrollViewReader` is now created only in the opt-in Instruments fixture. Production scrolling no longer carries scroll-anchor bookkeeping that exists only so the fixture can call `scrollTo`.
- Tiles no longer observe whole high-frequency service objects. Playback renders only track/playing/source changes rather than elapsed time, duration, volume, artwork and queue updates; Connectivity renders only connection-type changes rather than every CPU/memory/history sample; Screenshots renders only a new capture; Stay Awake renders only assertion changes. The timer tile still receives the service's 0.25 s remaining-time publisher, but only writes view state when the visible `mm:ss` text actually changes.
- The Sound output tile no longer uses `.borderlessButton` for its complex menu label. On macOS that style flattened the label to one bare control line; the default menu style preserves the normal card and current-device row, restoring consistent tile geometry while scrolling.

Final fixture evidence: the release binary was sampled for six seconds at 1 ms intervals while it performed the same three programmed vertical scroll passes (pid 12781). Of 5,254 main-thread samples, **5,165 (98.31%)** were waiting in `mach_msg`; **49 (0.93%)** were in the display-cycle source that performs normal AppKit/SwiftUI update work. Only one sampled stack touched `LazySubviewPlacements`. No frames named `SystemStatsService`, `NowPlayingService`, `TimerDropletService`, `BrightnessReader` or `DisplayServicesGetBrightness` appeared. The only fired run-loop timer captured was AppKit's overlay-scroller hide timer, not an app-created timer. This is a targeted main-thread profile rather than a new frame-rate measurement; it confirms that the remaining scroll work is normal SwiftUI/layout compositing rather than tile service invalidation or synchronous device reads.

A fresh Animation Hitches recording was attempted once for this final tree. The target completed its scroll passes, but `xctrace` again did not finish saving a usable document before the host timeout and the partial trace exported `Document Missing Template Error`. No new hitch numbers are claimed; the successful zero-hitch table above remains the nearest frame-level measurement of the same scrolling architecture.

**Correction (same evening):** the fixture those samples were taken with did not actually scroll continuously. Probing the bitmap positions showed `scrollTo` inside `withAnimation` completing almost immediately on macOS — the board was still at rest 0.1 s into a nominal 1.4 s pass and already at its final offset 0.3 s in. The 98.31% `mach_msg` figure above therefore describes a mostly idle main thread punctuated by a few jump-scroll frames, not sustained scrolling, and overstates the case. The fixture now steps the backing scroll view's clip origin once per frame (real continuous motion), and the honest re-measurement is in the next section.

Raw evidence is archived in `/Users/ops/droppy/backups/glass-evidence-20261128/round2/`; the repository captures in `docs/evidence/command-center-glass/` were regenerated from this final release binary. The exact tree passed **858 tests, 1 skipped, 0 failures** in both debug and release, with zero compiler warnings in the final release build log.

## Command Center scroll legibility dissolve — 2026-11-28 (evening)

Review of the round-2 captures showed the remaining visual defect: while tiles travel under the pinned glass canopy mid-scroll, their text stayed crisp enough to collide legibly with the pinned labels and pager pills. The system's `.scrollEdgeEffectStyle(.soft, for: .top)` could not fix this verifiably — it is a compositor effect that never renders into direct view bitmaps, does nothing on the macOS 14–25 material fallback, and exposes no strength control — so it was replaced with a deterministic viewport mask:

- `CommandCenterScrollFade` applies a fixed alpha gradient over exactly the 64 pt pinned inset: opacity 0 at the viewport's clipped top edge, no more than 0.10 across almost all of the header and pager rows, ramping to full opacity precisely at the canopy's bottom edge. Tiles dissolve to a faint ghost as they pass under the controls and return to full opacity as they exit, so no legible text ever overlaps the pinned chrome on any supported macOS, while enough shape remains for the translucent surface to refract the motion. At rest the first tile row begins exactly below the fade and is fully opaque.
- The mask is applied only when the chrome is translucent (native glass or material). Solid chrome — Reduce Transparency or the user's glass opt-out — already hides moving tiles behind an opaque canopy, so the compositing pass would be pure cost there.
- Unselected pager pills also gained a `Color.black.opacity(0.4)` backing under translucent chrome (they were fully clear), matching the solid-mode `cardSunken` treatment and keeping pill text legible over the saturated tile accents that pass beneath.
- The mask is fixed to the viewport rather than the content, so it never re-renders as tiles move; the gradient itself is static.

Performance check: the release binary was sampled for six seconds at 1 ms intervals while the fixture performed three genuinely continuous scroll passes (per-frame clip stepping, verified by distinct bitmap positions at 0.2 s intervals). Of 2,623 main-thread samples, **2,500 (95.31%)** were waiting in `mach_msg` and **65 (2.48%)** were inside the display-cycle flush doing the unavoidable per-frame work of scrolling itself — CoreAnimation transaction commit, layout, and SwiftUI display-list rendering. Two to three samples touched `LazySubviewPlacements` (the lazy grid placing rows as they enter, exactly as designed). No frames named `SystemStatsService`, `NowPlayingService`, `TimerDropletService`, `ScreenshotMonitorService`, `BrightnessReader` or `DisplayServicesGetBrightness` appeared, and no app timer fired. In other words: during continuous scrolling the main thread is idle more than 95% of the time, the remaining work is the intrinsic cost of moving pixels rather than service invalidation or synchronous device reads, and the dissolve mask adds no measurable main-thread cost on top. Caveat: alpha-mask compositing is render-server work, so this profile cannot exclude a small GPU compositing cost; no new frame-rate measurement is claimed because `xctrace` remains broken on this host (see above).

The same measurement taken with the earlier jump-scrolling fixture (1,811/1,814 idle) was retired: it measured a mostly idle main thread punctuated by jump frames rather than sustained scrolling.

Evidence captures in `docs/evidence/command-center-glass/` were regenerated from the final release binary and now show the dissolve directly: mid-scroll the pinned labels and pills are legible with only faint ghost shapes behind them, while glass-off and Reduce Transparency show the unchanged opaque canopy. The exact tree passed **861 tests, 1 skipped, 0 failures** in both debug and release.

## Command Center canopy scrolling and menu presentation — 2026-11-29

Two remaining menu-board motion costs were removed:

- The transparent canopy hit shield still stops clicks reaching dissolved tiles parked underneath the pinned chrome, but scrolling now works across the whole canopy rather than only its dead zones. Because the chrome is a sibling overlay rather than a child of the tile scroll view, ordinary responder routing leaves scrolls over its buttons and pager dead. `CommandCenterMenuPanel` therefore recognises the mounted shield's window geometry before normal hit-testing and forwards the original `NSEvent` to the backing `NSScrollView`; clicks still hit controls first, dead-zone clicks remain absorbed, native precision scrolling/momentum/rubber-banding are preserved, and the shield lookup is weakly cached rather than walking the hosting tree for every scroll event. Regression coverage exercises both direct routing geometry and the real `sendEvent` coordinate-conversion path with unposted scroll-event objects.
- Menu popup presentation no longer animates the `NSWindow` frame. The window is final-sized before it appears, while `MenuBarPopupView` performs the same small top-anchored grow/fade inside SwiftUI. Window-frame animation forced the whole menu through layout on every presentation frame; scale/opacity are compositor-style visual changes and do not change layout. Reduce Motion starts fully visible rather than substituting a fade. The floating player's separate frame animation is unchanged.

Validation: focused CommandCenter tests **27/27**; full debug suite **864 tests, 1 skipped, 0 failures**; full release suite **864 tests, 1 skipped, 0 failures**. Isolated release fixtures had already completed all three continuous-scroll passes and regenerated the glass-on rest/mid/end, glass-off and Reduce Transparency captures in `docs/evidence/command-center-glass/`; raw fixture logs and capture copies are in `/Users/ops/droppy/backups/command-center-smoothness-20261129/`. The later full-canopy routing change is interaction-only and does not alter those pixels, so no visual capture delta is expected. No new frame-rate number is claimed: the underlying scrolling path is unchanged, the fixture drives the scroll view directly rather than through the panel event route, and there is no existing automated way to open the real menu without driving input.

## Core Audio removal from main-actor paths — 2026-11-29

A 500-sample release-mode probe on this Mac measured one current-output-device name read at p50 **0.036 ms**, p95 **0.057 ms**, max **73.378 ms**; a 200-sample same-device default-output write measured p50 **0.095 ms**, p95 **0.155 ms**, max **1.711 ms**. These are not average-cost problems: the occasional cold/blocked Core Audio IPC turn is enough to drop several frames, especially during startup, rendering or device-change callbacks.

Before this pass, `LiveActivityCenter` read default devices, names, transport types, volume and microphone-running state synchronously at startup and in audio callbacks; the music Home tooltip evaluated `AudioOutput.currentDeviceName()` from view construction; and several output-switching actions performed `AudioObjectSetPropertyData` on the main actor. The app now reads one detached `LiveAudioSnapshot` with generation coalescing, applies it on the main actor only after the hardware read completes, detaches volume/microphone change reads, loads the tooltip through `AudioOutput.currentDeviceOffMain()`, and routes user output switches through `setDefaultOffMain` or the existing off-main loader. Listener replacement/removal behavior is unchanged.

This is a blocking-call removal measurement, not a new frame-rate or hitch claim. Hardware-dependent device switching still needs owner validation with real outputs/headphones.

## Startup run-loop stalls — 2026-11-29

The two post-install startup turns were reproduced in isolated release launches before this pass: `startupMilliseconds` **237.111 / 175.286 / 193.021 ms**, with busy main-run-loop turns of **265 / 143 / 162 ms**, **203 / 127 ms**, and **221 / 148 ms** respectively. The preserved delayed sample showed the first notch construction inside `NotchPanel.updateGeometry` → `NSAnimationContext.runAnimationGroup` → `animator().setFrame`, plus first-render font work in `DroppyFonts.register` → CoreText WOFF2 conversion/Brotli and `NSFont` descriptor creation. One externally sampled launch also captured the menu path lazily loading `WritingToolsUILibraryCore`; that sample was heavily amplified by dyld/debugger observation (quiet unsampled menu creation was only tens of milliseconds), so it is evidence of a lazy-load mechanism rather than a trustworthy typical duration.

Root fixes:

- The notch panel is now created at its final compact frame with deferred window creation. It no longer starts as a zero-sized realized window and then pays a synchronous first resize before being ordered front. Still frame updates bypass `NSAnimationContext`/`animator()` entirely; the animator path remains only for a real compact-width animation or for cancelling one that is genuinely in flight, preserving the existing open/close morph rule. In the detailed debug phase probe, initial notch geometry fell from **36.09 ms** to **0.43 ms** and total notch-panel construction from **65.96 ms** to **23.39 ms** (`orderFront` moved some realization cost later but total startup still fell substantially).
- The bundled Inter and Inter Tight fonts are uncompressed sfnt/TTF files instead of WOFF2. Font conversion was verified table-for-table with fontTools: identical glyph order, cmap, table set and variation axes for both families. In alternating fresh-process registration probes the two-font totals measured **101.716–145.688 ms** for WOFF2 and **43.013–89.400 ms** for TTF on this host; this is a registration-cost measurement, not a claim that all of it was previously serialized into every launch. Registration is also prewarmed off the main thread while application startup continues.
- English localization no longer parses the 647 KB string catalog to return source keys. English entries are pinned by test to be absent or identical to their keys; non-English catalogs are prewarmed off the main thread.
- Pulse's application scan no longer reads `/Applications` bundle metadata synchronously on the main actor during deferred startup. Before the fix, the deferred `launcher-settings` phase measured **44.34 / 46.59 / 51.09 / 65.27 / 165.14 ms** in five release launches; after moving discovery to a utility task it measured **0.17–0.56 ms** in the final five-launch trace. Discovery results still publish back on the main actor and an already-open non-empty query is rerun.
- Startup phase, notch/panel phase and deferred-startup phase events remain opt-in `ValidationRecorder` diagnostics only; ordinary launches do no validation file IO. The recorder now caches whether the environment configured a log instead of rereading the environment for every event.

Final confirmation on the exact release test binary, three isolated launches with opt-in hang-stack capture enabled only for those child processes: `startupMilliseconds` **36.279 / 29.663 / 34.411 ms**, with **zero** logged busy main-run-loop turns at the 100 ms threshold. The earlier five-launch release trace of the same fix set measured **40.745 / 25.925 / 28.893 / 29.977 / 28.016 ms**, also with zero logged turns. This is a measured startup-turn fix, not a frame-rate claim.

### Real-app follow-up: half-point frame correction, Basket construction and audio listener registration

Installing the first startup build exposed two remaining real-app costs the isolated fixture did not: a half-point compact target (`561.5`) was realized by AppKit as an integral window origin (`561`), so strict `NSEqualRects` chased a 0.5 pt correction and the first corrective `setFrame` synchronously realized/laid out the window; and `LiveActivityCenter.start` registered both Core Audio property listeners on the main actor. Real-mode phase traces measured that first correction at **32.66 / 36.76 / 29.54 ms** and audio listener registration at **46.09 ms**. The frame comparison now treats sub-half-point realization differences as equal while still resizing for real geometry changes, and audio listener registration plus the initial refresh is detached before publishing back through the existing generation-guarded path. A real-mode release trace after the fixes measured `startupMilliseconds` **54.17 ms**, initial notch geometry **0.37 ms**, and the combined Basket/Live Activity deferred phase **63.95 ms** before audio registration was moved; a debug real-mode trace after that move measured startup **53.18 ms**, audio registration **0.013 ms** on the main actor, and the whole Basket/Live Activity phase **1.40 ms**. Basket windows are also created lazily rather than four hidden panels at launch.

Floating-player size changes and Basket presentation/tucking no longer animate `NSWindow` frames. The floating player changes to its final-sized window once while SwiftUI performs the existing content transition; Basket unfolds as a final-sized window with a SwiftUI scale/opacity morph and tucks with a direct frame change. This removes per-frame whole-window layout while preserving the visual morph. Regression coverage asserts that neither implementation uses `animator().setFrame` and that Basket startup creates zero hidden panels.

## Installed-app startup confirmation — 2026-11-29 11:14–11:15

Three graceful-quit/relaunch measurements of the installed `/Applications/Droppy Local.app` at head `99c031a`, each with its own opt-in `DROPPY_VALIDATION_LOG`:

| Run | startup-menu-ready | startup-ready | New busy main-run-loop turn during launch |
|---|---:|---:|---:|
| 1 | 12.147 ms | 58.031 ms | 102 ms |
| 2 | 18.571 ms | 66.270 ms | 118 ms, then 106 ms |
| 3 | 15.365 ms | 55.596 ms | 104 ms |

The `startup-ready` improvement relative to the pre-fix real launches still holds in the installed app, but the real install is not stall-free: every measured launch added at least one 102–118 ms busy main-run-loop turn to `~/Library/Logs/DroppyLocal/hangs.log`. Raw event logs are in `/tmp/droppy-installed-startup-20261129-1112/`; those files are scratch evidence, not repository data. The launch-time stall root is investigated below before any further smoothness claim is made.

## Desktop-folder prompt root cause and opt-in fix — 2026-11-29 11:31

Evidence before the fix: a one-second, 1 ms `sample` of the installed `99c031a` app (pid 2336) showed all 885 samples of a cooperative utility thread inside `ScreenshotMonitorService.startMonitoring()` → `open` → `__open` at `ScreenshotMonitorService.swift:215`. The monitor was constructed as a side effect of the island and tried to watch the macOS screenshot folder, which defaults to Desktop. That eager protected-folder `open` is the path that triggered macOS's “Droppy Local would like to access files in your Desktop folder” prompt; no owner action had invoked screenshot watching.

Root fix: folder watching is now off by default and is not started as a construction side effect. The owner can turn it on explicitly either from the Screenshots Command Center tile or Settings → General → Automation → “Notice new screenshots”. Once that preference is on, later launches may watch the folder because the feature was explicitly invoked. Repeated settings application cannot pile up duplicate permission-gated opens, and an open that finishes after the feature is switched off is closed instead of installing a watcher. Regression coverage: `ScreenshotMonitorTests.testFolderIsNotOpenedUntilWatchingIsExplicitlyEnabled` proves injected folder creation does not call the opener before explicit opt-in and does call it afterward.

Verification before install: focused screenshot tests **3/3**; focused CommandCenter/Localization/SettingsWiring tests **57/57**; full debug suite **878 tests, 1 skipped, 0 failures**; full release suite **878 tests, 1 skipped, 0 failures**; no warnings in either test build or the release bundle build; `git diff --check` clean; `scripts/bundle.sh release` passed; strict signature validation passed on the built bundle.

Post-install evidence at 11:31: `/Applications/Droppy Local.app` binary SHA-256 matched the build (`4fc9b2c536a67638a4e8a1ba02728e1dd144f63a6d90818d882a826489b19955`), strict signature validation passed, the icon and executable agent hook were present, and `/tmp/notchagent.sock` was `srw-------` (0600). A one-second, 1 ms sample of the running fixed app (pid 24051) contained **no** `ScreenshotMonitorService.startMonitoring` or `_fcntl_overlay_open` stack. The pre-existing system prompt was not clicked; it remains the owner's decision. This validation does not prove the prompt disappears by itself, only that the fixed app no longer triggers the eager access path.

The installed-app startup stall remains open separately: the fixed launch without validation logging still added busy main-run-loop turns of **162 ms** and **118 ms** to `hangs.log`. That is not caused by the screenshot folder `open`, which was already off the main thread, and is investigated as its own defect.

## Command Center screenshot tile layout — 2026-11-29 11:57

Before evidence: `/tmp/droppy-cc-captures-20261129/glass.png` showed the new tile's state as truncated `Screenshot w…` beside two 13pt icon-only targets. Root cause: long state copy in a half-width tile plus action buttons with no real hit target. The state is now `Off`/`On`, explanatory copy is concise, and all three icon actions use 28×28pt circular hit areas. Regression: `CommandCenterTests.testScreenshotTileUsesCompactStateHeadline`. After evidence: `/tmp/droppy-cc-after-tilefix-final/glass.png`; the state is fully legible and no longer truncates. Full validation after the fix: debug and release **879 tests, 1 skipped, 0 failures** each; `git diff --check` clean; zero warnings in the release build; bundle and strict signature passed. Installed binary SHA-256 `39ec312cc78e948c08db7a9584669e2e50e941e0a131c18b04dcece31f580b8f` matches the build; `/tmp/notchagent.sock` is `srw-------` (0600). Backup: `/Users/ops/droppy/backups/Droppy-Local-before-tile-hit-targets-20261129-115737.app`.

## Island expansion guard and Homework header — 2026-11-29 12:24

The first real motion exercise in this pass found a critical regression in the installed `99c031a`/`3a3ac03` motion path: `DROPPY_ISLAND_REVIEW=1` never changed the panel away from **348×32** even while `expanded=true` (`/tmp/droppy-island-review.log`). Root cause: the final-sized frame guard was inverted, so `updateGeometry` returned exactly when the target differed and continued only when the frame already matched. Validation logs showing fixed width 348 while targets changed to 499/345 were the same defect. The guard now requires `frameNeedsUpdate` before calling `setFrame`. Regression coverage asserts the non-inverted guard. After evidence: `/tmp/droppy-island-review-after-guard.log` opens and reopens at **460×491** and unmounts back to **345×32**.

Homework visual evidence `/tmp/droppy-ui-snapshots-20261129/notch-homework.png` also showed the header subtitle truncated as `0 DO…` beside the overdue/week/tonight pills. The duplicate overdue/done counts now leave the subtitle whenever the red overdue pill is present; the fixture after capture `/tmp/droppy-ui-after-homework/notch-homework.png` shows an untruncated `10 TO DO` beside the same pills. Regression coverage: `HomeworkScheduleTests.testHeaderSubtitleDropsDuplicatedCountsWhenOverduePillIsShown`.

Startup comparison evidence: a pristine scratch build of `99c031a` still measured **53.756 ms startup-ready** under current machine load, while the current installed build measured **63.377 ms** in one direct launch. This is much smaller than the 113 ms `open`-launched outliers seen while 16 unrelated `chrome-headless-shell` processes were consuming CPU, so those outliers are not treated as a code regression. The startup busy turn still needs root-cause work. `MainRunLoopMonitor` now records opt-in validation `main-run-loop-turn` events with wall-clock begin/end fields so the turn can be correlated with startup and rendering events; ordinary launches still do no validation file IO.

## Startup frame realization coverage — 2026-11-29 12:35

The correlated validation turn showed why startup still crossed 100 ms after the earlier half-point fix: the first geometry update compared the realized window `{{561,924},{348,32}}` with the requested target `{{561.5,924},{347,32}}`, decided the 1 pt width was real, and paid **35.679 ms** inside the corrective `set-frame` phase. A direct AppKit probe (`/tmp/test-window-realization.swift`) confirms a borderless panel requested at x=561.5 width=347 is realized as x=561 width=348 even with deferred creation. `frameNeedsUpdate` now compares integral realized coverage rather than raw requested width, while genuine width changes still update. In the first debug measurement after the fix, initial notch geometry fell from **35.898 ms** to **0.609 ms**, notch-panel init from **65.872 ms** to **26.300 ms**, and `startup-ready` was **55.445 ms**. One 104 ms initial turn remains because startup work plus first rendering still share the first busy run-loop turn; that remaining turn is still open.

## Deferred menu/status-item startup — 2026-11-29 12:46

After the frame-coverage fix, the remaining launch turn was startup plus first rendering in one run-loop turn: a release trace measured `startup-ready` **53.132 ms** and a **104.755 ms** turn, with a 46.7 ms eventless first-render gap after startup. Main-menu construction (**12.118 ms**) and status-item insertion (**12.614 ms**) were useful but not prerequisites for the island's first frame. They now run on a 50 ms deferred startup task; agent-menu callbacks remain wired at launch, and the agent item starts when its host status item exists.

First debug evidence after the change: `startup-ready` **31.493 ms**, no `main-run-loop-turn` event, deferred main-menu **9.145 ms**, deferred status-item **9.155 ms**. First release evidence: run 1 `startup-ready` **37.075 ms**, no busy turn; run 2 under concurrent unrelated chromium-headless load `startup-ready` **48.326 ms**, with intermittent **111.688 ms** and **133.433 ms** turns. The deferral therefore removes a fixed ~25 ms from the critical turn, but does not claim the intermittent first-render/WindowServer stall is fully root-caused or eliminated.

## Core Text font metadata prewarm — 2026-11-29 13:10

The correct startup sample showed the remaining first-render gap dominated by SwiftUI text backing-store drawing into Core Text: `TBaseFont::CopyLanguageProperties` → font-registry/ICU exemplar-set lookups. Registration alone does not warm that glyph-drawing path. A tiny representative `CTLineDraw` now runs in the existing background font-prewarm task. A first broad 32-instance probe removed the metadata stack but cost too much CPU; the final version warms one representative semibold 11 pt instance per bundled family. Post-fix sample evidence has no `CopyLanguageProperties`/`CopyDesignLanguages` first-draw stack. Three direct debug launches after the minimal prewarm measured `startup-ready` **33.847 / 26.237 / 25.174 ms** with **no logged ≥100 ms main-run-loop turn** in any run. These launches occurred while the host had unrelated high load, so they are evidence for the fix but not a promise that every future launch can never stall.

## Core Text font metadata prewarm — 2026-11-29 13:10

The correct startup sample showed the remaining first-render gap dominated by SwiftUI text backing-store drawing into Core Text: `TBaseFont::CopyLanguageProperties` → font-registry/ICU exemplar-set lookups. Registration alone does not warm that glyph-drawing path. A tiny representative `CTLineDraw` now runs in the existing background font-prewarm task. A first broad 32-instance probe removed the metadata stack but cost too much CPU; the final version warms one representative semibold 11 pt instance per bundled family. Post-fix sample evidence has no `CopyLanguageProperties`/`CopyDesignLanguages` first-draw stack. Three direct debug launches after the minimal prewarm measured `startup-ready` **33.847 / 26.237 / 25.174 ms** with **no logged ≥100 ms main-run-loop turn** in any run. These launches occurred while the host had unrelated high load, so they are evidence for the fix but not a promise that every future launch can never stall.

## 2026-11-29 — post-startup compact-width churn and final-sized windows

The intermittent turn reproduced once in five unsampled installed launches at the start of the pass: startup-ready 41.195 ms, then a 134.434 ms main-run-loop turn 0.747 s after startup-ready. Its geometry events showed the compact pill first aimed at width 499 and 0.708 s later corrected to width 345. Sampled launches were much slower (up to 857.332 ms), but the samples themselves forced dyld debugger-notification work through `notifyDebuggerLoad`; those sampled numbers are evidence of measurement cost, not product cost.

Root cause: the compact wing's temporary `agentsWorking` reserve was still sized for the old task-text pill (320 pt total), while the shipped pill shows compact icons plus a count. During the first-layout grace period that stale reserve could beat the real measurement, producing a wide first frame and a corrective contraction. The fallback is now 200 pt, and `CompactWingSettling` uses the launch width as a floor without following later stale fallback growth: measured content may grow only when it is genuinely wider, and after the 1.5 s launch grace the pill hugs the measurement. Regression tests: `testCompactWingUsesLaunchFloorWithoutFollowingStaleFallbackGrowth` and `testPillMakesRoomForAWorkingAgent`.

Final installed validation, five launches: startup-ready 25.725 / 27.613 / 23.560 / 28.572 / 28.722 ms; no main-run-loop turn over the 100 ms threshold in any run. Geometry in run 1 stayed at the initial 347 pt width while the half-populated measurement was 57 pt, did not grow when the stale agent fallback became 100 pt, and settled once to 345 pt after the measured wing reached 83 pt. Evidence: `/tmp/droppy-installed-final5-20261129`.

A second synchronous-display leak remained after the compositor-style window transitions: the floating player and Basket set their final frames with `display: true`, forcing an immediate redraw during resize/tuck. They now use the final-sized frame without forcing display; the SwiftUI scale/opacity transition supplies the visible motion. Regression test: `testFloatingPlayerAndBasketDoNotAnimateWindowFrames`. Final measured review frames: Basket empty/files 264×180, tucked 56×56; floating player fixtures remain mini 300×62, player 320×520, expanded 560×176.

UI evidence for the final build: 52 island/player/menu/settings fixtures in `/tmp/droppy-ui-final-20261129` (including light-appearance Agents fixtures), Command Center rest/midscroll/scrolled captures in `/tmp/droppy-cc-final-20261129`, and 16 Settings route captures in `/tmp/droppy-settings-final-20261129`. Basket review frames were measured rather than photographed because this Mac's terminal lacks Screen Recording permission for `screencapture -l`; no force-quit or permission-prompt interaction was used.

## Command Center output, hit targets and visible screenshot permission — 2026-11-29 continuation

The Files tab was checked against its introducing commit rather than treated as a Pass 1 regression: `7dd2616` deliberately describes it as a focused view over file clips in the bounded Music → Files → Clips swipe journey, not a restoration of the removed shelf tray. `AGENTS.md` and the Pass 3 island regression note now record that current page inventory, and the page-inventory test is named for the current pages rather than the older “only kept pages” list.

Three confirmed UI defects were fixed in this continuation:

- **Sound output truncation.** Before evidence `/tmp/droppy-cc-final-20261129/glass.scrolled.png` showed the half-width output tile as `MacBook Air S…`. The tile was using the full Core Audio device name in a one-line half-width row. It now compacts only generic built-in names (`MacBook Air Speakers` → `MacBook Air`, `External Headphones` → `Headphones`); remote or distinguishing names such as `Kitchen Speakers` and Bluetooth device names remain full, and the output menu still uses the full Core Audio name. Regression: `SettingsTests.testOutputTileCompactsOnlyGenericBuiltInNames`. After evidence `/tmp/droppy-cc-continuation/glass.scrolled.png` shows the untruncated compact label `MacBook Air`.
- **Screenshot-folder permission consequence hidden in Settings.** Before evidence `/tmp/droppy-settings-final-20261129/settings-general.png` showed only the row title `Notice new screenshots`; the permission consequence existed only behind the help control. The row now states visibly: `Watch the screenshot folder; macOS may ask permission.` The key already existed in the localization catalog, including pt-PT, so no catalog edit was needed. Regression: `SettingsWiringTests.testScreenshotWatchingStatesPermissionVisiblyInSettings`. After evidence `/tmp/droppy-settings-continuation/settings-general.png`; the pt-PT layout was also checked in `/tmp/droppy-settings-pt-continuation/settings-general.png` and the subtitle fits without clipping in the fixed-height row.
- **Command Center glyph hit targets.** Before evidence `/tmp/droppy-cc-final-20261129/glass.rest.png` showed the Meetings video control as a bare 11 pt glyph; the timer play/pause control was only its 22 pt glyph. Both now have 28×28 pt hit areas, with a visible circular affordance for Meetings and an expanded circular content shape for the timer. Regression: `CommandCenterTests.testCommandCenterIconButtonsHaveRealHitTargets`. After evidence: `/tmp/droppy-cc-continuation/glass.rest.png` and `/tmp/droppy-cc-continuation/glass.scrolled.png`.

Focused regressions passed before the full run: output compaction, visible Settings copy, the renamed page-inventory test, and Command Center hit targets. Full debug validation: **888 tests, 1 skipped, 0 failures**. Full release validation: **888 tests, 1 skipped, 0 failures**. `git diff --check` is clean.

Startup follow-up in the same continuation: the supposedly fixed post-startup turn was still reproducible before this continuation's animation change. Five unsampled launches of the intermediate installed build measured startup-ready 33.751 / 35.026 / 36.167 / 41.653 / 34.354 ms; four launches had a 102.602–106.184 ms turn beginning 0.763–0.775 s after startup-ready with no validation events inside. A targeted sample was inflated by measurement cost, but its main-thread stack placed the work in AppKit's compact `NSWindow` frame animation/display path. Compact width updates caused by first-launch measurement settling now bypass the animated window-frame path for the first 1.9 s; later user-facing width changes still animate. Regression coverage is in `MotionPolishTests`.

After that fix, five installed launches measured startup-ready **50.210 / 35.237 / 40.752 / 32.090 / 31.543 ms**. None had a busy turn around 0.7 s after startup-ready. Runs 1 and 5 still had 116 ms busy turns that began before and contained startup initialization itself; those are a separate intermittent first-turn cost, not the post-startup correction pattern. Evidence: `/tmp/droppy-installed-continuation5` (before) and `/tmp/droppy-installed-startupfix5` (after). Final optimized validation after the change: debug and release **888 tests, 1 skipped, 0 failures** each; zero warnings; bundle and strict signature passed. Installed executable SHA-256 `755b584afd3fe4e5067b0fac8ff4e3107f253edabd4ad7d4c1c5df90780bf80c`.
