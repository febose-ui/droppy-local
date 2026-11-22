# Pass 5 — 2026-11-22

## Base and inputs

- **Starting SHA:** `656ecc2204eb56bbaa2a408448621ada420c80bf` (pass-2 `main`, PR #42).
- **Merged:** `pass3/plan-2026-11-22` at `5fedc97` (767 tests, PR #50) then `pass4/plan-2026-11-22` at `8d83c7e` (747 tests, PR #51) — two regular merges into `pass5/integration-2026-11-22`, worktree `/Users/ops/droppy-pass5`. Merge commits `bfb511a` (pass 3, clean) and `0c9533f` (pass 4, three conflicts resolved).
- **Conflicts:** `SettingsAboutPane` (kept pass 3's `Data`-wrapper export fix + pass 4's immediate language re-apply), `SettingsModel.matches` (union: raw English title/keywords AND localized, both case/diacritic-folded), `CHANGELOG` (both entries kept). `Localizable.xcstrings` auto-merged; validated 1528 → 1526 keys, 0 missing pt-PT.

## What the merge combines

Pass 3 (16 regression fixes + opt-in browser playback + full pt-PT enforcement) and pass 4 (outside-app delivery rerouted to `BasketDelivery`, MCP serial writes, inclusive pointer tests, CSV parser, Settings i18n/search, Droplet Store sync). All eight files both branches touched were re-inspected post-merge: `Info.plist`, `Localizable.xcstrings`, `MCPServer`, `DropletStorePane`, `SettingsAboutPane`, `SettingsIntegrationsPane`, `SettingsModel`, `TrayFileTile`.

## PRs opened

- (single integration PR — see board; supersedes #43–#51)

## Regression hunt — findings (all test-pinned, commit `cc5cd0b`)

1. **Dead "Sync floating tray" settings row.** The toggle shuffled items/pins/folders between `shelf.tray.v1` and `shelf.floatingTray.v1` — both stores invisible since the Tray page was removed in pass 1; pass 4 had already rerouted every real delivery to `BasketDelivery`, leaving the sync pipeline writing data nothing displays. Removed: the Settings row, `ShelfTrayStore.main`, `onPersistedChange`, `syncWithFloatingTray`/`publishFloatingTray`/`adopt`/union helpers, `FloatingTrayCopies` folder handling (kept in `CleanerDroplet` so old copies stay cleanable), `traySync`/`floatingTray` keys, catalog strings, and 5 tests that pinned the dead behaviour. New pinning tests assert delivery writes only `basket.slotN.v1` (+ retention/pinned keys) and that no `settings.shelf.traySync`/`shelf.floatingTray.v1` writes occur.
2. **Basket screen pick dropped a display edge.** `BasketPanel.frame(of:centredOn:)` chose the display via `NSMouseInRect`, which excludes a display's min-Y edge — a pointer resting exactly at a screen's bottom edge matched no display and the basket fell back to `NSScreen.main`. New `BasketPanel.screenIndex(containing:in:)` uses the same inclusive `NotchPanel.pointerHolds(margin: 0)` pass 4 adopted everywhere else; test pins bottom-edge and interior cases and shows the old API missing the edge point.
3. **Audit sweep:** `SettingsKey` duplicates — none; settings rows whose key nothing reads — only intentional disabled `lock.*` rows; `TrackedFolders` merge (Clips feed + opt-in Basket parking) verified coherent; pill wings (agents left, music/browser right) verified.

## Tests and smoke

- **Debug:** 784 tests, 1 skipped, 0 failures (785 → 784: −5 dead-sync, +4 `Pass5Tests`).
- **Release:** 784 tests, 1 skipped, 0 failures. Zero compiler warnings (`bundle.sh release`, 63.8 s clean build).
- **Catalog:** 1526 keys, 0 missing pt-PT.
- **Island open probe** (final release build, scratch bundle `local.febose.droppy.pass5` — distinct id required by the single-instance guard): 50 opens, trigger→opened p95 **0.58 ms**, trigger→committed p95 **3.29 ms** (pass-2 baseline 3.04 ms; target < 100 ms).
- **Idle** (isolated review): **0.0026 % CPU, ~3.1 wakeups/s, 23.7 MiB** (pass-2 baseline 0.021 % / ~6 / 29 MiB).
- **URL delivery:** `droppy-local://add/tray?url=…` sent via targeted `GURL` Apple Event to the scratch pid → `basket.slot0.v1` written with `/tmp/pass5-deliv.txt`; installed app untouched.
- **Finder service:** `DroppyServiceProvider` calls the same `BasketDelivery.add` (code inspection + pass-4 tests).
- **MCP stdio:** JSON-RPC transport live-verified; `tools/call` with a bad token → `-32001 Unauthorized` (token gate works; writes additionally need the interactive approval card by design).
- **Clipboard CSV:** pass-4 suite (18/18) covers quoted multiline fields, `""` escapes, CRLF, BOM.

## Still left

- PRs #43–#51 remain open; this branch supersedes them — the owner merges and closes.
- Not installed: `/Applications/Droppy Local.app` is still the pass-2 build; pass 5 ran only from `/tmp/droppy-pass5-smoke`.
- "Coming later" items unchanged (kbd-brightness HUD, Spotify queue, hosted links, widgets, PROLED, signing, paid droplets, macOS 14 translation, per-app volume).
