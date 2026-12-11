import Foundation

/// Whether dates show in the Mac's time zone or as written in the file.
nonisolated public enum DateDisplayMode: String, Sendable, CaseIterable {
    case local, original
}

nonisolated public enum Formatting {

    public static func fileSize(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    /// "parsed in 3.2 ms"
    public static func parseTime(_ seconds: TimeInterval) -> String {
        let ms = seconds * 1000
        let value = ms < 10 ? ms.formatted(.number.precision(.fractionLength(1))) : ms.formatted(.number.precision(.fractionLength(0)))
        return String(localized: "parsed in \(value) ms", comment: "Subtitle: how long parsing took")
    }

    public static func count(_ n: Int) -> String { n.formatted(.number) }

    /// Short abbreviation of the local time zone, e.g. "MSK" or "GMT+3".
    public static func localZoneName(for date: Date = Date()) -> String {
        TimeZone.current.abbreviation(for: date) ?? TimeZone.current.identifier
    }

    /// Short date and time for tree rows: "8 Dec, 12:12".
    public static func shortDate(_ date: Date, zone: TimeZone) -> String {
        let f = DateFormatter()
        f.timeZone = zone
        f.setLocalizedDateFormatFromTemplate("dMMMHHmm")
        return f.string(from: date)
    }

    /// Long date for the inspector: "8 December 2026, 12:12:07".
    public static func longDate(_ date: Date, zone: TimeZone) -> String {
        let f = DateFormatter()
        f.timeZone = zone
        f.setLocalizedDateFormatFromTemplate("dMMMMyyyyHHmmss")
        return f.string(from: date)
    }

    public static func dayOnly(_ date: Date) -> String {
        let f = DateFormatter()
        f.timeZone = TimeZone(identifier: "UTC")
        f.setLocalizedDateFormatFromTemplate("dMMMMyyyy")
        return f.string(from: date)
    }

    /// "in 3 days" / "2 hours ago".
    public static func relative(_ date: Date, now: Date = Date()) -> String {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        return f.localizedString(for: date, relativeTo: now)
    }

    /// Date text for a tree row, honouring the Local / Original switch.
    public static func rowDate(_ info: DateInfo, mode: DateDisplayMode) -> String {
        if info.source == .dateOnly { return dayOnly(info.date) }
        switch mode {
        case .local:
            return shortDate(info.date, zone: .current) + " " + localZoneName(for: info.date)
        case .original:
            if let off = info.fileOffsetMinutes, let tz = TimeZone(secondsFromGMT: off * 60) {
                return shortDate(info.date, zone: tz) + " " + DateInfo.offsetLabel(off)
            }
            return shortDate(info.date, zone: .current)
        }
    }

    /// Escapes a value for one-line display (line breaks as ⏎).
    public static func oneLine(_ s: String) -> String {
        s.replacingOccurrences(of: "\n", with: "⏎")
    }
}
