# KhanFliX NeXt on vatax3/NuvioTVOS

Built by `.github/workflows/vatax-release.yml` from vatax's newest release tag:

1. `patches/*.patch` are applied in name order (`git apply`), each owning one feature area.
2. `overlay/` is copied in (new files only; `cp -n`). Fork code lives in `overlay/Sources/KhanFliX/`.
3. `vatax-release.yml` writes `Sources/KhanFliX/ForkSecrets.swift` (the TMDB key) at build time; it is never committed.
4. `brand.py` sets the name, bundle ID (`com.khanflix.NuvioTV.next`) and icon.
5. `fetch_frameworks.py` downloads libmpv at the versions MPVKit names.

| Patch | Feature |
| --- | --- |
| 01-khanflix-style | KhanFliX Style: navy and gold palette (local setting, on by default), KhanFliX folder tiles, the switch in Settings > Appearance |
| 02-home-rows | Home: New Episodes, Top 10 Movies/Shows (home releases only), Coming Soon, Because you watched; Kids keep to G/PG and TV-Y..TV-PG (`overlay/Sources/KhanFliX/KhanFliXHomeRows.swift`) |
| 03-card-tags | TOP 10, NEW EPISODE and COMING SOON tags on poster cards (KhanFliX Style on); Top 10 rows skip their own tag |

Comments on fork changes start with `Fork:`.
