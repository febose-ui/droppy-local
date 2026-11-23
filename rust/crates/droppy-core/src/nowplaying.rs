//! `NowPlayingService` + `BrowserMetadataParser`/`BrowserRegistry` +
//! `MediaSourceSupport` + `BrowserAutomation` — the media-card state
//! machine and every pure string/parser around it. Process runs
//! (`MediaScriptRunner`), timers, workspace notifications and images stay
//! shell seams.

use std::collections::HashSet;

/// `QueuedTrack` — `id` is the track's position in the current playlist.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct QueuedTrack {
    pub id: i64,
    pub name: String,
    pub artist: String,
}

/// `NowPlayingService`'s published state — one value per `@Published`
/// field (images/NSColor tints stay shell-side; `artwork_key` stands in
/// for the track identity they key on).
#[derive(Debug, Default)]
pub struct NowPlayingCore {
    pub track_name: String,
    pub artist_name: String,
    pub is_playing: bool,
    pub source: Option<String>,
    pub elapsed: f64,
    pub duration: f64,
    pub volume: f64,
    pub error_message: Option<String>,
    /// `scriptFailure` — set through `script_failed`, cleared on success.
    pub script_failed: bool,
    pub artwork_key: Option<String>,
    pub up_next: Vec<QueuedTrack>,
    pub up_next_note: Option<String>,
    pub queue_detail: Option<String>,
    pub browser_detail: Option<String>,
    /// `watchers` — views showing the scrubber register a key here.
    watchers: HashSet<String>,
    /// `volumeUpdateTask != nil` — the debounce is pending.
    pub volume_task_active: bool,
}

impl NowPlayingCore {
    pub fn new() -> Self {
        Self {
            track_name: "Nothing playing".to_string(),
            artist_name: "Open Music or Spotify".to_string(),
            volume: 0.5,
            ..Self::default()
        }
    }

    /// `pollInterval(hasSource:isPlaying:watched:)` — 30 s idle, 15 s
    /// paused, 1.5 s with a visible scrubber, 8 s playing unseen.
    pub fn poll_interval(has_source: bool, is_playing: bool, watched: bool) -> f64 {
        if !has_source {
            return 30.0;
        }
        if !is_playing {
            return 15.0;
        }
        if watched {
            1.5
        } else {
            8.0
        }
    }

    /// `setWatched(_:_:)` — returns true when the watchers set flipped
    /// between empty/non-empty (the edge that triggers adjustPolling and,
    /// on watch, an immediate refresh).
    pub fn set_watched(&mut self, key: &str, watched: bool) -> bool {
        let before = self.watchers.is_empty();
        if watched {
            self.watchers.insert(key.to_string());
        } else {
            self.watchers.remove(key);
        }
        before != self.watchers.is_empty()
    }

    pub fn is_watched(&self) -> bool {
        !self.watchers.is_empty()
    }

    /// `adjustPolling` — returns the interval the shell should schedule,
    /// or None to stop polling entirely. The 0.1 threshold keeps equal
    /// intervals from churning timers. `browser_enabled` covers the
    /// no-source slow tick; `browser_source` is the current-source check.
    pub fn adjusted_poll_interval(
        &self,
        browser_enabled: bool,
        scheduled: Option<f64>,
    ) -> Option<f64> {
        let Some(source) = &self.source else {
            // No player: a browser tab can start any time, so keep the slow
            // 5 s tick only while the opt-in source is on.
            return if browser_enabled { Some(5.0) } else { None };
        };
        let mut next = Self::poll_interval(true, self.is_playing, self.is_watched());
        if BrowserRegistry::is_browser_source(source) {
            next = 5.0;
        }
        match scheduled {
            Some(current) if (next - current).abs() <= 0.1 => Some(current),
            _ => Some(next),
        }
    }

    /// `progress` — elapsed/duration clamped to 0…1.
    pub fn progress(&self) -> f64 {
        if self.duration <= 0.0 {
            return 0.0;
        }
        (self.elapsed / self.duration).clamp(0.0, 1.0)
    }

