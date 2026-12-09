# Artwork memory bounds — relay 4, item 8

Peak decoded memory the now-playing artwork paths can hold, enforced by
`NowPlayingArtworkMemoryTests` with noisy worst-case PNG fixtures (noise
defeats compression, so decode cost is honest).

| What | Pixels | Bytes | Versus undownsampled |
| --- | --- | --- | --- |
| One Playing Next row | ≤ 96 x 96 | ≤ 36,864 (36 KB) | 2400px fixture would be 23 MB — 625x |
| Main track artwork | ≤ 640 x 640 | ≤ 1,638,400 (1.56 MiB) | 3000px fixture would be 36 MB — 22x |
| Whole queue cache | `queueArtworkLimit` (8) rows | ≤ 294,912 (288 KB) | — |
| **Service peak** | main + full queue cache | **≤ 1,933,312 (< 2 MiB)** | — |

Bounds that make this true:

- `ImageDownsampler` decodes through ImageIO's thumbnailer with
  `kCGImageSourceShouldCache: false`, so the original-resolution bitmap never
  exists in this process — the tests assert decoded dimensions and bytes, not
  just API usage.
- Queue artwork is keyed by playlist position and hard-capped at
  `queueArtworkLimit` entries. `evictExcessQueueArtwork` drops positions that
  are no longer in the queue unconditionally (they can never render), then the
  furthest upcoming positions. Before the cap existed the bound was only
  implicit in the queue length; the eviction test seeds 20 positions and
  proves the survivors.
- The main image is a single `@Published` replacement — the old decode is
  released when the new one lands, and loads are revision-guarded so a stale
  fetch cannot resurrect it.
