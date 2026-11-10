import Foundation

/// Explicitly opt-in local diagnostic events. No clipboard text, file names,
/// prompts or credentials are recorded; normal launches perform no file IO.
enum ValidationRecorder {
    private static let queue = DispatchQueue(label: "droppy.validation", qos: .utility)

    static func event(_ name: String, fields: [String: String] = [:]) {
        guard let base = ProcessInfo.processInfo.environment["DROPPY_VALIDATION_LOG"], !base.isEmpty else { return }
        append(name, fields: fields, to: URL(fileURLWithPath: base + ".events.jsonl"))
    }

    static func append(_ name: String, fields: [String: String], to url: URL) {
        let time = Date().timeIntervalSince1970
        queue.async {
            let record: [String: Any] = ["event": name, "time": time, "fields": fields]
            guard var data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) else { return }
            data.append(10)
            if !FileManager.default.fileExists(atPath: url.path) {
                FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            guard let handle = try? FileHandle(forWritingTo: url) else { return }
            defer { try? handle.close() }
            do { try handle.seekToEnd(); try handle.write(contentsOf: data) } catch { }
        }
    }

    static func flush() { queue.sync {} }
}
