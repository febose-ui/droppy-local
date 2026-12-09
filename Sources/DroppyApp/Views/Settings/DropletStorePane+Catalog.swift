import SwiftUI

enum DropletCatalog {
    private static func c(_ a: String, _ b: String) -> [Color] { [Color(hex: a), Color(hex: b)] }
    private static let dark = c("#2B2B2E", "#111113")

    static let all: [DropletItem] = [
        .init(name: "OpenRouter Usage", blurb: "How much API credit you have left", symbol: "gauge.with.needle.fill", colors: dark, author: .community("M"), kind: .ai, installs: 38, isNew: true),
        .init(name: "AI Stats", blurb: "Your AI usage on a printed receipt", symbol: "doc.text.fill", colors: dark, author: .community("B"), kind: .widget, installs: 92, isNew: true),
        .init(name: "Plane Tasks", blurb: "Open Plane issues beside your files", symbol: "paperplane.fill", colors: c("#4FA8E8", "#1D6FB8"), author: .community("M"), kind: .widget, installs: 35, isNew: true),
        .init(name: "Calendar", blurb: "Events and reminders, typed in plain English", symbol: "calendar", colors: c("#FFFFFF", "#D9D9DE"), author: .community("V"), kind: .widget, installs: 4700),
        .init(name: "Notifications", blurb: "Alerts that land in the notch", symbol: "bell.fill", colors: c("#F43F4E", "#A5121F"), author: .community("V"), kind: .utility, installs: 3900),
        .init(name: "Agents", blurb: "Watch your coding agents work", symbol: "cpu.fill", colors: c("#3B3F9E", "#1C1E5C"), author: .droppy, kind: .ai, installs: 3400),
        .init(name: "Apple Music Integration", blurb: "Playback controls for Music", symbol: "music.note", colors: c("#FB5C74", "#E11D48"), author: .droppy, kind: .media, installs: 3300),
        .init(name: "Weather", blurb: "The forecast at a glance", symbol: "cloud.sun.fill", colors: c("#4FA8E8", "#2563EB"), author: .droppy, kind: .widget, installs: 2700),
        .init(name: "Spotify Integration", blurb: "Control Spotify from the notch", symbol: "waveform", colors: c("#1ED760", "#128A3E"), author: .droppy, kind: .media, installs: 2600),
        .init(name: "Camera", blurb: "A mirror in the notch", symbol: "video.fill", colors: c("#5BE584", "#16A34A"), author: .droppy, kind: .capture, installs: 2000),
        .init(name: "Meetings", blurb: "Mute and share without leaving your work", symbol: "phone.fill", colors: c("#5BE584", "#16A34A"), author: .community("A"), kind: .widget, installs: 2000),
        .init(name: "Mac Duo", blurb: "Lid-open sounds and animation", symbol: "book.fill", colors: dark, author: .droppy, kind: .utility, installs: 1900),
        .init(name: "Thunderstorm", blurb: "A launcher to replace Spotlight", symbol: "cloud.bolt.fill", colors: dark, author: .droppy, kind: .widget, installs: 1700),
        .init(name: "Audio Control", blurb: "A volume slider for every app", symbol: "slider.vertical.3", colors: c("#FB923C", "#C2410C"), author: .droppy, kind: .media, installs: 1700, isInstalled: true),
        .init(name: "Lyrics", blurb: "Words in time with the song", symbol: "quote.bubble.fill", colors: dark, author: .droppy, kind: .media, installs: 1700),
        .init(name: "Element Capture", blurb: "Grab and annotate any part of the screen", symbol: "viewfinder", colors: dark, author: .droppy, kind: .capture, installs: 1700),
        .init(name: "Notes", blurb: "Jot things down right at the notch", symbol: "note.text", colors: c("#FFF3B0", "#F5F5F7"), author: .droppy, kind: .widget, installs: 1600),
        .init(name: "Thaw", blurb: "Tidy away menu bar icons", symbol: "cube.fill", colors: c(DroppyUI.cautionHex, "#EA8A0B"), author: .community("T"), kind: .utility, installs: 1600),
        .init(name: "High Alert", blurb: "Stop your Mac from sleeping", symbol: "cup.and.saucer.fill", colors: dark, author: .community("V"), kind: .utility, installs: 1400),
        .init(name: "Termi-Notch", blurb: "A tabbed shell at the top of the screen", symbol: "terminal.fill", colors: dark, author: .droppy, kind: .widget, installs: 1300),
        .init(name: "DropClip", blurb: "Highlight text and do something with it", symbol: "text.cursor", colors: c("#FFFFFF", "#E5E5EA"), author: .community("D"), kind: .widget, installs: 1100),
        .init(name: "Mechey", blurb: "Typewriter sounds for your keyboard", symbol: "keyboard.fill", colors: dark, author: .droppy, kind: .utility, installs: 1100),
        .init(name: "LocalSend", blurb: "Send files nearby, with no account", symbol: "dot.radiowaves.left.and.right", colors: dark, author: .droppy, kind: .files, installs: 990),
        .init(name: "OCR", blurb: "Turn images and PDFs into text", symbol: "text.viewfinder", colors: c("#FACC15", "#EAB308"), author: .droppy, kind: .capture, installs: 982),
        .init(name: "Obsidian", blurb: "Your notes vault, one click away", symbol: "diamond.fill", colors: dark, author: .droppy, kind: .widget, installs: 937),
        .init(name: "LiquidMouse", blurb: "Smoother scrolling for external mice", symbol: "computermouse.fill", colors: dark, author: .droppy, kind: .utility, installs: 929),
        .init(name: "Window Snap", blurb: "Arrange windows from the keyboard", symbol: "rectangle.split.2x2.fill", colors: dark, author: .droppy, kind: .utility, installs: 921),
        .init(name: "AI Background Removal", blurb: "Lift subjects off their background", symbol: "person.crop.rectangle.fill", colors: dark, author: .droppy, kind: .ai, installs: 856),
        .init(name: "DockDoor", blurb: "Window previews from the Dock", symbol: "dock.rectangle", colors: c("#BFE3F5", "#F5D9A8"), author: .community("E"), kind: .utility, installs: 835),
        .init(name: "Video Target Size", blurb: "Shrink a video to a file size", symbol: "video.fill", colors: c("#4FA8E8", "#2563EB"), author: .droppy, kind: .files, installs: 822),
        .init(name: "Teleprompter", blurb: "Scrolling script beside your webcam", symbol: "text.alignleft", colors: dark, author: .community("J"), kind: .widget, installs: 692),
        .init(name: "Droppy Cloud", blurb: "Share links that tidy themselves up", symbol: "cloud.fill", colors: dark, author: .droppy, kind: .files, installs: 688),
        .init(name: "Voice Transcribe", blurb: "Turn speech into text", symbol: "waveform", colors: dark, author: .droppy, kind: .ai, installs: 597),
        .init(name: "Finder Services", blurb: "Droppy in the Finder context menu", symbol: "face.smiling.inverse", colors: c("#6BC5FF", "#1B7BE8"), author: .droppy, kind: .files, installs: 585),
        .init(name: "Ring", blurb: "A radial menu on one shortcut", symbol: "circle.circle.fill", colors: c("#3B3BF0", "#2020B8"), author: .droppy, kind: .widget, installs: 538),
        .init(name: "Emoji Picker", blurb: "Find an emoji without the mouse", symbol: "face.smiling.fill", colors: dark, author: .droppy, kind: .utility, installs: 448),
        .init(name: "Kaset YouTube Music", blurb: "Control playback in Kaset", symbol: "play.circle.fill", colors: dark, author: .droppy, kind: .media, installs: 410),
        .init(name: "PDF Compress", blurb: "Make PDFs much smaller", symbol: "doc.fill", colors: dark, author: .droppy, kind: .files, installs: 362),
        .init(name: "Batteries", blurb: "Charge levels for all your devices", symbol: "battery.75percent", colors: dark, author: .community("A"), kind: .utility, installs: 241),
        .init(name: "Fringe", blurb: "Trackpad edge swipes for volume and light", symbol: "hand.point.up.left.fill", colors: dark, author: .community("D"), kind: .utility, installs: 175),
        .init(name: "Converter", blurb: "Change one file format to another", symbol: "arrow.left.arrow.right", colors: c("#1F3B30", "#0F1F19"), author: .droppy, kind: .files, installs: 130, isInstalled: true),
        .init(name: "Alfred Workflow", blurb: "Send files from Alfred", symbol: "magnifyingglass", colors: dark, author: .droppy, kind: .widget, installs: 113),
        .init(name: "Sales", blurb: "Today’s takings at the top of the screen", symbol: "chart.bar.xaxis", colors: c("#FFFFFF", "#E5E5EA"), author: .community("D"), kind: .widget, installs: 104),
        .init(name: "Devly", blurb: "Developer utilities close at hand", symbol: "gearshape.fill", colors: c("#4F8DF7", "#2563EB"), author: .community("A"), kind: .widget, installs: 79),
        .init(name: "Breather", blurb: "Reminders to rest your eyes and stretch", symbol: "leaf.fill", colors: dark, author: .community("A"), kind: .widget, installs: 78),
        .init(name: "Timer", blurb: "Focus and break countdowns", symbol: "timer", colors: dark, author: .droppy, kind: .utility, installs: 64),
        .init(name: "Calculator", blurb: "A safe calculator that never runs code", symbol: "equal.circle.fill", colors: dark, author: .droppy, kind: .utility, installs: 52),
        .init(name: "Translate", blurb: "On-device translation", symbol: "character.bubble.fill", colors: dark, author: .droppy, kind: .utility, installs: 47),
        .init(name: "Cleaner", blurb: "See what Droppy caches and clear it", symbol: "trash", colors: dark, author: .droppy, kind: .utility, installs: 41),
        .init(name: "Pixpaw", blurb: "A tiny desktop pet that chats", symbol: "pawprint.fill", colors: dark, author: .community("J"), kind: .utility, installs: 71),
        .init(name: "Stocks & Crypto", blurb: "Market prices from around the world", symbol: "chart.line.uptrend.xyaxis", colors: dark, author: .community("A"), kind: .widget, installs: 31),
    ]

    static func compact(_ count: Int) -> String {
        guard count >= 1000 else { return "\(count)" }
        return (Double(count) / 1000).formatted(.number.precision(.fractionLength(0...1))) + "K"
    }
}
