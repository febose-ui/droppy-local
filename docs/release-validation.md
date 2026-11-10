# Droppy Local 1.0.0 validation

Validation machine: macOS, Apple Silicon; 2026-11-10. All changes target the local clone.

## 1. Installation and isolation

- The official app was not found in /Applications, ~/Applications or Spotlight. Its existing preference plist is fingerprinted before/after; it is never written by this pass. Actual simultaneous operation with the official app cannot be confirmed on this machine.
- Removed automatic reads/imports from the official preferences at normal launch. Local preferences retain `local.febose.droppy`.
- New default shortcuts: Control–Option–Command D (island), P (player), Space (clipboard). Existing explicitly saved user shortcuts remain customizable; refused registrations are recorded by the validation launch.
- Login service registration is restricted to the local bundle ID and uses its own SMAppService.mainApp. Validation does not toggle login items.
- T3 reads SQLite in read-only mode including WAL updates; the cache tracks WAL modification dates. The pill shows the requested task rather than generic tool activity.

Further results are appended after each item.

Item 1 results: release installed at `/Applications/Droppy Local.app`; all three clone shortcuts registered without refusal, login item disabled. Live source inspection initially counted the same T3/Codex run twice; native-thread deduplication now correctly reports one T3 run (Claude Code and Grok Bot have no active local runs). T3 now reads the current user message. Protected tray copies also wait for startup cleanup, fixing a deletion race exposed by tests. Debug/release: 125 tests each, 0 failures; release bundle built. Official preference fingerprint unchanged. Simultaneous official-app operation remains untested because its app bundle is absent.

## 2. Idle measurement and tuning

Three-minute runs, five-second intervals, release app at /Applications, pill closed, one active T3 logical session; no compilation or GUI exercise during the samples. CPU is percent of one core; memory is physical footprint. Interrupt and package-idle wakeups come from proc_pid_rusage, not context-switch counts. Child subprocess CPU is not included. Raw billed-energy counters have unspecified units and are not Energy Impact.

- idle-before.csv: 36 samples / 180.125s; cpu_percent=0.0458, interrupt_wakeups_s=14.2899, package_idle_wakeups_s=1.4488, footprint_mib=33.8256.
- idle-after-first.csv: 36 samples / 180.121s; cpu_percent=0.0293, interrupt_wakeups_s=13.7142, package_idle_wakeups_s=2.3876, footprint_mib=30.1645.
- idle-after.csv: 36 samples / 180.132s; cpu_percent=0.0188, interrupt_wakeups_s=7.6110, package_idle_wakeups_s=1.3155, footprint_mib=31.9960.

Changes: Basket uses mouse-event monitors instead of a 4 Hz idle poll (2s fallback only if global monitoring fails); Caps Lock retains immediate event handling with a 2s permission-independent fallback; pointer fallback 30s; hidden stats 60s; background agents 10s working/30s idle, empty Grok provider 60s, with immediate refresh when its page opens. Clipboard retains its public-API 1s poll. App Nap remains enabled when no active holder needs it. Debug/release tests: 125/125 each; release bundle succeeded.

Energy Impact unavailable: powermetrics requires root and sudo -n requires a password. Activity Monitor’s window was intermittently unavailable to the UI provider; no stable Energy Impact number was captured. No substitute score is invented.

## 3. Main-thread stalls and integration exercise

- Added timer-free main-run-loop observation and os_signpost events at 100 ms. The older periodic watchdog is now opt-in with DROPPY_WATCHDOG_PINGS=1, so normal idle operation does not ping the main queue every second.
- Moved all tracked-directory enumeration to background work, coalesced filesystem events, and guarded against stale open/read callbacks after settings changes. A real temporary-directory event/disable integration test passes.
- Named-pasteboard integration captures and recopies data through ClipboardService without replacing the user's clipboard. Existing drop-provider tests and protected-original copy tests pass. The detector test confirms an actual injected 150 ms main-thread block is reported.
- Live Core Audio volume changed from 44 to 43 and restored to 44 (mute false). The island shortcut and player-open shortcut were successfully delivered through the UI provider. Player-close lost focus; the provider explicitly requested no further restore retries. Clipboard and actual Finder-to-shelf drag were not fully exercised: Finder timed out locating the test file, and the UI runtime intermittently disappeared. Caps Lock injection is unsupported by the provider; its state was unchanged (true before and after).
- A launch sample identified AppKit's setMainMenu → WritingToolsUI dynamic loading as the major cold-start cost. Disabled automatic Writing Tools menu insertion through the public API. Startup turns observed: 578 ms initially, 1108 ms under sampling, 305 ms after the change; first island open also logged 163 ms. These cold/first-use turns remain above 100 ms and are not claimed fixed. No further >100 ms steady-state turns were recorded during the audio exercise. No Droppy DiagnosticReports were found.
- Final debug/release tests: 128/128 each, zero failures; release bundle succeeded and was installed. Raw launch sample is local-only at /tmp/droppy-startup-sample.txt.

