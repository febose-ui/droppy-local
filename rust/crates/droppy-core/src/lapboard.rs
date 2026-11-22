//! `Lap`/`LapCard`/`LapBoard` ported — card grouping, trims, splits and the
//! pass-7 slice fix (hashes a slice keeps are after the commits the cut
//! removed, not always the first N).

use crate::model::ReplayKind;
use serde::Serialize;

/// Gaps longer than this between agent events don't count as agent time.
pub const LONGEST_WORKING_GAP: f64 = 300.0;
/// Sessions in one repo this close together are one lap.
pub const JOIN_GAP: f64 = 15.0 * 60.0;

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Step {
    pub kind: ReplayKind,
    pub text: String,
    pub date: f64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub exit_code: Option<i32>,
}
impl Step {
    pub fn is_step_in(&self) -> bool {
        self.kind.is_step_in()
    }
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Lap {
    pub id: String,
    /// "claude", "codex", … — the lap's agent kind, for overlap names.
    pub agent: String,
    pub repo_path: String,
    pub task: Option<String>,
    pub started_at: f64,
    pub ended_at: f64,
    pub agent_seconds: f64,
    /// Nil when nothing measured it (a lap read from logs).
    pub hands_on_seconds: Option<f64>,
    pub step_ins: i64,
    pub commits: Vec<String>,
    pub files_modified: i64,
    pub steps: Vec<Step>,
    /// Full paths it edited, with the last time (logs only; for overlaps).
    #[serde(skip_serializing_if = "std::collections::HashMap::is_empty", default)]
    pub edited_paths: std::collections::HashMap<String, f64>,
}

#[derive(Clone, Debug, Serialize)]
pub struct LapCard {
    pub id: String,
    pub repo_path: String,
    pub lanes: Vec<Lap>,
}

impl LapCard {
    pub fn started_at(&self) -> f64 {
        self.lanes
            .iter()
            .map(|l| l.started_at)
            .fold(f64::INFINITY, f64::min)
    }
    pub fn ended_at(&self) -> f64 {
        self.lanes
            .iter()
            .map(|l| l.ended_at)
            .fold(f64::NEG_INFINITY, f64::max)
    }
    pub fn span(&self) -> f64 {
        (self.ended_at() - self.started_at()).max(0.0)
    }
    /// Minutes with nothing happening between first and last; None when a
    /// lap has too little to judge.
    pub fn drift_seconds(&self) -> Option<f64> {
        let mut dates: Vec<f64> = self
            .lanes
            .iter()
            .flat_map(|l| {
                l.steps
                    .iter()
                    .map(|s| s.date)
                    .chain([l.started_at, l.ended_at])
            })
            .collect();
        dates.sort_by(|a, b| a.partial_cmp(b).unwrap());
        if dates.len() < 3 || self.span() < 120.0 {
            return None;
        }
        Some(
            dates
                .windows(2)
                .map(|w| w[1] - w[0])
                .filter(|&g| g >= 300.0)
                .sum(),
        )
    }
    pub fn focus(&self) -> Option<f64> {
        let drift = self.drift_seconds()?;
        if self.span() <= 0.0 {
            return None;
        }
        Some((1.0 - drift / self.span()).clamp(0.0, 1.0))
    }
}

/// Trims, splits and hides, keyed by card id.
#[derive(Clone, Debug, Default)]
pub struct LapEdits {
    pub hidden: std::collections::HashSet<String>,
    pub trims: std::collections::HashMap<String, (f64, f64)>,
    pub splits: std::collections::HashMap<String, Vec<f64>>,
}

/// Hook laps win over the same session read from its log.
pub fn merge(hook: Vec<Lap>, log: Vec<Lap>) -> Vec<Lap> {
    let hooked: std::collections::HashSet<String> =
        hook.iter().map(|l| l.id.to_lowercase()).collect();
    let from_logs = log.into_iter().filter(|lap| {
        let bare = lap.id.splitn(2, '-').last().unwrap_or(&lap.id);
        !hooked.contains(&bare.to_lowercase()) && !hooked.contains(&lap.id.to_lowercase())
    });
    hook.into_iter().chain(from_logs).collect()
}

/// Groups sessions into cards: same repo, overlapping or within `joinGap`.
pub fn cards(laps: &[Lap]) -> Vec<LapCard> {
    let mut cards: Vec<LapCard> = Vec::new();
    let mut sorted: Vec<&Lap> = laps.iter().collect();
    sorted.sort_by(|a, b| a.started_at.partial_cmp(&b.started_at).unwrap());
    for lap in sorted {
        if let Some(index) = cards.iter().rposition(|c: &LapCard| {
            c.repo_path == lap.repo_path && lap.started_at <= c.ended_at() + JOIN_GAP
        }) {
            cards[index].lanes.push(lap.clone());
        } else {
            cards.push(LapCard {
                id: lap.id.clone(),
                repo_path: lap.repo_path.clone(),
                lanes: vec![lap.clone()],
            });
        }
    }
    cards.sort_by(|a, b| b.ended_at().partial_cmp(&a.ended_at()).unwrap());
    cards
}

/// Applies trims and splits; hidden cards are dropped unless `show_hidden`.
pub fn apply(edits: &LapEdits, cards: &[LapCard], show_hidden: bool) -> Vec<LapCard> {
    cards
        .iter()
        .flat_map(|card| {
            let mut card = card.clone();
            if let Some(&(start, end)) = edits.trims.get(&card.id) {
                card.lanes = card
                    .lanes
                    .iter()
                    .filter_map(|l| slice(l, start, end, None))
                    .collect();
            }
            if card.lanes.is_empty() {
                return Vec::new();
            }
            let mut cuts: Vec<f64> = edits
                .splits
                .get(&card.id)
                .cloned()
                .unwrap_or_default()
                .into_iter()
                .filter(|&c| c > card.started_at() && c < card.ended_at())
                .collect();
            cuts.sort_by(|a, b| a.partial_cmp(b).unwrap());
            if cuts.is_empty() {
                return vec![card];
            }
            let mut bounds = vec![card.started_at()];
            bounds.extend(cuts);
            bounds.push(card.ended_at());
            bounds
                .windows(2)
                .enumerate()
                .filter_map(|(index, range)| {
                    let lanes: Vec<Lap> = card
                        .lanes
                        .iter()
                        .filter_map(|l| slice(l, range[0], range[1], Some(index as u32 + 1)))
                        .collect();
                    (!lanes.is_empty()).then(|| LapCard {
                        id: format!("{}#{}", card.id, index + 1),
                        repo_path: card.repo_path.clone(),
                        lanes,
                    })
                })
                .collect::<Vec<_>>()
        })
        .filter(|c| show_hidden || !edits.hidden.contains(&c.id))
        .collect()
}

/// The part of a lap between two times, numbers worked out again from the
/// steps left. Hands-on time can't be cut honestly, so a cut lap keeps it
/// only when nothing was removed.
pub fn slice(lap: &Lap, from: f64, to: f64, part: Option<u32>) -> Option<Lap> {
    let from = from.max(lap.started_at);
    let to = to.min(lap.ended_at);
    if from > to {
        return None;
    }
    if from == lap.started_at && to == lap.ended_at && part.is_none() {
        return Some(lap.clone());
    }
    let steps: Vec<Step> = lap
        .steps
        .iter()
        .filter(|s| s.date >= from && s.date <= to)
        .cloned()
        .collect();
    let mut agent = 0.0;
    let mut dates = vec![from];
    dates.extend(steps.iter().map(|s| s.date));
    dates.push(to);
    for (index, pair) in dates.windows(2).enumerate() {
        let next = steps.get(index);
        if matches!(
            next.map(|s| s.kind),
            Some(ReplayKind::Prompt) | Some(ReplayKind::Steered)
        ) {
            continue;
        }
        agent += (pair[1] - pair[0]).min(LONGEST_WORKING_GAP);
    }
    agent = agent.min(lap.agent_seconds);
    let committed = steps
        .iter()
        .filter(|s| s.kind == ReplayKind::Committed)
        .count();
    // `lap.commits` runs in the same chronological order as the `.committed`
    // steps, so the hashes a slice keeps are the ones after the commits the
    // cut removed — not always the first N.
    let skipped = lap
        .steps
        .iter()
        .filter(|s| s.kind == ReplayKind::Committed && s.date < from)
        .count();
    let kept: Vec<String> = lap
        .commits
        .iter()
        .skip(skipped)
        .take(committed)
        .cloned()
        .collect();
    let mut sliced = lap.clone();
    sliced.started_at = from;
    sliced.ended_at = to;
    sliced.agent_seconds = agent;
    sliced.hands_on_seconds = None;
    sliced.step_ins = steps.iter().filter(|s| s.is_step_in()).count() as i64;
    sliced.steps = steps;
    sliced.commits = kept;
    sliced
        .commits
        .resize(committed.max(sliced.commits.len()), String::new());
    Some(sliced)
}
