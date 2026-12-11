import AppKit
import SwiftUI

/// The transform picker. Every transform is a selectable action here; the
/// chosen one shows its options, then runs with a visible progress state.
/// Originals are never overwritten — results get fresh names.
struct TransformSheet: View {
    let urls: [URL]
    var onClose: (() -> Void)?

    @StateObject private var run: TransformRun
    @State private var selection: TransformKind?
    @State private var usesCustomFolder = false
    @State private var destination: URL?

    private static let sections = ["Archive", "Image", "Video", "PDF", "Clean up"]

    init(urls: [URL], onClose: (() -> Void)? = nil) {
        self.urls = urls
        self.onClose = onClose
        _run = StateObject(wrappedValue: TransformRun(urls: urls))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            switch run.phase {
            case .idle:
                if let selection { detail(selection) } else { grid }
            case .running:
                running
            case .done(let result):
                resultView(result)
            case .failed(let message):
                failure(message)
            }
            Spacer(minLength: 0)
            keepOriginals
        }
        .padding(16)
        .frame(width: 480, height: 560)
        .background(DroppyUI.window)
        .onExitCommand {
            if !run.phase.isIdle {
                run.reset()
            } else if selection != nil {
                selection = nil
            } else {
                onClose?()
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.s("Transform"))
                    .font(DroppyUI.display(16, .semibold))
                    .foregroundStyle(DroppyUI.text)
                Text(urls.count == 1 ? urls[0].lastPathComponent : L10n.f("%lld files selected", urls.count))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.textSecondary)
                    .lineLimit(1)
            }
            Spacer()
            if !run.phase.isIdle {
                Button(L10n.s("Back")) { run.reset() }.buttonStyle(DroppyPressStyle())
            }
            Button(L10n.s("Close")) { onClose?() }
                .buttonStyle(DroppyPressStyle())
                .keyboardShortcut(.cancelAction)
        }
    }

    private var grid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Self.sections, id: \.self) { section in
                    let kinds = TransformKind.allCases.filter { $0.section == section }
                    if !kinds.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L10n.s(section).uppercased())
                                .font(DroppyUI.captionFont(.semibold))
                                .foregroundStyle(DroppyUI.textTertiary)
                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                                ForEach(kinds) { tile($0) }
                            }
                        }
                    }
                }
            }
        }
    }

    private func tile(_ kind: TransformKind) -> some View {
        let applicable = TransformRunner.isApplicable(kind, to: urls)
        let reason = kind.unavailableReason ?? (applicable ? nil : L10n.s("Not available for these files"))
        return Button {
            if reason == nil { selection = kind }
        } label: {
            VStack(spacing: 5) {
                Image(systemName: kind.symbol)
                    .font(DroppyUI.font(17, .semibold))
                    .foregroundStyle(DroppyUI.text)
                Text(kind.title)
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(DroppyUI.text)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 58)
            .notchSurface()
        }
        .buttonStyle(DroppyPressStyle())
        .disabled(reason != nil)
        .opacity(reason == nil ? 1 : 0.38)
        .help(reason ?? kind.detail)
    }

    private func detail(_ kind: TransformKind) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: kind.symbol).font(DroppyUI.font(18))
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.title).font(DroppyUI.display(14, .semibold))
                    Text(kind.detail).font(DroppyUI.bodyFont()).foregroundStyle(DroppyUI.textSecondary)
                }
            }
            .foregroundStyle(DroppyUI.text)

            controls(for: kind)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.text)

            Toggle(L10n.s("Choose a destination folder"), isOn: $usesCustomFolder)
                .font(DroppyUI.bodyFont())
                .toggleStyle(DroppySwitchStyle(showsLabel: true, accessibilityLabel: L10n.s("Choose a destination folder")))
            if usesCustomFolder {
                HStack {
                    Text(destination?.lastPathComponent ?? L10n.s("Same folder as the original"))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textSecondary)
                        .lineLimit(1)
                    Spacer()
                    Button(L10n.s("Choose…")) { chooseFolder() }.buttonStyle(DroppyPressStyle())
                }
            }

            HStack {
                Button(L10n.s("Back")) { selection = nil }.buttonStyle(DroppyPressStyle())
                Spacer()
                Button(L10n.f("Run %@", kind.title)) { run.start(kind, folder: usesCustomFolder ? destination : nil) }
                    .buttonStyle(DroppyButtonStyle(kind: .primary, compact: true))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func controls(for kind: TransformKind) -> some View {
        switch kind {
        case .compressImage, .compressVideo:
            Stepper(value: $run.options.targetBytes, in: 100_000...100_000_000, step: 100_000) {
                Text(L10n.f("Target size: %lld MB", run.options.targetBytes / 1_000_000))
            }
        case .resizeImage:
            Picker(selection: $run.options.resizeMode) {
                ForEach(ImageTransform.ResizeMode.allCases, id: \.self) {
                    Text($0.title).tag($0)
                }
            } label: {
                Text(L10n.s("Mode"))
            }
            .pickerStyle(.segmented)
            Stepper(value: $run.options.resizeWidth, in: 1...4096, step: 64) {
                Text(L10n.f("Width: %lld px", run.options.resizeWidth))
            }
            Stepper(value: $run.options.resizeHeight, in: 1...4096, step: 64) {
                Text(L10n.f("Height: %lld px", run.options.resizeHeight))
            }
        case .rotateImage:
            Picker(selection: $run.options.rotationDegrees) {
                ForEach([90, 180, 270], id: \.self) { Text("\($0)°").tag($0) }
            } label: {
                Text(L10n.s("Angle"))
            }
            .pickerStyle(.segmented)
        case .trimVideo:
            Stepper(value: $run.options.trimStart, in: 0...86_400, step: 0.5) {
                Text(L10n.f("Start: %.1f s", run.options.trimStart))
            }
            Stepper(value: $run.options.trimEnd, in: 0...86_400, step: 0.5) {
                Text(L10n.f("End: %.1f s", run.options.trimEnd))
            }
        case .makeGIF:
            Stepper(value: $run.options.gifFrameDuration, in: 0.02...2.0, step: 0.02) {
                Text(L10n.f("Frame: %.2f s", run.options.gifFrameDuration))
            }
        case .splitPDF:
            TextField(L10n.s("Pages, e.g. 1-3, 5"), text: $run.options.pageRanges)
                .textFieldStyle(.roundedBorder)
        default:
            EmptyView()
        }
    }

    private var running: some View {
        VStack(spacing: 12) {
            if let fraction = run.progress?.fraction {
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                    .frame(width: 220)
            } else {
                ProgressView()
                    .progressViewStyle(.circular)
                    .controlSize(.large)
            }
            Text(L10n.s("Working on your files…"))
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.textSecondary)
        }
        .frame(maxWidth: .infinity, minHeight: 260)
    }

    private func resultView(_ result: TransformResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(DroppyUI.mint)
                Text(L10n.s("Done")).font(DroppyUI.display(15, .semibold))
            }
            .foregroundStyle(DroppyUI.text)
            if let note = result.note {
                Text(note).font(DroppyUI.bodyFont()).foregroundStyle(DroppyUI.textSecondary)
            }
            ForEach(result.outputs, id: \.self) { output in
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([output])
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "folder.fill")
                        Text(output.lastPathComponent).lineLimit(1)
                        Spacer()
                        Image(systemName: "arrow.right")
                    }
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.text)
                    .padding(DroppyUI.Space.m)
                    .notchSurface()
                }
                .buttonStyle(DroppyPressStyle())
            }
            Spacer(minLength: 0)
            Button(L10n.s("Done")) { onClose?() }
                .buttonStyle(DroppyButtonStyle(kind: .primary, compact: true))
                .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func failure(_ message: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(DroppyUI.font(26))
                .foregroundStyle(DroppyUI.amber)
            Text(message)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.textSecondary)
                .multilineTextAlignment(.center)
            Button(L10n.s("Try again")) { run.reset() }.buttonStyle(DroppyPressStyle())
        }
        .frame(maxWidth: .infinity, minHeight: 240)
    }

    private var keepOriginals: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock.shield").foregroundStyle(DroppyUI.mint)
            Text(L10n.s("Keep originals — every result gets a new name. Your input files are never changed."))
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.textSecondary)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.s("Choose")
        if panel.runModal() == .OK { destination = panel.url }
    }
}
