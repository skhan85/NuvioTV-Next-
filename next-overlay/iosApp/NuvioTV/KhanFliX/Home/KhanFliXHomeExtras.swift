import Combine
import Foundation
import SharedCore
import SwiftUI

/// KhanFliX NeXt: three Home extras, all applied in one place (`compose`, called from
/// `HomeViewModel.rebuildRows`):
///
/// 1. Two Top 10 rows lead the catalog rows: today's TMDB trending films and shows, or on a Kids
///    profile the most popular family films rated G/PG and the most popular kids' shows.
///    Settings → switch "khanflix_top10_rows" (on by default) turns them off.
/// 2. A Kids profile only sees catalog titles whose US rating is G, PG, TV-Y, TV-Y7, TV-G or
///    TV-PG (or that are unrated). Ratings are looked up on TMDB once per title and kept, so only
///    the first visit waits for them; a title stays hidden until its rating is known.
/// 3. Poster tags: "TOP 10" on any card of a Top 10 title, "NEW EPISODE" on a show with an
///    episode out in the last week, "COMING SOON" on a Home title whose release date is still
///    ahead (`KhanFliXCardTagView`, drawn with the In Library bookmark).
/// 4. A New Episodes row first (after Nuvio One): followed shows with an episode out in the last
///    week, from the release calendar. Switch "khanflix_new_episodes_row", on by default.
@MainActor
final class KhanFliXHomeExtras: ObservableObject {
    static let shared = KhanFliXHomeExtras()

    nonisolated static let topRowsSwitchKey = "khanflix_top10_rows"
    nonisolated static let newEpisodesSwitchKey = "khanflix_new_episodes_row"
    nonisolated static let comingSoonSwitchKey = "khanflix_coming_soon_row"
    private static let ratingsKey = "khanflix.next.usRatings.v1"
    private static let refreshInterval: TimeInterval = 6 * 60 * 60
    private static let lookupConcurrency = 6

    /// Bumped whenever the Top 10 rows or the known ratings change; Home rebuilds its rows on it.
    @Published private(set) var revision = 0
    /// Ids that get a card tag; kept in `KhanFliXCardTags` so posters redraw only when a tag
    /// changes, not on every Home rebuild.
    private var topIds: Set<String> {
        get { KhanFliXCardTags.shared.topIds }
        set { KhanFliXCardTags.shared.topIds = newValue }
    }
    private var comingSoonIds: Set<String> {
        get { KhanFliXCardTags.shared.comingSoonIds }
        set { KhanFliXCardTags.shared.comingSoonIds = newValue }
    }
    /// Shows with an episode out in the last week (the New Episodes row), for the NEW EPISODE tag.
    private var newEpisodeIds: Set<String> {
        get { KhanFliXCardTags.shared.newEpisodeIds }
        set { KhanFliXCardTags.shared.newEpisodeIds = newValue }
    }

    private var newEpisodesSection: HomeCatalogSection?
    private var calendarWatcher: FlowWatcher?
    private var calendarStarted = false

    private var topSections: [HomeCatalogSection] = []
    private var comingSoonSections: [HomeCatalogSection] = []
    private var becauseSections: [HomeCatalogSection] = []
    private var becauseFor: String?
    private var becauseLoading = false
    private var topLoadedForKids: Bool?
    private var topLoadedAt: Date?
    private var topLoading = false

    /// "type:id" → US rating ("" = unrated). Persisted.
    private var ratings: [String: String]
    /// Lookups that failed this session: shown (the genre filter still applies), retried next launch.
    private var failedRatings = Set<String>()
    private var queued = Set<String>()
    private var queue: [(type: String, id: String)] = []
    private var inFlight = 0
    private var landedSinceRevision = 0
    private var saveScheduled = false

    private init() {
        ratings = (UserDefaults.standard.dictionary(forKey: Self.ratingsKey) as? [String: String]) ?? [:]
    }

    static var topRowsEnabled: Bool {
        UserDefaults.standard.object(forKey: topRowsSwitchKey) as? Bool ?? true
    }

