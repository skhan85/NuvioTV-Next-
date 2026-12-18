package com.nuvio.app.khanflix.credits

import com.nuvio.app.features.player.skip.SkipIntroRepository
import com.nuvio.app.features.watchprogress.WatchProgressPlaybackSession
import kotlinx.atomicfu.locks.SynchronizedObject
import kotlinx.atomicfu.locks.synchronized
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/**
 * KhanFliX: where a title's end credits start, from IntroDB, for titles played in Infuse.
 *
 * Looked up in the background when Infuse is opened, and read when Infuse hands back: a position
 * that reached the credits is recorded as watched to the end (marked watched, Continue Watching
 * moves on). Without a usable time the position is recorded as Infuse sent it.
 */
object KhanFliXCredits {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val lock = SynchronizedObject()
    /** Credits start in seconds; 0 when IntroDB has none. */
    private val starts = HashMap<String, Double>()
    private const val LOOKUP_TIMEOUT_MS = 8_000L
    /** Seconds before the credits start that still count as reaching them. */
    private const val LEAD_SECONDS = 10.0
    private val endingTypes = setOf("outro", "ed", "mixed-ed", "credits", "ending", "movie-credits")

    private fun key(playback: WatchProgressPlaybackSession): String =
        "${playback.parentMetaId}:${playback.seasonNumber ?: 0}:${playback.episodeNumber ?: 0}"

    /** The credits start already looked up for [playback]; null when not (yet) known. */
    fun cached(playback: WatchProgressPlaybackSession): Double? =
        synchronized(lock) { starts[key(playback)] }?.takeIf { it > 0.0 }

    fun isLookedUp(playback: WatchProgressPlaybackSession): Boolean =
        synchronized(lock) { starts.containsKey(key(playback)) }

    /** Starts the lookup; nothing waits on it. */
    fun prefetch(playback: WatchProgressPlaybackSession) {
        if (isLookedUp(playback)) return
        scope.launch { lookup(playback) }
    }

    /** Looks [playback]'s credits up (once), then runs [then] with the result. */
    fun lookupThen(playback: WatchProgressPlaybackSession, then: (Double?) -> Unit) {
        scope.launch { then(lookup(playback)) }
    }

    private suspend fun lookup(playback: WatchProgressPlaybackSession): Double? {
        if (isLookedUp(playback)) return cached(playback)
        val start = withTimeoutOrNull(LOOKUP_TIMEOUT_MS) {
            runCatching {
                val intervals = if (playback.parentMetaType.equals("movie", ignoreCase = true)) {
                    SkipIntroRepository.getMovieSkipIntervals(
                        playback.parentMetaId, playback.videoId, requireSkipIntroEnabled = false,
                    )
                } else {
                    val imdbId = playback.videoId.substringBefore(':').takeIf { it.startsWith("tt") }
                        ?: playback.parentMetaId.takeIf { it.startsWith("tt") }
                    val season = playback.seasonNumber
                    val episode = playback.episodeNumber
                    if (imdbId == null || season == null || episode == null) {
                        emptyList()
                    } else {
                        SkipIntroRepository.getSkipIntervals(imdbId, season, episode, requireSkipIntroEnabled = false)
                    }
                }
                intervals
                    .filter { it.provider == "introdb" && it.type.lowercase() in endingTypes }
                    .minOfOrNull { it.startTime } ?: 0.0
            }.getOrNull()
        } ?: return null // timed out or failed: try again next time
        synchronized(lock) {
            if (starts.size > 400) starts.clear()
            starts[key(playback)] = start
        }
        return start.takeIf { it > 0.0 }
    }

    /**
     * Whether [positionSec] reached the credits at [creditsStart]; null when there is no usable
     * time (none, or outside the second half of the file: another cut of the title).
     */
    fun reached(positionSec: Double, durationMs: Long?, creditsStart: Double?): Boolean? {
        val start = creditsStart?.takeIf { it.isFinite() && it > 0.0 } ?: return null
        val durationSec = durationMs?.takeIf { it > 0L }?.div(1000.0)
        if (durationSec != null && (start < durationSec * 0.5 || start >= durationSec)) return null
        return positionSec >= start - LEAD_SECONDS
    }

    /** The position to record: the full length when the credits were reached, else as sent. */
    fun judged(playback: WatchProgressPlaybackSession, positionSec: Double, durationMs: Long?): Double {
        val durationSec = durationMs?.takeIf { it > 0L }?.div(1000.0) ?: return positionSec
        return if (reached(positionSec, durationMs, cached(playback)) == true) {
            maxOf(positionSec, durationSec)
        } else {
            positionSec
        }
    }
}
