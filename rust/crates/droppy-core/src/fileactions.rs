//! `FileActions.swift` — the Quick Action tile table, `FileConverter`
//! naming/settings/plans, the convert/OCR announcements and `DropLoads`
//! ordering. Sharing services, Vision, ImageIO/AVFoundation and the
//! pasteboard stay seams.

use std::path::{Path, PathBuf};

/// `QuickAction` — what a tile does with dropped files. `Clips` keeps the
/// legacy raw value "tray" so tiles saved before the Tray was removed load.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum QuickAction {
    Clips,
    AirDrop,
    Convert,
    Mail,
    Messages,
    Copy,
    Ocr,
    Reveal,
    Trash,
    Transform,
}

pub const QUICK_TILES_KEY: &str = "settings.general.quickTiles";
pub const MAX_QUICK_TILES: usize = 5;

impl QuickAction {
    /// `CaseIterable` order = declaration order.
    pub const ALL: [QuickAction; 10] = [
        QuickAction::Clips,
        QuickAction::AirDrop,
        QuickAction::Convert,
        QuickAction::Mail,
        QuickAction::Messages,
        QuickAction::Copy,
        QuickAction::Ocr,
        QuickAction::Reveal,
        QuickAction::Trash,
        QuickAction::Transform,
    ];

    pub fn raw_value(self) -> &'static str {
        match self {
            QuickAction::Clips => "tray",
            QuickAction::AirDrop => "airDrop",
            QuickAction::Convert => "convert",
            QuickAction::Mail => "mail",
            QuickAction::Messages => "messages",
            QuickAction::Copy => "copy",
            QuickAction::Ocr => "ocr",
            QuickAction::Reveal => "reveal",
            QuickAction::Trash => "trash",
            QuickAction::Transform => "transform",
        }
    }

    pub fn from_raw(value: &str) -> Option<Self> {
        Self::ALL.iter().copied().find(|a| a.raw_value() == value)
    }

    /// `title` — the L10n keys; the app resolves them through the catalog.
    pub fn title_key(self) -> &'static str {
        match self {
            QuickAction::Clips => "Add to Clips",
            QuickAction::AirDrop => "AirDrop",
            QuickAction::Convert => "Convert",
            QuickAction::Mail => "Mail",
            QuickAction::Messages => "Messages",
            QuickAction::Copy => "Copy",
            QuickAction::Ocr => "Copy Text (OCR)",
            QuickAction::Reveal => "Show in Finder",
            QuickAction::Trash => "Move to Trash",
            QuickAction::Transform => "Transform…",
        }
    }

    /// `symbol` — the SF Symbol each tile wears.
    pub fn symbol(self) -> &'static str {
        match self {
            QuickAction::Clips => "doc.on.clipboard.fill",
            QuickAction::AirDrop => "dot.radiowaves.left.and.right",
            QuickAction::Convert => "arrow.triangle.2.circlepath",
            QuickAction::Mail => "envelope.fill",
            QuickAction::Messages => "message.fill",
            QuickAction::Copy => "doc.on.doc.fill",
            QuickAction::Ocr => "text.viewfinder",
            QuickAction::Reveal => "folder.fill",
            QuickAction::Trash => "trash.fill",
            QuickAction::Transform => "wand.and.stars",
        }
    }

    pub fn default_tiles() -> Vec<Self> {
        vec![
            QuickAction::Clips,
            QuickAction::AirDrop,
            QuickAction::Convert,
        ]
    }

    /// `parse(_:)` — nil/absent → defaults; unknown raws dropped; the first
    /// occurrence wins when a hand-edited string repeats a tile.
    pub fn parse(stored: Option<&str>) -> Vec<Self> {
        let Some(stored) = stored else {
            return Self::default_tiles();
        };
        let mut seen = std::collections::HashSet::new();
        stored
            .split(',')
            .filter_map(Self::from_raw)
            .filter(|a| seen.insert(*a))
            .collect()
    }

    /// `serialize(_:)`
    pub fn serialize(tiles: &[Self]) -> String {
        tiles
            .iter()
            .map(|a| a.raw_value())
            .collect::<Vec<_>>()
            .join(",")
    }
}

