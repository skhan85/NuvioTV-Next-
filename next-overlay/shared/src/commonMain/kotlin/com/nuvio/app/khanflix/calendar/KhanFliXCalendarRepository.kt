package com.nuvio.app.khanflix.calendar

import co.touchlab.kermit.Logger
import com.nuvio.app.core.coroutines.uncaughtCoroutineLogger
import com.nuvio.app.features.addons.AddonRepository
import com.nuvio.app.features.details.MetaDetailsRepository
import com.nuvio.app.features.library.LibraryRepository
import com.nuvio.app.features.upcoming.collectUpcomingShowRefs
import com.nuvio.app.features.watchprogress.CurrentDateProvider
import com.nuvio.app.features.watchprogress.WatchProgressClock
import com.nuvio.app.features.watchprogress.WatchProgressRepository
import kotlinx.atomicfu.locks.SynchronizedObject
import kotlinx.atomicfu.locks.synchronized
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withTimeoutOrNull
import kotlin.concurrent.Volatile

// KhanFliX NeXt: release calendar. Same show set as the Home "Upcoming" row (watch progress plus
// Library), but every episode in a window from a week back to a month ahead instead of only the
// next one. Runs on demand (the calendar screen and the Home entry card ask for it), never on a
// timer, and keeps an in-memory 6-hour cache per show so reopening the screen is free.
//
// Nothing is persisted. The show set is re-read from the current profile on every pass, so a
// profile switch never shows the previous profile's shows; a cached show only answers while it
// is still in that set.
object KhanFliXCalendarRepository {
    private const val FETCH_CONCURRENCY = 4
    private const val MANIFEST_WAIT_TIMEOUT_MS = 10_000L
    private const val SHOW_SET_SETTLE_MS = 1_500L
    private const val CACHE_TTL_MS = 6L * 60L * 60L * 1_000L

    private val log = Logger.withTag("KhanFliXCalendar")
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default + uncaughtCoroutineLogger("KhanFliXCalendar"))
    private val passMutex = Mutex()
    private val cacheLock = SynchronizedObject()

    private val _uiState = MutableStateFlow(KhanFliXCalendarUiState())
    val uiState: StateFlow<KhanFliXCalendarUiState> = _uiState.asStateFlow()

    private class CachedMeta(
        val items: List<KhanFliXCalendarItem>,
        val fetchedAtEpochMs: Long,
        val computedForIsoDate: String,
    )

    private val cache = HashMap<String, CachedMeta>()

    @Volatile
    private var passJob: Job? = null
    /** True while [passJob] is still in its start delay (the Home card's deferred ask). */
    @Volatile
    private var passIsDelayed = false

    /**
     * Fills the calendar. Cheap when nothing changed: cached shows answer without a network call
     * until their entry is six hours old or the local day rolls over. [delayMs] lets the Home
     * entry card wait until Home has settled before it asks for anything.
     */
    fun load(force: Boolean = false, delayMs: Long = 0L) {
        // A pass already running answers this ask too, unless it is only the Home card's
        // deferred one and the screen wants data now.
        if (passJob?.isActive == true && !force && !(passIsDelayed && delayMs == 0L)) return
        passJob?.cancel()
        passIsDelayed = delayMs > 0
        passJob = scope.launch {
            if (delayMs > 0) delay(delayMs)
            passIsDelayed = false
            runPass(force)
        }
    }

    /** Drops everything (account wipe or sign-out). */
    fun clear() {
        passJob?.cancel()
        passJob = null
        synchronized(cacheLock) { cache.clear() }
        _uiState.value = KhanFliXCalendarUiState()
    }

    private suspend fun runPass(force: Boolean) = passMutex.withLock {
        LibraryRepository.ensureLoaded()
        WatchProgressRepository.ensureLoaded()
        // Both sources load asynchronously; give them a moment so a cold start does not publish
        // an empty calendar.
        delay(SHOW_SET_SETTLE_MS)

        val refs = collectUpcomingShowRefs(
            WatchProgressRepository.followedShows.value,
            LibraryRepository.uiState.value.items,
        )
        val today = CurrentDateProvider.todayIsoDate()
        if (refs.isEmpty()) {
            _uiState.value = KhanFliXCalendarUiState(hasLoaded = true)
            return@withLock
        }
        _uiState.value = _uiState.value.copy(isLoading = true)

        AddonRepository.initialize()
        val manifestsReady = withTimeoutOrNull(MANIFEST_WAIT_TIMEOUT_MS) {
            AddonRepository.awaitManifestsLoaded()
        } != null

        val semaphore = Semaphore(FETCH_CONCURRENCY)
        val items = coroutineScope {
            refs.map { ref ->
                async {
                    semaphore.withPermit {
                        resolve(ref.type, ref.id, ref.key, today, force, cacheResult = manifestsReady)
                    }
                }
            }.awaitAll()
        }.flatten()

        _uiState.value = buildCalendarState(items)
    }

    private suspend fun resolve(
        type: String,
        id: String,
        key: String,
        today: String,
        force: Boolean,
        cacheResult: Boolean,
    ): List<KhanFliXCalendarItem> {
        val now = WatchProgressClock.nowEpochMs()
        val cached = synchronized(cacheLock) { cache[key] }
        if (!force && cached != null && cached.computedForIsoDate == today &&
            now - cached.fetchedAtEpochMs < CACHE_TTL_MS
        ) {
            return cached.items
        }

        val meta = try {
            MetaDetailsRepository.fetch(type = type, id = id, cacheResult = false)
        } catch (error: CancellationException) {
            throw error
        } catch (error: Throwable) {
            log.w { "Calendar could not load $key: ${error.message}" }
            null
        }
        // Keep the last good answer for this day rather than dropping the show on a blip.
        if (meta == null) {
            return cached?.items?.takeIf { cached.computedForIsoDate == today }.orEmpty()
        }

        val items = calendarItemsForShow(meta, today)
        if (cacheResult) {
            synchronized(cacheLock) {
                cache[key] = CachedMeta(items, now, today)
            }
        }
        return items
    }
}
