import Foundation

/// Size-bounded appender for Droppy's rare diagnostic log files. Unified
/// logging is the primary boundary; hangs and stack captures are also written
/// as files so they survive a deadlocked UI. Those files must never become
/// process-lifetime unbounded growth, so appends keep only the newest complete
/// lines once the configured byte ceiling is crossed.
enum BoundedLogWriter {
    static let defaultMaximumBytes = 1_048_576
    static let defaultRetainedBytes = 524_288

    private static let lock = NSLock()

    /// Appends one line, truncating the oldest complete lines when the file
    /// would exceed `maximumBytes`. The newest line is always retained unless
    /// it alone exceeds the ceiling; then only its tail can fit. File-system
    /// errors remain intentionally silent here, matching the diagnostic-only
    /// call sites: logging must never crash or hang the feature it describes.
    static func append(
        _ line: String,
        to url: URL,
        maximumBytes: Int = defaultMaximumBytes,
        retainedBytes: Int = defaultRetainedBytes
    ) {
        precondition(maximumBytes > 0)
        let retainedBytes = max(0, min(retainedBytes, maximumBytes - 1))
        lock.lock()
        defer { lock.unlock() }

        var lineData = Data(line.utf8)
        if lineData.last != 0x0A { lineData.append(0x0A)
        }
        let folder = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let existingSize = ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.intValue ?? 0

        guard existingSize + lineData.count > maximumBytes else {
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(lineData)
                try? handle.close()
            } else {
                try? lineData.write(to: url, options: .atomic)
            }
            return
        }

        var tail = Data()
        if let handle = try? FileHandle(forReadingFrom: url) {
            let keep = min(retainedBytes, max(0, maximumBytes - lineData.count - 64))
            let offset = max(0, existingSize - keep)
            if offset > 0 {
                handle.seek(toFileOffset: UInt64(offset))
            }
            tail = handle.readDataToEndOfFile()
            try? handle.close()
            // Start the replacement on a complete line. A partial UTF-8 line
            // fragment is diagnostic noise and makes fixture assertions brittle.
            if let newline = tail.firstIndex(of: 0x0A), newline + 1 < tail.count {
                tail = tail.subdata(in: (newline + 1)..<tail.count)
            } else {
                tail = Data()
            }
        }

        var replacement = Data("# Droppy diagnostic log truncated; newest entries retained\n".utf8)
        replacement.append(tail)
        replacement.append(lineData)
        if replacement.count > maximumBytes {
            replacement = replacement.suffix(maximumBytes)
        }
        try? replacement.write(to: url, options: .atomic)
    }
}
