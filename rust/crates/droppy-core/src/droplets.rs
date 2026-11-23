//! Pure droplet cores: `CalculatorDroplet`, `TimerDroplet`, `BreatherDroplet`,
//! `EmojiPickerDroplet`. Time moves are driven by an injected `now: f64` so
//! the whole countdown state machine stays testable.

// MARK: - CalculatorDroplet

#[derive(Clone, Debug, PartialEq)]
pub enum CalculatorError {
    Empty,
    InvalidCharacter(char),
    DivisionByZero,
    UnmatchedParenthesis,
    UnexpectedToken,
    Overflow,
}

#[derive(Clone, Copy, Debug, PartialEq)]
enum CalcToken {
    Number(f64),
    Plus,
    Minus,
    Multiply,
    Divide,
    Power,
    Percent,
    LParen,
    RParen,
}

fn calc_tokenize(text: &str) -> Result<Vec<CalcToken>, CalculatorError> {
    let chars: Vec<char> = text.chars().collect();
    let mut tokens = Vec::new();
    let mut literal = String::new();
    let mut i = 0;
    macro_rules! flush {
        () => {
            if !literal.is_empty() {
                let v = literal
                    .parse::<f64>()
                    .map_err(|_| CalculatorError::Overflow)?;
                if !v.is_finite() {
                    return Err(CalculatorError::Overflow);
                }
                tokens.push(CalcToken::Number(v));
                literal.clear();
            }
        };
    }
    while i < chars.len() {
        let ch = chars[i];
        if (ch.is_ascii() && ch.is_numeric()) || ch == '.' {
            literal.push(ch);
            i += 1;
            continue;
        }
        flush!();
        match ch {
            '+' => tokens.push(CalcToken::Plus),
            '-' => tokens.push(CalcToken::Minus),
            '*' | '×' => tokens.push(CalcToken::Multiply),
            '/' | '÷' => tokens.push(CalcToken::Divide),
            '^' => tokens.push(CalcToken::Power),
            '%' => tokens.push(CalcToken::Percent),
            '(' => tokens.push(CalcToken::LParen),
            ')' => tokens.push(CalcToken::RParen),
            ' ' | '\t' | '\n' => {}
            other => return Err(CalculatorError::InvalidCharacter(other)),
        }
        i += 1;
    }
    flush!();
    Ok(tokens)
}

struct CalcParser {
    tokens: Vec<CalcToken>,
    index: usize,
}

impl CalcParser {
    fn parse(&mut self) -> Result<f64, CalculatorError> {
        if self.tokens.is_empty() {
            return Err(CalculatorError::Empty);
        }
        let value = self.expression()?;
        if self.index != self.tokens.len() {
            return Err(CalculatorError::UnexpectedToken);
        }
        if !value.is_finite() {
            return Err(CalculatorError::Overflow);
        }
        Ok(value)
    }

    fn expression(&mut self) -> Result<f64, CalculatorError> {
        let mut value = self.term()?;
        while self.index < self.tokens.len() {
            match self.tokens[self.index] {
                CalcToken::Plus => {
                    self.index += 1;
                    value += self.term()?;
                }
                CalcToken::Minus => {
                    self.index += 1;
                    value -= self.term()?;
                }
                _ => return Ok(value),
            }
        }
        Ok(value)
    }

    fn term(&mut self) -> Result<f64, CalculatorError> {
        let mut value = self.factor()?;
        while self.index < self.tokens.len() {
            match self.tokens[self.index] {
                CalcToken::Multiply => {
                    self.index += 1;
                    value *= self.factor()?;
                }
                CalcToken::Divide => {
                    self.index += 1;
                    let divisor = self.factor()?;
                    if divisor == 0.0 {
                        return Err(CalculatorError::DivisionByZero);
                    }
                    value /= divisor;
                }
                _ => return Ok(value),
            }
        }
        Ok(value)
    }

    /// `^` is right-associative: 2^3^2 = 512.
    fn factor(&mut self) -> Result<f64, CalculatorError> {
        let base = self.unary()?;
        if self.index < self.tokens.len() && self.tokens[self.index] == CalcToken::Power {
            self.index += 1;
            return Ok(base.powf(self.factor()?));
        }
        Ok(base)
    }

