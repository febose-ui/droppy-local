# Relay 1 handoff — Droppy Local UI/performance pass, 8 December 2026

Branch: `relay1b/droppy-ui-perf-dec08-retry2` in the T3 worktree. Everything is local; nothing was pushed, no PR was opened, the installed app and real settings/hooks/clipboard were not touched. Work was solo.

## Final gates

- `swift build -c release`: **green, zero warnings**, 257.58 s (`/tmp/relay1-final-release-build.log`).
- `scripts/bundle.sh release`: **green**; strict `codesign --verify --deep --strict "build/Droppy Local.app"`: **green**.
- Final `swift test`: **1,306 tests, 9 skipped, 12 failures** in 184.15 s. All 12 failures are assertions inside the one real-window test `FilePreviewLifecycleTests.testRealPreviewWindowPDFSequenceFromTodaysFiles`; it cannot enter a macOS fullscreen Space in the full test process. This is the same order/environment-sensitive failure family as the baseline. The stale HitTarget failures seen in the intermediate run were fixed and now pass.
- Focused final regression run: **31 tests, 0 failures** across localization, panel states, settings control audit, startup deferral, logging, agents stability, tray edge cases, clipboard scale and hit targets.
- `swift test -c release`: attempted twice; each run hit the 5-minute command ceiling while still compiling the optimized test bundle, before test execution. No optimized-test failure was observed; this remains an owner/running-machine follow-up.
- `git diff --check`: clean.

## Runtime measurements

- Controlled idle, two 10-minute before/after runs (`docs/measurements/idle-controlled-comparison.json`): mean CPU **0.00212% → 0.00138%** (about 35% lower); mean wakeups essentially unchanged **1.287/s → 1.287/s**; footprint about **28.29→28.35 MiB before** and **28.74→28.79 MiB after**.
- Island repeated-open latency, 50 observed opens (`docs/measurements/open-latency-comparison.json`): opened p95 **4.67 ms → 0.76 ms**; committed p95 **14.45 ms → 11.86 ms**. First cold open **60.62 ms → 55.51 ms**.
- Startup deferral (`docs/measurements/startup-deferral.json`), isolated debug shell only: mean `startup-ready` **35.163 ms → 34.152 ms** (about 1.01 ms better). This small number is honest: heavy services were already outside `startup-ready`; the change moves hotkeys and noncritical service settings into the existing deferred task.
- Clipboard benchmark in the focused suite: 1,200-item search, 100 passes, **371.18 ms total** (about **3.71 ms/search**) with 7,100 matches.
- Hang probes (`docs/measurements/hang-probes.json`): zero main-run-loop turns over 100 ms in the settled clipboard/media/drop probes; the display probe was a dry run because the real probe would flicker the owner's display.

## Backlog status

