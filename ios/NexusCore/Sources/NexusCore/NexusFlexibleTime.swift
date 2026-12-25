import Foundation

/// Lenient time decoding for v2 APIs. The server normalizes task times to epoch
/// milliseconds, but older gateways/proxies may still hand back ISO-8601 strings
/// or second-based values; one bad timestamp must never fail the whole page.
public enum NexusFlexibleTime {
    /// Values with abs below this threshold are treated as seconds and scaled to ms.
    public static let secondsThreshold: Double = 1e11
    private static let safeLimit: Double = 9_000_000_000_000_000_000

    /// Normalizes an epoch number (seconds or milliseconds) to milliseconds.
    public static func millis(fromEpoch value: Double) -> Int? {
        guard value.isFinite else { return nil }
        let ms = abs(value) < secondsThreshold ? value * 1000.0 : value
        guard ms.isFinite, ms >= -safeLimit, ms <= safeLimit else { return nil }
        return Int(ms.rounded())
    }

    public static func millis(fromEpoch value: Int) -> Int? {
        millis(fromEpoch: Double(value))
    }

    /// Parses a numeric string or ISO-8601 string into epoch milliseconds.
    public static func millis(from string: String) -> Int? {
        let s = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if let numeric = Double(s), numeric.isFinite {
            return millis(fromEpoch: numeric)
        }
        guard let date = parseISO8601(s) else { return nil }
        return millis(fromDate: date)
    }

    /// Best-effort Any-based helper (tests / JSONSerialization callers).
    public static func decodeMillis(_ value: Any?) -> Int? {
        guard let value else { return nil }
        if type(of: value) == Bool.self { return nil }
        if let v = value as? Int { return millis(fromEpoch: v) }
        if let v = value as? Double { return millis(fromEpoch: v) }
        if let v = value as? String { return millis(from: v) }
        return nil
    }

    private static func millis(fromDate date: Date) -> Int? {
        let ms = date.timeIntervalSince1970 * 1000.0
        guard ms.isFinite, ms >= -safeLimit, ms <= safeLimit else { return nil }
        return Int(ms.rounded())
    }

    private static let isoPattern =
        #"^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2}):(\d{2})(?:\.(\d{1,9}))?)?(Z|z|[+-]\d{2}:?\d{2})?$"#

    private static func parseISO8601(_ input: String) -> Date? {
        guard let regex = try? NSRegularExpression(pattern: isoPattern) else { return nil }
        let ns = input as NSString
        let range = NSRange(location: 0, length: ns.length)
        guard let match = regex.firstMatch(in: input, options: [], range: range) else { return nil }
        func group(_ index: Int) -> String? {
            let r = match.range(at: index)
            guard r.location != NSNotFound else { return nil }
            return ns.substring(with: r)
        }
        guard let year = group(1).flatMap(Int.init),
              let month = group(2).flatMap(Int.init),
              let day = group(3).flatMap(Int.init),
              (1...12).contains(month), (1...31).contains(day) else { return nil }
        let hour = group(4).flatMap(Int.init) ?? 0
        let minute = group(5).flatMap(Int.init) ?? 0
        let second = group(6).flatMap(Int.init) ?? 0
        guard (0...23).contains(hour), (0...59).contains(minute), (0...60).contains(second) else { return nil }
        let fraction = group(7) ?? ""
        let nanos: Int
        if fraction.isEmpty {
            nanos = 0
        } else {
            let padded = String((fraction + "000000000").prefix(9))
            nanos = Int(padded) ?? 0
        }
        var offsetSeconds = 0
        if let tz = group(8), !(tz == "Z" || tz == "z") {
            let sign = tz.hasPrefix("-") ? -1 : 1
            let body = String(tz.dropFirst())
            let parts = body.split(separator: ":")
            let hours: Int
            let minutes: Int
            if parts.count > 1 {
                hours = Int(parts[0]) ?? 0
                minutes = Int(parts[1]) ?? 0
            } else if body.count == 4 {
                hours = Int(body.prefix(2)) ?? 0
                minutes = Int(body.suffix(2)) ?? 0
            } else {
                hours = Int(body) ?? 0
                minutes = 0
            }
            offsetSeconds = sign * (hours * 3600 + minutes * 60)
        }
        let timeZone = TimeZone(secondsFromGMT: offsetSeconds) ?? TimeZone(identifier: "UTC") ?? .current
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = second
        components.nanosecond = nanos
        components.timeZone = timeZone
        return calendar.date(from: components)
    }
}

extension KeyedDecodingContainer {
    /// Decodes an epoch time field leniently: Int/Double ms or seconds, numeric or
    /// ISO-8601 string; missing/null/invalid become nil without throwing.
    func nexusDecodeMillis(forKey key: Key) -> Int? {
        if let value = try? decode(Int.self, forKey: key) {
            return NexusFlexibleTime.millis(fromEpoch: value)
        }
        if let value = try? decode(Double.self, forKey: key) {
            return NexusFlexibleTime.millis(fromEpoch: value)
        }
        if let value = try? decode(String.self, forKey: key) {
            return NexusFlexibleTime.millis(from: value)
        }
        return nil
    }

    /// Lenient integer field (not epoch-scaled); missing/null/invalid become nil.
    func nexusDecodeInt(forKey key: Key) -> Int? {
        if let value = try? decode(Int.self, forKey: key) { return value }
        if let value = try? decode(Double.self, forKey: key), value.isFinite {
            return Int(value.rounded())
        }
        if let value = try? decode(String.self, forKey: key) {
            return Int(value.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    func nexusDecodeString(forKey key: Key) -> String? {
        if let value = try? decode(String.self, forKey: key) { return value }
        if let value = try? decode(Int.self, forKey: key) { return String(value) }
        if let value = try? decode(Double.self, forKey: key) { return String(value) }
        return nil
    }
}
