import AppKit

if CommandLine.arguments.contains("--agent-report") {
    // CLI process-lifetime worker: dispatchMain is the owner and the process exits when this reporting task finishes.
    Task.detached {
        let sessions = await AgentActivityReader().sessions(now: Date())
        let rows: [[String: Any]] = sessions.map { ["id": $0.id, "tool": $0.tool.rawValue, "project": $0.project, "task": $0.task, "activity": $0.activity ?? "", "working": $0.isWorking] }
        let data = try! JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])
        print(String(decoding: data, as: UTF8.self))
        exit(0)
    }
    dispatchMain()
}

if CommandLine.arguments.contains("--hook-status") {
    // What Settings › Agent hooks shows, read-only.
    let installer = AgentHookInstaller.live
    for agent in AgentHookInstaller.Agent.allCases {
        let status = installer.status(agent)
        print("\(agent.displayName): \(status.summary) · installed \(status.installed) · current \(status.current) · reachable \(status.reachable)"
              + (status.trusted.map { " · trusted \($0)" } ?? "") + (status.stale ? " · stale entries" : ""))
    }
    exit(0)
}

if CommandLine.arguments.contains("--lap-report") {
    // Today's laps read from Claude/Codex logs and T3's hosted-run store, as cards. Read-only.
    // CLI process-lifetime worker: dispatchMain is the owner and the process exits when this reporting task finishes.
    Task.detached {
        let since = Calendar.current.startOfDay(for: Date())
        async let logged = SessionLapReader().laps(since: since, hidden: LapPrivacy.hiddenFolders())
        async let hosted = T3LapReader().laps(since: since, hidden: LapPrivacy.hiddenFolders())
        let laps = LapBoard.merge(hook: [], log: await logged, hosted: await hosted)
        for card in LapBoard.cards(laps) {
            let lanes = card.lanes.map { "\($0.kind.displayName) \(Int($0.agentSeconds / 60))m \($0.stepIns) in \($0.commits.count) commits \($0.steps.count) steps" }
            print("\(card.project) | \(card.title.prefix(50)) | \(Int(card.span / 60))m | focus \(card.focus.map { String(Int($0 * 100)) } ?? "-") | " + lanes.joined(separator: " ; "))
        }
        exit(0)
    }
    dispatchMain()
}

MainActor.assumeIsolated {
    if DropRecipeRelaunchProbe.runIfRequested() {
        exit(0)
    }
    AppRuntime.prepareReview()
    // Opt-in, isolated reviews only; exits here if isolation isn't certain.
    ReviewTrayRoute.preflightOrExit()
    if QuickActionDropReview.runIfRequested() {
        exit(0)
    }
    if SnapshotRenderer.runIfRequested() {
        exit(0)
    }
    if MenuBarPopupReview.runIfRequested() || CommandCenterPerfReview.runIfRequested() || SettingsReview.runIfRequested() || NotesKeyReview.runIfRequested() || ShelfReview.runIfRequested() || BasketReview.runIfRequested() || IslandReview.runIfRequested() {
        exit(0)
    }

    DroppyFonts.prewarmRegistration()
    L10n.prewarmCatalog()

    let application = NSApplication.shared
    let applicationDelegate = AppDelegate()

    // The isolated tray route may never become active: it must not take
    // focus from whatever the owner is using, even for a moment.
    application.setActivationPolicy(ReviewTrayRoute.activationPolicy)
    application.delegate = applicationDelegate
    application.run()
}
