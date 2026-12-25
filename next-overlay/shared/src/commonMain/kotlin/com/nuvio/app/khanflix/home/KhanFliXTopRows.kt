package com.nuvio.app.khanflix.home

import co.touchlab.kermit.Logger
import com.nuvio.app.features.addons.httpGetText
import com.nuvio.app.features.catalog.CatalogTarget
import com.nuvio.app.features.home.HomeCatalogSection
import com.nuvio.app.features.home.MetaPreview
import com.nuvio.app.features.home.PosterShape
import com.nuvio.app.features.tmdb.TmdbService
import com.nuvio.app.features.tmdb.TmdbSettingsRepository
import com.nuvio.app.features.tmdb.buildTmdbUrl
import com.nuvio.app.features.tmdb.tmdbImageUrl
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject

// KhanFliX NeXt: the Top 10 rows at the head of Home, and the US age rating the Kids profile
// limit uses. Both come from TMDB with the app's built-in key (or the personal one when set), so
// they work without any add-on. Swift keeps the results (KhanFliXHomeExtras); nothing here is
// stored.
//
// Grown-up profiles get today's TMDB trending films and shows. A Kids profile gets the most
// popular family films rated G or PG in the US and the most popular shows in TMDB's Kids genre.
object KhanFliXTopRows {
    const val KEY_PREFIX = "khanflix_top10_"

    private val log = Logger.withTag("KhanFliXTopRows")
    private val json = Json { ignoreUnknownKeys = true }

    /** US ratings a Kids profile may watch. An unrated title passes; the genre filter still applies. */
    private val kidSafeRatings = setOf("G", "PG", "TV-Y", "TV-Y7", "TV-Y7-FV", "TV-G", "TV-PG")

    class Result(val sections: List<HomeCatalogSection>, val ids: List<String>)

    private val languageNames = mapOf(
        "hi" to "HINDI", "ta" to "TAMIL", "te" to "TELUGU", "ml" to "MALAYALAM", "kn" to "KANNADA",
        "pa" to "PUNJABI", "bn" to "BENGALI", "mr" to "MARATHI", "ur" to "URDU", "ko" to "KOREAN",
        "ja" to "JAPANESE", "es" to "SPANISH", "fr" to "FRENCH", "de" to "GERMAN", "it" to "ITALIAN",
        "zh" to "CHINESE", "cn" to "CHINESE", "tr" to "TURKISH", "pt" to "PORTUGUESE", "th" to "THAI",
    )
    private val languageLock = kotlinx.atomicfu.locks.SynchronizedObject()
    private val languageTags = HashMap<String, String>()

    /** "HINDI", "KOREAN"… for a non-English title the Top 10 or Coming Soon rows brought in. */
    fun languageTag(id: String): String? =
        kotlinx.atomicfu.locks.synchronized(languageLock) { languageTags[id] }

    private fun noteLanguage(id: String, code: String?) {
        val name = code?.lowercase()?.let(languageNames::get) ?: return
        kotlinx.atomicfu.locks.synchronized(languageLock) { languageTags[id] = name }
    }

    @Serializable
    private class Page(val results: List<Entry> = emptyList())

    @Serializable
    private class Entry(
        val id: Int = 0,
        val title: String? = null,
        val name: String? = null,
        @SerialName("poster_path") val posterPath: String? = null,
        @SerialName("backdrop_path") val backdropPath: String? = null,
        val overview: String? = null,
        @SerialName("release_date") val releaseDate: String? = null,
        @SerialName("first_air_date") val firstAirDate: String? = null,
        @SerialName("vote_average") val voteAverage: Double? = null,
        val adult: Boolean = false,
        @SerialName("original_language") val originalLanguage: String? = null,
    )

    private class Spec(val key: String, val title: String, val tmdbType: String, val endpoint: String, val query: Map<String, String>)