    /// `seconds(_:)` — comma decimals parse; non-finite or unparseable
    /// is 0; negative clamps to 0.
    pub fn seconds(text: &str) -> f64 {
        let normalized = text.replace(',', ".");
        match normalized.parse::<f64>() {
            Ok(v) if v.is_finite() => v.max(0.0),
            _ => 0.0,
        }
    }

    /// `reportsPlaying(_:)` — part 3 lowercased is exactly "playing".
    pub fn reports_playing(output: Option<&str>) -> bool {
        let Some(output) = output else { return false };
        let parts: Vec<&str> = output.split("|||").collect();
        parts.len() >= 3 && parts[2].eq_ignore_ascii_case("playing")
    }

    /// `apply(_:from:revision:)` — the field update after `poll` picks a
    /// reply. `has_volume_task` stands in for `volumeUpdateTask != nil`:
    /// a debounce in flight keeps the script-reported volume out.
    pub fn apply(&mut self, output: Option<&str>, app: &str, has_volume_task: bool) {
        let Some(output) = output.filter(|o| !o.is_empty()) else {
            self.clear_track(Some(app));
            return;
        };
        let parts: Vec<&str> = output.split("|||").collect();
        if parts.len() != 5 && parts.len() != 6 {
            self.clear_track(Some(app));
            return;
        }
        if parts.len() == 6 && !has_volume_task {
            let volume = (Self::seconds(parts[5]) / 100.0).min(1.0);
            self.volume = volume;
        }
        let raw_duration = Self::seconds(parts[4]);
        self.source = Some(app.to_string());
        self.track_name = parts[0].to_string();
        self.artist_name = parts[1].to_string();
        self.is_playing = parts[2].eq_ignore_ascii_case("playing");
        self.elapsed = Self::seconds(parts[3]);
        // Spotify reports duration in milliseconds, Music in seconds.
        self.duration = if app == "Spotify" {
            raw_duration / 1000.0
        } else {
            raw_duration
        };
        self.error_message = None;
        self.browser_detail = None;

        let key = format!("{app}|{}|{}", parts[0], parts[1]);
        if self.artwork_key.as_deref() != Some(key.as_str()) {
            self.artwork_key = Some(key);
            // `loadArtwork` (URL fetch / temp-file read) is a shell seam.
        }
    }

    /// `clearTrack(source:)` — back to the empty card. A source *change*
    /// (not just a clear) cancels a pending volume debounce and keeps a
    /// script failure showing only when there is still a source.
    /// Returns whether the shell should cancel its volume task.
    pub fn clear_track(&mut self, source: Option<&str>) -> bool {
        let cancel_volume = self.source.as_deref() != source;
        if cancel_volume {
            self.volume_task_active = false;
        }
        self.source = source.map(str::to_string);
        self.is_playing = false;
        self.track_name = "Nothing playing".to_string();
        self.artist_name = "Open Music or Spotify".to_string();
        self.elapsed = 0.0;
        self.duration = 0.0;
        self.artwork_key = None;
        self.browser_detail = None;
        if source.is_none() {
            self.error_message = None;
            self.script_failed = false;
        }
        cancel_volume
    }

    /// `applyBrowser(_:)` — a tab title cannot tell play/pause, position,
    /// duration or volume.
    pub fn apply_browser(&mut self, candidate: &BrowserCandidate) {
        self.source = Some(candidate.source.clone());
        self.track_name = candidate.title.clone();
        self.artist_name = candidate.artist.clone();
        self.is_playing = false;
        self.elapsed = 0.0;
        self.duration = 0.0;
        self.artwork_key = None;
        self.error_message = None;
        self.script_failed = false;
        self.browser_detail = Some(BrowserMetadataParser::detail(candidate));
        self.set_queue(
            Vec::new(),
            Some("Browser tabs don't share what's next"),
            Some(MediaSourceSupport::GENERIC_QUEUE_DETAIL),
        );
    }

