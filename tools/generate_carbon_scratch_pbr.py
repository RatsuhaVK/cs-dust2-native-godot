#!/usr/bin/env python3
"""
Pure-Pillow Seamless 512x512 PBR Texture Generator for CS Dust 2 Native (v1.5.0):
  1. 2x2 Twill Carbon Fiber Weave + Micro-Scratches (carbon_albedo/normal/roughness.png)
  2. Scratched Metallic Cyber-Car Paint + Panel Seams (car_paint_albedo/normal/roughness.png)
  3. Brushed & Scratched Dark Titanium Trim (titanium_scratched_albedo/normal/roughness.png)
  4. Soft Radial Optical Bloom Halo Sprite (glow_halo.png)
"""
import math
import random
from pathlib import Path
from PIL import Image, ImageDraw

OUT_DIR = Path("/home/antigravity/RatsuhaVK/cs-dust2-native-godot/assets/textures")
OUT_DIR.mkdir(parents=True, exist_ok=True)


def clamp_u8(v: float) -> int:
    if v < 0.0:
        return 0
    if v > 255.0:
        return 255
    return int(v)


def height_to_normal(height_img: Image.Image, strength: float = 2.8) -> Image.Image:
    w, h = height_img.size
    src = height_img.tobytes()
    out = bytearray(w * h * 3)
    inv255 = 1.0 / 255.0
    for y in range(h):
        ym = ((y - 1) % h) * w
        y0 = y * w
        yp = ((y + 1) % h) * w
        row_out = y * w * 3
        for x in range(w):
            xm = (x - 1) % w
            xp = (x + 1) % w
            tl = src[ym + xm] * inv255
            t  = src[ym + x]  * inv255
            tr = src[ym + xp] * inv255
            l  = src[y0 + xm] * inv255
            r  = src[y0 + xp] * inv255
            bl = src[yp + xm] * inv255
            b  = src[yp + x]  * inv255
            br = src[yp + xp] * inv255

            dx = (tr + 2.0 * r + br - tl - 2.0 * l - bl) * strength
            dy = (bl + 2.0 * b + br - tl - 2.0 * t - tr) * strength
            inv_len = 1.0 / math.sqrt(dx * dx + dy * dy + 1.0)
            idx = row_out + x * 3
            out[idx]     = clamp_u8((-dx * inv_len * 0.5 + 0.5) * 255.0)
            out[idx + 1] = clamp_u8((-dy * inv_len * 0.5 + 0.5) * 255.0)
            out[idx + 2] = clamp_u8((inv_len * 0.5 + 0.5) * 255.0)
    return Image.frombytes("RGB", (w, h), bytes(out))


def draw_tiled_scratches(albedo_img: Image.Image, height_img: Image.Image, rough_img: Image.Image,
                         rng: random.Random, count: int, bright_col, depth_delta: int, rough_val: int,
                         max_len: float = 68.0, width_range=(1, 2)):
    w, h = albedo_img.size
    da = ImageDraw.Draw(albedo_img, "RGBA")
    dh = ImageDraw.Draw(height_img, "L")
    dr = ImageDraw.Draw(rough_img, "L")
    for _ in range(count):
        x = rng.uniform(0, w)
        y = rng.uniform(0, h)
        ang = rng.uniform(0, math.tau)
        segs = rng.randint(2, 5)
        pts = [(x, y)]
        seg_len = rng.uniform(8.0, max_len) / segs
        for _ in range(segs):
            ang += rng.uniform(-0.26, 0.26)
            x += math.cos(ang) * seg_len
            y += math.sin(ang) * seg_len
            pts.append((x, y))
        lw = rng.randint(width_range[0], width_range[1])
        alpha = rng.randint(80, 195)
        col = (bright_col[0], bright_col[1], bright_col[2], alpha)
        h_v = clamp_u8(128 + depth_delta + rng.randint(-15, 15))
        r_v = clamp_u8(rough_val + rng.randint(-18, 18))
        for ox in (-w, 0, w):
            for oy in (-h, 0, h):
                shifted = [(px + ox, py + oy) for px, py in pts]
                da.line(shifted, fill=col, width=lw)
                dh.line(shifted, fill=h_v, width=lw)
                dr.line(shifted, fill=r_v, width=lw)