1. **Baseline — done.** `docs/measurements/relay1-baseline.md` records release build, bundle, launch, idle and test baseline. Baseline debug tests were 1,284 tests, 9 skipped, 12 failures in the same preview fullscreen test.
2. **Split `DropRecipesView.swift` — done** (`098b55765`). List/editor/row/preview/workflow pieces are separate; existing recipe tests and snapshots cover the behavior.
3. **Split `DropRecipesWindowController.swift` — done** (`6dc9b683b`). Window wiring/state/layout are separated.
4. **Split `CLIProxyService.swift` — done** (`3aed68ac9`). Transport, parsing and provider quota models are separated, with parser fixtures using placeholders rather than secrets.
5. **Split mixed island/tray/clipboard files — done** (`7306752e5`). Notes rows/support, agents components, tray store pieces, Basket window pieces and clipboard responsibilities were separated without intended behavior change.
6. **Dead code — done** (`89a7cd5c4` plus the localization/settings passes). Dead Ask/Laps/experiment code and unread catalogue keys were removed only after search evidence.
7. **Idle CPU — done** (`9811009d1`). Hidden/closed polling was stopped or coalesced; controlled idle CPU fell as above.
8. **Island open latency — done** (`bf8050f8e`). The prewarmed island is reused; repeated-open p95 improved as above.
9. **Main-thread hangs — done** (`cde9cd98b`). No settled probe exceeded 100 ms; responsiveness tests pin the async boundaries. The display probe remains intentionally dry-run.
10. **Design tokens — done with documented exceptions.** Commits `ad2953895`, `20addbd61` and `bfa77b610` migrated island pages, Settings, Shelf, Basket, Transform and droplets. Transform/droplets now have zero exact hard-coded system-font/token-radius/token-padding matches; Settings/Shelf/Basket have zero exact token-radius/token-padding matches. About 192 `Color(hex:)` uses remain across all views where they are bespoke semantic/art colors rather than exact existing tokens; the shared spacing/type scales are now the default where a token fits.
11. **Usage tab — done** (`e15cd432e`). Unknown quotas render as dashes, account identifiers are masked, and masking tests exist.
12. **Empty/loading/error states — done** (`a80a7aa48`, `78884d60f`, `bfa77b610`). Island pages and dynamic Settings details now have explicit empty/loading/recovery states: encrypted Clips/Files history has retry + settings recovery; Homework/Schedule expose loading and permission recovery; audio output switching has a retryable failure; window list and agent stats have quiet refresh/loading states. Static Settings panes do not fabricate loading/error UI.
13. **Motion — done** (`b95cd1644`, `bfa77b610`). Core island/list interactions honor Reduce Motion; the note hover regression found in the second pass was fixed. No notch-window resize animation was reintroduced.
14. **Accessibility — done** (`284b41091` and prior work). Secondary text was raised to WCAG AA; icon-only controls and row hit targets are pinned by tests. Real VoiceOver/keyboard use was not driven.
15. **Localisation catalogue — done** (`c4e5edeb5`). Dead keys were pruned and catalogue hygiene is test-pinned; final focused LocalizationTests passed.
16. **Settings tidy — done** (`535b5c412`, `f88dc5f91`). Sidebar ordering/grouping/copy were audited. Registry keys that looked unused by raw grep but have production readers were retained; dead Lock Screen preview switches were replaced with descriptive text. `SettingsControlAudit` is now the authoritative works/coming-later inventory.
17. **Shelf/Basket drag edge cases — done** (`093e36d8b`). Tests pin duplicate drops in one batch/later drops, large protected-copy behavior, and a source disappearing during copy leaving only a retryable placeholder. No new product defect was reproduced in those paths; the edge behavior is now regression-covered.
18. **Clipboard scale/memory/concealed pasteboard — done** (`5984518ed`). Memory caps/concealed-type rejection are pinned; the 1,200-item search benchmark is above.
19. **Agents page — done** (`405adcbf9`). Rows/state/empty surfaces use tokens; stable row diff keys prevent timeline ticks from rebuilding every row. `AgentsPageStabilityTests` passed 2/2.
20. **Startup — done** (`1ead43ff0`, `411efd0cf`). Hotkeys, clipboard sync, screenshot/tracked-folder settings and shortcut reload moved out of the launch path. The measured improvement is intentionally reported as small rather than oversold.
21. **Logging — done** (`e7b5521ce`). Production service offenders now use `DroppyLog`/unified logging categories after `SecretRedactor`; CLI/review harness output intentionally remains stdout. Redaction tests passed.
22. **Tests — done.** New focused suites cover panel states, settings control claims, localization hygiene, tray edge cases, clipboard scale/concealed pasteboard, agents stability, startup deferral and logging redaction. The stale HitTarget source audit was corrected for the split `NoteRow` implementation and passes.
23. **Second pass — done, with one blocked gate.** Changed files were re-read, Transform/droplet token gaps and note-row Reduce Motion were fixed, dynamic settings recovery was tightened, and `AGENTS.md` was updated. The full debug suite is improved from the intermediate 14 failures to the baseline 12, but it is not zero because the real fullscreen window test remains order/environment-sensitive.

## Visual evidence

Committed after-change captures are under `docs/snapshots/relay1/after-states/`, `after-settings/`, `after-tokens/`, and `after-agents/`. They are offscreen/window-only synthetic fixtures; no full-screen capture, real input, foregrounding, installed app, real clipboard or owner settings were used.

## Owner follow-ups

1. Run `swift test -c release` when the machine is free; the optimized test bundle compile exceeded the 5-minute tool ceiling twice here before tests began.
2. Decide whether `FilePreviewLifecycleTests.testRealPreviewWindowPDFSequenceFromTodaysFiles` should become an opt-in real-window test or be made more deterministic. It passes alone but is unreliable in the full test process because real macOS fullscreen/activation depends on the WindowServer environment.
3. No push or PR was made; publishing the branch and icon-safe review remain the owner's decision.
