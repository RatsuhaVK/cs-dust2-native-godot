#!/usr/bin/env python3
"""Generates crisp seamless PBR map textures, graffiti murals, bombsite decals,
skyscraper facades, and muzzle flash corona in assets/textures/ matching web Dust 2."""

import math
import random
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter

OUT = Path("/home/antigravity/RatsuhaVK/cs-dust2-native-godot/assets/textures")
OUT.mkdir(parents=True, exist_ok=True)
rng = random.Random(40412)


def make_sandstone_wall() -> None:
    w, h = 512, 512
    img = Image.new("RGB", (w, h), (168, 152, 128))
    d = ImageDraw.Draw(img)
    rows = 8
    rh = h // rows
    for r in range(rows):
        y0 = r * rh
        off = (r % 2) * 64
        for c in range(-1, 5):
            x0 = c * 128 + off
            v = rng.randint(-14, 14)
            col = (168 + v, 150 + v, 126 + v)
            d.rectangle([x0 + 2, y0 + 2, x0 + 126, y0 + rh - 2], fill=col)
            # subtle weathered highlight & bottom moisture stain
            d.line([x0 + 2, y0 + 2, x0 + 126, y0 + 2], fill=(188 + v, 172 + v, 146 + v), width=2)
            d.line([x0 + 2, y0 + rh - 2, x0 + 126, y0 + rh - 2], fill=(116 + v, 104 + v, 88 + v), width=3)
    # Stone aggregate speckles & rain streaks
    for _ in range(2800):
        px, py = rng.randrange(w), rng.randrange(h)
        s = rng.randint(-24, 18)
        r0, g0, b0 = img.getpixel((px, py))
        img.putpixel((px, py), (max(0, min(255, r0 + s)), max(0, min(255, g0 + s)), max(0, min(255, b0 + s))))
    for _ in range(18):
        sx = rng.randrange(w)
        d.line([sx, 0, sx, rng.randint(120, 420)], fill=(112, 104, 94), width=rng.randint(1, 3))
    img.save(OUT / "wall_sandstone.png")


def make_concrete_tunnel() -> None:
    w, h = 512, 512
    img = Image.new("RGB", (w, h), (96, 106, 118))
    d = ImageDraw.Draw(img)
    for y in range(0, h, 128):
        for x in range(0, w, 256):
            v = rng.randint(-10, 10)
            d.rectangle([x + 3, y + 3, x + 253, y + 125], fill=(98 + v, 108 + v, 120 + v))
            d.rectangle([x + 3, y + 3, x + 253, y + 125], outline=(62, 70, 80), width=2)
            # Formwork tie holes
            for hx in (x + 28, x + 228):
                for hy in (y + 24, y + 102):
                    d.ellipse([hx - 4, hy - 4, hx + 4, hy + 4], fill=(54, 60, 68))
    for _ in range(2400):
        px, py = rng.randrange(w), rng.randrange(h)
        s = rng.randint(-18, 16)
        r0, g0, b0 = img.getpixel((px, py))
        img.putpixel((px, py), (max(0, min(255, r0 + s)), max(0, min(255, g0 + s)), max(0, min(255, b0 + s))))
    img.save(OUT / "wall_concrete.png")


