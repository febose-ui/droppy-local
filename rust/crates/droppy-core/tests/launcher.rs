//! `LauncherRanking`/`LauncherEvaluator`/droplet fixtures — mirrors
//! `LauncherTests` and `DropletFeatureTests`.

use droppy_core::droplets::*;
use droppy_core::launcher::*;

fn cand(title: &str, group: LauncherGroup) -> LauncherCandidate {
    LauncherCandidate::new(
        title.to_lowercase(),
        title,
        None,
        None,
        "doc",
        group,
        LauncherKind::App,
        LauncherPayload::App {
            path: format!("/{title}.app"),
        },
    )
}

fn candidate(title: &str, subtitle: Option<&str>, keywords: Option<&str>) -> LauncherCandidate {
    LauncherCandidate::new(
        title.to_lowercase(),
        title,
        subtitle.map(str::to_string),
        keywords.map(str::to_string),
        "doc",
        LauncherGroup::Apps,
        LauncherKind::App,
        LauncherPayload::App {
            path: format!("/{title}.app"),
        },
    )
}

#[test]
fn ranking_prefers_prefix_over_substring_and_drops_non_matches() {
    let list = vec![
        candidate("Notes", None, Some("text todo")),
        candidate("Notebook", None, Some("journal")),
        candidate("Safari", Some("Notes icon"), None),
    ];
    let rows = ranked(&list, "note", MAX_RESULTS);
    let titles: Vec<&str> = rows.iter().map(|i| i.title.as_str()).collect();
    assert_eq!(titles, ["Notes", "Notebook", "Safari"]);
    assert!(rows[0].score > rows[1].score);
    assert!(ranked(&list, "zzzz", MAX_RESULTS).is_empty());
}

#[test]
fn ranking_matches_keywords_and_initials() {
    let list = vec![LauncherCandidate::new(
        "appearance",
        "Appearance",
        Some("Settings".into()),
        Some("preferences options".into()),
        "gear",
        LauncherGroup::Settings,
        LauncherKind::SettingsPane,
        LauncherPayload::SettingsPane {
            route: "appearance".into(),
        },
    )];
    assert!(
        !ranked(&list, "preferences", MAX_RESULTS).is_empty(),
        "keyword match"
    );
    assert!(!ranked(&list, "ap", MAX_RESULTS).is_empty());
    // Initials: "System Settings" → "ss"
    let sys = vec![cand("System Settings", LauncherGroup::Settings)];
    assert!(!ranked(&sys, "ss", MAX_RESULTS).is_empty());
}

#[test]
fn result_cap_is_enforced() {
    let list: Vec<_> = (0..40)
        .map(|i| cand(&format!("match {i}"), LauncherGroup::Apps))
        .collect();
    assert_eq!(ranked(&list, "match", MAX_RESULTS).len(), MAX_RESULTS);
}

#[test]
fn grouping_applies_per_group_cap_and_keeps_order() {
    let mut items: Vec<LauncherItem> = Vec::new();
    for i in 0..8 {
        let c = cand(&format!("app {i}"), LauncherGroup::Apps);
        items.push(LauncherItem::new(&c, 100 - i));
    }
    for i in 0..8 {
        let c = cand(&format!("pane {i}"), LauncherGroup::Settings);
        items.push(LauncherItem::new(&c, 90 - i));
    }
    let sections = grouped(&items, MAX_RESULTS);
    let groups: Vec<_> = sections.iter().map(|s| s.group).collect();
    assert_eq!(groups, [LauncherGroup::Apps, LauncherGroup::Settings]);
    assert!(sections[0].items.len() <= MAX_RESULTS_PER_GROUP);
    assert!(sections[1].items.len() <= MAX_RESULTS_PER_GROUP);
    assert!(sections.iter().map(|s| s.items.len()).sum::<usize>() <= MAX_RESULTS);
}

