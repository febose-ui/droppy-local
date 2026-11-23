//! `CallModel` + `CallDetector` + `CallControls` — meeting detection from
//! public signals (window titles + running app names) and the
//! click-driven control map. Detection never opens anything; controls
//! only run through `perform` after the owner enables them.

use std::collections::HashMap;

/// `CallProvider` — Droppy's own classification, plain strings only.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum CallProvider {
    Zoom,
    Teams,
    GoogleMeet,
    Webex,
    Unknown,
}

impl CallProvider {
    /// `init(name:)` — only the four plain names are recognised.
    pub fn from_name(name: &str) -> Option<Self> {
        match name.to_lowercase().as_str() {
            "zoom" => Some(Self::Zoom),
            "microsoft teams" => Some(Self::Teams),
            "google meet" => Some(Self::GoogleMeet),
            "webex" => Some(Self::Webex),
            _ => None,
        }
    }

    /// `displayName`.
    pub fn display_name(&self) -> &'static str {
        match self {
            Self::Zoom => "Zoom",
            Self::Teams => "Microsoft Teams",
            Self::GoogleMeet => "Google Meet",
            Self::Webex => "Webex",
            Self::Unknown => "Meeting",
        }
    }

    /// `symbolName` — a generic SF Symbol, never a maker's logo.
    pub fn symbol_name(&self) -> &'static str {
        match self {
            Self::Unknown => "questionmark.video",
            _ => "video",
        }
    }
}

/// `CallControl` — the four controls the card can offer.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum CallControl {
    Mute,
    Camera,
    Share,
    Leave,
}

impl CallControl {
    pub const ALL: [Self; 4] = [Self::Mute, Self::Camera, Self::Share, Self::Leave];

    /// `label`.
    pub fn label(&self) -> &'static str {
        match self {
            Self::Mute => "Mute",
            Self::Camera => "Camera",
            Self::Share => "Share",
            Self::Leave => "Leave",
        }
    }

    /// `symbolName`.
    pub fn symbol_name(&self) -> &'static str {
        match self {
            Self::Mute => "mic.slash",
            Self::Camera => "video.slash",
            Self::Share => "rectangle.on.rectangle",
            Self::Leave => "phone.down",
        }
    }
}

/// `Keystroke` — a modifier-safe keystroke description.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Keystroke {
    pub key: String,
    pub command: bool,
    pub shift: bool,
    pub option: bool,
    pub control: bool,
}

impl Keystroke {
    pub fn new(key: &str) -> Self {
        Self {
            key: key.to_string(),
            ..Self::default()
        }
    }
}

/// `ControlAvailability` — a driveable shortcut or an honest reason.
#[derive(Clone, Debug, PartialEq)]
pub enum ControlAvailability {
    Available(Keystroke),
    Unavailable(String),
}

impl ControlAvailability {
    /// `unavailableReason`.
    pub fn unavailable_reason(&self) -> Option<&str> {
        match self {
            Self::Unavailable(reason) => Some(reason),
            _ => None,
        }
    }
}

/// `CallCapabilitySet` — what can be driven for one provider.
#[derive(Clone, Debug, PartialEq)]
pub struct CallCapabilitySet {
    pub provider: CallProvider,
    pub controls: HashMap<CallControl, ControlAvailability>,
    pub default_target: Option<String>,
}

impl CallCapabilitySet {
    /// `availability(for:)` — a missing entry is unavailable with the
    /// provider's name in the reason.
    pub fn availability(&self, control: CallControl) -> ControlAvailability {
        self.controls.get(&control).cloned().unwrap_or_else(|| {
            ControlAvailability::Unavailable(format!(
                "This control is not supported for {}.",
                self.provider.display_name()
            ))
        })
    }

    /// `isEntirelyUnavailable`.
    pub fn is_entirely_unavailable(&self) -> bool {
        CallControl::ALL
            .iter()
            .all(|c| self.availability(*c).unavailable_reason().is_some())
    }
}

/// `CallSession` — one detected call, built only from public signals.
#[derive(Clone, Debug, PartialEq)]
pub struct CallSession {
    pub provider: CallProvider,
    pub title: String,
    /// The process AppleScript targets — the native app or the browser
    /// owning the meeting tab.
    pub target_process: String,
    /// Unix seconds (the port's `Date` convention).
    pub started_at: f64,
    pub capabilities: CallCapabilitySet,
}

