import AppKit
import SwiftUI

/// The transform picker. Every transform is a selectable action here; the
/// chosen one shows its options, then runs with a visible progress state.
/// Originals are never overwritten — results get fresh names.
struct TransformSheet: View {
    let urls: [URL]
    var onClose: (() -> Void)?

    private enum Phase {
        case idle, running
        case done(TransformResult)
        case failed(String)

        var isIdle: Bool {
            if case .idle = self { return true }
            return false
        }
    }

    private static let sections = ["Archive", "Image", "Video", "PDF", "Clean up"]

    @State private var selection: TransformKind?
    @State private var options = TransformRunner.Options()
    @State private var phase: Phase = .idle
    @State private var usesCustomFolder = false
    @State private var destination: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            switch phase {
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
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Transform")
                    .font(DroppyUI.display(16, .semibold))
                    .foregroundStyle(DroppyUI.text)
                Text(urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) files selected")
                    .font(DroppyUI.font(10.5))
                    .foregroundStyle(DroppyUI.textSecondary)
                    .lineLimit(1)
            }
            Spacer()
            if !phase.isIdle {
                Button("Back") { phase = .idle }.buttonStyle(DroppyPressStyle())
            }
            Button("Close") { onClose?() }.buttonStyle(DroppyPressStyle())
        }
    }

    private var grid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Self.sections, id: \.self) { section in
                    let kinds = TransformKind.allCases.filter { $0.section == section }
                    if !kinds.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(section.uppercased())
                                .font(DroppyUI.font(9.5, .semibold))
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
        let reason = kind.unavailableReason ?? (applicable ? nil : "Not available for these files")
        return Button {
            if reason == nil { selection = kind }
        } label: {
            VStack(spacing: 5) {
                Image(systemName: kind.symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(DroppyUI.text)
                Text(kind.title)
                    .font(DroppyUI.font(10.5, .semibold))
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
                Image(systemName: kind.symbol).font(.system(size: 18))
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.title).font(DroppyUI.display(14, .semibold))
                    Text(kind.detail).font(DroppyUI.font(10.5)).foregroundStyle(DroppyUI.textSecondary)
                }
            }
            .foregroundStyle(DroppyUI.text)

            controls(for: kind)
                .font(DroppyUI.font(11))
                .foregroundStyle(DroppyUI.text)

            Toggle("Choose a destination folder", isOn: $usesCustomFolder)
                .font(DroppyUI.font(11))
                .toggleStyle(DroppySwitchStyle())
            if usesCustomFolder {
                HStack {
                    Text(destination?.lastPathComponent ?? "Same folder as the original")
                        .font(DroppyUI.font(10.5))
                        .foregroundStyle(DroppyUI.textSecondary)
                        .lineLimit(1)
                    Spacer()
                    Button("Choose…") { chooseFolder() }.buttonStyle(DroppyPressStyle())
                }
            }

            HStack {
                Button("Back") { selection = nil }.buttonStyle(DroppyPressStyle())
                Spacer()
                Button("Run \(kind.title)") { run(kind) }
                    .buttonStyle(DroppyButtonStyle(kind: .primary, compact: true))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func controls(for kind: TransformKind) -> some View {
        switch kind {
        case .compressImage, .compressVideo:
            Stepper("Target size: \(options.targetBytes / 1_000_000) MB", value: $options.targetBytes,
                    in: 100_000...100_000_000, step: 100_000)
        case .resizeImage:
            Picker("Mode", selection: $options.resizeMode) {
                ForEach(ImageTransform.ResizeMode.allCases, id: \.self) {
                    Text($0.rawValue.capitalized).tag($0)
                }
            }
            .pickerStyle(.segmented)
            Stepper("Width: \(options.resizeWidth) px", value: $options.resizeWidth, in: 1...4096, step: 64)
            Stepper("Height: \(options.resizeHeight) px", value: $options.resizeHeight, in: 1...4096, step: 64)
        case .rotateImage:
            Picker("Angle", selection: $options.rotationDegrees) {
                ForEach([90, 180, 270], id: \.self) { Text("\($0)°").tag($0) }
            }
            .pickerStyle(.segmented)
        case .trimVideo:
            Stepper("Start: \(options.trimStart, specifier: "%.1f") s", value: $options.trimStart,
                    in: 0...86_400, step: 0.5)
            Stepper("End: \(options.trimEnd, specifier: "%.1f") s", value: $options.trimEnd,
                    in: 0...86_400, step: 0.5)
        case .makeGIF:
            Stepper("Frame: \(options.gifFrameDuration, specifier: "%.2f") s", value: $options.gifFrameDuration,
                    in: 0.02...2.0, step: 0.02)
        case .splitPDF:
            TextField("Pages, e.g. 1-3, 5", text: $options.pageRanges)
                .textFieldStyle(.roundedBorder)
        default:
            EmptyView()
        }
    }

    private var running: some View {
        VStack(spacing: 12) {
            ProgressView()
                .progressViewStyle(.circular)
                .controlSize(.large)
            Text("Working on your files…")
                .font(DroppyUI.font(11))
                .foregroundStyle(DroppyUI.textSecondary)
        }
        .frame(maxWidth: .infinity, minHeight: 260)
    }

    private func resultView(_ result: TransformResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(DroppyUI.mint)
                Text("Done").font(DroppyUI.display(15, .semibold))
            }
            .foregroundStyle(DroppyUI.text)
            if let note = result.note {
                Text(note).font(DroppyUI.font(11)).foregroundStyle(DroppyUI.textSecondary)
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
                    .font(DroppyUI.font(11))
                    .foregroundStyle(DroppyUI.text)
                    .padding(10)
                    .notchSurface()
                }
                .buttonStyle(DroppyPressStyle())
            }
            Spacer(minLength: 0)
            Button("Done") { onClose?() }
                .buttonStyle(DroppyButtonStyle(kind: .primary, compact: true))
                .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func failure(_ message: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 26))
                .foregroundStyle(DroppyUI.amber)
            Text(message)
                .font(DroppyUI.font(11))
                .foregroundStyle(DroppyUI.textSecondary)
                .multilineTextAlignment(.center)
            Button("Try again") { phase = .idle }.buttonStyle(DroppyPressStyle())
        }
        .frame(maxWidth: .infinity, minHeight: 240)
    }

    private var keepOriginals: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock.shield").foregroundStyle(DroppyUI.mint)
            Text("Keep originals — every result gets a new name. Your input files are never changed.")
                .font(DroppyUI.font(10))
                .foregroundStyle(DroppyUI.textSecondary)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        if panel.runModal() == .OK { destination = panel.url }
    }

    private func run(_ kind: TransformKind) {
        var resolved = options
        resolved.folder = usesCustomFolder ? destination : nil
        phase = .running
        Task {
            do {
                let result = try await TransformRunner.run(kind, on: urls, options: resolved)
                onMain {
                    phase = .done(result)
                    LiveActivityCenter.shared.announce(
                        "Transform finished", symbol: "wand.and.stars", tint: "#34D399"
                    )
                }
            } catch {
                onMain { phase = .failed(error.localizedDescription) }
            }
        }
    }
}
