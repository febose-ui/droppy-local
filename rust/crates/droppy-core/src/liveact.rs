//! `LiveActivityCenter` + its live readers — the compact-HUD queue, every
//! watcher decision, and the pure copy for cards. NWPathMonitor/CoreAudio/
//! IORegistry/dispatch timers stay shell seams; all gating and ordering is
//! here.

use std::collections::{HashMap, HashSet};

/// `LiveActivityKeys` — raw `settings.live.*` short names.
pub mod keys {
    pub const DOWNLOADS: &str = "downloads";
    pub const BLUETOOTH_BATTERY: &str = "bluetoothBattery";
    pub const SCREEN_RECORDING: &str = "screenRecording";
    pub const WIFI_NAME: &str = "wifiName";
    pub const KEYBOARD_BRIGHTNESS: &str = "keyboardBrightness";

    /// `LiveActivityKeys.full(_:)` — the short name gains the prefix the
    /// Settings pane writes under.
    pub fn full(key: &str) -> String {
        format!("settings.live.{key}")
    }

    /// `LiveActivityKeys.defaultOff` — the new readers are opt-in; the
    /// long-standing alerts keep their old default (on).
    pub fn default_off(key: &str) -> bool {
        matches!(
            key,
            DOWNLOADS | BLUETOOTH_BATTERY | SCREEN_RECORDING | WIFI_NAME
        )
    }
}

/// `LiveActivitySettings.enabled(_:defaults:)` — stored value wins; absent
/// means "not in defaultOff".
pub fn settings_enabled(key: &str, get: impl Fn(&str) -> Option<bool>) -> bool {
    get(&keys::full(key)).unwrap_or(!keys::default_off(key))
}

/// `ActivityKind` — why an activity is on the rail.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ActivityKind {
    Download,
    ScreenRecording,
    WaitingApproval,
    Generic,
}

/// `ActivityAction` — only actions with a real public mechanism exist.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ActivityAction {
    Eject(String),
    OpenSettings,
    StopScreenRecording,
}

impl ActivityAction {
    /// `localizedLabel` — the L10n keys the button titles come from.
    pub fn label_key(&self) -> &'static str {
        match self {
            Self::Eject(_) => "Eject",
            Self::OpenSettings => "Settings",
            Self::StopScreenRecording => "Stop",
        }
    }
}

/// `LiveActivityCenter.Activity` — `eject_volume`/`tool`/`level`/`detail`
/// mirror the optional fields verbatim.
#[derive(Clone, Debug, PartialEq)]
pub struct Activity {
    pub id: u64,
    pub symbol: String,
    pub tint: String,
    pub title: String,
    pub detail: Option<String>,
    pub level: Option<f64>,
    pub eject_volume: Option<String>,
    pub tool: Option<String>,
    pub kind: ActivityKind,
    pub action: Option<ActivityAction>,
}

impl Activity {
    pub fn new(id: u64, symbol: &str, tint: &str, title: &str) -> Self {
        Self {
            id,
            symbol: symbol.to_string(),
            tint: tint.to_string(),
            title: title.to_string(),
            detail: None,
            level: None,
            eject_volume: None,
            tool: None,
            kind: ActivityKind::Generic,
            action: None,
        }
    }
}

/// `LiveActivityPriority.rank` — landed downloads, an active recording and
/// a waiting approval outrank ordinary announcements. The agent approvals
/// posted elsewhere carry no kind, so the rank also recognises their symbol.
fn rank(activity: &Activity) -> i32 {
    match activity.kind {
        ActivityKind::Download | ActivityKind::ScreenRecording | ActivityKind::WaitingApproval => 2,
        ActivityKind::Generic => {
            if activity.symbol == "hand.raised.fill" {
                2
            } else {
                0
            }
        }
    }
}

