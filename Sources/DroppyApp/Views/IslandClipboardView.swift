import SwiftUI
import UniformTypeIdentifiers

/// The Clips tab: copy history and files on one card. Drop files anywhere on the
/// page or pick them with +. Tap a clip to copy it again, and drag a file clip out
/// to another app. Files are kept by path; one that has since moved shows as Missing.
struct IslandClipboardView: View {
    @ObservedObject var clipboard: ClipboardService
    let island: IslandState
    var onBack: (() -> Void)?

    @State private var copiedID: UUID?
    @State private var isDropTargeted = false
    @FocusState private var searchFocused: Bool
    @AppStorage("settings.clipboard.layout") private var layout = "New clipboard"
    @AppStorage("settings.clipboard.showFilters") private var showFilters = false
    @AppStorage("settings.clipboard.showTitles") private var showTitles = true
    @AppStorage("settings.clipboard.showSource") private var showSource = true
    @AppStorage("settings.clipboard.tags") private var showTags = true
    @AppStorage("settings.clipboard.autoFocus") private var autoFocus = false

    private static let tint = Color(hex: 0x06B6D4)

    init(clipboard: ClipboardService, island: IslandState, onBack: (() -> Void)? = nil) {
        _clipboard = ObservedObject(wrappedValue: clipboard)
        self.island = island
        self.onBack = onBack
    }

    var body: some View {
        IslandPageTemplate(
            icon: "doc.on.clipboard.fill",
            iconTint: Self.tint,
            title: "Clips",
            subtitle: clipboard.isPaused
                ? "Paused \u{00B7} new copies are not recorded"
                : "\(clipboard.items.count) items \u{00B7} Kept across restarts",
            trailingHeader: { headerControls },
            card: { cardContent }
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: acceptDrop)
        .overlay {
            if isDropTargeted { dropHint }
        }
        .onChange(of: searchFocused) { _, focused in
            island.isEditingText = focused
            island.lastInteraction = Date()
        }
        .onAppear {
            guard autoFocus else { return }
            island.makeKey()
            searchFocused = true
        }
        .onDisappear { island.isEditingText = false }
        .animation(.spring(response: SettingsKey.springResponse(forKey: "settings.clipboard.animationSpeed"), dampingFraction: 0.85), value: clipboard.filteredItems.map(\.id))
    }

    // MARK: Header

    private var headerControls: some View {
        HStack(spacing: 6) {
            if let onBack {
                headerButton("chevron.left", tint: Color.white.opacity(0.8), help: "Back") { onBack() }
            }
            headerButton("plus", tint: Self.tint, help: "Add files to Clips", action: chooseFiles)
            headerButton(
                clipboard.isPaused ? "play.fill" : "pause.fill",
                tint: clipboard.isPaused ? DroppyUI.amber : DroppyUI.textTertiary,
                help: clipboard.isPaused ? "Resume clipboard history" : "Pause clipboard tracking"
            ) {
                clipboard.isPaused.toggle()
            }
            headerButton("trash", tint: DroppyUI.textTertiary, help: "Clear history (pinned clips stay)") {
                clipboard.clearAll()
            }
        }
    }

