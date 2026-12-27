# R6 cache, history and log bounds inventory

Generated for the current tree. "Bound" is the hard process-lifetime or on-disk ceiling, not merely a normal-use default. Every row names the eviction or invalidation rule and the behavioural test that proves it.

| Store/cache | Hard bound and eviction rule | Evidence/test |
|---|---|---|
| Clipboard entry history | default 50, Settings 10…500, hard backstop 5,000 even when `noEntryLimit` is true; oldest unpinned/non-newest evicted first | `ClipboardCaptureTests/testNoEntryLimitStillHasHardBackstop` |
| Clipboard stored bytes | default 50 MiB; user 0…1,000 MiB is clamped and 0 now means the 1,000 MiB safety backstop; oldest unpinned/non-newest evicted first | `ClipboardCaptureTests/testSizeCapOffStillHasHardByteBackstop` plus existing size-cap tests |
| Clipboard thumbnail store | 48 entries and 12 MiB; oldest/least-valuable entries evicted, in-flight decodes cancelled on forget | `ClipboardImageMemoryTests`, `ClipThumbnailStore` tests |
| `ClipArtworkMemo` | 16 screenful mirror entries, insertion-order eviction | `ClipboardImageMemoryTests` limit test |
| Clipboard file-type icons | 64 UTType keys, oldest evicted | `PerfImageMemoryTests` and hosted row/icon tests |
| Clipboard source-app badges | 64 bundle IDs, LRU plus hit/miss TTL; workspace launch/mount invalidation | `ClipAvailabilityTests` cache tests |
| Clipboard search document cache | one folded document per live clipboard item (therefore at most the hard 5,000-entry history); identity+tag keyed and rebuilt/dropped with history revisions | `ClipboardScaleBenchmarkTests`, session-soak assertions |
| Notes search index | live-note keyed; full passes evict deleted IDs and narrow passes cap stale entries at max(64, 2× live notes) | `NotesSearchIndexTests` mutation/deletion semantics and candidate-count guards |
| Font lookup (`DroppyFonts` SwiftUI + AppKit caches) | 64 distinct typeface/size/weight keys each, insertion-order eviction | `BoundedCacheTests`, `Relay10SoakAndHostileEnvTests/testLightweightSettingsControlsRespectAXStateAndBindings` |
| Black island gradient stops (`IslandFinish.stopCache`) | 16 quantized `(topInset, height)` keys, insertion-order eviction | `Relay10SoakAndHostileEnvTests/testCachedBlackGradientStopsMatchUnboundedCalculation` |
| Agent icons | 16 icon keys, insertion-order eviction | `BoundedCacheTests` |
| Agent CLI executable lookup (`AgentTerminalLauncher.cliPathCache`) | 16 `(tool, home)` keys with 30-second TTL, insertion-order eviction | `Relay10SoakAndHostileEnvTests/testAgentCLIPathCacheIsBoundedAndHonorsInvalidation` |
| Shipped droplet artwork/`NSCache` | countLimit 16, system-evicted under pressure; key space itself is the small shipped-artwork table | source invariant in `DroppyDesign.swift`; bounded-cache coverage |
| Settings cloud artwork | 12 size/seed keys, insertion-order eviction | `BoundedCacheTests`, deterministic art tests |
| Now Playing source icons | 32 source keys, insertion-order eviction | `BoundedCacheTests` |
| Now Playing queue artwork | 8 queue positions; positions no longer queued are evicted | queue artwork tests in media suites |
| Lyrics memory cache | 50 tracks LRU; raw lyric text is dropped once parsed lines exist | `MediaParityTests` and session-soak assertions |
| Lyrics disk cache | 50 track files, oldest modification evicted | `LyricsCacheStore` tests |
| Weather readings | 12 location keys with 15-minute TTL, oldest evicted | `DropletsParityATests/testWeatherCacheIsBoundedAndExpires` |
| Usage token parsed-file cache | 31-day retention plus existence/window pruning | `UsageReportTests` cache-age test |
| Session-lap parsed-file cache | 8-day retention for rolling lap windows; all-time entries released on next rolling scan | `SessionLapTests/testSessionLapCacheExpiresLogsOlderThanTheWidestStatsWindow` |
| Agent transcript digest cache | per-scan generation pruning; deleted/stale transcripts do not survive the scan that no longer needs them | session-soak digest-count assertion and AgentActivityReader tests |
| Calendar day indexes | derived only from the bounded loaded month/week range plus today's snapshot; rebuilt on range/calendar changes, not accumulated by browsing (dead `dayEventsCache`/`dayScheduleGroupsCache` removed in R12) | Calendar range/index tests |
| Settings navigation history (`SettingsModel.backStack`) | capped at 64 routes (`maximumHistoryDepth`), dropping oldest entries on push | `SettingsWindowLifecycleTests/testBackStackRemainsBoundedAcrossRepeatedNavigation` |
| Launcher result sets | 5 per group, 12 total after ranking; index input ownership is separate from result display | `LauncherTests` limit tests |
| Transform recent-batch history | 20 batches, at most 500 reports/batch, plus archive/journal byte limits | `DropRecipeHistoryTests` persistence and scale tests |
| Transform recent search display | at most 200 displayed matches | `DropRecipeRecentSearchTests` |
| Diagnostic hang/stack logs | 1 MiB/file; newest complete lines retained after truncation | `BoundedLogWriterTests` including concurrent appends |
| Validation/probe logs | isolated temporary review roots only; never process-lifetime app state | runtime probe scripts and isolated-root tests |

## Remaining interpretation

- The owner-facing clipboard "no entry limit" and byte-cap-off choices no longer mean mathematical infinity. They mean the documented hard backstops above. Normal Settings ranges are unchanged.
- `droppy.log` in the original phase wording refers to the diagnostic files the app actually writes (`hangs.log`, `hang-stacks.log`). Ordinary operational logging is unified logging (`os.Logger`), whose retention is owned by the system log store rather than the process.
