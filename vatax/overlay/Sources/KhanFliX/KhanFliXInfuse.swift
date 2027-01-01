import SwiftUI
import Observation

// Fork: Up Next after Infuse, for KhanFliX NeXt (vatax base).
//
// When an episode is handed to Infuse (Player set to Infuse), the hand-off asks Infuse to come
// back to KhanFliX when playback ends (`x-success=nuvio://khanflix-upnext`). On that return the
// next episode is offered in an alert: Play opens its sources (and, with auto-play, straight back
// into Infuse); Not now drops it. Movies and last episodes hand off exactly as before.
@Observable
@MainActor
final class KhanFliXInfuseUpNext {
    static let shared = KhanFliXInfuseUpNext()
    static let callbackHost = "khanflix-upnext"

    /// The episode after the one now playing in Infuse.
    @ObservationIgnored private var pending: StreamRequest?
    /// The episode on offer in the alert.
    var offer: StreamRequest?
    /// Times a sources screen was left. A hand-off that started before the latest exit is
    /// dropped, so Back during a slow link never leaves Infuse playing behind KhanFliX.
    @ObservationIgnored var leaveCount = 0

    private init() {}

    /// Hands `stream` to Infuse, asking it to call back when playback ends if there is a next
    /// episode. False when Infuse could not be opened.
    func open(stream: String, title: String?, subtitleURL: String?, next: StreamRequest?) -> Bool {
        guard var text = ExternalPlayer.infuse.playbackURL(for: stream, title: title, subtitleURL: subtitleURL)?.absoluteString
        else { return false }
        if next != nil,
           let callback = "nuvio://\(Self.callbackHost)".addingPercentEncoding(withAllowedCharacters: .externalPlayerArgument) {
            text += "&x-success=\(callback)"
        }
        guard let url = URL(string: text), UIApplication.shared.canOpenURL(url) else { return false }
        pending = next
        UIApplication.shared.open(url)
        return true
    }

    /// Infuse's callback. True when `url` was it (so the normal deep-link handling skips it).
    func handle(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "nuvio", url.host?.lowercased() == Self.callbackHost else { return false }
        if let next = pending { offer = next }
        pending = nil
        return true
    }

    var offerTitle: String {
        guard let offer else { return "" }
        let show = offer.contentName ?? offer.title
        if let label = offer.episodeLabel { return "\(show) · \(label)" }
        return show
    }
}
