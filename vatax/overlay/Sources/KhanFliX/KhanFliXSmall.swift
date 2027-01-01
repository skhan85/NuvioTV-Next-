import Foundation

// Fork: small KhanFliX touches for KhanFliX NeXt (vatax base).

/// "ends 10:42" for a Continue Watching card: when the title would finish if resumed now. The
/// clock follows the locale's 12/24-hour style without AM/PM, so the line stays short.
enum KhanFliXEndTime {
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        let format = DateFormatter.dateFormat(fromTemplate: "j:mm", options: 0, locale: .current) ?? "h:mm"
        formatter.dateFormat = format.replacingOccurrences(of: "a", with: "").trimmingCharacters(in: .whitespaces)
        return formatter
    }()

    static func label(remainingSeconds: Double, now: Date = Date()) -> String? {
        guard remainingSeconds >= 60 else { return nil }
        return "ends \(formatter.string(from: now.addingTimeInterval(remainingSeconds)))"
    }
}

/// Kids profiles: catalog rows on Home drop titles whose genres are clearly not for children.
/// Titles with no genres listed stay (catalogs often leave them out).
enum KhanFliXKids {
    private static let blocked: Set<String> = ["horror", "thriller", "crime", "erotic", "adult", "slasher", "gore", "war"]

    static func allows(_ item: MetaPreview) -> Bool {
        !item.genres.contains { blocked.contains($0.lowercased()) }
    }

    static func filter(_ items: [MetaPreview], kids: Bool) -> [MetaPreview] {
        kids ? items.filter(allows) : items
    }
}