    /// `setQueue(_:note:detail:)` — when the tracks change, artwork keyed
    /// by playlist position survives only at `unchangedPositions`.
    /// Returns the positions the shell may keep artwork for.
    pub fn set_queue(
        &mut self,
        tracks: Vec<QueuedTrack>,
        note: Option<&str>,
        detail: Option<&str>,
    ) -> HashSet<i64> {
        let mut stable = HashSet::new();
        if self.up_next != tracks {
            stable = unchanged_positions(&self.up_next, &tracks);
            self.up_next = tracks;
        }
        self.up_next_note = note.map(str::to_string);
        self.queue_detail = detail.map(str::to_string);
        stable
    }

    /// `refreshQueue`'s pure decisions for a source: no source clears with
    /// "Nothing playing"; non-Music players can't share a queue; Music
    /// runs `queueScript`. Returns what the shell should do.
    pub fn refresh_queue_decision(&self) -> QueueDecision {
        match self.source.as_deref() {
            None => QueueDecision::SetQueue {
                note: "Nothing playing".to_string(),
                detail: None,
            },
            Some("Music") => QueueDecision::RunScript(queue_script(4)),
            Some(app) => QueueDecision::SetQueue {
                note: format!("{app} doesn't share what's next"),
                detail: Some(MediaSourceSupport::queue_detail(app).to_string()),
            },
        }
    }

    /// What `refreshQueue` does with a queue-script reply.
    pub fn queue_reply_decision(&self, output: Option<&str>) -> QueueReply {
        let Some(output) = output else {
            return QueueReply::SetQueue {
                note: "Music isn't sharing what's next".to_string(),
                detail: Some(MediaSourceSupport::GENERIC_QUEUE_DETAIL.to_string()),
            };
        };
        if output == "shuffle" {
            return QueueReply::SetQueue {
                note: "Shuffle is on, so the order isn't known".to_string(),
                detail: Some(MediaSourceSupport::SHUFFLE_DETAIL.to_string()),
            };
        }
        let tracks = parse_queue(output);
        let note = if tracks.is_empty() {
            Some("Nothing queued after this".to_string())
        } else {
            None
        };
        QueueReply::Tracks { tracks, note }
    }

    /// `setVolume(_:)` — returns `(clamped_fraction, percent, script)` when
    /// the change is allowed, else None. The 120 ms debounce and the
    /// revision guard are the shell's timer.
    pub fn set_volume(&mut self, fraction: f64) -> Option<(f64, i32, String)> {
        let app = self.source.as_deref()?;
        if !fraction.is_finite() || !is_transportable(app) {
            return None;
        }
        self.volume = fraction.clamp(0.0, 1.0);
        let target = (self.volume * 100.0).round() as i32;
        Some((
            self.volume,
            target,
            format!("tell application \"{app}\" to set sound volume to {target}"),
        ))
    }

    /// `seek(toFraction:)` — position script, or None when the gate fails.
    pub fn seek_script(&self, fraction: f64) -> Option<String> {
        let app = self.source.as_deref()?;
        if self.duration <= 0.0 || !fraction.is_finite() || !is_transportable(app) {
            return None;
        }
        let target = self.duration * fraction.clamp(0.0, 1.0);
        Some(format!(
            "tell application \"{app}\" to set player position to {target}"
        ))
    }

    /// `send(_:)` — transport commands, transportable players only.
    pub fn command_script(&self, command: &str) -> Option<String> {
        let app = self.source.as_deref()?;
        if !is_transportable(app) {
            return None;
        }
        Some(format!("tell application \"{app}\" to {command}"))
    }

    /// `play(_:)` — a queued Music track.
    pub fn play_track_script(&self, track: &QueuedTrack) -> Option<String> {
        if self.source.as_deref() != Some("Music") {
            return None;
        }
        Some(format!(
            "tell application \"Music\" to play track {} of current playlist",
            track.id
        ))
    }
}

