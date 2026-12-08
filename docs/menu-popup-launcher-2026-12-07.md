# Menu-bar popup launcher/utility pass — 2026-12-07

Scope: `MenuBarPopupView` launcher and utility chrome only. Command dispatch, external links, permissions, status-item lifecycle, settings defaults/registration, Shortcuts settings, Drop Recipes internals, drop tiles, receipts and Shelf were not changed.

## Isolated baseline reproduction

The baseline popup was rendered before any layout edit with `MenuBarPopupReview`: an offscreen, borderless, transparent window at `(-30000, -30000)`, synthetic notes/statistics/shortcuts/displays, injected recipe/session stores and an isolated `DroppyReview-<UUID>` preference root. No real input, foreground activation, personal data or installed app was involved.

Paired captures are preserved here:

| Fixture | Host dark before | Host light before | Host dark after | Host light after |
| --- | --- | --- | --- | --- |
| Standard | [menu-popup-standard-dark.png](evidence/menu-popup-launcher/before/menu-popup-standard-dark.png) | [menu-popup-standard-light.png](evidence/menu-popup-launcher/before/menu-popup-standard-light.png) | [menu-popup-standard-dark.png](evidence/menu-popup-launcher/after/menu-popup-standard-dark.png) | [menu-popup-standard-light.png](evidence/menu-popup-launcher/after/menu-popup-standard-light.png) |
| Long strings | [menu-popup-long-dark.png](evidence/menu-popup-launcher/before/menu-popup-long-dark.png) | [menu-popup-long-light.png](evidence/menu-popup-launcher/before/menu-popup-long-light.png) | [menu-popup-long-dark.png](evidence/menu-popup-launcher/after/menu-popup-long-dark.png) | [menu-popup-long-light.png](evidence/menu-popup-launcher/after/menu-popup-long-light.png) |

Before manifests measured all four captures at **360×419 pt**. After manifests measure the standard fixture at **360×442 pt** and the long-string fixture at **360×452 pt** in both host appearances. The additional height is the larger utility hit row plus the long note's second line; the popup width is unchanged.

## Demonstrated issues in the baseline

1. **The main launcher action had no visible object label.** Open island was only a 30×30 arrow glyph beside a visually identical settings gear. Its shortcut hint (`⌃⌥⌘D to open`) was detached at the bottom of the popup in tiny tertiary type, so the most common action read as chrome rather than as the primary action.
2. **A long pinned note collapsed aggressively.** In the long baseline fixture the note rendered as only `Finish the extended geography case-s…` on one line while the clock consumed trailing space. Standard and long fixtures had the same 419 pt height, proving that long content received no additional layout space.
3. **Status, context and utility actions shared one weak 9.5 pt tier.** Battery/CPU/memory, display count, the shortcut hint, Settings… and Quit were all tiny low-emphasis text. Settings was also duplicated as a header gear and a footer text button, while Quit — a destructive app-level action — sat adjacent at the same faint size with no hit-target padding.

The evidence warranted one grouping change: the duplicate header Settings control was consolidated into the bottom utility row. The established vertical order (header → preview → Command Center → Drop Recipes → status → utility/context) is unchanged, and Settings still precedes Quit.

## What changed

- **Open island is now explicit and primary:** a labelled `Open island` capsule with a 30 pt minimum height sits in the header. The shortcut or fallback `Open from the menu bar` is the contextual subtitle directly beneath the title rather than unrelated footer text.
- **Secondary utilities are quieter but usable:** Settings… and Quit stay in the footer, now use the shared 11 pt type scale, 28 pt minimum hit targets, clearer contrast and explicit accessibility labels (`Open settings`, `Quit Droppy Local`). Their order is unchanged.
- **Long pinned notes get a bounded second line:** the preview permits two lines with tail truncation and a fixed clock column. The complete untruncated note is exposed as the preview button's accessibility value. In the after captures the long fixture is 10 pt taller than standard rather than clipping to the same height.
- **Status/context is legible without becoming a card:** battery, CPU and memory use the shared 11 pt type scale, larger symbols, monospaced digits and a single accessibility element labelled `System status` with localized spoken values such as battery state, CPU percentage and memory use.
- **Light/dark host evidence:** the popup intentionally remains Droppy's forced-dark surface (`.preferredColorScheme(.dark)`) in both host appearances. The paired host-dark and host-light captures verify that the chrome does not depend on or regress with the host appearance; the surrounding Command Center tiles were not restyled because they are outside this pass.

## Reproduction command

Build first (the preserved after captures used `.build/release/DroppyApp`), then use a fresh empty direct child of the system temporary directory. The launch log must be redirected outside that root because isolation validation requires the root to start empty.

```sh
review_root="$(getconf DARWIN_USER_TEMP_DIR)DroppyReview-$(uuidgen)"
mkdir -m 700 "$review_root"
log="$(getconf DARWIN_USER_TEMP_DIR)droppy-menu-review.log"
DROPPY_ISOLATED_REVIEW_ROOT="$review_root" \
DROPPY_MENU_POPUP_REVIEW_DIR="$review_root/captures" \
  .build/release/DroppyApp >"$log" 2>&1
cp "$log" "$review_root/render.log"
```

The harness exits before `AppDelegate`, so no status item, hot key, permission path, real panel or foreground activation starts.

## Verification

Focused serial test coverage in `Tests/DroppyAppTests/MenuBarPopupTests.swift` checks hierarchy/order, explicit accessibility hooks, localized status strings, long-note growth, dark/light host rendering, zero action callbacks, zero settings writes and zero Drop Recipes filesystem checks during render.

Focused serial runs: **4 tests, 0 failures** for `MenuBarPopupTests`; **24 tests, 0 failures** when combined with the existing `MotionPolishTests` contract; **14 tests, 0 failures** for `LocalizationTests`. Full serial suites: debug **1,161 tests, 6 skipped, 0 failures** in 51.072 s; release **1,161 tests, 6 skipped, 0 failures** in 48.569 s. The paired after evidence above was regenerated from the final release executable. `scripts/bundle.sh release` also succeeded without installing the app, and `codesign --verify --strict` passed on the generated worktree bundle.
