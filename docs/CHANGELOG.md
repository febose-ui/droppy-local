# Release notes

## Unreleased — after 1.0.0

- Turning off clipboard sync cancels queued work and ignores old downloads. A file write already in progress can still finish.
- System statistics refresh in the background and ignore late results. Network rates stay sensible when the system clock changes.
- Countdown timers accept safe durations up to 24 hours, show the remaining second correctly, and use fewer timer wakeups. Invalid lyric timestamps are ignored.
- Tray cleanup only removes private copy directories inside its own storage folder. Repeated files in one drop appear once.
- Invalid settings imports are rejected before any settings change.
- About now explains manual updates, optional iCloud sync and optional lyrics lookup. Inactive update and install-counter switches have been removed.
- Shared media controls have spoken labels and an adjustable playback position. Decorative waveforms and shared press effects respect Reduce Motion.
- Copying several files in Finder makes one clip. Copying it again or dragging it out brings back every file. Repeated files in one copy appear once.
- A clip with a missing file will not copy a partial set of files to the clipboard; it shows a notice that a file is missing.
- Dropping a file that is already in Clips keeps its pin, favorite and label.
- Clips and the notch have spoken labels on their buttons and cards, and the notch has clearer text contrast, fuller Home and empty pages, and a step timeline.
- Meeting links copied to Clips have an explicit Join action in their menu.
- Settings now says "Coming later" for the lock-screen player, per-app volume sliders and Wi-Fi network names instead of showing switches that do nothing.
- Scrutinising a screenshot no longer stalls the notch: folder scanning and image decoding happen away from the main thread.
- Optional diagnostics can capture what the main thread was doing during a stall (off by default; see docs/hang-analysis.md).
- Six Droplet Store entries now have detail sheets. AI Stats shows local agent time, step-ins and commits; Stocks & Crypto shows NVDA, GOOGL, BTC and ETH from public endpoints, off until you switch it on; Audio Control lets you switch the system output device; Thaw hides Droppy's own menu bar icons; DockDoor lists open windows; LocalSend opens Clips where "Nearby share" uses AirDrop. Per-app volume sliders, hiding other apps' menu bar icons, Dock-hover previews and the LocalSend peer protocol need private APIs or a whole new protocol, so those sheets say "not in this build" instead of pretending.

This is a local development build with an ad-hoc signature. Developer ID signing, notarization and automatic app updates are not configured. Existing installations are updated manually; this work does not replace the installed app. See GAP_ANALYSIS.md for remaining features and validation limits.

Pending PRs: isolated offscreen app-shell review; native Quick Look and sharing for tray/file clips, with Space-to-preview on focused tray drag surfaces.