/// `LiveActivityPriority.ordered` — stable descending sort by rank; equal
/// ranks keep their original order so a burst does not shuffle the rail.
pub fn priority_ordered(activities: &[Activity]) -> Vec<Activity> {
    let mut indexed: Vec<(usize, &Activity)> = activities.iter().enumerate().collect();
    indexed.sort_by(|a, b| rank(b.1).cmp(&rank(a.1)).then(a.0.cmp(&b.0)));
    indexed.into_iter().map(|(_, a)| a.clone()).collect()
}

/// `LiveActivityQueue.inserting` — dedupe by id, append, priority order,
/// cap. The dropped item is always the lowest-priority, oldest one — never
/// an existing higher-priority card.
pub fn queue_inserting(activity: Activity, queue: &[Activity], capacity: usize) -> Vec<Activity> {
    if capacity == 0 {
        return Vec::new();
    }
    let mut next: Vec<Activity> = queue
        .iter()
        .filter(|a| a.id != activity.id)
        .cloned()
        .collect();
    next.push(activity);
    priority_ordered(&next).into_iter().take(capacity).collect()
}

/// `LiveActivityCenter`'s rail state: `queue` is priority-ordered (current
/// is always `queue.first`), `current` is the last-`show`n card for
/// announcement sinks, and `pending` tracks live expiry work items by id —
/// the shell turns each `show` into a timer that calls `expire`.
#[derive(Default)]
pub struct LiveRail {
    pub queue: Vec<Activity>,
    pub current: Option<Activity>,
    pending: HashSet<u64>,
    capacity: usize,
}

impl LiveRail {
    pub fn new(capacity: usize) -> Self {
        Self {
            capacity,
            ..Self::default()
        }
    }

    /// `show(_:for:)` — insert into the rail, make the card `current`, and
    /// register a pending expiry (re-show of the same id replaces it).
    pub fn show(&mut self, activity: Activity) {
        self.queue = queue_inserting(activity.clone(), &self.queue, self.capacity);
        self.current = Some(activity.clone());
        self.pending.insert(activity.id);
    }

    /// `expire(_:)` — only a still-pending expiry fires; a cancelled one is
    /// a no-op. `current` falls back to the rail head.
    pub fn expire(&mut self, id: u64) -> bool {
        if !self.pending.remove(&id) {
            return false;
        }
        self.queue.retain(|a| a.id != id);
        self.current = self.queue.first().cloned();
        true
    }

    /// `eject(_:)` — cancels every card matching the volume, whether it
    /// reached the rail through `ejectVolume` or an `.eject` action.
    /// Returns the ids whose work items the shell must cancel.
    pub fn eject(&mut self, volume: &str) -> Vec<u64> {
        let ids: Vec<u64> = self
            .queue
            .iter()
            .filter(|a| {
                a.eject_volume.as_deref() == Some(volume)
                    || a.action == Some(ActivityAction::Eject(volume.to_string()))
            })
            .map(|a| a.id)
            .collect();
        for id in &ids {
            self.pending.remove(id);
        }
        self.queue.retain(|a| {
            a.eject_volume.as_deref() != Some(volume)
                && a.action != Some(ActivityAction::Eject(volume.to_string()))
        });
        self.current = self.queue.first().cloned();
        ids
    }

    /// `stopScreenRecording` — removes every card carrying that action.
    pub fn stop_screen_recording(&mut self) -> Vec<u64> {
        let ids: Vec<u64> = self
            .queue
            .iter()
            .filter(|a| a.action == Some(ActivityAction::StopScreenRecording))
            .map(|a| a.id)
            .collect();
        for id in &ids {
            self.pending.remove(id);
        }
        self.queue
            .retain(|a| a.action != Some(ActivityAction::StopScreenRecording));
        self.current = self.queue.first().cloned();
        ids
    }
}

/// `post(_:…)`'s gate — the activity's key must be on and a fullscreen app
/// must not be hiding all HUDs.
pub fn post_allowed(key_enabled: bool, hidden_by_fullscreen: bool) -> bool {
    key_enabled && !hidden_by_fullscreen
}

