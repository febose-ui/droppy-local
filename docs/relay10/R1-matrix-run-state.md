# R1 matrix determinism in-progress state

## Baseline nondeterminism evidence (pre-fix tree)

Two clean full-matrix passes completed on the pre-fix renderer:

- Output A: `/tmp/relay10-droppy-matrix-a`, log `/tmp/relay10-droppy-r1/matrix-a.log`, exit 0, 7×119 scenes / 833 entries.
- Output B: `/tmp/relay10-droppy-matrix-b`, log `/tmp/relay10-droppy-r1/matrix-b.log`, exit 0, 7×119 scenes / 833 entries.
- Compare log: `/tmp/relay10-droppy-r1/matrix-ab-compare.log`.
- Result: `added=0 removed=0 changed=332`; 54 unique scenes changed in at least one variant.
- Visual crop evidence: `/tmp/relay10-droppy-r1/matrix-key-diffs.png` and `/tmp/relay10-droppy-r1/matrix-crop-diffs.png`.

The changed contact sheet was not one bug. It exposed at least five root causes:

1. wall-clock reads in compact/menu/schedule/calendar/homework/notes/agents/usage fixtures and views;
2. live host state (battery, CPU, memory, network, brightness) inside snapshot scenes;
3. output-root-dependent transform validation text (`matrix-a` vs `matrix-b`);
4. text-field caret/first-responder blink phase;
5. animated orbs/highlights captured mid-phase.

## Post-fix quick proof and remaining gate

After the deterministic-clock/host-state/animation changes, two direct baseline debug passes `/tmp/relay10-determinism-c` and `/tmp/relay10-determinism-d` each rendered 118 scenes with **zero byte-hash differences**. That pair temporarily lacked `files-selection-actions.png` because the fixed fixture date exposed a real default-`Date()` in the Files page filter. The filter was then threaded through the same snapshot clock; a follow-up direct render `/tmp/relay10-determinism-check` emitted all 119 scenes including `files-selection-actions.png`.

Still required before R1 can close: run two complete post-fix 7×119 matrix passes on one final tree and compare all 833/833 hashes, then run the required full validation gate. Do not treat the quick 118-scene pair as final acceptance evidence.
## r2 final-pass residual defect (2026-12-13)

The first r2 final pair on `33710a95` completed both passes (`/tmp/relay10-droppy-r2-matrix-a` and `/tmp/relay10-droppy-r2-matrix-b`, 833 entries each), but the byte compare failed on exactly one scene: `increase-contrast/notch-homework-done.png` (`added=0 removed=0 changed=1`, log `/tmp/relay10-droppy-r2-matrix-final-compare.log`). Pixel registration showed identical text with the homework composer's native placeholder four pixels higher in the anomalous capture; the rest of the surface was byte-identical. The root cause was AppKit occasionally promoting the SwiftUI `TextField` to first responder while the offscreen hosting window settled, which switches the native field into its editing baseline even when no caret is visible.

The renderer now uses a snapshot-only borderless window class that can never become key/main and refuses every non-nil first-responder handoff. A post-fix increase-contrast render (`/tmp/relay10-focusfix-increase`) was byte-identical to the canonical pass-B variant for all 119 scenes, including the previously unstable scene, while keeping the normal unfocused appearance. This failed pair is diagnostic evidence, not acceptance evidence; two fresh full passes on the fixed tree are still required.

## r2 fixed-pass residual defects (2026-12-13)

The first pair after the first-responder fix also completed both passes (`/tmp/relay10-droppy-r2fix-matrix-a` and `/tmp/relay10-droppy-r2fix-matrix-b`, 833 entries each), but it was still diagnostic rather than acceptance evidence: exactly one scene differed, `light/notch-agents-handoff.png` (`added=0 removed=0 changed=1`). The lower launch-sheet form was captured about ten pixels higher in pass B. Root cause: `AgentLaunchSheet` seeded its initial task, folder, git-repository state and installed-tool state in `onAppear`, so the vertical text field's first layout depended on when that callback landed. Those values are now seeded in the view initializer, before first layout.