## 4. Folder size

Moved, rather than deleted, index.html, public/, node_modules/, dist/, .reference/ and all website package/Vite/TypeScript/CSS configuration to `~/droppy-website/` (about 411 MiB). Moved generated `.build` and `build` into `~/Library/Caches/DroppyLocal/SwiftBuild` and `Bundles`; ignored symlinks preserve existing build commands. No application source depends on the website paths.

The app working folder shrank from 1,226,636 KiB (1198 MiB) to 143,308 KiB (140 MiB), about 88%. About 137 MiB of that is retained Git history; Sources/ is 1600 KiB and Tests/ is 124 KiB. No history was rewritten. Debug/release tests after the move: 128/128 each, 0 failures; bundle succeeded using the external cache. Nothing was deleted from the website copy on disk.

## 5. Agent controls and navigation

Settings → Live Activities → Agent monitor now selects Claude Code, Codex, T3 Code and Grok Bot independently. Defaults show all; disabled sources are skipped by their readers, filtered from counts immediately, and all-off cancels the polling loop. Missing directories and application targets are tested. T3-owned provider rollouts count once when both sources are enabled.

Clicking the pill's working count opens the lead session's owner; individual menu entries open their source app. Claude Code records include a PID so the launcher can activate its owning GUI terminal via process ancestry. T3/Grok Local/Codex app paths are resolved only if present; missing apps show an unavailable activity and fall back to Agents. No unsupported deep-link URL is invented. The menu bar now shows count plus truncated current task; the menu/tooltip retain more text. Menu-item visibility reacts immediately to its preference. Shortcut hints reflect configured bindings.

Debug/release: 131/131 each, 0 failures; release bundle built and installed. The launch-target and selection logic is covered by fixtures; UI click-through itself is subject to the focus/runtime limitations noted above.

## 6. Final release verification

Version is 1.0.0. Added scripts/install.sh, which checks the source/destination local bundle IDs before updating /Applications/Droppy Local.app. Installed signature verifies successfully; final debug and release suites each pass 131 tests with 0 failures. Official preference fingerprint still matches the start of the pass.

Final menu-bar follow-up: long task titles consumed too much space, so task-in-title is now opt-in and the default is a compact count. Validation reports isVisible=true, title=" 1", one working session, and the correct current request in its menu. However the actual item frame was x=789..836, underneath the island on this crowded bar. Its visible placement cannot be confirmed merely from isVisible; the UI tools do not support Command-dragging menu items. Public autosaveName now preserves a user-chosen position. The owner may need to Command-drag the item outside the island; no private position preferences were written.

The alternate native UI reader exposed the live count/task button and its T3 application target; the count click was exercised and the T3 window was observed. No thread-specific deep link was tested. Actual four-provider simultaneous work, official-app coexistence, Finder-to-shelf dragging, physical Caps Lock and a stable Energy Impact value remain unverified for the reasons above. Local pasteboard/filesystem/drop-provider tests are not claimed as physical GUI drag validation.

Final installed-release sample (`idle-final.csv`): 36 samples / 180.141s; cpu_percent=0.01397, interrupt_wakeups_s=4.40290, package_idle_wakeups_s=0.86609, footprint_mib=38.38308.

This final window ran from 17:22:40 UTC for 180s with the same single active T3 session. The panel was confirmed closed (499×32) afterward, no compilation or UI exercise occurred during sampling, and no >100ms run-loop log entry fell within the window. CPU fell about 69.5% and interrupt wakeups about 69.2% versus baseline; physical footprint increased from 33.8 to 38.4 MiB. These are app-process counters, not total system/child energy. Energy Impact remains unavailable.

Build-cache symlinks are explicitly ignored (directory-only ignore rules do not cover symlinks). Final installer, signature, preference fingerprint, tests and all recorded limits were checked before tagging v1.0.0.

## Post-release follow-up: accessible agent menu

The normal Droppy status item now hosts agent sessions while it is visible; the menu preserves Settings, Quit and access to the original Droppy popup. A separate agent item is used only if the primary icon is hidden. This reduces duplicate menu-bar items, but the merged item still landed under the island on this machine, so native placement is not claimed fixed.

