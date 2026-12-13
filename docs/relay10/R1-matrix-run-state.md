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

