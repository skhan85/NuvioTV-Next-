import Combine
import Foundation
import SharedCore
import SwiftUI

/// KhanFliX NeXt: a card at the top of the screen saying what is about to play, shown for a moment
/// before the hand-off to Infuse (after Nuvio Arc's stream size on the auto-picked stream):
/// "Opening in Infuse" over "4K · DV · BluRay REMUX · TrueHD Atmos 7.1 · 14.2 GB". The launch waits
/// `holdMs` so the card can be read. Switch "khanflix_handoff_card" (on by default) turns it off.
@MainActor
final class KhanFliXHandoffCard: ObservableObject {
    static let shared = KhanFliXHandoffCard()
    nonisolated static let switchKey = "khanflix_handoff_card"
    static let holdMs = 1_100

    struct Shown: Equatable {
        let player: String
        let summary: String
    }

    @Published private(set) var shown: Shown?
    private var hideTask: Task<Void, Never>?

    /// Shows the card for this stream. True when the launch should wait `holdMs` for it.
    func show(playerId: String, stream: StreamItem) -> Bool {
        guard UserDefaults.standard.object(forKey: Self.switchKey) as? Bool ?? true,
              let summary = KhanFliXStreamSummary.shared.text(stream: stream) else { return false }
        shown = Shown(player: Self.playerName(playerId), summary: summary)
        hideTask?.cancel()
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.shown = nil
        }
        return true
    }

    private static func playerName(_ id: String) -> String {
        switch id.lowercased() {
        case "infuse": return "Infuse"
        case "vlc": return "VLC"
        case "outplayer": return "Outplayer"
        case "senplayer": return "SenPlayer"
        case "vidhub": return "VidHub"
        default: return "your player"
        }
    }
}

/// The card itself; hosted app-wide by `KhanFliXInfuseUpNextModifier`. Never focusable.
struct KhanFliXHandoffCardHost: View {
    @ObservedObject private var model = KhanFliXHandoffCard.shared

    var body: some View {
        if let shown = model.shown {
            VStack(spacing: 6) {
                Text("Opening in \(shown.player)")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.8))
                Text(shown.summary)
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .padding(.horizontal, 40)
            .padding(.vertical, 22)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color.black.opacity(0.82))
            )
            .padding(.top, 60)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .allowsHitTesting(false)
            .accessibilityElement(children: .combine)
            .transition(.opacity)
        }
    }
}
