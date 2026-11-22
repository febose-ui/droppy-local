//! Mirrors of the Swift suites for the stage-3 cores:
//! `MeetingLinksTests`, `HomeLayoutTests`, `LapBoard` slice/apply coverage.

use droppy_core::home_layout::{HomeWidget as W, HomeWidgetLayout};
use droppy_core::lapboard::{self, Lap, LapEdits, Step};
use droppy_core::meetings;
use droppy_core::ReplayKind as K;

// --- MeetingLinks ---------------------------------------------------------

#[test]
fn recognised_meeting_providers() {
    assert_eq!(meetings::provider("https://zoom.us/j/123"), Some("Zoom"));
    assert_eq!(meetings::provider("https://company.zoom.us/j/9"), Some("Zoom"));
    assert_eq!(meetings::provider("https://meet.google.com/abc-defg-hij"), Some("Google Meet"));
    assert_eq!(meetings::provider("https://teams.microsoft.com/l/meetup"), Some("Microsoft Teams"));
    assert_eq!(meetings::provider("https://teams.live.com/meet/1"), Some("Microsoft Teams"));
    assert_eq!(meetings::provider("https://site.webex.com/meet/x"), Some("Webex"));
    assert!(meetings::provider("https://zoom.us.evil.example/j/1").is_none(), "suffix must be a dot-boundary");
    assert!(meetings::provider("ftp://zoom.us/j/1").is_none(), "non-http scheme is not a meeting link");
    assert!(meetings::provider("https://example.com/zoom.us").is_none());
}

#[test]
fn meeting_url_inside_invite_text() {
    assert_eq!(
        meetings::meeting_url("Join us: https://zoom.us/j/12345. See you."),
        Some("https://zoom.us/j/12345".to_string()),
        "trailing punctuation is trimmed"
    );
    assert!(meetings::meeting_url("no links here").is_none());
}

// --- HomeWidgetLayout -----------------------------------------------------

#[test]
fn removing_compacts_empty_pages() {
    // The pass-12 fix: a page emptied by removal drops out instead of leaving
    // a dead blank page with a dot in the page control.
    let layout = HomeWidgetLayout::standard();
    let next = layout.removing(W::Clips).unwrap().removing(W::Mac).unwrap();
    assert_eq!(next.pages.len(), 1, "second page emptied away");
    assert!(next.is_valid());
}

#[test]
fn removing_keeps_one_page_when_all_gone() {
    let mut layout = HomeWidgetLayout::standard();
    for w in [W::Schedule, W::Homework, W::Agents, W::Notes, W::Clips, W::Mac] {
        layout = layout.removing(w).unwrap_or(layout);
    }
    assert_eq!(layout.pages, vec![Vec::<W>::new()], "one empty page remains");
}

#[test]
fn move_into_full_page_refuses() {
    let layout = HomeWidgetLayout::standard();
    assert!(layout.moving(1, 0, 0, 4).is_none(), "page 0 is at cap");
    let moved = layout.moving(1, 0, 1, 0).unwrap();
    assert_eq!(moved.pages[1][0], W::Clips);
}

#[test]
fn favourites_only_placed_widgets() {
    let layout = HomeWidgetLayout::standard();
    assert!(layout.toggling_favorite(W::Agents).unwrap().favorites == vec![W::Agents]);
    // Remove the widget: the favourite goes with it — no dangling star.
    let with_fav = layout.toggling_favorite(W::Clips).unwrap();
    let after = with_fav.removing(W::Clips).unwrap();
    assert!(!after.favorites.contains(&W::Clips));
}

// --- LapBoard -------------------------------------------------------------

fn lap(id: &str, start: f64, end: f64, steps: Vec<Step>) -> Lap {
    Lap {
        id: id.to_string(), repo_path: "/r/proj".to_string(), task: Some("t".into()),
        started_at: start, ended_at: end, agent_seconds: 100.0,
        hands_on_seconds: Some(30.0), step_ins: 1, commits: vec!["aaa".into(), "bbb".into()],
        files_modified: 2, steps,
    }
}

fn step(kind: K, date: f64) -> Step {
    Step { kind, text: "s".into(), date, exit_code: None }
}

#[test]
fn slice_keeps_later_commit_hashes() {
    // The pass-7 fix: a trimmed lap's commits are the hashes after the commits
    // the cut removed — the earliest hash doesn't ride into a later slice.
    let l = lap("l1", 0.0, 1000.0, vec![
        step(K::Committed, 100.0), step(K::Committed, 800.0)]);
    let later = lapboard::slice(&l, 400.0, 1000.0, None).unwrap();
    assert_eq!(later.commits, vec!["bbb".to_string()], "later slice keeps the later hash");
    let early = lapboard::slice(&l, 0.0, 300.0, None).unwrap();
    assert_eq!(early.commits, vec!["aaa".to_string()]);
}

#[test]
fn slice_recomputes_agent_time_and_stepins() {
    let l = lap("l2", 0.0, 1000.0, vec![
        step(K::Prompt, 10.0), step(K::Ran, 400.0), step(K::Allowed, 900.0)]);
    let s = lapboard::slice(&l, 350.0, 1000.0, None).unwrap();
    assert_eq!(s.steps.len(), 2);
    assert_eq!(s.step_ins, 1, "Allowed inside counts");
    assert!(s.hands_on_seconds.is_none(), "hands-on can't be cut honestly");
}

#[test]
fn apply_splits_card_at_cuts() {
    let l = lap("c1", 0.0, 1000.0, vec![step(K::Ran, 100.0), step(K::Ran, 900.0)]);
    let cards = lapboard::cards(&[l]);
    assert_eq!(cards.len(), 1);
    let mut edits = LapEdits::default();
    edits.splits.insert("c1".to_string(), vec![500.0]);
    let out = lapboard::apply(&edits, &cards, false);
    assert_eq!(out.len(), 2);
    assert_eq!(out[0].id, "c1#1");
    assert_eq!(out[1].id, "c1#2");
}

#[test]
fn cards_join_within_gap_same_repo() {
    let a = lap("a", 0.0, 100.0, vec![]);
    let mut b = lap("b", 200.0, 300.0, vec![]);
    let mut c = lap("c", 2000.0, 3000.0, vec![]);
    b.repo_path = "/r/proj".to_string();
    c.repo_path = "/r/other".to_string();
    let cards = lapboard::cards(&[a, b, c]);
    assert_eq!(cards.len(), 2, "nearby same-repo joins, other repo splits");
    assert_eq!(cards[0].repo_path, "/r/other", "newest ended card first");
}