    private func headerButton(
        _ symbol: String, tint: Color, help: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .background(Color.white.opacity(0.06), in: Circle())
        }
        .buttonStyle(DroppyPressStyle())
        .help(help)
    }

    // MARK: Card

    private var cardContent: some View {
        VStack(spacing: 8) {
            searchField
            if showFilters { filterPills }
            if clipboard.items.isEmpty {
                emptyState
            } else if clipboard.filteredItems.isEmpty {
                EmptyState(icon: "magnifyingglass", title: "No matching clips", subtitle: "Try another search or filter")
            } else if layout == "New clipboard" {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(clipboard.filteredItems) { clipCard($0) }
                    }
                    .padding(2)
                }
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 4) {
                        ForEach(clipboard.filteredItems) { item in
                            clipRow(item)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 9))
                .foregroundStyle(DroppyUI.textTertiary)
            TextField("Search clips", text: $clipboard.searchQuery)
                .textFieldStyle(.plain)
                .font(DroppyUI.font(9.5))
                .foregroundStyle(.white)
                .focused($searchFocused)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.white.opacity(searchFocused ? 0.08 : 0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Self.tint.opacity(searchFocused ? 0.5 : 0), lineWidth: 1)
        }
        .animation(.easeOut(duration: 0.15), value: searchFocused)
    }

    private var filterPills: some View {
        HStack(spacing: 6) {
            ForEach(ClipboardItemType.allCases, id: \.self) { type in
                let isSelected = clipboard.selectedFilter == type
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                        clipboard.selectedFilter = type
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(type.rawValue.capitalized)
                            .font(DroppyUI.font(8.5, isSelected ? .bold : .medium))
                        Text("\(clipboard.count(for: type))")
                            .font(DroppyUI.font(7.5, .bold))
                            .foregroundStyle(isSelected ? .black.opacity(0.7) : DroppyUI.textTertiary)
                    }
                    .foregroundStyle(isSelected ? .black : .white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(isSelected ? Color.white : Color.white.opacity(0.06), in: Capsule())
                }
                .buttonStyle(DroppyPressStyle())
            }
            Spacer()
        }
    }

    private var emptyState: some View {
        VStack(spacing: 7) {
            Spacer(minLength: 0)
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(DroppyUI.textTertiary)
            Text("Nothing here yet")
                .font(DroppyUI.font(11, .semibold))
                .foregroundStyle(.white)
            Text("Copy text or an image, or drop files on this page")
                .font(DroppyUI.font(9))
                .foregroundStyle(DroppyUI.textTertiary)
            Button(action: chooseFiles) {
                Text("Choose files…")
                    .font(DroppyUI.font(9, .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Self.tint, in: Capsule())
            }
            .buttonStyle(DroppyPressStyle())
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var dropHint: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(Self.tint, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            .background(
                Color.black.opacity(0.55),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay {
                VStack(spacing: 6) {
                    Image(systemName: "arrow.down.doc.fill")
                        .font(.system(size: 18, weight: .semibold))
                    Text("Drop to add to Clips")
                        .font(DroppyUI.font(10, .semibold))
                }
                .foregroundStyle(Self.tint)
            }
            .padding(4)
            .allowsHitTesting(false)
    }

    // MARK: Cards

    /// The "New clipboard" layout, after Droppy's cards: what it is and how long
    /// ago along the top, the clip itself in the middle, one fact at the foot.
    private func clipCard(_ item: ClipboardItem) -> some View {
        let missing = clipboard.isMissing(item)
        let copied = copiedID == item.id
        let kind = ClipKind.of(item)
        let image = kind == .image && !missing ? NSImage(contentsOfFile: item.text) : nil
        let swatch = kind.swatch
        // Chips sit on a picture or a colour as white pills, as Droppy's do.
        let onArt = image != nil || swatch != nil
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        return ZStack {
            cardPreview(item, kind: kind, missing: missing, image: image)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(height: 108)
        .background(swatch.map { Color(nsColor: $0) } ?? Color(hex: "#1A1A1A"), in: shape)
        .overlay(alignment: .bottom) {
            cardFooter(item, kind: kind, missing: missing, copied: copied, image: image, swatch: swatch)
        }
        .overlay(alignment: .top) { cardHeader(item, kind: kind, onArt: onArt) }
        .overlay {
            shape.strokeBorder(copied ? .white.opacity(0.9) : .white.opacity(item.isPinned ? 0.34 : 0.1), lineWidth: copied ? 2 : 1)
        }
        .clipShape(shape)
        .contentShape(shape)
        .onTapGesture { copy(item) }
        .onDrag { dragProvider(for: item) }
        .contextMenu { clipMenu(item) }
        .help(item.text)
    }

    private func cardHeader(_ item: ClipboardItem, kind: ClipKind, onArt: Bool) -> some View {
        let ink: Color = onArt ? .black : .white
        let fill: Color = onArt ? .white.opacity(0.92) : .white.opacity(0.1)
        return HStack(spacing: 3) {
            if showTitles || (showTags && item.tag != nil) {
                HStack(spacing: 3) {
                    if showSource, let icon = sourceIcon(item) {
                        Image(nsImage: icon).resizable().frame(width: 11, height: 11)
                    }
                    Text(showTags ? (item.tag ?? kind.label) : kind.label)
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(ink)
                    Text("\u{00B7} \(ClipKind.ago(item.date))")
                        .font(.system(size: 8.5))
                        .foregroundStyle(ink.opacity(0.55))
                }
                .lineLimit(1)
                .padding(.horizontal, 5)
                .frame(height: 17)
                .background(fill, in: Capsule())
            }
            Spacer(minLength: 0)
            if item.isStarred {
                Image(systemName: "star.fill").font(.system(size: 7.5)).foregroundStyle(DroppyUI.amber)
            }
            if item.isPinned {
                Image(systemName: "pin.fill").font(.system(size: 7.5)).foregroundStyle(onArt ? .black.opacity(0.7) : .white)
            }
            Menu { clipMenu(item) } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(ink.opacity(0.8))
                    .frame(width: 20, height: 17)
                    .background(fill, in: Capsule())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(5)
    }

    @ViewBuilder
    private func cardPreview(_ item: ClipboardItem, kind: ClipKind, missing: Bool, image: NSImage?) -> some View {
        if missing {
            Text(item.previewText)
                .font(DroppyUI.font(9.5, .medium))
                .foregroundStyle(DroppyUI.textTertiary)
                .lineLimit(2)
                .padding(.horizontal, 8)
                .padding(.top, 28)
        } else {
            switch kind {
            case .image:
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                }
            case .file:
                Image(nsImage: NSWorkspace.shared.icon(forFile: item.text))
                    .resizable()
                    .frame(width: 34, height: 34)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.top, 6)
            case .link:
                Image(systemName: "link")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Color(hex: "#3B5BFF"), in: Circle())
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.top, 6)
            case .color(let hex):
                Text(hex)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(kind.swatchInk)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.top, 6)
            case .text, .code:
                Text(item.previewText)
                    .font(kind == .code ? Font.system(size: 9, design: .monospaced) : DroppyUI.font(9.5, .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.top, 28)
                    .padding(.bottom, 20)
            }
        }
    }

    @ViewBuilder
    private func cardFooter(_ item: ClipboardItem, kind: ClipKind, missing: Bool, copied: Bool, image: NSImage?, swatch: NSColor?) -> some View {
        let ink: Color = swatch != nil ? kind.swatchInk.opacity(0.7) : .white.opacity(0.55)
        Group {
            if copied {
                footerPill("Copied", strong: true)
            } else if missing {
                Text("Missing").foregroundStyle(DroppyUI.amber)
            } else if kind == .image {
                if let size = image.flatMap(ClipKind.pixelSize) { footerPill("\(size.width) \u{00D7} \(size.height)", strong: false) }
            } else if kind == .file {
                HStack(spacing: 6) {
                    Text((item.text as NSString).lastPathComponent).truncationMode(.middle)
                    Spacer(minLength: 0)
                    Text(ClipKind.fileKind(item.text))
                }
                .foregroundStyle(ink)
            } else {
                Text(kind.footnote(for: item.text))
                    .truncationMode(.middle)
                    .foregroundStyle(ink)
                    .frame(maxWidth: .infinity, alignment: kind == .link ? .leading : .center)
            }
        }
        .font(.system(size: 8.5, weight: .medium))
        .lineLimit(1)
        .padding(.horizontal, 8)
        .padding(.bottom, 6)
    }

    private func footerPill(_ text: String, strong: Bool) -> some View {
        Text(text)
            .font(.system(size: 8.5, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .frame(height: 15)
            .background(strong ? AnyShapeStyle(Self.tint) : AnyShapeStyle(Color.black.opacity(0.55)), in: Capsule())
    }

    private func sourceIcon(_ item: ClipboardItem) -> NSImage? {
        guard let id = item.sourceBundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    @ViewBuilder
    private func clipMenu(_ item: ClipboardItem) -> some View {
        Button(item.isPinned ? "Unpin" : "Pin") { clipboard.togglePin(item) }
        Button(item.isStarred ? "Remove from Favorites" : "Add to Favorites") { clipboard.toggleStar(item) }
        if showTags {
            Menu("Tag") {
                ForEach(ClipboardService.tags, id: \.self) { tag in
                    Button(tag) { clipboard.setTag(tag, on: item) }
                }
                if item.tag != nil {
                    Divider()
                    Button("Remove Tag") { clipboard.setTag(nil, on: item) }
                }
            }
        }
        Divider()
        Button("Remove", role: .destructive) { clipboard.removeItem(item) }
    }

    // MARK: Rows

    private func clipRow(_ item: ClipboardItem) -> some View {
        let missing = clipboard.isMissing(item)
        let copied = copiedID == item.id

        return HStack(spacing: 8) {
            Image(systemName: iconName(for: item))
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(item.isPinned ? Self.tint : DroppyUI.textTertiary)
                .frame(width: 14)

            Text(item.previewText)
                .font(item.type == .code ? Font.system(size: 9, design: .monospaced) : DroppyUI.font(9.5))
                .foregroundStyle(missing ? DroppyUI.textTertiary : Color.white.opacity(0.9))
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 6)

            if missing {
                TagPill(text: "Missing", tint: DroppyUI.amber)
            }
            if showTags, let tag = item.tag {
                TagPill(text: tag, tint: Self.tint)
            }
            if showSource, let icon = sourceIcon(item) {
                Image(nsImage: icon).resizable().frame(width: 13, height: 13)
            }

            Text(copied ? "Copied" : item.timeFormatted)
                .font(DroppyUI.font(7.5, copied ? .bold : .medium))
                .foregroundStyle(copied ? Self.tint : DroppyUI.textTertiary)

            rowButton(
                item.isPinned ? "pin.fill" : "pin",
                tint: item.isPinned ? Self.tint : DroppyUI.textTertiary,
                help: item.isPinned ? "Unpin" : "Pin"
            ) {
                clipboard.togglePin(item)
            }

            rowButton("xmark", tint: DroppyUI.textTertiary, help: "Remove") {
                clipboard.removeItem(item)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .modifier(HoverRowStyle(base: item.isPinned ? 0.07 : 0.035))
        .contentShape(Rectangle())
        .onTapGesture { copy(item) }
        .onDrag { dragProvider(for: item) }
        .contextMenu { clipMenu(item) }
        .help(item.text)
    }

    private func rowButton(_ symbol: String, tint: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
        .help(help)
    }

    private func iconName(for item: ClipboardItem) -> String {
        switch item.type {
        case .images: return "photo"
        case .files: return "doc"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .all: return item.text.hasPrefix("http") ? "link" : "text.alignleft"
        }
    }

    private func dragProvider(for item: ClipboardItem) -> NSItemProvider {
        switch item.type {
        case .files, .images:
            return NSItemProvider(contentsOf: URL(fileURLWithPath: item.text)) ?? NSItemProvider()
        case .all, .code:
            return NSItemProvider(object: item.text as NSString)
        }
    }

    // MARK: Actions

    /// Copies the clip and flashes "Copied" on its row. A missing file can't be copied.
    private func copy(_ item: ClipboardItem) {
        guard !clipboard.isMissing(item) else { return }
        clipboard.copyToClipboard(item)
        withAnimation(.easeOut(duration: 0.12)) { copiedID = item.id }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.2))
            guard copiedID == item.id else { return }
            withAnimation(.easeOut(duration: 0.12)) { copiedID = nil }
        }
    }

    /// Files dropped anywhere on the page become clips. Other kinds of drop are refused.
    private func acceptDrop(_ providers: [NSItemProvider]) -> Bool {
        let service = clipboard
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }
        for provider in fileProviders {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in service.addFiles([url]) }
            }
        }
        return true
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.prompt = "Add to Clips"
        // The island sits above modal panels, so lift the picker over it.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        NSApp.activate()
        guard panel.runModal() == .OK else { return }
        clipboard.addFiles(panel.urls)
    }
}

