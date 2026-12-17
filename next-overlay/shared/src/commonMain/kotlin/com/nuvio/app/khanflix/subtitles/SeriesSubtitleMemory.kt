package com.nuvio.app.khanflix.subtitles

/**
 * Remembers the viewer's last chosen subtitle language, track label/index, and timing offset
 * per series so subsequent episodes inherit the same setup.
 */
data class SeriesSubtitlePreference(
    val seriesId: String,
    val language: String,
    val trackIndex: Int? = null,
    val trackLabel: String? = null,
    val offsetMs: Long = 0L,
)

object SeriesSubtitleMemory {
    private val store = mutableMapOf<String, SeriesSubtitlePreference>()

    fun save(pref: SeriesSubtitlePreference) {
        if (pref.seriesId.isBlank()) return
        store[pref.seriesId] = pref
    }

    fun get(seriesId: String): SeriesSubtitlePreference? = store[seriesId]

    fun clear(seriesId: String) {
        store.remove(seriesId)
    }
}
