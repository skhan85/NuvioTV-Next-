import Foundation

/// KhanFliX: when a Continue Watching title would finish if resumed now, for its meta line:
/// "S1 E3 · 45m left · ends 10:42". The clock time follows the locale's 12/24-hour style
/// without AM/PM, so the line stays short.
enum KhanFliXEndTime {
    nonisolated(unsafe) private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        let format = DateFormatter.dateFormat(fromTemplate: "j:mm", options: 0, locale: .current) ?? "h:mm"
        formatter.dateFormat = format
            .replacingOccurrences(of: "a", with: "")
            .trimmingCharacters(in: .whitespaces)
        return formatter
    }()

    /// "ends 10:42", or nil when the length is unknown or under a minute is left.
    nonisolated static func label(positionMs: Int64, durationMs: Int64, now: Date = Date()) -> String? {
        guard durationMs > 0 else { return nil }
        let remaining = durationMs - max(0, positionMs)
        guard remaining >= 60_000 else { return nil }
        let end = now.addingTimeInterval(Double(remaining) / 1000)
        return "ends " + formatter.string(from: end)
    }
}