/// `refreshQueue`'s first decision.
#[derive(Clone, Debug, PartialEq)]
pub enum QueueDecision {
    SetQueue {
        note: String,
        detail: Option<String>,
    },
    RunScript(String),
}

/// `refreshQueue`'s reply handling.
#[derive(Clone, Debug, PartialEq)]
pub enum QueueReply {
    SetQueue {
        note: String,
        detail: Option<String>,
    },
    Tracks {
        tracks: Vec<QueuedTrack>,
        note: Option<String>,
    },
}

/// `isTransportable` — only Music and Spotify accept our transport
/// AppleScript; a browser tab is read-only.
pub fn is_transportable(app: &str) -> bool {
    app == "Music" || app == "Spotify"
}

/// `playerLifecycleChanged` — only the two scripted players wake us.
pub fn lifecycle_is_player(bundle_id: &str) -> bool {
    bundle_id == "com.spotify.client" || bundle_id == "com.apple.Music"
}

/// `runningPlayers` — supported players that are already running
/// (never launches one). Spotify is probed first, then Music.
pub fn running_players(bundle_ids: &HashSet<String>) -> Vec<String> {
    let mut players = Vec::new();
    if bundle_ids.contains("com.spotify.client") {
        players.push("Spotify".to_string());
    }
    if bundle_ids.contains("com.apple.Music") {
        players.push("Music".to_string());
    }
    players
}

/// `refresh`'s ordering: the app we're already showing asks first, so a
/// paused source stays put — but a playing app further down still wins.
pub fn ordered_running(mut running: Vec<String>, source: Option<&str>) -> Vec<String> {
    if let Some(source) = source {
        if let Some(index) = running.iter().position(|s| s == source) {
            let s = running.remove(index);
            running.insert(0, s);
        }
    }
    running
}

/// `poll(_:fallback:)` unrolled: ask in order; the first app reporting
/// "playing" wins; otherwise the first non-empty reply (a paused player)
/// is used; if every reply was empty, the last app's reply is applied
/// (which `apply` turns into a clear). `replies` is each app's script
/// output in `ordered_running` order.
pub fn poll_pick(replies: &[(String, Option<String>)]) -> (String, Option<String>) {
    let mut fallback: Option<&(String, Option<String>)> = None;
    for reply in replies {
        if NowPlayingCore::reports_playing(reply.1.as_deref()) {
            return (reply.0.clone(), reply.1.clone());
        }
        if fallback.is_none() {
            if let Some(output) = &reply.1 {
                if !output.is_empty() {
                    fallback = Some(reply);
                }
            }
        }
    }
    if let Some(reply) = fallback {
        return (reply.0.clone(), reply.1.clone());
    }
    // No playing and no non-empty reply: apply the last app's output —
    // Swift's final `poll` iteration hits `fallback == nil` and applies
    // that app's (empty) result, which clears the card.
    let last = replies.last().expect("poll requires ≥1 app");
    (last.0.clone(), last.1.clone())
}

/// `trackScript(for:)`.
pub fn track_script(app: &str) -> String {
    format!(
        "tell application \"{app}\"\n    if player state is stopped then return \"\"\n    set t to current track\n    return (name of t) & \"|||\" & (artist of t) & \"|||\" & (player state as string) & \"|||\" & (player position as string) & \"|||\" & ((duration of t) as string) & \"|||\" & (sound volume as string)\nend tell"
    )
}

/// `queueScript(limit:)`.
pub fn queue_script(limit: i32) -> String {
    format!(
        "tell application \"Music\"\n    if player state is stopped then return \"\"\n    if shuffle enabled then return \"shuffle\"\n    set i to index of current track\n    set p to current playlist\n    set n to count of tracks of p\n    set out to \"\"\n    repeat with k from (i + 1) to (i + {limit})\n        if k > n then exit repeat\n        set t to track k of p\n        set out to out & k & \"|||\" & (name of t) & \"|||\" & (artist of t) & linefeed\n    end repeat\n    return out\nend tell"
    )
}

