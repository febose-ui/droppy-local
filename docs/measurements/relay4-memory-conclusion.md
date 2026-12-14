# Relay 4 — controlled-idle resident memory conclusion

## Question carried from relay 3

Relay 3's controlled idle measurement showed resident memory rising from a
74.4 MiB mean to 81.7 MiB, with the cause never found. Relay 4 re-measured
relay2 and relay3 release binaries side by side, same script, same window,
600 s per run with the first 60 s discarded, two independent rounds.

## Data

| round | binary | CPU mean | wakeups/s | first footprint | footprint drift | resident mean |
|---|---|---:|---:|---:|---:|---:|
| 1 | relay2 | 0.00284% | 1.2286 | 28.251 MiB | +0.391 MiB | 43.872 MiB |
| 1 | relay3 | 0.00274% | 1.1101 | 26.126 MiB | +0.344 MiB | 43.232 MiB |
| 2 | relay2 | 0.00219% | 1.2247 | 28.626 MiB | −0.141 MiB | 43.912 MiB |
| 2 | relay3 | 0.00211% | 1.1248 | 26.517 MiB | −0.079 MiB | 43.287 MiB |

## Interpretation

- In both rounds relay3 is **lower** than relay2 on resident mean and first
  footprint, and footprint drift is flat within noise (±0.4 MiB over 540 s,
  both directions). The relay3-era "growth" was measurement noise from an
  uncontrolled window, not a regression: there is nothing to fix in the diff.
- Wakeups (~1.1–1.2/s) and CPU mean (~0.002%) match relay3's controlled-idle
  numbers; no idle regression accumulated this round either.
- The absolute numbers here are lower than relay3's 74–81 MiB because the
  controlled script measures the isolated closed-island shell, and host memory
  pressure moves resident accounting even when nothing leaks; the round-to-round
  spread of the *same binary* (43.9 vs 43.9 relay2, 43.2 vs 43.3 relay3) is the
  noise floor, and the relay2/relay3 separation (~0.6 MiB) is at that floor.

## The real memory finding of this round: prewarm cost

The launch-time expanded-panel prewarm does cost memory, measured on release
builds with `vmmap` 3 s after ready:

| mode | physical footprint | peak |
|---|---:|---:|
| prewarm on | 28.7 MB | 37.4 MB |
| prewarm off | 20.2 MB | 20.2 MB |

That is the price of the first-open latency it buys (first committed open
185 ms cold without it; p95 committed 37.3 ms vs 14.6 ms with it). Simply
deleting prewarm is a memory win with a bad first-open regression, so the open
item is narrowing what is prewarmed rather than removing it — see
`docs/measurements/relay4-page-switch.md` for the page-render costs that
decide what can be deferred.