    static var newEpisodesEnabled: Bool {
        UserDefaults.standard.object(forKey: newEpisodesSwitchKey) as? Bool ?? true
    }

    static var comingSoonEnabled: Bool {
        UserDefaults.standard.object(forKey: comingSoonSwitchKey) as? Bool ?? true
    }

    // MARK: Home rows

    /// The Settings switch moved: rebuild Home so the rows come or go now.
    func topRowsSwitchChanged() {
        revision &+= 1
    }

    /// A title was rated (KhanFliXFeedback): Because you liked and Not for me follow now.
    func feedbackChanged() {
        revision &+= 1
    }

    private func refreshBecauseIfNeeded() {
        let liked = KhanFliXFeedback.shared.newestLiked
        let key = liked.map { "\($0.type):\($0.id)" }
        guard key != becauseFor, !becauseLoading else { return }
        guard let liked, let key else {
            becauseFor = nil
            becauseSections = []
            return
        }
        becauseLoading = true
        Task { @MainActor [weak self] in
            let sections = (try? await KhanFliXTopRows.shared.becauseLikedChecked(type: liked.type, id: liked.id, name: liked.name)) ?? []
            guard let self else { return }
            self.becauseLoading = false
            self.becauseFor = key
            self.becauseSections = sections
            self.revision &+= 1
        }
    }

    /// The KhanFliX rows without titles rated Not for me (a row left with fewer than 3 goes).
    private static func withoutNotForMe(_ rows: [HomeRow]) -> [HomeRow] {
        let hidden = KhanFliXFeedback.shared.notForMeIds
        guard !hidden.isEmpty else { return rows }
        return rows.compactMap { row in
            guard case .catalog(let section) = row else { return row }
            let kept = section.items.filter { !hidden.contains($0.id) }
            if kept.count == section.items.count { return row }
            guard kept.count >= 3 else { return nil }
            return .catalog(HomeCatalogSection(
                key: section.key,
                title: section.title,
                subtitle: section.subtitle,
                addonName: section.addonName,
                target: section.target,
                items: kept,
                availableItemCount: Int32(kept.count),
                hasMore: section.hasMore
            ))
        }
    }

    /// The New Episodes switch moved.
    func newEpisodesSwitchChanged() {
        if Self.newEpisodesEnabled { startNewEpisodesIfNeeded() }
        revision &+= 1
    }

    func compose(_ built: [HomeRow]) -> [HomeRow] {
        let rows = composeRows(built)
        // KhanFliX: Speed Report — the first time Home has rows to show after launch / a profile.
        KhanFliXSpeed.homeRows(count: rows.count)
        return rows
    }

    private func composeRows(_ built: [HomeRow]) -> [HomeRow] {
        let kids = NextKidsProfile.isActiveProfileKids
        refreshTopRowsIfNeeded(kids: kids)
        noteComingSoon(built + comingSoonSections.map { HomeRow.catalog($0) })

        startNewEpisodesIfNeeded()
        var rows: [HomeRow] = []
        // KhanFliX: New Episodes (after Nuvio One) first, then the Top 10 rows.
        if Self.newEpisodesEnabled, let newEpisodesSection {
            rows.append(.catalog(newEpisodesSection))
        }
        refreshBecauseIfNeeded()
        // KhanFliX: Because you liked … (KhanFliXFeedback) before the Top 10 rows.
        rows += becauseSections.map { HomeRow.catalog($0) }
        if Self.topRowsEnabled && topLoadedForKids == kids {
            rows += topSections.map { HomeRow.catalog($0) }
        }
        // KhanFliX: Coming Soon (after the main KhanFliX TV app) after the Top 10 rows.
        if Self.comingSoonEnabled && topLoadedForKids == kids {
            rows += comingSoonSections.map { HomeRow.catalog($0) }
        }
        rows = Self.withoutNotForMe(rows)
        guard kids else { return rows + built }

        var unknown: [MetaPreview] = []
        for row in built {
            switch row {
            case .catalog(let section):
                let kept = section.items.filter { item in
                    let key = Self.ratingKey(item)
                    if let rating = ratings[key] { return KhanFliXTopRows.shared.isKidSafe(rating: rating) }
                    if failedRatings.contains(key) { return true }
                    unknown.append(item)
                    return false
                }
                if !kept.isEmpty {
                    rows.append(.catalog(HomeCatalogSection(
                        key: section.key,
                        title: section.title,
                        subtitle: section.subtitle,
                        addonName: section.addonName,
                        target: section.target,
                        items: kept,
                        availableItemCount: Int32(kept.count),
                        hasMore: section.hasMore
                    )))
                }
            case .collection:
                rows.append(row)
            }
        }
        lookUp(unknown)
        return rows
    }