#[test]
fn arithmetic_precedence_parentheses_decimals_and_modulo() {
    let val = |e: &str| match evaluate_arithmetic(e) {
        LauncherEvaluation::Arithmetic(v) => v,
        other => panic!("{e}: {other:?}"),
    };
    assert_eq!(val("2 + 3 * 4"), 14.0);
    assert_eq!(val("(2 + 3) * 4"), 20.0);
    assert_eq!(val("1.5 * 2"), 3.0);
    assert_eq!(val("7 % 3"), 1.0);
    assert_eq!(val("2(3 + 4)"), 14.0, "implicit multiply");
    assert_eq!(val("-3 + 5"), 2.0);
    assert_eq!(val("10 / 4"), 2.5);
}

#[test]
fn divide_by_zero_and_malformed_report_errors() {
    let msg = |e: &str| match evaluate_arithmetic(e) {
        LauncherEvaluation::Error(m) => m,
        other => panic!("{e}: {other:?}"),
    };
    assert_eq!(msg("5 / 0"), "Can’t divide by zero.");
    assert_eq!(msg("5 % 0"), "Can’t divide by zero.");
    assert_eq!(msg("2 +"), "Check the expression.");
    assert_eq!(msg("(2 + 3"), "Check the expression.");
    assert_eq!(msg("1..2"), "Check the expression.");
}

#[test]
fn small_and_near_whole_results_keep_their_digits() {
    assert_eq!(format_number(0.000001), "0.000001");
    assert_eq!(format_number(-0.00002345678), "-0.00002346");
    assert_eq!(format_number(2.00004), "2");
    assert_eq!(format_number(1.5), "1.5");
    assert_eq!(format_number(0.125), "0.125");
    assert_eq!(format_number(42.0), "42");
}

#[test]
fn ordinary_search_words_are_not_evaluated() {
    assert!(evaluate("notes app", None).is_none());
    assert!(evaluate("hello world", None).is_none());
    assert!(!looks_evaluable("add two numbers"));
}

#[test]
fn unit_conversions() {
    let conv = |q: &str| match evaluate(q, None) {
        Some(LauncherEvaluation::Conversion { result, .. }) => result,
        other => panic!("{q}: {other:?}"),
    };
    assert!((conv("10 km to mi") - 6.2137).abs() < 0.001);
    assert!((conv("100 c to f") - 212.0).abs() < 0.001);
    assert!((conv("2 h to min") - 120.0).abs() < 0.001);
    assert!((conv("1 kg to lb") - 2.20462).abs() < 0.001);
    assert!((conv("1 gb to mb") - 1000.0).abs() < 0.001);
    // The last separator wins: "in" is a unit here, "to" the separator.
    assert!((conv("10 in to cm") - 25.4).abs() < 0.001);
}

#[test]
fn unknown_unit_reports_honestly() {
    match evaluate("10 blargs to feet", None) {
        Some(LauncherEvaluation::Error(m)) => assert_eq!(m, "I don’t know that unit."),
        other => panic!("{other:?}"),
    }
}

#[test]
fn currency_offline_is_labelled_and_never_invents_a_number() {
    match evaluate("100 usd to eur", None) {
        Some(LauncherEvaluation::Error(m)) => {
            assert!(m.contains("internet"));
            assert!(m.contains("no exchange rate shown offline"));
        }
        other => panic!("{other:?}"),
    }
    match evaluate("100 usd to eur", Some(0.92)) {
        Some(LauncherEvaluation::Currency {
            value,
            from,
            to,
            result,
        }) => {
            assert_eq!(from, "USD");
            assert_eq!(to, "EUR");
            assert!((result - 92.0).abs() < 0.001);
            let _ = value;
        }
        other => panic!("{other:?}"),
    }
}

