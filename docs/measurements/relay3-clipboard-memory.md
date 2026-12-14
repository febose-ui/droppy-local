# Relay 3 clipboard memory and row reuse — 2026-12-09

Scope: image clips in the Clips card grid and rows in the Classic list.

## Before

A temporary probe on the pre-change code retained 24 real 2400×1600 clip thumbnails decoded through the old card path. `ClipArtwork.cardPixels` was 1280 (much larger than the roughly 140pt card needs) and every card owned its decode independently.

- `CLIP_IMAGE_MEMORY_BEFORE paths=24 cardPixels=1280 peak_increase_mib=74.8` (`/tmp/clipboard-memory-before.log`).

## After

- `ClipArtwork.cardPixels` is 448, enough for a roughly 140pt card at 3x with headroom.
- `ImageDownsampler.image(atPath:)` streams from a `CGImageSource` URL instead of reading the whole file into `Data` first.
- `ClipThumbnailStore` deduplicates simultaneous loads, keys entries by path + size + modification stamp, and bounds retained thumbnails to 12 MiB / 48 entries. Full images are still read only for an explicit copy/paste action.
- `CLIP_IMAGE_MEMORY_AFTER history=5000 unique=36 cardPixels=448 cache_entries=23 cache_bytes=12323584 completed_loads=36 peak_increase_mib=19.6` on a service containing 5,000 image clips.
- Simultaneous loads of one file decode once; rewriting the file changes its stamp and refreshes the thumbnail.

## Row proof

`ClipRowRender` is an `Equatable` row shell keyed by everything that can affect a row. A hosted offscreen Classic list built 8 visible rows, inserted one newest clip, and rebuilt zero existing rows:

- `CLIP_ROW_INSERT_PROOF initially_visible=8 rebuilt_existing=0 inserted_builds=1 total_builds=1`.

Focused verification: `ClipboardImageMemoryTests`, `ClipboardRowReuseTests`, `ClipboardScaleBenchmarkTests`, and the existing display-size artwork test all pass.