/// `isShown(on:)` — "Show compact HUDs on": Under pointer / Main display /
/// All displays, with the snapshot preview override.
pub fn is_shown(
    has_current: bool,
    preview_everywhere: bool,
    hud_display_pref: &str,
    screen_is_main: bool,
    pointer_on_screen: bool,
) -> bool {
    if !has_current {
        return false;
    }
    if preview_everywhere {
        return true;
    }
    match hud_display_pref {
        "Main display" => screen_is_main,
        "All displays" => true,
        // "Under pointer" and any unexpected value.
        _ => pointer_on_screen,
    }
}

/// `hiddenByFullscreen` — "Hide all" + a normal-layer window covering the
/// main display means a fullscreen app owns it.
pub fn hidden_by_fullscreen(
    pref: &str,
    screen_w: f64,
    screen_h: f64,
    layer0_bounds: &[(f64, f64)],
) -> bool {
    if pref != "Hide all" {
        return false;
    }
    layer0_bounds
        .iter()
        .any(|&(w, h)| w == screen_w && h == screen_h)
}

/// What a watcher wants to post — `post(_:symbol:tint:title:…)`'s full
/// parameter list as a value.
#[derive(Clone, Debug, PartialEq)]
pub struct PostRequest {
    pub key: String,
    pub symbol: String,
    pub tint: String,
    pub title: String,
    pub detail: Option<String>,
    pub level: Option<f64>,
    pub eject_volume: Option<String>,
    pub tool: Option<String>,
    pub kind: ActivityKind,
    pub action: Option<ActivityAction>,
    pub duration: f64,
}

impl PostRequest {
    fn new(key: &str, symbol: &str, tint: &str, title: &str) -> Self {
        Self {
            key: key.to_string(),
            symbol: symbol.to_string(),
            tint: tint.to_string(),
            title: title.to_string(),
            detail: None,
            level: None,
            eject_volume: None,
            tool: None,
            kind: ActivityKind::Generic,
            action: None,
            duration: 2.4,
        }
    }
}

/// `PathSummary` — what NWPathMonitor's handler reduces a path to.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct PathSummary {
    pub online: bool,
    pub wifi: bool,
    pub vpn: bool,
}

/// `networkChanged(_:)` — online first, then vpn, then wifi. Titles are
/// the L10n keys verbatim.
pub fn network_changed(previous: PathSummary, path: PathSummary) -> Option<PostRequest> {
    if previous == path {
        return None;
    }
    if previous.online != path.online {
        return Some(PostRequest::new(
            "offline",
            if path.online { "wifi" } else { "wifi.slash" },
            if path.online { "#34D399" } else { "#FF453A" },
            if path.online {
                "Back online"
            } else {
                "No internet"
            },
        ));
    }
    if previous.vpn != path.vpn {
        return Some(PostRequest::new(
            "vpn",
            "lock.shield.fill",
            "#5E9BFF",
            if path.vpn {
                "VPN connected"
            } else {
                "VPN disconnected"
            },
        ));
    }
    if previous.wifi != path.wifi {
        return Some(PostRequest::new(
            "wifi",
            if path.wifi { "wifi" } else { "wifi.slash" },
            "#5E9BFF",
            if path.wifi {
                "Wi-Fi connected"
            } else {
                "Wi-Fi off"
            },
        ));
    }
    None
}

/// `capsLockChanged(_:)` after the changed-guard passes.
pub fn caps_lock_post(on: bool) -> PostRequest {
    PostRequest::new(
        "capsLock",
        if on { "capslock.fill" } else { "capslock" },
        if on { "#34D399" } else { "#8E8E93" },
        "Caps Lock",
    )
    .with_detail(if on { "On" } else { "Off" })
}

