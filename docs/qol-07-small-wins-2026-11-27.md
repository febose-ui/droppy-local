# Small wins — 2026-11-27

- **What’s new:** the app compares `CFBundleShortVersionString+CFBundleVersion` with the last seen value and opens a short local sheet after an update. It is local-only and dismisses with Continue.
- **Undo clear:** Clipboard “clear all” and manual tray clears now have a 20-second undo window. Owned clipboard images and private tray copies are not deleted until undo expires; restoring keeps anything added after the clear. Undo controls appear in the Clipboard header and tray header, and tray undo is ⌘Z.
- **Tray keyboard shortcuts:** selection actions are keyboard-driven while visible: ⇧⌘S copy local link, ⇧⌘Z zip, ⇧⌘U unzip, ⇧⌘P pack, Esc clear selection, ⌘W clear/close tray. These are shortcuts for the tray's batch/window actions; per-file pin/remove remain pointer/context-menu actions because every tile cannot usefully own the same key.

Tests cover update versioning, clipboard undo with pinned preservation, and tray undo.
