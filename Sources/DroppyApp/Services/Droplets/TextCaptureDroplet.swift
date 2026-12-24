import AppKit
import CoreGraphics
import Foundation
import PDFKit
import UniformTypeIdentifiers
import Vision

/// One observed word or line fragment in Vision's normalised coordinate space.
/// `y` grows upward from the bottom, as it does in `VNDetectedObjectObservation`.
struct RecognizedFragment: Equatable, Sendable {
    let text: String
    let x: Double
    let y: Double
    let confidence: Float
}

/// Pure grouping/cleanup so the ordering rules can be tested with fixtures and
/// never need a real Vision request.
nonisolated enum TextCaptureGrouping {
    static func group(
        _ fragments: [RecognizedFragment],
        verticalTolerance: Double = 0.012,
        minimumConfidence: Float = 0.0
    ) -> [String] {
        let usable = fragments
            .filter { $0.confidence >= minimumConfidence }
            .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { lhs, rhs in
                if abs(lhs.y - rhs.y) > verticalTolerance { return lhs.y > rhs.y }
                return lhs.x < rhs.x
            }

        var lines: [String] = []
        var current: [RecognizedFragment] = []
        var anchor: Double?
        for fragment in usable {
            if let anchor, abs(fragment.y - anchor) > verticalTolerance {
                let joined = join(current)
                if !joined.isEmpty { lines.append(joined) }
                current = []
            }
            current.append(fragment)
            anchor = fragment.y
        }
        let last = join(current)
        if !last.isEmpty { lines.append(last) }
        return lines
    }

    /// Joins a line's fragments left to right, collapses runs of spaces and
    /// drops repeated consecutive lines produced by overlapping Vision tiles.
    static func cleanedText(_ lines: [String]) -> String {
        var result: [String] = []
        for raw in lines {
            let line = collapseSpaces(raw)
            guard !line.isEmpty, result.last != line else { continue }
            result.append(line)
        }
        return result.joined(separator: "\n")
    }

    private static func join(_ fragments: [RecognizedFragment]) -> String {
        collapseSpaces(fragments.map(\.text).joined(separator: " "))
    }

    private static func collapseSpaces(_ text: String) -> String {
        var words: [String] = []
        for piece in text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }) {
            words.append(String(piece))
        }
        return words.joined(separator: " ")
    }
}

@MainActor
final class TextCaptureDroplet: ObservableObject {
    static let shared = TextCaptureDroplet()
    nonisolated static let enabledKey = "settings.droplet.textCapture"

    @Published private(set) var recognizedText = ""
    @Published private(set) var lines: [String] = []
    @Published private(set) var isWorking = false
    @Published private(set) var status = L10n.s("Drop an image or PDF, or choose a file.")
    /// Set only when the owner explicitly asks for a screen capture, so the
    /// explanation can be shown before any system permission dialog appears.
    @Published var screenPermissionExplanation: String?

    private var work: Task<Void, Never>?
    private var loadGeneration = 0

    static var isEnabled: Bool { SettingsKey.bool(enabledKey, default: false) }

    func start() {}
    func stop() {
        loadGeneration += 1
        work?.cancel()
        work = nil
        isWorking = false
    }

    func settingsChanged() {}

    /// Copies the recognised text to the app's clipboard. Deliberately a
    /// separate, explicit action so recognition never changes the clipboard.
    func copyToClipboard() {
        guard !recognizedText.isEmpty else { return }
        AppRuntime.clipboard.clearContents()
        AppRuntime.clipboard.setString(recognizedText, forType: .string)
        status = L10n.s("Text copied.")
    }

    // MARK: - Entry points used by the view

