//! `TransformKind` + `TransformRunner` + the pure helpers of every
//! transform — kinds table, applicability, argument builders, geometry,
//! bitrate math, page-range parsing and metadata key tables. Process
//! runs, AVFoundation/PDFKit/ImageIO and Vision stay shell seams.

/// `TransformError` — the messages are L10n keys; `commandFailed`/`notAvailable`
/// carry their detail.
#[derive(Clone, Debug, PartialEq)]
pub enum TransformError {
    UnsupportedFormat,
    Unreadable,
    ExportFailed,
    InvalidRange,
    CommandFailed(String),
    NotAvailable(String),
}

impl TransformError {
    /// `errorDescription`'s L10n key (or the carried reason).
    pub fn message_key(&self) -> &str {
        match self {
            Self::UnsupportedFormat => "That file type isn\u{2019}t supported for this transform.",
            Self::Unreadable => "The file couldn\u{2019}t be read.",
            Self::ExportFailed => "The transform couldn\u{2019}t be completed.",
            Self::InvalidRange => "That page range isn\u{2019}t valid.",
            Self::CommandFailed(_) => "The tool failed: %@",
            Self::NotAvailable(reason) => reason.as_str(),
        }
    }
}

/// `TransformKind` — raw values are stable so a saved tile keeps pointing
/// at the same transform.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TransformKind {
    Zip,
    Unzip,
    TarArchive,
    Untar,
    Extract7zRar,
    CompressImage,
    CompressVideo,
    ResizeImage,
    RotateImage,
    TrimVideo,
    MakeGif,
    CombinePdf,
    SplitPdf,
    CompressPdf,
    StripMetadata,
    RemoveBackground,
}

impl TransformKind {
    /// `CaseIterable` order.
    pub const ALL: [Self; 16] = [
        Self::Zip,
        Self::Unzip,
        Self::TarArchive,
        Self::Untar,
        Self::Extract7zRar,
        Self::CompressImage,
        Self::CompressVideo,
        Self::ResizeImage,
        Self::RotateImage,
        Self::TrimVideo,
        Self::MakeGif,
        Self::CombinePdf,
        Self::SplitPdf,
        Self::CompressPdf,
        Self::StripMetadata,
        Self::RemoveBackground,
    ];

