# Lock-style Now Playing, lyrics and lid-closed awake — 2026-11-27

macOS does not provide a public API for drawing on the secure lock screen; repository parity notes already identified private SkyLight APIs as the only route to true lock-screen integration. This feature therefore implements a full-screen **lock-style Now Playing surface** rather than falsely claiming system lock-screen modification.

What is included:

- `⌃⌥⌘ L` toggles a full-screen floating Now Playing view with large artwork, transport controls and click-to-seek progress;
- synced Lyrics lines from the existing lrclib-backed Lyrics droplet scroll with the track; clicking any line seeks to its timestamp. Plain/estimated lyrics keep the honest “Unsynced” badge;
- a separate lid-closed stay-awake assertion has a clear on/off indicator. It auto-turns-off below 25% battery while unplugged and says why. Ordinary Stay Awake remains separate;
- Settings → Lock screen now has functional controls for the surface and lid-closed mode, plus explicit wording that secure-lock integration is unavailable publicly. Thermal behaviour cannot be enforced through a suitable public API and remains owner-validated.

Tests cover the battery safety rule, explicit indicator copy, and shortcut registration.
