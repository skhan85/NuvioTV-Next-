# KhanFliX NeXt on vatax3/NuvioTVOS

Built by `.github/workflows/vatax-release.yml` from vatax's newest release tag:

1. `patches/*.patch` are applied in name order (`git apply`), each owning one feature area.
2. `overlay/` is copied in (new files only; `cp -n`). Fork code lives in `overlay/Sources/KhanFliX/`.
3. `brand.py` sets the name, bundle ID (`com.khanflix.NuvioTV.next`) and icon.
4. `fetch_frameworks.py` downloads libmpv at the versions MPVKit names.

| Patch | Feature |
| --- | --- |
| 01-khanflix-style | KhanFliX Style: navy and gold palette (local setting, on by default), KhanFliX folder tiles, the switch in Settings > Appearance |

Comments on fork changes start with `Fork:`.
