package com.nuvio.app.khanflix.streams

import com.nuvio.app.features.player.PlayerSettingsRepository
import com.nuvio.app.features.streams.StreamItem

// KhanFliX NeXt: language extras on the source list, after the main KhanFliX TV app.
// 1. AIOStreams lists a source's audio languages as small-caps codes after a marker
//    ("📣 ᴇɴ • ʜɪ • ᴋᴏ"), which the shared parser never reads; [extraCodes] turns them into codes.
//    "Multi Audio", "Dual Audio" or a bare "MULTi" adds "mul", shown as "Multiple languages".
// 2. With an audio language picked in Settings › Playback (not Device, Default or Original),
//    sources that list it move to the top of each add-on's list, so Infuse (which can't be told
//    which audio track to pick) gets the right file first. [boosted]
object KhanFliXStreamLanguages {
    private val smallCaps = mapOf(
        'ᴀ' to 'a', 'ʙ' to 'b', 'ᴄ' to 'c', 'ᴅ' to 'd', 'ᴇ' to 'e', 'ꜰ' to 'f', 'ɢ' to 'g', 'ʜ' to 'h',
        'ɪ' to 'i', 'ᴊ' to 'j', 'ᴋ' to 'k', 'ʟ' to 'l', 'ᴍ' to 'm', 'ɴ' to 'n', 'ᴏ' to 'o', 'ᴘ' to 'p',
        'ǫ' to 'q', 'ʀ' to 'r', 'ꜱ' to 's', 'ᴛ' to 't', 'ᴜ' to 'u', 'ᴠ' to 'v', 'ᴡ' to 'w', 'ʏ' to 'y', 'ᴢ' to 'z',
    )
    private val markers = listOf("📣", "🗣")
    private val knownCodes = setOf(
        "en", "hi", "ta", "te", "ml", "kn", "pa", "bn", "mr", "ur", "es", "fr", "de", "it", "pt",
        "ru", "ar", "tr", "ja", "ko", "zh",
    )
    private val threeLetter = mapOf(
        "eng" to "en", "hin" to "hi", "tam" to "ta", "tel" to "te", "mal" to "ml", "kan" to "kn",
        "pan" to "pa", "ben" to "bn", "mar" to "mr", "urd" to "ur", "spa" to "es", "fre" to "fr",
        "fra" to "fr", "ger" to "de", "deu" to "de", "ita" to "it", "por" to "pt", "rus" to "ru",
        "ara" to "ar", "tur" to "tr", "jpn" to "ja", "kor" to "ko", "chi" to "zh", "zho" to "zh",
    )
    private val multi = Regex(
        """\b(multi|dual)[ ._-]?(audio|lang|language)s?\b|\bmulti\b(?![ ._-]?subs?\b)""",
        RegexOption.IGNORE_CASE,
    )

    /** Words (and flags) for each language, for the audio-language-first order. */
    private val words = mapOf(
        "hi" to """\bhindi\b|\bhin\b|🇮🇳""", "ta" to """\btamil\b""", "te" to """\btelugu\b""",
        "ml" to """\bmalayalam\b""", "kn" to """\bkannada\b""", "pa" to """\bpunjabi\b""",
        "bn" to """\bbengali\b""", "mr" to """\bmarathi\b""", "ur" to """\burdu\b""",
        "es" to """\bspanish\b|\blatino\b|\bcastellano\b|🇪🇸|🇲🇽""", "fr" to """\bfrench\b|\btruefrench\b|\bvff\b|🇫🇷""",
        "de" to """\bgerman\b|🇩🇪""", "it" to """\bitalian\b|🇮🇹""", "pt" to """\bportuguese\b|🇵🇹|🇧🇷""",
        "ru" to """\brussian\b|🇷🇺""", "ar" to """\barabic\b|🇸🇦""", "tr" to """\bturkish\b|🇹🇷""",
        "ja" to """\bjapanese\b|🇯🇵""", "ko" to """\bkorean\b|🇰🇷""", "zh" to """\bchinese\b|\bmandarin\b|\bcantonese\b|🇨🇳""",
    ).mapValues { Regex(it.value, RegexOption.IGNORE_CASE) }

    private fun text(stream: StreamItem): String =
        listOfNotNull(stream.name, stream.title, stream.description, stream.behaviorHints.filename).joinToString("\n")

    /** Codes from AIOStreams' small-caps language line, plus "mul" for a multi-audio source. */
    fun extraCodes(stream: StreamItem): List<String> = extraCodes(text(stream))

    internal fun extraCodes(text: String): List<String> {
        val codes = mutableListOf<String>()
        for (line in text.lines()) {
            val at = markers.mapNotNull { m -> line.indexOf(m).takeIf { it >= 0 } }.minOrNull() ?: continue
            val plain = line.substring(at).map { smallCaps[it] ?: it }.joinToString("").lowercase()
            for (token in plain.split(Regex("[^a-z-]+"))) {
                val code = token.substringBefore('-')
                val normalized = threeLetter[code] ?: code.takeIf { it in knownCodes } ?: continue
                if (normalized !in codes) codes += normalized
            }
        }
        if (multi.containsMatchIn(text) && "mul" !in codes) codes += "mul"
        return codes
    }

    /** The picked audio language as a two-letter code, or null for Device / Default / Original / English. */
    private fun boostCode(): String? {
        val raw = PlayerSettingsRepository.uiState.value.preferredAudioLanguage.trim().lowercase()
        val code = threeLetter[raw] ?: raw.substringBefore('-')
        return code.takeIf { it in words }
    }

    /** Sources that list the picked audio language first, keeping everything else in its order. */
    fun boosted(streams: List<StreamItem>): List<StreamItem> {
        if (streams.size < 2) return streams
        val code = boostCode() ?: return streams
        val regex = words.getValue(code)
        val (first, rest) = streams.partition { stream ->
            val t = text(stream)
            regex.containsMatchIn(t) || code in extraCodes(t)
        }
        return if (first.isEmpty()) streams else first + rest
    }
}