impl PostRequest {
    fn with_detail(mut self, detail: &str) -> Self {
        self.detail = Some(detail.to_string());
        self
    }
}

/// `driveMounted` gate — ejectable, removable, or explicitly non-internal.
pub fn drive_is_external(
    ejectable: Option<bool>,
    removable: Option<bool>,
    internal: Option<bool>,
) -> bool {
    ejectable == Some(true) || removable == Some(true) || internal == Some(false)
}

/// `settings.live.driveDuration` — "(…​)s": `dropLast` removes whatever
/// the last character is; unparseable/absent falls back to 6 like `?? 6`.
pub fn drive_duration(pref: Option<&str>) -> f64 {
    let raw = pref.unwrap_or("6s");
    let mut chars = raw.chars();
    chars.next_back();
    chars.as_str().parse::<f64>().ok().unwrap_or(6.0)
}

/// `driveMounted` post once the gate passes.
pub fn drive_mounted_post(name: &str, volume_url: &str, duration: f64) -> PostRequest {
    let mut p = PostRequest::new("drives", "externaldrive.fill", "#FFB020", name);
    p.eject_volume = Some(volume_url.to_string());
    p.action = Some(ActivityAction::Eject(volume_url.to_string()));
    p.duration = duration;
    p
}

/// One Bluetooth device reading (`BluetoothBattery.Device`).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BluetoothDevice {
    pub name: String,
    pub level: i32,
}

/// `bluetoothLevelsChanged` — one post per device whose level changed;
/// devices that left the set are dropped from the remembered levels.
/// Mutates `last` like the Swift dict. Order follows `devices`.
pub fn bluetooth_levels_changed(
    last: &mut HashMap<String, i32>,
    devices: &[BluetoothDevice],
) -> Vec<PostRequest> {
    let mut paired: HashSet<&str> = HashSet::new();
    let mut posts = Vec::new();
    for device in devices {
        paired.insert(device.name.as_str());
        if last.get(&device.name) == Some(&device.level) {
            continue;
        }
        last.insert(device.name.clone(), device.level);
        let low = device.level <= 20;
        let mut p = PostRequest::new(
            keys::BLUETOOTH_BATTERY,
            if low {
                "battery.25"
            } else {
                "battery.100.bolt"
            },
            if low { "#FF453A" } else { "#34D399" },
            &device.name,
        )
        .with_detail(&format!("{}%", device.level));
        p.level = Some(f64::from(device.level) / 100.0);
        p.duration = 3.0;
        posts.push(p);
    }
    last.retain(|name, _| paired.contains(name.as_str()));
    posts
}

/// One recorder from `ScreenRecordingDetector.Recorder`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Recorder {
    pub owner: String,
    pub bundle_id: Option<String>,
}

/// `ScreenRecordingReader.knownBundleIDs`.
pub fn known_recorder_bundle_ids() -> HashSet<&'static str> {
    [
        "com.apple.QuickTimePlayerX",
        "com.apple.screencapture",
        "com.obsproject.obs-studio",
    ]
    .into_iter()
    .collect()
}

/// `ScreenRecordingDetector.detect` — on-screen windows whose owner's
/// bundle id is a known recorder, deduped by owner, sorted by owner.
/// `windows` supplies (owner, is_onscreen); `bundle_id_for` is the
/// running-apps lookup seam.
pub fn detect_recorders(
    windows: &[(String, bool)],
    known: &HashSet<&str>,
    bundle_id_for: impl Fn(&str) -> Option<String>,
) -> Vec<Recorder> {
    let mut seen: HashSet<&str> = HashSet::new();
    let mut result = Vec::new();
    for (owner, onscreen) in windows {
        if owner.is_empty() || !onscreen {
            continue;
        }
        let Some(id) = bundle_id_for(owner) else {
            continue;
        };
        if !known.contains(id.as_str()) {
            continue;
        }
        if !seen.insert(owner.as_str()) {
            continue;
        }
        result.push(Recorder {
            owner: owner.clone(),
            bundle_id: Some(id),
        });
    }
    result.sort_by(|a, b| a.owner.cmp(&b.owner));
    result
}