    private fun specs(kids: Boolean): List<Spec> = if (kids) {
        listOf(
            Spec(
                "${KEY_PREFIX}kids_movies", "Top 10 Kids Movies", "movie", "discover/movie",
                mapOf(
                    "certification_country" to "US",
                    "certification.lte" to "PG",
                    "with_genres" to "10751",
                    "include_adult" to "false",
                    "sort_by" to "popularity.desc",
                    "vote_count.gte" to "50",
                ),
            ),
            Spec(
                "${KEY_PREFIX}kids_shows", "Top 10 Kids Shows", "tv", "discover/tv",
                mapOf(
                    "with_genres" to "10762",
                    "include_adult" to "false",
                    "sort_by" to "popularity.desc",
                    "vote_count.gte" to "20",
                ),
            ),
        )
    } else {
        listOf(
            Spec("${KEY_PREFIX}movies", "Top 10 Movies Today", "movie", "trending/movie/day", emptyMap()),
            Spec("${KEY_PREFIX}shows", "Top 10 Shows Today", "tv", "trending/tv/day", emptyMap()),
        )
    }

    /**
     * The two Top 10 rows for this kind of profile, plus every id their titles go by (the TMDB
     * one and, where TMDB knows it, the IMDb one) so other rows can tag the same titles.
     * An empty result means TMDB could not be reached.
     */
    @Throws(Throwable::class)
    suspend fun loadChecked(kids: Boolean): Result {
        val apiKey = TmdbSettingsRepository.effectiveApiKey().takeIf(String::isNotBlank)
            ?: return Result(emptyList(), emptyList())
        val sections = ArrayList<HomeCatalogSection>()
        val ids = ArrayList<String>()
        for (spec in specs(kids)) {
            val page = try {
                val url = buildTmdbUrl(spec.endpoint, apiKey, spec.query + ("language" to "en-US"))
                json.decodeFromString<Page>(httpGetText(url))
            } catch (error: CancellationException) {
                throw error
            } catch (error: Throwable) {
                log.w { "Top 10 fetch failed for ${spec.key}: ${error::class.simpleName}" }
                null
            } ?: continue
            val pairs = page.results.filter { it.id > 0 && !it.adult }.take(10)
                .mapNotNull { entry -> entry.toPreview(spec.tmdbType)?.let { entry to it } }
            val entries = pairs.map { it.first }
            val items = pairs.map { it.second }
            if (items.size < 3) continue
            sections += HomeCatalogSection(
                key = spec.key,
                title = spec.title,
                subtitle = "",
                addonName = "TMDB",
                target = CatalogTarget.Addon(
                    manifestUrl = "khanflix://top10",
                    contentType = if (spec.tmdbType == "tv") "series" else "movie",
                    catalogId = spec.key,
                ),
                items = items,
                availableItemCount = items.size,
                hasMore = false,
            )
            ids += items.map { it.id }
            val imdb = imdbIds(entries, spec.tmdbType)
            ids += imdb.filterNotNull()
            // Rank labels for the details page ("TOP 10 · #3 in Movies Today").
            val what = if (spec.tmdbType == "tv") "Shows" else "Movies"
            val label = if (kids) "Kids $what" else "$what Today"
            kotlinx.atomicfu.locks.synchronized(rankLock) {
                items.forEachIndexed { index, item ->
                    val text = "TOP 10 \u00B7 #${index + 1} in $label"
                    ranks[item.id] = text
                    imdb.getOrNull(index)?.let { ranks[it] = text }
                }
            }
        }
        return Result(sections, ids)
    }

    private val rankLock = kotlinx.atomicfu.locks.SynchronizedObject()
    private val ranks = HashMap<String, String>()

    /** "TOP 10 · #3 in Movies Today" for a title in today's Top 10 rows, or null. */
    fun rankLabel(id: String): String? = kotlinx.atomicfu.locks.synchronized(rankLock) { ranks[id] }

