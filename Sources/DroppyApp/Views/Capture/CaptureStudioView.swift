import AppKit
import CoreGraphics
import SwiftUI

/// The recording panel. Permission is requested by the Start button and the
/// capture buttons only; the panel can be shown at any time without touching
/// Screen Recording.
public struct CaptureStudioView: View {
    @ObservedObject private var recorder = ScreenRecorder.shared
    @ObservedObject private var capture = CaptureService.shared

    @State private var selectedDisplayID: CGDirectDisplayID?
    @State private var startText = ""
    @State private var endText = ""
    @State private var isCapturing = false

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DroppyUI.Space.l) {
                header

                if let statusText {
                    statusCard(statusText)
                }

                stillCaptureSection
                recordingSection
                transportRow
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 440)
        .background(DroppyUI.window)
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "camera.viewfinder")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DroppyUI.accent)
                .frame(width: 28, height: 28)
                .background(DroppyUI.accent.opacity(0.14),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.s("Capture Studio"))
                    .font(DroppyUI.display(17, .semibold))
                    .foregroundStyle(DroppyUI.text)
                Text(ScreenRecorder.capabilityNote)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Status

    private enum StatusKind {
        case info, success, failure
    }

    private var statusKind: StatusKind {
        switch recorder.state {
        case .done: return .success
        case .denied, .failed: return .failure
        default: return .info
        }
    }

    private var statusTint: Color {
        switch statusKind {
        case .success: return DroppyUI.mint
        case .failure: return DroppyUI.amber
        case .info: return DroppyUI.accent
        }
    }

    private var statusIcon: String {
        switch statusKind {
        case .success: return "checkmark.circle.fill"
        case .failure: return "exclamationmark.triangle.fill"
        case .info:
            if case .requesting = recorder.state { return "hourglass" }
            return "info.circle.fill"
        }
    }

    private func statusCard(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: statusIcon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(statusTint)
                .frame(width: 14)
                .accessibilityHidden(true)
            Text(text)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(statusKind == .info ? DroppyUI.textSecondary : statusTint)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .notchSurface(tint: statusTint, highlighted: statusKind != .info)
        .accessibilityElement(children: .combine)
    }

    // MARK: Still capture

    private var stillCaptureSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel(L10n.s("Still capture"))

            HStack(spacing: 8) {
                studioButton(L10n.s("Capture area"), icon: "rectangle.dashed",
                             help: L10n.s("Drag a rectangle over the screen, or click for the whole screen"),
                             enabled: !isCapturing && !isRecording) {
                    captureArea()
                }
                studioButton(L10n.s("Capture window"), icon: "macwindow",
                             help: L10n.s("Click a window to capture it, or pick with the arrow keys"),
                             enabled: !isCapturing && !isRecording) {
                    captureWindow()
                }
            }

            Text(L10n.s("Release captures; esc cancels. The shot opens in the editor, where Save writes a new PNG on the Desktop."))
                .font(DroppyUI.captionFont())
                .foregroundStyle(DroppyUI.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .notchSurface()
    }

    // MARK: Recording

    private var recordingSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel(L10n.s("Screen recording"))

            if capture.catalog.displays.isEmpty {
                Text(L10n.s("Displays appear after the first Start — macOS asks for permission then."))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Picker(L10n.s("Display"), selection: $selectedDisplayID) {
                    ForEach(capture.catalog.displays) { display in
                        Text(display.localizedName ?? L10n.f("Display %@", String(display.id))).tag(Optional(display.id))
                    }
                }
                .pickerStyle(.menu)
                .disabled(isBusy)
                .onAppear {
                    if selectedDisplayID == nil { selectedDisplayID = capture.catalog.displays.first?.id }
                }
                .onChange(of: capture.catalog.displays) { _, displays in
                    if selectedDisplayID == nil { selectedDisplayID = displays.first?.id }
                }
            }

            HStack(spacing: 8) {
                TextField(L10n.s("Trim from (s)"), text: $startText)
                    .textFieldStyle(.roundedBorder)
                    .frame(height: 24)
                    .accessibilityLabel(L10n.s("Trim from (s)"))
                TextField(L10n.s("Trim to (s)"), text: $endText)
                    .textFieldStyle(.roundedBorder)
                    .frame(height: 24)
                    .accessibilityLabel(L10n.s("Trim to (s)"))
            }
            .disabled(isBusy)

            Text(L10n.s("Leave either blank to keep the whole clip."))
                .font(DroppyUI.captionFont())
                .foregroundStyle(DroppyUI.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .notchSurface()
    }

    // MARK: Transport

    private var transportRow: some View {
        HStack(alignment: .center, spacing: 10) {
            Circle()
                .fill(isRecording ? DroppyUI.test : DroppyUI.textTertiary)
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)

            Text(CaptureTime.clock(recorder.elapsed))
                .font(DroppyUI.number(22))
                .foregroundStyle(DroppyUI.text)
                .accessibilityLabel(L10n.s("Recording status"))
                .accessibilityValue(CaptureTime.clock(recorder.elapsed))

            if isBusy && !isRecording {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
            }

            Spacer(minLength: 8)

            if isRecording {
                studioButton(L10n.s("Stop"), icon: "stop.fill", tint: DroppyUI.test,
                             enabled: isActivelyRecording, expands: false) {
                    Task { await recorder.stop() }
                }
            } else {
                studioButton(L10n.s("Start recording"), icon: "record.circle", tint: DroppyUI.accent,
                             enabled: !isBusy && !isCapturing, expands: false) {
                    startRecording()
                }
            }
        }
    }

    static func resolvedTrimRange(startText: String, endText: String) -> RecordingRange {
        let startTrimmed = startText.trimmingCharacters(in: .whitespacesAndNewlines)
        let endTrimmed = endText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = Double(startTrimmed), let end = Double(endTrimmed),
              start.isFinite, end.isFinite, start >= 0, end > start else {
            return .full
        }
        return .trimmed(start: start, end: end)
    }

    private func startRecording() {
        // The display id is resolved inside the gate — the catalogue is empty
        // until permission is granted in start(), so resolving here once left
        // Start dead.
        let range = Self.resolvedTrimRange(startText: startText, endText: endText)
        Task { await recorder.start(preferredDisplayID: selectedDisplayID, range: range) }
    }

    // MARK: Small pieces

    private func sectionLabel(_ key: String) -> some View {
        Text(L10n.s(key))
            .font(DroppyUI.bodyFont(.semibold))
            .foregroundStyle(DroppyUI.textSecondary)
            .accessibilityAddTraits(.isHeader)
    }

    /// One rhythm for every action: an icon, a label and the shared press
    /// treatment. `expands` fills its half of a row; the transport buttons keep
    /// their intrinsic width.
    private func studioButton(_ title: String, icon: String, help: String? = nil,
                              tint: Color? = nil, enabled: Bool = true,
                              expands: Bool = true,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(DroppyUI.bodyFont(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(enabled ? DroppyUI.text : DroppyUI.textTertiary)
            .padding(.horizontal, 10)
            .frame(maxWidth: expands ? .infinity : nil)
            .frame(height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
        .notchSurface(tint: tint, highlighted: enabled && tint != nil)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.55)
        .help(help ?? title)
    }

    private func captureArea() {
        guard !isCapturing else { return }
        isCapturing = true
        Task { @MainActor in
            await CaptureCoordinator.shared.captureAreaInteractive()
            isCapturing = false
        }
    }

    private func captureWindow() {
        guard !isCapturing else { return }
        isCapturing = true
        Task { @MainActor in
            await CaptureCoordinator.shared.captureWindowInteractive()
            isCapturing = false
        }
    }

    private var isActivelyRecording: Bool {
        if case .recording = recorder.state { return true }
        return false
    }

    private var isRecording: Bool {
        if case .recording = recorder.state { return true }
        if case .finishing = recorder.state { return true }
        return false
    }

    private var isBusy: Bool {
        switch recorder.state {
        case .requesting, .recording, .finishing: return true
        default: return false
        }
    }

    private var statusText: String? {
        switch recorder.state {
        case .denied(let message), .failed(let message): return message
        case .done(let url): return L10n.f("Saved %@", url.lastPathComponent)
        case .requesting: return L10n.s("Waiting for macOS permission…")
        default: return capture.statusMessage
        }
    }
}

/// Hosts the recording panel in its own window so it can be opened from a
/// shortcut or menu without changing the island's shell.
@MainActor
public final class CaptureStudioWindowController: NSObject, NSWindowDelegate {
    public static let shared = CaptureStudioWindowController()

    private(set) var window: NSWindow?

    public func show() {
        if let window, window.isVisible {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let window = prepare()
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    @discardableResult
    func prepare() -> NSWindow {
        close()
        let hosting = NSHostingController(rootView: CaptureStudioView())
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 520),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = L10n.s("Capture Studio")
        window.contentViewController = hosting
        window.isReleasedWhenClosed = false
        window.delegate = self
        self.window = window
        return window
    }

    public func close() {
        guard let closing = window else { return }
        window = nil
        closing.delegate = nil
        closing.orderOut(nil)
        closing.close()
        closing.contentViewController = nil
    }

    public func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === window else { return }
        let closing = window
        window = nil
        closing?.delegate = nil
        closing?.contentViewController = nil
    }
}