    /// `rawValue`.
    pub fn raw_value(&self) -> &'static str {
        match self {
            Self::Zip => "zip",
            Self::Unzip => "unzip",
            Self::TarArchive => "tarArchive",
            Self::Untar => "untar",
            Self::Extract7zRar => "extract7zRAR",
            Self::CompressImage => "compressImage",
            Self::CompressVideo => "compressVideo",
            Self::ResizeImage => "resizeImage",
            Self::RotateImage => "rotateImage",
            Self::TrimVideo => "trimVideo",
            Self::MakeGif => "makeGIF",
            Self::CombinePdf => "combinePDF",
            Self::SplitPdf => "splitPDF",
            Self::CompressPdf => "compressPDF",
            Self::StripMetadata => "stripMetadata",
            Self::RemoveBackground => "removeBackground",
        }
    }

    /// `title`'s L10n key.
    pub fn title(&self) -> &'static str {
        match self {
            Self::Zip => "Zip",
            Self::Unzip => "Unzip",
            Self::TarArchive => "Make tar",
            Self::Untar => "Unpack tar",
            Self::Extract7zRar => "Extract 7z / RAR",
            Self::CompressImage => "Shrink image",
            Self::CompressVideo => "Shrink video",
            Self::ResizeImage => "Resize image",
            Self::RotateImage => "Rotate image",
            Self::TrimVideo => "Trim video",
            Self::MakeGif => "Make GIF",
            Self::CombinePdf => "Merge PDFs",
            Self::SplitPdf => "Split PDF",
            Self::CompressPdf => "Shrink PDF",
            Self::StripMetadata => "Remove metadata",
            Self::RemoveBackground => "Remove background",
        }
    }

    /// `symbol`.
    pub fn symbol(&self) -> &'static str {
        match self {
            Self::Zip => "doc.zipper",
            Self::Unzip => "square.on.square",
            Self::TarArchive | Self::Untar => "archivebox",
            Self::Extract7zRar => "archivebox.extract",
            Self::CompressImage | Self::CompressVideo => "arrow.down.right.and.arrow.up.left",
            Self::ResizeImage => "aspectratio",
            Self::RotateImage => "rotate.right",
            Self::TrimVideo => "scissors",
            Self::MakeGif => "photo.stack",
            Self::CombinePdf => "rectangle.on.rectangle",
            Self::SplitPdf => "square.split.2x1",
            Self::CompressPdf => "doc.badge.gearshape",
            Self::StripMetadata => "hand.raised.slash",
            Self::RemoveBackground => "wand.and.stars",
        }
    }

    /// `section` — the grid section as a catalog key.
    pub fn section(&self) -> &'static str {
        match self {
            Self::Zip | Self::Unzip | Self::TarArchive | Self::Untar | Self::Extract7zRar => {
                "Archive"
            }
            Self::CompressImage
            | Self::ResizeImage
            | Self::RotateImage
            | Self::MakeGif
            | Self::RemoveBackground => "Image",
            Self::CompressVideo | Self::TrimVideo => "Video",
            Self::CombinePdf | Self::SplitPdf | Self::CompressPdf => "PDF",
            Self::StripMetadata => "Clean up",
        }
    }

    /// `detail`'s L10n key.
    pub fn detail(&self) -> &'static str {
        match self {
            Self::Zip => "Bundle the files into one zip.",
            Self::Unzip => "Unpack a zip into a new folder.",
            Self::TarArchive => "Bundle the files into a tar.",
            Self::Untar => "Unpack a tar into a new folder.",
            Self::Extract7zRar => "Unpack 7z or RAR archives.",
            Self::CompressImage => "Lower JPEG quality until it fits a size.",
            Self::CompressVideo => "Re-export a video at a lower bitrate.",
            Self::ResizeImage => "Fit, fill or set exact pixel size.",
            Self::RotateImage => "Turn an image 90, 180 or 270 degrees.",
            Self::TrimVideo => "Keep only a chosen slice of a video.",
            Self::MakeGif => "Build an animated GIF from stills.",
            Self::CombinePdf => "Join several PDFs into one.",
            Self::SplitPdf => "Pull page ranges into separate PDFs.",
            Self::CompressPdf => "Re-encode page images to save space.",
            Self::StripMetadata => "Drop EXIF, TIFF and document metadata.",
            Self::RemoveBackground => "Cut out the subject to a transparent PNG.",
        }
    }

    /// `unavailableReason` — only `extract7zRAR` can be dimmed, by the
    /// installed-tool check.
    pub fn unavailable_reason(&self, has_seven_zip: bool, has_rar: bool) -> Option<&'static str> {
        match self {
            Self::Extract7zRar => tool_reason(has_seven_zip, has_rar),
            _ => None,
        }
    }
}

/// `TransformProgress` — nil fraction is the indivisible "started" event.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct TransformProgress {
    pub fraction: Option<f64>,
}

impl TransformProgress {
    pub const STARTED: Self = Self { fraction: None };
    pub const FINISHED: Self = Self {
        fraction: Some(1.0),
    };

    /// `of(_:_:)` — `completed` of `total`; total ≤0 reports nil.
    pub fn of(completed: i64, total: i64) -> Self {
        Self {
            fraction: if total > 0 {
                Some((completed as f64 / total as f64).min(1.0))
            } else {
                None
            },
        }
    }
}

/// `TransformRunner.FileCategory`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FileCategory {
    Image,
    Video,
    Pdf,
    ArchiveZip,
    ArchiveTar,
    ArchiveOther,
    Other,
}