def make_wood_crate() -> None:
    w, h = 512, 512
    img = Image.new("RGB", (w, h), (154, 110, 66))
    d = ImageDraw.Draw(img)
    # Horizontal planks
    for i in range(6):
        y0 = i * (h // 6)
        v = rng.randint(-12, 12)
        d.rectangle([0, y0, w, y0 + h // 6], fill=(150 + v, 106 + v, 62 + v))
        d.line([0, y0, w, y0], fill=(82, 54, 28), width=4)
    # Outer frame & diagonal cross brace (classic Dust 2 crate!)
    frame_col = (132, 92, 52)
    edge_col = (76, 48, 24)
    d.line([36, 36, w - 36, h - 36], fill=frame_col, width=42)
    d.line([36, 36, w - 36, h - 36], fill=edge_col, width=3)
    d.rectangle([0, 0, w, 46], fill=frame_col, outline=edge_col, width=3)
    d.rectangle([0, h - 46, w, h], fill=frame_col, outline=edge_col, width=3)
    d.rectangle([0, 0, 46, h], fill=frame_col, outline=edge_col, width=3)
    d.rectangle([w - 46, 0, w, h], fill=frame_col, outline=edge_col, width=3)
    # Stencil corner bolts
    for cx in (22, w - 22):
        for cy in (22, h - 22):
            d.ellipse([cx - 6, cy - 6, cx + 6, cy + 6], fill=(48, 42, 36))
    img.save(OUT / "crate_wood.png")


def make_metal_crate() -> None:
    w, h = 512, 512
    img = Image.new("RGB", (w, h), (76, 86, 98))
    d = ImageDraw.Draw(img)
    for x in range(36, w - 36, 28):
        d.rectangle([x, 42, x + 12, h - 42], fill=(92, 104, 118))
        d.rectangle([x + 12, 42, x + 22, h - 42], fill=(58, 66, 76))
    d.rectangle([0, 0, w, 40], fill=(64, 72, 84), outline=(34, 40, 48), width=4)
    d.rectangle([0, h - 40, w, h], fill=(64, 72, 84), outline=(34, 40, 48), width=4)
    d.rectangle([0, 0, 40, h], fill=(64, 72, 84), outline=(34, 40, 48), width=4)
    d.rectangle([w - 40, 0, w, h], fill=(64, 72, 84), outline=(34, 40, 48), width=4)
    # Hazard yellow-black tactical stripe
    for sx in range(-h, w, 36):
        d.polygon([(sx, h - 38), (sx + 18, h - 38), (sx + 4, h - 6), (sx - 14, h - 6)], fill=(224, 168, 36))
    img.save(OUT / "crate_metal.png")


def make_container() -> None:
    w, h = 512, 512
    img = Image.new("RGB", (w, h), (38, 82, 114))
    d = ImageDraw.Draw(img)
    for x in range(0, w, 24):
        d.rectangle([x, 26, x + 11, h - 26], fill=(50, 102, 138))
        d.rectangle([x + 11, 26, x + 18, h - 26], fill=(24, 58, 84))
    d.rectangle([0, 0, w, 28], fill=(28, 60, 86))
    d.rectangle([0, h - 28, w, h], fill=(28, 60, 86))
    d.rectangle([24, 70, 190, 116], fill=(220, 232, 240))
    d.rectangle([32, 78, 182, 108], fill=(32, 68, 96))
    img.save(OUT / "container_iso.png")


def make_tile_floor() -> None:
    w, h = 512, 512
    img = Image.new("RGB", (w, h), (110, 118, 128))
    d = ImageDraw.Draw(img)
    step = 64
    for y in range(0, h, step):
        for x in range(0, w, step):
            v = rng.randint(-12, 12)
            d.rectangle([x + 2, y + 2, x + step - 2, y + step - 2], fill=(108 + v, 116 + v, 126 + v))
            d.rectangle([x, y, x + step, y + step], outline=(68, 74, 82), width=2)
    img.save(OUT / "floor_tile.png")


def make_skyscraper() -> None:
    w, h = 256, 512
    img = Image.new("RGB", (w, h), (44, 56, 72))
    d = ImageDraw.Draw(img)
    win_cols = [(142, 216, 248), (198, 216, 232), (255, 207, 120), (92, 200, 255), (60, 74, 92)]
    for y in range(14, h - 14, 18):
        for x in range(12, w - 12, 20):
            col = rng.choice(win_cols) if rng.random() > 0.36 else (30, 38, 50)
            d.rectangle([x, y, x + 12, y + 10], fill=col)
    img.save(OUT / "skyscraper_facade.png")


def make_mural(name: str, bg: tuple, primary: tuple, secondary: tuple, tag_text: str) -> None:
    w, h = 512, 256
    img = Image.new("RGBA", (w, h), (bg[0], bg[1], bg[2], 235))
    d = ImageDraw.Draw(img)
    # Wildstyle diagonal geometric spray slashes
    for _ in range(14):
        x0, y0 = rng.randint(10, w - 40), rng.randint(10, h - 40)
        x1, y1 = x0 + rng.randint(-140, 140), y0 + rng.randint(-80, 80)
        col = primary if rng.random() > 0.45 else secondary
        d.line([x0, y0, x1, y1], fill=col + (210,), width=rng.randint(6, 18))
    d.rectangle([8, 8, w - 8, h - 8], outline=primary + (255,), width=6)
    d.rectangle([18, 18, w - 18, h - 18], outline=secondary + (200,), width=3)
    # Bold graphic arrow/target emblem in center
    d.ellipse([w // 2 - 68, h // 2 - 68, w // 2 + 68, h // 2 + 68], outline=(255, 255, 255, 235), width=8)
    d.polygon([(w // 2 - 42, h // 2), (w // 2 + 28, h // 2 - 36), (w // 2 + 28, h // 2 + 36)], fill=primary + (235,))
    img.save(OUT / f"mural_{name}.png")


def make_bombsite_decal(letter: str) -> None:
    w, h = 512, 512
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    col = (232, 62, 42, 225) if letter == "A" else (255, 168, 38, 225)
    d.rectangle([28, 28, w - 28, h - 28], outline=col, width=18)
    d.ellipse([110, 110, w - 110, h - 110], outline=col, width=16)
    # Draw bold geometric A or B
    if letter == "A":
        d.line([256, 150, 178, 354], fill=col, width=26)
        d.line([256, 150, 334, 354], fill=col, width=26)
        d.line([204, 286, 308, 286], fill=col, width=24)
    else:
        d.line([194, 156, 194, 354], fill=col, width=26)
        d.arc([164, 156, 326, 258], -90, 90, fill=col, width=24)
        d.arc([164, 248, 336, 354], -90, 90, fill=col, width=24)
    img.save(OUT / f"decal_site_{letter.lower()}.png")


def make_muzzle_corona() -> None:
    w, h = 256, 256
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    cx, cy = w // 2, h // 2
    for r in range(118, 8, -4):
        t = 1.0 - r / 118.0
        alpha = int((t ** 1.6) * 245)
        col = (255, int(140 + 112 * t), int(30 + 210 * (t ** 2)), alpha)
        d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=col)
    for k in range(10):
        ang = k * (math.tau / 10.0) + 0.18
        rad = 115 if k % 2 == 0 else 82
        p1 = (cx + math.cos(ang) * rad, cy + math.sin(ang) * rad)
        p2 = (cx + math.cos(ang + 0.18) * 24, cy + math.sin(ang + 0.18) * 24)
        p3 = (cx + math.cos(ang - 0.18) * 24, cy + math.sin(ang - 0.18) * 24)
        d.polygon([p1, p2, p3], fill=(255, 224, 128, 220))
    img = img.filter(ImageFilter.GaussianBlur(radius=2.2))
    img.save(OUT / "muzzle_corona.png")


make_sandstone_wall()
make_concrete_tunnel()
make_wood_crate()
make_metal_crate()
make_container()
make_tile_floor()
make_skyscraper()
make_mural("wildstyle", (22, 28, 42), (0, 240, 255), (255, 32, 140), "DUST2")
make_mural("siteA", (34, 22, 24), (255, 170, 56), (255, 48, 48), "SITE A")
make_mural("siteB", (20, 28, 40), (255, 32, 140), (0, 240, 255), "SITE B")
make_mural("goose", (26, 30, 36), (184, 255, 0), (0, 240, 255), "GOOSE")
make_mural("cyberSkull", (18, 22, 32), (255, 64, 120), (184, 255, 0), "1337")
make_mural("cyberArrows", (18, 28, 36), (0, 240, 255), (255, 170, 56), ">>>")
make_bombsite_decal("A")
make_bombsite_decal("B")
make_muzzle_corona()
print(f"Generated {len(list(OUT.glob('*.png')))} PBR/graffiti/FX textures in {OUT}")