#[test]
fn file_search_canonicalises_and_dedupes() {
    let dir = tempfile::TempDir::new().unwrap();
    let real = dir.path().join("report.txt");
    std::fs::write(&real, "x").unwrap();
    let hits = merged_hits(
        &[vec![LauncherFileHit {
            name: "report.txt".into(),
            path: real.to_string_lossy().to_string(),
        }]],
        FILE_RESULTS,
    );
    assert_eq!(hits.len(), 1);
    // Same file spelled two ways merges into one canonical row.
    let dup = merged_hits(
        &[
            vec![LauncherFileHit {
                name: "report.txt".into(),
                path: real.to_string_lossy().to_string(),
            }],
            vec![LauncherFileHit {
                name: "report.txt".into(),
                path: format!("{}/./report.txt", dir.path().to_string_lossy()),
            }],
        ],
        FILE_RESULTS,
    );
    assert_eq!(dup.len(), 1, "canonical paths dedupe");
}

#[test]
fn scan_hits_walks_depth_capped_and_hidden_free() {
    let dir = tempfile::TempDir::new().unwrap();
    let root = dir.path().join("root");
    std::fs::create_dir_all(root.join("a/b/c/d/e")).unwrap();
    std::fs::write(root.join("needle.txt"), "x").unwrap();
    std::fs::write(root.join(".hidden_needle.txt"), "x").unwrap();
    std::fs::write(root.join("a/b/c/d/e/deep_needle.txt"), "x").unwrap();
    std::fs::write(root.join("other.log"), "x").unwrap();
    let scopes = vec![root.to_string_lossy().to_string()];
    let hits = scan_hits(&scopes, "needle", |p| {
        std::fs::read_dir(p)
            .map(|rd| {
                rd.filter_map(|e| e.ok())
                    .map(|e| {
                        (
                            e.file_name().to_string_lossy().to_string(),
                            e.file_type().map(|t| t.is_file()).unwrap_or(false),
                        )
                    })
                    .collect()
            })
            .unwrap_or_default()
    });
    let names: Vec<&str> = hits.iter().map(|h| h.name.as_str()).collect();
    assert!(names.contains(&"needle.txt"));
    assert!(
        !names.iter().any(|n| n.starts_with('.')),
        "hidden files are skipped"
    );
    // depth >4 (root/a/b/c/d/e = 5 levels down) is cut off.
    assert!(!names.contains(&"deep_needle.txt"), "depth cap applies");
}

#[test]
fn calculator_precedence_power_percent_and_errors() {
    assert_eq!(calc_result("2+3*4"), Ok(14.0));
    assert_eq!(calc_result("(2+3)*4"), Ok(20.0));
    assert_eq!(calc_result("-3+5"), Ok(2.0));
    assert_eq!(
        calc_result("2^3^2"),
        Ok(512.0),
        "power is right-associative"
    );
    assert_eq!(calc_result("9/2"), Ok(4.5));
    assert_eq!(calc_result("50%"), Ok(0.5));
    assert_eq!(calc_result("2×3+1"), Ok(7.0));
    assert_eq!(calc_result(""), Err(CalculatorError::Empty));
    assert_eq!(calc_result("10/0"), Err(CalculatorError::DivisionByZero));
    assert_eq!(calc_result("2+"), Err(CalculatorError::UnexpectedToken));
    assert_eq!(
        calc_result("(2+3"),
        Err(CalculatorError::UnmatchedParenthesis)
    );
    assert_eq!(
        calc_result("1$"),
        Err(CalculatorError::InvalidCharacter('$'))
    );
    assert_eq!(calc_display(4.0), "4");
}

