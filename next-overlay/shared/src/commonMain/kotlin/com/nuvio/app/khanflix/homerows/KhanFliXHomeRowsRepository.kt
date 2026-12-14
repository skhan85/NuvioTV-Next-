package com.nuvio.app.khanflix.homerows

import co.touchlab.kermit.Logger
import com.nuvio.app.core.coroutines.uncaughtCoroutineLogger
import com.nuvio.app.core.profile.ActiveProfileProvider
import com.nuvio.app.features.addons.httpGetText
import com.nuvio.app.features.catalog.CatalogTarget
import com.nuvio.app.features.home.HomeCatalogSection
import com.nuvio.app.features.home.MetaPreview
import com.nuvio.app.features.profiles.ProfileRepository
import com.nuvio.app.features.tmdb.TmdbService
import com.nuvio.app.features.tmdb.TmdbSettingsRepository
import com.nuvio.app.features.tmdb.buildTmdbUrl
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlin.concurrent.Volatile
import kotlin.time.Clock
import kotlin.time.ExperimentalTime

// KhanFliX NeXt: the KhanFliX Home rows that don't come from an add-on. Top 10 Today, Trending
// Movies, Trending Shows and Coming Soon, all from TMDB with NeXt's own key (the personal key in
// Settings wins when one is set). Every title is turned into its IMDb id so a card opens the same
// Detail page an add-on card would. Loaded once per launch and kept for six hours; nothing is
// saved to disk. Kids profiles (a profile whose name says "kid") get none of these rows until the
// Kids batch adds a kid-safe Top 10.
object KhanFliXHomeRowsRepository {
    const val KEY_PREFIX = "khanflix_home_"
    private const val CACHE_TTL_MS = 6L * 60L * 60L * 1_000L
    private const val LOOKUP_CONCURRENCY = 8
    private const val PASS_TIMEOUT_MS = 20_000L
    private const val ROW_LIMIT = 20