/// `TransformRunner.category(for:)` — extension wins for archives;
/// `conforms` is the `UTType(filenameExtension:)` seam answering
/// image/movie/pdf conformance.
pub fn file_category(ext: &str, conforms: impl Fn(&str) -> (bool, bool, bool)) -> FileCategory {
    let ext = ext.to_lowercase();
    match ext.as_str() {
        "zip" => return FileCategory::ArchiveZip,
        "tar" | "tgz" | "gz" => return FileCategory::ArchiveTar,
        "7z" | "rar" => return FileCategory::ArchiveOther,
        _ => {}
    }
    let (image, movie, pdf) = conforms(&ext);
    if image {
        return FileCategory::Image;
    }
    if movie {
        return FileCategory::Video;
    }
    if pdf {
        return FileCategory::Pdf;
    }
    FileCategory::Other
}

/// `TransformRunner.isApplicable(_:to:)` — which options make sense for a
/// drop. `categories` is each input's `file_category` result in order.
pub fn is_applicable(kind: TransformKind, categories: &[FileCategory]) -> bool {
    if categories.is_empty() {
        return false;
    }
    let only = |expected: FileCategory| categories.iter().all(|c| *c == expected);
    let n = categories.len();
    match kind {
        TransformKind::Zip | TransformKind::TarArchive => true,
        TransformKind::Unzip => n == 1 && only(FileCategory::ArchiveZip),
        TransformKind::Untar => n == 1 && only(FileCategory::ArchiveTar),
        TransformKind::Extract7zRar => n == 1 && only(FileCategory::ArchiveOther),
        TransformKind::CompressImage
        | TransformKind::ResizeImage
        | TransformKind::RotateImage
        | TransformKind::RemoveBackground => n == 1 && only(FileCategory::Image),
        TransformKind::MakeGif => n >= 2 && only(FileCategory::Image),
        TransformKind::CompressVideo | TransformKind::TrimVideo => {
            n == 1 && only(FileCategory::Video)
        }
        TransformKind::CombinePdf => n >= 2 && only(FileCategory::Pdf),
        TransformKind::SplitPdf | TransformKind::CompressPdf => n == 1 && only(FileCategory::Pdf),
        TransformKind::StripMetadata => {
            n == 1 && (only(FileCategory::Image) || only(FileCategory::Pdf))
        }
    }
}

/// `TransformRunner.Options` defaults.
#[derive(Clone, Debug, PartialEq)]
pub struct TransformOptions {
    pub target_bytes: i64,
    pub resize_mode: ResizeMode,
    pub resize_width: i32,
    pub resize_height: i32,
    pub rotation_degrees: i32,
    pub trim_start: f64,
    /// Effectively "to the end"; clamped to the real duration at run time.
    pub trim_end: f64,
    pub gif_frame_duration: f64,
    pub page_ranges: String,
}

impl Default for TransformOptions {
    fn default() -> Self {
        Self {
            target_bytes: 2_000_000,
            resize_mode: ResizeMode::Fit,
            resize_width: 1024,
            resize_height: 1024,
            rotation_degrees: 90,
            trim_start: 0.0,
            trim_end: 86_400.0,
            gif_frame_duration: 0.1,
            page_ranges: "1".to_string(),
        }
    }
}

// MARK: - ArchiveService

/// `ArchiveService` executable paths.
pub const ZIP_EXECUTABLE: &str = "/usr/bin/zip";
pub const UNZIP_EXECUTABLE: &str = "/usr/bin/unzip";
pub const TAR_EXECUTABLE: &str = "/usr/bin/tar";

/// `comingLaterLabel` — the dim reason for missing optional tools.
pub fn coming_later_label() -> &'static str {
    "Coming later — install a 7z/RAR tool"
}

/// `ArchiveService.findExecutable`'s directory order: the standard tool
/// locations, then each PATH entry.
pub fn executable_search_dirs(path_env: Option<&str>) -> Vec<String> {
    let mut dirs = vec![
        "/opt/homebrew/bin".to_string(),
        "/usr/local/bin".to_string(),
        "/usr/bin".to_string(),
        "/bin".to_string(),
        "/opt/local/bin".to_string(),
    ];
    if let Some(path) = path_env {
        dirs.extend(path.split(':').map(str::to_string));
    }
    dirs
}

