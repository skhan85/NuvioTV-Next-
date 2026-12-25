import Combine
import Foundation
import SharedCore

/// KhanFliX NeXt: Like / Not for me on a title (after the main KhanFliX TV app, idea from Notflix).
/// The Rate button on the details page cycles: not rated → Liked → Not for me → not rated.
/// Kept per profile on this Apple TV (the last 300).
/// - The newest liked title gets a "Because you liked …" row on Home (TMDB recommendations).
/// - Not-for-me titles leave the KhanFliX rows (New Episodes, Top 10, Coming Soon, Because you
///   liked).
@MainActor
final class KhanFliXFeedback: ObservableObject {
    static let shared = KhanFliXFeedback()

    enum Value: Int, Codable {
        case liked = 1
        case notForMe = -1
    }

    struct Entry: Codable, Equatable {
        let id: String
        let type: String
        let name: String
        let value: Value
        let at: Double
    }

    private static let maxEntries = 300
    @Published private(set) var entries: [Entry] = []
    private var loadedKey: String?

    private var storageKey: String {
        "khanflix.feedback.\(ProfileRepository.shared.activeProfileId)"
    }

    private func ensureLoaded() {
        let key = storageKey
        guard loadedKey != key else { return }
        loadedKey = key
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([Entry].self, from: data) {
            entries = decoded
        } else {
            entries = []
        }
    }

    func value(id: String) -> Value? {
        ensureLoaded()
        return entries.last(where: { $0.id == id })?.value
    }

    /// The next state for the Rate button.
    func cycle(id: String, type: String, name: String) {
        ensureLoaded()
        let next: Value?
        switch value(id: id) {
        case nil: next = .liked
        case .liked: next = .notForMe
        case .notForMe: next = nil
        }
        var updated = entries.filter { $0.id != id }
        if let next {
            updated.append(Entry(id: id, type: type, name: name, value: next, at: Date().timeIntervalSince1970))
        }
        if updated.count > Self.maxEntries { updated.removeFirst(updated.count - Self.maxEntries) }
        entries = updated
        if let data = try? JSONEncoder().encode(updated) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
        KhanFliXHomeExtras.shared.feedbackChanged()
    }

    var newestLiked: Entry? {
        ensureLoaded()
        return entries.last(where: { $0.value == .liked })
    }

    var notForMeIds: Set<String> {
        ensureLoaded()
        return Set(entries.filter { $0.value == .notForMe }.map(\.id))
    }
}
