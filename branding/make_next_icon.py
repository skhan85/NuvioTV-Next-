"""Makes the KhanFliX NeXt icon and Top Shelf images from the KhanFliX Apple TV artwork.

NeXt keeps the KhanFliX K, so it is plainly the same family, and differs in two ways that are easy
to see on the Home screen: the background is gold in place of KhanFliX's blue and
purple (the same light-to-dark sweep, recoloured), and a white "NEXT" tag sits under the K (its
own layer, so it moves with the parallax). Inputs are the KhanFliX files in branding/khanflix-source (copied from
skhan85/NuvioTV branding/assets); outputs go to branding/assets. Run: python3 branding/make_next_icon.py
"""
import colorsys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).resolve().parent
SRC = HERE / "khanflix-source"
OUT = HERE / "assets"
FONT = Path("/usr/share/fonts/opentype/inter/Inter-ExtraBold.otf")
HUE = 0.115  # gold (was emerald green until Dec 2026)
SATURATION = 0.85
LIGHT_LIFT = 1.9  # KhanFliX's background is very dark; gold needs it much lighter to shine
TAG_TEXT = (92, 60, 8, 255)  # deep gold-brown, to match


def shift_hue(im: Image.Image) -> Image.Image:
    """Recolours the background: keeps its lightness (the sweep), sets one hue and saturation."""
    rgb = im.convert("RGB")
    px = rgb.load()
    w, h = rgb.size
    for y in range(h):
        for x in range(w):
            r, g, b = (c / 255 for c in px[x, y])
            _, ll, _ = colorsys.rgb_to_hls(r, g, b)
            r, g, b = colorsys.hls_to_rgb(HUE, min(1.0, ll * LIGHT_LIFT), SATURATION)
            px[x, y] = (round(r * 255), round(g * 255), round(b * 255))
    return rgb.convert("RGBA")


def tag_layer(size: tuple[int, int]) -> Image.Image:
    """A transparent layer with a white NEXT pill under the K (bottom centre)."""
    w, h = size
    layer = Image.new("RGBA", size, (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    font = ImageFont.truetype(str(FONT), max(10, round(h * 0.075)))
    text = "NEXT"
    l, t, r, b = draw.textbbox((0, 0), text, font=font)
    tw, th = r - l, b - t
    pad_x, pad_y = round(th * 0.7), round(th * 0.45)
    pw, ph = tw + 2 * pad_x, th + 2 * pad_y
    cx, cy = w // 2, round(h * 0.86)
    box = (cx - pw // 2, cy - ph // 2, cx + pw // 2, cy + ph // 2)
    draw.rounded_rectangle(box, radius=ph // 2, fill=(255, 255, 255, 240))
    draw.text((cx - tw // 2 - l, cy - th // 2 - t), text, font=font, fill=TAG_TEXT)
    return layer


def save(im: Image.Image, name: str) -> None:
    im.save(OUT / name)
    print("wrote", name, im.size)


def main() -> None:
    OUT.mkdir(exist_ok=True)
    pairs = {  # output stem -> (back, front)
        "icon": ("tv-icon-back.png", "tv-icon-front.png"),
        "icon@2x": ("tv-icon@2x-back.png", "tv-icon@2x-front.png"),
        "store": ("tv-store-back.png", "tv-store-front.png"),
    }
    for stem, (back, front) in pairs.items():
        b = shift_hue(Image.open(SRC / back))
        f = Image.open(SRC / front).convert("RGBA")
        save(b, f"{stem}-back.png")
        save(f, f"{stem}-front.png")
        save(tag_layer(b.size), f"{stem}-middle.png")
    # The App Store stack's @2x: the 1x doubled (never shown on the Apple TV itself).
    for layer in ("back", "front", "middle"):
        im = Image.open(OUT / f"store-{layer}.png")
        save(im.resize((im.width * 2, im.height * 2), Image.LANCZOS), f"store@2x-{layer}.png")
    # Top Shelf banners: the same recolouring, with the tag at the right.
    for name in ("tv-topshelf.png", "tv-topshelf@2x.png", "tv-topshelfwide.png", "tv-topshelfwide@2x.png"):
        im = shift_hue(Image.open(SRC / name))
        w, h = im.size
        tag = tag_layer((h * 5 // 3, h))
        im.alpha_composite(tag, (w - tag.width - round(h * 0.15), round(h * 0.02)))
        save(im.convert("RGB"), name.replace("tv-", "next-"))


if __name__ == "__main__":
    main()