    private val log = Logger.withTag("KhanFliXHomeRows")
    private val json = Json { ignoreUnknownKeys = true }
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default + uncaughtCoroutineLogger("KhanFliXHomeRows"))

    private val _sections = MutableStateFlow<List<HomeCatalogSection>>(emptyList())
    /** Every row, kids or not. Read [sectionsForActiveProfile] to place them. */
    val sections: StateFlow<List<HomeCatalogSection>> = _sections.asStateFlow()

    @Volatile private var passJob: Job? = null
    @Volatile private var loadedAtMs: Long = 0L

    /** True when the active profile is a Kids profile, judged by its name. */
    fun activeProfileIsKids(): Boolean {
        val slot = ActiveProfileProvider.activeProfileId
        val name = ProfileRepository.state.value.profiles.firstOrNull { it.profileIndex == slot }?.name ?: return false
        return name.contains("kid", ignoreCase = true)
    }

    fun sectionsForActiveProfile(): List<HomeCatalogSection> =
        if (activeProfileIsKids()) emptyList() else _sections.value

    /** Starts a pass unless one is running or the rows are under six hours old. */
    @OptIn(ExperimentalTime::class)
    fun load(force: Boolean = false) {
        if (passJob?.isActive == true) return
        val now = Clock.System.now().toEpochMilliseconds()
        if (!force && _sections.value.isNotEmpty() && now - loadedAtMs < CACHE_TTL_MS) return
        passJob = scope.launch {
            try {
                val built = withTimeoutOrNull(PASS_TIMEOUT_MS) { buildRows() }
                if (!built.isNullOrEmpty()) {
                    _sections.value = built
                    loadedAtMs = Clock.System.now().toEpochMilliseconds()
                }
                log.i { "rows: ${built?.map { "${it.title}=${it.items.size}" } ?: "timed out"}" }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                log.w { "rows failed: ${e.message}" }
            }
        }
    }

    private suspend fun buildRows(): List<HomeCatalogSection> = coroutineScope {
        val apiKey = TmdbSettingsRepository.effectiveApiKey().takeIf(String::isNotBlank) ?: return@coroutineScope emptyList()
        val today = todayIso()
        val topToday = async { page(apiKey, "trending/all/day") }
        val movies = async { page(apiKey, "trending/movie/week") }
        val shows = async { page(apiKey, "trending/tv/week") }
        val upcoming = async { page(apiKey, "movie/upcoming", mapOf("region" to "CA")) }

        val top10 = topToday.await()
            .filter { it.mediaType == "movie" || it.mediaType == "tv" }
            .take(10)
        val soon = upcoming.await()
            .map { it.copy(mediaType = "movie") }
            .filter { (it.releaseDate ?: "") > today }
            .sortedBy { it.releaseDate }

        val rows = listOf(
            Triple("top10", "Top 10 Today", top10),
            Triple("trending_movies", "Trending Movies", movies.await().map { it.copy(mediaType = "movie") }),
            Triple("trending_shows", "Trending Shows", shows.await().map { it.copy(mediaType = "tv") }),
            Triple("coming_soon", "Coming Soon", soon),
        )

        val gate = Semaphore(LOOKUP_CONCURRENCY)
        rows.map { (id, title, results) ->
            async {
                val items = results.take(ROW_LIMIT).mapIndexed { index, result ->
                    async { gate.withPermit { toPreview(result, rank = if (id == "top10") index + 1 else null) } }
                }.awaitAll().filterNotNull()
                if (items.isEmpty()) null else HomeCatalogSection(
                    key = KEY_PREFIX + id,
                    title = title,
                    subtitle = "KhanFliX",
                    addonName = "KhanFliX",
                    target = CatalogTarget.Addon(
                        manifestUrl = "khanflix://home",
                        contentType = if (id == "trending_shows") "series" else "movie",
                        catalogId = KEY_PREFIX + id,
                    ),
                    items = items,
                )
            }
        }.awaitAll().filterNotNull()
    }

    private suspend fun page(apiKey: String, endpoint: String, query: Map<String, String> = emptyMap()): List<TmdbListItem> =
        runCatching {
            json.decodeFromString<TmdbListPage>(httpGetText(buildTmdbUrl(endpoint, apiKey, query + ("language" to "en-US")))).results
        }.onFailure { log.w { "TMDB $endpoint failed" } }.getOrDefault(emptyList())

    private suspend fun toPreview(item: TmdbListItem, rank: Int?): MetaPreview? {
        val type = if (item.mediaType == "tv") "series" else "movie"
        val imdbId = TmdbService.tmdbToImdb(item.id, if (type == "series") "tv" else "movie") ?: return null
        val name = item.title ?: item.name ?: return null
        val date = item.releaseDate ?: item.firstAirDate
        return MetaPreview(
            id = imdbId,
            type = type,
            name = name,
            poster = item.posterPath?.let { "https://image.tmdb.org/t/p/w500$it" },
            banner = item.backdropPath?.let { "https://image.tmdb.org/t/p/w1280$it" },
            description = item.overview?.takeIf(String::isNotBlank),
            releaseInfo = when {
                rank != null -> "#$rank"
                else -> date?.take(4)
            },
            rawReleaseDate = date,
            popularity = item.popularity,
            voteCount = item.voteCount,
            imdbRating = item.voteAverage?.takeIf { it > 0 }?.let { ((it * 10).toInt() / 10.0).toString() },
        )
    }

    @OptIn(ExperimentalTime::class)
    private fun todayIso(): String = Clock.System.now().toString().take(10)
}

@Serializable
private data class TmdbListPage(val results: List<TmdbListItem> = emptyList())

@Serializable
private data class TmdbListItem(
    val id: Int,
    @SerialName("media_type") val mediaType: String? = null,
    val title: String? = null,
    val name: String? = null,
    val overview: String? = null,
    @SerialName("poster_path") val posterPath: String? = null,
    @SerialName("backdrop_path") val backdropPath: String? = null,
    @SerialName("release_date") val releaseDate: String? = null,
    @SerialName("first_air_date") val firstAirDate: String? = null,
    val popularity: Double? = null,
    @SerialName("vote_count") val voteCount: Int? = null,
    @SerialName("vote_average") val voteAverage: Double? = null,
)