/// `findExecutable(anyOf:)` — first executable match in dir-then-name
/// order. `is_executable` is the FileManager seam.
pub fn find_executable(
    names: &[&str],
    dirs: &[String],
    is_executable: impl Fn(&str) -> bool,
) -> Option<String> {
    for dir in dirs {
        for name in names {
            let candidate = format!("{dir}/{name}");
            if is_executable(&candidate) {
                return Some(candidate);
            }
        }
    }
    None
}

/// `ArchiveTools.detect`'s name tables.
pub const SEVEN_ZIP_NAMES: [&str; 3] = ["7z", "7za", "7zz"];
pub const RAR_NAMES: [&str; 2] = ["unrar", "unar"];
/// `extract7zRAR`'s wider net.
pub const ANY_EXTRACTOR_NAMES: [&str; 5] = ["7z", "7za", "7zz", "unar", "unrar"];

/// `toolReason` — the dim label when no optional extractor is installed.
pub fn tool_reason(has_seven_zip: bool, has_rar: bool) -> Option<&'static str> {
    if has_seven_zip || has_rar {
        None
    } else {
        Some(coming_later_label())
    }
}

/// `standardizedFileURL`'s path half — resolve "." and ".." components
/// textually (no symlink resolution, matching `standardizingPath`'s note).
pub fn standardize_path(path: &str) -> String {
    let absolute = path.starts_with('/');
    let mut parts: Vec<&str> = Vec::new();
    for part in path.split('/') {
        match part {
            "" | "." => {}
            ".." => {
                parts.pop();
            }
            _ => parts.push(part),
        }
    }
    let joined = parts.join("/");
    if absolute {
        format!("/{joined}")
    } else {
        joined
    }
}

/// `pathComponents` — the leading "/" is component zero.
fn path_components(path: &str) -> Vec<String> {
    let mut out: Vec<String> = Vec::new();
    for part in path.split('/') {
        if part.is_empty() && !out.is_empty() {
            continue;
        }
        if part.is_empty() {
            out.push("/".to_string());
        } else {
            out.push(part.to_string());
        }
    }
    if out.len() > 1 && out.first().map(String::as_str) == Some("/") && out.get(1).is_none() {
        // "/" alone keeps just the root component.
    }
    out
}

/// `deletingLastPathComponent` — the parent path ("/" for a root file).
fn parent_path(path: &str) -> String {
    let trimmed = path.trim_end_matches('/');
    match trimmed.rfind('/') {
        Some(0) | None => "/".to_string(),
        Some(index) => trimmed[..index].to_string(),
    }
}

/// `NSString.path(withComponents:)` — joins with "/", always absolute.
fn path_with_components(components: &[String]) -> String {
    if components.first().map(String::as_str) == Some("/") {
        if components.len() == 1 {
            "/".to_string()
        } else {
            format!("/{}", components[1..].join("/"))
        }
    } else {
        components.join("/")
    }
}

