import SwiftUI

// MARK: - Shared helpers

func islandClock(_ seconds: TimeInterval) -> String {
    let total = Int(seconds.rounded())
    return String(format: "%d:%02d", total / 60, total % 60)
}

func islandShortTime(_ date: Date) -> String {
    date.formatted(date: .omitted, time: .shortened)
}

/// "<1m", "23m", "1h 5m", "2h": time left until a lesson ends or starts.
func islandTimeLeft(_ seconds: TimeInterval) -> String {
    let minutes = Int((seconds / 60).rounded(.up))
    if minutes < 1 { return "<1m" }
    if minutes < 60 { return "\(minutes)m" }
    let hours = minutes / 60, rest = minutes % 60
    return rest == 0 ? "\(hours)h" : "\(hours)h \(rest)m"
}

/// "Today 9:00", "Tomorrow 9:00", "Wed 9:00": homework spans ten days, so a
/// bare time doesn't say when something is due.
func islandDueLabel(_ date: Date, now: Date = Date()) -> String {
    let calendar = Calendar.current
    let time = islandShortTime(date)
    if calendar.isDate(date, inSameDayAs: now) { return "Today \(time)" }
    if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
        return "Tomorrow \(time)"
    }
    return "\(date.formatted(.dateTime.weekday(.abbreviated))) \(time)"
}

extension CalendarService {
    func upcomingEvent(after date: Date) -> CalendarEntry? {
        entries.first { $0.end > date }
    }
}

// MARK: - Small clock and date for the wings

struct IslandClock: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 20)) { context in
            Text(context.date.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 9.5, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.78))
        }
    }
}

struct IslandDate: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            Text(context.date.formatted(.dateTime.weekday(.abbreviated).day()))
                .font(DroppyUI.font(9.5, .semibold))
                .foregroundStyle(.white.opacity(0.86))
                .lineLimit(1)
        }
    }
}

struct NotchContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

@MainActor
final class IslandScreenModel: ObservableObject {
    @Published var screen: NSScreen

    init(screen: NSScreen) {
        self.screen = screen
    }
}

extension View {
    /// A list cut by the page's bottom edge fades out instead of ending
    /// mid-row. Shared by the Agents, Schedule and Homework lists.
    func bottomScrollFade(_ height: CGFloat = 22) -> some View {
        mask {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: height)
            }
        }
    }
}
