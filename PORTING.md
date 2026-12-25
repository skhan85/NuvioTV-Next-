# Porting the KhanFliX (Apple TV) tweaks to KhanFliX NeXt

KhanFliX for Apple TV is bobsupra/NuvioTVOS plus `bob-patches` in skhan85/NuvioTV. NeXt is a
different app (youngchris29-art/NuvioMobile, shared Kotlin plus SwiftUI), so no KhanFliX patch
applies here: each tweak is written again against NeXt's code, as a `next-patches/source-*.patch`
grouped by the files it edits. This page tracks where each tweak stands.

## Already in NeXt (nothing to port)

| KhanFliX tweak | Where it is in NeXt |
|---|---|
| Infuse hand-off | Settings › Watch › Player › Default Player (shown when Infuse is installed) |
| "Are you still watching?" | Built in (Still watching? after several episodes in a row) |
| Dialogue Boost | Player audio panel (Dialogue) |
| Trailer on the Home billboard | Home hero trailers (built in) |
| Audio in the profile's language | Settings › Audio language and Fallback Audio Language |
| Nuvio Sync | Settings › Watch › Sources (first section, `source-nuvio-sync-settings.patch`) |

## Ported

| KhanFliX tweak | NeXt patch |
|---|---|
| "Who's watching" polish: greeting, focus hint (PIN, last used, primary), bigger avatars, tiles rise in | `source-profile-picker-unfreeze.patch` |
| Avenir Next typeface (the starting choice; Settings › Appearance › Typeface) | `source-avenir-next-font.patch` |
| Profile name in the top bar (the Profile tab shows the profile's name and switches profiles) | `source-profile-tab-name.patch` |
| Hide titles that aren't out yet (Settings › Home Screen › Hide Unreleased Titles; cinema-only films still to come) | `source-hide-unreleased-switch.patch` |
| Kids: `KIDS` tag on the picker + kids filters on Search and More Like This | `source-z-khanflix-kids.patch` |
| Infuse hand-back judged against IntroDB's end credits (reaching them marks the title watched) | `source-khanflix-credits.patch` + `next-overlay/.../khanflix/credits/` |
| Continue Watching line adds when the title would finish ("45m left · ends 10:42") | `source-khanflix-cw-endtime.patch` + `next-overlay/iosApp/NuvioTV/KhanFliX/Home/` |
| Up Next after Infuse: an episode watched to the end (IntroDB credits, else 85% / last 5 min) offers the next aired one with a 10 s countdown, its sources searched during it (Play Now / Dismiss; off switch `khanflix_infuse_up_next`) | `source-z-khanflix-upnext.patch` + `next-overlay/.../KhanFliXInfuseUpNext.swift`, `KhanFliXInfuseReturn.kt` |
| Top 10 rows at the head of Home: today's TMDB trending films and shows, or on a Kids profile the most popular G/PG family films and kids' shows (Settings › Home Screen › Top 10 Rows) | `source-z-khanflix-top10.patch` + `next-overlay/.../KhanFliXHomeExtras.swift`, `KhanFliXTopRows.kt` |
| Kids rating limit: a Kids profile's Home rows keep only titles rated G, PG, TV-Y, TV-Y7, TV-G or TV-PG in the US (or unrated); each rating is looked up on TMDB once and kept | same |
| Card tags: TOP 10 and COMING SOON | same |
| Continue Watching tidies itself: shows untouched for 60 days and films stopped in the first 5 minutes (a day on) leave the row; new episodes always stay (Settings › Home Screen › Tidy Continue Watching) | `source-z-khanflix-tweaks.patch` + `next-overlay/.../KhanFliXContinueWatching.kt` |
| Up Next cards for a newly aired episode say "New Episode" (or "New Season") and move to the front, newest drop first | same |
| New Episodes row first on Home (after Nuvio One): followed shows with an episode out this week, newest first, plus a NEW EPISODE poster tag (Settings › Home Screen › New Episodes Row) | `source-z-khanflix-tweaks.patch` + `KhanFliXHomeExtras.swift`, `KhanFliXTopRows.kt` |
| What's about to play, shown for a moment before the hand-off to Infuse (after Nuvio Arc): "Opening in Infuse · 4K · DV · BluRay REMUX · TrueHD Atmos 7.1 · 14.2 GB" (switch `khanflix_handoff_card`) | same + `KhanFliXHandoffCard.swift`, `KhanFliXStreamSummary.kt` |
| Speed Report (Settings › Home Screen): launch and profile → Home rows, opening a title, sources listed, Play → Infuse, search results; last 12 of each on this Apple TV. Shared debug logs are off in release builds (warnings and errors stay) | `source-z-khanflix-tweaks.patch` + `KhanFliXSpeed.swift`, `KhanFliXPerf.kt` |
| Kids rating limit on Search, More Like This and after-play suggestions: titles with a known US rating above G/PG/TV-PG are held back; ones not looked up yet show and are looked up | `next-overlay/.../NextKidsProfile.swift`, `KhanFliXHomeExtras.swift`, `source-z-khanflix-tweaks.patch` (More Like This) |
| Source languages: AIOStreams' small-caps language line (📣 ᴇɴ • ʜɪ) read, multi/dual audio shown as "Multiple languages"; with an audio language picked in Settings › Playback, sources in it come first in each add-on's list | `KhanFliXStreamLanguages.kt` + `source-z-khanflix-tweaks.patch` |
| Coming Soon row after the Top 10 rows: films streaming in the next 60 days and series premiering (English and Hindi), soonest first, with COMING SOON tags; Add to Library on a title's page is the reminder (Settings › Home Screen › Coming Soon Row) | `KhanFliXTopRows.kt`, `KhanFliXHomeExtras.swift`, `source-z-khanflix-tweaks.patch` |
| Language tags (HINDI, KOREAN…) on non-English titles from the Top 10 and Coming Soon rows | `KhanFliXTopRows.kt`, `KhanFliXHomeExtras.swift` |
| Rate button on the details page (Rate → Liked → Not for Me): the newest liked title gets a "Because you liked …" row (TMDB recommendations); Not for Me titles leave the KhanFliX rows | `KhanFliXFeedback.swift`, `KhanFliXHomeExtras.swift`, `KhanFliXTopRows.kt`, `source-z-khanflix-tweaks.patch` |
| Top 10 badge on the details page: "TOP 10 · #3 in Movies Today" (or Kids Movies / Shows) for a title in today's Top 10 rows | `KhanFliXTopRows.kt`, `source-z-khanflix-tweaks.patch` |
| KhanFliX icon, told apart by a gold background and a NEXT tag | `branding/` |
| KhanFliX Style, the iPhone app's look (on by default, Settings › Home Screen › KhanFliX Style): midnight indigo #0B0B1B with gold buttons and focus, violet TOP 10 / NEW EPISODE / COMING SOON tags, collection folders drawn as their first title's picture with the folder's name on it and a thin gold edge, violet progress bars and Upcoming date pills, the TOP / 10 box in a poster's corner, big outlined rank numbers on the Top 10 rows, and the iPhone's Continue Watching card (play button, S3:E24, NEW EPISODE tag, violet progress line, indigo strip with ⓘ and ⋮) under "Continue Watching for <profile>" | `KhanFliXStyle.swift`, `KhanFliXFolderStyle.kt`, `source-z-khanflix-tweaks.patch` (Theme.swift, PosterCard.swift, HomeView.swift, BrowseComponents.swift, CollectionsUI.swift, FolderCoverResolver.kt) |

## Still to port, in order

1. Home rows: language tags on add-on catalog titles too (their catalogs don't carry the language).
2. Play Something.
3. Netflix Style (the iPhone's other look) and studio logos.
4. Sources: an episode's links fetched again after 30 minutes; faster search.
5. Release calendar insights, the "What's new" note, the dark launch background.

## Not ported

Fixes for code NeXt doesn't have: KhanFliX's MPV read-ahead and prefetch fixes, its playback
diagnostics export, and its Nuvio Sync and Trakt service fixes. NeXt has its own players and sync.
