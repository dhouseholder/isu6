"""Compose Google Play store assets for Space Avatar (ISU-6).

Outputs into docs/store/:
  icon_512.png                 512x512 launcher icon (navy + shrimp foreground)
  feature_graphic_1024x500.png 1024x500 feature graphic

All source art is placeholder (DESIGN.md section 9.4). Per decision, this is
an internal tech demo — assets ship as-is, no polish pass.

Run:  C:\\Users\\Shadow\\AppData\\Local\\Programs\\Python\\Python312\\python.exe tools/store_assets/make_store_assets.py
"""
import os

from PIL import Image, ImageDraw, ImageFont

ROOT = r"D:\.godot\projects\isu6"
GFX = os.path.join(ROOT, "gfx")
OUT = os.path.join(ROOT, "docs", "store")

NAVY = (0, 48, 73)      # #003049, from adaptive_bg_432.png
GOLD = (252, 191, 73)   # #FCBF49, palette accent
SHADOW = (0, 0, 0)
SUBTITLE = (228, 232, 240)

os.makedirs(OUT, exist_ok=True)

# ---------------------------------------------------------------- icon 512x512
icon = Image.new("RGBA", (512, 512), NAVY + (255,))
fg = Image.open(os.path.join(GFX, "launcher", "adaptive_fg_432.png")).convert("RGBA")
fg = fg.resize((512, 512), Image.LANCZOS)
icon.alpha_composite(fg)
# Play wants no alpha in the app icon; flatten (bg is opaque navy anyway).
icon.convert("RGB").save(os.path.join(OUT, "icon_512.png"))
print("wrote", os.path.join(OUT, "icon_512.png"))

# ------------------------------------------------------- feature graphic 1024x500
bg = Image.open(os.path.join(GFX, "background2.jpg")).convert("RGB")
scale = 1024 / bg.width  # ~1.673
bg = bg.resize((1024, round(bg.height * scale)), Image.LANCZOS)
top = (bg.height - 500) // 2  # ~91px vertical center crop
canvas = bg.crop((0, top, 1024, top + 500)).convert("RGBA")


def cell(sheet: str, row: int, col: int) -> Image.Image:
    """Crop a 32x32 sprite from a 48px-pitch sheet (16px offset)."""
    img = Image.open(os.path.join(GFX, sheet)).convert("RGBA")
    x = col * 48 + 16
    y = row * 48 + 16
    return img.crop((x, y, x + 32, y + 32))


def put(sprite: Image.Image, center: tuple, size: int) -> None:
    im = sprite.resize((size, size), Image.LANCZOS)
    canvas.alpha_composite(im, (center[0] - size // 2, center[1] - size // 2))


# Layout: title top-center; shrimp bottom-left; planets bottom-right; stars above.
put(cell("stars.png", 0, 1), (300, 130), 110)   # bright star (252,217,153)
put(cell("stars.png", 2, 2), (830, 100), 90)    # bright star (255,232,176)
put(cell("stars.png", 0, 4), (120, 260), 60)    # blue-white star (193,232,248)
put(cell("planets.png", 0, 2), (780, 340), 230)  # blue/earth planet
put(cell("planets.png", 1, 5), (540, 440), 70)   # purple planet
put(Image.open(os.path.join(GFX, "shrimp.png")).convert("RGBA"), (250, 350), 190)

draw = ImageDraw.Draw(canvas)
font_title = ImageFont.truetype(r"C:\Windows\Fonts\arialbd.ttf", 96)
title = "SPACE AVATAR"
tw = draw.textlength(title, font=font_title)
tx = (1024 - tw) // 2
draw.text((tx + 3, 40 + 3), title, font=font_title, fill=SHADOW)
draw.text((tx, 40), title, font=font_title, fill=GOLD)

font_sub = ImageFont.truetype(r"C:\Windows\Fonts\arialbd.ttf", 32)
subtitle = "a turn-based hex-galaxy exploration demo"
sw = draw.textlength(subtitle, font=font_sub)
draw.text(((1024 - sw) // 2, 156), subtitle, font=font_sub, fill=SUBTITLE)

canvas.convert("RGB").save(os.path.join(OUT, "feature_graphic_1024x500.png"), quality=92)
print("wrote", os.path.join(OUT, "feature_graphic_1024x500.png"))
