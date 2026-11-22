# Pass 4 — 2026-11-22

## Base and pass-3 state

- **Starting SHA:** `656ecc2204eb56bbaa2a408448621ada420c80bf` (pass-2 `main`, PR #42).
- **Pass 3 merged?** No. Pass 3 settled at 08:21 Europe/Lisbon on 2026-11-22; all eight PRs remain open and unmerged: #43 kbd-backlight docs, #44 island+pill, #45 clips+notes, #46 launcher+shortcuts, #47 browser playback, #48 capture+droplets, #49 settings+i18n, #50 integration (`pass3/plan-2026-11-22` at `5fedc97`, 767 tests, 1512 keys). Its consolidated report is `docs/quality/PASS3_REGRESSION_2026-11-22.md` on that branch — none of its 16 findings were re-fixed here; the five OPEN items below are what it recorded as left unchanged.
- **Branch/worktree:** `pass4/plan-2026-11-22` in `/Users/ops/droppy-pass4`.

## PRs opened

- #51 — Pass 4: pass-3 OPEN items closed + residual polish (open, unmerged).

## OPEN items — results

| Item | Result |
|------|--------|
| `tray-dest` | **Fixed.** `DroppyURLActionHandler.handle(.addToTray)`, `DroppyServiceProvider`, `TrackedFolders` and MCP `tray.add` all wrote `shelf.tray.v1` — dead storage since the Tray page was removed — so accepted files vanished. New `BasketDelivery` (`Views/Basket/BasketDelivery.swift`) parks files in a Basket slot chosen by `BasketSlots.choose` (visible first, then unfilled), deduped across all four slot stores. `tray.list` enumerates every slot newest-first; `tray.add` reports the real added count. User-facing "tray" copy renamed to Basket: Finder service menu (`NSServices` in `Info.plist`, `IntegrationServiceConfiguration`), MCP approval text (`AppDelegate`) and tool descriptions (`MCPToolRegistry`, `MCPServer`), Integrations and Shelf settings help, and `TrayFileTile`'s "Remove from tray". |
| `island-pointer` | **Fixed.** `vacatedAreaContains` now delegates to the inclusive `NotchPanel.pointerHolds`; the closed-pill hover checks (`NSMouseInRect` on the display frame, `compactHotZone.contains`) use `pointerHolds(margin: 0)` — both APIs drop an edge, and the pointer can rest exactly on the screen top. Pure unit tests prove the top-edge and zero-margin cases without driving the pointer. |
| `clips-csv` | **Fixed.** `csvRecords` now scans characters with quote state (including `""` escapes), splits only on unquoted newlines, normalises CRLF→LF, and skips blank records; a leading UTF-8 BOM is stripped so BOM'd exports still match their headers. |
| `settings-i18n` | **Fixed.** `SettingsRoute.localizedKeywords` resolves each route's keyword blob through `L10n.s` (16 new catalog keys, pt-PT supplied), and matching folds case and diacritics — a pt-PT search for "háptico"/"haptico" hits the Haptics row. `SettingsTransfer.importSettings` re-applies an imported `settings.language` immediately through an injectable seam (live path calls `L10n.applyOverride`; tests inject a recorder). Hard-reset copy now names what survives — accent, surface, menu icon, launch at login, sound — and keeps the notes/homework/clipboard-history reassurance. |
| `store-polish` | **Fixed.** `DropletToggleState` (`ObservableObject`) observes `UserDefaults.didChangeNotification` and reloads its key; `DropletStoreInstall` writes the default before notifying the registry, so a Store row's Install/Remove label follows out-of-band Settings › Droplets changes. |

MCP stdio replies are additionally serialized through a dedicated `writeQueue` with a full-fd `write(2)` loop — previously each handler wrote to the shared `FileHandle` directly, and `write(contentsOf:)` was observed short-writing 24,576 of ~32 KB under concurrency with no error.

## Residual findings (fixed, all test-proven)

1. **CSV BOM**: `\u{FEFF}` prefixed the first column name so headered CSVs silently failed their lookup.
2. **MCP write errors swallowed**: `FileHandle.write` failures reported nothing; the fd path now throws with errno and the server logs it.
3. **Stale "file tray" keyword**: `.liveActivities` keyword blob still named the removed Tray page.
4. **Cleaner coverage**: `CleanerAllowList` only listed `TrayCopies` while Basket protected copies live in `BasketCopies0…3`; rows now emit only for folders that exist.
5. **Basket pointer check**: `presentBasket`'s "panel already under the pointer" test used `frame.contains`, same top-edge exclusion.

Internal legacy names (`ShelfTrayStore`, `shelf.tray.v1`, `TrayFileTile`, `TrayCopies` allow-list entry) are kept deliberately — the keys and folders are on disk.

## Tests

- **Debug:** 747 tests, 1 skipped, 0 failures (729 on base + 18 in `Tests/DroppyAppTests/Pass4Tests.swift`).
- **Release:** 747 tests, 1 skipped, 0 failures.
- Zero compiler warnings in `swift build`.
- Catalog: 1508 keys, full pt-PT maintained (1492 → 1508; 13 renamed, 29 added).

## Still left

- Pass 3's PRs (#43–#50) remain unmerged — pass 4 does not depend on them and touches none of their branches.
- Nothing else from pass 3's OPEN list remains; "Coming later" items (kbd-brightness HUD, Spotify queue, hosted links, widgets, PROLED, signing, paid droplets, macOS 14 translation, per-app volume) stay blocked per plan.