    fn unary(&mut self) -> Result<f64, CalculatorError> {
        if self.index >= self.tokens.len() {
            return Err(CalculatorError::UnexpectedToken);
        }
        match self.tokens[self.index] {
            CalcToken::Plus => {
                self.index += 1;
                self.unary()
            }
            CalcToken::Minus => {
                self.index += 1;
                Ok(-self.unary()?)
            }
            _ => self.primary(),
        }
    }

    fn primary(&mut self) -> Result<f64, CalculatorError> {
        if self.index >= self.tokens.len() {
            return Err(CalculatorError::UnexpectedToken);
        }
        let mut value = match self.tokens[self.index] {
            CalcToken::Number(n) => {
                self.index += 1;
                n
            }
            CalcToken::LParen => {
                self.index += 1;
                let v = self.expression()?;
                if self.index >= self.tokens.len() || self.tokens[self.index] != CalcToken::RParen {
                    return Err(CalculatorError::UnmatchedParenthesis);
                }
                self.index += 1;
                v
            }
            CalcToken::RParen => return Err(CalculatorError::UnmatchedParenthesis),
            _ => return Err(CalculatorError::UnexpectedToken),
        };
        // Postfix percent: 50% = 0.5, applied per '%'.
        while self.index < self.tokens.len() && self.tokens[self.index] == CalcToken::Percent {
            self.index += 1;
            value /= 100.0;
        }
        Ok(value)
    }
}

/// `CalculatorEvaluator.result`.
pub fn calc_result(expression: &str) -> Result<f64, CalculatorError> {
    let tokens = calc_tokenize(expression)?;
    CalcParser { tokens, index: 0 }.parse()
}

/// `CalculatorDropletService.display` — whole values drop the decimal.
pub fn calc_display(value: f64) -> String {
    if !value.is_finite() {
        return "—".to_string();
    }
    if value.round() == value && value.abs() < 1e15 {
        return format!("{value:.0}");
    }
    let mut text = format!("{value:.8}");
    while text.contains('.') && text.ends_with('0') {
        text.pop();
    }
    if text.ends_with('.') {
        text.pop();
    }
    if text.ends_with(".0") {
        text.truncate(text.len() - 2);
    }
    text
}

// MARK: - TimerDroplet

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum TimerPhase {
    Focus,
    ShortBreak,
    LongBreak,
}

pub const TIMER_MAX_SECONDS: f64 = 24.0 * 60.0 * 60.0;

/// `TimerDropletLogic.clamp` — 0…24h, NaN→0, +∞→max.
pub fn timer_clamp(seconds: f64) -> f64 {
    if !seconds.is_finite() {
        return if seconds > 0.0 {
            TIMER_MAX_SECONDS
        } else {
            0.0
        };
    }
    seconds.clamp(0.0, TIMER_MAX_SECONDS)
}

pub fn timer_minutes_to_seconds(minutes: i64) -> f64 {
    timer_clamp(minutes.max(0) as f64 * 60.0)
}

/// `mm:ss` under an hour, `h:mm:ss` from an hour up — the countdown rounds
/// *up* so 0.4s still shows a whole second.
pub fn timer_format(seconds: f64) -> String {
    let total = timer_clamp(seconds).ceil() as i64;
    let (h, m, s) = (total / 3600, (total % 3600) / 60, total % 60);
    if h > 0 {
        format!("{h}:{m:02}:{s:02}")
    } else {
        format!("{m:02}:{s:02}")
    }
}

/// A focus block is followed by a long break every `long_break_every`
/// blocks, otherwise a short one. Every break is followed by focus.
pub fn timer_next_phase(
    after: TimerPhase,
    completed_focus_blocks: i64,
    long_break_every: i64,
) -> TimerPhase {
    match after {
        TimerPhase::Focus => {
            let every = long_break_every.max(1);
            if completed_focus_blocks > 0 && completed_focus_blocks % every == 0 {
                TimerPhase::LongBreak
            } else {
                TimerPhase::ShortBreak
            }
        }
        _ => TimerPhase::Focus,
    }
}

pub fn timer_duration(
    phase: TimerPhase,
    focus_minutes: i64,
    short_minutes: i64,
    long_minutes: i64,
) -> f64 {
    timer_minutes_to_seconds(match phase {
        TimerPhase::Focus => focus_minutes,
        TimerPhase::ShortBreak => short_minutes,
        TimerPhase::LongBreak => long_minutes,
    })
}

