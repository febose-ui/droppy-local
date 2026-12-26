import AppKit
import Combine

/// A session menu hosted by Droppy’s primary item when visible, otherwise by
/// a separate status item. Session actions activate their owner application,
/// falling back to the Agents page when that application is unavailable.
@MainActor
final class AgentMenuBarItem: NSObject {
    static let enabledKey = "settings.agents.menuBarItem"
    /// Agents already live in the island. A second menu-bar presence is
    /// opt-in: otherwise the primary Droppy item gains a bare working count
    /// that reads as duplicate Droppy icons in a crowded menu bar.
    static let enabledByDefault = false

    var onOpenAgents: @MainActor @Sendable () -> Void = {}
    var onOpenDroppyMenu: () -> Void = {}
    var onOpenSettings: () -> Void = {}
    private weak var hostItem: NSStatusItem?
    private var item: NSStatusItem?
    private var observer: AnyCancellable?
    private var shown: [AgentSession] = []
    private var preferencesObserver: NSObjectProtocol?
    private var appliedEnabled = true
    private var appliedShowsTask = false

    isolated deinit {
        observer?.cancel()
        if let preferencesObserver {
            NotificationCenter.default.removeObserver(preferencesObserver)
        }
        releaseItem()
    }

    func start(monitor: AgentMonitor? = nil, hostItem: NSStatusItem? = nil) {
        self.hostItem = hostItem
        if preferencesObserver == nil {
            preferencesObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
                onMain {
                    guard let self else { return }
                    guard self.appliedEnabled != SettingsKey.bool(Self.enabledKey, default: Self.enabledByDefault) || self.appliedShowsTask != SettingsKey.bool(SettingsKey.agentsTaskInMenuBar, default: false) else { return }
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
        appliedEnabled = SettingsKey.bool(Self.enabledKey, default: Self.enabledByDefault)
        guard !sessions.isEmpty, appliedEnabled else {
            releaseItem()
            return
        }
        let target = hostItem.flatMap { $0.isVisible ? $0 : nil }
        if let item, (target != nil && item !== target) || (target == nil && item === hostItem) {
            releaseItem()
        }
        let item = target ?? item ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.item = item
        item.length = NSStatusItem.variableLength
        if item !== hostItem { item.autosaveName = "DroppyLocalAgents" }
        let working = sessions.filter(\.isWorking).count
        let image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: L10n.s("Agents"))
        image?.isTemplate = true
        if item !== hostItem { item.button?.image = image }
        item.button?.imagePosition = .imageLeading
        let task = sessions.first(where: \.isWorking)?.task ?? ""
        appliedShowsTask = SettingsKey.bool(SettingsKey.agentsTaskInMenuBar, default: false)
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

    /// A hidden primary icon may still need a separate agent item. Called after
    /// AppDelegate applies its visibility preference, not on a polling timer.
    func refreshPresentation() { update(shown) }

    private func releaseItem() {
        guard let item else { return }
        if item === hostItem {
            item.menu = nil
            item.button?.title = ""
            item.button?.toolTip = AppIdentity.displayName
            item.length = 30
        } else {
            NSStatusBar.system.removeStatusItem(item)
        }
        self.item = nil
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
            let symbol = session.waitingFor != nil ? "hand.raised.fill" : (session.isWorking ? "circle.fill" : "circle")
            entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        let all = NSMenuItem(title: L10n.s("Open Agents"), action: #selector(open), keyEquivalent: "")
        all.target = self
        menu.addItem(all)
        if item === hostItem {
            menu.addItem(.separator())
            let droppy = NSMenuItem(title: L10n.s("Open Droppy menu\u{2026}"), action: #selector(openDroppy), keyEquivalent: "")
            droppy.target = self
            menu.addItem(droppy)
            let settings = NSMenuItem(title: L10n.s("Settings\u{2026}"), action: #selector(openSettings), keyEquivalent: "")
            settings.target = self
            menu.addItem(settings)
            let quit = NSMenuItem(title: L10n.s("Quit Droppy Local"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
            quit.target = NSApp
            menu.addItem(quit)
        }
        return menu
    }

    @objc private func openDroppy() { onOpenDroppyMenu() }
    @objc private func openSettings() { onOpenSettings() }

    @objc private func open() { onOpenAgents() }

    @objc private func openSession(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let session = shown.first(where: { $0.id == id }) else { onOpenAgents(); return }
        AgentLauncher.open(session, fallback: onOpenAgents)
    }

    static func headline(_ sessions: [AgentSession]) -> String {
        let working = sessions.filter(\.isWorking).count
        let waiting = sessions.filter { $0.waitingFor != nil }.count
        let base = L10n.f("%lld working \u{00B7} %lld idle", working, sessions.count - working)
        return waiting > 0 ? L10n.f("%lld needs you \u{00B7} %@", waiting, base) : base
    }

    /// "Claude · droppy — Add an agents page", cut to fit a menu.
    static func title(for session: AgentSession, limit: Int = 56) -> String {
        let task = session.task.count > limit ? String(session.task.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "\u{2026}" : session.task
        return "\(session.tool.rawValue) \u{00B7} \(session.project) \u{2014} \(task)"
    }

    static func subtitle(for session: AgentSession, now: Date) -> String {
        let elapsed = agentDuration(now.timeIntervalSince(session.statusSince), showsSeconds: false)
        guard session.isWorking else { return L10n.f("Idle %@", elapsed) }
        return [session.activity, L10n.f("working %@", elapsed)].compactMap { $0 }.joined(separator: " \u{00B7} ")
    }
}