/// `sourcesByParent` — one (parent, names) group per folder in first-seen
/// order, names as "./name" so a leading "-" never reads as an option.
/// Two sources with the same name in different folders collide as bare
/// names, so those are stored relative to their shared ancestor instead.
/// `sources` are file paths; returns (parent_path, [names]).
pub fn sources_by_parent(sources: &[String]) -> Vec<(String, Vec<String>)> {
    let sources: Vec<String> = sources.iter().map(|s| standardize_path(s)).collect();
    let all_unique = {
        let mut names = std::collections::HashSet::new();
        sources
            .iter()
            .all(|s| names.insert(s.rsplit('/').next().unwrap_or(s).to_string()))
    };
    if !all_unique {
        let mut ancestor = path_components(&parent_path(&sources[0]));
        for source in sources.iter().skip(1) {
            let parent = path_components(&parent_path(source));
            let common = ancestor
                .iter()
                .zip(parent.iter())
                .take_while(|(a, b)| a == b)
                .count();
            ancestor.truncate(common);
        }
        let names = sources
            .iter()
            .map(|s| {
                // `source.pathComponents.dropFirst(ancestor.count)` — the
                // file's components minus the shared ancestor prefix.
                let rest: Vec<String> = path_components(s)
                    .into_iter()
                    .skip(ancestor.len())
                    .collect();
                format!("./{}", rest.join("/"))
            })
            .collect();
        return vec![(path_with_components(&ancestor), names)];
    }
    let mut groups: Vec<(String, Vec<String>)> = Vec::new();
    for source in &sources {
        let parent = parent_path(source);
        let name = format!("./{}", source.rsplit('/').next().unwrap_or(source));
        if let Some(group) = groups.iter_mut().find(|(p, _)| *p == parent) {
            group.1.push(name);
        } else {
            groups.push((parent, vec![name]));
        }
    }
    groups
}

/// `zipArguments` — `zip -r -q -y <dest> <names...>`.
pub fn zip_arguments(destination: &str, names: &[String]) -> Vec<String> {
    let mut args = vec![
        "-r".to_string(),
        "-q".to_string(),
        "-y".to_string(),
        destination.to_string(),
    ];
    args.extend(names.iter().cloned());
    args
}

/// `unzipArguments` — `-n` never overwrites an existing file.
pub fn unzip_arguments(archive: &str, destination: &str) -> Vec<String> {
    vec![
        "-n".to_string(),
        "-q".to_string(),
        archive.to_string(),
        "-d".to_string(),
        destination.to_string(),
    ]
}

/// `tarCreateArguments` — `-cf <dest>` then `-C <parent> <names...>` per
/// group.
pub fn tar_create_arguments(destination: &str, sources: &[String]) -> Vec<String> {
    let mut args = vec!["-cf".to_string(), destination.to_string()];
    for (parent, names) in sources_by_parent(sources) {
        args.push("-C".to_string());
        args.push(parent);
        args.extend(names);
    }
    args
}

/// `tarExtractArguments`.
pub fn tar_extract_arguments(archive: &str, destination: &str) -> Vec<String> {
    vec![
        "-xf".to_string(),
        archive.to_string(),
        "-C".to_string(),
        destination.to_string(),
    ]
}

/// `unrarExtractArguments` — the destination must end in "/" or unrar
/// reads it as a file mask.
pub fn unrar_extract_arguments(archive: &str, destination: &str) -> Vec<String> {
    vec![
        "x".to_string(),
        "-y".to_string(),
        archive.to_string(),
        format!("{destination}/"),
    ]
}

/// `extract7zRAR`'s per-tool argument pick.
pub fn extract_7zrar_arguments(executable: &str, archive: &str, destination: &str) -> Vec<String> {
    let name = executable.rsplit('/').next().unwrap_or(executable);
    if name.starts_with("7z") {
        vec![
            "x".to_string(),
            "-y".to_string(),
            format!("-o{destination}"),
            archive.to_string(),
        ]
    } else if name == "unar" {
        vec![
            "-f".to_string(),
            "-d".to_string(),
            destination.to_string(),
            archive.to_string(),
        ]
    } else {
        unrar_extract_arguments(archive, destination)
    }
}

/// `extractDestination(for:in:)` — the archive's base name (minus ext),
/// numbered on collision, inside `folder` or the archive's own parent.
pub fn extract_destination(
    archive: &str,
    folder: Option<&str>,
    file_exists: impl Fn(&str) -> bool,
) -> String {
    let parent = folder
        .map(str::to_string)
        .unwrap_or_else(|| parent_path(archive));
    let base = std::path::Path::new(archive)
        .file_stem()
        .map(|s| s.to_string_lossy().into_owned())
        .unwrap_or_else(|| archive.to_string());
    unique_directory(&base, &parent, file_exists)
}

