//! `MediaScriptRunner` — the AppleScript error envelope and its decode.
//! The `osascript` subprocess is included too: same executable, same
//! wrapped script, same 8 s timeout; only the queue hops stay seams.

use std::io::Read;

/// The numeric error envelope — a localized stderr string is never parsed.
pub const ERROR_PREFIX: &str = "__DROPPY_SCRIPT_ERROR__";
/// `run`'s hard kill — `asyncAfter(deadline: .now() + 8)`.
pub const RUN_TIMEOUT_SECONDS: u64 = 8;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MediaScriptFailure {
    /// -1743 / -1744 — the Automation consent is denied.
    AutomationDenied,
    /// Anything else — the player is unreachable.
    Unavailable,
}

impl MediaScriptFailure {
    /// `message` — verbatim from the Swift switch.
    pub fn message(self) -> &'static str {
        match self {
            MediaScriptFailure::AutomationDenied => "Music or Spotify access is denied. Allow access in System Settings → Privacy & Security → Automation, then try again.",
            MediaScriptFailure::Unavailable => "Couldn’t contact the player. Make sure Music or Spotify is open, then try again.",
        }
    }
}

/// `wrapped(_:)` — the caller's script inside `try/on error`, returning
/// the numeric envelope instead of failing.
pub fn wrapped(script: &str) -> String {
    format!(
        "try\n{script}\non error errorText number errorNumber\nreturn \"{ERROR_PREFIX}\" & errorNumber\nend try"
    )
}

/// `decode(_:status:)` — nonzero status means the player never answered;
/// an envelope number maps -1743/-1744 to `automationDenied`, everything
/// else to `unavailable`. Bare output (including none) succeeds.
pub fn decode(output: Option<&str>, status: i32) -> Result<Option<String>, MediaScriptFailure> {
    if status != 0 {
        return Err(MediaScriptFailure::Unavailable);
    }
    if let Some(output) = output {
        if let Some(rest) = output.strip_prefix(ERROR_PREFIX) {
            if let Ok(number) = rest.parse::<i32>() {
                return Err(if number == -1743 || number == -1744 {
                    MediaScriptFailure::AutomationDenied
                } else {
                    MediaScriptFailure::Unavailable
                });
            }
        }
    }
    Ok(output.map(str::to_string))
}

/// `run(_:)` — `/usr/bin/osascript -e <wrapped>`, stdout captured, stderr
/// to /dev/null, killed at 8 s. Synchronous; the utility-queue hop and the
/// main-queue completion are the caller's seams.
pub fn run(script: &str) -> Result<Option<String>, MediaScriptFailure> {
    run_with_timeout(script, RUN_TIMEOUT_SECONDS)
}

pub fn run_with_timeout(
    script: &str,
    timeout_seconds: u64,
) -> Result<Option<String>, MediaScriptFailure> {
    use std::io::ErrorKind;
    use std::process::{Command, Stdio};
    let mut child = Command::new("/usr/bin/osascript")
        .args(["-e", &wrapped(script)])
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|_| MediaScriptFailure::Unavailable)?;
    let mut stdout = child.stdout.take();
    // Read on a side thread so a large reply can't block the wait, like
    // the original's readDataToEndOfFile before waitUntilExit.
    let reader = std::thread::spawn(move || {
        let mut data = Vec::new();
        if let Some(mut out) = stdout.take() {
            let _ = out.read_to_end(&mut data);
        }
        data
    });
    let deadline = std::time::Instant::now() + std::time::Duration::from_secs(timeout_seconds);
    let status = loop {
        match child.try_wait() {
            Ok(Some(status)) => break Some(status),
            Ok(None) => {
                if std::time::Instant::now() >= deadline {
                    let _ = child.kill();
                    let _ = child.wait();
                    break None;
                }
                std::thread::sleep(std::time::Duration::from_millis(10));
            }
            Err(e) if e.kind() == ErrorKind::Interrupted => continue,
            Err(_) => break None,
        }
    };
    let data = reader.join().unwrap_or_default();
    let Some(status) = status else {
        return Err(MediaScriptFailure::Unavailable);
    };
    let output = String::from_utf8(data)
        .ok()
        .map(|s| s.trim().to_string());
    decode(output.as_deref(), status.code().unwrap_or(-1))
}