    /// Watches the release calendar (the same pass the Upcoming row's calendar card asks for) and
    /// turns its last week into the New Episodes row.
    private func startNewEpisodesIfNeeded() {
        guard Self.newEpisodesEnabled, !calendarStarted else { return }
        calendarStarted = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.calendarWatcher = FlowWatcherKt.watch(KhanFliXCalendarRepository.shared.uiState) { [weak self] emitted in
                guard let self, let state = emitted as? KhanFliXCalendarUiState, state.hasLoaded else { return }
                let section = KhanFliXTopRows.shared.episodesOutSection(state: state)
                let ids = Set(section?.items.map { $0.id } ?? [])
                let oldKeys = self.newEpisodesSection?.items.map { $0.id } ?? []
                let newKeys = section?.items.map { $0.id } ?? []
                self.newEpisodesSection = section
                if ids != self.newEpisodeIds { self.newEpisodeIds = ids }
                if oldKeys != newKeys { self.revision &+= 1 }
            }
            KhanFliXCalendarRepository.shared.load(force: false, delayMs: 4_000)
        }
    }

    private func refreshTopRowsIfNeeded(kids: Bool) {
        guard Self.topRowsEnabled || Self.comingSoonEnabled, !topLoading else { return }
        if topLoadedForKids == kids, let at = topLoadedAt, Date().timeIntervalSince(at) < Self.refreshInterval { return }
        topLoading = true
        Task { @MainActor [weak self] in
            let result = try? await KhanFliXTopRows.shared.loadChecked(kids: kids)
            let soon = (try? await KhanFliXTopRows.shared.comingSoonChecked(kids: kids)) ?? []
            guard let self else { return }
            self.topLoading = false
            let top = result?.sections ?? []
            guard !top.isEmpty || !soon.isEmpty else {
                // Try again on the next rebuild after a short pause, not on every one.
                self.topLoadedAt = Date().addingTimeInterval(-Self.refreshInterval + 120)
                return
            }
            self.topSections = top
            self.comingSoonSections = soon
            self.topLoadedForKids = kids
            self.topLoadedAt = Date()
            let ids = Set(result?.ids ?? [])
            if ids != self.topIds { self.topIds = ids }
            self.revision &+= 1
        }
    }

    private func noteComingSoon(_ built: [HomeRow]) {
        let today = Self.todayString()
        var ids = comingSoonIds
        for row in built {
            guard case .catalog(let section) = row else { continue }
            for item in section.items {
                guard let raw = item.rawReleaseDate, raw.count >= 10 else { continue }
                if String(raw.prefix(10)) > today { ids.insert(item.id) } else { ids.remove(item.id) }
            }
        }
        if ids != comingSoonIds {
            // Published from the next main-queue turn, never inside a view update.
            DispatchQueue.main.async { [weak self] in self?.comingSoonIds = ids }
        }
    }

    private static func todayString() -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    // MARK: Ratings

    /// The Kids rating limit outside Home (Search, More Like This, after-play suggestions): false
    /// only for a title whose known US rating is above the limit. A title not looked up yet passes
    /// (the genre filter still applies) and is looked up now, so it is held back next time.
    func kidsRatingAllows(_ item: MetaPreview) -> Bool {
        let key = Self.ratingKey(item)
        if let rating = ratings[key] { return KhanFliXTopRows.shared.isKidSafe(rating: rating) }
        if !failedRatings.contains(key) { lookUp([item]) }
        return true
    }

    private static func ratingKey(_ item: MetaPreview) -> String { "\(item.type):\(item.id)" }

    private func lookUp(_ items: [MetaPreview]) {
        for item in items {
            let key = Self.ratingKey(item)
            guard !queued.contains(key) else { continue }
            queued.insert(key)
            queue.append((item.type, item.id))
        }
        pump()
    }

    private func pump() {
        while inFlight < Self.lookupConcurrency, !queue.isEmpty {
            let next = queue.removeFirst()
            inFlight += 1
            Task { @MainActor [weak self] in
                let rating = try? await KhanFliXTopRows.shared.usRatingChecked(type: next.type, id: next.id)
                self?.landed(type: next.type, id: next.id, rating: rating)
            }
        }
    }

    private func landed(type: String, id: String, rating: String?) {
        inFlight -= 1
        let key = "\(type):\(id)"
        queued.remove(key)
        if let rating {
            ratings[key] = rating
            scheduleSave()
        } else {
            failedRatings.insert(key)
        }
        landedSinceRevision += 1
        // Rebuild Home in batches, and once more when the queue drains.
        if landedSinceRevision >= 24 || (queue.isEmpty && inFlight == 0) {
            landedSinceRevision = 0
            revision &+= 1
        }
        pump()
    }

    private func scheduleSave() {
        guard !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self else { return }
            self.saveScheduled = false
            UserDefaults.standard.set(self.ratings, forKey: Self.ratingsKey)
        }
    }
}

