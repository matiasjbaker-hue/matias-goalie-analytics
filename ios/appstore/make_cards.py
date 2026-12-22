"""Builds the 6.9-inch App Store screenshot cards (1320x2868) from raw simulator captures.

Run from anywhere with Apple's Python (has Pillow): /usr/bin/python3 ios/appstore/make_cards.py
Raw captures come from the simulator's sample-data mode (-NXScreen <name>), see raw/.
"""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont, ImageFilter

HERE = Path(__file__).parent
FONTS = HERE.parent / "Shared" / "Fonts"
W, H = 1320, 2868

CARDS = [
    ("home", "Your season", "at a glance"),
    ("report", "Every game", "broken down"),
    ("rebounds", "See how you", "control rebounds"),
    ("periods", "Find where goals", "get through"),
    ("history", "Every game", "in one place"),
]


def background() -> Image.Image:
    bg = Image.new("RGB", (W, H), (7, 10, 17))
    glow = Image.new("RGB", (W, H), (0, 0, 0))
    d = ImageDraw.Draw(glow)
    d.ellipse((-300, -500, W + 300, 1100), fill=(30, 62, 150))
    glow = glow.filter(ImageFilter.GaussianBlur(260))
    return Image.blend(bg, glow, 0.55)


def card(raw: str, line1: str, line2: str) -> Image.Image:
    img = background()
    d = ImageDraw.Draw(img)
    bold = ImageFont.truetype(str(FONTS / "Sora-Bold.ttf"), 112)
    for i, text in enumerate((line1, line2)):
        w = d.textlength(text, font=bold)
        d.text(((W - w) / 2, 210 + i * 138), text, font=bold, fill=(255, 255, 255))

    shot = Image.open(HERE / "raw" / f"{raw}.png").convert("RGB")
    scale = 0.80
    sw, sh = int(shot.width * scale), int(shot.height * scale)
    shot = shot.resize((sw, sh), Image.LANCZOS)
    radius = 96
    mask = Image.new("L", (sw, sh), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, sw, sh), radius, fill=255)
    x, y = (W - sw) // 2, 600
    # Thin light rim so the dark screen separates from the dark background.
    rim = Image.new("L", (sw + 8, sh + 8), 0)
    ImageDraw.Draw(rim).rounded_rectangle((0, 0, sw + 8, sh + 8), radius + 4, fill=255)
    img.paste((70, 80, 100), (x - 4, y - 4), rim)
    img.paste(shot, (x, y), mask)
    return img


if __name__ == "__main__":
    out = HERE / "cards"
    out.mkdir(exist_ok=True)
    for i, (raw, a, b) in enumerate(CARDS, 1):
        card(raw, a, b).save(out / f"{i:02d}-{raw}.png")
        print(out / f"{i:02d}-{raw}.png")
