#!/usr/bin/env python3
"""KhanFliX NeXt on vatax3/NuvioTVOS: rename the app and install the NeXt icon.

    python3 vatax/brand.py <vatax source dir>

Run after vatax/patches/*.patch are applied and before `xcodegen generate`.
- Display name "KhanFliX NeXt"; bundle ID com.khanflix.NuvioTV.next, the same as the old NeXt
  build, so it installs over it (same atvloadly slot, not a fourth app).
- The NeXt icon and Top Shelf art from branding/assets (the gold K with the NEXT tag).
The Nuvio server, storage keys and URL scheme stay as vatax has them.
"""
import shutil
import sys
from pathlib import Path

NAME = "KhanFliX NeXt"
BUNDLE = "com.khanflix.NuvioTV.next"
FORK = Path(__file__).resolve().parent.parent
ART = FORK / "branding" / "assets"


def replace_once(text: str, old: str, new: str, what: str) -> str:
    n = text.count(old)
    if n < 1:
        sys.exit(f"brand.py: {what}: '{old}' not found in project.yml (vatax changed it?)")
    return text.replace(old, new)


def main() -> None:
    src = Path(sys.argv[1]).resolve()
    project = src / "project.yml"
    text = project.read_text()
    text = replace_once(text, "INFOPLIST_KEY_CFBundleDisplayName: Nuvio\n",
                        f'INFOPLIST_KEY_CFBundleDisplayName: "{NAME}"\n', "display name setting")
    text = replace_once(text, "        CFBundleDisplayName: Nuvio\n",
                        f'        CFBundleDisplayName: "{NAME}"\n', "Info.plist display name")
    # Longest first, so com.nuvio.tvos.topshelf becomes com.khanflix.NuvioTV.next.topshelf.
    for suffix in (".topshelf", ".uitests", ".tests", ""):
        text = text.replace(f"PRODUCT_BUNDLE_IDENTIFIER: com.nuvio.tvos{suffix}\n",
                            f"PRODUCT_BUNDLE_IDENTIFIER: {BUNDLE}{suffix}\n")
    if "PRODUCT_BUNDLE_IDENTIFIER: com.nuvio.tvos" in text:
        sys.exit("brand.py: a com.nuvio.tvos bundle ID was left over")
    project.write_text(text)
    print(f"project.yml: name '{NAME}', bundle {BUNDLE}")

    brand = src / "Assets.xcassets" / "App Icon & Top Shelf Image.brandassets"
    copies = []
    for layer in ("back", "middle", "front"):
        cap = layer.capitalize()
        icon = brand / "App Icon.imagestack" / f"{cap}.imagestacklayer" / "Content.imageset"
        store = brand / "App Icon - App Store.imagestack" / f"{cap}.imagestacklayer" / "Content.imageset"
        copies += [(ART / f"icon-{layer}.png", icon / f"{layer}.png"),
                   (ART / f"icon@2x-{layer}.png", icon / f"{layer}@2x.png"),
                   (ART / f"store-{layer}.png", store / f"{layer}.png")]
    copies += [(ART / "next-topshelf.png", brand / "Top Shelf Image.imageset" / "Top_Shelf_Image.png"),
               (ART / "next-topshelfwide.png", brand / "Top Shelf Image Wide.imageset" / "Top_Shelf_Image_Wide.png")]
    for art, dest in copies:
        if not dest.exists():
            sys.exit(f"brand.py: vatax has no {dest.relative_to(src)} (icon layout changed?)")
        shutil.copyfile(art, dest)
    print(f"icon: {len(copies)} images replaced with the NeXt art")


if __name__ == "__main__":
    main()
