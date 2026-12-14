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
                    .help(L10n.s("Agents"))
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
                    .accessibilityHint(L10n.s("Start a task in Antigravity"))
                }
                .frame(width: 135 * min(DroppyUI.typeScale, 1.3))

                Rectangle().fill(DroppyUI.stroke).frame(width: 1)

                if let selected {
                    detailPane(selected)
                } else {
                    placeholder
                }
            }
            .padding(.bottom, DroppyUI.Space.s)
        }
        // The reader polls only while this panel is open, so "Live" is the
        // honest label for a real reading; a fixture preview never claims it.
        .tag(preview == nil && loaded ? L10n.s("Live") : nil, tint: DroppyUI.mint.opacity(0.8))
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

    /// No task selected: the first read shows a spinner, then an empty state
    /// that still offers the app which creates tasks.
    @ViewBuilder
    private var placeholder: some View {
        if loaded || preview != nil {
            VStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(DroppyUI.textSecondary)
                    .accessibilityHidden(true)
                Text(L10n.s("No Antigravity tasks found"))
                    .font(DroppyUI.emphasisFont(.semibold))
                    .foregroundStyle(DroppyUI.textSecondary)
                    .multilineTextAlignment(.center)
                Button {
                    AgentLauncher.open(tool: .antigravity, fallback: {})
                } label: {
                    Label(L10n.s("Open in Antigravity"), systemImage: "arrow.up.right.square")
                        .font(DroppyUI.bodyFont(.semibold))
                        .foregroundStyle(DroppyUI.textSecondary)
                        .frame(minHeight: 26)
                }
                .buttonStyle(DroppyPressStyle())
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .padding(.horizontal, DroppyUI.Space.s)
            .accessibilityElement(children: .contain)
        } else {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                .accessibilityLabel(L10n.s("Antigravity tasks"))
                .accessibilityValue(L10n.s("Reading…"))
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
        let title = SecretRedactor.redact(task.session.task)
        return Button { selectedID = task.id } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(DroppyUI.bodyFont(.semibold))
                    .foregroundStyle(DroppyUI.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 4) {
                    Circle()
                        .fill(tint(task.session))
                        .frame(width: 5, height: 5)
                        .accessibilityHidden(true)
                    Text(status(task.session))
                        .font(DroppyUI.captionFont(.medium))
                        .foregroundStyle(tint(task.session))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(active ? DroppyUI.cardRaised : .clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(DroppyPressStyle())
        .accessibilityLabel(title)
        .accessibilityValue(L10n.f("%@ · %@", status(task.session), SecretRedactor.redact(task.session.project)))
        .accessibilityAddTraits(active ? [.isSelected] : [])
        .help(title)
    }

    private func detailPane(_ task: AntigravityTask) -> some View {
        let title = SecretRedactor.redact(task.session.task)
        let project = SecretRedactor.redact(task.session.project)
        let path = SecretRedactor.redact(task.session.repoPath ?? project)
        return VStack(alignment: .leading, spacing: DroppyUI.Space.s) {
            HStack(spacing: 7) {
                AgentToolTile(tool: AgentSession.Tool.antigravity.rawValue, size: 23)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(DroppyUI.emphasisFont(.semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(title)
                    Text(project)
                        .font(DroppyUI.bodyFont())
                        .foregroundStyle(DroppyUI.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(path)
                }
            }
            .accessibilityElement(children: .combine)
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
            .help(task.session.via == .antigravity ? L10n.s("Open in T3 Code") : L10n.s("Open in Antigravity"))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// The selected task's state and the live read of its steps.
    private func statusRow(_ task: AntigravityTask) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(tint(task.session))
                .frame(width: 5, height: 5)
                .accessibilityHidden(true)
            Text(status(task.session))
                .font(DroppyUI.bodyFont(.semibold))
                .foregroundStyle(tint(task.session))
                .lineLimit(1)
            Spacer(minLength: 4)
            if preview == nil, detail?.id != task.id {
                ProgressView()
                    .controlSize(.mini)
                    .accessibilityLabel(L10n.s("Reading…"))
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func progress(_ task: AntigravityTask) -> some View {
        statusRow(task)
        let updates = preview?.updates ?? (detail?.id == task.id ? detail?.updates : nil) ?? []
        if updates.isEmpty {
            if let reply = task.session.lastReply, !reply.isEmpty {
                updateCard(SecretRedactor.redact(reply))
            } else if task.session.recentSteps.isEmpty {
                updateCard(L10n.s("No progress updates available yet"))
            }
            ForEach(task.session.recentSteps.suffix(4)) { step in
                updateCard(SecretRedactor.redact(step.text))
            }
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
            .accessibilityElement(children: .combine)
        }
    }

    private func updateCard(_ text: String) -> some View {
        updateCopy(text)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DroppyUI.card, in: RoundedRectangle(cornerRadius: 9))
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
                .lineLimit(1)
            Text(value).foregroundStyle(DroppyUI.text).gridColumnAlignment(.trailing)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.9)
        }
        .font(DroppyUI.bodyFont(.medium))
        .accessibilityElement(children: .combine)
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
