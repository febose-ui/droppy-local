//! `ShareModel` + `LocalZipArchiver` + `OutputDeviceSupport` — the Share
//! sheet's limits, validation and destination picking, plus the archive
//! argument/failure contracts. Process runs and NSSharingServicePicker
//! stay shell seams.

/// `ShareSettingsKey.outputFolder` — optional absolute folder for
/// generated archives; empty/unset means "beside the first item".
pub const OUTPUT_FOLDER_KEY: &str = "settings.share.outputFolder";

/// `ShareSettings.read(from:)` — a non-empty stored path becomes the
/// output folder.
pub fn read_output_folder(get: impl Fn(&str) -> Option<String>) -> Option<String> {
    get(OUTPUT_FOLDER_KEY).filter(|p| !p.is_empty())
}

/// `ShareLimits`.
pub const MAX_ITEMS: usize = 20;
pub const MAX_TOTAL_BYTES: i64 = 2 * 1024 * 1024 * 1024;

/// `withinItemCount` — 1…20.
pub fn within_item_count(count: usize) -> bool {
    (1..=MAX_ITEMS).contains(&count)
}

/// `withinTotalSize` — 0…2 GB.
pub fn within_total_size(bytes: i64) -> bool {
    (0..=MAX_TOTAL_BYTES).contains(&bytes)
}

/// `ShareDestination.uniqueDestination` — "Base.ext", then "Base 2.ext"…;
/// a blank base is "Droppy Share". Never overwrites.
pub fn unique_destination(
    base_name: &str,
    ext: &str,
    folder: &str,
    file_exists: impl Fn(&str) -> bool,
) -> String {
    let base = if base_name.trim().is_empty() {
        "Droppy Share"
    } else {
        base_name
    };
    let join = |name: &str| format!("{folder}/{name}.{ext}");
    let mut candidate = join(base);
    let mut number = 2;
    while file_exists(&candidate) {
        candidate = join(&format!("{base} {number}"));
        number += 1;
    }
    candidate
}

/// `ShareSize.totalBytes` — nil/negative sizes count as zero but flag
/// `has_unknown`, so the sheet never claims a precise total it lacks.
pub fn total_bytes(sizes: impl Iterator<Item = Option<i64>>) -> (i64, bool) {
    let mut bytes = 0i64;
    let mut unknown = false;
    for size in sizes {
        match size {
            Some(s) if s >= 0 => bytes += s,
            _ => unknown = true,
        }
    }
    (bytes, unknown)
}

/// `ShareSize.formatted` — the platform byte count plus "+" when any
/// size was unknown. `format` is the `ByteCountFormatter` seam.
pub fn share_size_formatted(
    bytes: i64,
    has_unknown: bool,
    format: impl Fn(i64) -> String,
) -> String {
    let base = format(bytes);
    if has_unknown {
        format!("{base}+")
    } else {
        base
    }
}

/// `ShareRejection`.
#[derive(Clone, Debug, PartialEq)]
pub enum ShareRejection {
    Missing(String),
    Remote(String),
    Unreadable(String),
    TooManyItems(usize),
    TooLarge(i64),
    EmptySelection,
}

impl ShareRejection {
    /// `description` — `format_bytes` is the ByteCountFormatter seam for
    /// the two size strings inside `tooLarge`.
    pub fn description(&self, format_bytes: impl Fn(i64) -> String) -> String {
        match self {
            Self::Missing(name) => format!("{name} is missing."),
            Self::Remote(name) => format!("{name} is not on this Mac."),
            Self::Unreadable(name) => format!("{name} can\u{2019}t be read."),
            Self::TooManyItems(count) => {
                format!("Pick at most {MAX_ITEMS} items (got {count}).")
            }
            Self::TooLarge(bytes) => format!(
                "That\u{2019}s {} — the limit is {}.",
                format_bytes(*bytes),
                format_bytes(MAX_TOTAL_BYTES)
            ),
            Self::EmptySelection => "Nothing selected.".to_string(),
        }
    }
}

/// One input to `ShareValidation.validate` — the URL questions reduced
/// to fields so tests describe remote/missing/unreadable files without
/// real URLs.
#[derive(Clone, Debug)]
pub struct ShareInput {
    /// `url.isFileURL && (url.host ?? "").isEmpty`
    pub is_local_file: bool,
    /// `url.lastPathComponent`
    pub name: String,
    pub exists: bool,
    pub readable: bool,
    /// The measurer's answer: Some(size) or None (unknown).
    pub size: Option<i64>,
}

/// `ShareValidationResult`.
#[derive(Clone, Debug, PartialEq)]
pub struct ShareValidation {
    pub accepted: Vec<String>,
    pub rejections: Vec<ShareRejection>,
    pub total_bytes: i64,
    pub size_is_unknown: bool,
}

impl ShareValidation {
    /// `isValid` — at least one file and no rejections.
    pub fn is_valid(&self) -> bool {
        !self.accepted.is_empty() && self.rejections.is_empty()
    }
}