/// `parseQueue(_:)` — `index|||name|||artist` rows; the index must parse
/// and the name be non-empty.
pub fn parse_queue(output: &str) -> Vec<QueuedTrack> {
    output
        .lines()
        .filter_map(|line| {
            let parts: Vec<&str> = line.split("|||").collect();
            if parts.len() != 3 || parts[1].is_empty() {
                return None;
            }
            let index: i64 = parts[0].trim().parse().ok()?;
            Some(QueuedTrack {
                id: index,
                name: parts[1].to_string(),
                artist: parts[2].to_string(),
            })
        })
        .collect()
}

/// `unchangedPositions(previous:next:)` — ids whose track is identical in
/// both lists, so old artwork isn't reused for a different song.
pub fn unchanged_positions(previous: &[QueuedTrack], next: &[QueuedTrack]) -> HashSet<i64> {
    next.iter()
        .filter(|t| previous.contains(t))
        .map(|t| t.id)
        .collect()
}

/// `MediaSourceSupport` — the exact honest strings; a future edit must not
/// quietly claim more than the app does.
pub struct MediaSourceSupport;

impl MediaSourceSupport {
    pub const YOUTUBE_MUSIC_NOTE: &'static str =
        "Coming later — this droplet isn't in this build. Browser playback is best effort: a music tab's title in Safari or Brave when you turn it on.";
    pub const SPOTIFY_QUEUE_DETAIL: &'static str =
        "A real Spotify queue needs Spotify's public Web API, which requires an account. This local build is account-free, so Playing Next shows the current playlist's following tracks instead.";
    pub const GENERIC_QUEUE_DETAIL: &'static str =
        "This player does not share its upcoming tracks with other apps, so there is no queue to show.";
    pub const SHUFFLE_DETAIL: &'static str =
        "Shuffle picks the next track at random, so the playlist order below is not what will play.";

    /// `note(forSource:)` — nil means a source this app really reads.
    pub fn note(source: &str) -> Option<&'static str> {
        match source.to_lowercase().as_str() {
            "youtube music"
            | "youtube music in a browser"
            | "com.google.youtube-music"
            | "youtubemusic" => Some(Self::YOUTUBE_MUSIC_NOTE),
            _ => None,
        }
    }

    /// `queueDetail(forSource:)`.
    pub fn queue_detail(source: &str) -> &'static str {
        if source == "Spotify" {
            Self::SPOTIFY_QUEUE_DETAIL
        } else {
            Self::GENERIC_QUEUE_DETAIL
        }
    }
}

/// `BrowserTarget.Kind`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BrowserKind {
    Safari,
    Chromium,
}

/// `BrowserTarget`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BrowserTarget {
    pub kind: BrowserKind,
    pub display_name: &'static str,
    pub script_name: &'static str,
    pub bundle_id: &'static str,
}

/// `BrowserRegistry` — Safari + the Chromium family. Firefox and others
/// are deliberately absent: no public front-tab Apple Events dictionary.
pub struct BrowserRegistry;

impl BrowserRegistry {
    pub const SAFARI: BrowserTarget = BrowserTarget {
        kind: BrowserKind::Safari,
        display_name: "Safari",
        script_name: "Safari",
        bundle_id: "com.apple.Safari",
    };
    pub const BRAVE: BrowserTarget = BrowserTarget {
        kind: BrowserKind::Chromium,
        display_name: "Brave",
        script_name: "Brave Browser",
        bundle_id: "com.brave.Browser",
    };
    pub const CHROME: BrowserTarget = BrowserTarget {
        kind: BrowserKind::Chromium,
        display_name: "Chrome",
        script_name: "Google Chrome",
        bundle_id: "com.google.Chrome",
    };
    pub const EDGE: BrowserTarget = BrowserTarget {
        kind: BrowserKind::Chromium,
        display_name: "Edge",
        script_name: "Microsoft Edge",
        bundle_id: "com.microsoft.edgemac",
    };
    pub const VIVALDI: BrowserTarget = BrowserTarget {
        kind: BrowserKind::Chromium,
        display_name: "Vivaldi",
        script_name: "Vivaldi",
        bundle_id: "com.vivaldi.Vivaldi",
    };

