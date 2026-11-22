//! `CommandCenterConfiguration` + `TextCaptureGrouping` fixtures — mirrors
//! `CommandCenterTests` and `DropletsParityBTests` text-capture cases.

use droppy_core::command_center::*;
use droppy_core::textcapture::*;
use CommandCenterPage as Page;
use CommandTileId as Tile;

#[test]
fn default_configuration_is_valid() {
    let board = CommandCenterConfiguration::default();
    assert!(board.is_valid());
    assert_eq!(board.page_order, Page::ALL);
    assert_eq!(board.tiles.len(), Tile::ALL.len());
    for tile in Tile::ALL {
        assert_eq!(board.page_for(tile), Some(tile.default_page()));
    }
}

#[test]
fn validation_rejects_duplicate_pages_and_tiles() {
    let mut bad = CommandCenterConfiguration {
        page_order: vec![Page::Playback, Page::Playback, Page::System],
        ..Default::default()
    };
    assert!(!bad.is_valid(), "a duplicated page is invalid");

    bad.page_order = Page::ALL.to_vec();
    bad.tiles.push(CommandCenterPlacement {
        tile: Tile::Timers,
        page: Page::Tools,
    });
    assert!(!bad.is_valid(), "a duplicated tile is invalid");

    let bad = CommandCenterConfiguration {
        page_order: vec![],
        ..Default::default()
    };
    assert!(!bad.is_valid(), "an empty page order is invalid");
}

#[test]
fn move_add_remove_are_pure() {
    let base = CommandCenterConfiguration::default();
    assert_eq!(base.page_for(Tile::Playback), Some(Page::Playback));

    let moved = base.moving(Tile::Playback, Page::Tools);
    assert_eq!(moved.page_for(Tile::Playback), Some(Page::Tools));
    assert_eq!(
        base.page_for(Tile::Playback),
        Some(Page::Playback),
        "moving returns a new board"
    );

    let removed = moved.removing(Tile::Playback);
    assert_eq!(removed.page_for(Tile::Playback), None);
    assert_eq!(
        moved.page_for(Tile::Playback),
        Some(Page::Tools),
        "removing returns a new board"
    );

    let added = removed.adding(Tile::Playback, Page::System);
    assert_eq!(added.page_for(Tile::Playback), Some(Page::System));
    assert_eq!(
        removed.page_for(Tile::Playback),
        None,
        "adding returns a new board"
    );
    assert!(added.tiles_on(Page::System).contains(&Tile::Playback));

    // Adding an existing tile or moving to a hidden page is a no-op.
    assert_eq!(added.adding(Tile::Playback, Page::Tools), added);
    let hidden = CommandCenterConfiguration {
        layout: CommandCenterLayout::List,
        page_order: vec![Page::Playback, Page::System],
        tiles: base
            .tiles
            .iter()
            .copied()
            .filter(|p| p.page != Page::Tools)
            .collect(),
    };
    assert_eq!(hidden.adding(Tile::Timers, Page::Tools), hidden);
}

#[test]
fn moving_page_only_swaps_neighbours() {
    let base = CommandCenterConfiguration::default();
    assert_eq!(
        base.moving_page(Page::System, -1).page_order,
        [Page::System, Page::Playback, Page::Tools]
    );
    assert_eq!(
        base.moving_page(Page::System, 1).page_order,
        [Page::Playback, Page::Tools, Page::System]
    );
    assert_eq!(
        base.moving_page(Page::Playback, -1),
        base,
        "the first page cannot move left"
    );
    assert_eq!(
        base.moving_page(Page::Tools, 1),
        base,
        "the last page cannot move right"
    );
    assert_eq!(base.moving_page(Page::System, 0), base);
}

#[test]
fn page_capping_dedupes_and_keeps_every_tile() {
    let board = CommandCenterConfiguration {
        page_order: vec![
            Page::Playback,
            Page::System,
            Page::Playback,
            Page::Tools,
            Page::System,
        ],
        ..Default::default()
    };
    assert!(!board.is_valid());

    let capped = board.capped();
    assert_eq!(
        capped.page_order,
        [Page::Playback, Page::System, Page::Tools]
    );
    assert!(capped.is_valid());
    assert!(capped.page_order.len() <= CommandCenterConfiguration::MAX_PAGES);
    let tiles: std::collections::HashSet<_> = capped.tiles.iter().map(|p| p.tile).collect();
    assert_eq!(
        tiles,
        Tile::ALL.iter().copied().collect(),
        "no tile is dropped"
    );
}

