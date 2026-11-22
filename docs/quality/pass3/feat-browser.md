# Pass 3: browser playback metadata (consent-gated, best effort)

## Outcome

There **is** a acceptable public path for a narrow version of this feature, so it
was built: Safari and Chromium-family browsers expose the front tab's title and
address through their regular AppleScript dictionaries. Droppy reads those two
properties through the existing `MediaScriptRunner` (the same `osascript`
process used for Music/Spotify) and turns only a small allowlist of music tab
titles into track metadata. It does **not** read playback state, progress,
queue or artwork, and it does not claim to.

The feature is off by default (`settings.live.browserNowPlaying`), only probes
the browser that is currently frontmost, and is strictly lower priority than
Music/Spotify. Consent state is shown in Settings but never requested by this
work.

## What was tried, and the evidence

### 1. Public AppleScript dictionaries (used)

Two scripts were compiled — not executed — with `osacompile`, which resolves
the `tell application` terminology without sending any Apple Event:

```applescript
-- Safari
tell application "Safari"
    if (count of documents) is 0 then return ""
    set t to name of front document
    set u to URL of front document
    return t & "|||" & u
end tell
```

```applescript
-- Chromium family (Brave shown; Chrome/Edge/Vivaldi use their own app name)
tell application "Brave Browser"
    if (count of windows) is 0 then return ""
    set t to title of active tab of front window
    set u to URL of active tab of front window
    return t & "|||" & u
end tell
```

Both compiled successfully (`osacompile -o …`, no prompt, no browser
scripted). These are standard dictionary properties, so no helper, extension
or private framework is needed. The generated script text is asserted by unit
tests (`testSafariScriptUsesFrontDocumentAndNoJavaScript`,
`testChromiumScriptUsesActiveTabOfFrontWindow`).

On this Mac: Safari is `com.apple.Safari`, Brave is `com.brave.Browser`;
Google Chrome is **not** installed. The registry still carries Chrome, Edge and
Vivaldi bundle IDs/script names because they use the same Chromium dictionary.

### 2. Rejected paths

- **`do JavaScript`** — Safari requires a Developer-menu toggle and this build
  refuses to rely on it; it is also executing page code, not reading metadata.
  Explicitly out of scope and never emitted by the generated script.
- **MediaRemote** — private framework. Would give real playback state but is
  not a public API; no use here. The old "Coming later — no public API" label
  was corrected because a narrow public path does exist.
- **Firefox and everything else** — no public front-tab Apple Events
  dictionary that exposes title/URL. `org.mozilla.firefox` is deliberately
  absent from the registry and the Settings footnote says so.
- **All tabs / background browsers** — probing every running browser would
  script apps the user is not looking at. Only `frontmostApplication` is
  probed, so a background YouTube tab yields no source.

### 3. Consent introspection (non-prompting)

`BrowserAutomation.status` calls
`AEDeterminePermissionToAutomateTarget(..., askIfNeeded: false)` via
`CoreServices`. Codes are mapped honestly: `0` → authorized,
`-1743` → not determined, `-1744` → denied, anything else → unknown. This call
only reports state; it cannot show a consent prompt. It was type-checked in
isolation and is never invoked by the tests — the Settings view accepts
injected statuses so a review or test never touches a browser.

`Info.plist` already had `NSAppleEventsUsageDescription`; its text was updated
to state that the front tab's title **and** address are read only when Browser
playback is on. Settings has a toggle plus one row per installed supported
browser; "Open" reveals `Privacy_Automation` and nothing else.

### 4. Metadata parsing

`BrowserMetadataParser` is pure code: an explicit host allowlist
(`music.youtube.com`, `youtube.com`/`www`/`m`, `youtu.be`), stripping of the
browser's `" - YouTube"`/`" - YouTube Music"` suffix and of bracketed
annotations whose words are all known annotation terms (so `(Official Audio)`
goes but `(feat. Drake)` stays), then:

- `Song · Artist` (YouTube Music) → title/artist, **high** confidence;
- `Artist - Title` (also en/em dash) → artist/title, **medium** confidence;

No separator or unknown host returns `nil`. A generic tab title ("YouTube",
"Home - YouTube") returns `nil`. The card shows a line naming the site and
whether the split was "clear" or a "best guess" so a guessed split is never
presented as verified metadata.

## Live-tested vs unit-tested

- **Live-tested: none.** No Automation consent was granted, no running browser
  was scripted, no pointer or keyboard was driven. AppleScript delivery against
  a real Safari/Brave tab remains **unverified**; this is stated in the code
  comment on `BrowserNowPlaying` and here.
- **Compile-only evidence:** both scripts pass `osacompile`. That proves the
  terminology exists, not that a permission-granted read returns the expected
  text.
- **Unit-tested:** 19 tests in `BrowserNowPlayingTests` cover site allowlist,
  title parsing (both conventions, annotations, featuring, generic titles),
  script text, reply parsing, registry, consent copy, default-off key, gating
  (disabled feature, non-browser front app), source priority (Music wins, the
  browser probe is skipped), clearing when a tab stops matching, and that
  transport commands never target a browser.
- **Full suite:** `swift test` — 748 tests, 1 skipped, 0 failures;
  `swift test -c release` — 748 tests, 1 skipped, 0 failures.

## Remaining honesty limits

- A tab title is not Now Playing state. Play/pause, elapsed time, duration,
  volume and artwork are not read; `isPlaying` is false, progress is zeroed and
  transport commands are refused for browser sources.
- The `Artist - Title` form is ambiguous in the wild (many uploads use the
  reverse order). It is labelled "best guess" rather than asserted.
- Only the frontmost supported browser is read. A browser playing in the
  background produces no source, by design.
- Only the small YouTube/YouTube Music allowlist produces metadata; every
  other site stays "Nothing playing".
- Consent is per target app. A "not determined" state is shown honestly and
  Droppy does not ask on its own; the user must allow it in System Settings.
- A tab change is discovered by a 5s poll (no browser change notification), so
  metadata can lag by up to about five seconds.
- Chromium support is written for the family dictionary but only Brave was
  confirmed installed here; Chrome/Edge/Vivaldi are unit-tested as script text
  and bundle IDs only, not live.

## Files

- New: `Sources/DroppyApp/Services/Media/BrowserMetadataParser.swift`,
  `Sources/DroppyApp/Services/Media/BrowserNowPlaying.swift`,
  `Sources/DroppyApp/Views/Settings/BrowserPlaybackSettings.swift`,
  `Tests/DroppyAppTests/BrowserNowPlayingTests.swift`.
- Minimal edits: `NowPlayingService.swift` (one injected source, fallback only
  when neither Music nor Spotify is running, browser-aware icon and polling,
  transport guard), `MediaSourceSupport.swift` (honest label),
  `SettingsLiveActivitiesPane.swift` (section), `IslandMusicPanel.swift`
  (honest detail line), `Info.plist`, `MediaParityTests.swift`.
