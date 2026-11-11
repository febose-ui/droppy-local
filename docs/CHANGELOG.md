# Release notes

## Unreleased — after 1.0.0

- Turning off clipboard sync cancels queued work and ignores old downloads. A file write already in progress can still finish.
- System statistics refresh in the background and ignore late results. Network rates stay sensible when the system clock changes.
- Countdown timers accept safe durations up to 24 hours, show the remaining second correctly, and use fewer timer wakeups. Invalid lyric timestamps are ignored.
- Tray cleanup only removes private copy directories inside its own storage folder. Repeated files in one drop appear once.
- Invalid settings imports are rejected before any settings change.
- About now explains manual updates, optional iCloud sync and optional lyrics lookup. Inactive update and install-counter switches have been removed.
- Shared media controls have spoken labels and an adjustable playback position. Decorative waveforms and shared press effects respect Reduce Motion.

This is a local development build with an ad-hoc signature. Developer ID signing, notarization and automatic app updates are not configured. Existing installations are updated manually; this work does not replace the installed app. See GAP_ANALYSIS.md for remaining features and validation limits.

Pending PRs: isolated offscreen app-shell review; native Quick Look and sharing for tray/file clips, with Space-to-preview on focused tray drag surfaces.
