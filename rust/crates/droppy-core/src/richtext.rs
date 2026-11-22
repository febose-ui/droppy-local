//! `RichTextClipboard`'s portable half — the sanitization rules applied to
//! rich payloads before they can be stored or pasted. `NSAttributedString`
//! conversion itself stays AppKit-side; what crosses is the string-level
//! contract: which markup is stripped, which links are unsafe, and the
//! byte/character bounds.

use regex::Regex;
use std::sync::LazyLock;

/// Raw pasteboard bytes we are willing to parse at all.
pub const MAXIMUM_SOURCE_BYTES: usize = 2 * 1024 * 1024;
/// Characters kept in a rich payload, so a huge document can't pin memory.
pub const MAXIMUM_CHARACTERS: usize = 50_000;
/// Stored RTF bytes. Base64 adds ~33%, so the saved string stays bounded.
pub const MAXIMUM_RTF_BYTES: usize = 128 * 1024;

static SCRIPT_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"(?is)<script\b[^>]*>.*?</script>|<script\b[^>]*/?>").unwrap());
static REMOTE_IMG_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r#"(?is)<img\b[^>]*\bsrc\s*=\s*['"]?https?://[^>]*>"#).unwrap());

/// Drops scripts and remote image tags before the HTML is parsed —
/// verbatim the two strips `sanitizedAttributedString(fromHTML:)` runs.
pub fn sanitize_html(html: &str) -> String {
    let cleaned = SCRIPT_RE.replace_all(html, "");
    REMOTE_IMG_RE.replace_all(&cleaned, "").into_owned()
}

/// http(s) URLs ending in an image extension pull remote content when a
/// clip is pasted — the link is unsafe.
pub fn is_remote_image(url: &str) -> bool {
    let lower = url.to_lowercase();
    if !(lower.starts_with("http://") || lower.starts_with("https://")) {
        return false;
    }
    let path = lower.split(['?', '#']).next().unwrap_or(&lower);
    let ext = path.rsplit('.').next().unwrap_or("");
    [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "tif", "bmp", "svg",
    ]
    .contains(&ext)
}

/// A `.link` attribute is unsafe when it is a javascript: URL or a remote
/// image — `sanitized` removes the attribute, keeping the text.
pub fn is_unsafe_link(value: &str) -> bool {
    value.to_lowercase().starts_with("javascript:") || is_remote_image(value)
}

/// `capture(data:source:)`'s gates: non-empty and inside the source cap.
pub fn accepts_source(bytes: usize) -> bool {
    bytes > 0 && bytes <= MAXIMUM_SOURCE_BYTES
}

/// The character bound applied after sanitizing.
pub fn truncate_characters(text: &str) -> &str {
    if text.chars().count() <= MAXIMUM_CHARACTERS {
        return text;
    }
    text.char_indices()
        .nth(MAXIMUM_CHARACTERS)
        .map(|(i, _)| &text[..i])
        .unwrap_or(text)
}

/// `boundedRTFData` keeps halving the source until its encoding fits, or
/// gives up — the plain text still records the clip in that case.
pub fn bounded_rtf<T>(
    length: usize,
    encode: impl Fn(usize) -> Option<T>,
    size_of: impl Fn(&T) -> usize,
) -> Option<T> {
    let full = encode(length)?;
    if size_of(&full) == 0 {
        return None;
    }
    if size_of(&full) <= MAXIMUM_RTF_BYTES {
        return Some(full);
    }
    let mut len = length / 2;
    while len > 0 {
        if let Some(part) = encode(len) {
            if size_of(&part) <= MAXIMUM_RTF_BYTES {
                return Some(part);
            }
        }
        len /= 2;
    }
    None
}