    private suspend fun imdbIds(entries: List<Entry>, tmdbType: String): List<String?> = coroutineScope {
        val gate = Semaphore(4)
        entries.map { entry ->
            async {
                gate.withPermit {
                    try {
                        TmdbService.tmdbToImdb(entry.id, tmdbType)
                    } catch (error: CancellationException) {
                        throw error
                    } catch (_: Throwable) {
                        null
                    }
                }
            }
        }.awaitAll()
    }

    private fun Entry.toPreview(tmdbType: String): MetaPreview? {
        val label = listOfNotNull(title, name).map(String::trim).firstOrNull(String::isNotBlank) ?: return null
        val date = (if (tmdbType == "tv") firstAirDate else releaseDate)?.takeIf(String::isNotBlank)
        noteLanguage("tmdb:$id", originalLanguage)
        return MetaPreview(
            id = "tmdb:$id",
            type = if (tmdbType == "tv") "series" else "movie",
            name = label,
            poster = tmdbImageUrl(posterPath, "w500") ?: tmdbImageUrl(backdropPath, "w780"),
            banner = tmdbImageUrl(backdropPath, "w1280"),
            posterShape = PosterShape.Poster,
            description = overview?.trim()?.takeIf(String::isNotBlank),
            releaseInfo = date?.take(4),
            rawReleaseDate = date,
            imdbRating = voteAverage?.takeIf { it > 0.0 }?.let { (kotlin.math.round(it * 10.0) / 10.0).toString() },
        )
    }

    const val COMING_SOON_KEY = "khanflix_coming_soon"
    private const val COMING_SOON_DAYS = 60

    /**
     * The Coming Soon row (after the main KhanFliX TV app): films streaming in the next 60 days
     * (US digital release) and series premiering in that time, soonest first, up to 20. On a Kids
     * profile: family films rated G/PG and kids' series only. Save one to the Library ("Add to
     * Library" on its page) to be reminded: it then shows in the calendar and New Episodes.
     * Empty when TMDB can't be reached.
     */
    @Throws(Throwable::class)
    suspend fun comingSoonChecked(kids: Boolean): List<HomeCatalogSection> {
        val apiKey = TmdbSettingsRepository.effectiveApiKey().takeIf(String::isNotBlank) ?: return emptyList()
        val today = com.nuvio.app.features.watchprogress.CurrentDateProvider.todayIsoDate().take(10)
        val until = addDays(today, COMING_SOON_DAYS) ?: return emptyList()
        val movieQuery = buildMap {
            put("region", "US")
            put("with_release_type", "4")
            put("release_date.gte", addDays(today, 1) ?: today)
            put("release_date.lte", until)
            put("sort_by", "popularity.desc")
            put("include_adult", "false")
            put("language", "en-US")
            if (kids) {
                put("certification_country", "US")
                put("certification.lte", "PG")
                put("with_genres", "10751")
            }
        }
        val tvQuery = buildMap {
            put("first_air_date.gte", addDays(today, 1) ?: today)
            put("first_air_date.lte", until)
            put("sort_by", "popularity.desc")
            put("include_adult", "false")
            put("language", "en-US")
            put("with_original_language", "en|hi")
            if (kids) put("with_genres", "10762")
        }
        suspend fun page(endpoint: String, query: Map<String, String>, tmdbType: String): List<MetaPreview> = try {
            json.decodeFromString<Page>(httpGetText(buildTmdbUrl(endpoint, apiKey, query)))
                .results.filter { it.id > 0 && !it.adult && !it.posterPath.isNullOrBlank() }
                .mapNotNull { it.toPreview(tmdbType) }
        } catch (error: CancellationException) {
            throw error
        } catch (error: Throwable) {
            log.w { "Coming Soon fetch failed for $endpoint: ${error::class.simpleName}" }
            emptyList()
        }
        val items = (page("discover/movie", movieQuery, "movie") + page("discover/tv", tvQuery, "tv"))
            .sortedBy { it.rawReleaseDate ?: "9999" }
            .take(20)
        if (items.size < 4) return emptyList()
        return listOf(
            HomeCatalogSection(
                key = COMING_SOON_KEY,
                title = "Coming Soon",
                subtitle = "",
                addonName = "TMDB",
                target = CatalogTarget.Addon(
                    manifestUrl = "khanflix://coming-soon",
                    contentType = "movie",
                    catalogId = COMING_SOON_KEY,
                ),
                items = items,
                availableItemCount = items.size,
                hasMore = false,
            ),
        )
    }

