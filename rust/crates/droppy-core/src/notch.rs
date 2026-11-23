//! `NotchPanel` pointer geometry + `NotchDetector` — the inclusive
//! `pointerHolds` edge tests and the pure band/hot-zone math, as
//! `Rect`/`Point` structs. Display enumeration stays AppKit-side.

pub const LEAVE_MARGIN: f64 = 14.0;
/// `hoverDwell` — closed pill needs the pointer to rest this long.
pub const HOVER_DWELL: f64 = 0.12;
/// `defaultCollapseDelay` — `settings.shelf.collapseDelay` fallback.
pub const DEFAULT_COLLAPSE_DELAY: f64 = 0.5;
/// Pointer tick while near a notch or mounted; 30s fallback otherwise.
pub const ACTIVE_POINTER_INTERVAL: f64 = 0.04;
pub const IDLE_POINTER_INTERVAL: f64 = 30.0;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
}

impl Rect {
    pub fn new(x: f64, y: f64, w: f64, h: f64) -> Self {
        Self { x, y, w, h }
    }
    pub fn min_x(&self) -> f64 {
        self.x
    }
    pub fn max_x(&self) -> f64 {
        self.x + self.w
    }
    pub fn min_y(&self) -> f64 {
        self.y
    }
    pub fn max_y(&self) -> f64 {
        self.y + self.h
    }
    pub fn mid_x(&self) -> f64 {
        self.x + self.w / 2.0
    }
    /// `NSRect.insetBy(dx:dy:)` — positive shrinks, negative expands.
    pub fn inset(&self, dx: f64, dy: f64) -> Self {
        Self {
            x: self.x + dx,
            y: self.y + dy,
            w: self.w - 2.0 * dx,
            h: self.h - 2.0 * dy,
        }
    }
    /// `NSMouseInRect` semantics: bottom-left edges in, top/right edges out.
    pub fn mouse_in(&self, p: Point) -> bool {
        p.x >= self.min_x() && p.x < self.max_x() && p.y >= self.min_y() && p.y < self.max_y()
    }
}

/// `pointerHolds` — every edge inclusive, plus `margin` outward. A pointer
/// parked on a display's very top edge still counts, which `NSRect.contains`
/// `NSMouseInRect` would drop (the flicker bug this exists to fix).
pub fn pointer_holds(mouse: Point, frame: Rect, margin: f64) -> bool {
    let area = frame.inset(-margin, -margin);
    mouse.x >= area.min_x()
        && mouse.x <= area.max_x()
        && mouse.y >= area.min_y()
        && mouse.y <= area.max_y()
}

/// `frameIndex(containing:in:)` — first frame holding the point, margin 0.
pub fn frame_index(point: Point, frames: &[Rect]) -> Option<usize> {
    frames.iter().position(|&f| pointer_holds(point, f, 0.0))
}

/// `vacatedAreaHolds` — a card's just-vacated area counts for < 1 s.
pub fn vacated_area_holds(last_interaction: f64, now: f64) -> bool {
    now - last_interaction < 1.0
}

/// `vacatedAreaContains` — vacated frame holds the pointer AND is fresh.
pub fn vacated_area_contains(
    mouse: Point,
    guard_frame: Option<Rect>,
    last_interaction: f64,
    now: f64,
) -> bool {
    let Some(frame) = guard_frame else {
        return false;
    };
    pointer_holds(mouse, frame, LEAVE_MARGIN) && vacated_area_holds(last_interaction, now)
}

/// `hoverTolerance` — how far from the display's centre the hover band
/// reaches; the wider of the bare notch and the measured pill.
pub fn hover_tolerance(has_physical_notch: bool, notch_width: f64, pill_width: f64) -> f64 {
    let notch_based = if has_physical_notch {
        130.0_f64.max(notch_width / 2.0 + 45.0)
    } else {
        175.0
    };
    notch_based.max(pill_width / 2.0 + 45.0)
}

/// `isPointerAtTop` pure core — pointer inside the display (`NSMouseInRect`,
/// so right/bottom edges are out) AND inside the top hover band.
#[allow(clippy::too_many_arguments)]
pub fn is_pointer_at_top(
    mouse: Point,
    screen_frame: Rect,
    visible_frame: Rect,
    has_physical_notch: bool,
    compact_frame: Rect,
    pill_width: Option<f64>,
) -> bool {
    if !screen_frame.mouse_in(mouse) {
        return false;
    }
    let tolerance = hover_tolerance(
        has_physical_notch,
        compact_frame.w,
        pill_width.unwrap_or(compact_frame.w),
    );
    let band_top = screen_frame.max_y();
    let band_bottom = if has_physical_notch {
        band_top - 56.0
    } else {
        visible_frame.max_y() - 26.0
    };
    mouse.y >= band_bottom && (mouse.x - screen_frame.mid_x()).abs() <= tolerance
}

