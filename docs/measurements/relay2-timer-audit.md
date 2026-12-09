# Relay 2 timer audit

Inventory command: `rg 'Timer\.scheduledTimer|Timer\(|Timer\.publish|asyncAfter|BackgroundTicker' Sources/DroppyApp`.

Findings after the pass:

- `NotchHUDView` no longer uses a fixed five-second `Timer.publish` while the island is closed. Calendar refresh now uses a cancellable adaptive `.task`: five seconds while expanded, sixty seconds for the collapsed pill's next-entry state.
- `NotchPanel` one-shot collapse/open/height delays are `DispatchWorkItem`s and are cancelled when superseded.
- Menu dismissal, screenshot notices, live-activity expiry, undo windows and review helpers use scoped one-shot work items or tasks.
- Clipboard capture uses a background one-second tick because the pasteboard has no change notification; it is feature-level, not view visibility. Clipboard sync uses a 60-second background ticker only when sync is enabled.
- Live-activity hardware watchers are created only while their individual Live Activity setting is enabled and are cancelled when disabled.
- Now Playing uses adaptive polling: no timer without a source unless browser watching is enabled, slower while paused, faster only while playing and watched.
- Droplet timers are owned by active droplets; review/probe timers are isolated review paths rather than normal idle app behavior.

Remaining accepted exception: `CommandCenterPerfReview` has a 60 fps timer, but that file is an opt-in measurement harness, not production UI.
