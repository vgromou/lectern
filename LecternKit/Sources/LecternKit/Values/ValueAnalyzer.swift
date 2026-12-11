import Foundation

/// How a date was written in the file.
public enum DateSource: String, Sendable, Hashable {
    case iso8601, rfc822, dateOnly, unixSeconds, unixMilliseconds
}

public struct DateInfo: Sendable, Hashable {
    public var date: Date
    public var source: DateSource
    /// Offset from UTC in minutes as written in the file; nil when the file gives no zone.
    /// Unix times are always UTC (offset 0).
    public var fileOffsetMinutes: Int?

    /// "UTC", "UTC+03:00", "UTC−05:00" (with a real minus sign).
    public static func offsetLabel(_ minutes: Int) -> String {
        if minutes == 0 { return "UTC" }
        let a = abs(minutes)
        return "UTC" + (minutes < 0 ? "−" : "+") + String(format: "%02d:%02d", a / 60, a % 60)
    }
}

public struct RGBAColor: Sendable, Hashable {
    public var red: Int, green: Int, blue: Int
    public var alpha: Double

    /// Hue in degrees, saturation and lightness in percent (rounded like the mockup).
    public var hsl: (h: Int, s: Int, l: Int) {
        let r = Double(red) / 255, g = Double(green) / 255, b = Double(blue) / 255
        let mx = max(r, g, b), mn = min(r, g, b)
        var h = 0.0, s = 0.0
        let l = (mx + mn) / 2
        if mx != mn {
            let d = mx - mn
            s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn)
            if mx == r { h = (g - b) / d + (g < b ? 6 : 0) }
            else if mx == g { h = (b - r) / d + 2 }
            else { h = (r - g) / d + 4 }
            h *= 60
        }
        return (Int(h.rounded()), Int((s * 100).rounded()), Int((l * 100).rounded()))
    }
}

public enum MediaKind: String, Sendable, Hashable { case image, video }

/// What a scalar value looks like: dates, colours, links, media paths, JSON inside a string.
public struct ValueAnalysis: Sendable, Hashable {
    public var date: DateInfo?
    public var color: RGBAColor?
    public var url: URL?
    public var media: MediaKind?
    /// The string itself holds a JSON object or array.
    public var embeddedJSON: Bool = false

    public init() {}

    public var isEmpty: Bool { date == nil && color == nil && url == nil && media == nil && !embeddedJSON }
}

public enum ValueAnalyzer {

    /// Unix times are recognised only between 2000-01-01 and 2100-01-01.
    static let epochSecondsRange: ClosedRange<Double> = 946_684_800...4_102_444_800

    /// Keys that hold times (`ts`, `createdAt`, `expires_at`, `duration_ms`, …). Port of `EPOCH_KEY`.
    public static func isTimeKey(_ key: String) -> Bool {
        let lower = key
        func hasWordPrefix(_ w: String) -> Bool {
            // (^|_)(ts|time|date)
            if lower.hasPrefix(w) { return true }
            return lower.range(of: "_" + w) != nil
        }
        if hasWordPrefix("ts") || hasWordPrefix("time") || hasWordPrefix("date") { return true }
        if key.hasSuffix("At") || key.hasSuffix("_at") || key.hasSuffix("Ms") || key.hasSuffix("_ms") { return true }
        if key.contains("expires") || key.contains("Expires") || key.contains("created") || key.contains("updated") { return true }
        return false
    }

    /// Analyses a string value.
    public static func analyze(string raw: String, key: String? = nil) -> ValueAnalysis {
        var a = ValueAnalysis()
        guard raw.utf8.count < 2000 else { return a }
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if isURL(s) { a.url = URL(string: s) }
        else if let m = mediaKind(s) { a.media = m }
        if let d = parseISO(s) ?? parseRFC822(s) {
            a.date = d
        } else if let d = parseDateOnly(s) {
            a.date = d
        } else if let key, isTimeKey(key), let d = parseEpoch(s) {
            a.date = d
        }
        a.color = parseColor(s)
        if let f = s.first, f == "{" || f == "[" {
            let doc = JSONParser.parse(s, choice: .json)
            if doc.isParsed, let r = doc.root, doc.isContainer(r) { a.embeddedJSON = true }
        }
        return a
    }

    /// Analyses a JSON number: Unix time when the key names a time.
    public static func analyze(number raw: String, key: String?) -> ValueAnalysis {
        var a = ValueAnalysis()
        if let key, isTimeKey(key), let d = parseEpoch(raw) { a.date = d }
        return a
    }

    // MARK: Parsers

    public static func isURL(_ s: String) -> Bool {
        guard s.hasPrefix("http://") || s.hasPrefix("https://") else { return false }
        let rest = s.drop(while: { $0 != ":" }).dropFirst(3)
        return !rest.isEmpty && !s.contains(where: { $0.isWhitespace || $0 == "\"" })
    }

    public static func mediaKind(_ s: String) -> MediaKind? {
        let ext = (s as NSString).pathExtension.lowercased()
        if ["png", "jpg", "jpeg", "gif", "webp", "heic", "svg"].contains(ext) { return .image }
        if ["mp4", "mov", "m4v", "webm"].contains(ext) { return .video }
        return nil
    }

    /// `#rgb`, `#rrggbb`, `#rrggbbaa`.
    public static func parseColor(_ s: String) -> RGBAColor? {
        guard s.hasPrefix("#") else { return nil }
        var hex = String(s.dropFirst())
        guard [3, 6, 8].contains(hex.count), hex.allSatisfy({ $0.isHexDigit && $0.isASCII }) else { return nil }
        if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
        let v = UInt64(hex, radix: 16)!
        if hex.count == 8 {
            return RGBAColor(red: Int(v >> 24 & 255), green: Int(v >> 16 & 255), blue: Int(v >> 8 & 255), alpha: Double(v & 255) / 255)
        }
        return RGBAColor(red: Int(v >> 16 & 255), green: Int(v >> 8 & 255), blue: Int(v & 255), alpha: 1)
    }