/// KhanFliX NeXt: "TOP 10" / "COMING SOON" tag in a poster's bottom-leading corner. Decoration
/// only: never focusable, never hit-tested, hidden from VoiceOver.
@MainActor
final class KhanFliXCardTags: ObservableObject {
    static let shared = KhanFliXCardTags()
    @Published var topIds: Set<String> = []
    @Published var comingSoonIds: Set<String> = []
    @Published var newEpisodeIds: Set<String> = []
}

struct KhanFliXCardTagView: View {
    let itemId: String
    @ObservedObject private var extras = KhanFliXCardTags.shared

    var body: some View {
        if let label = tag, label == "TOP 10", KhanFliXStyle.isOn {
            // KhanFliX Style: the iPhone's TOP / 10 box in the top-trailing corner.
            KhanFliXTop10Box()
                .shadow(color: .black.opacity(0.45), radius: 4, y: 1)
                .padding(Theme.Spacing.sm)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        } else if let label = tag {
            Text(label)
                .font(.system(size: 17, weight: .heavy))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(fill(for: label))
                )
                .shadow(color: .black.opacity(0.45), radius: 4, y: 1)
                .padding(Theme.Spacing.sm)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// KhanFliX Style: royal violet for TOP 10 / NEW EPISODE / COMING SOON (as on iPhone);
    /// otherwise red TOP 10. Language tags stay dark.
    private func fill(for label: String) -> Color {
        let branded = label == "TOP 10" || label == "NEW EPISODE" || label == "COMING SOON"
        if KhanFliXStyle.isOn { return branded ? KhanFliXStyle.violet : Color.black.opacity(0.75) }
        return label == "TOP 10" ? Color(red: 0.86, green: 0.08, blue: 0.10) : Color.black.opacity(0.75)
    }

    private var tag: String? {
        if extras.topIds.contains(itemId) { return "TOP 10" }
        if extras.newEpisodeIds.contains(itemId) { return "NEW EPISODE" }
        if extras.comingSoonIds.contains(itemId) { return "COMING SOON" }
        // KhanFliX: the title's language when it isn't English (TMDB rows only).
        return KhanFliXTopRows.shared.languageTag(id: itemId)
    }
}
