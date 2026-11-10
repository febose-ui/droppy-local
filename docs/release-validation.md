# Droppy Local 1.0.0 validation

Validation machine: macOS, Apple Silicon; 2026-11-10. All changes target the local clone.

## 1. Installation and isolation

- The official app was not found in /Applications, ~/Applications or Spotlight. Its existing preference plist is fingerprinted before/after; it is never written by this pass. Actual simultaneous operation with the official app cannot be confirmed on this machine.
- Removed automatic reads/imports from the official preferences at normal launch. Local preferences retain `local.febose.droppy`.
- New default shortcuts: Control–Option–Command D (island), P (player), Space (clipboard). Existing explicitly saved user shortcuts remain customizable; refused registrations are recorded by the validation launch.
- Login service registration is restricted to the local bundle ID and uses its own SMAppService.mainApp. Validation does not toggle login items.
- T3 reads SQLite in read-only mode including WAL updates; the cache tracks WAL modification dates. The pill shows the requested task rather than generic tool activity.

Further results are appended after each item.

Item 1 results: release installed at `/Applications/Droppy Local.app`; all three clone shortcuts registered without refusal, login item disabled. Live source inspection initially counted the same T3/Codex run twice; native-thread deduplication now correctly reports one T3 run (Claude Code and Grok Bot have no active local runs). T3 now reads the current user message. Protected tray copies also wait for startup cleanup, fixing a deletion race exposed by tests. Debug/release: 125 tests each, 0 failures; release bundle built. Official preference fingerprint unchanged. Simultaneous official-app operation remains untested because its app bundle is absent.

## 2. Idle measurement and tuning

Three-minute runs, five-second intervals, release app at /Applications, pill closed, one active T3 logical session; no compilation or GUI exercise during the samples. CPU is percent of one core; memory is physical footprint. Interrupt and package-idle wakeups come from proc_pid_rusage, not context-switch counts. Child subprocess CPU is not included. Raw billed-energy counters have unspecified units and are not Energy Impact.

- idle-before.csv: 36 samples / 180.125s; cpu_percent=0.0458, interrupt_wakeups_s=14.2899, package_idle_wakeups_s=1.4488, footprint_mib=33.8256.
- idle-after-first.csv: 36 samples / 180.121s; cpu_percent=0.0293, interrupt_wakeups_s=13.7142, package_idle_wakeups_s=2.3876, footprint_mib=30.1645.
- idle-after.csv: 36 samples / 180.132s; cpu_percent=0.0188, interrupt_wakeups_s=7.6110, package_idle_wakeups_s=1.3155, footprint_mib=31.9960.

Changes: Basket uses mouse-event monitors instead of a 4 Hz idle poll (2s fallback only if global monitoring fails); Caps Lock retains immediate event handling with a 2s permission-independent fallback; pointer fallback 30s; hidden stats 60s; background agents 10s working/30s idle, empty Grok provider 60s, with immediate refresh when its page opens. Clipboard retains its public-API 1s poll. App Nap remains enabled when no active holder needs it. Debug/release tests: 125/125 each; release bundle succeeded.

Energy Impact unavailable: powermetrics requires root and sudo -n requires a password. Activity Monitor’s window was intermittently unavailable to the UI provider; no stable Energy Impact number was captured. No substitute score is invented.