/// `ScreenRecordingDetector.canStop` — only a stream this app started has
/// a public stop.
pub fn recorder_can_stop(
    recorder: &Recorder,
    own_bundle_id: Option<&str>,
    owns_stream: bool,
) -> bool {
    match (own_bundle_id, &recorder.bundle_id) {
        (Some(own), Some(id)) => owns_stream && id == own,
        _ => false,
    }
}

/// `ScreenRecordingDetector.detail(for:)`.
pub fn recorder_detail(
    recorders: &[Recorder],
    own_bundle_id: Option<&str>,
    owns_stream: bool,
) -> String {
    if recorders.is_empty() {
        return String::new();
    }
    if recorders
        .iter()
        .all(|r| recorder_can_stop(r, own_bundle_id, owns_stream))
    {
        return "Droppy can stop this recording".to_string();
    }
    "Droppy can't stop another app's recording · use its own Stop".to_string()
}

/// `recordingChanged` — owner-set change posts once, with the stoppable
/// gate decided by `all_can_stop` (the shell computes it per `canStop`).
pub fn recording_changed(
    last: &mut HashSet<String>,
    recorders: &[Recorder],
    all_can_stop: bool,
) -> Option<PostRequest> {
    let owners: HashSet<String> = recorders.iter().map(|r| r.owner.clone()).collect();
    if owners == *last {
        return None;
    }
    *last = owners;
    let first = recorders.first()?;
    let mut p = PostRequest::new(
        keys::SCREEN_RECORDING,
        "rectangle.on.rectangle.angled",
        "#FF453A",
        &format!("Screen recording · {}", first.owner),
    );
    p.kind = ActivityKind::ScreenRecording;
    if all_can_stop {
        p.action = Some(ActivityAction::StopScreenRecording);
    }
    p.duration = 5.0;
    Some(p)
}

/// `WifiReadResult` — what a Wi-Fi-name read can honestly report.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum WifiReadResult {
    Name(String),
    Denied { missing_usage_key: bool },
    Unavailable,
}

/// `WifiNameCopy`.
pub mod wifi_name_copy {
    use super::WifiReadResult;

    /// `detail(for:)` — card subtitle for each outcome.
    pub fn detail(result: &WifiReadResult) -> Option<String> {
        match result {
            WifiReadResult::Name(ssid) => Some(format!("Connected · {ssid}")),
            WifiReadResult::Denied { .. } => Some("Location access needed".to_string()),
            WifiReadResult::Unavailable => None,
        }
    }

    /// `needsSettingsAction(for:)` — denied results get the Settings action.
    pub fn needs_settings_action(result: &WifiReadResult) -> bool {
        matches!(result, WifiReadResult::Denied { .. })
    }
}

/// `WifiReader.authorized` — `.authorized` (when-in-use) or `.authorizedAlways`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LocationAuth {
    NotDetermined,
    Restricted,
    Denied,
    Authorized,
    AuthorizedAlways,
}

pub fn location_authorized(status: LocationAuth) -> bool {
    matches!(
        status,
        LocationAuth::Authorized | LocationAuth::AuthorizedAlways
    )
}

