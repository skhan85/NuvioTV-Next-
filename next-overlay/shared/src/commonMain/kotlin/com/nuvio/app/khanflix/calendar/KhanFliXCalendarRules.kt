package com.nuvio.app.khanflix.calendar

import com.nuvio.app.core.time.EpisodeReleaseDatePlatform
import com.nuvio.app.core.time.daysUntilEpisodeRelease
import com.nuvio.app.core.time.parseEpisodeReleaseLocalDate
import com.nuvio.app.features.details.MetaDetails
import com.nuvio.app.features.details.SPECIALS_SEASON_NUMBER
import com.nuvio.app.features.details.normalizeSeasonNumber
import com.nuvio.app.features.details.sortedPlayableEpisodes
import com.nuvio.app.features.notifications.normalizeSeriesType
import com.nuvio.app.features.upcoming.upcomingShowYearLabel

// KhanFliX NeXt: release calendar rules. Pure (no repositories, no clock) so they stay testable.

/** How far back the "Just aired" part of the calendar reaches. */
const val KhanFliXCalendarPastDays: Int = 7

/** How far ahead the calendar reaches. */
const val KhanFliXCalendarFutureDays: Int = 30

/** Episodes that aired 1 to this many days ago count as "new" (today's may not be out yet). */
const val KhanFliXCalendarNewDays: Int = 3

/**
 * Every non-special episode of [meta] whose local air date falls inside the window, grouped into
 * one item per (season, day) so a same-day season drop is one card, not eight.
 */
fun calendarItemsForShow(
    meta: MetaDetails,
    todayIsoDate: String,
    pastDays: Int = KhanFliXCalendarPastDays,
    futureDays: Int = KhanFliXCalendarFutureDays,
    localDateAtEpochMs: (Long) -> String? = EpisodeReleaseDatePlatform::localIsoDateAtEpochMs,
): List<KhanFliXCalendarItem> {
    data class Hit(val season: Int, val episode: Int, val title: String?, val thumb: String?, val date: String, val days: Int)

    val hits = meta.sortedPlayableEpisodes().mapNotNull { video ->
        val season = video.season ?: return@mapNotNull null
        val episode = video.episode ?: return@mapNotNull null
        if (normalizeSeasonNumber(season) <= SPECIALS_SEASON_NUMBER) return@mapNotNull null
        val days = daysUntilEpisodeRelease(todayIsoDate, video.released, localDateAtEpochMs)
            ?: return@mapNotNull null
        if (days < -pastDays || days > futureDays) return@mapNotNull null
        val date = parseEpisodeReleaseLocalDate(video.released, localDateAtEpochMs) ?: return@mapNotNull null
        Hit(
            season = season,
            episode = episode,
            title = video.title.takeIf { it.isNotBlank() },
            thumb = video.thumbnail?.takeIf { it.isNotBlank() },
            date = date,
            days = days,
        )
    }

    val showType = normalizeSeriesType(meta.type)
    val year = upcomingShowYearLabel(meta.releaseInfo)
    return hits
        .groupBy { it.date to it.season }
        .map { (_, group) ->
            val sorted = group.sortedBy { it.episode }
            val first = sorted.first()
            KhanFliXCalendarItem(
                showId = meta.id,
                showType = showType,
                showTitle = meta.name,
                showYear = year,
                showPoster = meta.poster,
                showBackground = meta.background,
                showLogo = meta.logo,
                season = first.season,
                firstEpisode = first.episode,
                lastEpisode = sorted.last().episode,
                episodeCount = sorted.size,
                episodeTitle = if (sorted.size == 1) first.title else null,
                episodeThumbnail = first.thumb,
                airDateIso = first.date,
                daysFromToday = first.days,
            )
        }
}

/** Filter options for the Release Calendar UI. */
enum class KhanFliXCalendarFilter(val label: String) {
    ALL("All"),
    WATCHLIST_ONLY("Watchlist"),
    PREMIERES("Premieres"),
}

/** Filters calendar items by watchlist membership or season/series premiere status. */
fun filterCalendarItems(
    items: List<KhanFliXCalendarItem>,
    filter: KhanFliXCalendarFilter,
    watchlistShowIds: Set<String> = emptySet(),
): List<KhanFliXCalendarItem> = when (filter) {
    KhanFliXCalendarFilter.ALL -> items
    KhanFliXCalendarFilter.WATCHLIST_ONLY ->
        if (watchlistShowIds.isEmpty()) items else items.filter { it.showId in watchlistShowIds }
    KhanFliXCalendarFilter.PREMIERES ->
        items.filter { it.firstEpisode == 1 }
}

/** Groups items into days and splits them into the "Just aired" and "Coming up" halves. */
fun buildCalendarState(items: List<KhanFliXCalendarItem>): KhanFliXCalendarUiState {
    val unique = items.distinctBy { it.key }
    val days = unique
        .groupBy { it.airDateIso }
        .map { (date, dayItems) ->
            KhanFliXCalendarDay(
                airDateIso = date,
                daysFromToday = dayItems.first().daysFromToday,
                items = dayItems.sortedWith(
                    compareBy<KhanFliXCalendarItem> { it.showTitle.lowercase() }
                        .thenBy { it.season }
                        .thenBy { it.firstEpisode },
                ),
            )
        }
    val newItems = unique.filter { it.isNew }
    return KhanFliXCalendarUiState(
        justAired = days.filter { it.daysFromToday < 0 }.sortedByDescending { it.daysFromToday },
        upcoming = days.filter { it.daysFromToday >= 0 }.sortedBy { it.daysFromToday },
        newEpisodeCount = newItems.sumOf { it.episodeCount },
        newestBackdrop = newItems.maxByOrNull { it.daysFromToday }?.let { it.showBackground ?: it.showPoster },
        isLoading = false,
        hasLoaded = true,
    )
}
