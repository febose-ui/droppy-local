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

// MARK: - ScreenshotMonitorService state

/// `ScreenshotItem` — the HUD card. `image`/`url` stay optional seams; the
/// AppKit layer carries the real NSImage.
#[derive(Clone, Debug, PartialEq)]
pub struct ScreenshotItem {
    pub id: String,
    pub filename: String,
    pub url: Option<String>,
    /// Seconds since epoch — `timestamp`.
    pub timestamp: f64,
    /// True while the card has a decoded image behind it.
    pub has_image: bool,
    pub extracted_text: Option<String>,
}

/// `visibleDuration` — the HUD hides itself this many seconds after the
/// last event unless the pointer rests on it.
pub const HUD_VISIBLE_SECONDS: f64 = 8.0;

/// What `copyToPasteboard` puts on the pasteboard, in Swift's order.
#[derive(Clone, Debug, PartialEq)]
pub enum PasteboardWrite {
    /// url + image — both objects are written.
    UrlAndImage(String),
    /// image only.
    ImageOnly,
    /// No image at all — the filename string.
    Filename(String),
    /// No card on screen — nothing happens.
    Nothing,
}

/// The Clips draft `pinScreenshot` adds.
#[derive(Clone, Debug, PartialEq)]
pub struct PinnedClip {
    /// `item.url?.path ?? item.filename`
    pub text: String,
    pub detail: &'static str,
    pub pinned: bool,
}

/// `ScreenshotMonitorService` minus the DispatchSource/watchdog seams —
/// triggerHUD, the dismiss decision, pasteboard/pin actions, annotation
/// accept, and the two generation counters that keep stale work off the
/// card.
pub struct ScreenshotMonitor {
    pub is_hud_visible: bool,
    pub is_extracting_text: bool,
    /// `isHovered` — set by the island while the pointer rests on the HUD.
    pub is_hovered: bool,
    pub annotation_notice: Option<String>,
    pub latest: Option<ScreenshotItem>,
    /// `lastShownURL` — each screenshot announces once.
    pub last_shown: Option<String>,
    screenshot_check_generation: u64,
    extraction_generation: u64,
}

/// What a scheduled dismiss check decides when it fires.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DismissDecision {
    /// Pointer on the card or OCR running — schedule another 8 s check.
    Reschedule,
    /// Clear the card.
    Dismiss,
}

impl Default for ScreenshotMonitor {
    fn default() -> Self {
        Self::new()
    }
}

impl ScreenshotMonitor {
    pub fn new() -> Self {
        Self {
            is_hud_visible: false,
            is_extracting_text: false,
            is_hovered: false,
            annotation_notice: None,
            latest: None,
            last_shown: None,
            screenshot_check_generation: 0,
            extraction_generation: 0,
        }
    }

    /// `triggerHUD` — a new card invalidates any recognition for the
    /// previous one, clears the notice, and starts a fresh dismiss cycle.
    pub fn trigger_hud(&mut self, item: ScreenshotItem) {
        self.extraction_generation = self.extraction_generation.wrapping_add(1);
        self.is_extracting_text = false;
        self.annotation_notice = None;
        self.latest = Some(item);
        self.is_hud_visible = true;
        // The caller schedules `HUD_VISIBLE_SECONDS`.
    }

    /// The body of the dismiss work item: hovered or extracting means
    /// reschedule, not dismiss — the HUD waits.
    pub fn dismiss_decision(&self) -> DismissDecision {
        if self.is_hovered || self.is_extracting_text {
            DismissDecision::Reschedule
        } else {
            DismissDecision::Dismiss
        }
    }

    /// `dismiss()` — hides the card; the pending check is cancelled by the
    /// caller side.
    pub fn dismiss(&mut self) {
        self.is_hud_visible = false;
    }

    /// `isHovered` didSet — every assignment to false while the HUD is up
    /// schedules a fresh dismiss (`if !isHovered, isHUDVisible` — no edge).
    pub fn set_hovered(&mut self, hovered: bool) -> bool {
        self.is_hovered = hovered;
        !hovered && self.is_hud_visible
    }

    /// `copyToPasteboard` — url+image, image, or the filename string.
    pub fn copy_to_pasteboard(&self) -> PasteboardWrite {
        let Some(item) = &self.latest else {
            return PasteboardWrite::Nothing;
        };
        match (item.url.clone(), item.has_image) {
            (Some(url), true) => PasteboardWrite::UrlAndImage(url),
            (_, true) => PasteboardWrite::ImageOnly,
            _ => PasteboardWrite::Filename(item.filename.clone()),
        }
    }

    /// `pinScreenshot` — the pinned Clips draft.
    pub fn pinned_clip(&self) -> Option<PinnedClip> {
        self.latest.as_ref().map(|item| PinnedClip {
            text: item.url.clone().unwrap_or_else(|| item.filename.clone()),
            detail: "Pinned Screenshot",
            pinned: true,
        })
    }

