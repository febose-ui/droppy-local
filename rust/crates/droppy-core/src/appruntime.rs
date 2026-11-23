//! `AppRuntime` — the isolated-review configuration: root validation,
//! the preference domain, and the pasteboard names. `prepareReview`'s
//! registered defaults are data, kept here for the shell to seed.

/// `IsolatedReviewConfiguration`'s folder prefix.
pub const ROOT_PREFIX: &str = "DroppyReview-";

/// Names a seeded root may already contain — anything else means the
/// directory isn't one of ours.
pub const ALLOWED_SEED_FILES: [&str; 2] = ["app.log", "idle-sample"];

/// `IsolatedReviewConfiguration.init` — the directory must be
/// `tmp/DroppyReview-<uuid>`, a real folder, not a symlink, and only
/// hold the allowed seed files. `standardize` resolves symlinks the way
/// `standardizedFileURL.resolvingSymlinksInPath` does.
pub struct IsolatedReview {
    pub root: String,
    pub id: String,
}

impl IsolatedReview {
    /// Pure shape check + uuid parse. Callers supply the resolved,
    /// standardized path strings and the directory listing.
    pub fn validate(
        root: &str,
        temporary: &str,
        contents: &[String],
        is_directory: bool,
        is_symlink: bool,
    ) -> Option<Self> {
        let last = root.rsplit('/').next().unwrap_or(root);
        let id = last.strip_prefix(ROOT_PREFIX)?;
        if !is_uuid(id) {
            return None;
        }
        let parent = root.rsplit_once('/').map(|(p, _)| p).unwrap_or("");
        if parent != temporary {
            return None;
        }
        if !is_directory || is_symlink {
            return None;
        }
        if !contents
            .iter()
            .all(|n| ALLOWED_SEED_FILES.contains(&n.as_str()))
        {
            return None;
        }
        Some(IsolatedReview {
            root: root.to_string(),
            id: id.to_string(),
        })
    }

    /// `preferencesDomain` — the review suite name is the Preferences
    /// path inside the root.
    pub fn preferences_domain(&self) -> String {
        format!("{}/Preferences", self.root)
    }

    /// `clipboardName`.
    pub fn clipboard_name(&self) -> String {
        format!("DroppyReview-{}-clipboard", self.id)
    }

    /// `dragName`.
    pub fn drag_name(&self) -> String {
        format!("DroppyReview-{}-drag", self.id)
    }
}

fn is_uuid(text: &str) -> bool {
    let hex = |c: char| c.is_ascii_hexdigit();
    // UUID(uuidString:) accepts the 32-char unhyphenated form too.
    if !text.contains('-') {
        return text.chars().count() == 32 && text.chars().all(hex);
    }
    let parts: Vec<&str> = text.split('-').collect();
    parts.len() == 5
        && parts[0].chars().count() == 8
        && parts[1].chars().count() == 4
        && parts[2].chars().count() == 4
        && parts[3].chars().count() == 4
        && parts[4].chars().count() == 12
        && parts.iter().all(|p| p.chars().all(hex))
}

/// `prepareReview`'s registered defaults — values the review never
/// prompts, plays or syncs for.
pub fn review_defaults() -> Vec<(&'static str, bool)> {
    vec![
        ("didShowIntro", true),
        ("soundEnabled", false),
        ("settings.general.haptics", false),
        ("settings.clipboard.icloudSync", false),
        ("settings.droplet.lyrics", false),
        ("settings.general.trackedFolders", false),
    ]
}
