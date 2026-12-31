import Combine
import Darwin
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
///   app's window, or nothing on screen has focus. Every second, for 20 seconds after the
///   switching cover was up, it hands input back to the app's window and asks for focus again,
///   and counts how often it had to.
/// - A real hang: the main thread stops answering. A background thread notices after 4 seconds
///   and saves what was happening; the next launch shows it under "Who's watching?".
@MainActor
final class NextFocusRescue {
    static let shared = NextFocusRescue()
    static let hangReportKey = "khanflix.next.hangReport"

    private var timer: Timer?
    private(set) var rescues = 0
    private var strandedTicks = 0
    /// When the switching cover was last seen up. Outside the profile picker, input is only put
    /// back within `rescueWindow` seconds of that so browsing or playback is left alone. While
    /// the profile picker is on screen (`pickerVisible`), focus rescue stays active without a
    /// timeout (e.g. after Switch Profile or sitting on the picker for >20 s).
    private var coverLastSeen = Date()
    private var pickerVisible = false
    private static let rescueWindow: TimeInterval = 20
    private var coverWatch: AnyCancellable?
    /// When the switching cover went up (nil while it is down), and how often it had to be
    /// taken down because it stayed up (it holds the remote while it is up).
    private var coverUpSince: Date?
    private(set) var coverReleases = 0
    private static let coverLimit: TimeInterval = 15
    private nonisolated(unsafe) var lastMainAnswer = Date()
    private nonisolated(unsafe) var hangSaved = false

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            MainActor.assumeIsolated { NextFocusRescue.shared.tick() }
        }
        // A cover shorter than a tick still opens the window.
        coverWatch = IdentityModel.shared.$coverKind.sink { kind in
            if kind != nil { MainActor.assumeIsolated { NextFocusRescue.shared.coverLastSeen = Date() } }
        }
        startHangWatch()
    }

    func setPickerVisible(_ visible: Bool) {
        pickerVisible = visible
        if visible { coverLastSeen = Date() }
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
        if key !== main {
            // How long the cover has been up, so a photo shows whether the 15 s rescue is due.
            let age = coverUpSince.map { " \(Int(date.timeIntervalSince($0)))s" } ?? ""
            parts.append(IdentityModel.shared.coverVisible ? "cover up\(age)" : "input elsewhere")
        }
        if IdentityModel.shared.coverVisible != IdentityCoverWindow.shared.isVisible { parts.append("cover mismatch") }
        parts.append("fixes \(rescues)")
        if coverReleases > 0 { parts.append("covers freed \(coverReleases)") }
        return parts.joined(separator: " · ")
    }

    private static let lineClock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private func tick() {
        let now = Date()
        lastMainAnswer = now
        if IdentityModel.shared.coverVisible {
            coverLastSeen = now
            // A switch takes a few seconds; a cover still up after 15 is stuck and holds the remote.
            let since = coverUpSince ?? now
            coverUpSince = since
            if now.timeIntervalSince(since) > Self.coverLimit, UIApplication.shared.applicationState == .active {
                coverReleases += 1
                coverUpSince = nil
                IdentityModel.shared.khanflixReleaseStuckCover()
                // Keep what the switch was doing when it stuck, for the picker's report box (the
                // same box as the hang report), so the cause can be found from one photo.
                let steps = NextBreadcrumbs.recent.joined(separator: " › ")
                UserDefaults.standard.set(
                    "A profile switch got stuck and was freed after \(Int(Self.coverLimit)) s. Steps: \(steps)",
                    forKey: Self.hangReportKey
                )
                if let main = IdentityCoverWindow.mainWindow() {
                    main.makeKeyAndVisible()
                    IdentityCoverWindow.restoreFocus(in: main)
                }
                NotificationCenter.default.post(name: .nextRefocusPicker, object: nil)
                return
            }
        } else {
            coverUpSince = nil
            if IdentityCoverWindow.shared.isVisible {
                NextBreadcrumbs.note("rescue: cover window still visible after cover cleared — hiding")
                IdentityCoverWindow.shared.hide()
            }
        }
        guard UIApplication.shared.applicationState == .active,
              !IdentityModel.shared.coverVisible,
              (pickerVisible || now.timeIntervalSince(coverLastSeen) < Self.rescueWindow),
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
        NextMainStack.prepare()
        let thread = Thread { [weak self] in
            var sampledLate = false
            while let self {
                Thread.sleep(forTimeInterval: 1.0)
                DispatchQueue.main.async { self.lastMainAnswer = Date() }
                let silent = Date().timeIntervalSince(self.lastMainAnswer)
                if silent > 4, !self.hangSaved {
                    self.hangSaved = true
                    sampledLate = false
                    Self.saveHangReport()
                } else if silent > 10, self.hangSaved, !sampledLate {
                    // Still stuck: where it sits now is the place that never lets go.
                    sampledLate = true
                    Self.saveHangReport()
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

    /// The steps before the hang and the main thread's call stack, saved for the next launch.
    private nonisolated static func saveHangReport() {
        let steps = NextBreadcrumbs.recent.suffix(6).joined(separator: " › ")
        var report = "NeXt stopped responding last time. Steps: \(steps)"
        if let frames = NextMainStack.sample(), !frames.isEmpty {
            report += "\nStuck in: " + frames.joined(separator: "  |  ")
        } else {
            report += "\nStuck in: (the main thread could not be read)"
        }
        let others = NextMainStack.sampleOthers()
        if !others.isEmpty {
            report += "\nOther threads: " + others.joined(separator: "  ||  ")
        }
        UserDefaults.standard.set(report, forKey: NextFocusRescue.hangReportKey)
        UserDefaults.standard.synchronize()
    }
}

// MARK: - The main thread's call stack during a hang

/// Filled by the signal handler, on the main thread, with its own return addresses.
nonisolated(unsafe) private let nextStackFrames = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: 64)
nonisolated(unsafe) private var nextStackFrameCount: Int32 = 0
nonisolated(unsafe) private var nextStackReady: Int32 = 0

/// KhanFliX NeXt: reads where the main thread is stuck. The hang watch sends the main thread a
/// signal; its handler records the main thread's own call stack, and the watch thread names each
/// frame by its library and offset (the app's own frames are looked up later from the build's
/// symbols).
nonisolated enum NextMainStack {
    nonisolated(unsafe) private static var mainThread: pthread_t?

    /// Called once on the main thread.
    static func prepare() {
        guard Thread.isMainThread, mainThread == nil else { return }
        mainThread = pthread_self()
        var action = sigaction()
        action.__sigaction_u.__sa_handler = { _ in
            nextStackFrameCount = backtrace(nextStackFrames, 64)
            nextStackReady = 1
        }
        sigemptyset(&action.sa_mask)
        action.sa_flags = SA_RESTART
        sigaction(SIGUSR2, &action, nil)
    }

    private struct Frame {
        let image: String
        let offset: UInt
        let symbol: String
        var line: String {
            let name = symbol.count > 70 ? String(symbol.prefix(70)) + "…" : symbol
            return "\(image)+0x\(String(offset, radix: 16)) \(name)"
        }
    }

    /// Signals [thread] and reads the frames its handler recorded, below the handler itself.
    private static func capture(_ thread: pthread_t) -> [Frame]? {
        nextStackReady = 0
        guard pthread_kill(thread, SIGUSR2) == 0 else { return nil }
        var waited = 0
        while nextStackReady == 0, waited < 100 {
            usleep(10_000)
            waited += 1
        }
        guard nextStackReady == 1 else { return nil }
        var frames: [Frame] = []
        for index in 0..<Int(nextStackFrameCount) {
            guard let address = nextStackFrames[index] else { continue }
            var info = Dl_info()
            var image = "?"
            var symbol = ""
            var offset: UInt = 0
            if dladdr(address, &info) != 0 {
                if let name = info.dli_fname { image = (String(cString: name) as NSString).lastPathComponent }
                if let base = info.dli_fbase { offset = UInt(bitPattern: address) &- UInt(bitPattern: base) }
                if let name = info.dli_sname { symbol = String(cString: name) }
            }
            frames.append(Frame(image: image, offset: offset, symbol: symbol))
        }
        // The first frames are the handler itself; the interrupted code starts after _sigtramp.
        if let tramp = frames.firstIndex(where: { $0.symbol.contains("sigtramp") }) {
            return Array(frames.dropFirst(tramp + 1))
        }
        return Array(frames.dropFirst())
    }

    /// From the watch thread: the main thread's frames below the signal handler, or nil.
    static func sample() -> [String]? {
        guard let main = mainThread, let frames = capture(main) else { return nil }
        return frames.prefix(22).map(\.line)
    }

    /// From the watch thread: every other thread that is running the app's own code, as its first
    /// system frame (where it waits) and the app's own frames, so a lock holder can be named.
    static func sampleOthers() -> [String] {
        guard let main = mainThread else { return [] }
        let me = pthread_self()
        var list: thread_act_array_t?
        var count: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let list else { return [] }
        var threads: [pthread_t] = []
        for index in 0..<Int(count) {
            let port = list[index]
            if let thread = pthread_from_mach_thread_np(port),
               pthread_equal(thread, main) == 0, pthread_equal(thread, me) == 0 {
                threads.append(thread)
            }
            mach_port_deallocate(mach_task_self_, port)
        }
        vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: list)),
                      vm_size_t(Int(count) * MemoryLayout<thread_act_t>.stride))
        var lines: [String] = []
        for thread in threads {
            guard let frames = capture(thread) else { continue }
            let own = frames.filter { $0.image == "NuvioTV" }
            guard !own.isEmpty else { continue }
            var parts: [String] = []
            if let wait = frames.first { parts.append(wait.line) }
            parts += own.prefix(10).map { "NuvioTV+0x\(String($0.offset, radix: 16))" }
            lines.append("T\(lines.count + 1): " + parts.joined(separator: " "))
            if lines.count >= 5 { break }
        }
        return lines
    }
}

extension Notification.Name {
    /// KhanFliX NeXt: posted when the remote is stranded, so the picker resets its focus value.
    static let nextRefocusPicker = Notification.Name("khanflix.next.refocusPicker")
}