    /// `acceptAnnotation` — the notice names the saved file when the URL is
    /// known; the card adopts the new filename/URL when supplied.
    pub fn accept_annotation(&mut self, has_image: bool, url: Option<&str>, now: f64) {
        self.annotation_notice = Some(match url {
            Some(u) => format!("Saved {}", last_path(u)),
            None => "Saved a copy".into(),
        });
        let filename = url
            .map(last_path)
            .map(str::to_string)
            .or_else(|| self.latest.as_ref().map(|i| i.filename.clone()))
            .unwrap_or_else(|| "Screenshot.png".into());
        let existing_url = self.latest.as_ref().and_then(|i| i.url.clone());
        self.latest = Some(ScreenshotItem {
            id: new_annotation_id(self.latest.as_ref().map(|i| i.id.as_str())),
            filename,
            url: url.map(str::to_string).or(existing_url),
            timestamp: now,
            has_image,
            extracted_text: None,
        });
        if !self.is_hud_visible {
            self.is_hud_visible = true;
        }
    }

    /// `extractText`'s guard — no decodable image writes the failure string
    /// straight onto the card (no generation bump); a decodable one bumps
    /// the generation and marks extraction running.
    pub fn begin_extraction(&mut self, has_decodable_image: bool) -> Option<u64> {
        let item = self.latest.as_ref()?;
        if !has_decodable_image || !item.has_image {
            if let Some(item) = self.latest.as_mut() {
                item.extracted_text = Some("Couldn't read this screenshot".into());
            }
            return None;
        }
        self.extraction_generation = self.extraction_generation.wrapping_add(1);
        let generation = self.extraction_generation;
        self.is_extracting_text = true;
        Some(generation)
    }

    /// `applyExtractedText` — a stale generation or a replaced card drops
    /// the result entirely. Returns the text the pasteboard takes.
    pub fn apply_extracted(
        &mut self,
        text: &str,
        from_id: &str,
        generation: u64,
    ) -> Option<String> {
        if self.extraction_generation != generation {
            return None;
        }
        self.is_extracting_text = false;
        let item_id = self.latest.as_ref().map(|i| i.id.as_str());
        let applied = applied_text(item_id, from_id, text)?;
        if let Some(item) = self.latest.as_mut() {
            item.extracted_text = Some(applied.clone());
        }
        Some(applied)
    }

    /// `checkForNewScreenshots`'s main-actor half: stale generation or an
    /// already-shown file means no announce; a fresh one takes the card.
    pub fn maybe_announce(&mut self, url: &str, generation: u64, item: ScreenshotItem) -> bool {
        if self.screenshot_check_generation != generation {
            return false;
        }
        if self.last_shown.as_deref() == Some(url) {
            return false;
        }
        self.last_shown = Some(url.to_string());
        self.trigger_hud(item);
        true
    }

    /// The generation `checkForNewScreenshots` bumps to on every folder
    /// write — only the newest check may announce.
    pub fn next_check_generation(&mut self) -> u64 {
        self.screenshot_check_generation = self.screenshot_check_generation.wrapping_add(1);
        self.screenshot_check_generation
    }
}

/// `acceptAnnotation` mints a fresh item — the annotated copy is a new
/// card, so a still-running recognition for the old one can't land on it.
/// The id is unique per call.
fn new_annotation_id(_previous: Option<&str>) -> String {
    crate::tray::uuid_simple()
}

fn last_path(url: &str) -> &str {
    url.rsplit('/').next().unwrap_or(url)
}

/// `screenshotFolder()` — the user's Screenshot-app `location` choice when
/// it expands to a real directory, else the Desktop. `expand` covers
/// `expandingTildeInPath`; `dir_exists` covers FileManager's isDirectory.
pub fn screenshot_folder(
    isolated: bool,
    custom_location: Option<&str>,
    home: &str,
    expand: impl Fn(&str) -> String,
    dir_exists: impl Fn(&str) -> bool,
) -> Option<String> {
    if isolated {
        return Some(format!("{home}/Desktop"));
    }
    if let Some(custom) = custom_location.filter(|c| !c.is_empty()) {
        let url = expand(custom);
        if dir_exists(&url) {
            return Some(url);
        }
    }
    Some(format!("{home}/Desktop"))
}

// MARK: - ImageDownsampler budget

/// `artworkPixels` — the largest artwork drawn (the Large player) at 2x.
pub const ARTWORK_PIXELS: i32 = 640;
/// `queuePixels` — Playing Next rows.
pub const QUEUE_PIXELS: i32 = 96;

// MARK: - ClipboardCaptureReader's picks

use crate::clips::ClipType;

/// The reader's code heuristic — pasted text that looks like code is
/// filed `.code`.
pub fn text_clip_type(text: &str) -> ClipType {
    if text.contains("func ") || text.contains("import ") || text.contains("class ") {
        ClipType::Code
    } else {
        ClipType::All
    }
}

/// `ClipboardService.copiedImageDetail` — the literal the item's detail
/// carries for an image copy.
pub const COPIED_IMAGE_DETAIL: &str = "Copied image";
/// File-copy details: "N files" for a group, "Copied file" for one.
pub fn copied_file_detail(group_count: Option<usize>) -> String {
    group_count
        .map(|c| format!("{c} files"))
        .unwrap_or_else(|| "Copied file".to_string())
}

/// One repeated path in a copy records once — delegates to
/// `ClipboardItem::group_paths`, whose contract this is.
pub fn group_paths(paths: &[String]) -> Option<Vec<String>> {
    crate::clips::ClipboardItem::group_paths(Some(paths.to_vec()))
}