/// `ShareValidation.validate(_:probe:)` — remote/missing/unreadable
/// reject in order; then the two aggregate limits. Accepted entries keep
/// input order.
pub fn validate(inputs: &[ShareInput]) -> ShareValidation {
    if inputs.is_empty() {
        return ShareValidation {
            accepted: Vec::new(),
            rejections: vec![ShareRejection::EmptySelection],
            total_bytes: 0,
            size_is_unknown: false,
        };
    }
    let mut accepted_names = Vec::new();
    let mut accepted_sizes = Vec::new();
    let mut rejections = Vec::new();
    for input in inputs {
        if !input.is_local_file {
            rejections.push(ShareRejection::Remote(input.name.clone()));
            continue;
        }
        if !input.exists {
            rejections.push(ShareRejection::Missing(input.name.clone()));
            continue;
        }
        if !input.readable {
            rejections.push(ShareRejection::Unreadable(input.name.clone()));
            continue;
        }
        accepted_names.push(input.name.clone());
        accepted_sizes.push(input.size);
    }

    let (total, unknown) = total_bytes(accepted_sizes.into_iter());
    if !within_item_count(accepted_names.len()) {
        rejections.push(ShareRejection::TooManyItems(accepted_names.len()));
    }
    if !within_total_size(total) {
        rejections.push(ShareRejection::TooLarge(total));
    }
    ShareValidation {
        accepted: accepted_names,
        rejections,
        total_bytes: total,
        size_is_unknown: unknown,
    }
}

/// `HostedShare` — the honest hosted row; no placeholder URL is ever
/// produced.
pub const HOSTED_LABEL: &str = "Hosted link — Coming later";
pub const HOSTED_REASON: &str =
    "Coming later — hosted sharing needs an account and a server, which this local build does not create";

/// `LocalZipArchiver.Failure`.
#[derive(Clone, Debug, PartialEq)]
pub enum ZipFailure {
    EmptySelection,
    CommandFailed(String),
}

impl ZipFailure {
    /// `errorDescription` — empty detail falls back to the generic line.
    pub fn description(&self) -> String {
        match self {
            Self::EmptySelection => "Nothing to zip.".to_string(),
            Self::CommandFailed(detail) => {
                if detail.is_empty() {
                    "Couldn\u{2019}t make the zip.".to_string()
                } else {
                    detail.clone()
                }
            }
        }
    }
}

/// `LocalZipArchiver`'s process contract — `/usr/bin/zip -q -y -r <dest>
/// <paths...>`. (Deliberately a different flag order from
/// `ArchiveService.zipArguments`, matching each source verbatim.)
pub fn local_zip_args(destination: &str, paths: &[String]) -> Vec<String> {
    let mut args = vec![
        "-q".to_string(),
        "-y".to_string(),
        "-r".to_string(),
        destination.to_string(),
    ];
    args.extend(paths.iter().cloned());
    args
}

// MARK: - ShareLinks

/// `ShareProgress` — the honest stage line; nothing claims a link or a
/// finished upload.
#[derive(Clone, Debug, PartialEq)]
pub enum ShareProgress {
    Validating,
    Zipping,
    Copying,
    Finished(String),
    Failed(String),
}

/// `ShareResult`.
#[derive(Clone, Debug, PartialEq)]
pub enum ShareResult {
    Success(String),
    Failure(String),
}

impl ShareResult {
    /// `archive`.
    pub fn archive(&self) -> Option<&str> {
        match self {
            Self::Success(url) => Some(url),
            _ => None,
        }
    }
}

/// `zipAndCopy`'s folder pick — the configured output folder, else the
/// first accepted item's own folder, else the temp dir.
pub fn zip_folder(settings_output: Option<&str>, first_accepted: Option<&str>) -> String {
    if let Some(folder) = settings_output {
        return folder.to_string();
    }
    if let Some(first) = first_accepted {
        let trimmed = first.trim_end_matches('/');
        if let Some(index) = trimmed.rfind('/') {
            return if index == 0 {
                "/".to_string()
            } else {
                trimmed[..index].to_string()
            };
        }
    }
    "/tmp".to_string()
}

/// `zipAndCopy`'s base name — the first item's stem, else the fallback.
pub fn zip_base_name(first_accepted: Option<&str>) -> String {
    first_accepted
        .and_then(|path| {
            std::path::Path::new(path)
                .file_stem()
                .map(|s| s.to_string_lossy().into_owned())
        })
        .unwrap_or_else(|| "Droppy Share".to_string())
}

/// `zipAndCopy`'s failure wrap.
pub fn zip_failure_message(detail: &str) -> String {
    format!("Couldn\u{2019}t make the zip: {detail}")
}

// MARK: - NearbyShare

/// `NearbyShare` — the honest AirDrop half: an empty selection never
/// produces a service. `can_perform` is the NSSharingService seam.
pub fn nearby_share_available(urls_empty: bool, can_perform: bool) -> bool {
    !urls_empty && can_perform
}

/// `OutputDeviceSupport` — one output device.
#[derive(Clone, Debug, PartialEq)]
pub struct OutputDevice {
    pub id: u32,
    pub name: String,
}

/// `filtered(_:currentID:)` — blank names and duplicate ids out; the
/// current device leads, the rest keep system order.
pub fn filtered_devices(devices: &[OutputDevice], current_id: Option<u32>) -> Vec<OutputDevice> {
    let mut seen = std::collections::HashSet::new();
    let cleaned: Vec<OutputDevice> = devices
        .iter()
        .filter(|d| !d.name.trim().is_empty() && seen.insert(d.id))
        .cloned()
        .collect();
    let Some(current_id) = current_id else {
        return cleaned;
    };
    let Some(index) = cleaned.iter().position(|d| d.id == current_id) else {
        return cleaned;
    };
    let mut out = vec![cleaned[index].clone()];
    out.extend(cleaned.into_iter().filter(|d| d.id != current_id));
    out
}

/// `displayName(_:)` — trimmed.
pub fn device_display_name(device: &OutputDevice) -> String {
    device.name.trim().to_string()
}