def build_carbon_pbr():
    size = 512
    cell = 8
    alb = bytearray(size * size * 3)
    hgt = bytearray(size * size)
    rgh = bytearray(size * size)

    sin_f = [math.sin((i / float(cell)) * math.pi) for i in range(cell)]
    sin_f6 = [0.85 + 0.15 * math.sin((i / float(cell)) * math.pi * 6.0) for i in range(cell)]

    for y in range(size):
        cy = y // cell
        fy = y % cell
        sy = sin_f[fy]
        sy6 = sin_f6[fy]
        row_a = y * size * 3
        row_g = y * size
        for x in range(size):
            cx = x // cell
            fx = x % cell
            sx = sin_f[fx]
            sx6 = sin_f6[fx]
            is_warp = ((cx + cy) & 3) < 2
            if is_warp:
                arch = sx * sy6
                val = 26.0 + 36.0 * arch
                rv = 54.0 + (1.0 - arch) * 50.0
            else:
                arch = sy * sx6
                val = 18.0 + 25.0 * arch
                rv = 72.0 + (1.0 - arch) * 54.0
            gap = min(sx, sy) * 3.5
            if gap < 0.35:
                gap = 0.35
            elif gap > 1.0:
                gap = 1.0
            base_l = val * gap
            idx = row_a + x * 3
            alb[idx]     = clamp_u8(base_l * 0.94)
            alb[idx + 1] = clamp_u8(base_l * 0.99)
            alb[idx + 2] = clamp_u8(base_l * 1.12)
            hgt[row_g + x] = clamp_u8(64.0 + arch * 148.0 * gap)
            rgh[row_g + x] = clamp_u8(rv)

    img_a = Image.frombytes("RGB", (size, size), bytes(alb))
    img_h = Image.frombytes("L", (size, size), bytes(hgt))
    img_r = Image.frombytes("L", (size, size), bytes(rgh))

    rng = random.Random(202601)
    draw_tiled_scratches(img_a, img_h, img_r, rng, 125, (140, 154, 172), -50, 182, max_len=54.0, width_range=(1, 1))
    draw_tiled_scratches(img_a, img_h, img_r, rng, 30, (182, 196, 212), -85, 218, max_len=88.0, width_range=(1, 2))

    img_a.save(OUT_DIR / "carbon_albedo.png")
    height_to_normal(img_h, strength=3.0).save(OUT_DIR / "carbon_normal.png")
    img_r.save(OUT_DIR / "carbon_roughness.png")


def build_car_paint_pbr():
    size = 512
    rng = random.Random(202602)
    alb = bytearray(size * size * 3)
    hgt = bytearray(size * size)
    rgh = bytearray(size * size)

    sin_x = [math.sin(x * math.tau / 256.0) for x in range(size)]
    cos_y = [math.cos(y * math.tau / 256.0) for y in range(size)]

    for y in range(size):
        cy = cos_y[y]
        row_a = y * size * 3
        row_g = y * size
        for x in range(size):
            flake = rng.uniform(-11.0, 11.0)
            macro = sin_x[x] * cy * 6.0
            idx = row_a + x * 3
            alb[idx]     = clamp_u8(28.0 + flake * 0.6 + macro * 0.5)
            alb[idx + 1] = clamp_u8(86.0 + flake * 0.9 + macro * 0.8)
            alb[idx + 2] = clamp_u8(154.0 + flake * 1.1 + macro * 1.0)
            hgt[row_g + x] = clamp_u8(138.0 + flake * 1.2)
            rgh[row_g + x] = clamp_u8(50.0 + abs(flake) * 2.1)

    img_a = Image.frombytes("RGB", (size, size), bytes(alb))
    img_h = Image.frombytes("L", (size, size), bytes(hgt))
    img_r = Image.frombytes("L", (size, size), bytes(rgh))

    da = ImageDraw.Draw(img_a, "RGBA")
    dh = ImageDraw.Draw(img_h, "L")
    dr = ImageDraw.Draw(img_r, "L")
    for pos in (128, 384):
        da.line([(0, pos), (size, pos)], fill=(8, 22, 42, 185), width=2)
        dh.line([(0, pos), (size, pos)], fill=35, width=2)
        dr.line([(0, pos), (size, pos)], fill=180, width=2)

    rng2 = random.Random(202603)
    draw_tiled_scratches(img_a, img_h, img_r, rng2, 140, (150, 190, 225), -44, 158, max_len=58.0, width_range=(1, 1))
    draw_tiled_scratches(img_a, img_h, img_r, rng2, 36, (212, 224, 238), -88, 212, max_len=92.0, width_range=(1, 2))

    img_a.save(OUT_DIR / "car_paint_albedo.png")
    height_to_normal(img_h, strength=2.6).save(OUT_DIR / "car_paint_normal.png")
    img_r.save(OUT_DIR / "car_paint_roughness.png")


