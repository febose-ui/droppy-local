//! `WindowPickerFilter`, `CaptureNaming` and the `ScreenshotMonitorService`
//! pure predicates — the capture/window rules that must behave identically
//! when the surfaces move to AppKit.

/// A Quartz rect: origin + size, edge-inclusivity decided per call.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct CaptureWindow {
    pub id: u32,
    pub owner_pid: i32,
    pub layer: i32,
    pub on_screen: bool,
    pub frame: Rect,
}

/// `NotchPanel.pointerHolds` — inclusive on EVERY edge plus margin.
/// `CGRect.contains` leaves out the right/bottom edges, which made the
/// island flicker and made window-pick clicks land on the window behind.
pub fn pointer_holds(px: f64, py: f64, frame: Rect, margin: f64) -> bool {
    px >= frame.x - margin
        && px <= frame.x + frame.w + margin
        && py >= frame.y - margin
        && py <= frame.y + frame.h + margin
}

/// On-screen, normal-layer windows of a useful size that are not ours —
/// the island and every other Droppy panel are excluded so a capture never
/// picks the app itself. Order preserved (front-to-back).
pub fn pickable(
    windows: &[CaptureWindow],
    excluding_owner: Option<i32>,
    minimum_side: f64,
) -> Vec<CaptureWindow> {
    windows
        .iter()
        .filter(|w| {
            w.on_screen
                && w.layer == 0
                && Some(w.owner_pid) != excluding_owner
                && w.frame.w >= minimum_side
                && w.frame.h >= minimum_side
        })
        .cloned()
        .collect()
}

/// The front-most pickable window under a point — inclusive on every edge.
pub fn topmost_at(px: f64, py: f64, windows: &[CaptureWindow]) -> Option<CaptureWindow> {
    windows
        .iter()
        .find(|w| pointer_holds(px, py, w.frame, 0.0))
        .cloned()
}

/// Arrow-key cycling: wraps through the pickable list in z-order. With no
/// current id it starts at the front-most window.
pub fn next_window(windows: &[CaptureWindow], after: Option<u32>) -> Option<CaptureWindow> {
    if windows.is_empty() {
        return None;
    }
    let Some(id) = after else {
        return windows.first().cloned();
    };
    let Some(index) = windows.iter().position(|w| w.id == id) else {
        return windows.first().cloned();
    };
    Some(windows[(index + 1) % windows.len()].clone())
}

/// `CaptureNaming.uniqueDestination` — "never overwrite": "Capture 2",
/// "Capture 3", … until a free name. `exists` keeps it testable.
pub fn unique_destination(
    base: &str,
    ext: &str,
    folder: &str,
    exists: &dyn Fn(&str) -> bool,
) -> String {
    let trimmed = base.trim();
    let base = if trimmed.is_empty() {
        "Capture"
    } else {
        trimmed
    };
    let mut candidate = format!("{folder}/{base}.{ext}");
    let mut number = 2;
    while exists(&candidate) {
        candidate = format!("{folder}/{base} {number}.{ext}");
        number += 1;
    }
    candidate
}

/// `CaptureTime.clampedRange` — clamps a requested range into `[0, duration]`.
/// None when the duration is unknown or the surviving range is too short.
pub fn clamped_range(
    start: f64,
    end: f64,
    duration: f64,
    minimum_length: f64,
) -> Option<(f64, f64)> {
    if !(duration.is_finite() && duration > 0.0 && start.is_finite() && end.is_finite()) {
        return None;
    }
    let lower = start.clamp(0.0, duration);
    let upper = end.clamp(0.0, duration);
    (upper - lower >= minimum_length).then_some((lower, upper))
}

/// `CaptureTime.clock` — "MM:SS" of the floored seconds.
pub fn clock(seconds: f64) -> String {
    let total = seconds.floor().max(0.0) as u64;
    format!("{:02}:{:02}", total / 60, total % 60)
}

// MARK: - ScreenshotMonitorService predicates

/// macOS names new screenshots either "Screenshot …" or "Screen Shot …".
pub fn is_screenshot_name(name: &str) -> bool {
    name.starts_with("Screenshot") || name.starts_with("Screen Shot")
}

/// The newest screenshot written in the last five seconds, or none.
pub fn newest(entries: &[(String, f64)], now: f64) -> Option<&(String, f64)> {
    entries
        .iter()
        .filter(|(name, date)| {
            let base = name.rsplit('/').next().unwrap_or(name);
            is_screenshot_name(base) && now - *date < 5.0
        })
        .max_by(|a, b| a.1.partial_cmp(&b.1).unwrap_or(std::cmp::Ordering::Equal))
}

/// A recognition result applies only to the screenshot it came from —
/// another screenshot may have replaced the card mid-recognition.
pub fn applied_text(item_id: Option<&str>, from_id: &str, recognized: &str) -> Option<String> {
    if item_id != Some(from_id) {
        return None;
    }
    Some(if recognized.is_empty() {
        "No readable text detected".to_string()
    } else {
        recognized.to_string()
    })
}
