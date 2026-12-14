package com.nuvio.app.khanflix.calendar

import com.nuvio.app.features.home.MetaPreview

// KhanFliX NeXt: release calendar (fork overlay, copied into the source tree by the NeXt build).
// Public because the SwiftUI calendar screen reads it through the SharedCore framework.

/**
 * One card on the calendar: a followed show's episode (or a batch of episodes dropped the same
 * day, like a full season on a streaming service) airing on one local calendar day.
 */
data class KhanFliXCalendarItem(
    val showId: String,
    /** Normalized series type ("series") so Detail resolves the same meta add-ons. */
    val showType: String,
    val showTitle: String,
    val showYear: String?,
    val showPoster: String?,
    val showBackground: String?,
    val showLogo: String?,
    val season: Int,
    val firstEpisode: Int,
    val lastEpisode: Int,
    val episodeCount: Int,
    /** The episode's title when the card holds a single episode. */
    val episodeTitle: String?,
    val episodeThumbnail: String?,
    /** Local calendar air date, ISO yyyy-MM-dd. */
    val airDateIso: String,
    /** Whole days from today to [airDateIso]: negative = already aired, 0 = today. */
    val daysFromToday: Int,
) {
    val showKey: String get() = "$showType:$showId"
    val key: String get() = "$showKey:$airDateIso:$season"

    /** Card artwork: the episode still for a single episode, otherwise the show's backdrop. */
    val imageUrl: String?
        get() = (if (episodeCount == 1) episodeThumbnail else null) ?: showBackground ?: showPoster

    /** Aired in the last [KhanFliXCalendarNewDays] days, not counting today. */
    val isNew: Boolean get() = daysFromToday in -KhanFliXCalendarNewDays..-1

    /** `S02E05`, or `S01E01-E08` for a same-day batch. */
    val episodeLabel: String
        get() {
            val first = "S${season.pad2()}E${firstEpisode.pad2()}"
            return if (lastEpisode > firstEpisode) "$first-E${lastEpisode.pad2()}" else first
        }

    fun toMetaPreview(): MetaPreview = MetaPreview(
        id = showId,
        type = showType,
        name = showTitle,
        poster = showPoster,
        banner = showBackground,
        logo = showLogo,
        releaseInfo = showYear,
    )
}

private fun Int.pad2(): String = if (this in 0..9) "0$this" else toString()

/** One day on the calendar, its cards sorted by show title. */
data class KhanFliXCalendarDay(
    val airDateIso: String,
    val daysFromToday: Int,
    val items: List<KhanFliXCalendarItem>,
)

data class KhanFliXCalendarUiState(
    /** Days that already aired inside the look-back window, newest first. */
    val justAired: List<KhanFliXCalendarDay> = emptyList(),
    /** Today and the days ahead, soonest first. */
    val upcoming: List<KhanFliXCalendarDay> = emptyList(),
    /** Episodes that aired in the last [KhanFliXCalendarNewDays] days, not counting today. */
    val newEpisodeCount: Int = 0,
    /** Backdrop of the newest just-aired show, for the Home entry card. */
    val newestBackdrop: String? = null,
    val isLoading: Boolean = false,
    /** True once one full pass has published, even if it found nothing. */
    val hasLoaded: Boolean = false,
) {
    val isEmpty: Boolean get() = justAired.isEmpty() && upcoming.isEmpty()
}