    func acceptDrop(providers: [NSItemProvider]) {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) {
                loadFrom(provider: provider, type: UTType.pdf.identifier)
                return
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                loadFrom(provider: provider, type: UTType.image.identifier)
                return
            }
        }
        status = L10n.s("That drop wasn't an image or a PDF.")
    }

    func openFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image, .pdf]
        panel.message = L10n.s("Choose an image or PDF. Recognition happens on this Mac.")
        panel.begin { [weak self] reply in
            guard reply == .OK, let url = panel.url else { return }
            onMain { self?.recognize(fileAt: url.path) }
        }
    }

    /// Called when the owner taps "Capture screen". The prompt is shown first;
    /// permission is requested only from the view's explicit confirmation.
    func explainScreenCapture() {
        screenPermissionExplanation = L10n.s("Screen Recording lets this app read the pixels it captures so Vision can find text. Dropping an image or a PDF needs no permission. Nothing is recorded or uploaded.")
    }

    /// "Allow and capture". With access already granted this opens the same
    /// marquee the capture studio uses — drag a region, click for the whole
    /// screen, esc to cancel — and Vision reads the cropped pixels. If the
    /// shareable-content load fails, the whole-display capture below remains
    /// the honest fallback.
    func requestScreenAccessAndCapture() {
        screenPermissionExplanation = nil
        guard CGPreflightScreenCaptureAccess() else {
            _ = CGRequestScreenCaptureAccess()
            status = L10n.s("Allow Screen Recording in System Settings, then capture again.")
            return
        }
        loadGeneration += 1
        work?.cancel()
        isWorking = true
        status = L10n.s("Drag to select a region — click captures the whole screen, esc cancels.")
        work = Task { @MainActor [weak self] in
            switch await CaptureCoordinator.shared.captureRegionImage() {
            case .image(let image, _):
                guard !Task.isCancelled, let self else { return }
                self.status = L10n.s("Recognising text…")
                let fragments = await StructuredOffMain.immediate(priority: .userInitiated) {
                    Self.recognize(cgImage: image)
                }
                guard !Task.isCancelled else { return }
                self.work = nil
                self.apply(fragments)
            case .cancelled:
                guard !Task.isCancelled, let self else { return }
                self.work = nil
                self.isWorking = false
                self.status = L10n.s("Capture cancelled.")
            case .failed:
                guard !Task.isCancelled, let self else { return }
                self.work = nil
                self.captureMainDisplay()
            }
        }
    }

    // MARK: - Work

    private func loadFrom(provider: NSItemProvider, type: String) {
        loadGeneration += 1
        let generation = loadGeneration
        work?.cancel()
        work = nil
        isWorking = true
        status = L10n.s("Reading the dropped file…")
        _ = provider.loadDataRepresentation(forTypeIdentifier: type) { [weak self] data, _ in
            guard let data, !data.isEmpty else {
                onMain {
                    guard let self, self.loadGeneration == generation else { return }
                    self.isWorking = false
                    self.status = L10n.s("That file could not be read.")
                }
                return
            }
            onMain {
                guard let self, self.loadGeneration == generation else { return }
                if type == UTType.pdf.identifier {
                    self.recognize(pdfData: data)
                } else {
                    self.recognize(imageData: data)
                }
            }
        }
    }

    /// Dispatches by extension, then recognises off the main actor. Paths are
    /// passed as strings so nothing non-Sendable crosses the task boundary.
    func recognize(fileAt path: String) {
        loadGeneration += 1
        work?.cancel()
        isWorking = true
        status = L10n.s("Recognising text…")
        work = Task { @MainActor [weak self] in
            let result = await StructuredOffMain.immediate(priority: .userInitiated) {
                path.lowercased().hasSuffix(".pdf")
                    ? Self.recognizePDF(at: path)
                    : (fragments: Self.recognizeImageFile(at: path), pageCount: 0)
            }
            guard !Task.isCancelled, let self else { return }
            self.work = nil
            self.apply(result.fragments, note: Self.pageNote(for: result.pageCount))
        }
    }

    func recognize(imageData: Data) {
        loadGeneration += 1
        work?.cancel()
        isWorking = true
        status = L10n.s("Recognising text…")
        work = Task { @MainActor [weak self] in
            let fragments = await StructuredOffMain.immediate(priority: .userInitiated) {
                Self.recognizeImageData(imageData)
            }
            guard !Task.isCancelled, let self else { return }
            self.work = nil
            self.apply(fragments)
        }
    }

    func recognize(pdfData: Data) {
        loadGeneration += 1
        work?.cancel()
        isWorking = true
        status = L10n.s("Recognising text…")
        work = Task { @MainActor [weak self] in
            let result = await StructuredOffMain.immediate(priority: .userInitiated) {
                guard let document = PDFDocument(data: pdfData) else {
                    return (fragments: [RecognizedFragment](), pageCount: 0)
                }
                return Self.recognize(document: document)
            }
            guard !Task.isCancelled, let self else { return }
            self.work = nil
            self.apply(result.fragments, note: Self.pageNote(for: result.pageCount))
        }
    }

    /// The whole-display fallback, kept for when the marquee's shareable
    /// content could not be loaded but Screen Recording is granted.
    private func captureMainDisplay() {
        let bounds = CGDisplayBounds(CGMainDisplayID())
        work?.cancel()
        isWorking = true
        status = L10n.s("Capturing the screen…")
        work = Task { @MainActor [weak self] in
            let fragments = await StructuredOffMain.immediate(priority: .userInitiated) {
                guard let image = CGDisplayCreateImage(CGMainDisplayID(), rect: bounds) else { return [RecognizedFragment]() }
                return Self.recognize(cgImage: image)
            }
            guard !Task.isCancelled, let self else { return }
            self.work = nil
            self.apply(fragments, emptyStatus: L10n.s("The screen could not be captured."))
        }
    }

    /// Applies recognition results on the main actor. `emptyStatus` distinguishes
    /// a failed capture from a screen that simply held no text.
    private func apply(_ fragments: [RecognizedFragment], emptyStatus: String = L10n.s("No text found."),
                       note: String? = nil) {
        let lines = TextCaptureGrouping.group(fragments)
        let text = TextCaptureGrouping.cleanedText(lines)
        self.lines = lines
        self.recognizedText = text
        self.isWorking = false
        var message = text.isEmpty ? emptyStatus
            : (lines.count == 1 ? L10n.f("Found %lld line.", lines.count)
                                : L10n.f("Found %lld lines.", lines.count))
        if let note { message += " " + note }
        self.status = message
    }

    nonisolated private static func recognizeImageFile(at path: String) -> [RecognizedFragment] {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return [] }
        return recognize(cgImage: image)
    }

    nonisolated private static func recognizeImageData(_ data: Data) -> [RecognizedFragment] {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return [] }
        return recognize(cgImage: image)
    }

    nonisolated private static func recognizePDF(at path: String) -> (fragments: [RecognizedFragment], pageCount: Int) {
        guard let document = PDFDocument(url: URL(fileURLWithPath: path)) else { return ([], 0) }
        return recognize(document: document)
    }

    /// Reads page 1 only — the thumbnail covers a single page. `pageCount`
    /// travels back so the status line can say so instead of implying the
    /// whole document was read.
    nonisolated private static func recognize(document: PDFDocument) -> (fragments: [RecognizedFragment], pageCount: Int) {
        let count = document.pageCount
        guard let page = document.page(at: 0) else { return ([], count) }
        let thumbnail = page.thumbnail(of: CGSize(width: 1800, height: 1800), for: .mediaBox)
        guard let image = thumbnail.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return ([], count) }
        return (recognize(cgImage: image), count)
    }

    /// The honest page-1 limit attached to multi-page PDF results.
    nonisolated private static func pageNote(for pageCount: Int) -> String? {
        pageCount > 1 ? L10n.s("Only the first page is read — later pages aren't read in this build.") : nil
    }

    nonisolated private static func recognize(cgImage: CGImage) -> [RecognizedFragment] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        try? VNImageRequestHandler(cgImage: cgImage).perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            return RecognizedFragment(
                text: candidate.string,
                x: Double(observation.boundingBox.minX),
                y: Double(observation.boundingBox.minY),
                confidence: candidate.confidence
            )
        }
    }
}
