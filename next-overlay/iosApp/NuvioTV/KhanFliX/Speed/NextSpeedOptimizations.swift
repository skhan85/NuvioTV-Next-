import Combine
import Foundation
import SharedCore

/// Preloads streams and add-on subtitles when a Detail screen settles or for the top Continue
/// Watching item on Home, so pressing Play opens a populated picker immediately.
/// Each `(metaId, videoId)` is prefetched at most once every 10 minutes.
/// Off switch: `UserDefaults` key `fork_preload_detail_sources` = false.
enum NextDetailPrefetch {
    static let enabledKey = "fork_preload_detail_sources"
    static let detailDwellNanoseconds: UInt64 = 1_200_000_000
    static let homeDwellNanoseconds: UInt64 = 2_000_000_000
    static let repeatAfter: TimeInterval = 600

    @MainActor private static var recent: [String: Date] = [:]

    @MainActor static func shouldRun(key: String, now: Date = Date()) -> Bool {
        guard UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true else { return false }
        if let at = recent[key], now.timeIntervalSince(at) < repeatAfter { return false }
        if recent.count > 100 { recent.removeAll() }
        recent[key] = now
        return true
    }

    @MainActor static func prefetch(
        type: String,
        videoId: String,
        parentMetaId: String? = nil,
        season: KotlinInt? = nil,
        episode: KotlinInt? = nil
    ) {
        let key = "\(parentMetaId ?? videoId)|\(videoId)"
        guard shouldRun(key: key) else { return }

        PlayerSettingsRepository.shared.ensureLoaded()
        let manualSelection = (PlayerSettingsRepository.shared.uiState.value_ as? PlayerSettingsUiState)?.streamAutoPlayMode == .manual
        StreamsRepository.shared.load(
            type: type,
            videoId: videoId,
            parentMetaId: parentMetaId,
            season: season,
            episode: episode,
            manualSelection: manualSelection
        )
        SubtitleRepository.shared.fetchAddonSubtitles(type: type, videoId: videoId)
    }

    @MainActor static func prefetchContinueWatching(_ entry: WatchProgressEntry) {
        prefetch(
            type: entry.contentType,
            videoId: entry.videoId,
            parentMetaId: entry.parentMetaId,
            season: entry.seasonNumber,
            episode: entry.episodeNumber
        )
    }
}

/// Opens the focused or best-pick stream link ahead (a 1-byte ranged GET, then header + tail
/// warm-up on the redirected final URL) so debrid/CDN redirects are resolved and the file's
/// header/index are hot before Infuse or the built-in player opens. Only the row focus rests on
/// (0.6 s) is warmed, one at a time.
/// Links that return 4xx/5xx (other than 416) are recorded in `dead`.
/// Off switch: `UserDefaults` key `fork_stream_warmup` = false.
@MainActor
final class NextStreamWarmup: ObservableObject {
    static let shared = NextStreamWarmup()
    static let enabledKey = "fork_stream_warmup"

    @Published private(set) var dead: Set<String> = []
    private var warmed: [String: Date] = [:]
    /// The one warm-up running now. Moving to another row cancels it, so scrolling down a long
    /// list no longer starts an 8 MB download for every row the remote passes over (which slowed
    /// the pictures and everything else that needed the network).
    private var current: Task<Void, Never>?
    private var currentURL: String?
    /// How long focus must rest on a row before its link is warmed.
    static let restNanoseconds: UInt64 = 600_000_000
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        return URLSession(configuration: config)
    }()

    func warm(stream: StreamItem) {
        warm(stream.playableDirectUrl, headers: stream.behaviorHints.proxyHeaders?.request)
    }

    func warm(_ urlString: String?, headers: [String: String]? = nil) {
        guard let urlString,
              UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true,
              urlString.hasPrefix("http://") || urlString.hasPrefix("https://"),
              let url = URL(string: urlString) else { return }

        if let at = warmed[urlString], Date().timeIntervalSince(at) < 300 { return }
        if currentURL == urlString { return }
        current?.cancel()
        currentURL = urlString

        var request = URLRequest(url: url)
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        let reqHeaders = headers ?? [:]
        reqHeaders.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }

        let session = self.session
        let originalHost = url.host
        current = Task { @MainActor [weak self] in
            defer { if self?.currentURL == urlString { self?.currentURL = nil } }
            try? await Task.sleep(nanoseconds: Self.restNanoseconds)
            guard !Task.isCancelled else { return }
            guard let result = try? await session.bytes(for: request) else { return }
            let (bytes, response) = result
            bytes.task.cancel()
            guard !Task.isCancelled, let http = response as? HTTPURLResponse else { return }
            let status = http.statusCode
            if status >= 400, status != 416 {
                self?.dead.insert(urlString)
                return
            }
            if (self?.warmed.count ?? 0) > 200 { self?.warmed.removeAll() }
            self?.warmed[urlString] = Date()
            guard let finalURL = http.url, let total = Self.totalSize(from: http) else { return }
            await Self.readRange(
                finalURL,
                headers: reqHeaders,
                originalHost: originalHost,
                range: "bytes=0-4194303",
                session: session
            )
            if total > 16_777_216, !Task.isCancelled {
                await Self.readRange(
                    finalURL,
                    headers: reqHeaders,
                    originalHost: originalHost,
                    range: "bytes=\(total - 4_194_304)-\(total - 1)",
                    session: session
                )
            }
        }
    }

    nonisolated private static func totalSize(from response: HTTPURLResponse) -> Int64? {
        guard let range = response.value(forHTTPHeaderField: "Content-Range"),
              let slash = range.lastIndex(of: "/") else { return nil }
        return Int64(range[range.index(after: slash)...].trimmingCharacters(in: .whitespaces))
    }

    nonisolated private static func readRange(
        _ url: URL,
        headers: [String: String],
        originalHost: String?,
        range: String,
        session: URLSession
    ) async {
        var request = URLRequest(url: url)
        request.setValue(range, forHTTPHeaderField: "Range")
        // Send original stream headers only to the starting host, never to a redirect target.
        if url.host == originalHost {
            headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        }
        _ = try? await session.data(for: request)
    }
}
