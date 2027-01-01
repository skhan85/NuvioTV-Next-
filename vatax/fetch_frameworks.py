#!/usr/bin/env python3
"""Download the libmpv xcframeworks vatax's Scripts/fetch-mpv.sh lists, at the right versions.

    python3 vatax/fetch_frameworks.py <vatax source dir>

fetch-mpv.sh asks every mpvkit repo for release "1.0.0", but only MPVKit itself has that tag;
its dependencies (gnutls-build, libass-build, ...) are tagged by their own versions. MPVKit's
Package.swift at that tag names the exact URL of each one, so this reads the URLs from there,
downloads the frameworks into Vendor/, and then runs fetch-mpv.sh, which finds them present and
only trims them to tvOS slices.
"""
import re
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

src = Path(sys.argv[1]).resolve()
script = (src / "Scripts" / "fetch-mpv.sh").read_text()
version = re.search(r'^VERSION="([^"]+)"', script, re.M).group(1)
names = re.findall(r'"mpvkit/[\w.-]+:(\w+)"', script)


def get(url: str) -> bytes:
    for attempt in range(4):
        try:
            with urllib.request.urlopen(url, timeout=120) as r:
                return r.read()
        except Exception as e:  # noqa: BLE001
            if attempt == 3:
                raise SystemExit(f"download failed: {url}: {e}")
            time.sleep(3)


manifest = get(f"https://raw.githubusercontent.com/mpvkit/MPVKit/{version}/Package.swift").decode()
vendor = src / "Vendor"
vendor.mkdir(exist_ok=True)
missing = []
for name in names:
    if (vendor / f"{name}.xcframework").is_dir():
        continue
    m = re.search(rf'url:\s*"(https://[^"]+/{re.escape(name)}\.xcframework\.zip)"', manifest)
    if not m:
        missing.append(name)
        continue
    print(f"  ↓ {name}  ({m.group(1).split('/download/')[1]})", flush=True)
    archive = vendor / f"{name}.download.zip"
    archive.write_bytes(get(m.group(1)))
    subprocess.run(["unzip", "-q", "-o", str(archive), "-d", str(vendor)], check=True)  # keeps symlinks
    archive.unlink()
if missing:
    raise SystemExit(f"MPVKit {version} Package.swift has no URL for: {', '.join(missing)}")
subprocess.run(["bash", str(src / "Scripts" / "fetch-mpv.sh")], check=True)