impl CallSession {
    /// `providerName`.
    pub fn provider_name(&self) -> &'static str {
        self.provider.display_name()
    }

    /// `elapsed(now:)`.
    pub fn elapsed(&self, now: f64) -> f64 {
        (now - self.started_at).max(0.0)
    }
}

/// `MeetingClassification` — classify a meeting URL without opening it.
#[derive(Clone, Debug, PartialEq)]
pub struct MeetingClassification {
    pub provider: CallProvider,
    pub provider_name: String,
    pub capabilities: CallCapabilitySet,
}

/// `CallEvents` — Notification.Name "droppy.call.statusChanged", key
/// "session".
pub const STATUS_CHANGED_NOTIFICATION: &str = "droppy.call.statusChanged";
pub const SESSION_KEY: &str = "session";

// MARK: - CallDetector

/// `CallDetector.Evidence` — running names + on-screen window entries.
#[derive(Clone, Debug, Default)]
pub struct CallEvidence {
    pub process_names: Vec<String>,
    /// (owner, title) pairs in `WindowList` order.
    pub windows: Vec<(String, String)>,
}

fn is_browser(owner_lower: &str) -> bool {
    const BROWSERS: [&str; 8] = [
        "chrome", "safari", "edge", "firefox", "arc", "brave", "opera", "chromium",
    ];
    BROWSERS.iter().any(|b| owner_lower.contains(b))
}

/// `genericTitle` — a native app's own name is not a meeting title.
fn generic_title(raw: &str, fallback: &str) -> String {
    let lowered = raw.to_lowercase();
    if raw.is_empty()
        || lowered == "zoom"
        || lowered == "zoom.us"
        || lowered == "microsoft teams"
        || lowered == "teams"
    {
        fallback.to_string()
    } else {
        raw.to_string()
    }
}

/// `displayTitle` — drop the trailing browser name; empty ⇒ "Meeting".
fn display_title(raw: &str) -> String {
    let mut title = raw.trim().to_string();
    for suffix in [
        " - Google Chrome",
        " - Safari",
        " - Microsoft Edge",
        " - Firefox",
        " - Arc",
        " - Brave Browser",
    ] {
        if title.ends_with(suffix) {
            title.truncate(title.len() - suffix.len());
            break;
        }
    }
    if title.is_empty() {
        "Meeting".to_string()
    } else {
        title
    }
}

/// `classify(window:)` — provider + human title + native target, or None.
/// `window` is (owner, title); returns (provider, title, target).
pub fn classify_window(window: &(String, String)) -> Option<(CallProvider, String, String)> {
    let owner = window.0.to_lowercase();
    let title = window.1.to_lowercase();
    let raw = window.1.trim();

    if owner.contains("zoom") {
        return Some((
            CallProvider::Zoom,
            generic_title(raw, "Zoom Meeting"),
            window.0.clone(),
        ));
    }
    if owner.contains("microsoft teams") || owner == "teams" {
        return Some((
            CallProvider::Teams,
            generic_title(raw, "Microsoft Teams Meeting"),
            window.0.clone(),
        ));
    }
    if is_browser(&owner) {
        if title.contains("meet.google.com") || title.contains("google meet") {
            return Some((
                CallProvider::GoogleMeet,
                display_title(raw),
                window.0.clone(),
            ));
        }
        if title.contains("teams.live.com") || title.contains("microsoft teams") {
            return Some((CallProvider::Teams, display_title(raw), window.0.clone()));
        }
    }
    None
}

/// `target(for:evidence:)` — a native app's running process name beats a
/// (possibly localised) window owner.
fn control_target(
    provider: CallProvider,
    classified_target: &str,
    evidence: &CallEvidence,
) -> String {
    match provider {
        CallProvider::Zoom => evidence
            .process_names
            .iter()
            .find(|n| n.to_lowercase().contains("zoom"))
            .cloned()
            .unwrap_or_else(|| classified_target.to_string()),
        CallProvider::Teams => evidence
            .process_names
            .iter()
            .find(|n| n.to_lowercase().contains("teams"))
            .cloned()
            .unwrap_or_else(|| classified_target.to_string()),
        _ => classified_target.to_string(),
    }
}

