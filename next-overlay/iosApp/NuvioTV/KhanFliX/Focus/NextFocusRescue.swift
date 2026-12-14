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

    private func tick() {
        lastMainAnswer = Date()
        guard UIApplication.shared.applicationState == .active,
              !IdentityModel.shared.coverVisible,
              let main = IdentityCoverWindow.mainWindow(), !main.isHidden else { return }
        let key = IdentityCoverWindow.activeScene()?.keyWindow
        let focused = UIFocusSystem.focusSystem(for: main)?.focusedItem
        guard key !== main || focused == nil else { return }
        rescues += 1
        NextBreadcrumbs.note(key !== main ? "rescue \(rescues): input was on another window" : "rescue \(rescues): nothing had focus")
        IdentityCoverWindow.restoreFocus(in: main)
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