/// `uniqueDirectory(named:in:)` — "base", "base 2"… as a directory.
pub fn unique_directory(base: &str, folder: &str, file_exists: impl Fn(&str) -> bool) -> String {
    let join = |name: &str| format!("{folder}/{name}").replace("//", "/");
    let mut candidate = join(base);
    let mut number = 2;
    while file_exists(&candidate) {
        candidate = join(&format!("{base} {number}"));
        number += 1;
    }
    candidate
}

/// `uniqueFile(named:extension:in:)` — same numbering for files.
pub fn unique_file(
    base: &str,
    ext: &str,
    folder: &str,
    file_exists: impl Fn(&str) -> bool,
) -> String {
    let join = |name: &str| format!("{folder}/{name}.{ext}").replace("//", "/");
    let mut candidate = join(base);
    let mut number = 2;
    while file_exists(&candidate) {
        candidate = join(&format!("{base} {number}"));
        number += 1;
    }
    candidate
}

// MARK: - VideoTransform

/// `VideoTransform.minimumLength` — shortest allowed slice, seconds.
pub const VIDEO_MINIMUM_LENGTH: f64 = 0.2;

/// `clampedRange(start:end:duration:)` — clamps a start/end pair into a
/// valid, in-bounds range. `duration` may be unknown while loading.
pub fn clamped_video_range(start: f64, end: f64, duration: Option<f64>) -> (f64, f64) {
    let lower = if start.is_finite() {
        start.max(0.0)
    } else {
        0.0
    };
    let mut upper = if end.is_finite() {
        end
    } else {
        lower + VIDEO_MINIMUM_LENGTH
    };
    let known_duration = duration.filter(|d| d.is_finite() && *d > 0.0);

    if let Some(total) = known_duration {
        upper = upper.min(total);
        if upper - lower < VIDEO_MINIMUM_LENGTH {
            if total <= VIDEO_MINIMUM_LENGTH {
                return (0.0, total);
            }
            let adjusted_lower = lower.min(total - VIDEO_MINIMUM_LENGTH).max(0.0);
            return (adjusted_lower, adjusted_lower + VIDEO_MINIMUM_LENGTH);
        }
        return (lower, upper);
    }

    if upper - lower < VIDEO_MINIMUM_LENGTH {
        upper = lower + VIDEO_MINIMUM_LENGTH;
    }
    (lower, upper)
}

// MARK: - GifMaker

/// `GifMaker.maxFrames` / `maxDimension`.
pub const GIF_MAX_FRAMES: usize = 50;
pub const GIF_MAX_DIMENSION: f64 = 480.0;

/// `boundedFrameCount` — 0…max.
pub fn bounded_frame_count(count: usize, max: usize) -> usize {
    count.min(max)
}

/// `frameDelay(secondsPerFrame:)` — GIF delays are centiseconds, clamped
/// to 2…65535; non-finite input is 10.
pub fn gif_frame_delay(seconds_per_frame: f64) -> i32 {
    if !seconds_per_frame.is_finite() {
        return 10;
    }
    ((seconds_per_frame * 100.0).round() as i64).clamp(2, 65_535) as i32
}

/// `scaledSize(for:maxDimension:)` — longest edge at most `maxDimension`.
pub fn gif_scaled_size(width: f64, height: f64, max_dimension: f64) -> (f64, f64) {
    let longest = width.max(height);
    if longest <= max_dimension || max_dimension <= 0.0 {
        return (width, height);
    }
    let scale = max_dimension / longest;
    (width * scale, height * scale)
}

// MARK: - BackgroundRemover

/// `unsupportedLabel`.
pub fn background_unsupported_label() -> &'static str {
    "Coming later — background removal needs macOS 14 or later"
}

/// `availabilityLabel(supported:)`.
pub fn background_availability_label(supported: bool) -> Option<&'static str> {
    if supported {
        None
    } else {
        Some(background_unsupported_label())
    }
}