    /// `BrowserRegistry.all`.
    pub fn all() -> [BrowserTarget; 5] {
        [
            Self::SAFARI,
            Self::BRAVE,
            Self::CHROME,
            Self::EDGE,
            Self::VIVALDI,
        ]
    }

    /// `target(forBundleID:)`.
    pub fn target_for_bundle_id(bundle_id: &str) -> Option<BrowserTarget> {
        Self::all().into_iter().find(|t| t.bundle_id == bundle_id)
    }

    /// `target(forDisplayName:)`.
    pub fn target_for_display_name(name: &str) -> Option<BrowserTarget> {
        Self::all().into_iter().find(|t| t.display_name == name)
    }

    /// `BrowserNowPlaying.isBrowserSource(_:)`.
    pub fn is_browser_source(source: &str) -> bool {
        Self::target_for_display_name(source).is_some()
    }
}

/// `BrowserMetadataParser.Candidate`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BrowserCandidate {
    pub source: String,
    pub bundle_id: String,
    pub title: String,
    pub artist: String,
    pub site: String,
    pub confidence: Confidence,
}

/// `BrowserMetadataParser.Confidence`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Confidence {
    /// `Song · Artist` — YouTube Music's own separator.
    High,
    /// `Artist - Title` — a convention used both ways often enough to
    /// only claim medium confidence.
    Medium,
}

/// `BrowserMetadataParser` — the site allowlist, title parsing, script
/// text and consent copy. Reads nothing itself.
pub struct BrowserMetadataParser;

