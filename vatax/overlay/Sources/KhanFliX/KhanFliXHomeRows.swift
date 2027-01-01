import Foundation
import Observation
import SwiftUI

// Fork: KhanFliX's extra Home rows for KhanFliX NeXt (vatax base), the same rows as KhanFliX on
// iPhone and the earlier NeXt:
//   New Episodes           shows in the calendar with an episode out in the last 7 days
//   Top 10 Movies / Shows  TMDB trending today; movies only once out on digital, disc or TV
//                          (no cinema-only titles, so no cams), never unreleased
//   Coming Soon            popular movies out in the next 60 days
//   Because you watched X  TMDB recommendations for the newest Continue Watching title
// On a Kids profile (restricted, or named like "Kids") every row keeps to G/PG movies and
// TV-Y to TV-PG shows. Rows are cached for 3 hours per profile kind.
@Observable
@MainActor
final class KhanFliXHomeRows {
    static let shared = KhanFliXHomeRows()

    struct Row: Identifiable, Equatable {
        let id: String
        let title: String
        let items: [MetaPreview]
        /// Top 10 rows: the card tags and rank numbers read this.
        var ranked: Bool = false
    }

    private(set) var topRows: [Row] = []
    private(set) var becauseRow: Row?
    /// Title id -> rank on its Top 10 row (1-based), for the TOP 10 tag.
    private(set) var ranks: [String: Int] = [:]
    private(set) var comingSoonIds: Set<String> = []
    /// Shows on the New Episodes row, for the NEW EPISODE tag.
    private(set) var newEpisodeIds: Set<String> = []
    /// The New Episodes row, worked out once per calendar refresh (never while drawing: Home's
    /// body runs on every focus move, and this walks every episode of every show).
    private(set) var newEpisodesRow: Row?

    func updateNewEpisodes(_ snapshot: CalendarSnapshot) {
        let row = Self.newEpisodes(snapshot)
        if row != newEpisodesRow { newEpisodesRow = row }
        let ids = Set(row?.items.map(\.id) ?? [])
        if ids != newEpisodeIds { newEpisodeIds = ids }
    }

    @ObservationIgnored private var loadedKey: String?
    @ObservationIgnored private var loadedAt: Date?
    @ObservationIgnored private var becauseKey: String?
    @ObservationIgnored private var loading = false

    private init() {}

    static func isKids(_ profile: Profile?) -> Bool {
        guard let profile else { return false }
        return profile.isRestricted || profile.name.lowercased().contains("kid")
    }

    static func apiKey(_ settings: AppSettings) -> String {
        let own = settings.tmdb.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return own.isEmpty ? ForkSecrets.tmdbApiKey : own
    }

    // MARK: Loading

    /// Top 10 and Coming Soon. Cheap to call on every Home appearance: cached for 3 hours.
    func refresh(kids: Bool, apiKey: String) async {
        let key = "kids=\(kids)"
        if key != loadedKey {
            // Kids and adults never see each other's rows, not even for a moment.
            topRows = []; ranks = [:]; comingSoonIds = []; becauseRow = nil; becauseKey = nil
        }
        if key == loadedKey, let at = loadedAt, Date().timeIntervalSince(at) < 3 * 3600 { return }
        guard !apiKey.isEmpty, !loading else { return }
        loading = true
        defer { loading = false }
        let tmdb = KhanFliXTmdb(apiKey: apiKey)
        async let movies = tmdb.topMovies(kids: kids)
        async let shows = tmdb.topShows(kids: kids)
        async let soon = tmdb.comingSoon(kids: kids)
        let (m, s, c) = await (movies, shows, soon)
        var rows: [Row] = []
        var newRanks: [String: Int] = [:]
        if !m.isEmpty {
            rows.append(Row(id: "khanflix.top10.movies", title: "Top 10 Movies Today", items: m, ranked: true))
            for (i, item) in m.enumerated() { newRanks[item.id] = i + 1 }
        }
        if !s.isEmpty {
            rows.append(Row(id: "khanflix.top10.shows", title: "Top 10 Shows Today", items: s, ranked: true))
            for (i, item) in s.enumerated() { newRanks[item.id] = i + 1 }
        }
        if !c.isEmpty { rows.append(Row(id: "khanflix.comingsoon", title: "Coming Soon", items: c)) }
        guard key == "kids=\(kids)" else { return }
        topRows = rows
        ranks = newRanks
        comingSoonIds = Set(c.map(\.id))
        loadedKey = key
        loadedAt = rows.isEmpty ? nil : Date()
    }

