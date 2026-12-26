import Foundation

/// The Canvas sync process (`~/studyenhanced-app/canvas-sync`) fetches the
/// school's assignment feed every couple of hours and writes it, atomically, to
/// `~/.config/studyenhanced/canvas-cache.json`. StudyEnhanced only copies that
/// feed into its own store when its window loads, so reading the store alone
/// left the island days behind Canvas. Read-only: Droppy never writes here.
enum CanvasFeedCache {
    static var defaultPath: String {
        AppRuntime.home.appendingPathComponent(".config/studyenhanced/canvas-cache.json").path
    }

    /// Size and modification time, for the timetable's change signature.
    static func stamp(atPath path: String) -> String {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else {
            return "\(path):-"
        }
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? -1
        let stamp = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(path):\(size):\(stamp)"
    }

    /// The cached assignments in the timetable's item shape, or nil when there
    /// is no usable cache: missing, unreadable, malformed, or demo data (the
    /// sync serves sample assignments before a feed is configured, and those
    /// must never show up as real homework).
    static let maxFeedBytes = 16 * 1024 * 1024

    static func events(atPath path: String) -> [[String: Any]]? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              (attrs[.type] as? FileAttributeType) == .typeRegular,
              let size = (attrs[.size] as? NSNumber)?.int64Value,
              size > 0, size <= Int64(maxFeedBytes),
              let data = FileManager.default.contents(atPath: path) else { return nil }
        return events(from: data)
    }

    static func events(from data: Data) -> [[String: Any]]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["events"] as? [[String: Any]] else { return nil }
        if root["demo"] as? Bool == true { return nil }
        // The same normalisation StudyEnhanced applies to the served feed.
        return items.compactMap { item in
            guard let id = item["id"].map({ "\($0)" }), !id.isEmpty,
                  let date = item["date"] as? String, isDay(date) else { return nil }
            var entry: [String: Any] = [
                "id": id,
                "title": (item["title"] as? String) ?? "Untitled assignment",
                "category": "canvas-homework",
                "date": date,
                "startTime": (item["startTime"] as? String) ?? "09:00",
                "endTime": (item["endTime"] as? String) ?? "09:30",
            ]
            if let link = item["link"] as? String { entry["link"] = link }
            if let notes = item["notes"] as? String { entry["notes"] = notes }
            return entry
        }
    }

    /// StudyEnhanced's own merge: with a feed, the store keeps everything that
    /// is not a Canvas entry and takes the feed's Canvas entries instead. An
    /// assignment Canvas no longer lists therefore leaves the island too, and a
    /// moved deadline moves. Nil only when there is neither store nor feed.
    static func merge(stored: [[String: Any]]?, feed: [[String: Any]]?) -> [[String: Any]]? {
        guard let feed else { return stored }
        let kept = (stored ?? []).filter { !isCanvas($0) }
        return kept + feed
    }

    static func isCanvas(_ item: [String: Any]) -> Bool {
        (item["id"] as? String)?.hasPrefix("canvas:") == true
    }

    private static func isDay(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        guard bytes.count == 10, bytes[4] == 45, bytes[7] == 45 else { return false }
        for index in [0, 1, 2, 3, 5, 6, 8, 9] {
            if bytes[index] < 48 || bytes[index] > 57 { return false }
        }
        return true
    }
}
