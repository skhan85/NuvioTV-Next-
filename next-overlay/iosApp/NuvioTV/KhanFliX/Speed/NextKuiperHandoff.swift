import Combine
import Foundation

/// Polls Kuiper's `/api/handoff` queue for items sent from NuvioMobile and syncs profile state via `/api/profile-sync`.
@MainActor
final class NextKuiperHandoff: ObservableObject {
    static let shared = NextKuiperHandoff()

    struct HandoffItem: Codable, Equatable {
        let targetDevice: String
        let sourceDevice: String?
        let tmdbId: String
        let title: String?
        let type: String
        let season: Int?
        let episode: Int?
        let streamUrl: String?
        let subtitleUrl: String?
        let infoHash: String?
        let releaseGroup: String?
        let audioTrack: String?
        let subtitleTrack: String?
        let positionMs: Int?
    }

    struct NextEpisodeHint: Decodable, Equatable {
        let imdbId: String
        let season: Int
        let episode: Int
        let releaseGroup: String?
        let packHash: String?
    }

    private struct HandoffResponse: Decodable {
        let ok: Bool
        let item: HandoffItem?
    }

    private struct ContinuityNextResponse: Decodable {
        let ok: Bool
        let nextEpisode: NextEpisodeHint?
    }

    @Published var pending: HandoffItem?

    private init() {}

    func poll(baseUrl: URL, device: String = "appletv-next") async {
        guard pending == nil else { return }
        var comp = URLComponents(url: baseUrl.appendingPathComponent("api/handoff"), resolvingAgainstBaseURL: false)
        comp?.queryItems = [URLQueryItem(name: "device", value: device)]
        guard let url = comp?.url else { return }
        do {
            let (data, resp) = try await URLSession.shared.data(from: url)
            guard (resp as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false else { return }
            let decoded = try JSONDecoder().decode(HandoffResponse.self, from: data)
            if let item = decoded.item {
                pending = item
                NextLanDiagnostics.shared.log("handoff", "Received handoff for tmdbId=\(item.tmdbId)")
            }
        } catch {
            NextLanDiagnostics.shared.log("handoff", "Poll error: \(error.localizedDescription)")
        }
    }

    func send(baseUrl: URL, item: HandoffItem) async -> Bool {
        let url = baseUrl.appendingPathComponent("api/handoff")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            req.httpBody = try JSONEncoder().encode(item)
            let (_, resp) = try await URLSession.shared.data(for: req)
            let ok = (resp as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
            NextLanDiagnostics.shared.log("handoff", "Sent handoff to \(item.targetDevice) ok=\(ok)")
            return ok
        } catch {
            NextLanDiagnostics.shared.log("handoff", "Send error: \(error.localizedDescription)")
            return false
        }
    }

    func fetchNextEpisodeHint(baseUrl: URL, imdbId: String, viewerKey: String = "default") async -> NextEpisodeHint? {
        var comp = URLComponents(url: baseUrl.appendingPathComponent("api/continuity/next"), resolvingAgainstBaseURL: false)
        comp?.queryItems = [
            URLQueryItem(name: "imdbId", value: imdbId),
            URLQueryItem(name: "viewerKey", value: viewerKey),
        ]
        guard let url = comp?.url else { return nil }
        do {
            let (data, resp) = try await URLSession.shared.data(from: url)
            guard (resp as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false else { return nil }
            return try JSONDecoder().decode(ContinuityNextResponse.self, from: data).nextEpisode
        } catch {
            return nil
        }
    }

    func dismiss() {
        pending = nil
    }
}