/// `wifiRead(_:)` — name dedupe, one denied card per 10 minutes, and
/// `.unavailable` stays silent. `now` is seconds; `last_denied` the same
/// clock. Mutates `last_name`/`last_denied` like the Swift ivars.
pub fn wifi_read(
    result: &WifiReadResult,
    now: f64,
    last_name: &mut Option<String>,
    last_denied: &mut Option<f64>,
) -> Option<PostRequest> {
    match result {
        WifiReadResult::Name(ssid) => {
            if last_name.as_ref() == Some(ssid) {
                return None;
            }
            *last_name = Some(ssid.clone());
            let mut p = PostRequest::new(keys::WIFI_NAME, "wifi", "#5E9BFF", "Wi-Fi network");
            p.detail = wifi_name_copy::detail(result);
            p.duration = 3.0;
            Some(p)
        }
        WifiReadResult::Denied { .. } => {
            if let Some(last) = *last_denied {
                if now - last < 600.0 {
                    return None;
                }
            }
            *last_denied = Some(now);
            let mut p =
                PostRequest::new(keys::WIFI_NAME, "location.slash", "#FF9F0A", "Wi-Fi name");
            p.detail = wifi_name_copy::detail(result);
            if wifi_name_copy::needs_settings_action(result) {
                p.action = Some(ActivityAction::OpenSettings);
            }
            p.duration = 5.0;
            Some(p)
        }
        WifiReadResult::Unavailable => None,
    }
}

/// `brightnessTick` — only a ≥0.01 step posts; the symbol follows the 0.05
/// split. Mutates `last`.
pub fn brightness_tick(last: &mut Option<f64>, level: f64) -> Option<PostRequest> {
    let changed = match *last {
        Some(prev) => (level - prev).abs() >= 0.01,
        None => false,
    };
    *last = Some(level);
    if !changed {
        return None;
    }
    let mut p = PostRequest::new(
        "brightness",
        if level < 0.05 {
            "sun.min.fill"
        } else {
            "sun.max.fill"
        },
        "#FFD60A",
        "Brightness",
    );
    p.level = Some(level);
    p.duration = 1.4;
    Some(p)
}

/// `volumeChanged` post — muted vs normal glyph.
pub fn volume_post(level: f64) -> PostRequest {
    let mut p = PostRequest::new(
        "volume",
        if level == 0.0 {
            "speaker.slash.fill"
        } else {
            "speaker.wave.2.fill"
        },
        "#FFFFFF",
        "Volume",
    );
    p.level = Some(level);
    p.duration = 1.4;
    p
}

/// `micChanged` post.
pub fn mic_post(running: bool) -> PostRequest {
    PostRequest::new(
        "recording",
        if running {
            "mic.fill"
        } else {
            "mic.slash.fill"
        },
        if running { "#FF9F0A" } else { "#8E8E93" },
        "Microphone",
    )
    .with_detail(if running { "In use" } else { "Off" })
}

/// `outputChanged` — only a Bluetooth default device announces, and only
/// when `announce` is on (the initial read is silent).
pub fn output_announce(
    announce: bool,
    is_bluetooth: bool,
    device_name: Option<String>,
) -> Option<PostRequest> {
    if !announce || !is_bluetooth {
        return None;
    }
    let name = device_name.unwrap_or_else(|| "Headphones".to_string());
    let symbol = if name.to_lowercase().contains("airpods") {
        "airpods"
    } else {
        "headphones"
    };
    Some(PostRequest::new("airpods", symbol, "#FFFFFF", &name).with_detail("Connected"))
}

/// `AudioDeviceWatch` — one CoreAudio listener on one device. `watch`
/// removes the previous registration before adding, so switching the
/// default device can't pile up listeners; a failed add leaves the watch
/// empty. The HAL calls are injected.
#[derive(Default)]
pub struct AudioDeviceWatch {
    /// (device, property selector) currently registered.
    watched: Option<(u32, u32)>,
}

impl AudioDeviceWatch {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn device(&self) -> Option<u32> {
        self.watched.map(|w| w.0)
    }

    /// `watch(_:_:listener:)` — remove-then-add; `add`/`remove` return an
    /// OSStatus where 0 is `noErr`.
    pub fn watch(
        &mut self,
        device: u32,
        selector: u32,
        add: &mut dyn FnMut(u32, u32) -> i32,
        remove: &mut dyn FnMut(u32, u32) -> i32,
    ) {
        self.unwatch(remove);
        if add(device, selector) != 0 {
            return;
        }
        self.watched = Some((device, selector));
    }

