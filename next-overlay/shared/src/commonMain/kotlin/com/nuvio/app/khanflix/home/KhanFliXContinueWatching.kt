package com.nuvio.app.khanflix.home

import com.nuvio.app.features.watchprogress.WatchProgressEntry
import com.nuvio.app.features.watchprogress.calculateReleaseAlertState
import com.nuvio.app.features.watchprogress.isContinueWatchingNextUp
import com.nuvio.app.features.watchprogress.parseReleaseDateToEpochMs
import kotlinx.atomicfu.locks.SynchronizedObject
import kotlinx.atomicfu.locks.synchronized

// KhanFliX NeXt: two Continue Watching tweaks, applied to the finished row in one call
// (HomeViewModel.publishContinueWatching → [arrange]).
//
// 1. Tidy (switch "khanflix_cw_tidy", on by default; only hides cards, never deletes progress, so
//    turning it off brings them back): a show untouched for 60 days leaves the row, and so does a
//    film stopped in its first 5 minutes once a day has passed since.
// 2. New episode: an Up Next card whose episode came out after the previous one was watched (the
//    shared release-alert rule, 60-day window) says "New Episode" (or "New Season") and moves to
//    the front, ordered by when it aired. The Up Next resolver notes these in [noteNextUp].
object KhanFliXContinueWatching {
    const val SHOW_IDLE_DAYS = 60L
    const val FILM_EARLY_STOP_MS = 5L * 60L * 1000L
    const val FILM_EARLY_STOP_GRACE_MS = 24L * 60L * 60L * 1000L
    private const val DAY_MS = 24L * 60L * 60L * 1000L

    class NewDrop(val releaseEpochMs: Long, val newSeason: Boolean) {
        val label: String get() = if (newSeason) "New Season" else "New Episode"
    }

    private val lock = SynchronizedObject()
    private val drops = HashMap<String, NewDrop>()

    /** Called by the Up Next resolver for every next-up card it builds (patched in). */
    fun noteNextUp(
        videoId: String,
        seedMarkedAtEpochMs: Long,
        seedSeasonNumber: Int?,
        nextSeasonNumber: Int?,
        released: String?,
    ) {
        val state = calculateReleaseAlertState(seedMarkedAtEpochMs, seedSeasonNumber, nextSeasonNumber, released)
        val releaseAt = parseReleaseDateToEpochMs(released)
        synchronized(lock) {
            if (state.isReleaseAlert && releaseAt != null) {
                drops[videoId] = NewDrop(releaseAt, state.isNewSeasonRelease)
            } else {
                drops.remove(videoId)
            }
        }
    }

    /** The "New Episode" / "New Season" note for an Up Next card, or null. */
    fun dropFor(entry: WatchProgressEntry): NewDrop? =
        if (entry.isContinueWatchingNextUp) synchronized(lock) { drops[entry.videoId] } else null

    fun arrange(entries: List<WatchProgressEntry>, tidy: Boolean, nowEpochMs: Long): List<WatchProgressEntry> {
        val known = synchronized(lock) { HashMap(drops) }
        // A new drop always stays, however long ago the show was last watched.
        val kept = if (tidy) {
            entries.filterNot { entry ->
                !(entry.isContinueWatchingNextUp && known.containsKey(entry.videoId)) && isStale(entry, nowEpochMs)
            }
        } else {
            entries
        }
        val fresh = kept.mapNotNull { entry ->
            known[entry.videoId]?.takeIf { entry.isContinueWatchingNextUp }?.let { entry to it.releaseEpochMs }
        }
        if (fresh.isEmpty()) return kept
        val freshIds = fresh.map { it.first.videoId }.toSet()
        return fresh.sortedByDescending { it.second }.map { it.first } + kept.filterNot { it.videoId in freshIds }
    }

    internal fun isStale(entry: WatchProgressEntry, nowEpochMs: Long): Boolean {
        val idleMs = nowEpochMs - entry.lastUpdatedEpochMs
        val isShow = entry.seasonNumber != null || entry.episodeNumber != null ||
            entry.contentType.equals("series", ignoreCase = true) || entry.contentType.equals("tv", ignoreCase = true)
        if (isShow) return idleMs > SHOW_IDLE_DAYS * DAY_MS
        if (entry.isContinueWatchingNextUp || idleMs <= FILM_EARLY_STOP_GRACE_MS) return false
        val positionMs = when {
            entry.lastPositionMs > 0L -> entry.lastPositionMs
            // A provider that only reports a percentage: work the position out, or keep the card.
            (entry.normalizedProgressPercent ?: 0f) > 0f ->
                if (entry.durationMs > 0L) (entry.durationMs * (entry.normalizedProgressPercent ?: 0f) / 100f).toLong() else return false
            else -> 0L
        }
        return positionMs < FILM_EARLY_STOP_MS
    }
}
