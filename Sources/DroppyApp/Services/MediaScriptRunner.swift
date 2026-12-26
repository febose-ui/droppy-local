import Foundation

enum MediaScriptFailure: Error, Equatable {
    case automationDenied
    case unavailable

    var message: String {
        switch self {
        case .automationDenied: "Music or Spotify access is denied. Allow access in System Settings → Privacy & Security → Automation, then try again."
        case .unavailable: "Couldn’t contact the player. Make sure Music or Spotify is open, then try again."
        }
    }
}

/// AppleScript returns a numeric error envelope, avoiding localized stderr
/// parsing and a second pipe that could block a large metadata reply.
enum MediaScriptRunner {
    static let errorPrefix = "__DROPPY_SCRIPT_ERROR__"

    static func wrapped(_ script: String) -> String {
        "try\n\(script)\non error errorText number errorNumber\nreturn \"\(errorPrefix)\" & errorNumber\nend try"
    }

    static func decode(_ output: String?, status: Int32) -> Result<String?, MediaScriptFailure> {
        guard status == 0 else { return .failure(.unavailable) }
        if let output, output.hasPrefix(errorPrefix), let number = Int(output.dropFirst(errorPrefix.count)) {
            return .failure(number == -1743 || number == -1744 ? .automationDenied : .unavailable)
        }
        return .success(output)
    }

    static func run(_ script: String, completion: @escaping @MainActor @Sendable (Result<String?, MediaScriptFailure>) -> Void) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", wrapped(script)]
        let pipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        DispatchQueue.global(qos: .utility).async {
            do {
                try process.run()
                let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 8, execute: timeout)
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                timeout.cancel()
                let output = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let result = decode(output, status: process.terminationStatus)
                onMain { completion(result) }
            } catch {
                onMain { completion(.failure(.unavailable)) }
            }
        }
    }
}
