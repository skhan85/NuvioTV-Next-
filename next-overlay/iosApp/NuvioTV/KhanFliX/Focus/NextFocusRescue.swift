import Foundation
import UIKit

/// KhanFliX NeXt: the last few steps of a profile pick, kept so a freeze can say where it happened.
/// Written from the main thread and read from the hang watchdog's thread, so it is behind a lock.
nonisolated enum NextBreadcrumbs {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var steps: [String] = []

    static func note(_ step: String) {
        let stamp = Self.clock.string(from: Date())
        lock.lock()
        steps.append("\(stamp) \(step)")
        if steps.count > 8 { steps.removeFirst(steps.count - 8) }
        lock.unlock()
        print("[NeXt] \(step)")
    }

    static var recent: [String] {
        lock.lock(); defer { lock.unlock() }
        return steps
    }

    nonisolated(unsafe) private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()
}

/// KhanFliX NeXt: keeps the remote working on the screen you see, and reports a real hang.
///
/// Saad's Apple TV showed "Switching profiles", then the picker, and then nothing moved. Two
/// different faults look the same from the couch, so this watches for both:
/// - Input stranded: no switching cover is up, yet the window the remote talks to is not the
///   app's window, or nothing on screen has focus. Every second it hands input back to the app's
///   window and asks for focus again, and counts how often it had to.
/// - A real hang: the main thread stops answering. A background thread notices after 4 seconds
///   and saves what was happening; the next launch shows it under "Who's watching?".
@MainActor
final class NextFocusRescue {
    static let shared = NextFocusRescue()
    static let hangReportKey = "khanflix.next.hangReport"

    private var timer: Timer?
    private(set) var rescues = 0
    private var strandedTicks = 0
    private nonisolated(unsafe) var lastMainAnswer = Date()
    private nonisolated(unsafe) var hangSaved = false

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            MainActor.assumeIsolated { NextFocusRescue.shared.tick() }
        }
        startHangWatch()
    }

    /// The hang report saved by the last launch, once (it is cleared as it is read).
    static func takeHangReport() -> String? {
        let defaults = UserDefaults.standard
        guard let report = defaults.string(forKey: hangReportKey) else { return nil }
        defaults.removeObject(forKey: hangReportKey)
        return report
    }

    /// Where the remote really is now, in a few words (also shown on the picker's check line).
    enum FocusPlace: Equatable {
        case onScreen
        case none
        /// The focus system still names an item, but it is not a visible part of the app's window:
        /// a view torn down by a screen rebuild, hidden, or in another window. The remote cannot
        /// move from it, and SwiftUI's own focus value can still claim a tile.
        case lost(String)

        var words: String {
            switch self {
            case .onScreen: return "on screen"
            case .none: return "nothing"
            case .lost(let why): return "lost (\(why))"
            }
        }
    }

    /// Judged from the focus system, never from SwiftUI's focus value (which can be stale).
    static func focusPlace(in main: UIWindow) -> FocusPlace {
        guard let item = UIFocusSystem.focusSystem(for: main)?.focusedItem else { return .none }
        var environment: UIFocusEnvironment? = item
        var host: UIView?
        while let current = environment {
            if let view = current as? UIView { host = view; break }
            environment = current.parentFocusEnvironment
        }
        guard let host else { return .lost("no view") }
        guard let window = host.window else { return .lost("removed") }
        guard window === main else { return .lost("other window") }
        var view: UIView? = host
        while let current = view {
            if current.isHidden || current.alpha < 0.01 { return .lost("hidden") }
            view = current.superview
        }
        let rect = host.convert(host.bounds, to: nil)
        guard rect.width > 1, rect.height > 1, rect.intersects(main.bounds) else { return .lost("off screen") }
        return .onScreen
    }

    /// True when the remote is standing on something visible in the app's own window.
    static var focusIsReal: Bool {
        guard let main = IdentityCoverWindow.mainWindow(), !main.isHidden else { return false }
        return IdentityCoverWindow.activeScene()?.keyWindow === main && focusPlace(in: main) == .onScreen
    }

    /// The picker's check line: a clock that stops if the app hangs, where focus is, and how
    /// often focus had to be put back. A photo of it after a freeze says which fault it was.
    func statusLine(at date: Date) -> String {
        let clock = Self.lineClock.string(from: date)
        guard let main = IdentityCoverWindow.mainWindow() else { return "NeXt check \(clock) · no window" }
        let key = IdentityCoverWindow.activeScene()?.keyWindow
        var parts = ["NeXt check \(clock)", "focus \(Self.focusPlace(in: main).words)"]
        if key !== main { parts.append(IdentityModel.shared.coverVisible ? "cover up" : "input elsewhere") }
        if IdentityModel.shared.coverVisible != IdentityCoverWindow.shared.isVisible { parts.append("cover mismatch") }
        parts.append("fixes \(rescues)")
        return parts.joined(separator: " · ")
    }

    private static let lineClock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private func tick() {
        lastMainAnswer = Date()
        guard UIApplication.shared.applicationState == .active,
              !IdentityModel.shared.coverVisible,
              let main = IdentityCoverWindow.mainWindow(), !main.isHidden else { strandedTicks = 0; return }
        let key = IdentityCoverWindow.activeScene()?.keyWindow
        let place = Self.focusPlace(in: main)
        // Stranded: no key window, a hidden one, or the app's window with nothing visible focused.
        // A different visible window (the system keyboard, for one) is left alone.
        let stranded = key == nil || key?.isHidden == true || (key === main && place != .onScreen)
        guard stranded else { strandedTicks = 0; return }
        rescues += 1
        strandedTicks += 1
        NextBreadcrumbs.note(key !== main ? "rescue \(rescues): no window had the remote" : "rescue \(rescues): focus \(place.words)")
        if strandedTicks >= 3 {
            // Asking politely did not work: make the app's window key again from scratch.
            main.makeKeyAndVisible()
            strandedTicks = 0
        }
        IdentityCoverWindow.restoreFocus(in: main)
        // SwiftUI keeps its own focus value; a stale one blocks every later request for the same
        // tile, so the picker clears it and asks again (see ProfileSelectionView.forceRefocus).
        NotificationCenter.default.post(name: .nextRefocusPicker, object: nil)
    }

    private nonisolated func startHangWatch() {
        let thread = Thread { [weak self] in
            while let self {
                Thread.sleep(forTimeInterval: 1.0)
                DispatchQueue.main.async { self.lastMainAnswer = Date() }
                let silent = Date().timeIntervalSince(self.lastMainAnswer)
                if silent > 4, !self.hangSaved {
                    self.hangSaved = true
                    let steps = NextBreadcrumbs.recent.suffix(4).joined(separator: " › ")
                    UserDefaults.standard.set("NeXt stopped responding last time. Steps: \(steps)", forKey: NextFocusRescue.hangReportKey)
                } else if silent < 2, self.hangSaved {
                    // It recovered on its own: not a hang worth reporting.
                    self.hangSaved = false
                    UserDefaults.standard.removeObject(forKey: NextFocusRescue.hangReportKey)
                }
            }
        }
        thread.name = "NeXt hang watch"
        thread.qualityOfService = .utility
        thread.start()
    }
}

extension Notification.Name {
    /// KhanFliX NeXt: posted when the remote is stranded, so the picker resets its focus value.
    static let nextRefocusPicker = Notification.Name("khanflix.next.refocusPicker")
}