/// `TimerDropletService` — drift-free `endDate` countdown. `now` (epoch
/// seconds) is injected so ticks never wait in a test; the `ticker` seam is
/// the shell's job.
pub struct TimerDroplet {
    pub phase: TimerPhase,
    pub remaining: f64,
    pub is_running: bool,
    pub completed_focus_blocks: i64,
    end_date: Option<f64>,
    /// Minutes read from prefs: (focus, short, long), already clamped 1–1440.
    durations: (i64, i64, i64),
    /// `onPhaseComplete` hook — the finished phase, not the new one.
    pub on_phase_complete: Option<Box<dyn FnMut(TimerPhase)>>,
    /// `onTick` — island countdown string on every state change.
    pub on_tick: Option<Box<dyn FnMut(String)>>,
    is_enabled: bool,
}

impl TimerDroplet {
    pub fn new(
        is_enabled: bool,
        focus_minutes: i64,
        short_minutes: i64,
        long_minutes: i64,
    ) -> Self {
        let clamp = |m: i64| m.clamp(1, 1440);
        let durations = (
            clamp(focus_minutes),
            clamp(short_minutes),
            clamp(long_minutes),
        );
        let mut droplet = Self {
            phase: TimerPhase::Focus,
            remaining: 0.0,
            is_running: false,
            completed_focus_blocks: 0,
            end_date: None,
            durations,
            on_phase_complete: None,
            on_tick: None,
            is_enabled,
        };
        droplet.remaining = droplet.duration_for(droplet.phase);
        droplet
    }

    fn duration_for(&self, phase: TimerPhase) -> f64 {
        timer_duration(phase, self.durations.0, self.durations.1, self.durations.2)
    }

    pub fn countdown_text(&self) -> String {
        timer_format(self.remaining)
    }

    fn emit_tick(&mut self) {
        let text = self.countdown_text();
        if let Some(hook) = self.on_tick.as_mut() {
            hook(text);
        }
    }

    /// `settingsChanged` — disabled pauses; idle services refresh their
    /// remaining time from the (possibly new) pref durations.
    pub fn settings_changed(&mut self, is_enabled: bool) {
        self.is_enabled = is_enabled;
        if !is_enabled {
            self.pause(0.0);
            return;
        }
        if !self.is_running {
            self.remaining = self.duration_for(self.phase);
            self.emit_tick();
        }
    }

    /// Update the three minute prefs (1–1440 clamps applied).
    pub fn set_durations(&mut self, focus: i64, short: i64, long: i64) {
        let clamp = |m: i64| m.clamp(1, 1440);
        self.durations = (clamp(focus), clamp(short), clamp(long));
    }

    pub fn toggle(&mut self, now: f64) {
        if self.is_running {
            self.pause(now)
        } else {
            self.resume(now)
        }
    }

    /// `resume` — re-anchors `endDate = now + remaining`.
    pub fn resume(&mut self, now: f64) {
        if !self.is_enabled || self.is_running {
            return;
        }
        if self.remaining <= 0.0 {
            self.remaining = self.duration_for(self.phase);
        }
        self.end_date = Some(now + self.remaining);
        self.is_running = true;
        self.emit_tick();
    }

    /// `pause` — freezes `remaining = clamp(endDate - now)`.
    pub fn pause(&mut self, now: f64) {
        if !self.is_running {
            return;
        }
        if let Some(end) = self.end_date {
            self.remaining = timer_clamp(end - now);
        }
        self.end_date = None;
        self.is_running = false;
        self.emit_tick();
    }

    /// `reset` — focus, zero blocks, fresh remaining.
    pub fn reset(&mut self, now: f64) {
        self.pause(now);
        self.phase = TimerPhase::Focus;
        self.completed_focus_blocks = 0;
        self.remaining = self.duration_for(TimerPhase::Focus);
        self.emit_tick();
    }

    /// `selectPhase(_:)` from the chips.
    pub fn select_phase(&mut self, phase: TimerPhase, now: f64) -> TimerPhase {
        self.pause(now);
        self.phase = phase;
        self.remaining = self.duration_for(phase);
        self.emit_tick();
        phase
    }

