//! `CommandCenterModel` — the board's persisted configuration. Pure value
//! transformations; UserDefaults stays a seam (`load`/`save` are bytes in,
//! bytes out).

use serde::{Deserialize, Serialize};
use std::collections::HashSet;

/// `commandCenter.layout.v1`.
pub const STORAGE_KEY: &str = "commandCenter.layout.v1";

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum CommandCenterLayout {
    List,
    Grid,
    Focus,
}

impl CommandCenterLayout {
    /// Columns used when drawing the layout (the focus strip flows sideways).
    pub fn columns(self) -> usize {
        match self {
            Self::Grid => 2,
            Self::List | Self::Focus => 1,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum CommandCenterPage {
    Playback,
    System,
    Tools,
}

impl CommandCenterPage {
    pub const ALL: [Self; 3] = [Self::Playback, Self::System, Self::Tools];
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum CommandTileId {
    Playback,
    StayAwake,
    Connectivity,
    Brightness,
    Output,
    Screenshot,
    Launcher,
    Timers,
}

impl CommandTileId {
    pub const ALL: [Self; 8] = [
        Self::Playback,
        Self::StayAwake,
        Self::Connectivity,
        Self::Brightness,
        Self::Output,
        Self::Screenshot,
        Self::Launcher,
        Self::Timers,
    ];

    /// Where the tile lives on a fresh board.
    pub fn default_page(self) -> CommandCenterPage {
        match self {
            Self::Playback | Self::Output => CommandCenterPage::Playback,
            Self::StayAwake | Self::Connectivity | Self::Brightness => CommandCenterPage::System,
            Self::Screenshot | Self::Launcher | Self::Timers => CommandCenterPage::Tools,
        }
    }
}

/// Honest capability: a tile that can't act never draws a working switch.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CapabilityStatus {
    Live,
    Partial,
    ReadOnly,
    ComingLater,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CommandTileCapability {
    pub status: CapabilityStatus,
    pub label: &'static str,
    pub is_interactive: bool,
}

impl CommandTileId {
    /// What the tile can actually do — mirrored 1:1 with the Swift table.
    pub fn capability(self) -> CommandTileCapability {
        use CapabilityStatus as S;
        let (status, label, is_interactive) = match self {
            Self::Playback => (S::Live, "Live · Music and Spotify playback", true),
            Self::StayAwake => (S::Live, "Live · power assertion", true),
            Self::Connectivity => (
                S::Partial,
                "Network type · Bluetooth needs a private API",
                false,
            ),
            Self::Brightness => (
                S::ReadOnly,
                "Read-only · adjusting needs a private API",
                false,
            ),
            Self::Output => (S::Live, "Live · system audio devices", true),
            Self::Screenshot => (S::Live, "Live · watches the screenshot folder", true),
            Self::Launcher => (S::Live, "Posts a Pulse open request", true),
            Self::Timers => (
                S::Live,
                "Live · focus/break timer droplet, start and pause",
                true,
            ),
        };
        CommandTileCapability {
            status,
            label,
            is_interactive,
        }
    }
}

/// One tile's home — an array of placements keeps the JSON deterministic.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct CommandCenterPlacement {
    pub tile: CommandTileId,
    pub page: CommandCenterPage,
}

/// The whole board: layout, page order and every tile's home.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct CommandCenterConfiguration {
    pub layout: CommandCenterLayout,
    #[serde(rename = "pageOrder")]
    pub page_order: Vec<CommandCenterPage>,
    pub tiles: Vec<CommandCenterPlacement>,
}

impl Default for CommandCenterConfiguration {
    fn default() -> Self {
        Self {
            layout: CommandCenterLayout::Grid,
            page_order: CommandCenterPage::ALL.to_vec(),
            tiles: CommandTileId::ALL
                .iter()
                .map(|&tile| CommandCenterPlacement {
                    tile,
                    page: tile.default_page(),
                })
                .collect(),
        }
    }
}

impl CommandCenterConfiguration {
    /// `maxPages` — the board never shows more pages than exist.
    pub const MAX_PAGES: usize = 3;

    pub fn page_for(&self, tile: CommandTileId) -> Option<CommandCenterPage> {
        self.tiles.iter().find(|p| p.tile == tile).map(|p| p.page)
    }

    /// First placement wins on duplicates.
    pub fn tiles_on(&self, page: CommandCenterPage) -> Vec<CommandTileId> {
        let mut placed = std::collections::HashMap::new();
        for p in &self.tiles {
            placed.entry(p.tile).or_insert(p.page);
        }
        CommandTileId::ALL
            .iter()
            .copied()
            .filter(|t| placed.get(t) == Some(&page))
            .collect()
    }

    /// False for duplicate/empty/over-long page orders, duplicate tiles, or
    /// a tile parked on a page that is not in the order.
    pub fn is_valid(&self) -> bool {
        if self.page_order.is_empty()
            || self.page_order.len() > Self::MAX_PAGES
            || self.page_order.iter().collect::<HashSet<_>>().len() != self.page_order.len()
        {
            return false;
        }
        let pages: HashSet<_> = self.page_order.iter().collect();
        let mut seen = HashSet::new();
        for placement in &self.tiles {
            if !pages.contains(&placement.page) || !seen.insert(placement.tile) {
                return false;
            }
        }
        true
    }

    /// `capped()` — unique page order ≤ maxPages; tiles on removed pages
    /// move to the first remaining page so none is silently lost.
    pub fn capped(&self) -> Self {
        let mut order: Vec<CommandCenterPage> = Vec::new();
        for &page in &self.page_order {
            if order.len() >= Self::MAX_PAGES {
                break;
            }
            if !order.contains(&page) {
                order.push(page);
            }
        }
        if order.is_empty() {
            order = CommandCenterPage::ALL.to_vec();
        }
        let mut result = self.clone();
        result.page_order = order.clone();
        result.tiles = self
            .tiles
            .iter()
            .map(|p| {
                if order.contains(&p.page) {
                    *p
                } else {
                    CommandCenterPlacement {
                        tile: p.tile,
                        page: order[0],
                    }
                }
            })
            .collect();
        result
    }

    /// `validated()` — caps pages and drops duplicate/orphaned placements;
    /// a deliberately reduced tile set stays reduced.
    pub fn validated(&self) -> Self {
        let capped = self.capped();
        let order = capped.page_order.clone();
        let mut seen = HashSet::new();
        let mut placements = Vec::new();
        for &placement in &capped.tiles {
            if order.contains(&placement.page) && seen.insert(placement.tile) {
                placements.push(placement);
            }
        }
        Self {
            tiles: placements,
            ..capped
        }
    }

    /// `moving(_:to:)` — moves a tile, adding it first if missing; a page
    /// not in the order is a no-op.
    pub fn moving(&self, tile: CommandTileId, page: CommandCenterPage) -> Self {
        if !self.page_order.contains(&page) {
            return self.clone();
        }
        let mut result = self.clone();
        if let Some(p) = result.tiles.iter_mut().find(|p| p.tile == tile) {
            p.page = page;
        } else {
            result.tiles.push(CommandCenterPlacement { tile, page });
        }
        result
    }

    /// `adding(_:to:)` — a tile already on the board is left where it is.
    pub fn adding(&self, tile: CommandTileId, page: CommandCenterPage) -> Self {
        if !self.page_order.contains(&page) || self.page_for(tile).is_some() {
            return self.clone();
        }
        let mut result = self.clone();
        result.tiles.push(CommandCenterPlacement { tile, page });
        result
    }

    /// `removing(_:)` — drops every placement of the tile.
    pub fn removing(&self, tile: CommandTileId) -> Self {
        let mut result = self.clone();
        result.tiles.retain(|p| p.tile != tile);
        result
    }

    /// `movingPage(_:by:)` — swaps with a neighbour; out-of-range no-ops.
    pub fn moving_page(&self, page: CommandCenterPage, delta: i64) -> Self {
        let Some(from) = self.page_order.iter().position(|p| *p == page) else {
            return self.clone();
        };
        let to = from as i64 + delta;
        if delta == 0 || to < 0 || to >= self.page_order.len() as i64 {
            return self.clone();
        }
        let mut result = self.clone();
        result.page_order.swap(from, to as usize);
        result
    }

    /// `load` — decode-then-validate; bad bytes fall back to the default.
    pub fn load(data: Option<&[u8]>) -> Self {
        data.and_then(|d| serde_json::from_slice::<Self>(d).ok())
            .map(|c| c.validated())
            .unwrap_or_default()
    }

    /// `save` — the persisted bytes (a prefs seam owns the write).
    pub fn save(&self) -> Option<Vec<u8>> {
        serde_json::to_vec(self).ok()
    }
}
