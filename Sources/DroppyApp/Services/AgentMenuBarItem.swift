import AppKit
import Combine

/// A menu bar item for the coding agents: how many are working, and a menu of
/// every session. It only exists while there is at least one session, and any
/// entry opens the Agents page.
@MainActor
final class AgentMenuBarItem: NSObject {
    static let enabledKey = "settings.agents.menuBarItem"

    var onOpenAgents: () -> Void = {}
    private var item: NSStatusItem?
    private var observer: AnyCancellable?
    private var shown: [AgentSession] = []
    private var preferencesObserver: NSObjectProtocol?
    private var appliedEnabled = true
    private var appliedShowsTask = false

    func start(monitor: AgentMonitor? = nil) {
        if preferencesObserver == nil {
            preferencesObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
                onMain {
                    guard let self else { return }
                    guard self.appliedEnabled != SettingsKey.bool(Self.enabledKey, default: true) || self.appliedShowsTask != SettingsKey.bool("settings.agents.taskInMenuBar", default: false) else { return }
                    self.update(self.shown)
                }
            }
        }
        observer = (monitor ?? AgentMonitor.shared).$sessions
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.update($0) }
    }

    private func update(_ sessions: [AgentSession]) {
        shown = sessions
        appliedEnabled = SettingsKey.bool(Self.enabledKey, default: true)
        guard !sessions.isEmpty, appliedEnabled else {
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            return
        }
        let item = item ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.item = item
        item.autosaveName = "DroppyLocalAgents"
        let working = sessions.filter(\.isWorking).count
        let image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Agents")
        image?.isTemplate = true
        item.button?.image = image
        item.button?.imagePosition = .imageLeading
        let task = sessions.first(where: \.isWorking)?.task ?? ""
        appliedShowsTask = SettingsKey.bool("settings.agents.taskInMenuBar", default: false)
        item.button?.title = working > 0 ? " \(working)" + (appliedShowsTask ? " · \(task.prefix(24))" : "") : ""
        item.button?.toolTip = Self.headline(sessions) + (task.isEmpty ? "" : " — " + String(task.prefix(160)))
        item.menu = menu(for: sessions)
        if let path = ProcessInfo.processInfo.environment["DROPPY_VALIDATION_LOG"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak item] in
                guard let item else { return }
                let report: [String: Any] = ["visible": item.isVisible, "title": item.button?.title ?? "", "working": working,
                    "frame": item.button?.window.map { NSStringFromRect($0.frame) } ?? "no window",
                    "menu": item.menu?.items.map(\.title) ?? []]
                if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted]) {
                    try? data.write(to: URL(fileURLWithPath: path + ".agents.json"), options: .atomic)
                }
            }
        }
    }

    private func menu(for sessions: [AgentSession]) -> NSMenu {
        let menu = NSMenu()
        let header = NSMenuItem(title: Self.headline(sessions), action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())
        let now = Date()
        for session in sessions.prefix(12) {
            let entry = NSMenuItem(title: Self.title(for: session), action: #selector(openSession(_:)), keyEquivalent: "")
            entry.representedObject = session.id
            if #available(macOS 14.4, *) {
                entry.subtitle = Self.subtitle(for: session, now: now)
            } else {
                entry.toolTip = Self.subtitle(for: session, now: now)
            }
            entry.target = self
            entry.image = NSImage(systemSymbolName: session.isWorking ? "circle.fill" : "circle", accessibilityDescription: nil)
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        let all = NSMenuItem(title: "Open Agents", action: #selector(open), keyEquivalent: "")
        all.target = self
        menu.addItem(all)
        return menu
    }

    @objc private func open() { onOpenAgents() }

    @objc private func openSession(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let session = shown.first(where: { $0.id == id }) else { onOpenAgents(); return }
        AgentLauncher.open(session, fallback: onOpenAgents)
    }

    static func headline(_ sessions: [AgentSession]) -> String {
        let working = sessions.filter(\.isWorking).count
        return "\(working) working \u{00B7} \(sessions.count - working) idle"
    }

    /// "Claude · droppy — Add an agents page", cut to fit a menu.
    static func title(for session: AgentSession, limit: Int = 56) -> String {
        let task = session.task.count > limit ? String(session.task.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "\u{2026}" : session.task
        return "\(session.tool.rawValue) \u{00B7} \(session.project) \u{2014} \(task)"
    }

    static func subtitle(for session: AgentSession, now: Date) -> String {
        let elapsed = agentDuration(now.timeIntervalSince(session.statusSince), showsSeconds: false)
        guard session.isWorking else { return "Idle \(elapsed)" }
        return [session.activity, "working \(elapsed)"].compactMap { $0 }.joined(separator: " \u{00B7} ")
    }
}
