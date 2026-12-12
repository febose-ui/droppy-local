# Swarm handoff — transform-launcher lane

- Lane: 03 transform-launcher — Transform, Launcher, Command Center and Droplets quality
- Branch: `relay9/droppy-transform-launcher-seq-dec12` (T3-created sequential worktree; requested lane branch family `relay9/droppy-transform-launcher-dec12`)
- Base commit: `2f6e88da2472c5ddc78b2fe3a216ced31e173ad0` (`docs(perf-energy): release lane board claim`, perf-energy lane tip)
- Start time: 2026-12-12 16:24 machine local
- Scope: `Sources/DroppyApp/Views/Transform/**`, `Sources/DroppyApp/Services/Transform/**`, `Sources/DroppyApp/Views/Launcher/**`, `Sources/DroppyApp/Services/Launcher/**`, `Sources/DroppyApp/Views/CommandCenter/**`, `Sources/DroppyApp/Views/Droplets/**`, `Sources/DroppyApp/Services/Droplets/**`, and focused tests under `Tests/DroppyAppTests/`.
- Run mode: one sequential Droppy thread. No push, no PR, no install, no launch of the real app.
- Carry-over: `/Users/ops/.prompts/20261212/swarm/carry/droppy/` contains no patch or archive outside `applied/`; nothing to apply.
- Prior handoffs read: `docs/handoff-relay8d-dec12.md` (R8D-1 through R8D-24), `docs/handoff-relay8c-dec11.md` (R8C-1 through R8C-31), `docs/swarm-dec12/HANDOFF_services.md` (SW01-1 through SW01-8), and `docs/swarm-dec12/HANDOFF_perf-energy.md` (SW02-1 through SW02-15). Completed splits, accessibility work, performance measurements and probes listed there are not being redone.

Items are numbered SW03-1, SW03-2, … with evidence.

## Items

- **SW03-1: Transform/archive data-loss defects fixed against hostile filesystem inputs.** Added `TransformAwkwardInputTests` (9 live-file tests) covering zero-byte files, a real 2 GB sparse file, Unicode/emoji/maximum-length names, read-only sources, output collisions, deleted inputs, deterministic mid-run cancellation and 500-file archive round trips. Before the fix the new suite exposed: zip silently omitting a deleted input and returning success; tar/zip leaving partial archives; corrupt zip extraction leaving empty output folders; `makeGIF` and `combinePDF` silently dropping unreadable members; overlong image/PDF output names failing or exceeding the 255-byte component limit; zip continuing after task cancellation. Fixes: archive inputs are validated before/after execution, partial archives/extraction folders are removed on failure/cancellation, zip checks cancellation between process invocations, missing inputs are named (`TransformError.missingInput` / `unreadableInput`, with pt-PT catalog entries), multi-image/PDF combination fails closed on the first unreadable member, failed video exports remove partial output, and `TransformOutputNaming` centralizes collision-safe bounded names with six bytes reserved for ImageIO/PDFKit temporary siblings. Recipe output allocation and atomic placement use the same exact bounded filename logic. Evidence: initial new suite failed in all targeted areas; after fixes `TransformAwkwardInputTests` **9 tests, 0 failures in 7.409s** (load 4.08/5.47/5.71 at start), including the 2 GB sparse zip case in 6.282s. Focused regression: **55 tests, 0 failures in 2.959s** across `DropRecipeTests`, `FileTransformTests`, `TransformLiveRunTests` and localization placeholder/catalog checks (`/tmp/swarm-transform-launcher-focused-transform.log`; load 4.58/5.20/5.55 → 5.09/5.29/5.58).

