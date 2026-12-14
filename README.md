# KhanFliX NeXt (`NuvioTV-Next`)

Experimental tvOS fork based on [`youngchris29-art/NuvioMobile`](https://github.com/youngchris29-art/NuvioMobile) (`tvos-shared-extraction`) and [`youngchris29-art/NuvioTV`](https://github.com/youngchris29-art/NuvioTV), sharing the `SharedCore` Kotlin Multiplatform architecture with `NuvioMobile`.

## Staging Plan
1. **Stage 1 (current):** Clean upstream build as **KhanFliX NeXt** (`com.khanflix.NuvioTV.next`) so it installs side-by-side with the `bobsupra/NuvioTVOS`-based **KhanFliX** app without overwriting it or colliding on Infuse `x-success` callbacks.
2. **Stage 2:** Port `SharedCore` Kotlin patches from `NuvioMobile/patches/` (`07-tmdb-lookups`, `08-tracking-and-watched-fixes`, `02` data layer, source sorting/tagging).
3. **Stage 3:** Port SwiftUI / Infuse / Kuiper subtitle sync patches to `iosApp/NuvioTV/`.

## Building
The release workflow (`.github/workflows/next-release.yml`) is **`workflow_dispatch` only** to protect macOS runner minutes while prototyping.

## KhanFliX code
- `next-patches/source-*.patch` change existing upstream files, applied in name order with `git apply`. Keep them small.
- `next-overlay/` holds KhanFliX's own new files, laid out like the source tree. The build copies them in before the patches run and stops if one would replace an upstream file. New Swift under `iosApp/NuvioTV/` compiles without project edits (the app folder is a synchronized group).
- Release calendar: `next-overlay/.../khanflix/calendar/` (Kotlin) and `next-overlay/iosApp/NuvioTV/KhanFliX/Calendar/` (SwiftUI), hooked onto the end of Home's Upcoming row by `source-khanflix-calendar-entry.patch`.