def build_titanium_scratched_pbr():
    size = 512
    rng = random.Random(202604)
    alb = bytearray(size * size * 3)
    hgt = bytearray(size * size)
    rgh = bytearray(size * size)

    for y in range(size):
        row_n = rng.uniform(-12.0, 12.0)
        row_a = y * size * 3
        row_g = y * size
        for x in range(size):
            brush = row_n * 0.72 + rng.uniform(-6.5, 6.5) * 0.55
            idx = row_a + x * 3
            alb[idx]     = clamp_u8(32.0 + brush * 0.85)
            alb[idx + 1] = clamp_u8(40.0 + brush * 0.95)
            alb[idx + 2] = clamp_u8(54.0 + brush * 1.10)
            hgt[row_g + x] = clamp_u8(132.0 + brush * 2.2)
            rgh[row_g + x] = clamp_u8(96.0 - brush * 1.5)

    img_a = Image.frombytes("RGB", (size, size), bytes(alb))
    img_h = Image.frombytes("L", (size, size), bytes(hgt))
    img_r = Image.frombytes("L", (size, size), bytes(rgh))

    rng2 = random.Random(202605)
    draw_tiled_scratches(img_a, img_h, img_r, rng2, 150, (152, 168, 188), -52, 195, max_len=66.0, width_range=(1, 1))
    draw_tiled_scratches(img_a, img_h, img_r, rng2, 34, (198, 212, 226), -88, 225, max_len=98.0, width_range=(1, 2))

    img_a.save(OUT_DIR / "titanium_scratched_albedo.png")
    height_to_normal(img_h, strength=2.9).save(OUT_DIR / "titanium_scratched_normal.png")
    img_r.save(OUT_DIR / "titanium_scratched_roughness.png")


def build_glow_halo():
    size = 128
    rgba = bytearray(size * size * 4)
    for y in range(size):
        ny = (y + 0.5) / size * 2.0 - 1.0
        for x in range(size):
            nx = (x + 0.5) / size * 2.0 - 1.0
            r = math.sqrt(nx * nx + ny * ny)
            core = math.exp(-r * r * 12.0) * 0.85
            outer = math.exp(-r * 3.6) * max(0.0, 1.0 - r) * 0.65
            val = min(1.0, core + outer)
            idx = (y * size + x) * 4
            rgba[idx] = 255
            rgba[idx + 1] = 255
            rgba[idx + 2] = 255
            rgba[idx + 3] = clamp_u8(val * 255.0)
    Image.frombytes("RGBA", (size, size), bytes(rgba)).save(OUT_DIR / "glow_halo.png")


if __name__ == "__main__":
    build_carbon_pbr()
    build_car_paint_pbr()
    build_titanium_scratched_pbr()
    build_glow_halo()
    print("GENERATED_PBR_OK: carbon(3) + car_paint(3) + titanium_scratched(3) + glow_halo(1) = 10 textures")
