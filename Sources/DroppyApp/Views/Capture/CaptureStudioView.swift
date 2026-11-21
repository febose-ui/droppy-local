import AppKit
import CoreGraphics
import SwiftUI

/// The recording panel. Permission is requested by the Start button only; the
/// panel can be shown at any time without touching Screen Recording.
public struct CaptureStudioView: View {
    @ObservedObject private var recorder = ScreenRecorder.shared
    @ObservedObject private var capture = CaptureService.shared

    @State private var selectedDisplayID: CGDirectDisplayID?
    @State private var startText = ""
    @State private var endText = ""

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Capture Studio")
                    .font(DroppyUI.display(17, .semibold))
                    .foregroundStyle(DroppyUI.text)
                Text(ScreenRecorder.capabilityNote)
                    .font(DroppyUI.font(10.5))
                    .foregroundStyle(DroppyUI.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let message = statusText {
                Text(message)
                    .font(DroppyUI.font(10.5))
                    .foregroundStyle(DroppyUI.amber)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(10)
                    .notchSurface()
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Source")
                    .font(DroppyUI.font(10, .semibold))
                    .foregroundStyle(DroppyUI.textSecondary)

                if capture.catalog.displays.isEmpty {
                    Text("Displays appear after the first Start — macOS asks for permission then.")
                        .font(DroppyUI.font(10.5))
                        .foregroundStyle(DroppyUI.textTertiary)
                } else {
                    Picker("Display", selection: $selectedDisplayID) {
                        ForEach(capture.catalog.displays) { display in
                            Text(display.localizedName ?? "Display \(display.id)").tag(Optional(display.id))
                        }
                    }
                    .pickerStyle(.menu)
                    .onChange(of: capture.catalog.displays) { _, displays in
                        if selectedDisplayID == nil { selectedDisplayID = displays.first?.id }
                    }
                }

                HStack(spacing: 8) {
                    TextField("Trim from (s)", text: $startText)
                        .textFieldStyle(.roundedBorder)
                    TextField("Trim to (s)", text: $endText)
                        .textFieldStyle(.roundedBorder)
                }
                Text("Leave either blank to keep the whole clip.")
                    .font(DroppyUI.font(9.5))
                    .foregroundStyle(DroppyUI.textTertiary)
            }
            .padding(12)
            .notchSurface()

            HStack(alignment: .center) {
                Text(CaptureTime.clock(recorder.elapsed))
                    .font(DroppyUI.number(22))
                    .foregroundStyle(DroppyUI.text)
                Spacer()
                if isRecording {
                    Button("Stop") {
                        Task { await recorder.stop() }
                    }
                    .buttonStyle(DroppyPressStyle())
                    .foregroundStyle(DroppyUI.test)
                } else {
                    Button("Start recording") {
                        Task {
                            let id = selectedDisplayID
                                ?? CaptureSourceSelection.display(in: capture.catalog,
                                                                  preferring: CGMainDisplayID())?.id
                            guard let id else { return }
                            let range: RecordingRange
                            if let start = Double(startText), let end = Double(endText), end > start {
                                range = .trimmed(start: start, end: end)
                            } else {
                                range = .full
                            }
                            await recorder.start(displayID: id, range: range)
                        }
                    }
                    .buttonStyle(DroppyPressStyle())
                }
            }
        }
        .padding(18)
        .frame(width: 440)
        .background(DroppyUI.window)
    }

    private var isRecording: Bool {
        if case .recording = recorder.state { return true }
        if case .finishing = recorder.state { return true }
        return false
    }

    private var statusText: String? {
        switch recorder.state {
        case .denied(let message), .failed(let message): return message
        case .done(let url): return "Saved \(url.lastPathComponent)"
        case .requesting: return "Waiting for macOS permission…"
        default: return capture.statusMessage
        }
    }
}

/// Hosts the recording panel in its own window so it can be opened from a
/// shortcut or menu without changing the island's shell.
@MainActor
public final class CaptureStudioWindowController: NSObject {
    public static let shared = CaptureStudioWindowController()

    private var window: NSWindow?

    public func show() {
        if let window, window.isVisible {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let hosting = NSHostingController(rootView: CaptureStudioView())
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 460),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Capture Studio"
        window.contentViewController = hosting
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window
    }

    public func close() {
        window?.close()
        window = nil
    }
}