/// `NotchGeometry` minus the `NSScreen`.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct NotchGeometry {
    pub has_physical_notch: bool,
    pub compact_frame: Rect,
    pub expanded_frame: Rect,
}

impl NotchGeometry {
    pub fn compact_corner_radius(&self) -> f64 {
        if self.has_physical_notch {
            10.0
        } else {
            16.0
        }
    }
    pub fn expanded_corner_radius(&self) -> f64 {
        if self.has_physical_notch {
            24.0
        } else {
            26.0
        }
    }
}

/// `NotchDetector.geometry(for:)` — `aux_left`/`aux_right` are the
/// `auxiliaryTopLeft/RightArea` widths (None when absent).
pub fn notch_geometry(
    screen_frame: Rect,
    visible_frame: Rect,
    safe_top: f64,
    aux_left: Option<f64>,
    aux_right: Option<f64>,
) -> NotchGeometry {
    let has_physical_notch = safe_top > 0.0 && aux_left.is_some() && aux_right.is_some();
    let notch_width = match (aux_left, aux_right) {
        (Some(l), Some(r)) => 174.0_f64.max(screen_frame.w - l - r),
        _ => 190.0,
    };
    let compact_h = if has_physical_notch {
        32.0_f64.max(safe_top)
    } else {
        34.0
    };
    let compact_top = if has_physical_notch {
        screen_frame.max_y()
    } else {
        visible_frame.max_y() - 2.0
    };
    let expanded_w = (visible_frame.w - 40.0).min(700.0);
    let expanded_h = (visible_frame.h - 60.0).min(540.0);
    NotchGeometry {
        has_physical_notch,
        compact_frame: Rect::new(
            screen_frame.mid_x() - notch_width / 2.0,
            compact_top - compact_h,
            notch_width,
            compact_h,
        ),
        expanded_frame: Rect::new(
            screen_frame.mid_x() - expanded_w / 2.0,
            compact_top - expanded_h,
            expanded_w,
            expanded_h,
        ),
    }
}

/// `compactHotZone` — the closed pill's own rect (not the window), inset
/// -6/-5 so the hover reach hugs its edges.
pub fn compact_hot_zone(compact_frame: Rect, pill_width: f64, pill_height: f64) -> Rect {
    Rect::new(
        compact_frame.mid_x() - pill_width / 2.0,
        compact_frame.max_y() - pill_height,
        pill_width,
        pill_height,
    )
    .inset(-6.0, -5.0)
}

/// The agent-orbs wing rect on the left of the closed pill — an interactive
/// control, not a hover-open target.
pub fn wing_control_rect(compact_frame: Rect, pill_width: f64, pill_height: f64) -> Rect {
    let wing = ((pill_width - compact_frame.w) / 2.0).max(0.0);
    Rect::new(
        compact_frame.mid_x() - pill_width / 2.0,
        compact_frame.max_y() - pill_height,
        wing,
        pill_height,
    )
}

/// `NotchCover.stripFrame` — the black band that hides a physical notch:
/// `max(safeAreaInsets.top, frame.maxY - visibleFrame.maxY, statusBar
/// thickness)` tall, flush with the screen's top edge and full-width.
/// `status_bar` is the `NSStatusBar.system.thickness` seam.
pub fn cover_strip_frame(
    screen_frame: Rect,
    visible_frame: Rect,
    safe_top: f64,
    status_bar: f64,
) -> Rect {
    let height = safe_top
        .max(screen_frame.max_y() - visible_frame.max_y())
        .max(status_bar);
    Rect::new(
        screen_frame.min_x(),
        screen_frame.max_y() - height,
        screen_frame.w,
        height,
    )
}

/// `NotchCover.apply`'s pure half — `wanted` screens are only those with
/// a physical notch (`safeAreaInsets.top > 0`); each yields a strip
/// frame. The shell rebuilds its window set when this differs from
/// `shownFor`.
pub fn cover_frames(wanted: bool, screens: &[(Rect, Rect, f64)], status_bar: f64) -> Vec<Rect> {
    if !wanted {
        return Vec::new();
    }
    screens
        .iter()
        .filter(|(_, _, safe_top)| *safe_top > 0.0)
        .map(|(frame, visible, safe_top)| {
            cover_strip_frame(*frame, *visible, *safe_top, status_bar)
        })
        .collect()
}
