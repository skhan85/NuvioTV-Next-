package com.nuvio.app.khanflix.credits

import com.nuvio.app.features.watchprogress.WatchProgressPlaybackSession
import kotlinx.atomicfu.locks.SynchronizedObject
import kotlinx.atomicfu.locks.synchronized

/**
 * KhanFliX: the last title Infuse handed back, and whether it was watched to the end, for the
 * Up Next offer after Infuse (`KhanFliXInfuseUpNext` in the tvOS app). Noted while the returned
 * position is recorded; the app takes it once, right after the callback is consumed.
 */
object KhanFliXInfuseReturn {
    class Returned(val playback: WatchProgressPlaybackSession, val finished: Boolean)

    private val lock = SynchronizedObject()
    private var last: Returned? = null

    /**
     * Finished when IntroDB's end credits were reached; without a usable credits time, when 85%
     * was played or under 5 minutes were left (the end credits of most episodes).
     */
    fun note(playback: WatchProgressPlaybackSession, positionSec: Double, durationMs: Long?) {
        val finished = KhanFliXCredits.reached(positionSec, durationMs, KhanFliXCredits.cached(playback))
            ?: durationMs?.takeIf { it > 0L }?.div(1000.0)?.let { duration ->
                positionSec >= duration * 0.85 || duration - positionSec <= 300.0
            }
            ?: false
        synchronized(lock) { last = Returned(playback, finished) }
    }

    /** The last hand-back, once; null when there is none or it was already taken. */
    fun take(): Returned? = synchronized(lock) { last.also { last = null } }
}