    /// `unwatch()` — removes the registered listener, if there is one.
    pub fn unwatch(&mut self, remove: &mut dyn FnMut(u32, u32) -> i32) {
        if let Some((device, selector)) = self.watched.take() {
            let _ = remove(device, selector);
        }
    }
}

/// `DownloadFilter.isSettled` — dot-files, browser part extensions and
/// names containing `~` are in-flight, not landed. (Note: distinct from
/// `tray`'s `is_settled`, which treats `~` as a prefix.)
pub fn download_is_settled(name: &str) -> bool {
    if name.is_empty() {
        return false;
    }
    let lower = name.to_lowercase();
    if lower.starts_with('.') {
        return false;
    }
    if lower.ends_with(".download") || lower.ends_with(".crdownload") || lower.ends_with(".part") {
        return false;
    }
    !name.contains('~')
}

/// `DownloadFilter.SizeCheck`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SizeCheck {
    Landed,
    Wait,
    GiveUp,
}

/// `DownloadFilter.maxChecks`.
pub const DOWNLOAD_MAX_CHECKS: i32 = 200;

/// `DownloadFilter.sizeCheck` — same size twice means landed; still
/// growing waits until `maxChecks`, then gives up.
pub fn download_size_check(previous: i64, current: i64, checks: i32) -> SizeCheck {
    if previous == current {
        return SizeCheck::Landed;
    }
    if checks >= DOWNLOAD_MAX_CHECKS {
        SizeCheck::GiveUp
    } else {
        SizeCheck::Wait
    }
}

/// `DownloadFilter.newSettledNames` — new settled names, sorted.
pub fn download_new_settled(before: &HashSet<String>, after: &[String]) -> Vec<String> {
    let mut names: Vec<String> = after
        .iter()
        .filter(|n| download_is_settled(n) && !before.contains(*n))
        .cloned()
        .collect();
    names.sort();
    names
}

/// `DownloadSizeFormatter.string` — deterministic binary units.
pub fn download_size_string(bytes: i64) -> String {
    if bytes < 1024 {
        return format!("{bytes} B");
    }
    let units = ["KB", "MB", "GB", "TB"];
    let mut value = bytes as f64 / 1024.0;
    let mut index = 0;
    while value >= 1024.0 && index < units.len() - 1 {
        value /= 1024.0;
        index += 1;
    }
    let rounded = (value * 10.0).round() / 10.0;
    if rounded.fract() == 0.0 {
        format!("{rounded:.0} {}", units[index])
    } else {
        format!("{rounded:.1} {}", units[index])
    }
}

/// `BluetoothBatteryParser` — level/name keys in priority order.
pub mod bluetooth_battery_parser {
    use std::collections::HashMap;

    const LEVEL_KEYS: [&str; 3] = ["BatteryPercent", "BatteryLevel", "batteryLevel"];
    const NAME_KEYS: [&str; 3] = ["DeviceName", "Name", "IOBluetoothDeviceName"];

    /// `level(from:)` — first key with a readable 0…100 number.
    /// `properties` maps key → raw plist value reduced to (int?, string?).
    pub fn level(properties: &HashMap<String, (Option<i64>, Option<String>)>) -> Option<i32> {
        for key in LEVEL_KEYS {
            if let Some((Some(n), _)) = properties.get(key) {
                if (0..=100).contains(n) {
                    return Some(*n as i32);
                }
            }
        }
        None
    }

    /// `name(from:)` — first key with a non-empty string.
    pub fn name(properties: &HashMap<String, (Option<i64>, Option<String>)>) -> Option<String> {
        for key in NAME_KEYS {
            if let Some((_, Some(s))) = properties.get(key) {
                if !s.is_empty() {
                    return Some(s.clone());
                }
            }
        }
        None
    }
}
