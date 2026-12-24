import Combine
import SharedCore
import SwiftUI

/// KhanFliX: Up Next after Infuse. When Infuse hands back an episode watched to the end
/// (`KhanFliXInfuseReturn`: IntroDB's end credits reached, else 85% / the last 5 minutes), the next
/// aired episode is offered in a corner card that counts down 10 seconds. Its sources are searched
/// as soon as the card appears, so the picker is already filled when the countdown ends or Play Now
/// is pressed; Dismiss cancels. Off switch: `UserDefaults` key `khanflix_infuse_up_next` = false.
@MainActor
final class KhanFliXInfuseUpNext: ObservableObject {
    static let shared = KhanFliXInfuseUpNext()
    static let enabledKey = "khanflix_infuse_up_next"
    static let countdownSeconds = 10

    struct Offer: Identifiable, Equatable {
        let id = UUID()
        let type: String
        let parentMetaId: String
        let showTitle: String
        let videoId: String
        let season: Int
        let episode: Int
        let episodeTitle: String
    }

    @Published private(set) var offer: Offer?
    @Published private(set) var secondsLeft = KhanFliXInfuseUpNext.countdownSeconds
    /// Set when the countdown ends or Play Now is pressed; the root view opens the picker for it.
    @Published var playRequest: Offer?

    private var countdown: Task<Void, Never>?
    private var lookup: Task<Void, Never>?
    private static let seriesTypes: Set<String> = ["series", "tv", "show", "tvshow"]

    /// Called right after Infuse's success callback was consumed.
    func handleReturned() {
        guard let returned = KhanFliXInfuseReturn.shared.take(), returned.finished else { return }
        guard UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true else { return }
        let playback = returned.playback
        let type = playback.parentMetaType
        guard Self.seriesTypes.contains(type.lowercased()),
              let season = playback.seasonNumber?.intValue,
              let episode = playback.episodeNumber?.intValue else { return }
        let metaId = playback.parentMetaId
        let showTitle = playback.title
        lookup?.cancel()
        lookup = Task { [weak self] in
            let details = try? await MetaDetailsRepository.shared.fetchChecked(type: type, id: metaId, cacheResult: true)
            guard let self, !Task.isCancelled else { return }
            let videos = details?.videos ?? []
            guard let next = NextEpisodeEngine.resolveNextAiredEpisode(
                episodes: videos, currentSeason: season, currentEpisode: episode
            ), let nextSeason = next.season?.intValue, let nextEpisode = next.episode?.intValue else {
                print("[KhanFliXUpNext] no next aired episode after \(metaId) S\(season)E\(episode)")
                return
            }
            let videoId = NextEpisodeEngine.episodeVideoId(metaId: metaId, episode: next)
            // Find its sources now, during the countdown (the picker's own search).
            NextDetailPrefetch.prefetch(
                type: type,
                videoId: videoId,
                parentMetaId: metaId,
                season: KotlinInt(int: Int32(nextSeason)),
                episode: KotlinInt(int: Int32(nextEpisode))
            )
            self.present(Offer(
                type: type,
                parentMetaId: metaId,
                showTitle: showTitle,
                videoId: videoId,
                season: nextSeason,
                episode: nextEpisode,
                episodeTitle: NextEpisodeEngine.episodeTitle(next)
            ))
        }
    }

    private func present(_ offer: Offer) {
        countdown?.cancel()
        self.offer = offer
        secondsLeft = Self.countdownSeconds
        countdown = Task { [weak self] in
            while let self, !Task.isCancelled, self.secondsLeft > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { return }
                self.secondsLeft -= 1
            }
            guard let self, !Task.isCancelled else { return }
            self.playNow()
        }
    }

    func playNow() {
        guard let offer else { return }
        countdown?.cancel()
        self.offer = nil
        playRequest = offer
    }

    func dismiss() {
        countdown?.cancel()
        lookup?.cancel()
        offer = nil
    }
}

/// The Up Next card over the app after Infuse returns (bottom-right, takes focus).
struct KhanFliXInfuseUpNextHost: View {
    @ObservedObject private var model = KhanFliXInfuseUpNext.shared
    @FocusState private var playFocused: Bool

    var body: some View {
        if let offer = model.offer {
            VStack(alignment: .leading, spacing: 10) {
                Text("UP NEXT IN \(max(0, model.secondsLeft))S")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.yellow)
                Text(offer.episodeTitle)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(2)
                Text(offer.showTitle)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(1)
                HStack(spacing: 12) {
                    Button("Play Now") { model.playNow() }
                        .buttonStyle(.borderedProminent)
                        .focused($playFocused)
                    Button("Dismiss") { model.dismiss() }
                        .buttonStyle(.bordered)
                }
            }
            .padding(18)
            .frame(maxWidth: 420, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(radius: 14)
            .padding(48)
            .focusSection()
            .onAppear { playFocused = true }
            .onExitCommand { model.dismiss() }
        }
    }
}

/// Puts the Up Next card over the root view and hands its play request to `open` (kept as one
/// modifier so the root view's long body stays quick to type-check).
struct KhanFliXInfuseUpNextModifier: ViewModifier {
    let canOpen: Bool
    let open: (KhanFliXInfuseUpNext.Offer) -> Void
    @ObservedObject private var model = KhanFliXInfuseUpNext.shared

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottomTrailing) { KhanFliXInfuseUpNextHost() }
            // KhanFliX: what is about to play, shown before the hand-off (KhanFliXHandoffCard).
            .overlay { KhanFliXHandoffCardHost() }
            .onChange(of: model.playRequest) { _, request in
                guard let request else { return }
                model.playRequest = nil
                guard canOpen else { return }
                open(request)
            }
    }
}
