# Floating file tray — 2026-11-27

The existing Basket is the floating tray rather than a second tray implementation. This pass adds the missing file-tray workflow:

- tapping a tile now toggles selection; several files can be selected together, with a visible check and selection count;
- the tray action strip offers **Zip**, **Unzip** and **Pack**. Zip/unzip use the existing system-tool `ArchiveService`; Pack copies the selection into a freshly numbered `Droppy Files` folder. Outputs are added back to the tray and never overwrite inputs or remove originals;
- `BasketPanel.presentUnfolding` opens the floating tray from a small frame beneath the notch and `BasketController.presentFromNotch` is the entry-point implementation for notch-originated presentation. Reduce Motion uses the ordinary instant presentation;
- shake-created baskets continue to appear at the pointer, preserving the existing mid-drag workflow.

Tests cover copy-not-move packing, filename collision numbering, honest non-zip rejection, and the pure unfold start geometry.
