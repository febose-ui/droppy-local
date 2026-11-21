import AppKit
import Foundation

struct EmojiEntry: Identifiable, Hashable, Sendable {
    let emoji: String
    let name: String
    let keywords: String
    var id: String { emoji }
}

enum SkinTone: String, CaseIterable, Hashable, Sendable {
    case light, mediumLight, medium, mediumDark, dark

    var modifier: String {
        switch self {
        case .light: "\u{1F3FB}"
        case .mediumLight: "\u{1F3FC}"
        case .medium: "\u{1F3FD}"
        case .mediumDark: "\u{1F3FE}"
        case .dark: "\u{1F3FF}"
        }
    }

    var label: String {
        switch self {
        case .light: L10n.s("Light")
        case .mediumLight: L10n.s("Medium light")
        case .medium: L10n.s("Medium")
        case .mediumDark: L10n.s("Medium dark")
        case .dark: L10n.s("Dark")
        }
    }
}

/// A local catalog. No network, no downloading of code or assets. Skin tones
/// are applied to the entries that support them (people and hand gestures).
enum EmojiCatalog {
    static let all: [EmojiEntry] = [
        .init(emoji: "😀", name: "grinning face", keywords: "happy smile smileys"),
        .init(emoji: "😃", name: "smiling face", keywords: "happy joy smileys"),
        .init(emoji: "😄", name: "smiling face with smiling eyes", keywords: "happy laugh smileys"),
        .init(emoji: "😁", name: "beaming face", keywords: "happy grin smileys"),
        .init(emoji: "😅", name: "grinning face with sweat", keywords: "relief nervous smileys"),
        .init(emoji: "😂", name: "face with tears of joy", keywords: "laugh cry lmao smileys"),
        .init(emoji: "🙂", name: "slightly smiling face", keywords: "smile smileys"),
        .init(emoji: "😉", name: "winking face", keywords: "wink flirt smileys"),
        .init(emoji: "😊", name: "smiling face with smiling eyes", keywords: "blush shy smileys"),
        .init(emoji: "😍", name: "smiling face with heart eyes", keywords: "love crush smileys"),
        .init(emoji: "😘", name: "face blowing a kiss", keywords: "kiss love smileys"),
        .init(emoji: "😎", name: "smiling face with sunglasses", keywords: "cool sunglasses smileys"),
        .init(emoji: "🤩", name: "star struck", keywords: "wow star smileys"),
        .init(emoji: "🥳", name: "partying face", keywords: "party celebrate smileys"),
        .init(emoji: "😴", name: "sleeping face", keywords: "sleep tired zzz smileys"),
        .init(emoji: "🤔", name: "thinking face", keywords: "think ponder smileys"),
        .init(emoji: "😭", name: "loudly crying face", keywords: "cry sad tears smileys"),
        .init(emoji: "😡", name: "enraged face", keywords: "angry mad smileys"),
        .init(emoji: "🥰", name: "smiling face with hearts", keywords: "love smileys"),
        .init(emoji: "👍", name: "thumbs up", keywords: "yes ok approve hand good"),
        .init(emoji: "👎", name: "thumbs down", keywords: "no bad disapprove hand"),
        .init(emoji: "👏", name: "clapping hands", keywords: "clap applause hand"),
        .init(emoji: "🙌", name: "raising hands", keywords: "celebrate praise hand"),
        .init(emoji: "🤝", name: "handshake", keywords: "deal agree hand"),
        .init(emoji: "🙏", name: "folded hands", keywords: "thanks please pray hand"),
        .init(emoji: "✌️", name: "victory hand", keywords: "peace v hand"),
        .init(emoji: "👋", name: "waving hand", keywords: "hello goodbye hand wave"),
        .init(emoji: "💪", name: "flexed biceps", keywords: "strong muscle hand"),
        .init(emoji: "🧠", name: "brain", keywords: "think smart mind body"),
        .init(emoji: "❤️", name: "red heart", keywords: "love heart red"),
        .init(emoji: "🧡", name: "orange heart", keywords: "love heart orange"),
        .init(emoji: "💛", name: "yellow heart", keywords: "love heart yellow"),
        .init(emoji: "💚", name: "green heart", keywords: "love heart green"),
        .init(emoji: "💙", name: "blue heart", keywords: "love heart blue"),
        .init(emoji: "💜", name: "purple heart", keywords: "love heart purple"),
        .init(emoji: "✨", name: "sparkles", keywords: "shine magic star"),
        .init(emoji: "🔥", name: "fire", keywords: "hot lit flame"),
        .init(emoji: "🎉", name: "party popper", keywords: "celebrate party"),
        .init(emoji: "✅", name: "check mark", keywords: "done yes tick"),
        .init(emoji: "❌", name: "cross mark", keywords: "no wrong x"),
        .init(emoji: "⚠️", name: "warning", keywords: "careful alert"),
        .init(emoji: "💡", name: "light bulb", keywords: "idea tip light"),
        .init(emoji: "🚀", name: "rocket", keywords: "launch ship space"),
        .init(emoji: "☕", name: "hot beverage", keywords: "coffee tea drink"),
        .init(emoji: "🍕", name: "pizza", keywords: "food slice"),
        .init(emoji: "🐱", name: "cat face", keywords: "cat pet animal"),
        .init(emoji: "🐶", name: "dog face", keywords: "dog pet animal"),
        .init(emoji: "🌈", name: "rainbow", keywords: "colour sky"),
        .init(emoji: "☀️", name: "sun", keywords: "sunny weather"),
        .init(emoji: "🌙", name: "crescent moon", keywords: "night sleep"),
        .init(emoji: "🎧", name: "headphones", keywords: "music audio listen"),
        .init(emoji: "⌨️", name: "keyboard", keywords: "type computer"),
        .init(emoji: "💻", name: "laptop", keywords: "computer code"),
        .init(emoji: "📌", name: "pushpin", keywords: "pin important"),
        .init(emoji: "🔒", name: "locked", keywords: "lock secure private"),
        .init(emoji: "🔑", name: "key", keywords: "password unlock"),
    ]

