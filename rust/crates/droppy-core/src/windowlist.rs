//! `WindowList` + `IslandMenuTracking` — the on-screen window filter and
//! the menu-tracking set. CGWindowList/NotificationCenter stay seams.

/// `WindowEntry` — one normal-layer, named on-screen window.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct WindowEntry {
    /// `kCGWindowNumber` — the entry's `id`.
    pub number: i32,
    /// `kCGWindowOwnerName`
    pub owner: String,
    /// `kCGWindowName`
    pub title: String,
}

/// One raw CGWindowList dictionary, reduced to the keys `entries` reads.
#[derive(Clone, Debug, Default)]
pub struct RawWindow {
    /// `kCGWindowLayer` — absent decodes as `-1`, like the `?? -1`.
    pub layer: Option<i64>,
    /// `kCGWindowName` — must exist and be non-empty.
    pub name: Option<String>,
    /// `kCGWindowOwnerName` — must exist and be non-empty.
    pub owner: Option<String>,
    /// `kCGWindowNumber` — absent decodes as `0`.
    pub number: Option<i32>,
}

/// `WindowList.entries(from:)` — layer 0 only, title and owner both
/// present and non-empty; everything else is dropped. Order preserved.
pub fn window_entries(raw: &[RawWindow]) -> Vec<WindowEntry> {
    raw.iter()
        .filter_map(|info| {
            if info.layer.unwrap_or(-1) != 0 {
                return None;
            }
            let title = info.name.as_ref().filter(|t| !t.is_empty())?;
            let owner = info.owner.as_ref().filter(|o| !o.is_empty())?;
            Some(WindowEntry {
                number: info.number.unwrap_or(0),
                owner: owner.clone(),
                title: title.clone(),
            })
        })
        .collect()
}

/// `IslandMenuTracking` — a menu under tracking holds the island open:
/// begin adds the menu's identity, end removes it, `isTracking` is simply
/// "the set is non-empty".
#[derive(Default)]
pub struct MenuTracker {
    menus: std::collections::HashSet<usize>,
}

impl MenuTracker {
    pub fn new() -> Self {
        Self::default()
    }

    /// `didBeginTrackingNotification` for this menu.
    pub fn begin(&mut self, menu: usize) {
        self.menus.insert(menu);
    }

    /// `didEndTrackingNotification`.
    pub fn end(&mut self, menu: usize) {
        self.menus.remove(&menu);
    }

    /// `isTracking` — any tracked menu keeps the anchor.
    pub fn is_tracking(&self) -> bool {
        !self.menus.is_empty()
    }

    /// `stop()` — observers removed, the set cleared.
    pub fn stop(&mut self) {
        self.menus.clear();
    }
}