    const val BECAUSE_KEY = "khanflix_because_liked"

    /**
     * "Because you liked <name>": TMDB's recommendations for a liked title, up to 20, or empty.
     * [type] is the catalog type, [id] an IMDb or tmdb: id.
     */
    @Throws(Throwable::class)
    suspend fun becauseLikedChecked(type: String, id: String, name: String): List<HomeCatalogSection> {
        val apiKey = TmdbSettingsRepository.effectiveApiKey().takeIf(String::isNotBlank) ?: return emptyList()
        val tmdbType = if (type.equals("movie", ignoreCase = true)) "movie" else "tv"
        val items = try {
            val tmdbId = TmdbService.ensureTmdbId(id, tmdbType) ?: return emptyList()
            json.decodeFromString<Page>(
                httpGetText(buildTmdbUrl("$tmdbType/$tmdbId/recommendations", apiKey, mapOf("language" to "en-US"))),
            ).results.filter { it.id > 0 && !it.adult && !it.posterPath.isNullOrBlank() }
                .take(20)
                .mapNotNull { it.toPreview(tmdbType) }
        } catch (error: CancellationException) {
            throw error
        } catch (error: Throwable) {
            log.w { "Because-you-liked fetch failed: ${error::class.simpleName}" }
            emptyList()
        }
        if (items.size < 4) return emptyList()
        return listOf(
            HomeCatalogSection(
                key = BECAUSE_KEY,
                title = "Because you liked $name",
                subtitle = "",
                addonName = "TMDB",
                target = CatalogTarget.Addon(
                    manifestUrl = "khanflix://because",
                    contentType = if (tmdbType == "tv") "series" else "movie",
                    catalogId = BECAUSE_KEY,
                ),
                items = items,
                availableItemCount = items.size,
                hasMore = false,
            ),
        )
    }

    /** "2026-12-25" plus [days], or null for a date it can't read. */
    internal fun addDays(isoDate: String, days: Int): String? {
        val parts = isoDate.split('-').mapNotNull(String::toIntOrNull)
        if (parts.size != 3) return null
        var (y, m, d) = parts
        // Days from civil (Howard Hinnant), then back.
        y -= if (m <= 2) 1 else 0
        val era = (if (y >= 0) y else y - 399) / 400
        val yoe = y - era * 400
        val doy = (153 * (m + (if (m > 2) -3 else 9)) + 2) / 5 + d - 1
        val doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        val z = era * 146097 + doe - 719468 + days
        val z2 = z + 719468
        val era2 = (if (z2 >= 0) z2 else z2 - 146096) / 146097
        val doe2 = z2 - era2 * 146097
        val yoe2 = (doe2 - doe2 / 1460 + doe2 / 36524 - doe2 / 146096) / 365
        val doy2 = doe2 - (365 * yoe2 + yoe2 / 4 - yoe2 / 100)
        val mp = (5 * doy2 + 2) / 153
        val day = doy2 - (153 * mp + 2) / 5 + 1
        val month = mp + (if (mp < 10) 3 else -9)
        val year = yoe2 + era2 * 400 + (if (month <= 2) 1 else 0)
        return "${year.toString().padStart(4, '0')}-${month.toString().padStart(2, '0')}-${day.toString().padStart(2, '0')}"
    }

