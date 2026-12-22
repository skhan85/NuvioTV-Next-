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
    private static let isoFormatter = ISO8601DateFormatter()

    private init() {}

    func log(_ category: String, _ message: String) {
        let ts = Self.isoFormatter.string(from: Date())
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
        l.stateUpdateHandler = { [weak self, weak l] state in
            Task { @MainActor in
                guard let self, self.listener === l else { return }
                switch state {
                case .ready:
                    self.isServing = true
                case .failed, .cancelled:
                    self.listener = nil
                    self.isServing = false
                default:
                    break
                }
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
