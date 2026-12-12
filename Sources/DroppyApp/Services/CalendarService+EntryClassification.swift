import Foundation

extension CalendarEntry {
    func occurs(in dayInterval: Range<Date>) -> Bool {
        start < dayInterval.upperBound && (end > dayInterval.lowerBound || start >= dayInterval.lowerBound)
    }

    func occurs(on day: Date, calendar: Calendar = .current) -> Bool {
        let startOfDay = calendar.startOfDay(for: day)
        guard let nextDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) else { return false }
        return occurs(in: startOfDay..<nextDay)
    }

    /// "Home Learning Maths T1W8 [Grade 11 A Level Mathematics (Year 1)]"
    /// becomes ("Home Learning Maths T1W8", "Mathematics (Year 1)").
    var homeworkParts: (title: String, subject: String?) {
        guard title.hasSuffix("]"), let range = title.range(of: " [", options: .backwards) else {
            return (title, nil)
        }
        let name = String(title[..<range.lowerBound])
        var subject = String(title[range.upperBound...].dropLast())
        for prefix in ["Grade 11 A Level ", "Grade 11 ", "A Level "] {
            if subject.hasPrefix(prefix) { subject.removeFirst(prefix.count) }
        }
        return (name, subject.isEmpty ? nil : subject)
    }

    private static let assessmentKeywords = ["test", "tests", "exam", "exams", "quiz", "mock", "mocks"]

    /// Tests, exams and quizzes: a timetabled exam, or homework whose title
    /// names one ("Maths Cycle Test"). Practice for an assessment is not one.
    var isAssessment: Bool {
        if category == "exams" { return true }
        // Zero-allocation ASCII word scan over the title portion before " [...]".
        let titleSlice: Substring
        if title.hasSuffix("]"), let bracket = title.range(of: " [", options: .backwards) {
            titleSlice = title[..<bracket.lowerBound]
        } else {
            titleSlice = title[...]
        }
        let utf8 = titleSlice.utf8
        var idx = utf8.startIndex
        let end = utf8.endIndex
        @inline(__always)
        func isASCIILetter(_ b: UInt8) -> Bool {
            (b >= 65 && b <= 90) || (b >= 97 && b <= 122)
        }
        while idx < end {
            while idx < end, !isASCIILetter(utf8[idx]) { utf8.formIndex(after: &idx) }
            let wordStart = idx
            while idx < end, isASCIILetter(utf8[idx]) { utf8.formIndex(after: &idx) }
            let len = utf8.distance(from: wordStart, to: idx)
            if len == 4 || len == 5 {
                if Self.matchesAssessmentWord(utf8, from: wordStart, length: len) {
                    return true
                }
            }
        }
        return false
    }

    private static func matchesAssessmentWord(
        _ utf8: Substring.UTF8View,
        from start: String.Index,
        length: Int
    ) -> Bool {
        @inline(__always)
        func lower(_ b: UInt8) -> UInt8 { (b >= 65 && b <= 90) ? (b &+ 32) : b }
        let i0 = start
        let i1 = utf8.index(after: i0)
        let i2 = utf8.index(after: i1)
        let i3 = utf8.index(after: i2)
        let c0 = lower(utf8[i0])
        let c1 = lower(utf8[i1])
        let c2 = lower(utf8[i2])
        let c3 = lower(utf8[i3])
        if length == 4 {
            // "test", "exam", "quiz", "mock"
            return (c0 == 116 && c1 == 101 && c2 == 115 && c3 == 116)
                || (c0 == 101 && c1 == 120 && c2 == 97 && c3 == 109)
                || (c0 == 113 && c1 == 117 && c2 == 105 && c3 == 122)
                || (c0 == 109 && c1 == 111 && c2 == 99 && c3 == 107)
        }
        let i4 = utf8.index(after: i3)
        let c4 = lower(utf8[i4])
        guard c4 == 115 else { return false } // trailing 's'
        // "tests", "exams", "mocks"
        return (c0 == 116 && c1 == 101 && c2 == 115 && c3 == 116)
            || (c0 == 101 && c1 == 120 && c2 == 97 && c3 == 109)
            || (c0 == 109 && c1 == 111 && c2 == 99 && c3 == 107)
    }

    /// A Canvas deadline, as opposed to something happening at a time. Canvas
    /// also files timetabled support lessons under homework; those aren't.
    var isHomeworkDeadline: Bool {
        category == "canvas-homework" && !TimetableSource.isSupportSession(title)
    }

    var scheduleCategory: ScheduleCategory {
        if isAssessment { return .test }
        if isHomeworkDeadline { return .homework }
        switch category {
        case "sch-break", "sch-lunch", "sch-free": return .breaks
        case nil: return .event
        default: return .lesson
        }
    }

    private static let classCodeSuffixRegex = try! NSRegularExpression(pattern: #"\s*\(\d{1,2}[A-Za-z]*/[^)]*\)\s*$"#)

    /// The title without the class code Canvas appends, "(11R/Geog-A/S)".
    var homeworkDisplayTitle: String {
        let title = homeworkParts.title
        guard title.contains("(") else { return title.trimmingCharacters(in: .whitespaces) }
        let nsRange = NSRange(location: 0, length: (title as NSString).length)
        return Self.classCodeSuffixRegex
            .stringByReplacingMatches(in: title, range: nsRange, withTemplate: "")
            .trimmingCharacters(in: .whitespaces)
    }

    var homeworkShortSubject: String? {
        homeworkParts.subject?.split(separator: " ").first.map(String.init)
    }
}

/// What a schedule entry is, in the order the day lists them.
enum ScheduleCategory: String, CaseIterable, Sendable {
    case test, homework, lesson, breaks, event

    var title: String {
        switch self {
        case .test: "Tests"
        case .homework: "Homework"
        case .lesson: "Lessons"
        case .breaks: "Breaks"
        case .event: "Events"
        }
    }
}