/// What a clip is, as its card names it. Links and colours are plain text to
/// the history, so they are told apart here from what the text looks like.
enum ClipKind: Equatable {
    case text, code, link, image, file
    case color(hex: String)

    static func of(_ item: ClipboardItem) -> ClipKind {
        switch item.type {
        case .images: return .image
        case .files: return .file
        case .code: return .code
        case .all:
            let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let hex = normalizedHex(text) { return .color(hex: hex) }
            if isLink(text) { return .link }
            return .text
        }
    }

    var label: String {
        switch self {
        case .text: "Text"
        case .code: "Code"
        case .link: "Link"
        case .image: "Image"
        case .file: "File"
        case .color: "Color"
        }
    }

    /// `#abc` and `#AABBCC` both come back as `#AABBCC`; anything else is nil.
    static func normalizedHex(_ text: String) -> String? {
        guard text.hasPrefix("#") else { return nil }
        let digits = text.dropFirst()
        guard digits.count == 3 || digits.count == 6, digits.allSatisfy(\.isHexDigit) else { return nil }
        let full = digits.count == 3 ? digits.map { "\($0)\($0)" }.joined() : String(digits)
        return "#" + full.uppercased()
    }

    /// One web address and nothing else.
    static func isLink(_ text: String) -> Bool {
        guard !text.contains(where: \.isWhitespace), let url = URL(string: text),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        return url.host?.isEmpty == false
    }