// MARK: - FileConverter

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ImageFormat {
    Png,
    Jpeg,
    Heic,
    Tiff,
}

impl ImageFormat {
    /// The persisted raw values (`SettingsKey.convertFormat`).
    pub fn raw_value(self) -> &'static str {
        match self {
            ImageFormat::Png => "PNG",
            ImageFormat::Jpeg => "JPEG",
            ImageFormat::Heic => "HEIC",
            ImageFormat::Tiff => "TIFF",
        }
    }

    pub fn from_raw(value: &str) -> Option<Self> {
        [
            ImageFormat::Png,
            ImageFormat::Jpeg,
            ImageFormat::Heic,
            ImageFormat::Tiff,
        ]
        .into_iter()
        .find(|f| f.raw_value() == value)
    }

    /// `type` — the `UTType` identifier `CGImageDestination` is built with.
    pub fn uttype_identifier(self) -> &'static str {
        match self {
            ImageFormat::Png => "public.png",
            ImageFormat::Jpeg => "public.jpeg",
            ImageFormat::Heic => "public.heic",
            ImageFormat::Tiff => "public.tiff",
        }
    }

    /// `fileExtension`
    pub fn file_extension(self) -> &'static str {
        match self {
            ImageFormat::Png => "png",
            ImageFormat::Jpeg => "jpg",
            ImageFormat::Heic => "heic",
            ImageFormat::Tiff => "tiff",
        }
    }
}

pub const CONVERT_FORMAT_KEY: &str = "settings.converter.format";
pub const CONVERT_QUALITY_KEY: &str = "settings.converter.quality";
pub const SMART_EXPORT_KEY: &str = "settings.general.smartExport";
pub const SMART_EXPORT_FOLDER_KEY: &str = "settings.general.smartExportFolder";
pub const AUTO_OCR_KEY: &str = "settings.general.autoOCR";

/// `FileConverter.Settings` — image format, lossy quality, optional
/// smart-export folder.
#[derive(Clone, Debug, PartialEq)]
pub struct ConverterSettings {
    pub format: ImageFormat,
    pub quality: f64,
    pub folder: Option<PathBuf>,
}

impl Default for ConverterSettings {
    fn default() -> Self {
        Self {
            format: ImageFormat::Png,
            quality: 0.85,
            folder: None,
        }
    }
}

/// `FileConverter.Settings.current` — unknown/absent format → PNG,
/// absent quality → 0.85, folder only when smart export is ON and set.
pub fn converter_settings(
    get_string: impl Fn(&str) -> Option<String>,
    get_bool: impl Fn(&str) -> Option<bool>,
    get_f64: impl Fn(&str) -> Option<f64>,
) -> ConverterSettings {
    let mut settings = ConverterSettings {
        format: get_string(CONVERT_FORMAT_KEY)
            .and_then(|v| ImageFormat::from_raw(&v))
            .unwrap_or(ImageFormat::Png),
        quality: get_f64(CONVERT_QUALITY_KEY).unwrap_or(0.85),
        ..ConverterSettings::default()
    };
    if get_bool(SMART_EXPORT_KEY).unwrap_or(false) {
        if let Some(path) = get_string(SMART_EXPORT_FOLDER_KEY) {
            settings.folder = Some(PathBuf::from(path));
        }
    }
    settings
}

/// `uniqueDestination(for:extension:in:)` — `base.ext`, then
/// `base 2.ext`, `base 3.ext`… never writes over anything. `exists` is the
/// FileManager seam.
pub fn unique_destination(
    source: &Path,
    extension: &str,
    folder: Option<&Path>,
    exists: impl Fn(&Path) -> bool,
) -> PathBuf {
    let directory = folder
        .map(Path::to_path_buf)
        .or_else(|| source.parent().map(Path::to_path_buf))
        .unwrap_or_default();
    let base = source
        .file_stem()
        .map(|s| s.to_string_lossy().into_owned())
        .unwrap_or_default();
    let mut candidate = directory.join(format!("{base}.{extension}"));
    let mut number = 2;
    while exists(&candidate) {
        candidate = directory.join(format!("{base} {number}.{extension}"));
        number += 1;
    }
    candidate
}

