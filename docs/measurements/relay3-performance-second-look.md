# Relay 3 performance second look — 2026-12-09

## Island open

Measured after the relay 3 changes with `scripts/probe-open-latency.py`, 50 observed opens at 0.25 s cadence through the real `toggleIsland` path in an explicitly opted-in isolated offscreen release app (`DROPPY_OPEN_PROBE_ISOLATED=1`). Artifact: `docs/measurements/open-latency-relay3-isolated.json`.

- trigger → `island-opened`: n=50, p50 **1.10 ms**, p95 **3.14 ms**, max 97.72 ms (cold first open)
- trigger → `island-open-committed`: n=50, p50 **6.06 ms**, p95 **7.89 ms**, max 120.10 ms (cold first commit)

Scope: isolated offscreen release shell; IPC transit and WindowServer compositing are excluded. This is not directly comparable with the older non-isolated scratch-bundle baseline, but it uses the real panel path and passes the 100 ms target by a wide margin.

## Clipboard search

Before changing the cache key, the focused debug benchmark measured:

- `CLIP_SEARCH_5000_BENCH thirty_distinct_passes_ms=742.754` (budget failure: over 500 ms)
- `CLIP_REPEAT_READ_BENCH thousand_bodies_ms=18.361`
- `CLIP_SEARCH_1200_BENCH hundred_passes_ms=12.420`

The slowest real hotspot was not folding text; it was rehashing every searchable string, detail and file-path array to look up an already-folded document on each distinct search. Since text/detail/file paths are immutable for a clip identity and only the tag is editable, the cache key is now `(id, tag)`.

After the change, same focused benchmark:

- `CLIP_SEARCH_5000_BENCH thirty_distinct_passes_ms=363.574` (**-379.180 ms, -51.0%**)
- `CLIP_REPEAT_READ_BENCH thousand_bodies_ms=10.862` (**-40.8%**)
- `CLIP_SEARCH_1200_BENCH hundred_passes_ms=10.056` (**-19.0%**)

Final full debug-suite confirmation: 5000-clip distinct passes **360.523 ms**, repeat reads **10.735 ms**, 1200-clip passes **6.989 ms**. These are focused harness numbers, not whole-app latency claims.

## Page switching

No existing measurement script exposes a page-switch trigger. The open-latency probe can only toggle the island; isolated review routes render fixed pages, and the pager state is private SwiftUI state inside `NotchHUDView`. I did not invent a visible/non-isolated measurement or add production-only surface area just for this number. This submeasurement is therefore honestly blocked on a dedicated safe page-switch probe seam. Nearby render evidence from the final debug suite: `DROP_FILES_RENDER` 500 rows initial 59.98 ms after warm-up shapes, `CLIP_AVAIL_AFTER listRenderScroll=110.1 ms`, and `CLIP_ICON_AFTER render=71.1 ms`; these are existing focused render harnesses, not page-switch timings.