/// `detect(_:now:)` — native-app windows win over browser tabs; the first
/// match otherwise. `now` is unix seconds.
pub fn detect_call(evidence: &CallEvidence, now: f64) -> Option<CallSession> {
    let mut matches: Vec<(String, CallProvider, String, String)> = Vec::new();
    for window in &evidence.windows {
        if let Some((provider, title, target)) = classify_window(window) {
            matches.push((window.0.to_lowercase(), provider, title, target));
        }
    }
    let chosen = matches
        .iter()
        .find(|(owner, _, _, _)| !is_browser(owner))
        .or_else(|| matches.first())?;
    let (_, provider, title, classified_target) = chosen;
    let capabilities = call_capabilities(*provider);
    Some(CallSession {
        provider: *provider,
        title: title.clone(),
        target_process: control_target(*provider, classified_target, evidence),
        started_at: now,
        capabilities,
    })
}

// MARK: - CallControls

/// `CallControlMap.notControllable` — the exact prefix for anything this
/// build cannot drive.
pub const NOT_CONTROLLABLE: &str = "Not controllable in this build";

fn unavailable_set(provider: CallProvider, reason: &str) -> CallCapabilitySet {
    CallCapabilitySet {
        provider,
        controls: CallControl::ALL
            .iter()
            .map(|c| (*c, ControlAvailability::Unavailable(reason.to_string())))
            .collect(),
        default_target: None,
    }
}

/// `CallControlMap.capabilities(for:)` — default keystrokes per provider.
pub fn call_capabilities(provider: CallProvider) -> CallCapabilitySet {
    match provider {
        CallProvider::Zoom => CallCapabilitySet {
            provider,
            controls: [
                (CallControl::Mute, ks("a", true, true, false, false)),
                (CallControl::Camera, ks("v", true, true, false, false)),
                (CallControl::Share, ks("s", true, true, false, false)),
                (CallControl::Leave, ks("w", true, false, false, false)),
            ]
            .into_iter()
            .collect(),
            default_target: Some("zoom.us".to_string()),
        },
        CallProvider::Teams => CallCapabilitySet {
            provider,
            controls: [
                (CallControl::Mute, ks("m", true, true, false, false)),
                (CallControl::Camera, ks("o", true, true, false, false)),
                (CallControl::Share, ks("e", true, true, false, false)),
                (CallControl::Leave, ks("w", true, false, false, false)),
            ]
            .into_iter()
            .collect(),
            default_target: Some("Microsoft Teams".to_string()),
        },
        // Browser shortcuts go to whichever browser owns the meeting tab.
        CallProvider::GoogleMeet => CallCapabilitySet {
            provider,
            controls: [
                (CallControl::Mute, ks("d", true, false, false, false)),
                (CallControl::Camera, ks("e", true, false, false, false)),
                (CallControl::Share, ks("s", true, true, false, false)),
                (CallControl::Leave, ks("w", true, false, false, false)),
            ]
            .into_iter()
            .collect(),
            default_target: None,
        },
        CallProvider::Webex => {
            unavailable_set(provider, "Webex shortcuts are not verified in this build.")
        }
        CallProvider::Unknown => unavailable_set(provider, "Unrecognised meeting provider."),
    }
}

fn ks(key: &str, command: bool, shift: bool, option: bool, control: bool) -> ControlAvailability {
    ControlAvailability::Available(Keystroke {
        key: key.to_string(),
        command,
        shift,
        option,
        control,
    })
}

// MARK: - AppleScriptBuilder

/// `AppleScriptBuilder.quote` — escapes `\` and `"`, drops line
/// separators so a value stays inside one string literal.
pub fn applescript_quote(value: &str) -> String {
    let one_line: String = value.chars().filter(|c| *c != '\n' && *c != '\r').collect();
    let escaped = one_line.replace('\\', "\\\\").replace('"', "\\\"");
    format!("\"{escaped}\"")
}

/// `modifiers(_:)`.
pub fn applescript_modifiers(key: &Keystroke) -> String {
    let mut parts = Vec::new();
    if key.command {
        parts.push("command down");
    }
    if key.shift {
        parts.push("shift down");
    }
    if key.option {
        parts.push("option down");
    }
    if key.control {
        parts.push("control down");
    }
    parts.join(", ")
}

/// `keystrokeScript(process:key:)` — the System Events script text.
pub fn keystroke_script(process: &str, key: &Keystroke) -> String {
    let using = applescript_modifiers(key);
    let clause = if using.is_empty() {
        String::new()
    } else {
        format!(" using {{{using}}}")
    };
    format!(
        "tell application \"System Events\"\n    tell process {}\n        keystroke {}{}\n    end tell\nend tell",
        applescript_quote(process),
        applescript_quote(&key.key),
        clause
    )
}

// MARK: - CallSettings + results

/// `CallSettings.controlsEnabledKey` — meeting controls default OFF.
pub const CONTROLS_ENABLED_KEY: &str = "settings.meetings.controls";