#[test]
fn capping_rehomes_tiles_from_removed_pages() {
    let board = CommandCenterConfiguration {
        page_order: vec![Page::Playback, Page::System],
        ..Default::default()
    };
    assert!(!board.is_valid(), "tiles parked on Tools make this invalid");

    let capped = board.capped();
    assert!(capped.is_valid());
    assert_eq!(
        capped.page_for(Tile::Timers),
        Some(Page::Playback),
        "orphans land on page one"
    );
    assert_eq!(capped.page_for(Tile::Screenshot), Some(Page::Playback));
}

#[test]
fn validation_repairs_corrupted_boards() {
    let corrupt = CommandCenterConfiguration {
        tiles: vec![],
        page_order: vec![Page::Tools],
        ..Default::default()
    };

    let repaired = corrupt.validated();
    assert!(repaired.is_valid());
    assert_eq!(repaired.page_order, [Page::Tools]);
    assert!(
        repaired.tiles.is_empty(),
        "a deliberately emptied board stays empty"
    );

    let empty_order = CommandCenterConfiguration {
        layout: CommandCenterLayout::Focus,
        page_order: vec![],
        tiles: vec![],
    };
    let restored = empty_order.validated();
    assert!(restored.is_valid());
    assert_eq!(restored.page_order, Page::ALL);
}

#[test]
fn persistence_round_trip() {
    let mut board = CommandCenterConfiguration {
        layout: CommandCenterLayout::Focus,
        ..Default::default()
    };
    board = board.moving(Tile::Timers, Page::System);
    board = board.moving_page(Page::Tools, -1);
    let bytes = board.save().unwrap();

    let loaded = CommandCenterConfiguration::load(Some(&bytes));
    assert_eq!(loaded, board);
    assert_eq!(loaded.layout, CommandCenterLayout::Focus);
    assert_eq!(loaded.page_for(Tile::Timers), Some(Page::System));
    assert_eq!(loaded.page_order, board.page_order);
    // The JSON field names match Swift Codable exactly.
    let text = String::from_utf8(bytes).unwrap();
    assert!(text.contains("\"pageOrder\""));
    assert!(text.contains("\"stayAwake\""));
    assert_eq!(
        CommandCenterConfiguration::load(None),
        CommandCenterConfiguration::default()
    );
    assert_eq!(
        CommandCenterConfiguration::load(Some(b"{bad")),
        CommandCenterConfiguration::default()
    );
}

#[test]
fn every_tile_has_an_honest_capability() {
    for tile in Tile::ALL {
        let cap = tile.capability();
        assert!(!cap.label.is_empty());
        // Non-interactive statuses carry an explanation, never a live switch.
        match cap.status {
            CapabilityStatus::Live => assert!(cap.is_interactive),
            _ => assert!(!cap.is_interactive || cap.status == CapabilityStatus::Live),
        }
    }
    assert_eq!(Tile::Timers.capability().status, CapabilityStatus::Live);
    assert_eq!(
        Tile::Connectivity.capability().status,
        CapabilityStatus::Partial
    );
    assert_eq!(
        Tile::Brightness.capability().status,
        CapabilityStatus::ReadOnly
    );
}

#[test]
fn text_grouping_orders_top_to_bottom_and_left_to_right() {
    let lines = group(
        &[
            RecognizedFragment::new("world", 0.5, 0.80, 0.9),
            RecognizedFragment::new("Second line", 0.1, 0.60, 0.9),
            RecognizedFragment::new("Hello", 0.2, 0.801, 0.9),
        ],
        DEFAULT_VERTICAL_TOLERANCE,
        0.0,
    );
    assert_eq!(lines, ["Hello world", "Second line"]);
}

#[test]
fn text_grouping_respects_tolerance_confidence_and_drops_blanks() {
    let lines = group(
        &[
            RecognizedFragment::new("A", 0.1, 0.9, 0.9),
            RecognizedFragment::new("B", 0.2, 0.5, 0.9),
            RecognizedFragment::new("   ", 0.3, 0.5, 0.9),
            RecognizedFragment::new("low", 0.4, 0.4, 0.2),
        ],
        DEFAULT_VERTICAL_TOLERANCE,
        0.5,
    );
    assert_eq!(lines, ["A", "B"]);
}

#[test]
fn cleaned_text_collapses_spaces_and_drops_repeated_lines() {
    let text = cleaned_text(&[
        "Hello   world".to_string(),
        "Hello world".to_string(),
        "Second  line".to_string(),
    ]);
    assert_eq!(text, "Hello world\nSecond line");
}
