//! `MainRunLoopMonitor` + `MainThreadWatchdog` (Responsiveness.swift) +
//! the opt-in hang instrumentation — the stall-detection decision logic.
//! Run-loop observers, timers, Mach calls and the log files stay seams;
//! the state machines, formats and frame walk are 1:1 with the Swift.

/// `CFRunLoopActivity` — only the two the monitor subscribes to.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RunLoopActivity {
    AfterWaiting,
    BeforeWaiting,
}

/// `observed(_:)` — afterWaiting opens a busy turn, beforeWaiting closes
/// it and reports the elapsed time only at or over the threshold.
pub struct RunLoopStallMeter {
    pub threshold: f64,
    began: Option<f64>,
}

impl RunLoopStallMeter {
    pub fn new(threshold: f64) -> Self {
        Self {
            threshold,
            began: None,
        }
    }

    /// Returns the stalled duration when a closed turn crossed the
    /// threshold — the `onStall` argument in Swift.
    pub fn observed(&mut self, activity: RunLoopActivity, now: f64) -> Option<f64> {
        if activity == RunLoopActivity::AfterWaiting {
            self.began = Some(now);
            return None;
        }
        let began = self.began.take()?;
        let elapsed = now - began;
        (elapsed >= self.threshold).then_some(elapsed)
    }
}

// MARK: - MainThreadWatchdog

/// `MainThreadWatchdog.tick` — the 1 s ping state machine. While a ping is
/// unanswered the tick does nothing once the "still blocked" line is out.
pub struct WatchdogProbe {
    pub threshold: f64,
    /// The stamp of the unanswered ping — `pendingSince`.
    pub pending_since: Option<f64>,
    /// Whether the "still blocked" line for this stall already went out.
    pub reported: bool,
}

/// What a tick wants the caller to do next.
#[derive(Clone, Debug, PartialEq)]
pub enum WatchdogTick {
    /// Nothing to do — a ping is in flight and under/already over threshold.
    Idle,
    /// Send a new ping; `pong` completes it.
    Ping,
    /// Write a "still blocked" line (once per stall).
    Report(String),
}

impl WatchdogProbe {
    pub fn new(threshold: f64) -> Self {
        Self {
            threshold,
            pending_since: None,
            reported: false,
        }
    }

    /// `tick()` — an unanswered ping only reports once; otherwise a fresh
    /// ping goes out and `reported` re-arms.
    pub fn tick(&mut self, now: f64) -> WatchdogTick {
        if let Some(since) = self.pending_since {
            let waited = now - since;
            if waited >= self.threshold && !self.reported {
                self.reported = true;
                return WatchdogTick::Report(format!(
                    "main thread stalled for at least {:.1}s (still blocked)",
                    waited
                ));
            }
            return WatchdogTick::Idle;
        }
        self.pending_since = Some(now);
        self.reported = false;
        WatchdogTick::Ping
    }

    /// The main queue answered at `answered` — the stall is the gap from
    /// `sent`. Always clears the pending ping, like the Swift closure.
    pub fn pong(&mut self, sent: f64, answered: f64) -> Option<String> {
        self.pending_since = None;
        let stall = answered - sent;
        (stall >= self.threshold)
            .then(|| format!("main thread stalled for {:.1}s", stall))
    }
}

/// `write(_:)` — one timestamped line: `"\(stamp) \(message)\n"`.
pub fn watchdog_log_line(stamp: &str, message: &str) -> String {
    format!("{stamp} {message}\n")
}

// MARK: - Hang instrumentation

/// `HangCapturePolicy.key` — only a stored Bool `true` enables sampling.
pub const HANG_STACKS_KEY: &str = "settings.diagnostics.hangStacks";
pub const HANG_LOG_FILE: &str = "hang-stacks.log";

/// `HangCapturePolicy.enabled` — missing/false/non-Bool all leave the
/// disabled path untouched.
pub fn hang_stacks_enabled(get: impl Fn(&str) -> Option<bool>) -> bool {
    get(HANG_STACKS_KEY).unwrap_or(false)
}

