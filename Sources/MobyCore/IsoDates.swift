import Foundation

/// ISO 8601 dates, which the API requires to include a UTC offset. See
/// specifications.md section 10.
public enum IsoDates {

    /// Formats a date with the time zone's offset, such as
    /// "2026-10-27T18:30:00-06:00".
    public static func format(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = timeZone
        var text = formatter.string(from: date)
        // ISO8601DateFormatter writes UTC as "Z"; either is valid.
        if text.hasSuffix("Z"), timeZone.secondsFromGMT(for: date) == 0 { text.removeLast(); text += "+00:00" }
        return text
    }

    /// Parses a date from the API, which always has an offset.
    public static func parse(_ value: String) -> Date? {
        let plain = ISO8601DateFormatter()
        if let date = plain.date(from: value) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value)
    }

    /// Formats a date from the API for display, in the device's time zone, or
    /// returns it unchanged if it can't be parsed.
    public static func display(_ value: String) -> String {
        guard let date = parse(value) else { return value }
        return display(date)
    }

    public static func display(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }
}
