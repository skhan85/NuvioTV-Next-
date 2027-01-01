# KhanFliX NeXt on vatax3/NuvioTVOS

Built by `.github/workflows/vatax-release.yml` from vatax's newest release tag:

1. `patches/*.patch` are applied in name order (`git apply`), each owning one feature area.
2. `overlay/` is copied in (new files only; `cp -n`). Fork code lives in `overlay/Sources/KhanFliX/`.
3. `vatax-release.yml` writes `Sources/KhanFliX/ForkSecrets.swift` (the TMDB key) at build time; it is never committed.
4. `brand.py` sets the name, bundle ID (`com.khanflix.NuvioTV.next`) and icon.
5. `fetch_frameworks.py` downloads libmpv at the versions MPVKit names.

| Patch | Feature |
| --- | --- |
| 01-khanflix-style | KhanFliX Style: navy and gold palette (local setting, on by default), KhanFliX folder tiles, the switch in Settings > Appearance; vatax's update banner off by default (it points at vatax's releases) |
| 02-home-rows | Home: New Episodes, Top 10 Movies/Shows (home releases only), Coming Soon, Because you watched; Kids keep to G/PG and TV-Y..TV-PG, and catalog rows drop horror/thriller/crime/adult titles on Kids (`overlay/Sources/KhanFliX/KhanFliXHomeRows.swift`) |
| 03-card-tags | TOP 10, NEW EPISODE and COMING SOON tags on poster cards (KhanFliX Style on); Top 10 rows skip their own tag; Continue Watching "38 min left · ends 10:42" |
| 04-infuse-upnext | Player set to Infuse: Infuse calls back (`nuvio://khanflix-upnext`) when an episode ends and the next one is offered (Play / Not now); Back while a link is still resolving cancels the hand-off |

Comments on fork changes start with `Fork:`.
