#!/usr/bin/env python3
"""Generate VoiceAccept launcher icons (legacy + adaptive) and the in-app logo.

Source artwork: `voiceaccept-icon-google-flat.png` — flat Google-style blue→green
soundwave bars on a pure white (#FFFFFF) background.

Outputs:
  android/app/src/main/res/mipmap-{mdpi,hdpi,xhdpi,xxhdpi,xxxhdpi}/ic_launcher.png
  android/app/src/main/res/mipmap-{...}/ic_launcher_round.png
  android/app/src/main/res/mipmap-{...}/ic_launcher_foreground.png   (adaptive foreground)
  android/app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml
  android/app/src/main/res/mipmap-anydpi-v26/ic_launcher_round.xml
  android/app/src/main/res/values/colors.xml  (ic_launcher_background = #FFFFFF)
  assets/images/app_logo.png (512x512, rounded white tile, transparent corners)
"""
import os
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = "/workspace/downloads/voiceaccept-icon-google-flat.png"
RES = os.path.join(ROOT, "android", "app", "src", "main", "res")
ASSETS = os.path.join(ROOT, "assets", "images")
BACKGROUND_HEX = "#FFFFFF"

src = Image.open(SRC).convert("RGBA")
assert src.size == (1024, 1024), src.size


def rounded_mask(size, radius, ss=4):
    """Anti-aliased rounded-rectangle alpha mask."""
    big = Image.new("L", (size * ss, size * ss), 0)
    d = ImageDraw.Draw(big)
    d.rounded_rectangle((0, 0, size * ss - 1, size * ss - 1), radius=radius * ss, fill=255)
    return big.resize((size, size), Image.LANCZOS)


def circle_mask(size, ss=4):
    big = Image.new("L", (size * ss, size * ss), 0)
    d = ImageDraw.Draw(big)
    d.ellipse((0, 0, size * ss - 1, size * ss - 1), fill=255)
    return big.resize((size, size), Image.LANCZOS)


# ---------------------------------------------------------------- legacy icons
legacy_sizes = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}
for dens, px in legacy_sizes.items():
    out_dir = os.path.join(RES, f"mipmap-{dens}")
    os.makedirs(out_dir, exist_ok=True)

    base = src.resize((px, px), Image.LANCZOS)

    # Square (rounded-square tile) legacy icon. The source artwork sits inside
    # the central 50% of the canvas, so a 22% corner radius never clips it.
    sq = Image.new("RGBA", (px, px), (0, 0, 0, 0))
    sq.paste(base, (0, 0))
    sq.putalpha(rounded_mask(px, max(4, round(px * 0.22))))
    sq.save(os.path.join(out_dir, "ic_launcher.png"), optimize=True)

    # Round legacy icon (circular crop, transparent corners).
    rd = Image.new("RGBA", (px, px), (0, 0, 0, 0))
    rd.paste(base, (0, 0))
    rd.putalpha(circle_mask(px))
    rd.save(os.path.join(out_dir, "ic_launcher_round.png"), optimize=True)

# ------------------------------------------------------------- adaptive icons
# 108dp canvas; the inner 66dp circle is the guaranteed safe zone (61.1%).
# The artwork's max radius is ~290/1024 of the source, so drawing the source at
# 100% of the 108dp canvas puts the artwork at ~57% of the canvas — inside the
# safe circle with ~10 px (xxxhdpi) margin. White-on-white, so the foreground
# is a full square over the #FFFFFF background layer (no seam).
fg_sizes = {"mdpi": 108, "hdpi": 162, "xhdpi": 216, "xxhdpi": 324, "xxxhdpi": 432}
for dens, px in fg_sizes.items():
    out_dir = os.path.join(RES, f"mipmap-{dens}")
    os.makedirs(out_dir, exist_ok=True)
    canvas = Image.new("RGBA", (px, px), (255, 255, 255, 255))
    canvas.alpha_composite(src.resize((px, px), Image.LANCZOS))
    canvas.save(os.path.join(out_dir, "ic_launcher_foreground.png"), optimize=True)

# Adaptive icon descriptors
anydpi = os.path.join(RES, "mipmap-anydpi-v26")
os.makedirs(anydpi, exist_ok=True)
adaptive_xml = """<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background"/>
    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>
</adaptive-icon>
"""
for name in ("ic_launcher.xml", "ic_launcher_round.xml"):
    with open(os.path.join(anydpi, name), "w", encoding="utf-8") as f:
        f.write(adaptive_xml)

# Colors
values_dir = os.path.join(RES, "values")
os.makedirs(values_dir, exist_ok=True)
colors_xml = f"""<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="ic_launcher_background">{BACKGROUND_HEX}</color>
</resources>
"""
with open(os.path.join(values_dir, "colors.xml"), "w", encoding="utf-8") as f:
    f.write(colors_xml)

# ------------------------------------------------------------------ in-app logo
# Crop tighter around the bars (720x720 centered) so the mark fills ~71% of the
# tile and stays crisp at 28-88 px, then clip to a rounded white squircle.
os.makedirs(ASSETS, exist_ok=True)
CROP = 720
left = (1024 - CROP) // 2
top = (1024 - CROP) // 2
logo = src.crop((left, top, left + CROP, top + CROP)).resize((512, 512), Image.LANCZOS)
logo_img = Image.new("RGBA", (512, 512), (0, 0, 0, 0))
logo_img.paste(logo, (0, 0))
logo_img.putalpha(rounded_mask(512, 112))
logo_img.save(os.path.join(ASSETS, "app_logo.png"), optimize=True)

print("Generated flat blue-green launcher icons, adaptive foregrounds, colors.xml and app_logo.png")
