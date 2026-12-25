import Foundation
import SharedCore
import SwiftUI

/// KhanFliX NeXt: Speed Report, like the main KhanFliX TV app's. Times the waits people feel, on
/// this Apple TV, so speed work goes after the slowest step instead of a guess:
/// - profile entered → Home's first rows (and app start → first rows on a cold launch),
/// - a title opened → its page filled,
/// - sources opened → the first sources listed, and → the hand-off to Infuse,
/// - a search fired → the first results.
/// Keeps the last 12 of each on this device; Settings › Home Screen › Speed Report shows them.
@MainActor
enum KhanFliXSpeed {
    enum Kind: String, CaseIterable {
        case launchToRows = "Launch → Home rows"
        case profileToRows = "Profile → Home rows"
        case openTitle = "Open a title"
        case sourcesListed = "Sources listed"
        case playToInfuse = "Play → Infuse"
        case searchResults = "Search results"
    }

    private static let keep = 12
    private static var appStart: Date?
    private static var launchMeasured = false
    private static var enteredAt: Date?
    private static var detailAt: Date?
    private static var sourcesAt: Date?
    private static var sourcesListedDone = false
    private static var searchAt: Date?

    // MARK: Marks

    static func appStarted() {
        guard appStart == nil else { return }
        appStart = Date()
        KhanFliXPerf.shared.quietLogs()
    }

    static func profileEntered() { enteredAt = Date() }

    static func homeRows(count: Int) {
        guard count > 0 else { return }
        let now = Date()
        if !launchMeasured, let start = appStart {
            launchMeasured = true
            record(.launchToRows, now.timeIntervalSince(start))
        }
        if let at = enteredAt {
            enteredAt = nil
            record(.profileToRows, now.timeIntervalSince(at))
        }
    }

    static func detailOpened() { detailAt = Date() }

    static func detailFilled() {
        guard let at = detailAt else { return }
        detailAt = nil
        record(.openTitle, Date().timeIntervalSince(at))
    }

    static func sourcesOpened() {
        sourcesAt = Date()
        sourcesListedDone = false
    }

    static func sourcesListed(count: Int) {
        guard count > 0, !sourcesListedDone, let at = sourcesAt else { return }
        sourcesListedDone = true
        record(.sourcesListed, Date().timeIntervalSince(at))
    }

    static func handedOff() {
        guard let at = sourcesAt else { return }
        sourcesAt = nil
        record(.playToInfuse, Date().timeIntervalSince(at))
    }

    static func searchFired() { searchAt = Date() }

    static func searchRows(count: Int) {
        guard count > 0, let at = searchAt else { return }
        searchAt = nil
        record(.searchResults, Date().timeIntervalSince(at))
    }

    // MARK: Storage and report

    private static func key(_ kind: Kind) -> String { "khanflix.speed.\(kind)" }

    private static func record(_ kind: Kind, _ seconds: TimeInterval) {
        guard seconds >= 0, seconds < 600 else { return }
        var runs = UserDefaults.standard.array(forKey: key(kind)) as? [Double] ?? []
        runs.append((seconds * 100).rounded() / 100)
        if runs.count > keep { runs.removeFirst(runs.count - keep) }
        UserDefaults.standard.set(runs, forKey: key(kind))
    }

    /// One line per kind: "median 1.4 s · last 0.9 s · 12 runs", or "no runs yet".
    static func summary(_ kind: Kind) -> String {
        let runs = UserDefaults.standard.array(forKey: key(kind)) as? [Double] ?? []
        guard let last = runs.last else { return "no runs yet" }
        let sorted = runs.sorted()
        let median = sorted[sorted.count / 2]
        return String(format: "median %.1f s · last %.1f s · %d runs", median, last, runs.count)
    }

    static func reset() {
        for kind in Kind.allCases { UserDefaults.standard.removeObject(forKey: key(kind)) }
    }
}
