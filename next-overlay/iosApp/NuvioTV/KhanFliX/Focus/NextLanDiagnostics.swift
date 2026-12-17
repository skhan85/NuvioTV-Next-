import Combine
import Foundation
import Network

/// Ring-buffer diagnostics logger with an on-demand LAN HTTP server (port 8089) for viewing
/// recent prefetch, focus, and playback events from another device.
@MainActor
final class NextLanDiagnostics: ObservableObject {
    static let shared = NextLanDiagnostics()

    struct Entry: Codable {
        let timestamp: String
        let category: String
        let message: String
    }

    @Published private(set) var isServing = false
    private var entries: [Entry] = []
    private let maxEntries = 200
    private var listener: NWListener?

    private init() {}

    func log(_ category: String, _ message: String) {
        let ts = ISO8601DateFormatter().string(from: Date())
        entries.append(Entry(timestamp: ts, category: category, message: message))
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
    }

    func exportJson() -> Data {
        (try? JSONEncoder().encode(entries)) ?? Data("[]".utf8)
    }

    func startServer(port: UInt16 = 8089) {
        guard listener == nil, let nwPort = NWEndpoint.Port(rawValue: port) else { return }
        guard let l = try? NWListener(using: .tcp, on: nwPort) else { return }
        l.newConnectionHandler = { [weak self] conn in
            conn.start(queue: .main)
            Task { @MainActor in
                let body = self?.exportJson() ?? Data("[]".utf8)
                let header = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                var payload = Data(header.utf8)
                payload.append(body)
                conn.send(content: payload, completion: .contentProcessed { _ in conn.cancel() })
            }
        }
        l.start(queue: .main)
        listener = l
        isServing = true
    }

    func stopServer() {
        listener?.cancel()
        listener = nil
        isServing = false
    }
}
