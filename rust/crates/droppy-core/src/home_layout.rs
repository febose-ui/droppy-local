//! `HomeWidget`/`HomeWidgetLayout` ported — pages, favourites, and the
//! pass-12 compaction fix (pages emptied by a removal/move are dropped so a
//! dead blank page can't keep its dot in the page control).

use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum HomeWidget {
    Schedule,
    Homework,
    Agents,
    Notes,
    Clips,
    Mac,
}

impl HomeWidget {
    pub fn label(self) -> &'static str {
        match self {
            Self::Schedule => "Schedule",
            Self::Homework => "Homework",
            Self::Agents => "Agents",
            Self::Notes => "Notes",
            Self::Clips => "Clips",
            Self::Mac => "Mac",
        }
    }
    pub fn symbol(self) -> &'static str {
        match self {
            Self::Schedule => "calendar",
            Self::Homework => "checklist",
            Self::Agents => "sparkles",
            Self::Notes => "note.text",
            Self::Clips => "doc.on.clipboard",
            Self::Mac => "cpu",
        }
    }
    /// Our own muted tokens, not a vendor's palette.
    pub fn tint_hex(self) -> &'static str {
        match self {
            Self::Schedule => "#6E7BF2",
            Self::Homework => "#FF9F0A",
            Self::Agents => "#A78BFA",
            Self::Notes => "#34D399",
            Self::Clips => "#64D2FF",
            Self::Mac => "#8E8E93",
        }
    }
}

/// Which widgets live on which page, and which are starred. All edits go
/// through the helpers so a layout can never hold a duplicate, an overfull
/// page or a dangling favourite.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct HomeWidgetLayout {
    pub pages: Vec<Vec<HomeWidget>>,
    pub favorites: Vec<HomeWidget>,
}

impl HomeWidgetLayout {
    /// Two rows of two tiles: the page fits the island's fixed height.
    pub const MAX_PER_PAGE: usize = 4;

    /// The six tiles in their original order, split the way the old 2x3 grid
    /// read: four on the first page, two on the second.
    pub fn standard() -> Self {
        Self {
            pages: vec![
                vec![
                    HomeWidget::Schedule,
                    HomeWidget::Homework,
                    HomeWidget::Agents,
                    HomeWidget::Notes,
                ],
                vec![HomeWidget::Clips, HomeWidget::Mac],
            ],
            favorites: vec![],
        }
    }

    /// Every placed widget, page by page.
    pub fn placed(&self) -> Vec<HomeWidget> {
        self.pages.iter().flatten().copied().collect()
    }

    /// True when the layout can be rendered.
    pub fn is_valid(&self) -> bool {
        if self.pages.is_empty() {
            return false;
        }
        let all = self.placed();
        if all.iter().collect::<std::collections::HashSet<_>>().len() != all.len() {
            return false;
        }
        if self.pages.iter().any(|p| p.len() > Self::MAX_PER_PAGE) {
            return false;
        }
        if self
            .favorites
            .iter()
            .collect::<std::collections::HashSet<_>>()
            .len()
            != self.favorites.len()
        {
            return false;
        }
        self.favorites.iter().all(|f| all.contains(f))
    }

    /// Where a widget sits, for drag reordering.
    pub fn position(&self, widget: HomeWidget) -> Option<(usize, usize)> {
        self.pages
            .iter()
            .enumerate()
            .find_map(|(p, page)| page.iter().position(|&w| w == widget).map(|i| (p, i)))
    }

    /// A widget can be added once it is off every page.
    pub fn can_add(&self, widget: HomeWidget) -> bool {
        !self.placed().contains(&widget)
    }

    /// Add to `page`, or to a new trailing page when `page` is full.
    pub fn adding(&self, widget: HomeWidget, to_page: usize) -> Option<Self> {
        if !self.can_add(widget) || to_page >= self.pages.len() {
            return None;
        }
        let mut copy = self.clone();
        if copy.pages[to_page].len() < Self::MAX_PER_PAGE {
            copy.pages[to_page].push(widget);
        } else {
            copy.pages.push(vec![widget]);
        }
        Some(copy)
    }

    /// Drop pages emptied by a removal or a move; keep at least one so the
    /// layout still renders when every widget is gone.
    pub fn compacted(&self) -> Self {
        let mut copy = self.clone();
        copy.pages.retain(|p| !p.is_empty());
        if copy.pages.is_empty() {
            copy.pages.push(vec![])
        }
        copy
    }

    /// Take a widget off every page and out of favourites. Returns None when
    /// the widget was not there, so callers can skip a pointless save.
    pub fn removing(&self, widget: HomeWidget) -> Option<Self> {
        let mut copy = self.clone();
        let mut found = false;
        for page in &mut copy.pages {
            let before = page.len();
            page.retain(|&w| w != widget);
            if page.len() != before {
                found = true
            }
        }
        if copy.favorites.contains(&widget) {
            copy.favorites.retain(|&w| w != widget);
            found = true;
        }
        found.then(|| copy.compacted())
    }

    /// Move a tile. `to_index` is the destination index in the *destination*
    /// page (the source is removed first), and may equal that page's count to
    /// append. Cross-page moves refuse a page already at the cap.
    pub fn moving(
        &self,
        from_page: usize,
        from_index: usize,
        to_page: usize,
        to_index: usize,
    ) -> Option<Self> {
        if from_page >= self.pages.len()
            || from_index >= self.pages[from_page].len()
            || to_page >= self.pages.len()
        {
            return None;
        }
        let mut copy = self.clone();
        let widget = copy.pages[from_page].remove(from_index);
        // Same-page moves have already freed a slot; other pages must have room.
        if copy.pages[to_page].len() >= Self::MAX_PER_PAGE {
            return None;
        }
        let destination = to_index.min(copy.pages[to_page].len());
        copy.pages[to_page].insert(destination, widget);
        Some(copy.compacted())
    }

    /// Star or unstar a placed widget. An unplaced widget cannot be a favourite.
    pub fn toggling_favorite(&self, widget: HomeWidget) -> Option<Self> {
        if !self.placed().contains(&widget) {
            return None;
        }
        let mut copy = self.clone();
        if let Some(index) = copy.favorites.iter().position(|&w| w == widget) {
            copy.favorites.remove(index);
        } else {
            copy.favorites.push(widget);
        }
        Some(copy)
    }
}