    /// `advance` — jump to the next phase; fires `onPhaseComplete` with the
    /// *finished* phase.
    pub fn advance(&mut self, now: f64) -> TimerPhase {
        let finished = self.phase;
        if finished == TimerPhase::Focus {
            self.completed_focus_blocks += 1;
        }
        self.phase = timer_next_phase(finished, self.completed_focus_blocks, 4);
        self.remaining = self.duration_for(self.phase);
        self.end_date = self.is_running.then_some(now + self.remaining);
        if let Some(hook) = self.on_phase_complete.as_mut() {
            hook(finished);
        }
        self.emit_tick();
        self.phase
    }

    /// `tick` — a 0.25s beat in the shell; clamps, and auto-advances at zero.
    pub fn tick(&mut self, now: f64) {
        if !self.is_running {
            return;
        }
        let Some(end) = self.end_date else { return };
        self.remaining = timer_clamp(end - now);
        self.emit_tick();
        if self.remaining > 0.0 {
            return;
        }
        self.is_running = false;
        self.end_date = None;
        self.advance(now);
    }
}

// MARK: - BreatherDroplet

pub const BREATHER_DEFAULT_INTERVAL: i64 = 30;
pub const BREATHER_MIN_INTERVAL: i64 = 1;
pub const BREATHER_MAX_INTERVAL: i64 = 240;

/// `BreatherSchedule.clampedInterval`.
pub fn breather_clamped_interval(minutes: i64) -> i64 {
    minutes.clamp(BREATHER_MIN_INTERVAL, BREATHER_MAX_INTERVAL)
}

/// `BreatherSchedule.next` — a Focus pauses reminders entirely.
pub fn breather_next(now: f64, interval_minutes: i64, focus_active: bool) -> Option<f64> {
    if focus_active {
        return None;
    }
    Some(now + breather_clamped_interval(interval_minutes) as f64 * 60.0)
}

/// `BreatherSchedule.statusText`.
pub fn breather_status_text(
    interval_minutes: i64,
    focus_active: bool,
    next_date: Option<f64>,
    now: f64,
) -> String {
    if focus_active {
        return "Paused while a Focus is on.".to_string();
    }
    let Some(next) = next_date else {
        return "Breather is off.".to_string();
    };
    let minutes = ((next - now) / 60.0).ceil().max(0.0) as i64;
    if minutes <= 0 {
        return "Time for a break.".to_string();
    }
    format!(
        "Next break in {minutes} min · every {} min.",
        breather_clamped_interval(interval_minutes)
    )
}

// MARK: - EmojiPickerDroplet

use crate::emoji_data::{EMOJI_ALL, TONED_EMOJI};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct EmojiEntry {
    pub emoji: &'static str,
    pub name: &'static str,
    pub keywords: &'static str,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum SkinTone {
    Light,
    MediumLight,
    Medium,
    MediumDark,
    Dark,
}

impl SkinTone {
    /// The Unicode Fitzpatrick modifier appended to a supported glyph.
    pub fn modifier(self) -> &'static str {
        match self {
            Self::Light => "\u{1F3FB}",
            Self::MediumLight => "\u{1F3FC}",
            Self::Medium => "\u{1F3FD}",
            Self::MediumDark => "\u{1F3FE}",
            Self::Dark => "\u{1F3FF}",
        }
    }
}

pub fn emoji_all() -> &'static [EmojiEntry] {
    EMOJI_ALL
}

pub fn emoji_supports_skin_tone(entry: &EmojiEntry) -> bool {
    TONED_EMOJI.contains(&entry.emoji)
}

/// `EmojiCatalog.applying(_:to:)` — unsupported glyphs come back unchanged.
pub fn emoji_applying(tone: SkinTone, entry: &EmojiEntry) -> String {
    if emoji_supports_skin_tone(entry) {
        format!("{}{}", entry.emoji, tone.modifier())
    } else {
        entry.emoji.to_string()
    }
}

/// Folded-case word match over name, keywords and the glyph; every query
/// word must appear. Empty query returns the whole catalog.
pub fn emoji_search<'a>(query: &str, entries: &'a [EmojiEntry]) -> Vec<&'a EmojiEntry> {
    let words: Vec<String> = query
        .split([' ', '\n'])
        .filter(|w| !w.is_empty())
        .map(|w| w.to_lowercase())
        .collect();
    if words.is_empty() {
        return entries.iter().collect();
    }
    entries
        .iter()
        .filter(|entry| {
            let haystack =
                format!("{} {} {}", entry.name, entry.keywords, entry.emoji).to_lowercase();
            words.iter().all(|w| haystack.contains(w.as_str()))
        })
        .collect()
}