impl BrowserMetadataParser {
    /// `sites` — the deliberately tiny allowlist: host, label, tab suffixes.
    pub fn sites() -> [(&'static str, &'static str, &'static [&'static str]); 5] {
        [
            (
                "music.youtube.com",
                "YouTube Music",
                &["YouTube Music", "YouTube"],
            ),
            ("www.youtube.com", "YouTube", &["YouTube"]),
            ("youtube.com", "YouTube", &["YouTube"]),
            ("m.youtube.com", "YouTube", &["YouTube"]),
            ("youtu.be", "YouTube", &["YouTube"]),
        ]
    }

    /// `site(for:)` — http/https URLs whose host is an allowlisted site.
    pub fn site_for(url_string: &str) -> Option<&'static str> {
        let url = url::Url::parse(url_string).ok()?;
        let scheme = url.scheme().to_lowercase();
        if scheme != "http" && scheme != "https" {
            return None;
        }
        let host = url.host_str()?.to_lowercase();
        Self::sites()
            .into_iter()
            .find(|(h, _, _)| *h == host)
            .map(|(_, label, _)| label)
    }

    /// `detail(for:)` — how certain we are, so a guessed split is never
    /// passed off as a verified metadata read.
    pub fn detail(candidate: &BrowserCandidate) -> String {
        let level = match candidate.confidence {
            Confidence::High => "clear split",
            Confidence::Medium => "best guess",
        };
        format!("{} tab · from the tab title · {}", candidate.site, level)
    }

    /// `parseTabOutput(_:)` — the raw `title|||url` reply. The error
    /// envelope never reaches here as a tab.
    pub fn parse_tab_output(output: Option<&str>) -> Option<(String, String)> {
        let output = output?;
        if output.is_empty() || output.starts_with(crate::mediascript::ERROR_PREFIX) {
            return None;
        }
        let parts: Vec<&str> = output.split("|||").collect();
        if parts.len() < 2 {
            return None;
        }
        let title = parts[0].trim();
        let url = parts[1].trim();
        if title.is_empty() || url.is_empty() {
            return None;
        }
        Some((title.to_string(), url.to_string()))
    }

    /// `script(for:)` — Safari's `name`/`URL of front document` vs the
    /// Chromium family's `title`/`URL of active tab of front window`.
    pub fn script_for(browser: &BrowserTarget) -> String {
        match browser.kind {
            BrowserKind::Safari => format!(
                "tell application \"{}\"\n    if (count of documents) is 0 then return \"\"\n    set t to name of front document\n    set u to URL of front document\n    return t & \"|||\" & u\nend tell",
                browser.script_name
            ),
            BrowserKind::Chromium => format!(
                "tell application \"{}\"\n    if (count of windows) is 0 then return \"\"\n    set t to title of active tab of front window\n    set u to URL of active tab of front window\n    return t & \"|||\" & u\nend tell",
                browser.script_name
            ),
        }
    }

    /// `parse(title:url:)` — strip the browser suffix and annotation
    /// brackets, then split on `·` (high) or ` - `/`–`/`—` (medium).
    pub fn parse(title: &str, url: &str) -> Option<(String, String, &'static str, Confidence)> {
        let (_, site_label, suffixes) = {
            let host_label = Self::site_for(url)?;
            Self::sites()
                .into_iter()
                .find(|(_, l, _)| *l == host_label)?
        };
        let mut text = title.trim().to_string();
        if text.is_empty() {
            return None;
        }
        for suffix in suffixes {
            for joiner in [" - ", " | ", " \u{2014} "] {
                let token = format!("{joiner}{suffix}");
                if text.chars().count() > token.chars().count()
                    && text.to_lowercase().ends_with(&token.to_lowercase())
                {
                    text.truncate(text.len() - token.len());
                    break;
                }
            }
        }
        let text = tidy(&strip_annotations(&text));

        let dot = first_split(&text, &[" \u{00B7} ", "\u{00B7}", " \u{2022} "]);
        let dash = first_split(&text, &[" - ", " \u{2013} ", " \u{2014} "]);

        let (title, artist, confidence) = if let Some((left, right)) = dot {
            (left, right, Confidence::High)
        } else if let Some((left, right)) = dash {
            (right, left, Confidence::Medium)
        } else {
            return None;
        };
        if !part_valid(&title) || !part_valid(&artist) {
            return None;
        }
        Some((title, artist, site_label, confidence))
    }

    /// `candidate(from:browser:)` — only when both sides of a known
    /// convention were found.
    pub fn candidate(title: &str, url: &str, browser: &BrowserTarget) -> Option<BrowserCandidate> {
        let (t, artist, site, confidence) = Self::parse(title, url)?;
        Some(BrowserCandidate {
            source: browser.display_name.to_string(),
            bundle_id: browser.bundle_id.to_string(),
            title: t,
            artist,
            site: site.to_string(),
            confidence,
        })
    }

    /// `probe`'s decision — opt-in gate + frontmost browser lookup.
    /// Returns the script to run, or None (no probe). `front_bundle_id`
    /// is the shell's `NSWorkspace.frontmostApplication` read.
    pub fn probe_script(enabled: bool, front_bundle_id: Option<&str>) -> Option<String> {
        if !enabled {
            return None;
        }
        let browser = front_bundle_id.and_then(BrowserRegistry::target_for_bundle_id)?;
        Some(Self::script_for(&browser))
    }
}

/// `valid(_:)` — non-empty, ≤120 chars, not a generic label.
fn part_valid(part: &str) -> bool {
    let text = tidy(part);
    if text.is_empty() || text.chars().count() > 120 {
        return false;
    }
    let generic = [
        "youtube",
        "youtube music",
        "official video",
        "official audio",
        "lyrics",
        "home",
        "music",
    ];
    !generic.contains(&text.to_lowercase().as_str())
}

