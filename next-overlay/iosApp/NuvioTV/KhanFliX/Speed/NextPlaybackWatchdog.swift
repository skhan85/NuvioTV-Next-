import Combine
import Foundation

/// Monitors initial playback buffering and triggers automatic fallback to the next prefetched stream
/// if playback stalls beyond `stallTimeoutSeconds`.
@MainActor
final class NextPlaybackWatchdog: ObservableObject {
    static let shared = NextPlaybackWatchdog()

    @Published private(set) var lastFallbackReason: String?
    var stallTimeoutSeconds: TimeInterval = 9.0

    private var timerTask: Task<Void, Never>?
    private var activeStreamUrl: String?

    private init() {}

    func beginAttempt(streamUrl: String, onStall: @escaping @MainActor () -> Void) {
        cancel()
        activeStreamUrl = streamUrl
        lastFallbackReason = nil
        let timeoutNs = UInt64(max(3.0, stallTimeoutSeconds) * 1_000_000_000)
        timerTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: timeoutNs)
            guard !Task.isCancelled, let self, self.activeStreamUrl == streamUrl else { return }
            self.lastFallbackReason = "Stream stalled after \(Int(self.stallTimeoutSeconds))s — switching source"
            NextLanDiagnostics.shared.log("watchdog", "Stall timeout on \(streamUrl); advancing fallback")
            onStall()
        }
    }

    func markPlaying() {
        cancel()
    }

    func cancel() {
        timerTask?.cancel()
        timerTask = nil
        activeStreamUrl = nil
    }
}