// MARK: - ImageTransform

/// `ImageTransform.ResizeMode`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ResizeMode {
    Fit,
    Fill,
    Exact,
}

impl ResizeMode {
    /// `title`'s L10n key.
    pub fn title(&self) -> &'static str {
        match self {
            Self::Fit => "Fit",
            Self::Fill => "Fill",
            Self::Exact => "Exact",
        }
    }
}

/// `normalizedDegrees` — 0…359.
pub fn normalized_degrees(degrees: i32) -> i32 {
    degrees.rem_euclid(360)
}

/// `fitSize(image:into:)` — aspect-fit inside bounds; degenerate input
/// returns the bounds unchanged.
pub fn fit_size(image: (f64, f64), bounds: (f64, f64)) -> (f64, f64) {
    let (iw, ih) = image;
    let (bw, bh) = bounds;
    if iw <= 0.0 || ih <= 0.0 || bw <= 0.0 || bh <= 0.0 {
        return bounds;
    }
    let scale = (bw / iw).min(bh / ih);
    (iw * scale, ih * scale)
}

/// `fillSize(image:into:)` — aspect-cover (may overflow).
pub fn fill_size(image: (f64, f64), target: (f64, f64)) -> (f64, f64) {
    let (iw, ih) = image;
    let (tw, th) = target;
    if iw <= 0.0 || ih <= 0.0 || tw <= 0.0 || th <= 0.0 {
        return target;
    }
    let scale = (tw / iw).max(th / ih);
    (iw * scale, ih * scale)
}

/// `exactSize(width:height:)` — at least 1×1.
pub fn exact_size(width: i32, height: i32) -> (f64, f64) {
    (width.max(1) as f64, height.max(1) as f64)
}

/// `rotatedSize(_:degrees:)` — 90/270 swap the axes.
pub fn rotated_size(size: (f64, f64), degrees: i32) -> (f64, f64) {
    let angle = normalized_degrees(degrees);
    if angle == 90 || angle == 270 {
        (size.1, size.0)
    } else {
        size
    }
}

// MARK: - MediaCompress

/// `qualitySteps()` — exact tenths, highest first; a floating stride
/// could drop the 0.1 floor.
pub fn quality_steps() -> Vec<f64> {
    (1..=9).rev().map(|q| q as f64 / 10.0).collect()
}

/// `bestQuality(targetBytes:qualities:sizeForQuality:)` — highest quality
/// that fits; the lowest tried quality when nothing does.
pub fn best_quality(
    target_bytes: i64,
    qualities: &[f64],
    size_for_quality: impl Fn(f64) -> i64,
) -> f64 {
    let Some(&lowest) = qualities.last() else {
        return 0.1;
    };
    for &quality in qualities {
        if size_for_quality(quality) <= target_bytes {
            return quality;
        }
    }
    lowest
}

/// `targetBitrate(targetBytes:durationSeconds:)` — bits per second for a
/// target file size, capped to sane export limits.
pub fn target_bitrate(target_bytes: i64, duration_seconds: f64) -> i64 {
    if !duration_seconds.is_finite() || duration_seconds <= 0.0 {
        return 100_000;
    }
    let raw = (target_bytes.max(0) as f64) * 8.0 / duration_seconds;
    raw.clamp(100_000.0, 20_000_000.0) as i64
}

/// `preset(forBitrate:)` — the nearest export preset. Values are the
/// `AVAssetExportPreset*` constant names.
pub fn preset_for_bitrate(bits_per_second: i64) -> &'static str {
    if bits_per_second < 800_000 {
        "AVAssetExportPresetLowQuality"
    } else if bits_per_second < 2_500_000 {
        "AVAssetExportPresetMediumQuality"
    } else {
        "AVAssetExportPresetHighestQuality"
    }
}

