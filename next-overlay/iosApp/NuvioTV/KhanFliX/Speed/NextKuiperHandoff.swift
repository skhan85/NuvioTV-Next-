import Combine
import Foundation

/// Polls Kuiper's `/api/handoff` queue for items sent from NuvioMobile and syncs profile state via `/api/profile-sync`.
@MainActor
final class NextKuiperHandoff: ObservableObject {
    static let shared = NextKuiperHandoff()

    struct HandoffItem: Decodable, Equatable {
        let targetDevice: String
        let tmdbId: String
        let type: String
        let season: Int?
        let episode: Int?
        let streamUrl: String?
        let subtitleUrl: String?
        let positionMs: Int?
    }

    private struct HandoffResponse: Decodable {
        let ok: Bool
        let item: HandoffItem?
    }

    @Published var pending: HandoffItem?

    private init() {}

    func poll(baseUrl: URL, device: String = "appletv-next") async {
        var comp = URLComponents(url: baseUrl.appendingPathComponent("api/handoff"), resolvingAgainstBaseURL: false)
        comp?.queryItems = [URLQueryItem(name: "device", value: device)]
        guard let url = comp?.url else { return }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let decoded = try JSONDecoder().decode(HandoffResponse.self, from: data)
            if let item = decoded.item {
                pending = item
                NextLanDiagnostics.shared.log("handoff", "Received handoff for tmdbId=\(item.tmdbId)")
            }
        } catch {
            NextLanDiagnostics.shared.log("handoff", "Poll error: \(error.localizedDescription)")
        }
    }

    func dismiss() {
        pending = nil
    }
}
