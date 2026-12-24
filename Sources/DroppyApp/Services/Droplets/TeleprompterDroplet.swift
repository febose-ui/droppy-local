import AppKit
import Darwin
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Pure speed maths for the teleprompter. A reader gets about `wordsPerLine`
/// words on a line, so each word advances the text by one line height divided
/// by that count; multiplying by words per second gives points per second.
nonisolated enum TeleprompterMath {
    static let minimumWPM = 30
    static let maximumWPM = 600
    static let defaultWPM = 180
    static let defaultWordsPerLine = 12
    static let defaultLineHeight: Double = 30

    static func clampedWPM(_ value: Double) -> Int {
        let rounded = value.rounded()
        guard rounded.isFinite else { return defaultWPM }
        return Int(min(Double(maximumWPM), max(Double(minimumWPM), rounded)))
    }

    static func wordsPerSecond(_ wordsPerMinute: Int) -> Double {
        Double(max(0, wordsPerMinute)) / 60.0
    }

    static func pointsPerSecond(
        wordsPerMinute: Int,
        wordsPerLine: Int = defaultWordsPerLine,
        lineHeight: Double = defaultLineHeight
    ) -> Double {
        let perLine = Double(max(1, wordsPerLine))
        return wordsPerSecond(wordsPerMinute) / perLine * max(0, lineHeight)
    }

    /// How far the script has scrolled after `seconds` at a steady rate.
    static func offset(
        after seconds: TimeInterval,
        wordsPerMinute: Int,
        wordsPerLine: Int = defaultWordsPerLine,
        lineHeight: Double = defaultLineHeight
    ) -> Double {
        max(0, pointsPerSecond(
            wordsPerMinute: wordsPerMinute,
            wordsPerLine: wordsPerLine,
            lineHeight: lineHeight
        ) * max(0, seconds))
    }
}

@MainActor
final class TeleprompterDroplet: ObservableObject {
    static let shared = TeleprompterDroplet()
    nonisolated static let enabledKey = "settings.droplet.teleprompter"
    nonisolated static let wpmKey = "settings.droplet.teleprompter.wpm"
    nonisolated static let maxScriptBytes = 2 * 1024 * 1024

    @Published var text: String = ""
    @Published var wordsPerMinute: Int = TeleprompterMath.defaultWPM
    @Published var wordsPerLine: Int = TeleprompterMath.defaultWordsPerLine
    @Published var lineHeight: Double = TeleprompterMath.defaultLineHeight
    @Published private(set) var isPlaying = false
    @Published private(set) var offset: Double = 0
    @Published private(set) var loadedFileName: String?
    @Published private(set) var message: String?

    private var timer: Timer?
    private var lastTick: Date?
    private var uiVisible = false
    private var loadTask: Task<Void, Never>?

    static var isEnabled: Bool { SettingsKey.bool(enabledKey, default: false) }

    func start() { settingsChanged() }

    func stop() {
        loadTask?.cancel()
        loadTask = nil
        pause()
    }

    func settingsChanged() {
        let saved = SettingsKey.double(Self.wpmKey, default: Double(TeleprompterMath.defaultWPM))
        wordsPerMinute = TeleprompterMath.clampedWPM(saved)
    }

    func persistSpeed() {
        UserDefaults.droppy.set(Double(wordsPerMinute), forKey: Self.wpmKey)
    }

    /// Owner pasted text into the page.
    func load(text: String) {
        loadTask?.cancel()
        loadTask = nil
        self.text = text
        loadedFileName = nil
        reset()
        message = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? L10n.s("Paste a script or open a text file to begin.")
            : nil
    }

    nonisolated static func readScriptFile(at url: URL, limit: Int = maxScriptBytes) -> String? {
        guard url.isFileURL, limit > 0 else { return nil }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var st = stat()
        guard fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size >= 0,
              st.st_size <= limit else { return nil }
        let expected = Int(st.st_size)
        guard let data = try? handle.read(upToCount: expected + 1),
              data.count == expected else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Owner picked a plain text file; nothing is read without the dialog.
    func openTextFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.plainText]
        panel.message = L10n.s("Choose a plain text script. It is read locally, nothing is uploaded.")
        panel.begin { [weak self] reply in
            guard reply == .OK, let url = panel.url else { return }
            onMain {
                guard let self else { return }
                self.loadTask?.cancel()
                self.loadTask = Task { @MainActor [weak self] in
                    let contents = await StructuredOffMain.immediate(priority: .userInitiated) {
                        Self.readScriptFile(at: url)
                    }
                    guard !Task.isCancelled, let self else { return }
                    self.loadTask = nil
                    if let contents {
                        self.text = contents
                        self.loadedFileName = url.lastPathComponent
                        self.reset()
                        self.message = nil
                    } else {
                        self.message = L10n.s("That file could not be read as plain text.")
                    }
                }
            }
        }
    }

    func play() {
        guard !text.isEmpty else {
            message = L10n.s("Add a script first.")
            return
        }
        guard !isPlaying else { return }
        isPlaying = true
        armTickerIfVisible()
    }

    func pause() {
        isPlaying = false
        disarmTicker()
    }

    /// The script can only be read while its pane is visible. Hiding the pane
    /// suspends the 30 fps ticker without cancelling the owner's playing state;
    /// returning re-arms it from the current offset.
    func setUIVisible(_ visible: Bool) {
        uiVisible = visible
        if visible {
            armTickerIfVisible()
        } else {
            disarmTicker()
        }
    }

    private func armTickerIfVisible() {
        guard uiVisible, isPlaying, timer == nil else { return }
        lastTick = Date()
        let ticker = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            onMain { self?.advance(from: Date()) }
        }
        RunLoop.main.add(ticker, forMode: .common)
        RuntimeTimerRegistry.shared.track(ticker, label: "timer.droplet.teleprompter")
        timer = ticker
    }

    private func disarmTicker() {
        timer?.invalidate()
        timer = nil
        lastTick = nil
    }

    func toggle() { isPlaying ? pause() : play() }

    func reset() {
        pause()
        offset = 0
    }

    private func advance(from now: Date) {
        guard isPlaying, let lastTick else { return }
        let delta = max(0, now.timeIntervalSince(lastTick))
        self.lastTick = now
        offset += TeleprompterMath.pointsPerSecond(
            wordsPerMinute: wordsPerMinute,
            wordsPerLine: wordsPerLine,
            lineHeight: lineHeight
        ) * delta
    }
}
