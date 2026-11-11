import AVFoundation
import Foundation
import Speech

/// Shortcuts and scripts Ask may run, chosen in Settings. Nothing else runs.
enum AskApprovals {
    static let shortcutsKey = "ask.shortcuts.v1"
    static let scriptsKey = "ask.scripts.v1"

    static func shortcuts(_ defaults: UserDefaults = .droppy) -> [String] { defaults.stringArray(forKey: shortcutsKey) ?? [] }
    static func scripts(_ defaults: UserDefaults = .droppy) -> [String: String] {
        defaults.dictionary(forKey: scriptsKey) as? [String: String] ?? [:]
    }
    static func setShortcuts(_ names: [String], _ defaults: UserDefaults = .droppy) { defaults.set(names, forKey: shortcutsKey) }
    static func setScripts(_ scripts: [String: String], _ defaults: UserDefaults = .droppy) { defaults.set(scripts, forKey: scriptsKey) }
}

/// One Ask request from words to receipts: LISTENING → THINKING → NEEDS YOU
/// (the exact actions) → RUNNING → DONE (receipts with undo). Nothing runs
/// before Approve.
@MainActor
final class AskSession: ObservableObject {
    static let shared = AskSession()

    enum Phase: Equatable {
        case idle, listening, thinking, needsYou, running, done
        case failed(String)
    }

    @Published var draft = ""
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var request = ""
    @Published private(set) var proposed: [AskAction] = []
    @Published private(set) var receipts: [AskReceipt] = []
    @Published private(set) var reply = ""
    @Published private(set) var usedAI = false

    var planner = AskPlanner()
    var store: DroppyStore?
    var defaults: UserDefaults = .droppy
    private var messages: [[String: Any]] = []
    private var rounds = 0
    private let speech = SpeechInput()

    var aiAvailable: Bool { planner.key() != nil }

    /// Words in: a direct command runs the local parser; anything else goes
    /// to Claude when a key is set.
    func submit(_ text: String) {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, phase != .thinking, phase != .running else { return }
        reset(keepDraft: false)
        request = words
        if let actions = AskCommandParser.parse(words) {
            usedAI = false
            propose(actions)
            return
        }
        guard aiAvailable else {
            phase = .failed("Try \u{201C}timer 10m review\u{201D}, \u{201C}note \u{2026}\u{201D}, \u{201C}open github.com\u{201D}. Add an Anthropic key in Settings to ask in your own words.")
            return
        }
        usedAI = true
        messages = [["role": "user", "content": words]]
        Task { await askClaude() }
    }

    private func askClaude() async {
        phase = .thinking
        rounds += 1
        do {
            let answer = try await planner.plan(messages: messages, shortcuts: AskApprovals.shortcuts(defaults),
                                                scripts: Array(AskApprovals.scripts(defaults).keys).sorted())
            messages.append(answer.assistant)
            reply = answer.text
            if answer.actions.isEmpty {
                phase = receipts.isEmpty ? .failed(answer.text.isEmpty ? "Nothing to do." : answer.text) : .done
            } else {
                propose(answer.actions)
            }
        } catch AskPlanner.Failure.noKey {
            phase = .failed("Add an Anthropic key in Settings to ask in your own words.")
        } catch AskPlanner.Failure.refused {
            phase = .failed("Claude declined this one.")
        } catch AskPlanner.Failure.http(let status, let message) {
            phase = .failed(status == 401 ? "The Anthropic key was refused. Check it in Settings." : "Claude couldn't answer: \(message)")
        } catch {
            phase = .failed("Couldn't reach Claude. Check the connection.")
        }
    }

    private func propose(_ actions: [AskAction]) {
        proposed = actions
        phase = .needsYou
    }

    /// Return: runs exactly what was shown.
    func approveAll() {
        guard phase == .needsYou, let store else { return }
        let actions = proposed
        phase = .running
        Task {
            let runner = AskRunner(store: store, approvedShortcuts: AskApprovals.shortcuts(defaults), approvedScripts: AskApprovals.scripts(defaults))
            var results: [[String: Any]] = []
            for action in actions {
                let receipt = await runner.run(action)
                receipts.append(receipt)
                results.append(["type": "tool_result", "tool_use_id": action.id,
                                "content": receipt.readResult ?? receipt.text, "is_error": !receipt.succeeded])
            }
            proposed = []
            // Reads go back to Claude, which may propose the next step (shown again).
            if usedAI, actions.contains(where: \.isRead), rounds < 4 {
                messages.append(["role": "user", "content": results])
                await askClaude()
            } else {
                if usedAI { messages.append(["role": "user", "content": results]) }
                phase = .done
            }
        }
    }

    /// Esc: nothing runs.
    func deny() {
        guard phase == .needsYou else { return }
        proposed = []
        phase = receipts.isEmpty ? .idle : .done
        if receipts.isEmpty { request = "" }
    }

    func undo(_ receipt: AskReceipt) {
        guard let index = receipts.firstIndex(where: { $0.id == receipt.id }), !receipts[index].undone, let undo = receipts[index].undo else { return }
        undo()
        receipts[index].undone = true
    }

    func reset(keepDraft: Bool = true) {
        if !keepDraft { draft = "" }
        phase = .idle
        request = ""
        proposed = []
        receipts = []
        reply = ""
        messages = []
        rounds = 0
    }

    /// Fixed states for snapshots.
    func seedForPreview(request: String, proposed: [AskAction], receipts: [AskReceipt], phase: Phase) {
        self.request = request
        self.proposed = proposed
        self.receipts = receipts
        self.phase = phase
        usedAI = true
    }

    // MARK: Talk

    func toggleListening() {
        phase == .listening ? finishListening() : startListening()
    }

    /// Mic button, or the hold-to-talk keys going down: listens on device.
    func startListening() {
        guard phase != .listening, phase != .thinking, phase != .running else { return }
        reset(keepDraft: false)
        phase = .listening
        speech.start { [weak self] text, final in
            guard let self else { return }
            self.draft = text
            if final, self.phase == .listening {
                self.phase = .idle
                self.submit(text)
            }
        } failed: { [weak self] message in
            self?.phase = .failed(message)
        }
    }

    /// The keys let go (or the mic tapped again): stops and hands the words
    /// to Ask, which shows the exact actions before anything runs.
    func finishListening() {
        guard phase == .listening else { return }
        speech.stop()
        phase = .idle
        if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { submit(draft) }
    }
}

/// On-device speech only (`requiresOnDeviceRecognition`): audio never leaves the Mac.
@MainActor
final class SpeechInput {
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    func start(onText: @escaping @MainActor (String, Bool) -> Void, failed: @escaping @MainActor (String) -> Void) {
        SFSpeechRecognizer.requestAuthorization { status in
            Task { @MainActor in
                guard status == .authorized else { return failed("Allow Speech Recognition for Droppy in System Settings to talk.") }
                guard let recognizer = SFSpeechRecognizer(), recognizer.supportsOnDeviceRecognition else {
                    return failed("On-device speech isn't available for this language. Type instead.")
                }
                self.begin(recognizer, onText: onText, failed: failed)
            }
        }
    }

    private func begin(_ recognizer: SFSpeechRecognizer, onText: @escaping @MainActor (String, Bool) -> Void, failed: @escaping @MainActor (String) -> Void) {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        self.request = request
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { return failed("No microphone found.") }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            return failed("Couldn't start the microphone.")
        }
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal ?? false
            Task { @MainActor in
                if let text { onText(text, final) }
                if final || error != nil { self?.stop() }
            }
        }
    }

    func stop() {
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.finish()
        request = nil
        task = nil
    }
}
