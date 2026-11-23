//! `NotchPanel`/`NotchDetector` pure geometry — the inclusive edge predicates
//! behind the flicker fixes, plus notch/hover math and `NapGate`.

use droppy_core::napgate::NapGate;
use droppy_core::notch::*;
use std::cell::RefCell;

const DISPLAY: Rect = Rect {
    x: 0.0,
    y: 0.0,
    w: 1728.0,
    h: 1117.0,
};
const VISIBLE: Rect = Rect {
    x: 0.0,
    y: 0.0,
    w: 1728.0,
    h: 1085.0,
}; // 32pt notch bar

#[test]
fn pointer_holds_is_inclusive_on_every_edge() {
    let frame = Rect::new(100.0, 100.0, 200.0, 50.0);
    // Corners and edges all count — NSRect.contains would miss them.
    for p in [
        Point { x: 100.0, y: 100.0 },
        Point { x: 300.0, y: 150.0 },
        Point { x: 200.0, y: 100.0 }, // top edge
        Point { x: 200.0, y: 150.0 },
    ] {
        assert!(pointer_holds(p, frame, 0.0), "{p:?}");
    }
    assert!(!pointer_holds(Point { x: 99.9, y: 120.0 }, frame, 0.0));
    // Margin reaches outward 14pt by default.
    assert!(pointer_holds(
        Point { x: 86.0, y: 120.0 },
        frame,
        LEAVE_MARGIN
    ));
    assert!(!pointer_holds(
        Point { x: 85.9, y: 120.0 },
        frame,
        LEAVE_MARGIN
    ));
}

#[test]
fn frame_index_covers_bottom_and_right_edges() {
    let frames = [DISPLAY, Rect::new(1728.0, 0.0, 1080.0, 1920.0)];
    // Pointer on the shared boundary: inclusive edges mean it matches BOTH
    // displays; firstIndex wins like Swift's, so the left one answers.
    assert_eq!(
        frame_index(
            Point {
                x: 1728.0,
                y: 500.0
            },
            &frames
        ),
        Some(0)
    );
    assert_eq!(
        frame_index(
            Point {
                x: 500.0,
                y: 1117.0
            },
            &frames
        ),
        Some(0)
    );
    assert_eq!(frame_index(Point { x: -1.0, y: 0.0 }, &frames), None);
}

#[test]
fn pointer_at_top_band_and_tolerance() {
    let compact = Rect::new(764.0, 1117.0 - 32.0, 200.0, 32.0);
    // On a notched display the band is the top 56pt.
    assert!(is_pointer_at_top(
        Point {
            x: 864.0,
            y: 1116.5
        },
        DISPLAY,
        VISIBLE,
        true,
        compact,
        None
    ));
    assert!(!is_pointer_at_top(
        Point {
            x: 864.0,
            y: 1059.0
        }, // below the 56pt band
        DISPLAY,
        VISIBLE,
        true,
        compact,
        None
    ));
    // Off-centre beyond the tolerance is out.
    assert!(!is_pointer_at_top(
        Point {
            x: 200.0,
            y: 1116.5
        },
        DISPLAY,
        VISIBLE,
        true,
        compact,
        None
    ));
    // A wide pill widens the reach: pillWidth/2 + 45.
    assert!(is_pointer_at_top(
        Point {
            x: 864.0 - 240.0,
            y: 1116.5
        },
        DISPLAY,
        VISIBLE,
        true,
        compact,
        Some(400.0)
    ));
    // Outside the display entirely is always out (right edge exclusive).
    assert!(!is_pointer_at_top(
        Point {
            x: 1728.0,
            y: 1116.5
        },
        DISPLAY,
        VISIBLE,
        true,
        compact,
        None
    ));
    // Non-notch displays use the visible frame's top minus 26.
    let no_notch_visible = Rect {
        x: 0.0,
        y: 0.0,
        w: 1920.0,
        h: 1055.0,
    };
    let no_notch_frame = Rect {
        x: 0.0,
        y: 0.0,
        w: 1920.0,
        h: 1080.0,
    };
    let pill = Rect::new(860.0, 1051.0, 200.0, 34.0);
    assert!(is_pointer_at_top(
        Point {
            x: 960.0,
            y: 1050.0
        },
        no_notch_frame,
        no_notch_visible,
        false,
        pill,
        None
    ));
}