/// `HangStackRecorder` — dedupes sampled frames up to the cap, writes one
/// formatted entry per stall, then clears so samples never leak into the
/// next stall.
pub struct HangStackRecorder<S, W>
where
    S: FnMut() -> Vec<String>,
    W: FnMut(String),
{
    sample: S,
    write: W,
    pub max_frames: usize,
    frames: Vec<String>,
}

impl<S, W> HangStackRecorder<S, W>
where
    S: FnMut() -> Vec<String>,
    W: FnMut(String),
{
    pub fn new(sample: S, write: W, max_frames: usize) -> Self {
        Self {
            sample,
            write,
            max_frames,
            frames: Vec::new(),
        }
    }

    /// `reset()` — keeps capacity, like `removeAll(keepingCapacity:)`.
    pub fn reset(&mut self) {
        self.frames.clear();
    }

    /// `collectedFrames`
    pub fn collected(&self) -> &[String] {
        &self.frames
    }

    /// `capture()` — appends unseen frames only, capped at `maxFrames`.
    pub fn capture(&mut self) {
        if self.frames.len() >= self.max_frames {
            return;
        }
        for frame in (self.sample)() {
            if self.frames.len() >= self.max_frames {
                break;
            }
            if !self.frames.contains(&frame) {
                self.frames.push(frame);
            }
        }
    }

    /// `finish(duration:)` — one entry, then clear.
    pub fn finish(&mut self, duration: f64, stamp: &str) {
        (self.write)(hang_log_entry(stamp, duration, &self.frames));
        self.frames.clear();
    }
}

/// `HangStackRecorder.format(duration:frames:)` — the stamp is injected;
/// an empty sample reads `  <no frames sampled>`.
pub fn hang_log_entry(stamp: &str, duration: f64, frames: &[String]) -> String {
    let mut out = format!("{stamp} main thread stalled {duration:.3}s\n");
    if frames.is_empty() {
        out.push_str("  <no frames sampled>\n");
    } else {
        for frame in frames {
            out.push_str("  ");
            out.push_str(frame);
            out.push('\n');
        }
    }
    out
}