/// `presetLabel(_:)` — the user-facing word, never the raw constant.
pub fn preset_label(preset: &str) -> &'static str {
    match preset {
        "AVAssetExportPresetLowQuality" => "Low quality",
        "AVAssetExportPresetMediumQuality" => "Medium quality",
        _ => "High quality",
    }
}

// MARK: - MetadataStripper

/// `MetadataStripper.Target`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StripTarget {
    Image,
    Pdf,
}

/// `imageMetadataKeys` — the ImageIO top-level dictionaries that can
/// carry camera/location data.
pub const IMAGE_METADATA_KEYS: [&str; 5] = ["{Exif}", "{TIFF}", "{GPS}", "{ExifAux}", "{IPTC}"];

/// `pdfMetadataKeys`.
pub const PDF_METADATA_KEYS: [&str; 8] = [
    "Title",
    "Author",
    "Subject",
    "Keywords",
    "Creator",
    "Producer",
    "CreationDate",
    "ModDate",
];

/// `label(for:)` — human-readable names for the looked-for keys.
pub fn metadata_label(key: &str) -> &str {
    match key {
        "{Exif}" => "EXIF",
        "{TIFF}" => "TIFF",
        "{GPS}" => "GPS",
        "{ExifAux}" => "EXIF auxiliary",
        "{IPTC}" => "IPTC",
        _ => key,
    }
}

/// `removedFields(present:target:)` — which known fields appear, in the
/// table's stable order.
pub fn removed_fields(
    present: &std::collections::HashSet<String>,
    target: StripTarget,
) -> Vec<String> {
    let known: &[&str] = match target {
        StripTarget::Image => &IMAGE_METADATA_KEYS,
        StripTarget::Pdf => &PDF_METADATA_KEYS,
    };
    known
        .iter()
        .filter(|k| present.contains(**k))
        .map(|k| metadata_label(k).to_string())
        .collect()
}

// MARK: - PdfTransform

/// `parsePageRanges(_:pageCount:)` — a 1-based, comma-separated page
/// selection ("1-3,5,7-") into 0-based indices. Out-of-range and
/// malformed parts are ignored; a runaway high end is clamped first.
pub fn parse_page_ranges(string: &str, page_count: i64) -> Vec<i64> {
    // `IndexSet` — sorted, unique 0-based indices.
    let mut result = std::collections::BTreeSet::new();
    if page_count <= 0 {
        return Vec::new();
    }
    let mut insert = |page: i64| {
        let index = page - 1;
        if index >= 0 && index < page_count {
            result.insert(index);
        }
    };
    for component in string.split(',') {
        let trimmed = component.trim();
        if trimmed.is_empty() {
            continue;
        }
        // `split(separator: "-", maxSplits: 1, omittingEmptySubsequences:
        // false)` — at most two parts, empty sides kept.
        let mut it = trimmed.splitn(2, '-');
        let first = it.next().unwrap_or("").trim().to_string();
        let second = it.next().map(|s| s.trim().to_string());
        match second {
            None => {
                if let Ok(page) = first.parse::<i64>() {
                    insert(page);
                }
            }
            Some(last) => {
                let Ok(first) = first.parse::<i64>() else {
                    continue;
                };
                let last = if last.is_empty() {
                    page_count
                } else {
                    match last.parse::<i64>() {
                        Ok(v) => v,
                        Err(_) => continue,
                    }
                };
                let low = first.min(last).max(1);
                let high = first.max(last).min(page_count);
                if low > high {
                    continue;
                }
                for page in low..=high {
                    insert(page);
                }
            }
        }
    }
    result.into_iter().collect()
}

// MARK: - ExportProgress

/// `exportReportingProgress`'s sample clamp — the polled `.progress`
/// value is pinned to 0…1, and `.finished` is only sent when the export
/// actually completed.
pub fn export_progress_fraction(raw: f32) -> f64 {
    (raw as f64).clamp(0.0, 1.0)
}

/// Whether the end-of-export `.finished` event fires.
pub fn export_reports_finished(completed: bool) -> bool {
    completed
}
