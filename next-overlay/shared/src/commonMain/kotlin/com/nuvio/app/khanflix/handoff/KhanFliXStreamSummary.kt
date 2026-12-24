package com.nuvio.app.khanflix.handoff

import com.nuvio.app.features.streams.StreamFactsParser
import com.nuvio.app.features.streams.StreamItem

// KhanFliX NeXt: the one-line description of the stream being handed to Infuse (after Nuvio Arc's
// stream size on the auto-picked stream): "4K · DV · BluRay REMUX · TrueHD Atmos 7.1 · 14.2 GB". Shown for a moment by
// KhanFliXHandoffCard (Swift) before the app switches to the player.
object KhanFliXStreamSummary {
    fun text(stream: StreamItem): String? {
        val facts = runCatching { StreamFactsParser.parse(stream) }.getOrNull() ?: return null
        val size = facts.sizeBytes ?: stream.behaviorHints.videoSize
        val parts = listOfNotNull(
            facts.resolution?.let(::resolutionLabel),
            facts.hdr?.takeIf(String::isNotBlank),
            facts.sourceType?.takeIf(String::isNotBlank),
            facts.audio?.takeIf(String::isNotBlank),
            size?.takeIf { it > 0L }?.let(::sizeLabel),
        )
        return parts.takeIf { it.isNotEmpty() }?.joinToString(" \u00B7 ")
    }

    internal fun resolutionLabel(height: Int): String = when {
        height >= 2000 -> "4K"
        height >= 1400 -> "1440p"
        else -> "${height}p"
    }

    internal fun sizeLabel(bytes: Long): String {
        val gib = bytes / (1024.0 * 1024.0 * 1024.0)
        return if (gib >= 1.0) {
            "${(kotlin.math.round(gib * 10.0) / 10.0)} GB"
        } else {
            "${kotlin.math.round(bytes / (1024.0 * 1024.0)).toLong()} MB"
        }
    }
}
