//! `LauncherModels` + `LauncherRanking` + `LauncherSources` +
//! `LauncherEvaluator` — Pulse's pure core. Ranking, grouping, unit
//! conversion and the safe arithmetic parser are all side-effect-free; the
//! Spotlight query and app discovery stay platform seams.

use crate::text::fold;
use std::collections::HashSet;

// MARK: - Models (LauncherModels.swift)

pub const MAX_RESULTS_PER_GROUP: usize = 5;
pub const MAX_RESULTS: usize = 12;
pub const FILE_RESULTS: usize = 8;
pub const RANKING_POOL: usize = 72;
/// `LauncherLimits.fileSearchTimeout`.
pub const FILE_SEARCH_TIMEOUT: f64 = 0.45;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum LauncherGroup {
    Apps,
    Settings,
    Files,
    Clips,
    Snippets,
    Windows,
}

impl LauncherGroup {
    /// `LauncherGroup.displayOrder` — fixed so the panel never reshuffles.
    pub const DISPLAY_ORDER: [LauncherGroup; 6] = [
        Self::Apps,
        Self::Settings,
        Self::Files,
        Self::Clips,
        Self::Snippets,
        Self::Windows,
    ];

    pub fn raw(self) -> &'static str {
        match self {
            Self::Apps => "apps",
            Self::Settings => "settings",
            Self::Files => "files",
            Self::Clips => "clips",
            Self::Snippets => "snippets",
            Self::Windows => "windows",
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum LauncherKind {
    App,
    File,
    SettingsPane,
    Clip,
    Snippet,
    Window,
}

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub enum LauncherPayload {
    App { path: String },
    File { path: String },
    SettingsPane { route: String },
    Clip { id: String },
    Snippet { id: String },
    Window { owner: String },
}

/// A searchable record; folded fields are computed once at construction.
#[derive(Clone, Debug, PartialEq)]
pub struct LauncherCandidate {
    pub id: String,
    pub title: String,
    pub subtitle: Option<String>,
    pub keywords: Option<String>,
    pub symbol: String,
    pub group: LauncherGroup,
    pub kind: LauncherKind,
    pub payload: LauncherPayload,
    pub normalized_title: String,
    pub normalized_subtitle: String,
    pub normalized_keywords: String,
}

impl LauncherCandidate {
    #[allow(clippy::too_many_arguments)]
    pub fn new(
        id: impl Into<String>,
        title: impl Into<String>,
        subtitle: Option<String>,
        keywords: Option<String>,
        symbol: impl Into<String>,
        group: LauncherGroup,
        kind: LauncherKind,
        payload: LauncherPayload,
    ) -> Self {
        let title = title.into();
        Self {
            normalized_title: normalize(&title),
            normalized_subtitle: normalize(subtitle.as_deref().unwrap_or("")),
            normalized_keywords: normalize(keywords.as_deref().unwrap_or("")),
            id: id.into(),
            title,
            subtitle,
            keywords,
            symbol: symbol.into(),
            group,
            kind,
            payload,
        }
    }
}

/// A scored row; `sortKey` is the folded title so ties stay locale-free.
#[derive(Clone, Debug, PartialEq)]
pub struct LauncherItem {
    pub id: String,
    pub title: String,
    pub subtitle: Option<String>,
    pub symbol: String,
    pub group: LauncherGroup,
    pub kind: LauncherKind,
    pub payload: LauncherPayload,
    pub score: i64,
    pub sort_key: String,
}

impl LauncherItem {
    pub fn new(candidate: &LauncherCandidate, score: i64) -> Self {
        Self {
            id: format!("{}.{}", candidate.group.raw(), candidate.id),
            title: candidate.title.clone(),
            subtitle: candidate.subtitle.clone(),
            symbol: candidate.symbol.clone(),
            group: candidate.group,
            kind: candidate.kind,
            payload: candidate.payload.clone(),
            score,
            sort_key: candidate.normalized_title.clone(),
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct LauncherSection {
    pub group: LauncherGroup,
    pub items: Vec<LauncherItem>,
}

/// `LauncherSnippet` — the stored row shape (load/save stay a prefs seam).
#[derive(Clone, Debug, PartialEq, Eq, Hash, serde::Serialize, serde::Deserialize)]
pub struct LauncherSnippet {
    pub id: String,
    pub title: String,
    pub text: String,
}

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub struct LauncherFileHit {
    pub name: String,
    pub path: String,
}

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub struct LauncherAppRecord {
    pub name: String,
    pub path: String,
    pub bundle_id: Option<String>,
}

// MARK: - Ranking (LauncherRanking)

/// `folding(options: [.caseInsensitive, .diacriticInsensitive])` then a
/// whitespace collapse.
pub fn normalize(text: &str) -> String {
    fold(text).split_whitespace().collect::<Vec<_>>().join(" ")
}

/// Folded once per search, not once per candidate.
#[derive(Clone, Debug)]
pub struct NormalizedQuery {
    pub text: String,
    pub words: Vec<String>,
}

impl NormalizedQuery {
    pub fn new(raw: &str) -> Self {
        let text = normalize(raw);
        let words = text
            .split(' ')
            .filter(|w| !w.is_empty())
            .map(str::to_string)
            .collect();
        Self { text, words }
    }
}

fn initials(text: &str) -> String {
    text.split(' ').filter_map(|w| w.chars().next()).collect()
}

fn is_subsequence(needle: &str, haystack: &str) -> bool {
    let mut chars = haystack.chars();
    needle.chars().all(|n| chars.by_ref().any(|h| h == n))
}

/// Higher is better; 0 is "not a match". Exact → title prefix → word
/// starts → loose substrings → initials/subsequence.
fn score_fields(q: &NormalizedQuery, t: &str, s: &str, k: &str) -> i64 {
    let query = q.text.as_str();
    if query.is_empty() {
        return 0;
    }
    if t == query {
        return 130;
    }
    if t.starts_with(query) {
        return 110 - (t.len() as i64 - query.len() as i64).clamp(0, 20);
    }
    if t.split(' ').any(|w| w.starts_with(query)) {
        return 92;
    }
    if s.split(' ').any(|w| w.starts_with(query)) {
        return 74;
    }
    if t.contains(query) {
        return 60;
    }
    if k.split(' ').any(|w| w.starts_with(query)) {
        return 44;
    }
    if k.contains(query) {
        return 34;
    }
    if s.contains(query) {
        return 24;
    }
    let words = &q.words;
    if words.len() > 1 {
        let matched = words
            .iter()
            .filter(|w| t.contains(w.as_str()) || s.contains(w.as_str()) || k.contains(w.as_str()))
            .count() as i64;
        if matched > 0 {
            return 12 + matched * 6;
        }
    }
    if query.len() > 1 {
        if initials(t).starts_with(query) {
            return 16;
        }
        if is_subsequence(query, t) {
            return 8;
        }
    }
    0
}

pub fn score(query: &str, title: &str, subtitle: Option<&str>, keywords: Option<&str>) -> i64 {
    score_fields(
        &NormalizedQuery::new(query),
        &normalize(title),
        &normalize(subtitle.unwrap_or("")),
        &normalize(keywords.unwrap_or("")),
    )
}

pub fn score_candidate(query: &NormalizedQuery, candidate: &LauncherCandidate) -> i64 {
    score_fields(
        query,
        &candidate.normalized_title,
        &candidate.normalized_subtitle,
        &candidate.normalized_keywords,
    )
}

/// Scores, filters, orders and caps in one step.
pub fn ranked(candidates: &[LauncherCandidate], query: &str, cap: usize) -> Vec<LauncherItem> {
    let folded = NormalizedQuery::new(query);
    let mut scored: Vec<LauncherItem> = candidates
        .iter()
        .filter_map(|c| {
            let v = score_candidate(&folded, c);
            (v > 0).then(|| LauncherItem::new(c, v))
        })
        .collect();
    scored.sort_by(|a, b| {
        b.score
            .cmp(&a.score)
            .then_with(|| a.sort_key.cmp(&b.sort_key))
            .then_with(|| a.id.cmp(&b.id))
    });
    scored.truncate(cap.min(RANKING_POOL));
    scored
}

// MARK: - Providers (LauncherSources)

pub fn app_candidates(records: &[LauncherAppRecord]) -> Vec<LauncherCandidate> {
    records
        .iter()
        .map(|app| {
            LauncherCandidate::new(
                format!("app.{}", app.path),
                app.name.clone(),
                app.bundle_id.clone(),
                Some(format!(
                    "app application launch open {}",
                    app.bundle_id.clone().unwrap_or_default()
                )),
                "app.dashed",
                LauncherGroup::Apps,
                LauncherKind::App,
                LauncherPayload::App {
                    path: app.path.clone(),
                },
            )
        })
        .collect()
}

/// `grouped(_:limit:)` — each source gets a fair slice before the cap.
pub fn grouped(items: &[LauncherItem], limit: usize) -> Vec<LauncherSection> {
    let mut remaining = limit;
    let mut out = Vec::new();
    for group in LauncherGroup::DISPLAY_ORDER {
        if remaining == 0 {
            break;
        }
        let rows: Vec<LauncherItem> = items
            .iter()
            .filter(|i| i.group == group)
            .take(MAX_RESULTS_PER_GROUP.min(remaining))
            .cloned()
            .collect();
        if rows.is_empty() {
            continue;
        }
        remaining -= rows.len();
        out.push(LauncherSection { group, items: rows });
    }
    out
}

// MARK: - File search (pure halves of LauncherFileSearch)

/// `canonicalPath` — realpath for real files, standardised spelling as the
/// fallback for a vanished one.
pub fn canonical_path(path: &str) -> String {
    std::fs::canonicalize(path)
        .map(|p| p.to_string_lossy().to_string())
        .unwrap_or_else(|_| standardize(path))
}

fn standardize(path: &str) -> String {
    let mut parts: Vec<&str> = Vec::new();
    for part in path.split('/') {
        match part {
            "" | "." => {}
            ".." => {
                parts.pop();
            }
            p => parts.push(p),
        }
    }
    let joined = parts.join("/");
    if path.starts_with('/') {
        format!("/{joined}")
    } else {
        joined
    }
}

/// `mergedHits(_:limit:)` — groups keep priority order (index first), dedup
/// by canonical path, cap applied after dedup.
pub fn merged_hits(groups: &[Vec<LauncherFileHit>], limit: usize) -> Vec<LauncherFileHit> {
    let mut seen = HashSet::new();
    let mut result = Vec::new();
    for hits in groups {
        for hit in hits {
            let path = canonical_path(&hit.path);
            if !seen.insert(path.clone()) {
                continue;
            }
            result.push(LauncherFileHit {
                name: hit.name.clone(),
                path,
            });
            if result.len() >= limit {
                return result;
            }
        }
    }
    result
}

/// `scanHits(in:matching:)` — depth-bounded, visit-capped walk with the same
/// folded name match the index applies. `list_dir` is the injected
/// filesystem seam: it yields `(name, is_regular_file)` children of a path
/// and is applied recursively through `walk`.
pub fn scan_hits<F>(scopes: &[String], term: &str, mut read_dir: F) -> Vec<LauncherFileHit>
where
    F: FnMut(&str) -> Vec<(String, bool)>,
{
    let needle = normalize(term);
    if needle.is_empty() {
        return Vec::new();
    }
    let mut hits = Vec::new();
    let mut visited = 0usize;
    for scope in scopes {
        walk(scope, 0, &mut visited, &needle, &mut hits, &mut read_dir);
        if visited > 2_000 || hits.len() >= FILE_RESULTS {
            break;
        }
    }
    hits
}

fn walk<F>(
    dir: &str,
    level: usize,
    visited: &mut usize,
    needle: &str,
    hits: &mut Vec<LauncherFileHit>,
    read_dir: &mut F,
) where
    F: FnMut(&str) -> Vec<(String, bool)>,
{
    // `enumerator.level > 4` skips descendants, and the caps return early.
    if level > 4 || *visited > 2_000 || hits.len() >= FILE_RESULTS {
        return;
    }
    for (name, regular) in read_dir(dir) {
        *visited += 1;
        if *visited > 2_000 || hits.len() >= FILE_RESULTS {
            return;
        }
        if name.starts_with('.') {
            continue; // skipsHiddenFiles
        }
        let path = format!("{}/{}", dir.trim_end_matches('/'), name);
        if regular {
            if normalize(&name).contains(needle) {
                hits.push(LauncherFileHit {
                    name: name.clone(),
                    path: canonical_path(&path),
                });
            }
        } else {
            walk(&path, level + 1, visited, needle, hits, read_dir);
        }
    }
}

// MARK: - Unit table (LauncherUnitTable)

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum UnitCategory {
    Length,
    Mass,
    Temperature,
    Time,
    Data,
}

#[derive(Clone, Copy, Debug)]
pub struct Unit {
    pub category: UnitCategory,
    /// base value = (value - offset) * factor
    pub factor: f64,
    pub offset: f64,
}

const fn linear(category: UnitCategory, factor: f64) -> Unit {
    Unit {
        category,
        factor,
        offset: 0.0,
    }
}

const fn shifted(category: UnitCategory, factor: f64, offset: f64) -> Unit {
    Unit {
        category,
        factor,
        offset,
    }
}

fn unit_for(token: &str) -> Option<Unit> {
    let t = token.trim().to_lowercase();
    Some(match t.as_str() {
        // Length — base: metre
        "m" | "meter" | "meters" | "metre" | "metres" => linear(UnitCategory::Length, 1.0),
        "km" | "kilometer" | "kilometers" | "kilometre" | "kilometres" => {
            linear(UnitCategory::Length, 1_000.0)
        }
        "cm" | "centimeter" | "centimeters" | "centimetre" | "centimetres" => {
            linear(UnitCategory::Length, 0.01)
        }
        "mm" | "millimeter" | "millimeters" | "millimetre" | "millimetres" => {
            linear(UnitCategory::Length, 0.001)
        }
        "mi" | "mile" | "miles" => linear(UnitCategory::Length, 1_609.344),
        "yd" | "yard" | "yards" => linear(UnitCategory::Length, 0.9144),
        "ft" | "foot" | "feet" => linear(UnitCategory::Length, 0.3048),
        "in" | "inch" | "inches" => linear(UnitCategory::Length, 0.0254),
        // Mass — base: kilogram
        "kg" | "kilogram" | "kilograms" => linear(UnitCategory::Mass, 1.0),
        "g" | "gram" | "grams" => linear(UnitCategory::Mass, 0.001),
        "mg" | "milligram" | "milligrams" => linear(UnitCategory::Mass, 1e-6),
        "lb" | "lbs" | "pound" | "pounds" => linear(UnitCategory::Mass, 0.453_592_37),
        "oz" | "ounce" | "ounces" => linear(UnitCategory::Mass, 0.028_349_523_125),
        // Time — base: second
        "s" | "sec" | "secs" | "second" | "seconds" => linear(UnitCategory::Time, 1.0),
        "min" | "mins" | "minute" | "minutes" => linear(UnitCategory::Time, 60.0),
        "h" | "hr" | "hrs" | "hour" | "hours" => linear(UnitCategory::Time, 3_600.0),
        "d" | "day" | "days" => linear(UnitCategory::Time, 86_400.0),
        // Data — base: byte
        "b" | "byte" | "bytes" => linear(UnitCategory::Data, 1.0),
        "kb" | "kilobyte" | "kilobytes" => linear(UnitCategory::Data, 1_000.0),
        "mb" | "megabyte" | "megabytes" => linear(UnitCategory::Data, 1e6),
        "gb" | "gigabyte" | "gigabytes" => linear(UnitCategory::Data, 1e9),
        "tb" | "terabyte" | "terabytes" => linear(UnitCategory::Data, 1e12),
        "kib" | "kibibyte" | "kibibytes" => linear(UnitCategory::Data, 1_024.0),
        "mib" | "mebibyte" | "mebibytes" => linear(UnitCategory::Data, 1_048_576.0),
        "gib" | "gibibyte" | "gibibytes" => linear(UnitCategory::Data, 1_073_741_824.0),
        // Temperature — base: Celsius (value - offset) * factor
        "c" | "celsius" | "degc" | "°c" => shifted(UnitCategory::Temperature, 1.0, 0.0),
        "f" | "fahrenheit" | "degf" | "°f" => shifted(UnitCategory::Temperature, 5.0 / 9.0, 32.0),
        "k" | "kelvin" => shifted(UnitCategory::Temperature, 1.0, 273.15),
        _ => return None,
    })
}

pub fn convert_units(value: f64, from: &str, to: &str) -> Option<f64> {
    let (a, b) = (unit_for(from)?, unit_for(to)?);
    if a.category != b.category {
        return None;
    }
    let base = (value - a.offset) * a.factor;
    Some(base / b.factor + b.offset)
}

const CURRENCIES: &[&str] = &[
    "usd", "eur", "gbp", "jpy", "cad", "aud", "chf", "cny", "sek", "nok", "dkk", "nzd", "inr",
    "sgd", "hkd", "krw", "brl", "mxn", "zar", "pln",
];

pub fn is_currency(token: &str) -> bool {
    CURRENCIES.contains(&token.to_lowercase().as_str())
}

// MARK: - Arithmetic evaluator (LauncherEvaluator)

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CalcError {
    Invalid,
    DivisionByZero,
}

#[derive(Clone, Debug, PartialEq)]
pub enum LauncherEvaluation {
    Arithmetic(f64),
    Conversion {
        value: f64,
        from: String,
        to: String,
        result: f64,
    },
    Currency {
        value: f64,
        from: String,
        to: String,
        result: f64,
    },
    Error(String),
}

#[derive(Clone, Copy, Debug, PartialEq)]
enum Token {
    Number(f64),
    Plus,
    Minus,
    Times,
    Divide,
    Modulo,
    LeftParen,
    RightParen,
}

fn tokenize(text: &str) -> Result<Vec<Token>, CalcError> {
    let mut tokens = Vec::new();
    let mut chars = text.chars().peekable();
    while let Some(&c) = chars.peek() {
        if c.is_whitespace() {
            chars.next();
            continue;
        }
        if c.is_numeric() || c == '.' {
            let mut literal = String::new();
            let mut dots = 0;
            while let Some(&cur) = chars.peek() {
                if cur.is_numeric() {
                    literal.push(cur);
                } else if cur == '.' {
                    dots += 1;
                    if dots != 1 {
                        return Err(CalcError::Invalid);
                    }
                    literal.push('.');
                } else {
                    break;
                }
                chars.next();
            }
            tokens.push(Token::Number(
                literal.parse::<f64>().map_err(|_| CalcError::Invalid)?,
            ));
            continue;
        }
        chars.next();
        tokens.push(match c {
            '+' => Token::Plus,
            '-' => Token::Minus,
            '*' => Token::Times,
            '/' => Token::Divide,
            '%' => Token::Modulo,
            '(' => Token::LeftParen,
            ')' => Token::RightParen,
            _ => return Err(CalcError::Invalid),
        });
    }
    Ok(tokens)
}

struct Parser {
    tokens: Vec<Token>,
    position: usize,
}

impl Parser {
    fn parse(&mut self) -> Result<f64, CalcError> {
        if self.tokens.is_empty() {
            return Err(CalcError::Invalid);
        }
        match self.expression() {
            Err(e) => Err(e),
            Ok(v) if self.position == self.tokens.len() => {
                if v.is_finite() {
                    Ok(v)
                } else {
                    Err(CalcError::Invalid)
                }
            }
            Ok(_) => Err(CalcError::Invalid),
        }
    }

    fn expression(&mut self) -> Result<f64, CalcError> {
        let mut left = self.term()?;
        while self.position < self.tokens.len() {
            let op = self.tokens[self.position];
            if op != Token::Plus && op != Token::Minus {
                break;
            }
            self.position += 1;
            let rhs = self.term()?;
            left = if op == Token::Plus {
                left + rhs
            } else {
                left - rhs
            };
        }
        Ok(left)
    }

    fn term(&mut self) -> Result<f64, CalcError> {
        let mut left = self.factor()?;
        while self.position < self.tokens.len() {
            let op = self.tokens[self.position];
            if op == Token::LeftParen {
                // Implicit multiplication: 2(3 + 4).
                left *= self.factor()?;
                continue;
            }
            if op != Token::Times && op != Token::Divide && op != Token::Modulo {
                break;
            }
            self.position += 1;
            let rhs = self.factor()?;
            match op {
                Token::Times => left *= rhs,
                Token::Divide => {
                    if rhs == 0.0 {
                        return Err(CalcError::DivisionByZero);
                    }
                    left /= rhs;
                }
                _ => {
                    if rhs == 0.0 {
                        return Err(CalcError::DivisionByZero);
                    }
                    left %= rhs;
                }
            }
        }
        Ok(left)
    }

    fn factor(&mut self) -> Result<f64, CalcError> {
        if self.position >= self.tokens.len() {
            return Err(CalcError::Invalid);
        }
        match self.tokens[self.position] {
            Token::Plus => {
                self.position += 1;
                self.factor()
            }
            Token::Minus => {
                self.position += 1;
                Ok(-self.factor()?)
            }
            _ => self.primary(),
        }
    }

    fn primary(&mut self) -> Result<f64, CalcError> {
        if self.position >= self.tokens.len() {
            return Err(CalcError::Invalid);
        }
        match self.tokens[self.position] {
            Token::Number(v) => {
                self.position += 1;
                Ok(v)
            }
            Token::LeftParen => {
                self.position += 1;
                let inner = self.expression()?;
                if self.position >= self.tokens.len()
                    || self.tokens[self.position] != Token::RightParen
                {
                    return Err(CalcError::Invalid);
                }
                self.position += 1;
                Ok(inner)
            }
            _ => Err(CalcError::Invalid),
        }
    }
}

fn arithmetic(expression: &str) -> Result<f64, CalcError> {
    Parser {
        tokens: tokenize(expression)?,
        position: 0,
    }
    .parse()
}

/// `looksEvaluable` — a number plus an operator, or a conversion shape.
pub fn looks_evaluable(query: &str) -> bool {
    let trimmed = query.trim();
    if !trimmed.chars().any(|c| c.is_numeric()) {
        return false;
    }
    if parse_conversion(trimmed).is_some() {
        return true;
    }
    trimmed.chars().any(|c| "+-*/%()".contains(c))
}

/// `evaluate` — synchronous core. `rate` is the already-fetched FX rate when
/// both units are currencies; the live fetch stays a shell seam.
pub fn evaluate(query: &str, rate: Option<f64>) -> Option<LauncherEvaluation> {
    let trimmed = query.trim();
    if trimmed.is_empty() {
        return None;
    }
    if let Some(conversion) = parse_conversion(trimmed) {
        return Some(evaluate_conversion(conversion, rate));
    }
    if trimmed.chars().any(|c| c.is_numeric()) && trimmed.chars().any(|c| "+-*/%()".contains(c)) {
        return Some(evaluate_arithmetic(trimmed));
    }
    None
}

pub fn evaluate_arithmetic(expression: &str) -> LauncherEvaluation {
    match arithmetic(expression) {
        Ok(v) => LauncherEvaluation::Arithmetic(v),
        Err(CalcError::DivisionByZero) => {
            LauncherEvaluation::Error("Can’t divide by zero.".to_string())
        }
        Err(CalcError::Invalid) => LauncherEvaluation::Error("Check the expression.".to_string()),
    }
}

/// `parseConversion` — the *last* `to`/`in`/`as` wins, so "10 in to cm"
/// reads the first `in` as inches.
pub fn parse_conversion(text: &str) -> Option<(f64, String, String)> {
    let tokens: Vec<&str> = text.split_whitespace().collect();
    if tokens.len() < 3 {
        return None;
    }
    for i in (0..tokens.len()).rev() {
        let word = tokens[i].to_lowercase();
        if !["to", "in", "as"].contains(&word.as_str()) {
            continue;
        }
        let left = &tokens[..i];
        let right = &tokens[i + 1..];
        if left.len() < 2 {
            continue;
        }
        let Ok(value) = left[0].parse::<f64>() else {
            continue;
        };
        let from = left[1..].join(" ");
        let to = right.join(" ");
        if from.is_empty() || to.is_empty() {
            continue;
        }
        return Some((value, from, to));
    }
    None
}

fn evaluate_conversion(
    (value, from, to): (f64, String, String),
    rate: Option<f64>,
) -> LauncherEvaluation {
    if let Some(result) = convert_units(value, &from, &to) {
        return LauncherEvaluation::Conversion {
            value,
            from,
            to,
            result,
        };
    }
    if !is_currency(&from) || !is_currency(&to) {
        return LauncherEvaluation::Error("I don’t know that unit.".to_string());
    }
    let (source, target) = (from.to_uppercase(), to.to_uppercase());
    if source == target {
        return LauncherEvaluation::Conversion {
            value,
            from: source,
            to: target,
            result: value,
        };
    }
    match rate {
        Some(r) if r.is_finite() && r > 0.0 => LauncherEvaluation::Currency {
            value,
            from: source,
            to: target,
            result: value * r,
        },
        _ => LauncherEvaluation::Error(currency_unavailable_message()),
    }
}

/// `currencyUnavailableMessage` — honest offline copy, no invented number.
pub fn currency_unavailable_message() -> String {
    "Live rates need an internet connection — no exchange rate shown offline.".to_string()
}

/// `format(_:)` — whole values print without decimals; small magnitudes keep
/// enough digits to never round away to zero.
pub fn format_number(value: f64) -> String {
    if !value.is_finite() || value % 1.0 == 0.0 {
        return format!("{value:.0}");
    }
    let magnitude = value.abs();
    let leading_zeros = if magnitude < 1.0 {
        (-magnitude.log10()).ceil() as usize - 1
    } else {
        0
    };
    let formatted = format!("{:.*}", (4 + leading_zeros).min(15), value);
    formatted
        .trim_end_matches('0')
        .trim_end_matches('.')
        .to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn subsequence() {
        assert!(is_subsequence("sf", "safari"));
        assert!(!is_subsequence("fs", "safari"));
    }
}