/// `tidy(_:)` — collapse whitespace runs, trim ends.
fn tidy(text: &str) -> String {
    text.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// `firstSplit` — earliest match among separators wins; both sides must
/// be non-empty after tidying.
fn first_split(text: &str, separators: &[&str]) -> Option<(String, String)> {
    let mut best: Option<(String, String, usize)> = None;
    for separator in separators {
        let Some(at) = text.find(separator) else {
            continue;
        };
        let left = tidy(&text[..at]);
        let right = tidy(&text[at + separator.len()..]);
        if left.is_empty() || right.is_empty() {
            continue;
        }
        if let Some((_, _, current_at)) = &best {
            if *current_at <= at {
                continue;
            }
        }
        best = Some((left, right, at));
    }
    best.map(|(l, r, _)| (l, r))
}

/// `annotationWords` — words that make a bracketed tail an annotation
/// rather than part of the song. "(feat. Drake)" is kept whole.
const ANNOTATION_WORDS: &[&str] = &[
    "official",
    "music",
    "video",
    "audio",
    "lyric",
    "lyrics",
    "hd",
    "hq",
    "4k",
    "8k",
    "1080p",
    "720p",
    "live",
    "visualizer",
    "visualiser",
    "version",
];

/// `stripAnnotations(_:)` — drop bracketed spans whose every word is an
/// annotation word.
fn strip_annotations(text: &str) -> String {
    let chars: Vec<char> = text.chars().collect();
    let mut out = String::new();
    let mut index = 0;
    while index < chars.len() {
        let c = chars[index];
        if c == '(' || c == '[' {
            let closer = if c == '(' { ')' } else { ']' };
            if let Some(end) = chars[index..]
                .iter()
                .position(|&x| x == closer)
                .map(|p| index + p)
            {
                let inner: String = chars[index + 1..end].iter().collect();
                if is_annotation(&inner) {
                    index = end + 1;
                    continue;
                }
            }
        }
        out.push(c);
        index += 1;
    }
    out
}

/// `isAnnotation(_:)` — every word of the bracketed span is an
/// annotation word (and there is at least one).
fn is_annotation(inner: &str) -> bool {
    let lower = inner.to_lowercase();
    let words: Vec<&str> = lower
        .split(|c: char| !c.is_alphanumeric())
        .filter(|w| !w.is_empty())
        .collect();
    !words.is_empty() && words.iter().all(|w| ANNOTATION_WORDS.contains(w))
}

/// `BrowserAutomationStatus`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BrowserAutomationStatus {
    Authorized,
    NotDetermined,
    Denied,
    Unknown,
}

/// `AEDeterminePermissionToAutomateTarget` result-code mapping.
pub fn automation_status_for_code(code: i32) -> BrowserAutomationStatus {
    match code {
        0 => BrowserAutomationStatus::Authorized,
        -1743 => BrowserAutomationStatus::NotDetermined, // errAEWaitPermToSet
        -1744 => BrowserAutomationStatus::Denied,        // errAEEventNotPermitted
        _ => BrowserAutomationStatus::Unknown,
    }
}

/// `BrowserAutomationCopy`.
pub mod automation_copy {
    use super::BrowserAutomationStatus;

    /// `detail(for:browser:)`.
    pub fn detail(status: BrowserAutomationStatus, browser: &str) -> String {
        match status {
            BrowserAutomationStatus::Authorized => {
                format!("Automation allowed · Droppy can read {browser}'s front tab")
            }
            BrowserAutomationStatus::NotDetermined => {
                "Automation not set · Droppy hasn't asked. Allow it in System Settings if you want tab titles.".to_string()
            }
            BrowserAutomationStatus::Denied => {
                format!("Automation denied · open System Settings to let Droppy read {browser}'s front tab")
            }
            BrowserAutomationStatus::Unknown => {
                "Automation state unavailable · check in System Settings".to_string()
            }
        }
    }

    /// `needsSettingsAction(_:)`.
    pub fn needs_settings_action(status: BrowserAutomationStatus) -> bool {
        status != BrowserAutomationStatus::Authorized
    }

    /// `footnote`.
    pub const FOOTNOTE: &str = "Reading a tab title needs Automation consent for each browser. Droppy never asks on its own — Open only shows the System Settings controls. Firefox and other browsers aren't supported.";
}