/// The content-type bucket `convert(_:settings:)` picks.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MediaKind {
    Image,
    Movie,
    Audio,
    Unsupported,
}

/// The export recipe for a movie/audio conversion; images go through
/// `convertImage` instead.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ExportPlan {
    /// `AVAssetExportSession` preset name.
    pub preset: &'static str,
    /// `AVFileType` for `outputFileType`.
    pub file_type: &'static str,
    /// The output file extension.
    pub extension: &'static str,
}

/// `convert` dispatch — `AVAssetExportPresetHighestQuality`→mp4 for
/// movies, `AVAssetExportPresetAppleM4A`→m4a for audio.
pub fn export_plan(kind: MediaKind) -> Option<ExportPlan> {
    match kind {
        MediaKind::Image => None,
        MediaKind::Movie => Some(ExportPlan {
            preset: "AVAssetExportPresetHighestQuality",
            file_type: "public.mpeg-4",
            extension: "mp4",
        }),
        MediaKind::Audio => Some(ExportPlan {
            preset: "AVAssetExportPresetAppleM4A",
            file_type: "public.m4a-audio",
            extension: "m4a",
        }),
        MediaKind::Unsupported => None,
    }
}

// MARK: - Announcements

/// The Live Activity line after `convert(_:)` finishes.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Announcement {
    /// The `L10n.s`/`L10n.f` key — `"Converted %lld files"` takes `count`.
    pub text_key: &'static str,
    /// The `finished` value `L10n.f` substitutes for "%lld"; `None` for
    /// the plain `L10n.s` messages.
    pub count: Option<usize>,
    pub symbol: &'static str,
    pub tint: &'static str,
}

/// `convert`'s announcement: amber warning at 0, green check ≥1.
pub fn convert_announcement(finished: usize) -> Announcement {
    match finished {
        0 => Announcement {
            text_key: "Couldn’t convert that",
            count: None,
            symbol: "exclamationmark.triangle.fill",
            tint: "#FF9F0A",
        },
        1 => Announcement {
            text_key: "Converted 1 file",
            count: None,
            symbol: "arrow.triangle.2.circlepath",
            tint: "#34D399",
        },
        n => Announcement {
            text_key: "Converted %lld files",
            count: Some(n),
            symbol: "arrow.triangle.2.circlepath",
            tint: "#34D399",
        },
    }
}

/// Where recognized text ends up after `copyText(from:)`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum OcrOutcome {
    /// Nothing recognized — amber "No text found", nothing stored.
    NoText,
    /// `settings.general.autoOCR` on — straight to the pasteboard.
    CopiedToPasteboard,
    /// Off — a Clips entry "Text from image".
    SavedToClips,
}

/// `copyText`'s branch: empty `pieces` always means `NoText`, regardless
/// of the switch.
pub fn ocr_outcome(found: usize, auto_ocr: bool) -> OcrOutcome {
    if found == 0 {
        return OcrOutcome::NoText;
    }
    if auto_ocr {
        OcrOutcome::CopiedToPasteboard
    } else {
        OcrOutcome::SavedToClips
    }
}

/// The separator between per-image text pieces in `copyText`.
pub const OCR_JOIN: &str = "\n\n";

// MARK: - DropLoads

/// `DropLoads.urls` — results land in start order however they finish;
/// the slots hold nils until each load answers.
pub struct DropLoadSlots<T> {
    slots: Vec<Option<T>>,
}

impl<T> DropLoadSlots<T> {
    pub fn new(count: usize) -> Self {
        Self {
            slots: std::iter::repeat_with(|| None).take(count).collect(),
        }
    }

    /// A load answered: store its URL in its own slot.
    pub fn set(&mut self, index: usize, url: Option<T>) {
        if let Some(slot) = self.slots.get_mut(index) {
            *slot = url;
        }
    }

    /// The `group.notify` read-out — `compactMap` keeps start order and
    /// drops failures.
    pub fn collect(self) -> Vec<T> {
        self.slots.into_iter().flatten().collect()
    }
}
