//! `NoteCapture`, `NoteText.extractChecklist`/`checklistItem` and the
//! IslandNotesView pure bits (`tidiedOnClose`, `keepsIslandOpen`) — turning
//! drops and edits into notes.

use crate::notedates::Note;
use regex::Regex;
use std::sync::LazyLock;

// MARK: - Checklist

static CHECK_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r#"^\s*(?:[-*]\s*)?\[( |x|X)\]\s*(.+?)\s*$"#).unwrap());

/// "- [ ] milk" / "- [x] eggs" (also "* [ ]" and "[ ]") → (text, done).
pub fn checklist_item(line: &str) -> Option<(String, bool)> {
    let caps = CHECK_RE.captures(line)?;
    let mark = caps.get(1)?.as_str();
    let text = caps.get(2)?.as_str().to_string();
    Some((text, mark != " "))
}

/// Moves checklist lines out of the body into items. With
/// `complete_lines_only`, a line still being typed stays.
pub fn extract_checklist(text: &str, complete_lines_only: bool) -> (String, Vec<(String, bool)>) {
    let lines: Vec<&str> = text.split('\n').collect();
    let last = if complete_lines_only {
        lines.len().saturating_sub(1)
    } else {
        lines.len()
    };
    let mut items = Vec::new();
    let mut kept = Vec::new();
    for (index, line) in lines.iter().enumerate() {
        if index < last {
            if let Some(item) = checklist_item(line) {
                items.push(item)
            } else {
                kept.push(*line)
            }
        } else {
            kept.push(*line);
        }
    }
    if items.is_empty() {
        return (text.to_string(), items);
    }
    (kept.join("\n"), items)
}

// MARK: - IslandNotesView pure bits

/// An open note keeps the island open even when focus moves to the list:
/// `field_is_text` is the focused field's isText (None = nothing focused).
pub fn keeps_island_open(field_is_text: Option<bool>, note_expanded: bool) -> bool {
    field_is_text.unwrap_or(false) || note_expanded
}

/// Closing a note tidies it: the title trims, a cleared title takes the
/// body's first line, checklist lines in the body move to the list, and
/// empty items go. None when nothing at all is left, so the page can ask.
pub fn tidied_on_close(note: &Note, title: &str) -> Option<Note> {
    let mut note = note.clone();
    let mut title = title.trim().to_string();
    let (body, items) = extract_checklist(&note.body, false);
    note.checklist.extend(items);
    note.checklist.retain(|(t, _)| !t.trim().is_empty());
    let mut lines: Vec<String> = body.split('\n').map(str::to_string).collect();
    if title.is_empty() {
        if let Some(first) = lines.iter().position(|l| !l.trim().is_empty()) {
            title = lines[first].trim().to_string();
            lines.remove(first);
        }
    }
    if title.is_empty() {
        if let Some(first) = note.checklist.first() {
            title = first.0.clone();
        }
    }
    if title.is_empty() {
        return None;
    }
    note.text = title;
    note.body = lines.join("\n").trim().to_string();
    note.tags = crate::notedates::note_tags(&format!("{}\n{}", note.text, note.body));
    Some(note)
}

// MARK: - NoteCapture

pub const MAX_TITLE: usize = 80;

#[derive(Debug, Default, PartialEq)]
pub struct NoteDraft {
    pub title: String,
    pub body: String,
    /// Attachment display hints: "link:<url>" or "file:<url>".
    pub attachments: Vec<String>,
}

/// A lone http(s) link, with nothing else around it.
pub fn web_url(text: &str) -> Option<url::Url> {
    if text.chars().any(|c| c.is_whitespace()) {
        return None;
    }
    let url = url::Url::parse(text).ok()?;
    let scheme = url.scheme().to_lowercase();
    if (scheme == "http" || scheme == "https") && url.host_str().is_some() {
        Some(url)
    } else {
        None
    }
}

