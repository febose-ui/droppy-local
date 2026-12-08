import OSLog

/// Unified logging categories. Diagnostic strings pass through
/// `SecretRedactor` before they are logged; secrets stay out of unified-log
/// artifacts even when the underlying error text names a token or command.
enum DroppyLog {
    static let launchAtLogin = Logger(subsystem: AppIdentity.bundleID, category: "launch-at-login")
    static let agents = Logger(subsystem: AppIdentity.bundleID, category: "agents")

    static func redactedError(_ logger: Logger, _ message: String) {
        let safe = SecretRedactor.redact(message)
        logger.error("\(safe, privacy: .public)")
    }
}