The visible closed-pill count now also exposes a native menu disclosure with session actions, Open Agents and Settings, retaining its primary click-to-open behavior. A native menu-tracking guard prevents hover-open/auto-collapse from removing menu anchors. The live accessibility tree exposes the count popup, primary button and disclosure; the disclosure is visibly rendered. The automation snapshot did not expose popup contents after pressing it, so complete popup interaction remains unverified. Debug/release: 132/132 each; release bundle installed. Nested-menu tracking has a regression test. The v1.0.0 tag is unchanged; these are follow-up commits.

## Post-release follow-up: clipboard capture worker

Pasteboard content reads, promised data, image conversion, SHA-256 hashing and PNG cache writes now run on ClipboardCaptureReader, a serialized actor. No NSPasteboard instance is captured across executors; the worker opens the named pasteboard locally. Change counts reject stale data, captured timestamps preserve history order, and clear/removal guards prevent queued work from resurrecting deleted clips. Cache cleanup and writes share a generation barrier. Image deletion now requires the exact cache parent directory, not a path-string prefix.

Regression coverage includes TIFF→PNG, content deduplication, password markers, queued clear/removal, late capture ordering at the history limit, and sibling-directory deletion protection. Debug/release: 138/138 each; release app installed; compilation has no reported warnings in these checks. The existing performance CSVs describe the tagged v1.0.0 build; they were not remeasured for these event-driven follow-ups.

Native controller follow-up: a 300ms click on the pill disclosure exposed the actual session menu, and Open Agents displayed the live working/idle page. The ordinary short accessibility press was less reliable. Caps_Lock key requests were accepted but no HUD appeared, so physical Caps validation remains unconfirmed. The primary status item now has a public autosave name; hovering its visible pill counterpart no longer immediately expands the island over the disclosure. Native item placement itself remains unchanged.

## Post-release follow-up: programmatic-open responsiveness

Keyboard/menu opens now immediately acquire the panel's App Nap activity and switch the pointer watch to its active cadence. Previously a programmatic open could wait for a mouse event or the new 30s idle fallback before those protections were updated. Unmount immediately re-evaluates the pointer, releasing/backing off when it is away.

The real-panel review printed `programmatic-open nap-held=true` and `programmatic-reopen nap-held=true`. It exercised open/close/reopen, with an outside interaction closing the panel before the later size/widget review steps; those later visual steps are not claimed validated. The fixture now uses a temporary absolute preference domain and process-local volatile overrides instead of overwriting/removing the saved shelf-size preference. The saved size matched before/after. Review log: /tmp/droppy-programmatic-open-review.log.

Debug/release: 138/138 each, 0 failures; release bundle/install succeeded, signature verified, official preference fingerprint unchanged. No new idle benchmark was taken. The old v1.0.0 tag and its raw measurements remain untouched. OS Writing Tools cold-start cost, native menu-item placement, actual drag/Caps/global-shortcut coverage and official-app coexistence are still limited as described above; these fixes do not assert that all remaining live checks passed.

## Post-release follow-up: distinguish input delivery from automation success

Added opt-in `ValidationRecorder` events for real shortcut dispatch, Caps Lock changes and shelf provider acceptance/loading. JSONL appends run on a serial utility queue; new files use 0600 and contain no clipboard contents, filenames or prompts. A regression verifies ordering, structure and permissions. AppKit menu construction now precedes panel creation; standard Edit semantics remain intact. A standalone public-AppKit probe loaded WritingToolsUI even without an Edit menu, ruling out renaming it as a reliable fix.

Installed release launch with `DROPPY_VALIDATION_LOG=/tmp/droppy-live-validation.json` measured menu-ready 19.99ms and startup-ready 282.54ms. This was a warm launch and does not establish cold-start improvement. All three local hotkeys registered (`refused=false`), but CUA's Ctrl–Option–Command–D request produced no shortcut event. Paired Caps_Lock requests produced no Caps transition event. These synthetic requests therefore do not validate physical input or HUD appearance. The native pill disclosure again exposed live T3/Claude task labels; selecting Open Agents did not reliably transition during this pass. Prior successful navigation evidence is retained above.

Finder displayed the disposable `/tmp/Droppy validation/drag-fixture.txt`. A cross-window drag attempt failed with `noWindowsAvailable`; no drop-accepted/drop-loaded event was emitted. The app process remained alive. No new Droppy crash report was found. Run-loop turns of 104–399ms were recorded around startup and 199ms during the attempted menu interaction; they remain unresolved elapsed-time observations, not proof of app CPU work. Physical drop/hotkey/Caps checks, native status placement and cold/first-use stalls remain open. The official app is still absent, so coexistence remains untested. No new idle benchmark or Energy Impact measurement was made.

Verification: debug 139/139 and release 139/139, 0 failures; release build/install succeeded; installed code signature valid; official preference fingerprint unchanged. Existing v1.0.0 tag remains at 8e19972. Follow-up diagnostics are on main.


