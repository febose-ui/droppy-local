import AppKit
import os
import UniformTypeIdentifiers

/// Turns what's dropped or saved into a note: text (first line is the title,
/// the rest the body), links (kept as link attachments) and files (kept by
/// bookmark). One drop makes one note.
enum NoteCapture {
    struct Draft: Equatable {
        var title: String
        var body = ""
        var attachments: [NoteAttachment] = []
    }

    static let maxTitle = 80

    static func draft(text: String) -> Draft? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = webURL(trimmed) { return draft(links: [url]) }
        var lines = trimmed.components(separatedBy: .newlines)
        let first = lines.removeFirst().trimmingCharacters(in: .whitespaces)
        var title = first
        var rest = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if title.count > maxTitle {
            // Cut at a word and keep the whole line in the body.
            let cut = title.prefix(maxTitle)
            title = (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)) + "\u{2026}"
            rest = rest.isEmpty ? first : first + "\n" + rest
        }
        return Draft(title: title, body: rest)
    }

    static func draft(links: [URL]) -> Draft? {
        guard let first = links.first else { return nil }
        var title = (first.host() ?? first.absoluteString).replacingOccurrences(of: "www.", with: "")
        let path = first.path().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !path.isEmpty { title += "/" + path }
        if title.count > maxTitle { title = String(title.prefix(maxTitle - 1)) + "\u{2026}" }
        if links.count > 1 { title += " + \(links.count - 1) more" }
        return Draft(title: title, attachments: links.map(NoteAttachment.link))
    }

    static func draft(files: [URL]) -> Draft? {
        guard let first = files.first else { return nil }
        let title = first.lastPathComponent + (files.count > 1 ? " + \(files.count - 1) more" : "")
        return Draft(title: title, attachments: files.map(NoteAttachment.file))
    }

    /// One note for everything in a drop: files, then links, then text.
    static func draft(files: [URL], links: [URL], texts: [String]) -> Draft? {
        let textLinks = texts.compactMap { webURL($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let plainTexts = texts.filter { webURL($0.trimmingCharacters(in: .whitespacesAndNewlines)) == nil }
        let allLinks = links + textLinks.filter { !links.contains($0) }
        guard var result = draft(files: files) ?? draft(links: allLinks) ?? plainTexts.lazy.compactMap({ draft(text: $0) }).first else { return nil }
        if !files.isEmpty { result.attachments += allLinks.map(NoteAttachment.link) }
        let nonempty = plainTexts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let remaining = !files.isEmpty || !allLinks.isEmpty ? nonempty : Array(nonempty.dropFirst())
        result.body = ([result.body] + remaining).filter { !$0.isEmpty }.joined(separator: "\n\n")
        return result
    }

    /// A lone http(s) link, with nothing else around it.
    static func webURL(_ text: String) -> URL? {
        guard !text.contains(where: \.isWhitespace), let url = URL(string: text),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", url.host() != nil else { return nil }
        return url
    }

    /// The kinds a drop on Notes can carry.
    static let dropTypes: [UTType] = [.fileURL, .url, .plainText]

    /// Reads a drop's items (files, links, text) and hands back one draft on the main actor.
    static func load(_ providers: [NSItemProvider], completion: @escaping @MainActor (Draft?) -> Void) {
        struct LoadState {
            var files: [URL?]
            var links: [URL?]
            var texts: [String?]
        }
        let group = DispatchGroup()
        // The draft completion crosses DispatchGroup's sendable notify block,
        // but is dereferenced only after the explicit main-actor hop below.
        let completionBox = UncheckedSendableBox(completion)
        let state = OSAllocatedUnfairLock(initialState: LoadState(
            files: [URL?](repeating: nil, count: providers.count),
            links: [URL?](repeating: nil, count: providers.count),
            texts: [String?](repeating: nil, count: providers.count)
        ))
        for (index, provider) in providers.enumerated() {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                group.enter()
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url, url.isFileURL { state.withLock { $0.files[index] = url } }
                    group.leave()
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                group.enter()
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url {
                        state.withLock { if url.isFileURL { $0.files[index] = url } else { $0.links[index] = url } }
                    }
                    group.leave()
                }
            } else if provider.canLoadObject(ofClass: String.self) {
                group.enter()
                _ = provider.loadObject(ofClass: String.self) { text, _ in
                    if let text { state.withLock { $0.texts[index] = text } }
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) {
            let result = state.withLock {
                draft(files: $0.files.compactMap { $0 }, links: $0.links.compactMap { $0 }, texts: $0.texts.compactMap { $0 })
            }
            onMain { completionBox.value(result) }
        }
    }

    /// A Clips entry as a note: its files, or its text. Nil for a file clip
    /// whose files aren't all still the ones copied, so a note never
    /// bookmarks a replacement.
    static func draft(clip: ClipboardItem) -> Draft? {
        if !clip.fileURLs.isEmpty {
            guard let files = clip.verifiedFileURLs else { return nil }
            return draft(files: files)
        }
        return draft(text: clip.text)
    }
}

extension DroppyStore {
    @discardableResult
    func addNote(_ draft: NoteCapture.Draft) -> IslandNote {
        addNote(text: draft.title, body: draft.body, attachments: draft.attachments)
    }
}
