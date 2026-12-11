import AppKit
import Carbon
import Foundation
import SwiftUI

struct ShortcutsSheet: View {
    let group: ShortcutGroup
    @ObservedObject private var center = ShortcutCenter.shared
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(group.title).font(DroppyUI.font(15, .semibold))
            VStack(spacing: 8) {
                ForEach(group.actions) { action in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(action.title).font(DroppyUI.font(13))
                            // A refused registration names its rival; a clean
                            // but colliding combo still earns a quiet warning.
                            if let note = center.conflictNote(for: action) {
                                Text(note)
                                    .font(DroppyUI.font(11))
                                    .foregroundStyle(Color(hex: "#FF9F0A"))
                            } else if let advisory = center.advisories(for: action).first {
                                Text(advisory.message)
                                    .font(DroppyUI.font(11))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        ShortcutField(target: .action(action))
                    }
                }
            }
            HStack {
                Text(L10n.s("Click a shortcut, then press the keys. Delete clears it, Esc cancels."))
                    .font(DroppyUI.font(11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L10n.s("Done")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
        .id(l10n.revision)
    }
}

/// One recorder for both the built-in shortcuts and Pulse's own hotkey. The
/// mechanics are identical; only the target differs.
enum ShortcutRecorderTarget {
    case action(ShortcutAction)
    case launcher
}

@MainActor
struct ShortcutField: View {
    let target: ShortcutRecorderTarget
    @ObservedObject private var center: ShortcutCenter
    @ObservedObject private var launcher: LauncherCenter
    @ObservedObject private var l10n = L10n.shared
    @Environment(\.colorScheme) private var colorScheme
    @State private var isRecording = false
    @State private var monitor: Any?

    init(target: ShortcutRecorderTarget,
         center: ShortcutCenter? = nil,
         launcher: LauncherCenter? = nil) {
        self.target = target
        _center = ObservedObject(wrappedValue: center ?? .shared)
        _launcher = ObservedObject(wrappedValue: launcher ?? .shared)
    }

    private var combo: KeyCombo? {
        switch target {
        case .action(let action): return center.combos[action]
        case .launcher: return launcher.hotkey
        }
    }

    private var targetTitle: String {
        switch target {
        case .action(let action): return action.title
        case .launcher: return L10n.s("Pulse launcher")
        }
    }

    private var statusNote: String? {
        guard case .action(let action) = target else { return nil }
        return center.conflictNote(for: action) ?? center.advisories(for: action).first?.message
    }

    private var instructions: String {
        L10n.s("Click, then press the new key combination. While recording, Delete clears it and Escape cancels.")
    }

    private var helpText: String {
        if let combo {
            return L10n.f("Shortcut %@. Click to change it.", combo.display)
        }
        return L10n.s("No shortcut assigned. Click, then press the keys.")
    }

    static func accessibilityValue(isRecording: Bool, combo: KeyCombo?) -> String {
        if isRecording { return L10n.s("Recording") }
        return combo?.display ?? L10n.s("No shortcut assigned")
    }

    private var accessibilityHint: String {
        guard let statusNote else { return instructions }
        return L10n.f("%@ %@", statusNote, instructions)
    }

    private var controlFill: Color {
        switch (colorScheme, isRecording) {
        case (.dark, true): return .white.opacity(0.16)
        case (.dark, false): return .white.opacity(0.08)
        case (_, true): return .black.opacity(0.12)
        case (_, false): return .black.opacity(0.055)
        }
    }

    private var controlStroke: Color {
        if isRecording { return DroppyUI.accent }
        return colorScheme == .dark ? .white.opacity(0.07) : .black.opacity(0.1)
    }

    var body: some View {
        Button(action: toggleRecording) {
            Text(isRecording ? L10n.s("Press keys…") : combo?.display ?? L10n.s("Record"))
                .font(DroppyUI.font(12, .medium))
                .foregroundStyle(isRecording ? DroppyUI.accent : combo == nil ? .secondary : .primary)
                .lineLimit(1)
                .frame(minWidth: 104)
                .frame(height: 26)
                .background(controlFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(controlStroke, lineWidth: isRecording ? 1.5 : 1)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.f("Shortcut for %@", targetTitle))
        .accessibilityValue(Self.accessibilityValue(isRecording: isRecording, combo: combo))
        .accessibilityHint(accessibilityHint)
        .help(helpText)
        .onDisappear(perform: stop)
        .id(l10n.revision)
    }

    private func toggleRecording() {
        isRecording ? stop() : start()
    }

    private func start() {
        switch target {
        case .action: center.suspend()
        case .launcher: launcher.suspendHotkey()
        }
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            switch Int(event.keyCode) {
            case kVK_Escape:
                stop()
            case kVK_Delete, kVK_ForwardDelete:
                switch target {
                case .action(let action): center.set(nil, for: action)
                // Delete restores the current default, not a hardcoded combo.
                case .launcher: launcher.setHotkey(LauncherCenter.defaultHotkey)
                }
                stop()
            default:
                guard let captured = KeyCombo(event: event) else { return nil }
                switch target {
                case .action(let action): center.set(captured, for: action)
                case .launcher: launcher.setHotkey(captured)
                }
                stop()
            }
            return nil
        }
    }

    private func stop() {
        guard isRecording else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isRecording = false
        switch target {
        case .action: center.resume()
        case .launcher: launcher.resumeHotkey()
        }
    }
}
