import Foundation
import SharedCore

/// KhanFliX NeXt: Kids profile state and content filtering.
/// A profile named "Kids" is treated as a Kids profile by default unless explicitly toggled off
/// in the profile context menu; any other profile can be toggled on.
enum NextKidsProfile {
    private static let keyPrefix = "khanflix.next.kids.slot."
    private static let blockedGenres: Set<String> = [
        "horror", "thriller", "crime", "erotic", "adult", "slasher", "gore"
    ]

    static func isKids(slot: Int32, name: String) -> Bool {
        let key = "\(keyPrefix)\(slot)"
        if UserDefaults.standard.object(forKey: key) != nil {
            return UserDefaults.standard.bool(forKey: key)
        }
        return name.trimmingCharacters(in: .whitespacesAndNewlines)
            .localizedCaseInsensitiveCompare("kids") == .orderedSame
    }

    static func isKids(_ profile: NuvioProfile) -> Bool {
        isKids(slot: profile.profileIndex, name: profile.name)
    }

    static func toggle(slot: Int32, name: String) {
        let next = !isKids(slot: slot, name: name)
        UserDefaults.standard.set(next, forKey: "\(keyPrefix)\(slot)")
    }

    @MainActor
    static var isActiveProfileKids: Bool {
        let slot = ProfileRepository.shared.activeProfileId
        guard let state = ProfileRepository.shared.state.value_ as? ProfileState,
              let profile = state.profiles.first(where: { $0.profileIndex == slot }) else {
            return false
        }
        return isKids(profile)
    }

    static func isAllowed(_ item: MetaPreview) -> Bool {
        let loweredGenres = item.genres.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        return !loweredGenres.contains { blockedGenres.contains($0) }
    }

    @MainActor
    static func filter(_ items: [MetaPreview]) -> [MetaPreview] {
        guard isActiveProfileKids else { return items }
        // KhanFliX: genre filter plus the US rating limit (KhanFliXHomeExtras).
        return items.filter { isAllowed($0) && KhanFliXHomeExtras.shared.kidsRatingAllows($0) }
    }

    @MainActor
    static func filterSections(_ sections: [HomeCatalogSection]) -> [HomeCatalogSection] {
        guard isActiveProfileKids else { return sections }
        return sections.compactMap { section in
            // KhanFliX: genre filter plus the US rating limit (KhanFliXHomeExtras).
            let kept = section.items.filter { isAllowed($0) && KhanFliXHomeExtras.shared.kidsRatingAllows($0) }
            guard !kept.isEmpty else { return nil }
            return HomeCatalogSection(
                key: section.key,
                title: section.title,
                subtitle: section.subtitle,
                addonName: section.addonName,
                target: section.target,
                items: kept,
                availableItemCount: Int32(kept.count),
                hasMore: section.hasMore
            )
        }
    }
}
