//! `TextCaptureGrouping` — pure fragment→lines grouping for the OCR droplet.
//! `y` grows upward from the bottom, as Vision observations do.

/// One observed word or line fragment in normalised coordinate space.
#[derive(Clone, Debug, PartialEq)]
pub struct RecognizedFragment {
    pub text: String,
    pub x: f64,
    pub y: f64,
    pub confidence: f32,
}

impl RecognizedFragment {
    pub fn new(text: &str, x: f64, y: f64, confidence: f32) -> Self {
        Self {
            text: text.to_string(),
            x,
            y,
            confidence,
        }
    }
}

pub const DEFAULT_VERTICAL_TOLERANCE: f64 = 0.012;

/// `TextCaptureGrouping.group` — filters by confidence and non-emptiness,
/// sorts top-to-bottom then left-to-right, and joins fragments whose `y`
/// stays within `vertical_tolerance` of the line's anchor.
pub fn group(
    fragments: &[RecognizedFragment],
    vertical_tolerance: f64,
    minimum_confidence: f32,
) -> Vec<String> {
    let mut usable: Vec<&RecognizedFragment> = fragments
        .iter()
        .filter(|f| f.confidence >= minimum_confidence)
        .filter(|f| !f.text.trim().is_empty())
        .collect();
    usable.sort_by(|a, b| {
        if (a.y - b.y).abs() > vertical_tolerance {
            b.y.partial_cmp(&a.y).unwrap_or(std::cmp::Ordering::Equal)
        } else {
            a.x.partial_cmp(&b.x).unwrap_or(std::cmp::Ordering::Equal)
        }
    });
    let mut lines = Vec::new();
    let mut current: Vec<&RecognizedFragment> = Vec::new();
    let mut anchor: Option<f64> = None;
    for fragment in usable {
        if let Some(a) = anchor {
            if (fragment.y - a).abs() > vertical_tolerance {
                let joined = join(&current);
                if !joined.is_empty() {
                    lines.push(joined);
                }
                current.clear();
            }
        }
        current.push(fragment);
        anchor = Some(current.last().unwrap().y);
    }
    let last = join(&current);
    if !last.is_empty() {
        lines.push(last);
    }
    lines
}

/// `cleanedText(_:)` — collapses space runs and drops repeated consecutive
/// lines produced by overlapping Vision tiles.
pub fn cleaned_text(lines: &[String]) -> String {
    let mut result: Vec<String> = Vec::new();
    for raw in lines {
        let line = collapse_spaces(raw);
        if line.is_empty() || result.last() == Some(&line) {
            continue;
        }
        result.push(line);
    }
    result.join("\n")
}

fn join(fragments: &[&RecognizedFragment]) -> String {
    collapse_spaces(
        &fragments
            .iter()
            .map(|f| f.text.as_str())
            .collect::<Vec<_>>()
            .join(" "),
    )
}

/// `split(whereSeparator: isWhitespace || isNewline)` then single-space join.
fn collapse_spaces(text: &str) -> String {
    text.split_whitespace().collect::<Vec<_>>().join(" ")
}