A focused repeated check then exposed the same class of capture race in `light/notch-notes-undo.png`: the surrounding composer surface was byte-identical while the native placeholder moved four pixels vertically. The anomaly matched a capture taken before the field's final font/layout pass on a loaded host, not a content difference. `SnapshotRenderer.render` therefore no longer trusts a fixed six-turn settle. After that initial wait it captures once per run-loop turn and stops only when two consecutive captures are byte-identical (bounded at fourteen turns so a genuinely animated fixture cannot hang the matrix). `DROPPY_SNAPSHOT_NOTES_ONLY=1` was added for focused validation.

Focused post-fix evidence on the current tree:

- three notes-only light renders `/tmp/relay10-notes-stable-r1` through `r3`: 10/10 scenes byte-identical in every pair, including `notch-notes-undo.png` hash `446f826b1163`;
- three agents-only light renders `/tmp/relay10-agents-stable-r1` through `r3`: 14/14 scenes byte-identical in every pair, including `notch-agents-handoff.png` hash `f312f2c8e266f5`.

These focused passes are not acceptance evidence either. R1 still requires two fresh complete 7×119 passes on the final tree, 833/833 byte-identical, followed by the full validation gate.
## r2 stable-capture residuals and final layout fixes (2026-12-13)

The first stable-capture pair (`/tmp/relay10-droppy-r2stable-matrix-a` and `/tmp/relay10-droppy-r2stable-matrix-b`, 833 entries each) reduced the noise but still failed three scenes: `increase-contrast/notch-agents-session.png`, `reduce-transparency/notch-notes.png`, and `xlarge-type/settings-usage-disconnected.png`. In every one the glyph raster itself was identical and only its vertical position moved inside a native text field. First-responder inspection showed the snapshot window, not the field, so the remaining cause was not editing focus: SwiftUI/AppKit sometimes settles an unfocused `TextField` at a larger editing intrinsic height, and because the field's height was unconstrained either height could become a stable layout.

Single-line text fields now pin the height they already have in their normal unfocused layout: scaled 12/14/15/18 points for caption/body/emphasis/title plain fields, and the standard fixed 24 points for rounded-border fields. Multi-line vertical-axis fields are unchanged. Focused pre/post-pin renders of the agents session and xlarge Usage scenes were byte-identical, confirming this pins the existing correct layout rather than redesigning it; three consecutive xlarge Usage renders then shared one hash.

A repeated full-light quick pair after that (`/tmp/relay10-pin-full-light-a` and `/tmp/relay10-pin-full-light-b`, 119 scenes each) exposed one last first-scene race: `notch-compact.png` was correct 998×64 in one run and 998×986 in the other. Root cause: `NotchHUDView`'s timed prewarm task inserts the expanded panel at opacity 0 after 700 ms, but opacity does not remove it from layout. The stable capture loop can cross 700 ms on a loaded host, so the hidden prewarm occasionally expanded the compact snapshot. Snapshot renders now disable the prewarm through `IslandPrewarmPolicy` whenever `DROPPY_SNAPSHOT_DIR` is set, with the policy pinned in `OpenLatencyTests`.

Post-fix quick proof: `/tmp/relay10-prewarmfix-light-a` and `/tmp/relay10-prewarmfix-light-b` each rendered all 119 light scenes with **zero byte-hash differences**. This is still not the final acceptance pair; two fresh complete 7×119 passes on the committed final tree remain required.
## Final two-pass acceptance proof (2026-12-13)

On the committed post-fix tree (`ef01a43c2`, plus no production changes afterward), two fresh sequential complete matrices were rendered under `/tmp`:

- Pass A: `/tmp/relay10-droppy-r1final-matrix-a`, started 16:29:05Z at load `3.03 3.25 4.78`, completed 16:41:07Z, manifest entries **833**.
- Pass B: `/tmp/relay10-droppy-r1final-matrix-b`, started immediately after pass A, completed 16:53:29Z, manifest entries **833**.
- Comparison log: `/tmp/relay10-droppy-r1final-matrix-pair.log`; result `added=0 removed=0 changed=0`, `compare: PASS`, exit 0.

This is the required byte-identical 7×119 matrix proof. Earlier failures are root-caused above: unfocused native text-field intrinsic-height races and the timed hidden expanded-panel prewarm race. Neither scene was excluded.