#[test]
fn hover_tolerance_math() {
    assert_eq!(hover_tolerance(true, 200.0, 200.0), 145.0); // 200/2+45
    assert_eq!(hover_tolerance(true, 100.0, 100.0), 130.0); // notch floor
    assert_eq!(hover_tolerance(false, 200.0, 200.0), 175.0); // non-notch base
    assert_eq!(hover_tolerance(false, 200.0, 600.0), 345.0); // wide pill wins
}

#[test]
fn notch_geometry_frames_and_radii() {
    // Physical notch: aux areas set, safeTop 32.
    let g = notch_geometry(DISPLAY, VISIBLE, 32.0, Some(700.0), Some(700.0));
    assert!(g.has_physical_notch);
    assert_eq!(g.compact_frame.w, 328.0); // 1728-700-700
    assert_eq!(g.compact_frame.h, 32.0);
    assert_eq!(g.compact_frame.max_y(), 1117.0); // hugs the display top
    assert_eq!(g.compact_corner_radius(), 10.0);
    assert_eq!(g.expanded_frame.w, 700.0);
    assert_eq!(g.expanded_frame.h, 540.0);
    // No aux areas → 190 wide, 34 tall, visible-frame top minus 2.
    let g2 = notch_geometry(DISPLAY, VISIBLE, 0.0, None, None);
    assert!(!g2.has_physical_notch);
    assert_eq!(g2.compact_frame.w, 190.0);
    assert_eq!(g2.compact_frame.h, 34.0);
    assert_eq!(g2.compact_frame.max_y(), 1083.0);
    assert_eq!(g2.compact_corner_radius(), 16.0);
    // Narrow displays clamp the notch width floor at 174.
    let small = Rect::new(0.0, 0.0, 300.0, 200.0);
    let g3 = notch_geometry(small, small, 20.0, Some(100.0), Some(100.0));
    assert_eq!(g3.compact_frame.w, 174.0);
}

#[test]
fn hot_zone_and_wing() {
    let compact = Rect::new(764.0, 1085.0, 200.0, 32.0);
    let zone = compact_hot_zone(compact, 300.0, 32.0);
    assert_eq!(zone.w, 312.0); // 6pt outward each side
    assert_eq!(zone.h, 42.0); // 5pt outward top and bottom
    let wing = wing_control_rect(compact, 300.0, 32.0);
    assert_eq!(wing.w, 50.0); // (300-200)/2
    assert_eq!(wing.x, 714.0);
    // A pill no wider than the notch has no wing.
    assert_eq!(wing_control_rect(compact, 200.0, 32.0).w, 0.0);
}

#[test]
fn vacated_area_is_fresh_only() {
    let guard = Rect::new(0.0, 0.0, 100.0, 100.0);
    let p = Point { x: 50.0, y: 50.0 };
    assert!(vacated_area_contains(p, Some(guard), 100.0, 100.5));
    assert!(!vacated_area_contains(p, Some(guard), 100.0, 101.0)); // 1s window
    assert!(!vacated_area_contains(p, None, 100.0, 100.5));
    assert!(!vacated_area_contains(
        Point { x: 200.0, y: 50.0 },
        Some(guard),
        100.0,
        100.5
    ));
}

#[test]
fn nap_gate_begin_and_end_track_holders() {
    let calls = RefCell::new(Vec::new());
    let mut gate = NapGate::new(|held: bool| calls.borrow_mut().push(held));
    gate.hold("a", true);
    gate.hold("b", true);
    gate.hold("a", true); // duplicate hold doesn't re-begin
    assert_eq!(*calls.borrow(), vec![true]);
    gate.hold("a", false);
    assert_eq!(*calls.borrow(), vec![true]); // still held by "b"
    gate.hold("b", false);
    assert_eq!(*calls.borrow(), vec![true, false]);
    gate.hold("b", false); // releasing a non-holder stays released
    assert_eq!(*calls.borrow(), vec![true, false]);
}

#[test]
fn pointer_constants_match_swift() {
    assert_eq!(HOVER_DWELL, 0.12);
    assert_eq!(DEFAULT_COLLAPSE_DELAY, 0.5);
    assert_eq!(LEAVE_MARGIN, 14.0);
    assert_eq!(ACTIVE_POINTER_INTERVAL, 0.04);
    assert_eq!(IDLE_POINTER_INTERVAL, 30.0);
}