    const val NEW_EPISODES_KEY = "khanflix_new_episodes"
    private const val NEW_EPISODES_DAYS = 7

    /**
     * The New Episodes row (after Nuvio One): shows you follow (watch progress and Library) with
     * an episode out in the last week, today included, newest first, one card per show. Built from
     * the release calendar's pass; null when there is nothing new.
     */
    fun episodesOutSection(state: com.nuvio.app.khanflix.calendar.KhanFliXCalendarUiState): HomeCatalogSection? {
        val seen = HashSet<String>()
        val items = (state.upcoming.filter { it.daysFromToday == 0 } + state.justAired)
            .filter { it.daysFromToday in -NEW_EPISODES_DAYS..0 }
            .sortedByDescending { it.daysFromToday }
            .flatMap { it.items }
            .filter { seen.add(it.showKey) }
            .map { it.toMetaPreview() }
        if (items.isEmpty()) return null
        return HomeCatalogSection(
            key = NEW_EPISODES_KEY,
            title = "New Episodes",
            subtitle = "",
            addonName = "KhanFliX",
            target = CatalogTarget.Addon(
                manifestUrl = "khanflix://new-episodes",
                contentType = "series",
                catalogId = NEW_EPISODES_KEY,
            ),
            items = items,
            availableItemCount = items.size,
            hasMore = false,
        )
    }

    /** True when a Kids profile may see a title with this US rating ("" means unrated). */
    fun isKidSafe(rating: String): Boolean {
        val trimmed = rating.trim().uppercase()
        return trimmed.isEmpty() || trimmed == "NR" || trimmed in kidSafeRatings
    }

    /**
     * The US age rating of a catalog title: "" when TMDB has none, null when it could not be
     * looked up (no key, unknown id, network error). [type] is the catalog type ("movie" or
     * "series"); [id] may be an IMDb id or a tmdb: one.
     */
    @Throws(Throwable::class)
    suspend fun usRatingChecked(type: String, id: String): String? {
        val apiKey = TmdbSettingsRepository.effectiveApiKey().takeIf(String::isNotBlank) ?: return null
        val tmdbType = if (type.equals("movie", ignoreCase = true)) "movie" else "tv"
        return try {
            val tmdbId = TmdbService.ensureTmdbId(id, tmdbType) ?: return null
            if (tmdbType == "movie") {
                val body = json.parseToJsonElement(httpGetText(buildTmdbUrl("movie/$tmdbId/release_dates", apiKey))).jsonObject
                movieRating(body)
            } else {
                val body = json.parseToJsonElement(httpGetText(buildTmdbUrl("tv/$tmdbId/content_ratings", apiKey))).jsonObject
                tvRating(body)
            }
        } catch (error: CancellationException) {
            throw error
        } catch (error: Throwable) {
            log.w { "Rating lookup failed for $type $id: ${error::class.simpleName}" }
            null
        }
    }

    private fun JsonObject.str(name: String): String? = (this[name] as? JsonPrimitive)?.contentOrNull

    private fun usEntry(body: JsonObject): JsonObject? =
        (body["results"] as? JsonArray)
            ?.mapNotNull { it as? JsonObject }
            ?.firstOrNull { it.str("iso_3166_1").equals("US", ignoreCase = true) }

    private fun movieRating(body: JsonObject): String {
        val dates = (usEntry(body)?.get("release_dates") as? JsonArray)?.mapNotNull { it as? JsonObject }.orEmpty()
        // Theatrical (3) first, then any other US release that carries a rating.
        val ordered = dates.sortedBy { if ((it["type"] as? JsonPrimitive)?.intOrNull == 3) 0 else 1 }
        return ordered.firstNotNullOfOrNull { it.str("certification")?.trim()?.takeIf(String::isNotBlank) } ?: ""
    }

    private fun tvRating(body: JsonObject): String =
        usEntry(body)?.str("rating")?.trim()?.takeIf(String::isNotBlank) ?: ""
}
