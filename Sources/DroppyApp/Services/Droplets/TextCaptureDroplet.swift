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
    @Published private(set) var status = "Drop an image or PDF, or choose a file."
    /// Set only when the owner explicitly asks for a screen capture, so the
    /// explanation can be shown before any system permission dialog appears.
    @Published var screenPermissionExplanation: String?

    private var work: Task<Void, Never>?

    static var isEnabled: Bool { SettingsKey.bool(enabledKey, default: false) }

    func start() {}
    func stop() { work?.cancel(); work = nil; isWorking = false }

    func settingsChanged() {}

    /// Copies the recognised text to the app's clipboard. Deliberately a
    /// separate, explicit action so recognition never changes the clipboard.
    func copyToClipboard() {
        guard !recognizedText.isEmpty else { return }
        AppRuntime.clipboard.clearContents()
        AppRuntime.clipboard.setString(recognizedText, forType: .string)
        status = "Text copied."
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
        status = "That drop wasn't an image or a PDF."
    }

    func openFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image, .pdf]
        panel.message = "Choose an image or PDF. Recognition happens on this Mac."
        panel.begin { [weak self] reply in
            guard reply == .OK, let url = panel.url else { return }
            onMain { self?.recognize(fileAt: url.path) }
        }
    }

    /// Called when the owner taps "Capture screen". The prompt is shown first;
    /// permission is requested only from the view's explicit confirmation.
    func explainScreenCapture() {
        screenPermissionExplanation = "Screen Recording lets this app read the pixels it captures so Vision can find text. Dropping an image or a PDF needs no permission. Nothing is recorded or uploaded."
    }

    func requestScreenAccessAndCapture() {
        screenPermissionExplanation = nil
        guard CGPreflightScreenCaptureAccess() else {
            _ = CGRequestScreenCaptureAccess()
            status = "Allow Screen Recording in System Settings, then capture again."
            return
        }
        captureMainDisplay()
    }

    // MARK: - Work

    private func loadFrom(provider: NSItemProvider, type: String) {
        isWorking = true
        status = "Reading the dropped file…"
        _ = provider.loadDataRepresentation(forTypeIdentifier: type) { [weak self] data, _ in
            guard let data else {
                onMain {
                    self?.isWorking = false
                    self?.status = "That file could not be read."
                }
                return
            }
            onMain {
                if type == UTType.pdf.identifier {
                    self?.recognize(pdfData: data)
                } else {
                    self?.recognize(imageData: data)
                }
            }
        }
    }

    /// Dispatches by extension, then recognises off the main actor. Paths are
    /// passed as strings so nothing non-Sendable crosses the task boundary.
    func recognize(fileAt path: String) {
        isWorking = true
        status = "Recognising text…"
        work = Task { @MainActor in
            let fragments = await Task.detached(priority: .userInitiated) {
                path.lowercased().hasSuffix(".pdf")
                    ? Self.recognizePDF(at: path)
                    : Self.recognizeImageFile(at: path)
            }.value
            self.apply(fragments)
        }
    }

    func recognize(imageData: Data) {
        isWorking = true
        status = "Recognising text…"
        let box = DataBox(data: imageData)
        work = Task { @MainActor in
            let fragments = await Task.detached(priority: .userInitiated) {
                Self.recognizeImageData(box.data)
            }.value
            self.apply(fragments)
        }
    }

    func recognize(pdfData: Data) {
        isWorking = true
        status = "Recognising text…"
        let box = DataBox(data: pdfData)
        work = Task { @MainActor in
            let fragments = await Task.detached(priority: .userInitiated) {
                guard let document = PDFDocument(data: box.data) else { return [RecognizedFragment]() }
                return Self.recognize(document: document)
            }.value
            self.apply(fragments)
        }
    }

    private func captureMainDisplay() {
        let bounds = RectBox(rect: CGDisplayBounds(CGMainDisplayID()))
        isWorking = true
        status = "Capturing the screen…"
        work = Task { @MainActor in
            let fragments = await Task.detached(priority: .userInitiated) {
                guard let image = CGDisplayCreateImage(CGMainDisplayID(), rect: bounds.rect) else { return [RecognizedFragment]() }
                return Self.recognize(cgImage: image)
            }.value
            self.apply(fragments, emptyStatus: "The screen could not be captured.")
        }
    }

    private struct DataBox: @unchecked Sendable { let data: Data }
    private struct RectBox: @unchecked Sendable { let rect: CGRect }

    /// Applies recognition results on the main actor. `emptyStatus` distinguishes
    /// a failed capture from a screen that simply held no text.
    private func apply(_ fragments: [RecognizedFragment], emptyStatus: String = "No text found.") {
        let lines = TextCaptureGrouping.group(fragments)
        let text = TextCaptureGrouping.cleanedText(lines)
        self.lines = lines
        self.recognizedText = text
        self.isWorking = false
        self.status = text.isEmpty ? emptyStatus : "Found \(lines.count) line\(lines.count == 1 ? "" : "s")."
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

    nonisolated private static func recognizePDF(at path: String) -> [RecognizedFragment] {
        guard let document = PDFDocument(url: URL(fileURLWithPath: path)) else { return [] }
        return recognize(document: document)
    }

    nonisolated private static func recognize(document: PDFDocument) -> [RecognizedFragment] {
        guard let page = document.page(at: 0) else { return [] }
        let thumbnail = page.thumbnail(of: CGSize(width: 1800, height: 1800), for: .mediaBox)
        guard let image = thumbnail.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return [] }
        return recognize(cgImage: image)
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
