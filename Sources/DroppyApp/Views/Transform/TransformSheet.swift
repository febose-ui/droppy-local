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

    private var displayPreferences = DroppyDisplayPreferences()

    var body: some View {
        let _ = displayPreferences.apply()
        VStack(spacing: 0) {
            header
            NotchHairline()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            NotchHairline()
            keepOriginals
        }
        .frame(width: 480, height: 560)
        .background {
            LiquidGlassPanelSurface(
                cornerRadius: 16,
                tint: DroppyUI.mint,
                veilOpacity: 0.38,
                opaqueFill: DroppyUI.window
            )
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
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

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "wand.and.stars")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(DroppyUI.mint)
                .frame(width: 34, height: 34)
                .background(DroppyUI.mint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.s("Transform"))
                    .font(DroppyUI.display(16, .semibold))
                    .foregroundStyle(DroppyUI.text)
                Text(subtitle)
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(subtitle)
            }
            Spacer(minLength: 8)
            if !run.phase.isIdle {
                Button { run.reset() } label: {
                    Text(L10n.s("Back"))
                        .font(DroppyUI.bodyFont(.semibold))
                        .foregroundStyle(DroppyUI.text)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .liquidGlassPill(in: Capsule(style: .continuous), interactive: true, darkVeil: 0.18)
                }
                .buttonStyle(DroppyPressStyle())
                .help(L10n.s("Back"))
            }
            Button { onClose?() } label: {
                Text(L10n.s("Close"))
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(DroppyUI.text)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .liquidGlassPill(in: Capsule(style: .continuous), interactive: true, darkVeil: 0.18)
            }
            .buttonStyle(DroppyPressStyle())
            .keyboardShortcut(.cancelAction)
            .help(L10n.s("Close"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var subtitle: String {
        if urls.count == 1 { return urls[0].lastPathComponent }
        return L10n.f("%lld files selected", urls.count)
    }

    // MARK: - Idle content

    @ViewBuilder
    private var content: some View {
        switch run.phase {
        case .idle:
            if let selection {
                detail(selection)
            } else {
                grid
            }
        case .running:
            running
        case .done(let result):
            resultView(result)
        case .failed(let message):
            failure(message)
        }
    }

    private var grid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(Self.sections, id: \.self) { section in
                    let kinds = TransformKind.allCases.filter { $0.section == section }
                    if !kinds.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Text(L10n.s(section).uppercased())
                                    .font(DroppyUI.captionFont(.semibold))
                                    .foregroundStyle(DroppyUI.textTertiary)
                                    .accessibilityAddTraits(.isHeader)
                                NotchHairline()
                            }
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                                ForEach(kinds) { tile($0) }
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .bottomScrollFade(16)
    }

    private func tile(_ kind: TransformKind) -> some View {
        let reason = kind.unavailableReason
            ?? (TransformRunner.isApplicable(kind, to: urls) ? nil : L10n.s("Not available for these files"))
        return Button {
            if reason == nil { selection = kind }
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: kind.symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(reason == nil ? DroppyUI.text : DroppyUI.textTertiary)
                    .frame(width: 22, height: 22)
                    .background(
                        (reason == nil ? DroppyUI.mint : Color.white).opacity(0.1),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.title)
                        .font(DroppyUI.bodyFont(.semibold))
                        .foregroundStyle(reason == nil ? DroppyUI.text : DroppyUI.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(reason ?? kind.detail)
                        .font(DroppyUI.captionFont())
                        .foregroundStyle(reason == nil ? DroppyUI.textTertiary : DroppyUI.textSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if reason != nil {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(DroppyUI.textTertiary)
                        .padding(.top, 2)
                }
            }
            .padding(9)
            .frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)
            .background {
                if reason == nil {
                    Color.clear.notchSurface()
                } else {
                    RoundedRectangle(cornerRadius: NotchMetrics.surfaceCorner, style: .continuous)
                        .fill(Color.white.opacity(0.025))
                        .overlay {
                            RoundedRectangle(cornerRadius: NotchMetrics.surfaceCorner, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.06), lineWidth: 0.6)
                        }
                }
            }
            .opacity(reason == nil ? 1 : 0.56)
        }
        .buttonStyle(DroppyPressStyle())
        .disabled(reason != nil)
        .help(reason ?? kind.detail)
        .accessibilityLabel(kind.title)
        .accessibilityHint(reason ?? kind.detail)
    }

    // MARK: - Detail

    private func detail(_ kind: TransformKind) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: kind.symbol)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(DroppyUI.mint)
                        .frame(width: 32, height: 32)
                        .background(DroppyUI.mint.opacity(0.13), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(kind.title)
                            .font(DroppyUI.display(14, .semibold))
                            .foregroundStyle(DroppyUI.text)
                        Text(kind.detail)
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(DroppyUI.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .notchSurface()

                if hasOptions(for: kind) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L10n.s("Details").uppercased())
                            .font(DroppyUI.captionFont(.semibold))
                            .foregroundStyle(DroppyUI.textTertiary)
                            .accessibilityAddTraits(.isHeader)
                        controls(for: kind)
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(DroppyUI.text)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .notchSurface()
                }

                VStack(alignment: .leading, spacing: 8) {
                    Toggle(L10n.s("Choose a destination folder"), isOn: $usesCustomFolder)
                        .font(DroppyUI.bodyFont())
                        .toggleStyle(DroppySwitchStyle())
                    if usesCustomFolder {
                        HStack(spacing: 8) {
                            Label(destination?.lastPathComponent ?? L10n.s("Same folder as the original"), systemImage: "folder")
                                .font(DroppyUI.bodyFont())
                                .foregroundStyle(DroppyUI.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(destination?.path ?? L10n.s("Same folder as the original"))
                            Spacer(minLength: 4)
                            Button(L10n.s("Choose…")) { chooseFolder() }
                                .buttonStyle(DroppyPressStyle())
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .notchSurface()
            }
            .padding(16)
        }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 8) {
                Button(L10n.s("Back")) { selection = nil }
                    .buttonStyle(DroppyPressStyle())
                Spacer(minLength: 4)
                Button(L10n.f("Run %@", kind.title)) {
                    run.start(kind, folder: usesCustomFolder ? destination : nil)
                }
                .buttonStyle(DroppyButtonStyle(kind: .primary, compact: true))
                .keyboardShortcut(.defaultAction)
                .accessibilityHint(kind.detail)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(DroppyUI.window.opacity(0.98))
            .overlay(alignment: .top) {
                Rectangle().fill(DroppyUI.stroke).frame(height: 1)
            }
        }
    }

    private func hasOptions(for kind: TransformKind) -> Bool {
        switch kind {
        case .compressImage, .compressVideo, .resizeImage, .rotateImage,
             .trimVideo, .makeGIF, .splitPDF:
            return true
        case .zip, .unzip, .tarArchive, .untar, .extract7zRAR,
             .combinePDF, .compressPDF, .stripMetadata, .removeBackground:
            return false
        }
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
                .frame(height: 24)
                .accessibilityLabel(L10n.s("Pages, e.g. 1-3, 5"))
        default:
            EmptyView()
        }
    }

    // MARK: - Running

    private var running: some View {
        VStack(spacing: 14) {
            Image(systemName: "wand.and.stars")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(DroppyUI.mint)
                .frame(width: 52, height: 52)
                .background(DroppyUI.mint.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityHidden(true)
            Text(L10n.s("Working on your files…"))
                .font(DroppyUI.display(14, .semibold))
                .foregroundStyle(DroppyUI.text)
            if let rawFraction = run.progress?.fraction {
                let fraction = rawFraction.isFinite ? min(1, max(0, rawFraction)) : 0
                let percent = Int((fraction * 100).rounded())
                VStack(spacing: 6) {
                    ProgressView(value: fraction)
                        .progressViewStyle(.linear)
                        .frame(width: 240)
                        .accessibilityLabel(L10n.s("Working on your files…"))
                        .accessibilityValue("\(percent)%")
                    Text("\(percent)%")
                        .font(DroppyUI.number(10.5))
                        .foregroundStyle(DroppyUI.textSecondary)
                        .monospacedDigit()
                }
            } else {
                ProgressView()
                    .progressViewStyle(.circular)
                    .controlSize(.large)
                    .accessibilityLabel(L10n.s("Working on your files…"))
            }
            Text(urls.count == 1 ? urls[0].lastPathComponent : L10n.f("%lld files selected", urls.count))
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.textTertiary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Result

    private func resultView(_ result: TransformResult) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(DroppyUI.mint)
                    .frame(width: 32, height: 32)
                    .background(DroppyUI.mint.opacity(0.13), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.s("Done"))
                        .font(DroppyUI.display(15, .semibold))
                        .foregroundStyle(DroppyUI.text)
                    if let note = result.note {
                        Text(note)
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(DroppyUI.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(L10n.s("Keep originals — every result gets a new name. Your input files are never changed."))
                            .font(DroppyUI.bodyFont())
                            .foregroundStyle(DroppyUI.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .notchSurface()

            if result.outputs.isEmpty {
                Text(L10n.s("No current result"))
                    .font(DroppyUI.bodyFont())
                    .foregroundStyle(DroppyUI.textSecondary)
                    .padding(.top, 12)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(result.outputs, id: \.self) { output in
                            Button {
                                NSWorkspace.shared.activateFileViewerSelecting([output])
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "folder.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(DroppyUI.mint)
                                    Text(output.lastPathComponent)
                                        .font(DroppyUI.bodyFont())
                                        .foregroundStyle(DroppyUI.text)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                        .help(output.path)
                                    Spacer(minLength: 6)
                                    Text(L10n.s("Reveal in Finder"))
                                        .font(DroppyUI.captionFont())
                                        .foregroundStyle(DroppyUI.textTertiary)
                                    Image(systemName: "arrow.right")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(DroppyUI.textTertiary)
                                }
                                .padding(10)
                                .notchSurface()
                            }
                            .buttonStyle(DroppyPressStyle())
                            .accessibilityLabel(L10n.f("%@. %@", L10n.s("Reveal in Finder"), output.lastPathComponent))
                        }
                    }
                }
                .frame(maxHeight: 230)
                .padding(.top, 12)
            }

            Spacer(minLength: 12)

            Button(L10n.s("Done")) { onClose?() }
                .buttonStyle(DroppyButtonStyle(kind: .primary, compact: true))
                .keyboardShortcut(.defaultAction)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Failure

    private func failure(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(DroppyUI.font(26))
                .foregroundStyle(DroppyUI.amber)
                .frame(width: 56, height: 56)
                .background(DroppyUI.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .accessibilityHidden(true)
            Text(message)
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 320)
            HStack(spacing: 8) {
                Button(L10n.s("Back")) { selection = nil }
                    .buttonStyle(DroppyPressStyle())
                Button(L10n.s("Try again")) { run.reset() }
                    .buttonStyle(DroppyButtonStyle(kind: .primary, compact: true))
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: 260)
    }

    // MARK: - Footer

    private var keepOriginals: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "lock.shield")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(DroppyUI.mint)
                .accessibilityHidden(true)
            Text(L10n.s("Keep originals — every result gets a new name. Your input files are never changed."))
                .font(DroppyUI.bodyFont())
                .foregroundStyle(DroppyUI.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.s("Choose")
        panel.title = L10n.s("Choose a destination folder")
        if panel.runModal() == .OK { destination = panel.url }
    }
}