    private static let tonedEmoji: Set<String> = [
        "👍", "👎", "👏", "🙌", "🤝", "🙏", "✌️", "👋", "💪",
    ]

    static func supportsSkinTone(_ entry: EmojiEntry) -> Bool {
        tonedEmoji.contains(entry.emoji)
    }

    static func applying(_ tone: SkinTone, to entry: EmojiEntry) -> String {
        supportsSkinTone(entry) ? entry.emoji + tone.modifier : entry.emoji
    }

    /// Folded-case word match over the name, keywords and the glyph itself.
    /// An empty query returns the whole catalog.
    static func search(_ query: String, in entries: [EmojiEntry] = all) -> [EmojiEntry] {
        let words = query.lowercased()
            .split(whereSeparator: { $0 == " " || $0 == "\n" })
            .map(String.init)
        guard !words.isEmpty else { return entries }
        return entries.filter { entry in
            let haystack = "\(entry.name) \(entry.keywords) \(entry.emoji)".lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
    }
}

@MainActor
final class EmojiPickerService: ObservableObject, DropletStartable {
    static let shared = EmojiPickerService()

    let defaults: UserDefaults
    init(defaults: UserDefaults = .droppy) { self.defaults = defaults }

    var isEnabled: Bool { defaults.bool(forKey: DropletKeys.emojiPicker) }

    func start() {}
    func stop() {}
    func settingsChanged() {}

    /// Copies the glyph (with the chosen tone, when supported) to the Droppy
    /// pasteboard. Uses the injected pasteboard so tests never touch the real
    /// clipboard.
    @discardableResult
    func copy(_ entry: EmojiEntry, tone: SkinTone? = nil, pasteboard: NSPasteboard = .droppyClipboard) -> Bool {
        let glyph = tone.map { EmojiCatalog.applying($0, to: entry) } ?? entry.emoji
        pasteboard.clearContents()
        return pasteboard.setString(glyph, forType: .string)
    }
}
