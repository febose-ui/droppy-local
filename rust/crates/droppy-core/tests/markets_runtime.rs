use droppy_core::appruntime::*;
use droppy_core::capture::{copied_file_detail, group_paths, text_clip_type, COPIED_IMAGE_DETAIL};
use droppy_core::clips::ClipType;
use droppy_core::markets::*;

#[test]
fn market_urls_and_symbols() {
    assert_eq!(
        stock_url("NVDA"),
        "https://query1.finance.yahoo.com/v8/finance/chart/NVDA?interval=1d&range=1d"
    );
    assert!(crypto_url().contains("ids=bitcoin,ethereum"));
    assert_eq!(ENABLED_KEY, "settings.droplet.markets");
    assert_eq!(CACHE_SECONDS, 60.0);
}

#[test]
fn parse_stock_chart() {
    let data = br#"{"chart":{"result":[{"meta":{"symbol":"NVDA","regularMarketPrice":110.0,"chartPreviousClose":100.0}}]}}"#;
    let quotes = parse_stock(data);
    assert_eq!(quotes.len(), 1);
    assert_eq!(quotes[0].symbol, "NVDA");
    assert!((quotes[0].change_percent.unwrap() - 10.0).abs() < 1e-9);
    // Missing previous close → no change.
    let no_close =
        parse_stock(br#"{"chart":{"result":[{"meta":{"symbol":"G","regularMarketPrice":5.0}}]}}"#);
    assert_eq!(no_close[0].change_percent, None);
    // Malformed → empty, never a guess.
    assert!(parse_stock(b"not json").is_empty());
    assert!(parse_stock(br#"{"chart":{"result":[{"meta":{}}]}}"#).is_empty());
}

#[test]
fn parse_crypto_fixed_order() {
    let data = br#"{"ethereum":{"usd":3000.0,"usd_24h_change":-2.5},"bitcoin":{"usd":90000.0}}"#;
    let quotes = parse_crypto(data);
    assert_eq!(quotes.len(), 2);
    assert_eq!(quotes[0].symbol, "BTC");
    assert_eq!(quotes[1].change_percent, Some(-2.5));
    // Missing a coin → it's simply absent.
    let partial = parse_crypto(br#"{"bitcoin":{"usd":1.0}}"#);
    assert_eq!(partial.len(), 1);
}

#[test]
fn quotes_sorted_by_symbol() {
    let quotes = sorted(vec![
        MarketQuote {
            symbol: "NVDA".into(),
            price: 1.0,
            change_percent: None,
        },
        MarketQuote {
            symbol: "BTC".into(),
            price: 2.0,
            change_percent: None,
        },
    ]);
    assert_eq!(quotes[0].symbol, "BTC");
}

#[test]
fn isolated_review_validate() {
    let tmp = "/tmp";
    let root = "/tmp/DroppyReview-1a2b3c4d-1234-1234-1234-1234567890ab";
    let r = IsolatedReview::validate(root, tmp, &[], true, false).unwrap();
    assert_eq!(r.preferences_domain(), format!("{root}/Preferences"));
    assert_eq!(
        r.clipboard_name(),
        "DroppyReview-1a2b3c4d-1234-1234-1234-1234567890ab-clipboard"
    );
    // Allowed seeds pass; anything else fails.
    assert!(IsolatedReview::validate(
        root,
        tmp,
        &["app.log".to_string(), "idle-sample".to_string()],
        true,
        false
    )
    .is_some());
    assert!(IsolatedReview::validate(root, tmp, &["evil".to_string()], true, false).is_none());
    // Wrong parent, missing prefix, bad uuid, symlink, not-a-dir.
    assert!(IsolatedReview::validate(
        "/x/DroppyReview-1a2b3c4d-1234-1234-1234-1234567890ab",
        tmp,
        &[],
        true,
        false
    )
    .is_none());
    assert!(IsolatedReview::validate(
        "/tmp/Nope-1a2b3c4d-1234-1234-1234-1234567890ab",
        tmp,
        &[],
        true,
        false
    )
    .is_none());
    assert!(
        IsolatedReview::validate("/tmp/DroppyReview-notauuid", tmp, &[], true, false).is_none()
    );
    assert!(IsolatedReview::validate(root, tmp, &[], true, true).is_none());
    assert!(IsolatedReview::validate(root, tmp, &[], false, false).is_none());
    // Unhyphenated uuid works.
    assert!(IsolatedReview::validate(
        "/tmp/DroppyReview-1a2b3c4d1234123412341234567890ab",
        tmp,
        &[],
        true,
        false
    )
    .is_some());
}

#[test]
fn review_defaults_registered() {
    let d = review_defaults();
    assert_eq!(d.len(), 6);
    assert!(d.contains(&("didShowIntro", true)));
    assert!(d.contains(&("settings.general.trackedFolders", false)));
}

#[test]
fn capture_reader_picks() {
    assert_eq!(text_clip_type("func main() {}"), ClipType::Code);
    assert_eq!(text_clip_type("import Foundation"), ClipType::Code);
    assert_eq!(text_clip_type("a class thing"), ClipType::Code);
    assert_eq!(text_clip_type("just words"), ClipType::All);
    assert_eq!(COPIED_IMAGE_DETAIL, "Copied image");
    assert_eq!(copied_file_detail(Some(4)), "4 files");
    assert_eq!(copied_file_detail(None), "Copied file");
    // group_paths: dedupe, ≥2 only.
    assert_eq!(
        group_paths(&["/a".into(), "/a".into(), "/b".into()]),
        Some(vec!["/a".to_string(), "/b".to_string()])
    );
    assert_eq!(group_paths(&["/a".into()]), None);
}
