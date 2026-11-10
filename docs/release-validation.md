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