/// `CallSettings.controlsEnabled(_:)` — absent ⇒ false.
pub fn controls_enabled(get: impl Fn(&str) -> Option<bool>) -> bool {
    get(CONTROLS_ENABLED_KEY).unwrap_or(false)
}

/// `CallPermission`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CallPermission {
    Accessibility,
    Automation,
}

impl CallPermission {
    /// `settingsURL`.
    pub fn settings_url(&self) -> &'static str {
        match self {
            Self::Accessibility => {
                "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
            }
            Self::Automation => {
                "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
            }
        }
    }

    /// `label`.
    pub fn label(&self) -> &'static str {
        match self {
            Self::Accessibility => "Accessibility access needed to send meeting keys.",
            Self::Automation => "Automation access needed to control System Events.",
        }
    }
}

/// `CallScriptResult`.
#[derive(Clone, Debug, PartialEq)]
pub enum CallScriptResult {
    Success,
    Denied,
    Failed(String),
}

/// `runScript`'s error mapping — -1743/-25211 are the Automation
/// authorisation errors.
pub fn script_result(error_code: Option<i64>) -> CallScriptResult {
    match error_code {
        None => CallScriptResult::Success,
        Some(-1743) | Some(-25211) => CallScriptResult::Denied,
        Some(code) => CallScriptResult::Failed(format!(
            "The app refused the shortcut (error {code}). Check its default bindings."
        )),
    }
}

/// `CallControlResult`.
#[derive(Clone, Debug, PartialEq)]
pub enum CallControlResult {
    Ran(CallControl),
    FeatureOff,
    Unavailable(String),
    NeedsPermission(CallPermission),
    Failed(String),
}

impl CallControlResult {
    /// `statusLine`.
    pub fn status_line(&self) -> String {
        match self {
            Self::Ran(control) => format!("{} sent.", control.label()),
            Self::FeatureOff => "Turn on meeting controls in Settings first.".to_string(),
            Self::Unavailable(reason) => reason.clone(),
            Self::NeedsPermission(permission) => permission.label().to_string(),
            Self::Failed(reason) => reason.clone(),
        }
    }
}

/// `CallControlExecutor.perform`'s decision chain — every side effect
/// (permission panes, the script run) is a caller seam; this returns what
/// the click *would* do.
#[derive(Clone, Debug, PartialEq)]
pub enum PerformPlan {
    /// Returned result plus an optional permission pane to open.
    Done(CallControlResult),
    /// Run this script; the caller maps the `CallScriptResult` through
    /// `script_result` → final outcome (denied opens Automation prefs).
    RunScript(String),
}

/// `perform` up to the script boundary — nil session, unsupported
/// control, feature off, and Accessibility checks all resolve here.
pub fn perform_plan(
    control: CallControl,
    session: Option<&CallSession>,
    enabled: bool,
    accessibility_granted: bool,
) -> (Option<CallPermission>, PerformPlan) {
    let Some(session) = session else {
        return (
            None,
            PerformPlan::Done(CallControlResult::Unavailable(
                "No active call to control.".to_string(),
            )),
        );
    };
    let key = match session.capabilities.availability(control) {
        ControlAvailability::Unavailable(reason) => {
            return (
                None,
                PerformPlan::Done(CallControlResult::Unavailable(format!(
                    "{NOT_CONTROLLABLE} — {reason}"
                ))),
            );
        }
        ControlAvailability::Available(shortcut) => shortcut,
    };
    if !enabled {
        return (None, PerformPlan::Done(CallControlResult::FeatureOff));
    }
    if !accessibility_granted {
        return (
            Some(CallPermission::Accessibility),
            PerformPlan::Done(CallControlResult::NeedsPermission(
                CallPermission::Accessibility,
            )),
        );
    }
    (
        None,
        PerformPlan::RunScript(keystroke_script(&session.target_process, &key)),
    )
}

/// `perform`'s tail — map a script result to the outcome (and the pane a
/// denied run opens).
pub fn script_outcome(
    control: CallControl,
    result: CallScriptResult,
) -> (Option<CallPermission>, CallControlResult) {
    match result {
        CallScriptResult::Success => (None, CallControlResult::Ran(control)),
        CallScriptResult::Denied => (
            Some(CallPermission::Automation),
            CallControlResult::NeedsPermission(CallPermission::Automation),
        ),
        CallScriptResult::Failed(reason) => (None, CallControlResult::Failed(reason)),
    }
}