    /// "Because you watched <title>" for the newest Continue Watching title.
    func refreshBecause(lastWatched: MetaPreview?, kids: Bool, apiKey: String) async {
        guard let lastWatched, !apiKey.isEmpty else { becauseRow = nil; return }
        let key = "\(lastWatched.id)|kids=\(kids)"
        guard key != becauseKey else { return }
        becauseKey = key
        let items = await KhanFliXTmdb(apiKey: apiKey).recommendations(for: lastWatched, kids: kids)
        guard becauseKey == key else { return }
        becauseRow = items.isEmpty ? nil : Row(
            id: "khanflix.because",
            title: "Because you watched \(lastWatched.name)",
            items: items
        )
    }

    /// Shows in the calendar with an episode out in the last 7 days, newest first.
    static func newEpisodes(_ snapshot: CalendarSnapshot) -> Row? {
        let now = Date()
        let weekAgo = now.addingTimeInterval(-7 * 86400)
        var found: [(Date, MetaPreview)] = []
        for series in snapshot.series {
            let latest = series.episodes
                .compactMap { episode -> Date? in
                    guard let date = KhanFliXTmdb.date(episode.released), date <= now, date >= weekAgo else { return nil }
                    return date
                }
                .max()
            guard let latest else { continue }
            found.append((latest, MetaPreview(
                id: series.contentId,
                type: .series,
                rawType: series.contentType.isEmpty ? "series" : series.contentType,
                name: series.name,
                poster: series.poster,
                background: series.background,
                logo: series.logo,
                imdbId: series.contentId.hasPrefix("tt") ? series.contentId : nil
            )))
        }
        // A Kids profile's calendar only holds its own library's shows, so no extra filter.
        guard !found.isEmpty else { return nil }
        let items = found.sorted { $0.0 > $1.0 }.map(\.1)
        return Row(id: "khanflix.newepisodes", title: "New Episodes", items: Array(items.prefix(20)))
    }
}

// MARK: - TMDB

/// Fork: the few TMDB calls KhanFliX's rows need. Every title is turned into its IMDb id, the id
/// Nuvio's addons and the detail page use; titles without one are left out.
struct KhanFliXTmdb: Sendable {
    let apiKey: String

    private static let movieCerts: Set<String> = ["G", "PG"]
    private static let showCerts: Set<String> = ["TV-Y", "TV-Y7", "TV-Y7-FV", "TV-G", "TV-PG"]
    private static let limit = KhanFliXLimiter(6)

    // Formatters are costly to make: one of each, made once.
    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    private static let dayOnly: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func date(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        if let d = isoFractional.date(from: text) { return d }
        if let d = isoPlain.date(from: text) { return d }
        return dayOnly.date(from: String(text.prefix(10)))
    }

