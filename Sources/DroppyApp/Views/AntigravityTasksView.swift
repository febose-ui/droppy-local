import SwiftUI

/// A task browser inside the Agents page, using the same fixed island height.
struct AntigravityTasksView: View {
    enum Pane: String, CaseIterable {
        case progress, usage

        var title: String {
            switch self {
            case .progress: L10n.s("Progress")
            case .usage: L10n.s("Usage")
            }
        }
    }

    let hosted: [AgentSession]
    let hidden: [String]
    let initialID: String?
    let preview: (tasks: [AntigravityTask], updates: [AntigravityUpdate])?
    let onBack: () -> Void

    @State private var pane: Pane
    @State private var selectedID: String?
    @State private var local: [AntigravityTask] = []
    @State private var detail: (id: String, updates: [AntigravityUpdate])?
    @State private var loaded = false

    init(hosted: [AgentSession] = [], hidden: [String] = [], initialID: String? = nil,
         initialPane: Pane = .progress, preview: (tasks: [AntigravityTask], updates: [AntigravityUpdate])? = nil,
         onBack: @escaping () -> Void) {
        self.hosted = hosted
        self.hidden = hidden
        self.initialID = initialID
        self.preview = preview
        self.onBack = onBack
        _pane = State(initialValue: initialPane)
    }

    private var tasks: [AntigravityTask] {
        Array(AntigravityTask.visible(preview?.tasks ?? local, hosted: hosted, hidden: hidden).prefix(20))
    }

    private var selected: AntigravityTask? {
        tasks.first { $0.id == (selectedID ?? initialID) } ?? tasks.first
    }

