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
            val entries = page.results.filter { it.id > 0 && !it.adult }.take(10)
            val items = entries.mapNotNull { it.toPreview(spec.tmdbType) }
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
            ids += imdbIds(entries, spec.tmdbType)
        }
        return Result(sections, ids)
    }

    private suspend fun imdbIds(entries: List<Entry>, tmdbType: String): List<String> = coroutineScope {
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
        }.awaitAll().filterNotNull()
    }

    private fun Entry.toPreview(tmdbType: String): MetaPreview? {
        val label = listOfNotNull(title, name).map(String::trim).firstOrNull(String::isNotBlank) ?: return null
        val date = (if (tmdbType == "tv") firstAirDate else releaseDate)?.takeIf(String::isNotBlank)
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

    const val NEW_EPISODES_KEY = "khanflix_new_episodes"
    private const val NEW_EPISODES_DAYS = 7

    /**
     * The New Episodes row (after Nuvio One): shows you follow (watch progress and Library) with
     * an episode out in the last week, today included, newest first, one card per show. Built from
     * the release calendar's pass; null when there is nothing new.
     */
    fun newEpisodesSection(state: com.nuvio.app.khanflix.calendar.KhanFliXCalendarUiState): HomeCatalogSection? {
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