## Post-release follow-up: startup and delivery evidence

Main-menu initialization now runs before the island panels are created. A standalone public-AppKit probe showed that changing/removing the Edit menu did not prevent WritingToolsUI loading, so the standard Edit menu remains. This moves framework initialization before panel presentation; it does not claim to eliminate OS cold-start loading.

`ValidationRecorder` adds opt-in, ordered utility-queue JSONL events for startup phases, actual shortcut dispatch, Caps Lock state changes and accepted/loaded shelf-drop providers. Normal launches do not write these events. New logs contain action/state/provider counts, never clipboard contents, file names or agent prompts. A regression verifies ordered parseable records and 0600 file creation.

Installed warm launch at 18:44:45 UTC: menu setup 19.987ms; startup-ready 282.540ms. Identity was local.febose.droppy at /Applications/Droppy Local.app, login disabled; Control–Option–Command D/P/Space all registered without refusal. UI automation key requests produced no shortcut or Caps-change events, so actual system-key delivery is **not verified**. A Finder fixture window opened, but cross-window drag failed in the UI runtime (`noWindowsAvailable`); no drop-accepted event was recorded. The app remained running; no new Droppy crash report was found. Native agent disclosure again exposed the T3 and Claude session actions, Open Agents and Settings. This turn did not establish navigation after selecting Open Agents.

Busy run-loop turns of 342ms at launch and 199ms during interaction were still recorded. Earlier sampling attributed startup framework cost to AppKit/WritingToolsUI; these new elapsed turns have not been CPU-attributed and must not be called fixed. Official-app coexistence, physical Caps/global shortcut/drop checks, status-item placement and Energy Impact remain limited as previously recorded. No new idle benchmark was run; tagged-v1.0.0 CSVs remain the source of the earlier before/after numbers.

Debug and release suites each passed **139 tests, 0 failures**. Release bundle/install succeeded; installed signature verified; official preference SHA fingerprint unchanged. The existing v1.0.0 tag stays unchanged.


## Post-release follow-up: media lifecycle and current measurements

`NowPlayingService` no longer schedules a media poll when no supported player is running. Workspace launch/termination notifications restart polling or clear stale playback. Running paused/stopped players retain a recovery poll; active timers allow 25% tolerance. Notification tokens and timers are cleaned up when a service is released. Two lifecycle regressions simulate start/stop/restart and a quit arriving during a pending read; they issue no live playback commands.

Debug/release suites: **141 tests each, 0 failures**. Release bundle/install succeeded and the installed signature verified. Official preference SHA matched before/after. No pointer or keyboard input was synthesized during this follow-up, following the current project instructions.

Current measurements use the same non-root `scripts/idle-sample.c` counters, sampled every five seconds for three minutes. All visible island windows were closed at 499×32; Spotify was running at the start and end. The first updated sample followed installation and a 60s settle; the repeat reused the warmed process. No build or test ran during these windows. Ordinary host input and other app activity were not suppressed, so these are observational closed-pill measurements, not controlled causal benchmarks. Global input monitors may still deliver host activity to this app.

| Metric (time-weighted mean) | Before | After install | After, warm |
| --- | ---: | ---: | ---: |
| CPU % | 0.02516 | 0.02234 | 0.03072 |
| Interrupt wakeups/s | 7.71039 | 10.57442 | 13.56001 |
| Package-idle wakeups/s | 0.31086 | 4.06326 | 4.84008 |
| Physical footprint MiB | 30.591 | 34.659 | 33.452 |

Raw files: `idle-post-release-before.csv` (about 18:52:12–18:55:12 UTC), `idle-post-release-after.csv` (18:59:26–19:02:26) and `idle-post-release-after-warm.csv` (19:02:50–19:05:50), under `docs/measurements/`; `media-idle-summary.json` contains interval-weighted means. All samples were on 2026-11-10.

**No overall idle-cost improvement was established in the player-open configuration.** Wakeups rose in both updated samples; warming did not reverse that. The no-player path's timer removal is covered by lifecycle tests, but that condition was not benchmarked because the owner's Spotify was left running. Timer phase/coalescing, process age and uncontrolled host activity limit attribution; the increased counters must not be presented as a win. App CPU excludes child processes, footprint is physical memory rather than RSS, and Energy Impact remains unavailable. The earlier v1.0.0 CSVs remain intact and describe their own build/conditions.

No >100ms main-run-loop log entries fell within any of these three windows. Startup still logged a 310ms turn at 18:58:10, before sampling. Physical-input coverage, native status-item placement, absent official-app coexistence and cold-start framework cost remain unresolved as previously recorded. The v1.0.0 tag was not moved.