    var body: some View {
        IslandPageTemplate(icon: "sparkles", iconTint: DroppyUI.mint, title: AgentSession.Tool.antigravity.rawValue, subtitle: "",
                           trailingHeader: { tabs }) {
            HStack(alignment: .top, spacing: DroppyUI.Space.m) {
                VStack(alignment: .leading, spacing: DroppyUI.Space.s) {
                    Button(action: onBack) {
                        Label(L10n.s("Agents"), systemImage: "chevron.left")
                            .font(DroppyUI.bodyFont(.semibold))
                            .frame(minHeight: 26)
                            .foregroundStyle(DroppyUI.textSecondary)
                    }
                    .buttonStyle(DroppyPressStyle())
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(tasks) { task in taskButton(task) }
                        }
                    }
                    .scrollIndicators(.hidden)
                    Button {
                        AgentLauncher.open(tool: .antigravity, fallback: {})
                    } label: {
                        Label(L10n.s("New task"), systemImage: "plus")
                            .font(DroppyUI.bodyFont(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 29)
                            .background(DroppyUI.cardRaised, in: RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(DroppyPressStyle())
                    .help(L10n.s("Start a task in Antigravity"))
                }
                .frame(width: 135 * min(DroppyUI.typeScale, 1.3))

                Rectangle().fill(DroppyUI.stroke).frame(width: 1)

                if let selected {
                    detailPane(selected)
                } else {
                    VStack(alignment: .leading) {
                        if loaded || preview != nil {
                            Text(L10n.s("No Antigravity tasks found"))
                                .font(DroppyUI.emphasisFont())
                                .foregroundStyle(DroppyUI.textSecondary)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                }
            }
            .padding(.bottom, DroppyUI.Space.s)
        }
        .task {
            guard preview == nil else { return }
            while !Task.isCancelled {
                let latest = await AntigravityTaskReader.shared.tasks(now: .now)
                guard !Task.isCancelled else { return }
                if latest != local { local = latest }
                loaded = true
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
            }
        }
        .task(id: pane == .progress ? selected?.id : nil) {
            guard preview == nil, pane == .progress, let id = selected?.id else { return }
            while !Task.isCancelled {
                let updates = await AntigravityTaskReader.shared.updates(for: id)
                guard !Task.isCancelled else { return }
                if detail?.id != id || detail?.updates != updates { detail = (id, updates) }
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
            }
        }
    }

    private var tabs: some View {
        Picker(selection: $pane) {
            ForEach(Pane.allCases, id: \.self) { Text($0.title).tag($0) }
        } label: {
            Text(L10n.s("Antigravity view"))
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    private func taskButton(_ task: AntigravityTask) -> some View {
        let active = task.id == selected?.id
        return Button { selectedID = task.id } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(SecretRedactor.redact(task.session.task))
                    .font(DroppyUI.bodyFont(.semibold))
                    // A 135pt column fits about a dozen characters at large
                    // type; letting the title take a second line there keeps
                    // "Review the checkout changes" recognisable.
                    .lineLimit(DroppyUI.typeScale < 1.2 ? 1 : 2)
                    .fixedSize(horizontal: false, vertical: true)
                Label(status(task.session), systemImage: "circle.fill")
                    .font(DroppyUI.captionFont(.medium))
                    .foregroundStyle(tint(task.session))
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 42 * min(DroppyUI.typeScale, 1.3), alignment: .leading)
            .background(active ? DroppyUI.cardRaised : .clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityAddTraits(active ? [.isSelected] : [])
        .help(SecretRedactor.redact(task.session.task))
    }

    private func detailPane(_ task: AntigravityTask) -> some View {
        VStack(alignment: .leading, spacing: DroppyUI.Space.s) {
            HStack(spacing: 7) {
                AgentToolTile(tool: AgentSession.Tool.antigravity.rawValue, size: 23)
                VStack(alignment: .leading, spacing: 2) {
                    Text(SecretRedactor.redact(task.session.task))
                        .font(DroppyUI.emphasisFont(.semibold))
                        .lineLimit(2)
                    Text(SecretRedactor.redact(task.session.project))
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textSecondary)
                        .lineLimit(1)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: DroppyUI.Space.s) {
                    switch pane {
                    case .progress: progress(task)
                    case .usage: usage(task)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
            Button {
                AgentLauncher.open(task.session, fallback: {})
            } label: {
                Label(task.session.via == .antigravity ? L10n.s("Open in T3 Code") : L10n.s("Open in Antigravity"),
                      systemImage: "arrow.up.right.square")
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(DroppyUI.textSecondary)
                    .frame(minHeight: 29)
            }
            .buttonStyle(DroppyPressStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func progress(_ task: AntigravityTask) -> some View {
        Label(status(task.session), systemImage: "circle.fill")
            .font(DroppyUI.bodyFont(.semibold))
            .foregroundStyle(tint(task.session))
        let updates = preview?.updates ?? (detail?.id == task.id ? detail?.updates : nil) ?? []
        if updates.isEmpty {
            if let reply = task.session.lastReply {
                updateCopy(SecretRedactor.redact(reply))
            } else if task.session.recentSteps.isEmpty {
                updateCopy(L10n.s("No progress updates available yet"))
            }
            ForEach(task.session.recentSteps.suffix(4)) { step in updateCopy(SecretRedactor.redact(step.text)) }
        }
        ForEach(updates) { update in
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.f("Step %lld", update.id))
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(DroppyUI.mint)
                updateCopy(update.text)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DroppyUI.card, in: RoundedRectangle(cornerRadius: 9))
        }
    }

    private func updateCopy(_ text: String) -> some View {
        Text(text)
            .font(DroppyUI.bodyFont())
            .foregroundStyle(DroppyUI.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func usage(_ task: AntigravityTask) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 7, verticalSpacing: 7) {
            metric(L10n.s("Steps recorded"), task.stepCount?.formatted() ?? L10n.s("Unavailable"))
            metric(L10n.s("Last update"), task.updated.formatted(.relative(presentation: .named)))
            metric(L10n.s("Tasks shown"), tasks.count.formatted())
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DroppyUI.card, in: RoundedRectangle(cornerRadius: 9))
        .accessibilityElement(children: .contain)
    }

    private func metric(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(DroppyUI.textSecondary)
            Text(value).foregroundStyle(DroppyUI.text).gridColumnAlignment(.trailing)
        }
        .font(DroppyUI.bodyFont(.medium))
    }

    private func status(_ session: AgentSession) -> String {
        if session.stopped { return L10n.s("Stopped") }
        if session.failed { return L10n.s("Failed") }
        if session.waitingFor != nil { return L10n.s("Needs you") }
        if session.isWorking { return L10n.s("Working") }
        return L10n.s("Idle")
    }

    private func tint(_ session: AgentSession) -> Color {
        if session.waitingFor != nil || session.failed { return DroppyUI.amber }
        return session.isWorking ? DroppyUI.mint : DroppyUI.textSecondary
    }
}