    /// `2026-12-09T11:03[:27[.123]][Z|+03:00|+0300]`. Without a zone the time is local and the offset is nil.
    public static func parseISO(_ s: String) -> DateInfo? {
        let u = Array(s.utf8)
        func digits(_ at: Int, _ n: Int) -> Int? {
            guard at + n <= u.count else { return nil }
            var v = 0
            for k in at..<(at + n) {
                guard u[k] >= 0x30 && u[k] <= 0x39 else { return nil }
                v = v * 10 + Int(u[k] - 0x30)
            }
            return v
        }
        guard u.count >= 16, let y = digits(0, 4), u[4] == 0x2D, let mo = digits(5, 2), u[7] == 0x2D, let d = digits(8, 2),
              u[10] == 0x54, let h = digits(11, 2), u[13] == 0x3A, let mi = digits(14, 2) else { return nil }
        var i = 16
        var sec = 0.0
        if i < u.count, u[i] == 0x3A {
            guard let s2 = digits(i + 1, 2) else { return nil }
            sec = Double(s2)
            i += 3
            if i < u.count, u[i] == 0x2E {
                var j = i + 1
                while j < u.count, u[j] >= 0x30 && u[j] <= 0x39 { j += 1 }
                guard j > i + 1 else { return nil }
                sec += Double("0" + String(decoding: u[i..<j], as: UTF8.self)) ?? 0
                i = j
            }
        }
        var offset: Int? = nil
        if i < u.count {
            if u[i] == 0x5A, i + 1 == u.count { offset = 0; i += 1 }
            else if u[i] == 0x2B || u[i] == 0x2D {
                let sign = u[i] == 0x2D ? -1 : 1
                guard let oh = digits(i + 1, 2) else { return nil }
                var j = i + 3
                if j < u.count, u[j] == 0x3A { j += 1 }
                guard let om = digits(j, 2), j + 2 == u.count else { return nil }
                offset = sign * (oh * 60 + om)
                i = j + 2
            } else { return nil }
        }
        guard i == u.count, (1...12).contains(mo), (1...31).contains(d), h < 24, mi < 60, sec < 61 else { return nil }
        var comps = DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: Int(sec))
        comps.nanosecond = Int(((sec - sec.rounded(.down)) * 1e9).rounded())
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = offset.map { TimeZone(secondsFromGMT: $0 * 60)! } ?? .current
        guard let date = cal.date(from: comps), cal.component(.day, from: date) == d else { return nil }
        return DateInfo(date: date, source: .iso8601, fileOffsetMinutes: offset)
    }

    static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// RFC 822 dates as in RSS: `Tue, 09 Dec 2026 10:15:00 +0300`, zones `GMT`, `UTC`, `UT`, `Z`.
    public static func parseRFC822(_ s: String) -> DateInfo? {
        var parts = s.split(separator: " ").map(String.init)
        if let f = parts.first, f.count == 4, f.hasSuffix(","), f.prefix(3).allSatisfy(\.isLetter) { parts.removeFirst() }
        guard parts.count == 5, let d = Int(parts[0]), (1...2).contains(parts[0].count),
              let mo = months.firstIndex(of: parts[1]), parts[2].count == 4, let y = Int(parts[2]) else { return nil }
        let t = parts[3].split(separator: ":").map { Int($0) }
        guard t.count == 2 || t.count == 3, t.allSatisfy({ $0 != nil }), parts[3].split(separator: ":").allSatisfy({ $0.count == 2 }) else { return nil }
        let zone = parts[4]
        let offset: Int
        if ["GMT", "UTC", "UT", "Z"].contains(zone) { offset = 0 }
        else if zone.count == 5, let sign = zone.first, sign == "+" || sign == "-", let v = Int(zone.dropFirst()) {
            offset = (sign == "-" ? -1 : 1) * (v / 100 * 60 + v % 100)
        } else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: offset * 60)!
        guard let date = cal.date(from: DateComponents(year: y, month: mo + 1, day: d, hour: t[0]!, minute: t[1]!, second: t.count == 3 ? t[2]! : 0)) else { return nil }
        return DateInfo(date: date, source: .rfc822, fileOffsetMinutes: offset)
    }

    /// `2026-12-09` (a calendar day, shown without time).
    public static func parseDateOnly(_ s: String) -> DateInfo? {
        let u = Array(s.utf8)
        guard u.count == 10, u[4] == 0x2D, u[7] == 0x2D,
              let y = Int(s.prefix(4)), let m = Int(s.dropFirst(5).prefix(2)), let d = Int(s.suffix(2)),
              (1...12).contains(m), (1...31).contains(d) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        guard let date = cal.date(from: DateComponents(year: y, month: m, day: d)) else { return nil }
        return DateInfo(date: date, source: .dateOnly, fileOffsetMinutes: nil)
    }

    /// Unix time in seconds or milliseconds between 2000 and 2100.
    public static func parseEpoch(_ s: String) -> DateInfo? {
        guard !s.isEmpty, s.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }), let x = Double(s) else { return nil }
        if epochSecondsRange.contains(x) {
            return DateInfo(date: Date(timeIntervalSince1970: x), source: .unixSeconds, fileOffsetMinutes: 0)
        }
        if epochSecondsRange.contains(x / 1000) {
            return DateInfo(date: Date(timeIntervalSince1970: x / 1000), source: .unixMilliseconds, fileOffsetMinutes: 0)
        }
        return nil
    }
}
