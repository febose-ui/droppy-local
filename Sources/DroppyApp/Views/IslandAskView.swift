import SwiftUI

/// Ask, Aria-style: type or talk; Droppy shows the exact actions it would
/// take, nothing runs until you approve, then receipts with undo.
struct IslandAskView: View {
    @ObservedObject var store: DroppyStore
    var island: IslandState?
    @ObservedObject private var session = AskSession.shared
    @ObservedObject private var timers = AskTimerCenter.shared
    @FocusState private var typing: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            IslandPageTemplate(icon: "waveform", iconTint: DroppyUI.mint, title: "Ask", subtitle: "", card: {
                VStack(alignment: .leading, spacing: 10) {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 10) { content(now: context.date) }
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: .infinity)
                    inputBar
                }
            })
            .orb(mood)
            .tag(tag.text, tint: tag.tint)
        }
        .onAppear { session.store = store }
        .onChange(of: typing) { _, focused in
            island?.isEditingText = focused
            island?.lastInteraction = Date()
        }
    }

    private var mood: OrbMood {
        switch session.phase {
        case .idle: .idle
        case .listening, .thinking, .running: .working
        case .needsYou: .waiting
        case .done: .done
        case .failed: .error
        }
    }

    private var tag: (text: String, tint: Color) {
        switch session.phase {
        case .idle: (session.aiAvailable ? "Ready" : "Commands", .white.opacity(0.4))
        case .listening: ("Listening", Color(hex: "#9DB6FF"))
        case .thinking: ("Thinking", Color(hex: "#9DB6FF"))
        case .needsYou: ("Needs you", DroppyUI.amber)
        case .running: ("Running", Color(hex: "#5FD49A"))
        case .done: ("Done", Color(hex: "#5FD49A"))
        case .failed: ("Can't do that", DroppyUI.test)
        }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        if !session.request.isEmpty {
            Text("\u{201C}\(session.request)\u{201D}")
                .font(.system(size: 16))
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
        } else if session.phase == .listening {
            Text(session.draft.isEmpty ? "Listening\u{2026}" : "\u{201C}\(session.draft)\u{201D}")
                .font(.system(size: 16))
                .foregroundStyle(.white.opacity(session.draft.isEmpty ? 0.45 : 1))
        }
        switch session.phase {
        case .idle where session.request.isEmpty:
            suggestions
        case .thinking:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                CapsText("Working out the steps", tint: .white.opacity(0.45), size: 9.5)
            }
        case .failed(let message):
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.6))
                .fixedSize(horizontal: false, vertical: true)
        default:
            EmptyView()
        }
        if !session.receipts.isEmpty { receipts(now: now) }
        if session.phase == .needsYou || session.phase == .running {
            ForEach(session.proposed) { actionCard($0) }
            if session.phase == .needsYou {
                HStack(spacing: 7) {
                    KeycapButton(title: "Approve all", key: "\u{21B5}", style: .primary) { session.approveAll() }
                        .keyboardShortcut(.defaultAction)
                    KeycapButton(title: "Deny", key: "esc") { session.deny() }
                        .keyboardShortcut(.cancelAction)
                    Spacer(minLength: 0)
                    CapsText("Nothing runs until you approve", tint: .white.opacity(0.3), size: 8.5)
                }
            }
        }
        if session.phase == .done, !session.reply.isEmpty, session.proposed.isEmpty {
            Text(session.reply).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func actionCard(_ action: AskAction) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            CapsText(action.title, tint: DroppyUI.amber, size: 10)
            Text(action.detail.isEmpty ? "\u{2014}" : action.detail)
                .font(.system(size: 12.5))
                .foregroundStyle(.white.opacity(0.6))
                .lineLimit(4)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: "#1C1D21"), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func receipts(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            CapsText("Receipts", tint: Color(hex: "#5FD49A"), size: 9.5)
            ForEach(session.receipts) { receipt in
                HStack(spacing: 9) {
                    Image(systemName: receipt.succeeded ? "checkmark" : "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(receipt.succeeded ? Color(hex: "#5FD49A") : DroppyUI.test)
                    Text(line(receipt, now: now))
                        .font(.system(size: 13))
                        .strikethrough(receipt.undone)
                        .foregroundStyle(.white.opacity(receipt.undone ? 0.4 : 0.92))
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    if receipt.undo != nil, !receipt.undone {
                        Button("Undo") { withAnimation { session.undo(receipt) } }
                            .buttonStyle(.plain)
                            .font(NotchType.mono(10.5))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }
            }
        }
    }

    /// "Timer running · 9:59" counts down live.
    private func line(_ receipt: AskReceipt, now: Date) -> String {
        guard let id = receipt.timerID, !receipt.undone else { return receipt.text }
        guard let timer = timers.timers.first(where: { $0.id == id }) else { return "Timer finished" }
        return "Timer running \u{00B7} \(timers.remaining(timer, now: now))"
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 7) {
            CapsText(session.aiAvailable ? "Try" : "Direct commands", tint: .white.opacity(0.35), size: 9)
            ForEach(session.aiAvailable
                    ? ["Grab the notes from this page and save them", "Give me ten minutes to review the PR", "Find last week's invoice"]
                    : ["timer 10m review the PR", "note call the dentist", "open github.com"], id: \.self) { example in
                Button { session.draft = example; session.submit(example) } label: {
                    Text(example)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(.horizontal, 11)
                        .frame(height: 28)
                        .background(.white.opacity(0.06), in: Capsule())
                }
                .buttonStyle(DroppyPressStyle())
            }
            if let combo = ShortcutCenter.shared.combos[.holdToTalk] {
                Text("Hold \(combo.display) anywhere to talk; let go and Ask shows what it would do.")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.4))
            }
            if !session.aiAvailable {
                Text("Add your own Anthropic key in Settings \u{203A} Live Activities \u{203A} Ask to ask in your own words.")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.4))
            }
        }
    }

    private var inputBar: some View {
        HStack(spacing: 8) {
            Button { session.toggleListening() } label: {
                Image(systemName: session.phase == .listening ? "stop.fill" : "mic.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(session.phase == .listening ? .black : .white.opacity(0.8))
                    .frame(width: 28, height: 28)
                    .background(session.phase == .listening ? Color(hex: "#9DB6FF") : .white.opacity(0.08), in: Circle())
            }
            .buttonStyle(DroppyPressStyle())
            .help("Talk (on-device speech)")
            TextField("", text: $session.draft, prompt: Text(session.aiAvailable ? "Ask Droppy\u{2026}" : "timer 10m, note \u{2026}, open \u{2026}").foregroundStyle(.white.opacity(0.35)))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(.white)
                .focused($typing)
                .onSubmit { session.submit(session.draft) }
            if session.phase == .done || session.phase.isFailure {
                Button { withAnimation { session.reset(keepDraft: false) } } label: {
                    CapsText("Clear", tint: .white.opacity(0.45), size: 9)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 6)
        .padding(.trailing, 6)
        .frame(height: 38)
        .background(.white.opacity(0.05), in: Capsule())
        .overlay { Capsule().strokeBorder(.white.opacity(typing ? 0.2 : 0.08), lineWidth: 1) }
        .onTapGesture { island?.makeKey(); typing = true }
    }
}

private extension AskSession.Phase {
    var isFailure: Bool { if case .failed = self { return true } else { return false } }
}