    var swatch: NSColor? {
        if case .color(let hex) = self { return NSColor(hex: hex) }
        return nil
    }

    /// Dark text on a light colour, white on a dark one.
    var swatchInk: Color {
        guard let c = swatch?.usingColorSpace(.sRGB) else { return .white }
        let brightness = 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent
        return brightness > 0.6 ? .black.opacity(0.85) : .white
    }

    /// The fact at the foot of a text, code, link or colour card.
    func footnote(for text: String) -> String {
        switch self {
        case .color:
            guard let c = swatch?.usingColorSpace(.sRGB) else { return "" }
            func part(_ v: CGFloat) -> Int { Int((v * 255).rounded()) }
            return "RGB \(part(c.redComponent)), \(part(c.greenComponent)), \(part(c.blueComponent))"
        case .link:
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        case .code:
            let lines = text.split(whereSeparator: \.isNewline).count
            return lines == 1 ? "1 line" : "\(lines) lines"
        default:
            return text.count == 1 ? "1 character" : "\(text.count) characters"
        }
    }

    static func fileKind(_ path: String) -> String {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue { return "Folder" }
        let ext = (path as NSString).pathExtension
        return ext.isEmpty ? "File" : ext.uppercased()
    }

    static func pixelSize(_ image: NSImage) -> (width: Int, height: Int)? {
        guard let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 else { return nil }
        return (rep.pixelsWide, rep.pixelsHigh)
    }

    /// "Just now", "2 min. ago", "3 hr. ago", then days.
    static func ago(_ date: Date, now: Date = Date()) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "Just now" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min. ago" }
        if seconds < 86400 { return "\(Int(seconds / 3600)) hr. ago" }
        let days = Int(seconds / 86400)
        return days == 1 ? "Yesterday" : "\(days) days ago"
    }
}
