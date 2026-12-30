#!/usr/bin/env python3
"""Ports the EXACT physical-modeling ballistic & foley synthesizer from web public/js/audio.js
into pre-rendered 22050 Hz 16-bit WAV assets in assets/audio/ for zero-latency Godot 4 3D spatial audio."""

import math
import random
import struct
import wave
from pathlib import Path

OUT_DIR = Path("/home/antigravity/RatsuhaVK/cs-dust2-native-godot/assets/audio")
OUT_DIR.mkdir(parents=True, exist_ok=True)
SR = 22050
rng = random.Random(1337)


def save_wav(name: str, samples: list[float]) -> None:
    path = OUT_DIR / f"{name}.wav"
    buf = bytearray(len(samples) * 2)
    for i, s in enumerate(samples):
        v = int(max(-1.0, min(1.0, s)) * 32767.0)
        struct.pack_into("<h", buf, i * 2, v)
    with wave.open(str(path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(SR)
        wf.writeframes(buf)


def make_metallic_transient(dur: float, density: float, damp: float, hp_alpha: float = 0.72, body_mix: float = 0.25) -> list[float]:
    n = max(32, int(SR * dur))
    out = [0.0] * n
    comb_a = max(5, int(SR * 0.00043))
    comb_b = max(7, int(SR * 0.00071))
    prev = 0.0
    lp = 0.0
    for i in range(n):
        t = i / SR
        env = math.exp(-t * damp)
        raw = rng.uniform(-1.0, 1.0) if rng.random() < density else rng.uniform(-0.25, 0.25)
        hp = raw - hp_alpha * prev
        prev = raw
        lp += 0.16 * (raw - lp)
        s = (hp * (1.0 - body_mix) + lp * body_mix) * env
        if i >= comb_a:
            s += out[i - comb_a] * 0.26
        if i >= comb_b:
            s -= out[i - comb_b] * 0.18
        out[i] = math.tanh(s * 1.9)
    return out


def make_friction_slide(dur: float, start_cut: float, end_cut: float, amp: float = 0.65) -> list[float]:
    n = max(32, int(SR * dur))
    out = [0.0] * n
    lp = 0.0
    prev_lp = 0.0
    for i in range(n):
        p = i / n
        win = math.sin((p ** 0.75) * math.pi)
        cut = start_cut + (end_cut - start_cut) * p
        alpha = min(0.92, (2.0 * math.pi * cut) / SR)
        w = rng.uniform(-1.0, 1.0)
        lp += alpha * (w - lp)
        bp = lp - prev_lp * 0.86
        prev_lp = lp
        out[i] = math.tanh(bp * 2.4) * win * amp
    return out


def make_gunshot(p: dict) -> list[float]:
    silenced = bool(p.get("silenced", False))
    dur = float(p["dur"])
    total_dur = dur + (0.05 if silenced else 0.24)
    n = int(SR * total_dur)
    out = [0.0] * n
    low_s = 0.0
    mid_s = 0.0
    chest_s = 0.0
    tail_s = 0.0
    prev_w = 0.0
    echo1 = int(SR * 0.046)
    echo2 = int(SR * 0.098)

    for i in range(n):
        t = i / SR
        w = rng.uniform(-1.0, 1.0)
        hp_snap = w - 0.78 * prev_w
        prev_w = w

        shock = 0.0
        if not silenced and t < 0.0032:
            st = t / 0.0032
            n_wave = (1.0 - 2.1 * st) * math.exp(-st * 2.4)
            shock = (n_wave * 0.95 + hp_snap * 0.65) * p["crack"]
        elif silenced and t < 0.005:
            shock = hp_snap * math.exp(-t * 480.0) * 0.42

        chest_alpha = min(0.45, (2.0 * math.pi * p["chestHz"]) / SR)
        impulse = (1.0 - t / 0.009) * p["thump"] if t < 0.009 else 0.0
        chest_s += chest_alpha * ((impulse + w * 0.35 * math.exp(-t * 55.0)) - chest_s)
        chest = chest_s * math.exp(-t * p["thumpDecay"])

        cur_cut = p["endCut"] + (p["startCut"] - p["endCut"]) * math.exp(-t * p["cutDecay"])
        lp_alpha = min(0.96, (2.0 * math.pi * cur_cut) / SR)
        low_s += lp_alpha * (w - low_s)

        mid_alpha = min(0.85, (2.0 * math.pi * p["bodyHz"]) / SR)
        mid_s += mid_alpha * (low_s - mid_s)
        band_body = low_s - mid_s * 0.52

        blast_env = math.exp(-t * 46.0) if silenced else (0.76 * math.exp(-t * (2.6 / dur)) + 0.24 * math.exp(-t * (0.95 / dur)))
        sample = shock + chest * 1.15 + band_body * blast_env * p["blast"]

        if 0.018 <= t <= 0.036:
            mt = (t - 0.018) / 0.018
            sample += hp_snap * math.sin(mt * math.pi) * (0.32 if silenced else 0.14)

        sample = math.tanh(sample * (1.5 if silenced else 2.35))

        if not silenced:
            refl = 0.0
            if i >= echo1:
                refl += out[i - echo1] * 0.21
            if i >= echo2:
                refl += out[i - echo2] * 0.11
            tail_s += 0.14 * (refl - tail_s)
            sample = math.tanh(sample + tail_s * 0.85)

        out[i] = sample * min(1.0, p["gain"] * 1.05)
    return out


def make_explosion(kind: str) -> list[float]:
    if kind == "smoke":
        return make_friction_slide(0.92, 1850, 900, 0.55)
    dur = 1.45 if kind == "c4" else (0.48 if kind == "flash" else 0.85)
    n = int(SR * dur)
    out = [0.0] * n
    brown = 0.0
    lp = 0.0
    sub_lp = 0.0
    for i in range(n):
        t = i / SR
        w = rng.uniform(-1.0, 1.0)
        brown = (brown + 0.045 * w) / 1.045
        cut = (3800 if kind == "flash" else 1450) * math.exp(-t * 3.5) + 110.0
        lp += min(0.92, 2.0 * math.pi * cut / SR) * (w - lp)
        sub_cut = 240.0 if kind == "flash" else 145.0
        sub_lp += min(0.45, 2.0 * math.pi * sub_cut / SR) * (brown * 3.0 - sub_lp)
        crack_env = math.exp(-t * (5.2 / dur))
        sub_env = math.exp(-t * (3.1 / dur))
        out[i] = math.tanh((lp * crack_env * 0.85 + sub_lp * sub_env * 1.15) * (1.25 if kind == "c4" else 1.0))
    return out


def make_footstep() -> list[float]:
    n = int(SR * 0.08)
    out = [0.0] * n
    brown = 0.0
    lp = 0.0
    prev = 0.0
    for i in range(n):
        t = i / SR
        w = rng.uniform(-1.0, 1.0)
        brown = (brown + 0.05 * w) / 1.05
        lp += 0.14 * (brown * 3.2 - lp)
        bp = lp - prev * 0.72
        prev = lp
        env = math.sin(min(1.0, t / 0.015) * math.pi * 0.5) * math.exp(-t * 36.0)
        out[i] = math.tanh(bp * 2.5) * env * 0.65
    return out


def make_glass(shattered: bool) -> list[float]:
    dur = 0.42 if shattered else 0.12
    n = int(SR * dur)
    out = [0.0] * n
    prev = 0.0
    for i in range(n):
        t = i / SR
        w = rng.uniform(-1.0, 1.0)
        hp = w - 0.86 * prev
        prev = w
        snap = hp * math.exp(-t * (14.0 if shattered else 38.0)) * 0.75
        ring = (math.sin(2.0 * math.pi * 4350.0 * t) + 0.6 * math.sin(2.0 * math.pi * 6120.0 * t)) * math.exp(-t * 28.0) * 0.25
        s = snap + ring
        if shattered:
            for k in range(4):
                d = 0.035 + k * 0.065
                if t >= d:
                    dt = t - d
                    s += math.sin(2.0 * math.pi * (3400.0 + k * 780.0) * dt) * hp * math.exp(-dt * 24.0) * 0.48
        out[i] = math.tanh(s * 1.4)
    return out


def make_door(opening: bool) -> list[float]:
    dur = 0.54
    n = int(SR * dur)
    hiss = make_friction_slide(dur, 1950 if opening else 1350, 620 if opening else 420, 0.36)
    out = [0.0] * n
    brown = 0.0
    lp = 0.0
    for i in range(n):
        t = i / SR
        w = rng.uniform(-1.0, 1.0)
        brown = (brown + 0.045 * w) / 1.045
        lp += 0.06 * (brown * 3.0 - lp)
        env = min(1.0, t / 0.08) * math.exp(-t * 4.2)
        out[i] = math.tanh(hiss[i] + lp * env * 0.75)
    return out


def make_thunder() -> list[float]:
    dur = 2.4
    n = int(SR * dur)
    out = [0.0] * n
    brown = 0.0
    lp = 0.0
    for i in range(n):
        t = i / SR
        w = rng.uniform(-1.0, 1.0)
        brown = (brown + 0.04 * w) / 1.04
        cut = 165.0 * math.exp(-t * 0.65) + 42.0
        lp += min(0.25, 2.0 * math.pi * cut / SR) * (brown * 3.4 - lp)
        env = min(1.0, t / 0.16) * math.exp(-t * 1.15)
        crack = w * math.exp(-t * 6.5) * 0.22 if t < 0.5 else 0.0
        out[i] = math.tanh((lp * env * 1.2 + crack) * 0.85)
    return out


def make_c4_beep() -> list[float]:
    n = int(SR * 0.055)
    return [math.sin(2.0 * math.pi * 2450.0 * (i / SR)) * math.exp(-(i / SR) * 58.0) * 0.45 for i in range(n)]


def make_rain_loop() -> list[float]:
    dur = 2.4
    n = int(SR * dur)
    out = [0.0] * n
    lp = 0.0
    prev = 0.0
    for i in range(n):
        w = rng.uniform(-1.0, 1.0)
        lp += 0.26 * (w - lp)
        bp = lp - prev * 0.62
        prev = lp
        out[i] = bp * 0.24
    # Crossfade edges for seamless loop
    fade = int(SR * 0.15)
    for i in range(fade):
        a = i / fade
        out[i] = out[i] * a + out[n - fade + i] * (1.0 - a)
    return out[:n - fade]


WEAPON_PROFILES = {
    "glock":     dict(startCut=3600, endCut=520, cutDecay=34, bodyHz=780,  chestHz=105, dur=0.11, crack=0.85, blast=0.82, thump=0.65, thumpDecay=44, gain=0.56, silenced=False),
    "usps":      dict(startCut=2100, endCut=680, cutDecay=52, bodyHz=1150, chestHz=135, dur=0.07, crack=0.30, blast=0.55, thump=0.35, thumpDecay=65, gain=0.46, silenced=True),
    "p228":      dict(startCut=3400, endCut=460, cutDecay=30, bodyHz=720,  chestHz=98,  dur=0.13, crack=0.92, blast=0.88, thump=0.72, thumpDecay=40, gain=0.60, silenced=False),
    "deagle":    dict(startCut=3100, endCut=240, cutDecay=16, bodyHz=420,  chestHz=68,  dur=0.28, crack=1.25, blast=1.20, thump=1.28, thumpDecay=22, gain=0.86, silenced=False),
    "elite":     dict(startCut=3550, endCut=490, cutDecay=32, bodyHz=750,  chestHz=102, dur=0.12, crack=0.90, blast=0.86, thump=0.68, thumpDecay=42, gain=0.60, silenced=False),
    "fiveseven": dict(startCut=4200, endCut=580, cutDecay=36, bodyHz=920,  chestHz=115, dur=0.11, crack=1.02, blast=0.80, thump=0.60, thumpDecay=46, gain=0.58, silenced=False),
    "m3":        dict(startCut=2600, endCut=190, cutDecay=13, bodyHz=340,  chestHz=58,  dur=0.34, crack=1.15, blast=1.32, thump=1.42, thumpDecay=18, gain=0.90, silenced=False),
    "xm1014":    dict(startCut=2800, endCut=230, cutDecay=17, bodyHz=390,  chestHz=64,  dur=0.25, crack=1.10, blast=1.22, thump=1.25, thumpDecay=23, gain=0.82, silenced=False),
    "mac10":     dict(startCut=3500, endCut=480, cutDecay=36, bodyHz=760,  chestHz=104, dur=0.10, crack=0.88, blast=0.84, thump=0.66, thumpDecay=46, gain=0.56, silenced=False),
    "tmp":       dict(startCut=2300, endCut=780, cutDecay=58, bodyHz=1250, chestHz=145, dur=0.06, crack=0.26, blast=0.48, thump=0.30, thumpDecay=70, gain=0.42, silenced=True),
    "mp5":       dict(startCut=3300, endCut=450, cutDecay=32, bodyHz=690,  chestHz=96,  dur=0.12, crack=0.88, blast=0.88, thump=0.74, thumpDecay=40, gain=0.58, silenced=False),
    "ump45":     dict(startCut=2950, endCut=370, cutDecay=26, bodyHz=580,  chestHz=84,  dur=0.15, crack=0.94, blast=0.96, thump=0.86, thumpDecay=34, gain=0.64, silenced=False),
    "p90":       dict(startCut=4100, endCut=560, cutDecay=38, bodyHz=890,  chestHz=112, dur=0.10, crack=0.98, blast=0.82, thump=0.62, thumpDecay=46, gain=0.56, silenced=False),
    "galil":     dict(startCut=3600, endCut=340, cutDecay=22, bodyHz=560,  chestHz=78,  dur=0.18, crack=1.08, blast=1.04, thump=0.96, thumpDecay=30, gain=0.72, silenced=False),
    "famas":     dict(startCut=3850, endCut=380, cutDecay=25, bodyHz=620,  chestHz=84,  dur=0.16, crack=1.06, blast=0.98, thump=0.88, thumpDecay=32, gain=0.68, silenced=False),
    "ak47":      dict(startCut=3350, endCut=280, cutDecay=19, bodyHz=480,  chestHz=70,  dur=0.21, crack=1.18, blast=1.15, thump=1.14, thumpDecay=26, gain=0.78, silenced=False),
    "m4a1s":     dict(startCut=2250, endCut=620, cutDecay=46, bodyHz=980,  chestHz=122, dur=0.09, crack=0.36, blast=0.62, thump=0.44, thumpDecay=56, gain=0.50, silenced=True),
    "ssg08":     dict(startCut=3700, endCut=290, cutDecay=18, bodyHz=510,  chestHz=72,  dur=0.25, crack=1.22, blast=1.10, thump=1.05, thumpDecay=24, gain=0.78, silenced=False),
    "sg552":     dict(startCut=3650, endCut=330, cutDecay=21, bodyHz=540,  chestHz=76,  dur=0.19, crack=1.10, blast=1.05, thump=0.98, thumpDecay=29, gain=0.72, silenced=False),
    "aug":       dict(startCut=3800, endCut=350, cutDecay=23, bodyHz=590,  chestHz=80,  dur=0.18, crack=1.08, blast=1.02, thump=0.92, thumpDecay=30, gain=0.70, silenced=False),
    "sg550":     dict(startCut=3750, endCut=275, cutDecay=18, bodyHz=490,  chestHz=70,  dur=0.24, crack=1.20, blast=1.12, thump=1.08, thumpDecay=24, gain=0.78, silenced=False),
    "awp":       dict(startCut=2950, endCut=155, cutDecay=10, bodyHz=290,  chestHz=50,  dur=0.44, crack=1.40, blast=1.42, thump=1.55, thumpDecay=14, gain=0.96, silenced=False),
    "g3sg1":     dict(startCut=3450, endCut=250, cutDecay=16, bodyHz=450,  chestHz=66,  dur=0.26, crack=1.22, blast=1.18, thump=1.18, thumpDecay=22, gain=0.82, silenced=False),
    "m249":      dict(startCut=3500, endCut=270, cutDecay=19, bodyHz=470,  chestHz=68,  dur=0.22, crack=1.16, blast=1.16, thump=1.12, thumpDecay=25, gain=0.82, silenced=False),
}

for wid, prof in WEAPON_PROFILES.items():
    save_wav(f"shot_{wid}", make_gunshot(prof))

save_wav("knife_slash", make_friction_slide(0.085, 2200, 780, 0.70))
save_wav("shield_bash", make_friction_slide(0.13, 520, 190, 0.72))
save_wav("dry_click", make_metallic_transient(0.024, 0.9, 240, 0.84, 0.12))
save_wav("ui_tick", make_metallic_transient(0.014, 0.8, 360, 0.88, 0.10))
save_wav("scope_click", make_metallic_transient(0.020, 0.85, 290, 0.82, 0.18))
save_wav("mag_out", make_friction_slide(0.11, 1400, 620, 0.58))
save_wav("mag_in", make_metallic_transient(0.050, 0.95, 115, 0.58, 0.48))
save_wav("bolt_pull", make_friction_slide(0.075, 1900, 2600, 0.60))
save_wav("bolt_snap", make_metallic_transient(0.054, 0.95, 130, 0.74, 0.30))
save_wav("pump_back", make_friction_slide(0.085, 1100, 1850, 0.68))
save_wav("pump_fwd", make_metallic_transient(0.064, 0.96, 110, 0.68, 0.36))
save_wav("impact_body", make_metallic_transient(0.044, 0.9, 125, 0.32, 0.74))
save_wav("impact_head", make_metallic_transient(0.058, 0.96, 105, 0.66, 0.38))
save_wav("shield_hit", make_metallic_transient(0.088, 0.98, 72, 0.62, 0.44))
save_wav("footstep", make_footstep())
save_wav("glass_crack", make_glass(False))
save_wav("glass_shatter", make_glass(True))
save_wav("door_open", make_door(True))
save_wav("door_close", make_door(False))
save_wav("exp_he", make_explosion("he"))
save_wav("exp_flash", make_explosion("flash"))
save_wav("exp_smoke", make_explosion("smoke"))
save_wav("exp_c4", make_explosion("c4"))
save_wav("c4_beep", make_c4_beep())
save_wav("thunder", make_thunder())
save_wav("rain_loop", make_rain_loop())

print(f"Generated {len(list(OUT_DIR.glob('*.wav')))} tactical WAV assets in {OUT_DIR}")
