# Relay 4 baseline measurements — 2026-12-09

Branch `relay4/droppy-dec09`, starting at relay3 head `4557b6780`. These numbers were recorded before production source edits. The host had another Swift compile active for part of the test/launch window, so the noisy launch and debug-benchmark figures are marked rather than overclaimed.

## Gates

- `swift build -c release`: passed in 254.75 s, **0 warnings** (`/tmp/relay4-baseline-release-build.log`); binary SHA-256 `b8c3de0d7d8c662774ac83968d859f57f00cbc7027726bdd5be6145bace0ef01`.
- `scripts/bundle.sh release`: passed; incremental build 0.63 s, **0 warnings**, `build/Droppy Local.app` created (`/tmp/relay4-baseline-bundle.log`).
- `swift test` (debug): **1,321 tests, 11 skipped, 1 failure** in 233.841 s. The only failure was `ClipboardScaleBenchmarkTests.testSearchOverFiveThousandClipsAndRepeatedReadsStayInsideBudget`: 600.108 ms against the 500 ms budget while another Swift compile was active. A focused rerun under the same external load took 645.452 ms. Relay3 recorded 360.523 ms in its final quiet debug suite, so this is treated as a noisy baseline and will be rerun in a quieter window (`/tmp/relay4-baseline-debug-test.log`).
- `swift test -c release`: **1,321 tests, 11 skipped, 1 failure** in 236.315 s. The sole failure was the same clipboard scale benchmark, 808.470 ms against the 500 ms budget while the machine was still heavily loaded (`/tmp/relay4-baseline-release-test.log`).
- Offscreen snapshot baseline: **61 PNGs** in `docs/snapshots/relay4/before-all/`.

## Launch and controlled idle

- Isolated launch probe: startup-ready **84.581 ms** (n=1), cold/noisy and not comparable with relay3's quiet 35 ms figure (`docs/measurements/launch-relay4-baseline.json`).
- Controlled idle round 1, relay2 and relay3 release binaries running side by side in isolated closed-island shells, 600 s each, first 60 s discarded:

| process | CPU mean | wakeups/s | package idle/s | footprint first | drift | resident mean | valid |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| relay2/f25c50578 round 1 | 0.00284% | 1.2286 | 0.0000 | 28.251 MiB | +0.391 MiB | 43.872 MiB | True |
| relay3/4557b6780 round 1 | 0.00274% | 1.1101 | 0.0000 | 26.126 MiB | +0.344 MiB | 43.232 MiB | True |

Two simultaneous rounds now contradict the relay3 +7 MiB resident-memory conclusion:

| round | relay2 resident mean | relay3 resident mean | relay3 − relay2 | relay2 footprint drift | relay3 footprint drift |
| --- | ---: | ---: | ---: | ---: | ---: |
| 1 | 43.872 MiB | 43.232 MiB | **−0.640 MiB** | +0.391 MiB | +0.344 MiB |
| 2 | 43.912 MiB | 43.287 MiB | **−0.625 MiB** | −0.141 MiB | −0.079 MiB |

Thus the alleged relay3 regression was not reproduced when both heads were measured in the same quiet window. The controlled-idle process is also extremely cheap in both rounds: CPU 0.00211–0.00284%, package idle wakeups 0/s.

## Noise control rerun

After the external compile finished, the focused debug benchmark passed unchanged at **369.065 ms** for 30 distinct 5,000-clip searches and **11.255 ms** for 1,000 repeated body-style reads (`/tmp/relay4-clipboard-quiet-rerun.log`). This confirms the baseline-suite failures were host-load measurement artifacts, not a relay4 code regression.

## Memory probe relevant to item 2

- Three-launch early RSS probe of this baseline binary (3 s after ready): default prewarm mean 92.58 MiB, explicit prewarm mean 95.79 MiB, prewarm disabled mean 78.34 MiB. This identifies the launch-time expanded-panel prewarm as the largest controllable resident-memory cost found so far; open-latency impact must be measured before changing it.