    private func json(_ path: String, _ query: [String: String] = [:]) async -> [String: Any]? {
        var parts = URLComponents(string: "https://api.themoviedb.org/3/\(path)")
        parts?.queryItems = [URLQueryItem(name: "api_key", value: apiKey)]
            + query.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = parts?.url else { return nil }
        await Self.limit.wait()
        defer { Task { await Self.limit.signal() } }
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private func results(_ path: String, _ query: [String: String] = [:], pages: Int = 1) async -> [[String: Any]] {
        var all: [[String: Any]] = []
        for page in 1...max(1, pages) {
            var q = query
            q["page"] = String(page)
            all += (await json(path, q)?["results"] as? [[String: Any]]) ?? []
        }
        return all
    }

    /// One title's details with its IMDb id and ratings or release dates, as a MetaPreview,
    /// or nil when it fails `keep`.
    private func detail(_ kind: String, _ id: Int, append: String, keep: @Sendable ([String: Any]) -> Bool) async -> MetaPreview? {
        guard let d = await json("\(kind)/\(id)", ["append_to_response": "external_ids,\(append)"]),
              keep(d)
        else { return nil }
        let imdb = ((d["external_ids"] as? [String: Any])?["imdb_id"] as? String) ?? (d["imdb_id"] as? String)
        guard let imdb, imdb.hasPrefix("tt") else { return nil }
        let isMovie = kind == "movie"
        let votes = d["vote_count"] as? Int ?? 0
        let rating = (d["vote_average"] as? Double).flatMap { votes >= 50 && $0 > 0 ? Float($0) : nil }
        let date = (isMovie ? d["release_date"] : d["first_air_date"]) as? String
        let genres = (d["genres"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
        return MetaPreview(
            id: imdb,
            type: isMovie ? .movie : .series,
            rawType: isMovie ? "movie" : "series",
            name: (isMovie ? d["title"] : d["name"]) as? String ?? "",
            poster: (d["poster_path"] as? String).map { "https://image.tmdb.org/t/p/w500\($0)" },
            background: (d["backdrop_path"] as? String).map { "https://image.tmdb.org/t/p/w1280\($0)" },
            description: d["overview"] as? String,
            releaseInfo: date.map { String($0.prefix(4)) },
            imdbRating: rating,
            genres: genres,
            released: date,
            imdbId: imdb,
            voteCount: votes
        )
    }

    /// Details for `ids` in parallel, kept in order, first `count` that pass.
    private func ordered(_ kind: String, _ ids: [Int], count: Int, append: String,
                         keep: @escaping @Sendable ([String: Any]) -> Bool) async -> [MetaPreview] {
        var unique: [Int] = []
        for id in ids where !unique.contains(id) { unique.append(id) }
        let found = await withTaskGroup(of: (Int, MetaPreview?).self) { group in
            for (i, id) in unique.prefix(count * 3).enumerated() {
                group.addTask { (i, await detail(kind, id, append: append, keep: keep)) }
            }
            var out: [(Int, MetaPreview)] = []
            for await (i, item) in group { if let item { out.append((i, item)) } }
            return out
        }
        var seen = Set<String>()
        return found.sorted { $0.0 < $1.0 }.map(\.1).filter { seen.insert($0.id).inserted }.prefix(count).map { $0 }
    }

    private static func ids(_ rows: [[String: Any]]) -> [Int] { rows.compactMap { $0["id"] as? Int } }

    /// Out at home (digital 4, physical 5, TV 6) by today, anywhere; on Kids also rated G or PG
    /// in the US.
    private static func movieReleased(_ d: [String: Any], kids: Bool) -> Bool {
        let countries = ((d["release_dates"] as? [String: Any])?["results"] as? [[String: Any]]) ?? []
        let now = Date()
        var home = false
        var kidRated = false
        for country in countries {
            let code = country["iso_3166_1"] as? String ?? ""
            for r in (country["release_dates"] as? [[String: Any]]) ?? [] {
                let type = r["type"] as? Int ?? 0
                if [4, 5, 6].contains(type), let date = KhanFliXTmdb.date(r["release_date"] as? String), date <= now {
                    home = true
                }
                if code == "US", let cert = r["certification"] as? String, movieCerts.contains(cert) { kidRated = true }
            }
        }
        return home && (!kids || kidRated)
    }

    private static func showKidSafe(_ d: [String: Any]) -> Bool {
        let ratings = ((d["content_ratings"] as? [String: Any])?["results"] as? [[String: Any]]) ?? []
        guard let us = ratings.first(where: { $0["iso_3166_1"] as? String == "US" }),
              let rating = us["rating"] as? String
        else { return false }
        return showCerts.contains(rating)
    }

    func topMovies(kids: Bool) async -> [MetaPreview] {
        let trending = await results("trending/movie/day", pages: 3)
        return await ordered("movie", Self.ids(trending), count: 10, append: "release_dates") {
            Self.movieReleased($0, kids: kids)
        }
    }

    func topShows(kids: Bool) async -> [MetaPreview] {
        let trending = await results("trending/tv/day", pages: kids ? 3 : 1)
        return await ordered("tv", Self.ids(trending), count: 10, append: "content_ratings") {
            !kids || Self.showKidSafe($0)
        }
    }

    func comingSoon(kids: Bool) async -> [MetaPreview] {
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        day.locale = Locale(identifier: "en_US_POSIX")
        let today = day.string(from: Date())
        let later = day.string(from: Date().addingTimeInterval(60 * 86400))
        var query = [
            "sort_by": "popularity.desc",
            "primary_release_date.gte": today,
            "primary_release_date.lte": later,
            "with_release_type": "2|3",
            "region": "US",
        ]
        if kids {
            query["certification_country"] = "US"
            query["certification.lte"] = "PG"
        }
        let found = await results("discover/movie", query, pages: 1)
        return await ordered("movie", Self.ids(found), count: 15, append: "release_dates") { _ in true }
    }

    func recommendations(for title: MetaPreview, kids: Bool) async -> [MetaPreview] {
        let imdb = title.imdbId ?? (title.id.hasPrefix("tt") ? String(title.id.prefix(while: { $0 != ":" })) : nil)
        guard let imdb,
              let found = await json("find/\(imdb)", ["external_source": "imdb_id"])
        else { return [] }
        let movie = (found["movie_results"] as? [[String: Any]])?.first?["id"] as? Int
        let show = (found["tv_results"] as? [[String: Any]])?.first?["id"] as? Int
        if let movie, title.type != .series {
            let recs = await results("movie/\(movie)/recommendations")
            return await ordered("movie", Self.ids(recs), count: 15, append: "release_dates") {
                Self.movieReleased($0, kids: kids)
            }
        }
        if let show {
            let recs = await results("tv/\(show)/recommendations")
            return await ordered("tv", Self.ids(recs), count: 15, append: "content_ratings") {
                !kids || Self.showKidSafe($0)
            }
        }
        return []
    }
}

/// Fork: at most `n` TMDB requests at once.
actor KhanFliXLimiter {
    private var free: Int
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(_ n: Int) { free = n }

    func wait() async {
        if free > 0 { free -= 1; return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func signal() {
        if waiting.isEmpty { free += 1 } else { waiting.removeFirst().resume() }
    }
}

// MARK: - Card tags

/// Fork: TOP 10, NEW EPISODE and COMING SOON tags on poster cards everywhere, as on KhanFliX for
/// iPhone. Read from `KhanFliXHomeRows.shared`, so a card only shows a tag once Home worked the
/// rows out. Top 10 rows set `khanflixRankedRow`, and their cards skip the TOP 10 tag.
struct KhanFliXCardTag: View {
    let item: MetaPreview
    @Environment(\.khanflixRankedRow) private var onRankedRow

    private var label: String? {
        let rows = KhanFliXHomeRows.shared
        if rows.comingSoonIds.contains(item.id) { return "COMING SOON" }
        if rows.newEpisodeIds.contains(item.id) { return "NEW EPISODE" }
        if !onRankedRow, rows.ranks[item.id] != nil { return "TOP 10" }
        return nil
    }

    var body: some View {
        if let label {
            Text(label)
                .font(.system(size: 15, weight: .heavy))
                .kerning(0.6)
                .foregroundStyle(Color(hex: 0xFF0F0D1D))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(KhanFliXStyle.gold, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .padding(8)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

private struct KhanFliXRankedRowKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Fork: true inside a KhanFliX Top 10 row.
    var khanflixRankedRow: Bool {
        get { self[KhanFliXRankedRowKey.self] }
        set { self[KhanFliXRankedRowKey.self] = newValue }
    }
}
