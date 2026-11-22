//! Stage 2 shell: NSApplication + menu-bar status item + a borderless panel
//! pinned under the notch — the structural skeleton the UI surfaces hang off.
//! Matches the Swift side's window contract: non-activating, borderless,
//! floats above, translucent dark fill like the island's material.
//!
//! Nothing user-facing is ported yet — this proves the shell builds, runs,
//! and parks its panel where `NotchPanel` parks the island.

use objc2::rc::Retained;
use objc2::MainThreadMarker;
use objc2_app_kit::{
    NSApplication, NSApplicationActivationPolicy, NSBackingStoreType, NSColor, NSPanel, NSScreen,
    NSStatusBar, NSStatusItem, NSVariableStatusItemLength, NSWindowCollectionBehavior,
    NSWindowStyleMask,
};
use objc2_foundation::{NSPoint, NSRect, NSSize, NSString};

/// The island's closed-pill footprint in the Swift build (NotchPanel).
const PILL_W: f64 = 200.0;
const PILL_H: f64 = 32.0;
const PILL_ALPHA: f64 = 0.55;

fn main() {
    let mtm = MainThreadMarker::new().expect("main thread");
    let app = NSApplication::sharedApplication(mtm);
    app.setActivationPolicy(NSApplicationActivationPolicy::Accessory);

    let item: Retained<NSStatusItem> =
        NSStatusBar::systemStatusBar().statusItemWithLength(NSVariableStatusItemLength);
    if let Some(button) = item.button(mtm) {
        button.setTitle(&NSString::from_str("◔"));
    }

    // Park the panel under the main screen's notch, same geometry the Swift
    // closed pill uses: top-centre, flush with the screen's top edge.
    let panel = make_panel(mtm);
    position_pill(&panel);
    panel.setLevel(25); // NSStatusWindowLevel
    panel.setCollectionBehavior(
        NSWindowCollectionBehavior::CanJoinAllSpaces | NSWindowCollectionBehavior::Stationary,
    );
    panel.orderFrontRegardless();

    app.run();
}

fn make_panel(mtm: MainThreadMarker) -> Retained<NSPanel> {
    let rect = NSRect::new(NSPoint::new(0.0, 0.0), NSSize::new(PILL_W, PILL_H));
    let panel = NSPanel::initWithContentRect_styleMask_backing_defer(
        mtm.alloc(),
        rect,
        NSWindowStyleMask::Borderless | NSWindowStyleMask::NonactivatingPanel,
        NSBackingStoreType::Buffered,
        false,
    );
    panel.setOpaque(false);
    let fill = NSColor::colorWithSRGBRed_green_blue_alpha(0.0, 0.0, 0.0, PILL_ALPHA);
    panel.setBackgroundColor(Some(&fill));
    panel.setHasShadow(false);
    panel
}

fn position_pill(panel: &NSPanel) {
    let Some(screen) = NSScreen::mainScreen(MainThreadMarker::new().unwrap()) else {
        return;
    };
    let frame = screen.frame();
    let x = frame.origin.x + (frame.size.width - PILL_W) / 2.0;
    let y = frame.origin.y + frame.size.height - PILL_H;
    panel.setFrameOrigin(NSPoint::new(x, y));
}