#[test]
fn timer_clamping_formatting_and_phases() {
    assert_eq!(timer_clamp(-5.0), 0.0);
    assert_eq!(timer_clamp(30.0 * 3600.0), 24.0 * 3600.0);
    assert_eq!(timer_clamp(f64::NAN), 0.0);
    assert_eq!(timer_clamp(f64::INFINITY), 24.0 * 3600.0);
    assert_eq!(timer_format(0.0), "00:00");
    assert_eq!(timer_format(65.0), "01:05");
    assert_eq!(timer_format(3661.0), "1:01:01");
    assert_eq!(timer_format(0.4), "00:01", "countdown rounds up");
    assert_eq!(
        timer_next_phase(TimerPhase::Focus, 0, 4),
        TimerPhase::ShortBreak
    );
    assert_eq!(
        timer_next_phase(TimerPhase::Focus, 3, 4),
        TimerPhase::ShortBreak
    );
    assert_eq!(
        timer_next_phase(TimerPhase::Focus, 4, 4),
        TimerPhase::LongBreak
    );
    assert_eq!(
        timer_next_phase(TimerPhase::ShortBreak, 4, 4),
        TimerPhase::Focus
    );
    assert_eq!(
        timer_next_phase(TimerPhase::LongBreak, 4, 4),
        TimerPhase::Focus
    );
    assert_eq!(timer_duration(TimerPhase::Focus, 25, 5, 15), 1500.0);
    assert_eq!(timer_duration(TimerPhase::LongBreak, 25, 5, 15), 900.0);
    assert_eq!(timer_minutes_to_seconds(99999), 24.0 * 3600.0);
}

#[test]
fn timer_service_select_phase_advance_and_drift_free_tick() {
    let mut t = TimerDroplet::new(true, 10, 5, 15);
    assert_eq!(t.remaining, 600.0);
    assert_eq!(
        t.select_phase(TimerPhase::ShortBreak, 1_000.0),
        TimerPhase::ShortBreak
    );
    assert_eq!(t.remaining, 300.0);
    // Advance counts the finished focus block and cycles.
    t.select_phase(TimerPhase::Focus, 1_000.0);
    t.resume(1_000.0);
    assert!(t.is_running);
    // Drift-free: tick at +599.9s leaves 0.1 → "00:01".
    t.tick(1_599.9);
    assert_eq!(t.countdown_text(), "00:01");
    // At end it lands on the next phase, is_running stays true→false→advance.
    t.tick(1_600.0);
    assert_eq!(t.phase, TimerPhase::ShortBreak);
    assert!(!t.is_running);
}

#[test]
fn breather_schedule_and_status() {
    assert_eq!(breather_clamped_interval(0), 1);
    assert_eq!(breather_clamped_interval(500), 240);
    assert_eq!(breather_next(1_000.0, 30, false), Some(1_000.0 + 1800.0));
    assert_eq!(
        breather_next(1_000.0, 30, true),
        None,
        "Focus pauses reminders"
    );
    assert_eq!(
        breather_status_text(30, true, None, 0.0),
        "Paused while a Focus is on."
    );
    assert_eq!(
        breather_status_text(30, false, None, 0.0),
        "Breather is off."
    );
    assert_eq!(
        breather_status_text(30, false, Some(-1.0), 0.0),
        "Time for a break."
    );
    assert_eq!(
        breather_status_text(30, false, Some(1_800.0), 0.0),
        "Next break in 30 min · every 30 min."
    );
}

#[test]
fn emoji_search_and_skin_tones_are_local() {
    assert!(!emoji_all().is_empty());
    let found = emoji_search("thumbs up", emoji_all());
    assert_eq!(found.len(), 1);
    assert_eq!(found[0].emoji, "👍");
    // Multi-word AND: a word absent from all fields drops the entry.
    assert!(emoji_search("thumbs nonexistentword", emoji_all()).is_empty());
    assert_eq!(emoji_search("", emoji_all()).len(), emoji_all().len());
    let up = emoji_all().iter().find(|e| e.emoji == "👍").unwrap();
    assert!(emoji_supports_skin_tone(up));
    assert_eq!(emoji_applying(SkinTone::Dark, up), "👍\u{1F3FF}");
    let face = emoji_all().iter().find(|e| e.emoji == "😀").unwrap();
    assert_eq!(
        emoji_applying(SkinTone::Dark, face),
        "😀",
        "no tone on faces"
    );
}