/// `HangInstrumentation.tick` — while a ping is unanswered, sample;
/// otherwise send one. The queue hops are the seam.
pub struct HangProbe {
    pub stall_threshold: f64,
    /// The stamp of the unanswered ping — `pendingSince`.
    pub pending_since: Option<f64>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum HangTick {
    /// Main queue still hasn't answered: capture a stack sample.
    Capture,
    /// Send a ping stamped `now`.
    Ping,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum HangOutcome {
    /// No ping was in flight.
    None,
    /// The round trip was fast — discard the samples.
    Reset,
    /// A real stall — write the entry with this duration.
    Finish(f64),
}

impl HangProbe {
    pub fn new(stall_threshold: f64) -> Self {
        Self {
            stall_threshold,
            pending_since: None,
        }
    }

    /// `tick()` — pending ⇒ capture; free ⇒ ping.
    pub fn tick(&mut self, now: f64) -> HangTick {
        if self.pending_since.is_some() {
            return HangTick::Capture;
        }
        self.pending_since = Some(now);
        HangTick::Ping
    }

    /// The queue hop back: `answered` minus the pending stamp decides
    /// finish-vs-reset; the pending ping always clears.
    pub fn pong(&mut self, answered: f64) -> HangOutcome {
        let Some(since) = self.pending_since.take() else {
            return HangOutcome::None;
        };
        let duration = answered - since;
        if duration >= self.stall_threshold {
            HangOutcome::Finish(duration)
        } else {
            HangOutcome::Reset
        }
    }

    /// `stop()` — pending pings are forgotten.
    pub fn stop(&mut self) {
        self.pending_since = None;
    }
}

// MARK: - Stack sampler

/// `Dl_info`, reduced to what `symbolize` reads — injectable so the format
/// is testable without a real `dladdr`.
pub struct SymbolInfo {
    pub image_path: Option<String>,
    pub image_base: u64,
    pub symbol_name: Option<String>,
    pub symbol_address: u64,
}

/// `lastPathComponent` — the slice after the last '/', or the whole path.
pub fn last_path_component(path: &str) -> &str {
    path.rsplit('/').next().unwrap_or(path)
}

/// `symbolize(_:)` — `"image name + offset"`, `"image + offset"`, or a bare
/// `"0x…"` when `dladdr` knows nothing.
pub fn format_symbol(address: u64, info: Option<&SymbolInfo>) -> String {
    let Some(info) = info else {
        return format!("0x{address:x}");
    };
    let image = info
        .image_path
        .as_deref()
        .map(last_path_component)
        .unwrap_or("?");
    if let Some(name) = &info.symbol_name {
        let offset = address.saturating_sub(info.symbol_address);
        return format!("{image} {name} + {offset}");
    }
    let offset = address.saturating_sub(info.image_base);
    format!("{image} + {offset}")
}

/// `sampleStack` — the PC plus a best-effort frame-pointer chain:
/// return address at `fp+8`, caller fp at `fp`, chain ends on a bogus
/// word, a non-increasing fp, a hop over 1 MiB, or the 24-frame cap.
/// `read_word`/`symbolize` are the `vm_read_overwrite`/`dladdr` seams.
pub fn walk_frame_chain(
    pc: u64,
    fp: u64,
    mut read_word: impl FnMut(u64) -> Option<u64>,
    mut symbolize: impl FnMut(u64) -> Option<String>,
) -> Vec<String> {
    if pc == 0 {
        return Vec::new();
    }
    let mut frames = Vec::new();
    if let Some(first) = symbolize(pc) {
        frames.push(first);
    }
    let mut fp = fp;
    let mut depth = 0;
    while fp != 0 && depth < 24 && frames.len() < 24 {
        depth += 1;
        let Some(return_address) = read_word(fp + 8) else {
            break;
        };
        if return_address == 0 {
            break;
        }
        let Some(line) = symbolize(return_address) else {
            break;
        };
        frames.push(line);
        let Some(caller) = read_word(fp) else {
            break;
        };
        if caller <= fp || caller - fp > (1 << 20) {
            break;
        }
        fp = caller;
    }
    frames
}

/// `symbolize(_:)` against the real `dladdr` — same formatting as
/// `format_symbol`, reading `Dl_info` itself.
#[cfg(unix)]
pub fn symbolize_address(address: u64) -> Option<String> {
    // `UnsafeRawPointer(bitPattern: 0)` is nil — the Swift returns nil here.
    if address == 0 {
        return None;
    }
    unsafe {
        let mut info: libc::Dl_info = std::mem::zeroed();
        if libc::dladdr(address as *const libc::c_void, &mut info) == 0 {
            return Some(format!("0x{address:x}"));
        }
        let image_path = if info.dli_fname.is_null() {
            None
        } else {
            Some(
                std::ffi::CStr::from_ptr(info.dli_fname)
                    .to_string_lossy()
                    .into_owned(),
            )
        };
        let symbol_name = if info.dli_sname.is_null() {
            None
        } else {
            Some(
                std::ffi::CStr::from_ptr(info.dli_sname)
                    .to_string_lossy()
                    .into_owned(),
            )
        };
        Some(format_symbol(
            address,
            Some(&SymbolInfo {
                image_path,
                image_base: info.dli_fbase as u64,
                symbol_name,
                symbol_address: info.dli_saddr as u64,
            }),
        ))
    }
}

/// `HangInstrumentation.append` — folder first, then append; if the file
/// can't be opened for append the line is written as a fresh file, like
/// `Data.write(to:)` under `try?`.
pub fn append_log_line(path: &std::path::Path, line: &str) -> std::io::Result<()> {
    if let Some(folder) = path.parent() {
        let _ = std::fs::create_dir_all(folder);
    }
    let appended = std::fs::OpenOptions::new()
        .append(true)
        .open(path)
        .and_then(|mut f| {
            use std::io::Write as _;
            f.write_all(line.as_bytes())
        });
    match appended {
        Ok(()) => Ok(()),
        Err(_) => std::fs::write(path, line.as_bytes()),
    }
}