/// Text → a draft: first line is the title, the rest the body. A lone URL
/// becomes a link draft.
pub fn draft_text(text: &str) -> Option<NoteDraft> {
    let trimmed = text.trim();
    if trimmed.is_empty() {
        return None;
    }
    if let Some(u) = web_url(trimmed) {
        return draft_links(&[u]);
    }
    let mut lines = trimmed.lines();
    let first = lines.next().unwrap_or_default().trim().to_string();
    let mut rest = lines.collect::<Vec<_>>().join("\n").trim().to_string();
    let mut title = first.clone();
    if title.chars().count() > MAX_TITLE {
        // Cut at a word and keep the whole line in the body.
        let cut: String = title.chars().take(MAX_TITLE).collect();
        title = match cut.rfind(' ') {
            Some(i) => format!("{}\u{2026}", &cut[..i]),
            None => format!("{cut}\u{2026}"),
        };
        rest = if rest.is_empty() {
            first
        } else {
            format!("{first}\n{rest}")
        };
    }
    Some(NoteDraft {
        title,
        body: rest,
        ..Default::default()
    })
}

/// Links → a draft: host (sans "www.") + path, "+ N more" when several.
pub fn draft_links(links: &[url::Url]) -> Option<NoteDraft> {
    let first = links.first()?;
    let mut title = (first.host_str().unwrap_or(first.as_str())).replace("www.", "");
    let path = first.path().trim_matches('/');
    if !path.is_empty() {
        title = format!("{title}/{path}")
    }
    if title.chars().count() > MAX_TITLE {
        title = format!(
            "{}\u{2026}",
            title.chars().take(MAX_TITLE - 1).collect::<String>()
        );
    }
    if links.len() > 1 {
        title = format!("{title} + {} more", links.len() - 1)
    }
    Some(NoteDraft {
        title,
        attachments: links.iter().map(|u| format!("link:{u}")).collect(),
        ..Default::default()
    })
}

/// Files → a draft: the first file's name, "+ N more" when several.
pub fn draft_files(files: &[url::Url]) -> Option<NoteDraft> {
    let first = files.first()?;
    let name = first
        .path_segments()
        .and_then(|mut s| s.next_back().map(str::to_string))
        .unwrap_or_else(|| first.path().to_string());
    let mut title = name;
    if files.len() > 1 {
        title = format!("{title} + {} more", files.len() - 1)
    }
    Some(NoteDraft {
        title,
        attachments: files.iter().map(|u| format!("file:{u}")).collect(),
        ..Default::default()
    })
}

/// One note for everything in a drop: files, then links, then text.
pub fn draft_drop(files: &[url::Url], links: &[url::Url], texts: &[String]) -> Option<NoteDraft> {
    let text_links: Vec<url::Url> = texts.iter().filter_map(|t| web_url(t.trim())).collect();
    let plain_texts: Vec<&String> = texts
        .iter()
        .filter(|t| web_url(t.trim()).is_none())
        .collect();
    let mut all_links = links.to_vec();
    for u in text_links {
        if !links.contains(&u) {
            all_links.push(u)
        }
    }
    let mut result = draft_files(files)
        .or_else(|| draft_links(&all_links))
        .or_else(|| plain_texts.iter().find_map(|t| draft_text(t)))?;
    if !files.is_empty() {
        result
            .attachments
            .extend(all_links.iter().map(|u| format!("link:{u}")));
    }
    let nonempty: Vec<String> = plain_texts
        .iter()
        .map(|t| t.trim().to_string())
        .filter(|t| !t.is_empty())
        .collect();
    let remaining: Vec<String> = if !files.is_empty() || !all_links.is_empty() {
        nonempty
    } else {
        nonempty.into_iter().skip(1).collect()
    };
    result.body = std::iter::once(result.body)
        .chain(remaining)
        .filter(|b| !b.is_empty())
        .collect::<Vec<_>>()
        .join("\n\n");
    Some(result)
}
