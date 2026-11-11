import AppKit

if CommandLine.arguments.contains("--agent-report") {
    Task.detached {
        let sessions = await AgentActivityReader().sessions(now: Date())
        let rows: [[String: Any]] = sessions.map { ["id": $0.id, "tool": $0.tool.rawValue, "project": $0.project, "task": $0.task, "activity": $0.activity ?? "", "working": $0.isWorking] }
        let data = try! JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])
        print(String(decoding: data, as: UTF8.self))
        exit(0)
    }
    dispatchMain()
}

MainActor.assumeIsolated {
    AppRuntime.prepareReview()
    if SnapshotRenderer.runIfRequested() {
        exit(0)
    }
    if SettingsReview.runIfRequested() || ShelfReview.runIfRequested() || BasketReview.runIfRequested() || IslandReview.runIfRequested() {
        exit(0)
    }

    let application = NSApplication.shared
    let applicationDelegate = AppDelegate()

    application.setActivationPolicy(.accessory)
    application.delegate = applicationDelegate
    application.run()
}
