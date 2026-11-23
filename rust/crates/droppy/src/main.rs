//! `droppy agents --json` — run the ported engine against the real home and
//! print the same session list the Swift Agents page builds. Proof the port
//! sees what the app sees.

use droppy_core::{sessions, Tool};
use std::collections::HashSet;
use std::path::PathBuf;
use std::time::{SystemTime, UNIX_EPOCH};

fn main() {
    let home = PathBuf::from(std::env::var("HOME").expect("HOME unset"));
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_secs_f64();
    let args: Vec<String> = std::env::args().collect();
    match args.get(1).map(String::as_str) {
        Some("agents") => {
            let hidden = hidden_folders();
            let tools: HashSet<Tool> = Tool::ALL.into_iter().collect();
            let list = sessions(&home, &tools, now, &hidden);
            println!("{}", serde_json::to_string_pretty(&list).unwrap());
        }
        _ => eprintln!("usage: droppy agents --json"),
    }
}

/// `LapPrivacy.hiddenFolders` lives in the app's defaults domain; read it once
/// through `defaults`, the way the app does every poll.
fn hidden_folders() -> Vec<String> {
    let out = std::process::Command::new("defaults")
        .args(["read", "local.febose.droppy", "privacy.hiddenFolders.v1"])
        .output()
        .ok();
    out.and_then(|o| String::from_utf8(o.stdout).ok())
        .map(|s| {
            s.lines()
                .map(|l| l.trim().trim_matches('"').to_string())
                .filter(|l| !l.is_empty() && *l != "(" && *l != ")")
                .collect()
        })
        .unwrap_or_default()
}
