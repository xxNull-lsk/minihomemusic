#!/usr/bin/env python3
"""Render the MiniHomeMusic (小家音乐台) 60-second promotional film.

Sources are real Flutter client frames captured by
`client/integration_test/promo_test.dart`, combined with original cover art,
platform icons, a synthesized music bed and editorial motion graphics.

Usage:
    python3 promo/tools/render_promo.py --stills 2,6,12,18,24,29,40,47,54
    python3 promo/tools/render_promo.py --render 16x9
    python3 promo/tools/render_promo.py --render 9x16
    python3 promo/tools/render_promo.py --render both
"""
from __future__ import annotations

import argparse
import functools
import json
import math
import shutil
import subprocess
import sys
import time
from collections import OrderedDict
from dataclasses import dataclass
from pathlib import Path

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageEnhance, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parents[2]
RAW_DIR = ROOT / "client" / "build" / "promo_raw"
COVERS_DIR = ROOT / "client" / "build" / "promo_covers"
WEATHER_DIR = ROOT / "client" / "assets" / "weather"
ICONS_DIR = ROOT / "promo" / "build" / "icons"
AUDIO_DIR = ROOT / "promo" / "build" / "audio"
BUILD_DIR = ROOT / "promo" / "build"
OUT_DIR = ROOT / "promo" / "out"
APP_ICON = BUILD_DIR / "app_icon_512.png"

FPS = 30
DURATION = 76.0
TOTAL_FRAMES = int(round(DURATION * FPS))

# Fonts (host has these installed; see AGENTS.md / project environment).
FONT_PATHS = {
    "serif": "/home/allan/.local/share/fonts/思源宋体 CN/SourceHanSerifCN-Bold-2.otf",
    "serif_reg": "/home/allan/.local/share/fonts/思源宋体 CN/SourceHanSerifCN-Regular-1.otf",
    "sans_heavy": "/home/allan/.local/share/fonts/阿里巴巴普惠体/Alibaba-PuHuiTi-Heavy.ttf",
    "sans_bold": "/home/allan/.local/share/fonts/阿里巴巴普惠体/Alibaba-PuHuiTi-Bold.ttf",
    "sans": "/home/allan/.local/share/fonts/阿里巴巴普惠体/Alibaba-PuHuiTi-Regular.ttf",
    "sans_light": "/home/allan/.local/share/fonts/阿里巴巴普惠体/Alibaba-PuHuiTi-Light.ttf",
}

# Editorial palette.
CREAM = (247, 244, 235)
WHITE = (255, 255, 255)
MUTED = (186, 204, 204)
DIM = (148, 171, 175)
MINT = (111, 232, 201)
AMBER = (246, 184, 104)
ROSE = (255, 141, 133)
SKY = (114, 201, 255)
VIOLET = (165, 150, 255)

# Timeline (seconds).
T = {
    "A": (0.0, 4.0),
    "B": (4.0, 10.2),
    "C": (10.2, 16.4),
    "D": (16.4, 21.8),
    "E": (21.8, 24.6),
    "AI": (24.6, 30.0),
    "OUT": (30.0, 35.4),
    "VOICE": (35.4, 41.4),
    "F1": (41.4, 46.6),
    "F2": (46.6, 50.2),
    "F3": (50.2, 53.0),
    "G": (53.0, 59.8),
    "H1": (59.8, 65.8),
    "H2": (65.8, 76.0),
}

MOODS = {
    "night": dict(top="#07171E", bottom="#02080C", accents=["#27D2AD", "#E89A52", "#7B63F2"]),
    "teal": dict(top="#08222B", bottom="#030D13", accents=["#2ED9B8", "#5FC4FF", "#F1AE63"]),
    "sky": dict(top="#0C3449", bottom="#061C28", accents=["#55BBEA", "#77E5CA", "#FFC47C"]),
    "deep": dict(top="#091A19", bottom="#020807", accents=["#2AD7AB", "#E9A75C", "#2A807C"]),
    "warm": dict(top="#1C111C", bottom="#080A11", accents=["#FF9B6D", "#E9608F", "#7E6DFF"]),
    "violet": dict(top="#13152F", bottom="#060711", accents=["#7E70FF", "#4FBBEA", "#F6A56C"]),
    "sky_chapter": dict(top="#0B2C42", bottom="#061722", accents=["#55BBEA", "#77E5CA", "#FFC47C"]),
}

# (time, mood, blend duration ending at this keyframe)
MOOD_KEYS = [
    (0.0, "night", 0.0),
    (3.5, "teal", 0.7),
    (15.75, "sky_chapter", 0.8),
    (21.45, "deep", 0.5),
    (24.65, "violet", 0.6),
    (30.05, "warm", 0.6),
    (35.45, "teal", 0.6),
    (41.45, "warm", 0.6),
    (53.05, "violet", 0.6),
    (60.0, "warm", 0.6),
    (65.9, "night", 0.7),
]


def hex_rgb(value: str) -> tuple[int, int, int]:
    value = value.lstrip("#")
    return tuple(int(value[i : i + 2], 16) for i in (0, 2, 4))  # type: ignore[return-value]


def clamp(x: float, lo: float = 0.0, hi: float = 1.0) -> float:
    return lo if x < lo else hi if x > hi else x


def ramp(t: float, start: float, dur: float = 0.5) -> float:
    if dur <= 0:
        return 1.0 if t >= start else 0.0
    return clamp((t - start) / dur)


def ease_out(x: float) -> float:
    x = clamp(x)
    return 1.0 - (1.0 - x) ** 3


def ease_in_out(x: float) -> float:
    x = clamp(x)
    return x * x * (3 - 2 * x)


def smoothstep(a: float, b: float, x: float) -> float:
    if b == a:
        return 0.0 if x < a else 1.0
    return ease_in_out(clamp((x - a) / (b - a)))


def lerp(a: float, b: float, u: float) -> float:
    return a + (b - a) * u


def with_alpha(img: Image.Image, alpha: float) -> Image.Image:
    if alpha >= 0.999:
        return img
    lut = [int(i * alpha) for i in range(256)]
    out = img.copy()
    out.putalpha(out.getchannel("A").point(lut))
    return out


def paste(frame: Image.Image, sprite: Image.Image, x: float, y: float, alpha: float = 1.0) -> None:
    if alpha <= 0.002:
        return
    if alpha < 0.999:
        sprite = with_alpha(sprite, alpha)
    frame.paste(sprite, (int(round(x)), int(round(y))), sprite)


def composite_clipped(dst: Image.Image, src: Image.Image, x: float, y: float) -> None:
    """Alpha-composite ``src`` onto an RGBA layer, clipping to the layer bounds."""
    ix, iy = int(round(x)), int(round(y))
    x0, y0 = max(0, ix), max(0, iy)
    x1, y1 = min(dst.width, ix + src.width), min(dst.height, iy + src.height)
    if x1 <= x0 or y1 <= y0:
        return
    part = src.crop((x0 - ix, y0 - iy, x1 - ix, y1 - iy))
    dst.alpha_composite(part, (x0, y0))


@functools.lru_cache(maxsize=256)
def get_font(font_key: str, size: int) -> ImageFont.FreeTypeFont:
    return ImageFont.truetype(FONT_PATHS[font_key], size)


@dataclass(frozen=True)
class TextSprite:
    image: Image.Image
    width: int
    height: int
    ascent: int
    descent: int
    pad: int


@functools.lru_cache(maxsize=1024)
def _text_sprite(
    text: str,
    font_key: str,
    size: int,
    color: tuple[int, ...],
    tracking: float,
    align: str,
    line_gap: float,
    pad: int,
) -> TextSprite:
    font = get_font(font_key, size)
    ascent, descent = font.getmetrics()
    line_h = ascent + descent
    lines = text.split("\n")
    advances: list[list[float]] = []
    bases: list[list[float]] = []
    max_w = 0.0
    for line in lines:
        if tracking == 0:
            adv = [float(font.getlength(line))]
            base = adv
        else:
            base = [float(font.getlength(ch)) for ch in line]
            adv = [b + tracking for b in base[:-1]] + ([base[-1]] if base else [])
        advances.append(adv)
        bases.append(base)
        max_w = max(max_w, sum(adv))
    gap_px = int(round(size * line_gap))
    width = int(math.ceil(max_w)) + pad * 2 + 12
    height = len(lines) * line_h + max(0, len(lines) - 1) * gap_px + pad * 2
    img = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    fill = color if len(color) == 4 else (*color, 255)
    for li, line in enumerate(lines):
        adv = advances[li]
        base = bases[li]
        line_w = sum(adv)
        if align == "center":
            x = pad + (max_w - line_w) / 2
        elif align == "right":
            x = pad + (max_w - line_w)
        else:
            x = pad
        y = pad + li * (line_h + gap_px)
        if tracking == 0:
            draw.text((x, y), line, font=font, fill=fill, anchor="la")
        else:
            for ch, gw in zip(line, base):
                draw.text((x, y), ch, font=font, fill=fill, anchor="la")
                x += gw + tracking
    return TextSprite(img, width, height, ascent, descent, pad)


def text_sprite(
    text: str,
    font_key: str = "sans",
    size: int = 30,
    color: tuple[int, ...] = CREAM,
    tracking: float = 0.0,
    align: str = "left",
    line_gap: float = 0.2,
    pad: int = 8,
) -> TextSprite:
    return _text_sprite(text, font_key, size, tuple(color), float(tracking), align, float(line_gap), pad)


def draw_text(
    frame: Image.Image,
    text: str,
    x: float,
    y: float,
    font_key: str = "sans",
    size: int = 30,
    color: tuple[int, ...] = CREAM,
    tracking: float = 0.0,
    anchor: str = "lt",
    alpha: float = 1.0,
    align: str = "left",
    line_gap: float = 0.2,
    pad: int = 8,
    dy: float = 0.0,
) -> tuple[int, int]:
    """Draw text; anchor is two chars: horizontal l/m/r + vertical t/m/b."""
    if alpha <= 0.002:
        return (0, 0)
    spr = text_sprite(text, font_key, size, color, tracking, align, line_gap, pad)
    dx = x
    if anchor[0] == "m":
        dx = x - spr.width / 2
    elif anchor[0] == "r":
        dx = x - spr.width
    yy = y
    if anchor[1] == "m":
        yy = y - spr.height / 2
    elif anchor[1] == "b":
        yy = y - spr.height
    paste(frame, spr.image, dx, yy + dy, alpha)
    return spr.width, spr.height


def text_width(text_sprite_obj: TextSprite) -> float:
    return text_sprite_obj.width - text_sprite_obj.pad * 2 - 4


@functools.lru_cache(maxsize=256)
def pill_sprite(
    label: str,
    accent: str = "",
    size: int = 21,
    dark: bool = True,
    font_key: str = "sans_bold",
) -> Image.Image:
    font = get_font(font_key, size)
    tw = font.getlength(label)
    height = 50
    dot_w = 24 if accent else 0
    width = int(math.ceil(tw + 46 + dot_w))
    ss = 2
    img = Image.new("RGBA", (width * ss, height * ss), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    if dark:
        fill = (255, 255, 255, 20)
        border = (255, 255, 255, 62)
        text_color = (236, 245, 242, 245)
    else:
        fill = (7, 25, 33, 178)
        border = (255, 255, 255, 56)
        text_color = (240, 247, 245, 250)
    d.rounded_rectangle(
        (2, 2, width * ss - 2, height * ss - 2),
        radius=height * ss // 2,
        fill=fill,
        outline=border,
        width=3,
    )
    x = 23 * ss
    if accent:
        ac = hex_rgb(accent) + (255,)
        r = 5 * ss
        cy = height * ss // 2
        d.ellipse((x, cy - r, x + 2 * r, cy + r), fill=ac)
        x += dot_w * ss
    d.text((x, height * ss // 2 - 1 * ss), label, font=get_font(font_key, size * ss), fill=text_color, anchor="lm")
    return img.resize((width, height), Image.Resampling.LANCZOS)


def paste_pill(frame: Image.Image, label: str, x: float, y: float, alpha: float = 1.0, **kwargs) -> int:
    spr = pill_sprite(label, **kwargs)
    paste(frame, spr, x, y, alpha)
    return spr.width


# --------------------------------------------------------------------------- #
# Backdrop
# --------------------------------------------------------------------------- #


class Backdrop:
    def __init__(self, w: int, h: int, vertical: bool = False):
        self.w = w
        self.h = h
        self.vertical = vertical
        self.low_w = 120
        self.low_h = int(round(120 * h / w))
        self.lx, self.ly = np.meshgrid(
            np.linspace(0, 1, self.low_w, dtype=np.float32),
            np.linspace(0, 1, self.low_h, dtype=np.float32),
        )
        self.mood_colors = {
            name: [hex_rgb(c) for c in spec["accents"]] for name, spec in MOODS.items()
        }
        self.base_cache: dict[str, Image.Image] = {}
        self.vignette = self._make_vignette()
        self.grains = [self._make_grain(seed) for seed in range(5)]
        self.weather = WeatherBackdrop(w, h, vertical)
        self.horizon = self._make_horizon()
        self._sun_glow = self._make_radial_rgb(420, (255, 210, 150), 150)

    def _make_gradient(self, top: str, bottom: str) -> Image.Image:
        lw = 480
        lh = int(round(lw * self.h / self.w))
        yy, xx = np.mgrid[0:lh, 0:lw].astype(np.float32)
        x = xx / (lw - 1)
        y = yy / (lh - 1)
        u = 0.42 if self.w >= self.h else 0.35
        g = np.clip(0.78 * y + (1 - u) * x * 0.7 + 0.04 * np.sin(x * math.pi), 0, 1.15)
        c1 = np.array(hex_rgb(top), dtype=np.float32)
        c2 = np.array(hex_rgb(bottom), dtype=np.float32)
        arr = c1[None, None, :] * (1 - g[..., None]) + c2[None, None, :] * g[..., None]
        # a subtle cool glow toward the upper-right keeps the flat gradient alive
        hx, hy = 0.74, 0.18
        m = np.exp(-(((x - hx) / 0.45) ** 2 + ((y - hy) / 0.5) ** 2) * 2.0) * 0.12
        arr += np.array([70, 120, 135], dtype=np.float32)[None, None, :] * m[..., None]
        return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGB").resize(
            (self.w, self.h), Image.Resampling.BICUBIC
        )

    def base_for(self, mood: str) -> Image.Image:
        if mood not in self.base_cache:
            spec = MOODS[mood]
            self.base_cache[mood] = self._make_gradient(spec["top"], spec["bottom"])
        return self.base_cache[mood]

    def _make_vignette(self) -> Image.Image:
        lw, lh = 480, int(round(480 * self.h / self.w))
        yy, xx = np.mgrid[0:lh, 0:lw].astype(np.float32)
        nx = (xx / (lw - 1) - 0.5) * 2
        ny = (yy / (lh - 1) - 0.5) * 2
        d = np.sqrt(nx * nx * 0.86 + ny * ny * 0.92)
        v = 1.0 - 0.38 * np.clip(d - 0.32, 0, 1) ** 1.7
        arr = np.clip(v * 255, 130, 255).astype(np.uint8)
        img = Image.fromarray(arr, "L").resize((self.w, self.h), Image.Resampling.BICUBIC)
        return Image.merge("RGB", (img, img, img))

    def _make_grain(self, seed: int) -> Image.Image:
        rng = np.random.default_rng(seed)
        w, h = self.w, self.h
        # Generate at half resolution to keep memory small, then upscale nearest.
        hw, hh = w // 2, h // 2
        base = rng.integers(0, 220, (hh, hw), dtype=np.uint8)
        bright = rng.integers(0, 2, (hh, hw), dtype=np.uint8)
        alpha = np.where(base < 70, rng.integers(3, 15, (hh, hw), dtype=np.uint8), 0)
        rgb = np.where(bright[..., None] == 1, 255, 0).astype(np.uint8)
        arr = np.dstack([np.repeat(rgb, 3, axis=2), alpha[..., None]])
        img = Image.fromarray(arr, "RGBA").resize((w, h), Image.Resampling.NEAREST)
        return img

    def _make_horizon(self) -> dict[str, Image.Image]:
        # per-mood soft radial gradients at the bottom edge; built lazily
        return {}

    @staticmethod
    def _make_radial_rgb(size: int, color: tuple[int, int, int], alpha: int) -> Image.Image:
        yy, xx = np.mgrid[0:size, 0:size].astype(np.float32)
        c = (size - 1) / 2
        d = np.sqrt((xx - c) ** 2 + (yy - c) ** 2) / c
        a = np.clip(1 - d, 0, 1) ** 2 * alpha
        arr = np.zeros((size, size, 4), dtype=np.uint8)
        arr[..., 0], arr[..., 1], arr[..., 2] = color
        arr[..., 3] = a.astype(np.uint8)
        return Image.fromarray(arr, "RGBA")

    def _mood_at(self, t: float) -> tuple[str, str, float, list[tuple[int, int, int]]]:
        idx = 0
        for i, (kt, _, _) in enumerate(MOOD_KEYS):
            if t >= kt:
                idx = i
            else:
                break
        kt, mood, blend = MOOD_KEYS[idx]
        if idx == 0:
            return mood, mood, 0.0, self.mood_colors[mood]
        prev_mood = MOOD_KEYS[idx - 1][1]
        if blend <= 0:
            u = 1.0
        else:
            u = clamp((t - (kt - blend)) / blend)
        u = ease_in_out(u)
        if u >= 0.999:
            return prev_mood, mood, 1.0, self.mood_colors[mood]
        c1, c2 = self.mood_colors[prev_mood], self.mood_colors[mood]
        cols = []
        for a, b in zip(c1, c2):
            cols.append(tuple(int(round(lerp(a[k], b[k], u))) for k in range(3)))
        return prev_mood, mood, u, cols

    def generic(self, t: float) -> Image.Image:
        prev, curr, u, cols = self._mood_at(t)
        if u <= 0:
            base = self.base_for(prev)
        elif u >= 0.999:
            base = self.base_for(curr)
        else:
            base = Image.blend(self.base_for(prev), self.base_for(curr), u)
        # Low-res aurora field animated with slow, organic motion.
        acc = np.zeros((self.low_h, self.low_w, 3), dtype=np.float32)
        specs = [
            (0.0, 0.48, 0.30, 0.38, 0.34, 0.10, 0.0, 1.05),
            (0.38, 0.54, 0.32, 0.40, 0.36, 0.13, 1.9, 0.86),
            (0.72, 0.52, 0.34, 0.36, 0.34, 0.10, 3.4, 0.80),
        ]
        for i, color in enumerate(cols):
            speed, bx, by, sx, sy, amp, phase, _ = specs[i]
            cx = bx + 0.25 * math.sin(t * speed + phase)
            cy = by + 0.20 * math.cos(t * speed * 0.78 + phase * 1.4)
            wx = sx + 0.06 * math.sin(t * 0.2 + phase)
            wy = sy + 0.05 * math.cos(t * 0.17 + phase)
            m = np.exp(-(((self.lx - cx) / wx) ** 2 + ((self.ly - cy) / wy) ** 2) * 2.2)
            acc += m[..., None] * np.array(color, dtype=np.float32) * (amp * 1.45)
        # gentle top-edge sheen
        acc += (np.exp(-((self.ly - 0.0) / 0.22) ** 2) * 0.045)[..., None] * np.array([80, 125, 125], dtype=np.float32)
        aurora = Image.fromarray(np.clip(acc, 0, 255).astype(np.uint8), "RGB").resize(
            (self.w, self.h), Image.Resampling.BICUBIC
        )
        return ImageChops.screen(base, aurora)

    def _cover_base(self) -> Image.Image:
        if hasattr(self, "_cover_plate"):
            return self._cover_plate
        lw = 480
        lh = int(round(lw * self.h / self.w))
        yy, xx = np.mgrid[0:lh, 0:lw].astype(np.float32)
        x = xx / (lw - 1)
        y = yy / (lh - 1)
        # Bright sunrise-teal sky for the opening cover/home page.
        stops = [(0.0, (10, 60, 82)), (0.42, (26, 110, 128)), (0.72, (112, 178, 176)), (1.0, (242, 183, 122))]
        arr = np.zeros((lh, lw, 3), dtype=np.float32)
        for (p0, c0), (p1, c1) in zip(stops, stops[1:]):
            m = (y >= p0) & (y <= p1)
            u = np.clip((y - p0) / (p1 - p0), 0, 1)
            col0 = np.array(c0, dtype=np.float32)
            col1 = np.array(c1, dtype=np.float32)
            seg = col0[None, None, :] * (1 - u[..., None]) + col1[None, None, :] * u[..., None]
            arr = np.where(m[..., None], seg, arr)
        g = np.exp(-(((x - 0.78) / 0.32) ** 2 + ((y - 0.26) / 0.36) ** 2) * 1.7)
        arr += g[..., None] * np.array([255, 208, 140], dtype=np.float32) * 0.62
        g2 = np.exp(-(((x - 0.16) / 0.34) ** 2 + ((y - 0.62) / 0.34) ** 2) * 1.8)
        arr += g2[..., None] * np.array([111, 232, 201], dtype=np.float32) * 0.24
        g3 = np.exp(-(((x - 0.45) / 0.45) ** 2 + ((y - 1.02) / 0.30) ** 2) * 1.6)
        arr += g3[..., None] * np.array([255, 198, 142], dtype=np.float32) * 0.25
        img = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGB").resize(
            (self.w, self.h), Image.Resampling.BICUBIC
        )
        self._cover_plate = img
        return img

    def cover(self, t: float) -> Image.Image:
        base = self._cover_base().copy()
        w, h = self.w, self.h
        if not self.vertical:
            specs = [
                (0, 0.42, -0.04, 0.04, 0.58, 0.016, 0.0, 2.2),
                (2, 0.32, 0.66, 0.52, 0.46, 0.012, 1.9, 2.6),
                (4, 0.26, -0.02, 0.80, 0.34, 0.010, 3.4, 3.0),
            ]
        else:
            specs = [
                (0, 0.64, -0.10, 0.05, 0.52, 0.015, 0.0, 2.4),
                (2, 0.46, 0.58, 0.36, 0.42, 0.012, 1.9, 2.8),
                (4, 0.38, -0.02, 0.72, 0.34, 0.010, 3.4, 3.2),
            ]
        for idx, width_f, x0, y0, alpha, drift, phase, blur in specs:
            spr = self.weather.clouds[idx % len(self.weather.clouds)]
            layer = self.weather._layer(spr, int(w * width_f), alpha, 1.0, blur)
            px = x0 * w + math.sin(t * 0.35 + phase) * w * drift
            py = y0 * h + math.sin(t * 0.28 + phase * 1.4) * 8
            paste(base, layer, px, py)
        return base

    def render(self, t: float) -> Image.Image:
        a_end = T["A"][1]
        if t < a_end:
            cover = self.cover(t)
            if t <= a_end - 0.45:
                return cover
            return Image.blend(cover, self.generic(t), smoothstep(a_end - 0.45, a_end, t))
        generic = self.generic(t)
        d0, d1 = T["D"]
        # Weather chapter: an accelerated six-state time-lapse fills the frame
        # and crossfades from the shared mood backdrop.
        w_weather = smoothstep(d0 - 0.45, d0 + 0.05, t) * (1.0 - smoothstep(d1 - 0.35, d1 + 0.05, t))
        if w_weather <= 0.001:
            return generic
        sky = self.weather.timelapse(t - d0, t)
        if w_weather >= 0.999:
            return sky
        return Image.blend(generic, sky, w_weather)

    def finalize(self, frame: Image.Image, idx: int) -> Image.Image:
        out = ImageChops.multiply(frame, self.vignette)
        grain = self.grains[(idx // 2) % len(self.grains)]
        out = out.convert("RGBA")
        out.alpha_composite(grain)
        return out.convert("RGB")


# Accelerated weather time-lapse for chapter D: six states, each held under a
# second with a brief crossfade so the sky visibly changes from sun to rain,
# thunder, snow and night. Times are chapter-local seconds.
WEATHER_ORDER = ("clear_day", "cloudy_day", "rain_day", "thunder_day", "snow_day", "clear_night")
WEATHER_SWITCHES = (0.0, 1.35, 2.10, 2.85, 3.60, 4.35)
WEATHER_FADE = 0.26
WEATHER_META = {
    "clear_day": dict(label="南京 · 晴", temp="24°C", icon="#FFCF7A"),
    "cloudy_day": dict(label="南京 · 阴", temp="22°C", icon="#C2D8E0"),
    "rain_day": dict(label="南京 · 雨", temp="19°C", icon="#7CC4F4"),
    "thunder_day": dict(label="南京 · 雷雨", temp="18°C", icon="#B8A6FF"),
    "snow_day": dict(label="南京 · 雪", temp="-2°C", icon="#E2F2FA"),
    "clear_night": dict(label="南京 · 晴", temp="12°C", icon="#A8BEFF"),
}


def weather_timeline(lt: float) -> tuple[str | None, str, float]:
    """Return (previous state, current state, crossfade) at chapter-local time."""
    cur = 0
    for i, start in enumerate(WEATHER_SWITCHES):
        if lt >= start:
            cur = i
    if cur == 0:
        return None, WEATHER_ORDER[0], 0.0
    since = lt - WEATHER_SWITCHES[cur]
    if since < WEATHER_FADE:
        return WEATHER_ORDER[cur - 1], WEATHER_ORDER[cur], ease_in_out(since / WEATHER_FADE)
    return None, WEATHER_ORDER[cur], 0.0


WEATHER_LOOKS = {
    # key: (top colour, bottom colour, glow (cx, cy, colour, alpha))
    "clear_day": ("#0C395B", "#D8A06C", (0.78, 0.15, "#FFD18C", 0.55)),
    "cloudy_day": ("#173342", "#6F8389", (0.60, 0.20, "#B2C8CF", 0.22)),
    "rain_day": ("#0A1E2E", "#344E5E", (0.52, 0.28, "#6F92A7", 0.18)),
    "thunder_day": ("#060E1D", "#242F46", (0.56, 0.24, "#7B6DE2", 0.26)),
    "snow_day": ("#173349", "#9BB7C7", (0.50, 0.18, "#E2F0F6", 0.24)),
    "clear_night": ("#030B1B", "#122B47", (0.74, 0.20, "#587AE0", 0.30)),
}

# Cloud drift speeds are fractions of the frame width per second, tuned for a
# fast time-lapse feel (roughly 50-220 px/s on the 1920 px master).
WEATHER_CLOUD_SETS = {
    "clear_day": dict(n=2, widths=[0.34, 0.23], ys=[0.015, 0.16], alphas=[0.50, 0.36], speed=0.060, bright=1.0, blur=1.5),
    "cloudy_day": dict(n=5, widths=[0.46, 0.38, 0.34, 0.50, 0.30], ys=[0.0, 0.11, 0.20, 0.05, 0.27], alphas=[0.84, 0.76, 0.70, 0.62, 0.56], speed=0.085, bright=0.86, blur=0.6),
    "rain_day": dict(n=5, widths=[0.50, 0.42, 0.38, 0.54, 0.32], ys=[-0.01, 0.10, 0.21, 0.04, 0.25], alphas=[0.90, 0.84, 0.80, 0.74, 0.70], speed=0.100, bright=0.62, blur=0.6),
    "thunder_day": dict(n=5, widths=[0.52, 0.44, 0.38, 0.56, 0.34], ys=[-0.02, 0.08, 0.20, 0.03, 0.24], alphas=[0.92, 0.88, 0.82, 0.78, 0.72], speed=0.115, bright=0.48, blur=0.8),
    "snow_day": dict(n=4, widths=[0.42, 0.36, 0.46, 0.30], ys=[0.0, 0.12, 0.20, 0.04], alphas=[0.80, 0.72, 0.68, 0.60], speed=0.075, bright=0.92, blur=1.0),
    "clear_night": dict(n=2, widths=[0.38, 0.24], ys=[0.02, 0.20], alphas=[0.24, 0.16], speed=0.045, bright=0.32, blur=2.0),
}


class WeatherBackdrop:
    """Full-bleed, accelerated weather backdrops for the weather time-lapse.

    Uses the client's own cloud/sun/bokeh artwork plus procedural rain, snow,
    stars, moon and lightning. Each call renders one weather state at global
    time ``t`` with time-lapse speeds (clouds drift about 50-220 px/s, rain and
    snow fall quickly) so six states can sweep through the 5.4 s chapter.
    """

    def __init__(self, w: int, h: int, vertical: bool):
        self.w = w
        self.h = h
        self.vertical = vertical
        self._bases: dict[str, Image.Image] = {}
        self._layers: dict[tuple, Image.Image] = {}
        cloud_files = ["cloud-1.webp", "cloud-3.webp", "cloud-2.webp", "cloud-4.webp", "cloud-6.webp"]
        self.clouds = [Image.open(WEATHER_DIR / f).convert("RGBA") for f in cloud_files]
        self.sun = Image.open(WEATHER_DIR / "sun.webp").convert("RGBA")
        self.bokeh = [
            Image.open(WEATHER_DIR / f).convert("RGBA")
            for f in ["bokeh-3.webp", "bokeh-5.webp", "bokeh-8.webp", "bokeh-11.webp", "bokeh-4.webp"]
        ]
        self.sun_size = 480 if vertical else 560
        rng = np.random.default_rng(20270101)
        self.stars = [
            (float(rng.random()), float(rng.random() * 0.72), float(rng.uniform(0.9, 2.4)), float(rng.uniform(0, 6.28)))
            for _ in range(150)
        ]
        # Falling speeds are in 1080p pixels per second so rain and snow keep a
        # coherent streak from frame to frame on both aspect ratios.
        self.rain_seeds = [
            (float(rng.random()), float(rng.random()), float(rng.uniform(760, 1280)), float(rng.uniform(26, 68)),
             float(rng.uniform(55, 140)), 1 if rng.random() < 0.62 else 2)
            for _ in range(220)
        ]
        self.snow_seeds = [
            (float(rng.random()), float(rng.random()), float(rng.uniform(260, 480)), float(rng.uniform(2.2, 5.4)),
             float(rng.uniform(0, 6.28)), float(rng.uniform(140, 240)), float(rng.uniform(10, 34)))
            for _ in range(170)
        ]

    def _base(self, state: str) -> Image.Image:
        if state in self._bases:
            return self._bases[state]
        top, bottom, glow = WEATHER_LOOKS[state]
        lw = 480
        lh = int(round(lw * self.h / self.w))
        yy, xx = np.mgrid[0:lh, 0:lw].astype(np.float32)
        x = xx / (lw - 1)
        y = yy / (lh - 1)
        c1 = np.array(hex_rgb(top), dtype=np.float32)
        c2 = np.array(hex_rgb(bottom), dtype=np.float32)
        g = np.clip(y, 0, 1) ** 0.92
        arr = c1[None, None, :] * (1 - g[..., None]) + c2[None, None, :] * g[..., None]
        gx, gy, gc, ga = glow
        m = np.exp(-(((x - gx) / 0.36) ** 2 + ((y - gy) / 0.38) ** 2) * 1.7)
        arr += m[..., None] * np.array(hex_rgb(gc), dtype=np.float32) * ga * 0.62
        img = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGB").resize(
            (self.w, self.h), Image.Resampling.BICUBIC
        )
        self._bases[state] = img
        return img

    def _layer(self, sprite: Image.Image, width: int, alpha: float, brightness: float = 1.0, blur: float = 0.0) -> Image.Image:
        key = (id(sprite), int(width), round(alpha, 2), round(brightness, 2), round(blur, 1))
        cached = self._layers.get(key)
        if cached is not None:
            return cached
        w = max(1, int(width))
        h = max(1, int(round(sprite.height * w / sprite.width)))
        out = sprite.resize((w, h), Image.Resampling.LANCZOS)
        if abs(brightness - 1.0) > 0.01:
            out = ImageEnhance.Brightness(out).enhance(brightness)
        if alpha < 0.999:
            out = with_alpha(out, alpha)
        if blur > 0.15:
            out = out.filter(ImageFilter.GaussianBlur(blur))
        self._layers[key] = out
        return out

    def _draw_clouds(self, frame: Image.Image, state: str, t: float) -> None:
        cfg = WEATHER_CLOUD_SETS[state]
        w, h = self.w, self.h
        for i in range(cfg["n"]):
            sprite = self.clouds[i % len(self.clouds)]
            cw = int(w * cfg["widths"][i])
            layer = self._layer(sprite, cw, cfg["alphas"][i], cfg["bright"], cfg["blur"])
            span = w + layer.width
            x = ((t * cfg["speed"] * w + w * (0.14 + 0.19 * i)) % span) - layer.width * 0.5
            y = h * cfg["ys"][i] + 9 * math.sin(t * 2.1 + i * 1.3)
            paste(frame, layer, x, y)

    def _draw_bokeh(self, frame: Image.Image, t: float, night: bool = False) -> None:
        w, h = self.w, self.h
        for i, sprite in enumerate(self.bokeh):
            bx = w * (0.12 + 0.19 * i + 0.035 * math.sin(t * 1.3 + i * 1.7))
            by = h * ((0.50 if self.vertical else 0.30) + 0.10 * math.sin(t * 1.1 + i * 2.1) + 0.05 * i)
            size = int((84 + 34 * ((i * 3) % 4)) * (1.1 if self.vertical else 1.0))
            layer = self._layer(sprite, size, 0.20 if night else 0.24, 1.0, 2.5)
            paste(frame, layer, bx, by)

    def _draw_sun(self, frame: Image.Image) -> None:
        w, h = self.w, self.h
        sun = self.sun.resize((self.sun_size, self.sun_size), Image.Resampling.LANCZOS)
        cx = w * (0.70 if self.vertical else 0.79)
        cy = h * (0.13 if self.vertical else 0.16)
        halo = self._layer(self.sun, self.sun_size, 0.55, 1.0, 34.0)
        paste(frame, halo, cx - self.sun_size / 2, cy - self.sun_size / 2)
        paste(frame, sun, cx - self.sun_size / 2, cy - self.sun_size / 2, 0.96)

    def _draw_moon(self, frame: Image.Image) -> None:
        w, h = self.w, self.h
        cx = w * (0.68 if self.vertical else 0.78)
        cy = h * (0.12 if self.vertical else 0.15)
        r = int(min(w, h) * 0.085)
        glow = glow_sprite(int(r * 2.9), (255, 228, 172), 95)
        paste(frame, glow, cx - glow.width / 2, cy - glow.height / 2)
        layer = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=(255, 243, 208, 255))
        d.ellipse((cx - r * 1.38, cy - r * 1.30, cx + r * 0.76, cy + r * 0.84), fill=(0, 0, 0, 0))
        frame.paste(layer, (0, 0), layer)

    def _draw_stars(self, frame: Image.Image, t: float) -> None:
        w, h = self.w, self.h
        layer = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        for sx, sy, r, phase in self.stars:
            a = int(105 + 110 * (0.5 + 0.5 * math.sin(t * 3.2 + phase)))
            x, y = sx * w, sy * h
            d.ellipse((x - r, y - r, x + r, y + r), fill=(248, 244, 228, max(45, min(235, a))))
        frame.paste(layer, (0, 0), layer)

    def _draw_rain(self, frame: Image.Image, t: float, heavy: bool = False) -> None:
        w, h = self.w, self.h
        layer = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        for sx, sy, speed, length, alpha, width in self.rain_seeds:
            y = ((sy + t * speed / 1080.0) % 1.16 - 0.08) * h
            x = ((sx * w + y * 0.26) % (w + length * 0.3)) - length * 0.15
            ln = length * (1.2 if heavy else 1.0)
            d.line((x, y, x - ln * 0.27, y + ln), fill=(198, 226, 248, int(min(230, alpha * (1.15 if heavy else 1.0)))), width=width)
        frame.paste(layer, (0, 0), layer)

    def _draw_snow(self, frame: Image.Image, t: float) -> None:
        w, h = self.w, self.h
        layer = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        for sx, sy, speed, r, phase, alpha, drift in self.snow_seeds:
            y = ((sy + t * speed / 1080.0) % 1.10 - 0.05) * h
            x = (sx * w + drift * math.sin(t * 1.5 + phase)) % w
            d.ellipse((x - r, y - r, x + r, y + r), fill=(248, 252, 255, int(alpha)))
        frame.paste(layer, (0, 0), layer)

    def _draw_lightning(self, frame: Image.Image, t: float) -> None:
        w, h = self.w, self.h
        period = 0.42
        ph = (t % period) / period
        flash = (
            math.exp(-((ph - 0.10) / 0.045) ** 2)
            + 0.8 * math.exp(-((ph - 0.26) / 0.035) ** 2)
            + 0.45 * math.exp(-((ph - 0.48) / 0.05) ** 2)
        )
        if flash < 0.06:
            return
        wash = Image.new("RGBA", (w, h), (196, 208, 255, int(min(90, flash * 68))))
        frame.paste(wash, (0, 0), wash)
        if flash < 0.3:
            return
        cycle = int(t / period)
        jitter = ((cycle * 37) % 11) - 5
        pts = [(0.68, 0.0), (0.64, 0.15), (0.69, 0.22), (0.60, 0.37), (0.66, 0.44), (0.56, 0.64), (0.60, 0.73)]
        coords = [(int(w * (x + jitter * 0.004)), int(h * y)) for x, y in pts]
        layer = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        d.line(coords, fill=(238, 243, 255, int(min(255, 150 + flash * 105))), width=7 if self.vertical else 6, joint="curve")
        d.line([coords[2], (int(coords[2][0] - w * 0.07), int(coords[2][1] + h * 0.10)),
                (int(coords[2][0] - w * 0.03), int(coords[2][1] + h * 0.17))],
               fill=(222, 232, 255, 185), width=3, joint="curve")
        frame.paste(layer, (0, 0), layer)

    def timelapse(self, lt: float, t: float) -> Image.Image:
        """Accelerated multi-state weather frame for chapter-local time ``lt``."""
        prev, cur, u = weather_timeline(lt)
        cur_img = self.render(cur, t)
        if prev is None or u <= 0.002:
            return cur_img
        return Image.blend(self.render(prev, t), cur_img, u)

    def render(self, state: str, t: float) -> Image.Image:
        frame = self._base(state).copy()
        if state == "clear_night":
            self._draw_stars(frame, t)
            self._draw_moon(frame)
        elif state == "clear_day":
            self._draw_sun(frame)
        self._draw_clouds(frame, state, t)
        if state in ("clear_day", "clear_night"):
            self._draw_bokeh(frame, t, night=state == "clear_night")
        if state == "rain_day":
            self._draw_rain(frame, t)
        elif state == "thunder_day":
            self._draw_rain(frame, t, heavy=True)
            self._draw_lightning(frame, t)
        elif state == "snow_day":
            self._draw_snow(frame, t)
        return frame


# --------------------------------------------------------------------------- #
# In-window client weather animation
# --------------------------------------------------------------------------- #

# Mirrors the client's WeatherScene layout so the software window shows its
# own animated weather layer, not a still screenshot: same cloud sheets, sun,
# bokeh, rain, snow, stars, moon and lightning, sped up to match the chapter.
# (x, y, scale, speed, alpha, sheet, flip)
UI_CLOUD_SETS = {
    "clear_day": [
        (0.06, 0.52, 0.30, 0.180, 0.40, 0, False),
        (0.62, 0.70, 0.22, 0.150, 0.28, 3, False),
    ],
    "cloudy_day": [
        (0.00, 0.07, 0.46, 0.240, 0.80, 0, False),
        (0.34, 0.24, 0.40, 0.205, 0.70, 1, True),
        (0.68, 0.42, 0.34, 0.175, 0.58, 3, False),
        (0.16, 0.58, 0.28, 0.145, 0.42, 5, True),
    ],
    "rain_day": [
        (0.00, 0.03, 0.50, 0.260, 0.86, 0, False),
        (0.30, 0.17, 0.42, 0.220, 0.76, 2, True),
        (0.62, 0.31, 0.36, 0.190, 0.66, 4, False),
        (0.10, 0.45, 0.30, 0.160, 0.48, 1, True),
    ],
    "thunder_day": [
        (0.00, 0.03, 0.50, 0.260, 0.86, 0, False),
        (0.30, 0.17, 0.42, 0.220, 0.76, 2, True),
        (0.62, 0.31, 0.36, 0.190, 0.66, 4, False),
        (0.10, 0.45, 0.30, 0.160, 0.48, 1, True),
    ],
    "snow_day": [
        (0.02, 0.11, 0.38, 0.200, 0.66, 0, False),
        (0.48, 0.31, 0.32, 0.170, 0.54, 2, True),
        (0.78, 0.52, 0.26, 0.140, 0.40, 5, False),
    ],
    "clear_night": [
        (0.08, 0.30, 0.34, 0.160, 0.36, 0, False),
        (0.62, 0.58, 0.26, 0.130, 0.28, 3, True),
    ],
}
UI_CLOUD_TINTS = {
    "clear_day": ((255, 255, 255), 1.0),
    "cloudy_day": ((214, 227, 242), 0.95),
    "rain_day": ((168, 189, 212), 0.95),
    "thunder_day": ((158, 180, 206), 0.95),
    "snow_day": ((255, 255, 255), 0.95),
    "clear_night": ((206, 220, 242), 0.72),
}


class WindowWeatherAnimator:
    """Draws the client's animated weather inside the captured app window."""

    def __init__(self, weather: WeatherBackdrop):
        self.weather = weather
        self._cloud_cache: dict[tuple, Image.Image] = {}
        self._band_masks: dict[int, Image.Image] = {}
        rng = np.random.default_rng(20270101)
        self.rain = [
            (float(rng.random()), float(rng.random()), float(rng.uniform(0.55, 1.20)), float(rng.uniform(0.55, 1.30)))
            for _ in range(84)
        ]
        self.snow = [
            (float(rng.random()), float(rng.random()), float(rng.uniform(0.50, 1.10)),
             float(rng.uniform(0, 6.28)), float(rng.uniform(0.0018, 0.0048)))
            for _ in range(64)
        ]
        self.stars = [
            (float(rng.random()), float(rng.random() * 0.60), float(rng.uniform(0.8, 2.2)), float(rng.uniform(0, 6.28)))
            for _ in range(42)
        ]
        self.drops = [
            (0.045 if i % 2 == 0 else 0.955, float(rng.random()), float(rng.uniform(0.30, 0.55)),
             float(rng.uniform(2.0, 4.2)), float(rng.uniform(0, 6.28)))
            for i in range(10)
        ]

    def _cloud(self, sheet: int, width: int, tint: tuple[int, int, int], alpha: float, flip: bool) -> Image.Image:
        key = (sheet, width, tint, round(alpha, 2), flip)
        cached = self._cloud_cache.get(key)
        if cached is not None:
            return cached
        spr = self.weather.clouds[sheet % len(self.weather.clouds)]
        h = max(1, int(round(spr.height * width / spr.width)))
        img = spr.resize((width, h), Image.Resampling.LANCZOS)
        if flip:
            img = img.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
        mask = img.getchannel("A").point(lambda v: int(v * alpha))
        out = Image.new("RGBA", img.size, tint + (0,))
        out.putalpha(mask)
        if len(self._cloud_cache) > 96:
            self._cloud_cache.clear()
        self._cloud_cache[key] = out
        return out

    def _band_mask(self, h: int, w: int) -> Image.Image:
        cached = self._band_masks.get(h)
        if cached is not None:
            return cached
        yy = np.linspace(0, 1, h, dtype=np.float32)[:, None]
        fade = 1.0 - np.clip((yy - 0.72) / 0.28, 0, 1)
        mask = np.repeat(np.clip(fade * 255, 0, 255).astype(np.uint8), w, axis=1)
        img = Image.fromarray(mask, "L")
        self._band_masks[h] = img
        return img

    def _draw_sun(self, layer: Image.Image, w: int, h: int, t: float) -> None:
        shortest = min(w, h)
        cx, cy = w * 0.78, h * 0.16
        size = int(shortest * 0.66)
        halo = glow_sprite(int(size * 0.72), (255, 236, 190), 115)
        composite_clipped(layer, halo, cx - halo.width / 2, cy - halo.height / 2)
        sun = self.weather._layer(self.weather.sun, size, 0.96, 1.0, 0.0)
        composite_clipped(layer, sun, cx - sun.width / 2, cy - sun.height / 2)
        # drifting lens-flare ghosts from the sun toward the lower-left
        for i, (at, size_f, sheet) in enumerate(((0.24, 0.050, 0), (0.48, 0.040, 2), (0.72, 0.070, 4))):
            p = w * 0.03 + 40 * math.sin(t * 0.8 + i * 1.7)
            gx = cx - w * 0.50 * at
            gy = cy + h * 0.55 * at + p * 0.15
            pulse = 0.55 + 0.45 * math.sin(t * 4.0 + i * 1.5)
            gsize = int(shortest * size_f)
            ghost = self.weather._layer(self.weather.bokeh[sheet % len(self.weather.bokeh)], gsize, 0.12 + 0.16 * pulse, 1.0, 1.2)
            composite_clipped(layer, ghost, gx - ghost.width / 2, gy - ghost.height / 2)

    def _draw_moon(self, layer: Image.Image, w: int, h: int) -> None:
        shortest = min(w, h)
        cx, cy = w * 0.78, h * 0.16
        radius = int(shortest * 0.085)
        halo = glow_sprite(int(radius * 2.6), (220, 235, 255), 95)
        composite_clipped(layer, halo, cx - halo.width / 2, cy - halo.height / 2)
        sz = radius * 4
        moon = Image.new("L", (sz, sz), 0)
        md = ImageDraw.Draw(moon)
        c = sz / 2
        md.ellipse((c - radius, c - radius, c + radius, c + radius), fill=255)
        md.ellipse((c - radius + radius * 0.50, c - radius - radius * 0.18,
                    c + radius + radius * 0.50, c + radius - radius * 0.18), fill=0)
        color = Image.new("RGBA", moon.size, (245, 250, 255, 235))
        color.putalpha(moon.point(lambda v: int(v * 235 / 255)))
        composite_clipped(layer, color, cx - sz / 2, cy - sz / 2)

    def _draw_stars(self, layer: Image.Image, w: int, h: int, t: float) -> None:
        d = ImageDraw.Draw(layer)
        for sx, sy, r, phase in self.stars:
            a = int(120 + 110 * (0.5 + 0.5 * math.sin(t * 6.0 + phase)))
            x, y = sx * w, sy * h
            rr = r * 0.9
            d.ellipse((x - rr, y - rr, x + rr, y + rr), fill=(250, 248, 235, max(50, min(235, a))))

    def _draw_rain(self, layer: Image.Image, w: int, h: int, t: float) -> None:
        d = ImageDraw.Draw(layer)
        shortest = min(w, h)
        width = max(1, int(round(shortest * 0.0022)))
        for sx, sy, speed, alpha in self.rain:
            fall = (sy + t * speed) % 1.0
            y = fall * (h * 1.12) - h * 0.06
            x = sx * w * 1.08 - w * 0.04 + fall * w * 0.08
            length = shortest * (0.020 + alpha * 0.030)
            d.line((x, y, x - length * 0.17, y + length), fill=(204, 228, 248, int(255 * alpha * 0.85)), width=width)
        for side, speed, r0, phase, _seed in self.drops:
            r = r0
            travel = ((phase / 6.28) + t * speed) % 1.0
            x = side * w
            y = 12 + travel * (h - 32)
            tail = 10 + r * 6
            d.line((x, max(4, y - tail), x, y), fill=(224, 240, 252, 90), width=max(1, int(r * 0.8)))
            d.ellipse((x - r, y - r, x + r, y + r), fill=(228, 242, 254, 165))
            d.ellipse((x - r * 0.45, y - r * 0.45, x + r * 0.45, y + r * 0.45), fill=(255, 255, 255, 205))

    def _draw_snow(self, layer: Image.Image, w: int, h: int, t: float) -> None:
        d = ImageDraw.Draw(layer)
        shortest = min(w, h)
        for sx, sy, speed, phase, rad in self.snow:
            fall = (sy + t * speed) % 1.0
            x = sx * w + math.sin(t * 3.0 + phase) * w * 0.016
            y = fall * (h * 1.05) - h * 0.03
            r = rad * shortest * 1.15
            d.ellipse((x - r * 2.1, y - r * 2.1, x + r * 2.1, y + r * 2.1), fill=(255, 255, 255, 62))
            d.ellipse((x - r, y - r, x + r, y + r), fill=(255, 255, 255, 232))

    def _draw_lightning(self, layer: Image.Image, w: int, h: int, t: float) -> None:
        period = 0.46
        ph = (t % period) / period
        flash = (
            math.exp(-((ph - 0.08) / 0.04) ** 2)
            + 0.75 * math.exp(-((ph - 0.24) / 0.035) ** 2)
            + 0.4 * math.exp(-((ph - 0.44) / 0.045) ** 2)
        )
        if flash < 0.05:
            return
        wash = Image.new("RGBA", (w, h), (255, 255, 255, int(min(52, flash * 44))))
        layer.alpha_composite(wash)
        if flash < 0.25:
            return
        cycle = int(t / period)
        jitter = ((cycle * 29) % 9) - 4
        pts = [(0.61, 0.04), (0.575, 0.12), (0.615, 0.135), (0.555, 0.25), (0.59, 0.28), (0.54, 0.40)]
        coords = [(w * (px + jitter * 0.004), h * py) for px, py in pts]
        glow_w = max(5, int(min(w, h) * 0.010))
        core_w = max(2, int(min(w, h) * 0.0032))
        overlay = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        od = ImageDraw.Draw(overlay)
        od.line(coords, fill=(255, 249, 217, int(90 * flash)), width=glow_w, joint="curve")
        od.line(coords, fill=(255, 252, 236, int(235 * flash)), width=core_w, joint="curve")
        layer.alpha_composite(overlay)

    def render(self, state: str, t: float, w: int, h: int) -> Image.Image:
        band = state in ("clear_day", "cloudy_day", "clear_night")
        lh = int(round(h * 0.34)) if band else h
        layer = Image.new("RGBA", (w, lh), (0, 0, 0, 0))
        if state == "clear_day":
            self._draw_sun(layer, w, lh, t)
        elif state == "clear_night":
            self._draw_stars(layer, w, lh, t)
            self._draw_moon(layer, w, lh)
        tint, alpha_scale = UI_CLOUD_TINTS[state]
        for i, (cx0, cy0, scale, speed, alpha, sheet, flip) in enumerate(UI_CLOUD_SETS[state]):
            width = int(lh * 1.9 * scale)
            img = self._cloud(sheet, width, tint, min(1.0, alpha * alpha_scale), flip)
            travel = (cx0 + t * speed * 0.85) % 1.0
            x = -img.width * 0.5 + travel * (w + img.width)
            y = cy0 * lh - img.height * 0.5
            composite_clipped(layer, img, x, y)
        if state in ("rain_day", "thunder_day"):
            self._draw_rain(layer, w, lh, t)
            if state == "thunder_day":
                self._draw_lightning(layer, w, lh, t)
        elif state == "snow_day":
            self._draw_snow(layer, w, lh, t)
        if band:
            mask = self._band_mask(lh, w)
            alpha = ImageChops.multiply(layer.getchannel("A"), mask)
            layer.putalpha(alpha)
            # Pad the top weather band to the full window size so it can be
            # blended with the full-window states during a weather crossfade.
            full = Image.new("RGBA", (w, h), (0, 0, 0, 0))
            full.alpha_composite(layer, (0, 0))
            return full
        return layer


# --------------------------------------------------------------------------- #
# UI sources and frames
# --------------------------------------------------------------------------- #


class Sequence:
    def __init__(self, folder: Path):
        self.folder = folder
        meta = json.loads((folder / "meta.json").read_text())
        self.w = int(meta["width"])
        self.h = int(meta["height"])
        self.frames = int(meta["frames"])
        self.marks: dict[str, int] = {k: int(v) for k, v in meta.get("marks", {}).items()}
        self._cache: OrderedDict[int, Image.Image] = OrderedDict()

    def get(self, idx: int) -> Image.Image:
        idx = max(0, min(self.frames - 1, int(idx)))
        if idx in self._cache:
            self._cache.move_to_end(idx)
            return self._cache[idx]
        img = Image.frombytes("RGBA", (self.w, self.h), (self.folder / f"{idx:05d}.rgba").read_bytes())
        self._cache[idx] = img
        while len(self._cache) > 8:
            self._cache.popitem(last=False)
        return img


def rounded_mask(w: int, h: int, radius: int, ss: int = 4) -> Image.Image:
    m = Image.new("L", (w * ss, h * ss), 0)
    d = ImageDraw.Draw(m)
    d.rounded_rectangle((0, 0, w * ss - 1, h * ss - 1), radius=radius * ss, fill=255)
    return m.resize((w, h), Image.Resampling.LANCZOS)


def shadow_plate(w: int, h: int, radius: int, blur: int, spread: int, alpha: int, dy: int = 0) -> tuple[Image.Image, int, int]:
    pad = blur * 3 + 24
    img = Image.new("RGBA", (w + pad * 2, h + pad * 2), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.rounded_rectangle(
        (pad - spread, pad - spread + dy, pad + w + spread, pad + h + spread + dy),
        radius=max(0, radius + spread),
        fill=(0, 0, 0, alpha),
    )
    img = img.filter(ImageFilter.GaussianBlur(blur))
    return img, pad, pad


class DesktopWindow:
    """A frameless desktop-client surface.

    The real client window is borderless, so the promo shows the captured
    client pixels exactly as they are: no title bar, traffic lights, outline or
    rounded chrome. Only a soft drop shadow lifts the surface off the backdrop.
    """

    def __init__(self, seq: Sequence, content_w: int, title: str = "", accent: str = "", radius: int = 0, titlebar: int = 0):
        self.seq = seq
        self.cw = content_w
        self.ch = int(round(content_w * seq.h / seq.w))
        self.th = 0
        self.ow = self.cw
        self.oh = self.ch
        self.shadow, self.spad, _ = shadow_plate(self.ow, self.oh, 4, blur=52, spread=-8, alpha=188, dy=30)
        self.shadow_tight, self.tpad, _ = shadow_plate(self.ow, self.oh, 2, blur=14, spread=-2, alpha=108, dy=10)

    def render(
        self,
        frame: Image.Image,
        idx: int,
        x: float,
        y: float,
        alpha: float = 1.0,
        crop: tuple[int, int, int, int] | None = None,
        blend_idx: int | None = None,
        blend: float = 0.0,
    ) -> None:
        if alpha <= 0.002:
            return
        src = self.seq.get(idx)
        if blend_idx is not None and blend > 0.002:
            src = Image.blend(src, self.seq.get(blend_idx), clamp(blend))
        if crop is not None:
            src = src.crop(crop)
        content = src.resize((self.cw, self.ch), Image.Resampling.LANCZOS).convert("RGBA")
        if alpha < 0.999:
            content = with_alpha(content, alpha)
        # soft shadows only — no title bar, no border, no rounded mask
        paste(frame, self.shadow, x - self.spad, y - self.spad + 6, alpha)
        paste(frame, self.shadow_tight, x - self.tpad, y - self.tpad + 2, alpha)
        frame.paste(content, (int(round(x)), int(round(y))), content)


class CropTile:
    def __init__(self, seq: Sequence, crop: tuple[int, int, int, int], out_size: int, radius: int = 30, border: bool = True):
        self.seq = seq
        self.crop = crop
        self.size = out_size
        self.radius = radius
        self.mask = rounded_mask(out_size, out_size, radius)
        self.shadow, self.spad, _ = shadow_plate(out_size, out_size, radius, blur=46, spread=-4, alpha=190, dy=28)
        self.border = None
        if border:
            ss = 2
            b = Image.new("RGBA", (out_size * ss, out_size * ss), (0, 0, 0, 0))
            d = ImageDraw.Draw(b)
            d.rounded_rectangle((3, 3, out_size * ss - 4, out_size * ss - 4), radius=radius * ss, outline=(255, 255, 255, 62), width=4)
            self.border = b.resize((out_size, out_size), Image.Resampling.LANCZOS)

    def render(self, frame: Image.Image, idx: int, x: float, y: float, alpha: float = 1.0, zoom: float = 1.0) -> None:
        if alpha <= 0.002:
            return
        src = self.seq.get(idx)
        x0, y0, x1, y1 = self.crop
        if zoom > 1.0001:
            cw, ch = (x1 - x0), (y1 - y0)
            ix = cw * (1 - 1 / zoom) / 2
            iy = ch * (1 - 1 / zoom) / 2
            x0, y0, x1, y1 = x0 + ix, y0 + iy, x1 - ix, y1 - iy
        img = src.crop((int(round(x0)), int(round(y0)), int(round(x1)), int(round(y1))))
        img = img.resize((self.size, self.size), Image.Resampling.LANCZOS).convert("RGB").convert("RGBA")
        img.putalpha(self.mask)
        if self.border is not None:
            img = Image.alpha_composite(img, self.border)
        if alpha < 0.999:
            img = with_alpha(img, alpha)
        paste(frame, self.shadow, x - self.spad, y - self.spad, alpha)
        frame.paste(img, (int(round(x)), int(round(y))), img)


class Phone:
    def __init__(self, seq: Sequence, screen_w: int = 408, bezel: int = 12, radius_outer: int = 60):
        self.seq = seq
        self.sw = screen_w
        self.sh = int(round(screen_w * seq.h / seq.w))
        self.bezel = bezel
        self.ow = self.sw + bezel * 2
        self.oh = self.sh + bezel * 2
        self.r_out = radius_outer
        self.r_in = radius_outer - bezel
        self.screen_mask = rounded_mask(self.sw, self.sh, self.r_in)
        self.outer_mask = rounded_mask(self.ow, self.oh, self.r_out)
        self.shadow, self.spad, _ = shadow_plate(self.ow, self.oh, self.r_out, blur=44, spread=-4, alpha=200, dy=28)
        self.body = self._make_body()

    def _make_body(self) -> Image.Image:
        ss = 2
        w, h = self.ow * ss, self.oh * ss
        img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        d = ImageDraw.Draw(img)
        r = self.r_out * ss
        # Outer metal rim
        d.rounded_rectangle((0, 0, w - 1, h - 1), radius=r, fill=(116, 134, 138, 255))
        # Inner dark glass body
        rim = 3 * ss
        d.rounded_rectangle((rim, rim, w - 1 - rim, h - 1 - rim), radius=r - rim, fill=(10, 17, 22, 255))
        # tiny inner bevel highlight
        d.rounded_rectangle((rim + 2 * ss, rim + 2 * ss, w - 1 - rim - 2 * ss, h - 1 - rim - 2 * ss), radius=r - rim - 2 * ss, outline=(255, 255, 255, 26), width=2 * ss)
        # side buttons
        d.rounded_rectangle((w - 2 * ss, h * 0.24, w + 2 * ss, h * 0.34), radius=3 * ss, fill=(150, 168, 172, 255))
        d.rounded_rectangle((-2 * ss, h * 0.18, 2 * ss, h * 0.27), radius=3 * ss, fill=(150, 168, 172, 255))
        d.rounded_rectangle((-2 * ss, h * 0.30, 2 * ss, h * 0.39), radius=3 * ss, fill=(150, 168, 172, 255))
        body = img.resize((self.ow, self.oh), Image.Resampling.LANCZOS)
        body.putalpha(self.outer_mask)
        return body

    def render(self, frame: Image.Image, idx: int, x: float, y: float, alpha: float = 1.0) -> None:
        if alpha <= 0.002:
            return
        content = self.seq.get(idx).resize((self.sw, self.sh), Image.Resampling.LANCZOS).convert("RGB").convert("RGBA")
        content.putalpha(self.screen_mask)
        outer = self.body.copy()
        outer.paste(content, (self.bezel, self.bezel))
        if alpha < 0.999:
            outer = with_alpha(outer, alpha)
        paste(frame, self.shadow, x - self.spad, y - self.spad, alpha)
        frame.paste(outer, (int(round(x)), int(round(y))), outer)


@functools.lru_cache(maxsize=128)
def glow_sprite(radius: int, color: tuple[int, int, int], alpha: int = 150) -> Image.Image:
    size = 256
    yy, xx = np.mgrid[0:size, 0:size].astype(np.float32)
    c = (size - 1) / 2
    d = np.sqrt((xx - c) ** 2 + (yy - c) ** 2) / c
    a = np.clip(1 - d, 0, 1) ** 2.2 * alpha
    arr = np.zeros((size, size, 4), dtype=np.uint8)
    arr[..., 0], arr[..., 1], arr[..., 2] = color
    arr[..., 3] = a.astype(np.uint8)
    return Image.fromarray(arr, "RGBA").resize((radius * 2, radius * 2), Image.Resampling.BICUBIC)


def paste_glow(frame: Image.Image, cx: float, cy: float, radius: int, color: tuple[int, int, int], alpha: int = 150) -> None:
    spr = glow_sprite(radius, color, alpha)
    frame.paste(spr, (int(cx - radius), int(cy - radius)), spr)


# --------------------------------------------------------------------------- #
# Promo-only editorial cards
# --------------------------------------------------------------------------- #


@functools.lru_cache(maxsize=16)
def _load_icon(key: str) -> Image.Image:
    return Image.open(ICONS_DIR / f"{key}.png").convert("RGBA")


@functools.lru_cache(maxsize=32)
def cover_sprite(name: str, size: int, radius: int = 24) -> Image.Image:
    """Rounded album cover with a fine glass edge, used in vertical layouts."""
    src = Image.open(COVERS_DIR / name).convert("RGB").resize((size, size), Image.Resampling.LANCZOS).convert("RGBA")
    src.putalpha(rounded_mask(size, size, radius))
    ss = 2
    bd = Image.new("RGBA", (size * ss, size * ss), (0, 0, 0, 0))
    d = ImageDraw.Draw(bd)
    d.rounded_rectangle((3, 3, size * ss - 4, size * ss - 4), radius=radius * ss, outline=(255, 255, 255, 82), width=4)
    return Image.alpha_composite(src, bd.resize((size, size), Image.Resampling.LANCZOS))


@functools.lru_cache(maxsize=32)
def platform_card_sprite(
    key: str,
    name: str,
    desc: str,
    badge: str,
    accent: str,
    w: int,
    h: int,
    layout: str = "tall",
) -> Image.Image:
    ss = 2
    W, H = w * ss, h * ss
    radius = 28 * ss
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.rounded_rectangle((2, 2, W - 3, H - 3), radius=radius, fill=(14, 30, 38, 168), outline=(255, 255, 255, 52), width=3)
    # soft accent glow under glass from the top
    glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    ac = hex_rgb(accent)
    if layout == "tall":
        gd.ellipse((W * 0.08, -H * 0.42, W * 0.92, H * 0.52), fill=ac + (52,))
    else:
        gd.ellipse((-W * 0.25, -H * 0.55, W * 0.55, H * 1.15), fill=ac + (52,))
    glow = glow.filter(ImageFilter.GaussianBlur(34 * ss))
    mask = rounded_mask(W, H, radius, ss=1).resize((W, H))
    glow.putalpha(ImageChops.multiply(glow.getchannel("A"), mask))
    img = Image.alpha_composite(img, glow)
    # re-add a crisp border over the glow
    bd = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    bdd = ImageDraw.Draw(bd)
    bdd.rounded_rectangle((2, 2, W - 3, H - 3), radius=radius, outline=(255, 255, 255, 62), width=3)
    img = Image.alpha_composite(img, bd)
    d = ImageDraw.Draw(img)

    icon = _load_icon(key)
    if layout == "tall":
        icon_px = int(92 * ss)
        icon = icon.resize((icon_px, icon_px), Image.Resampling.LANCZOS)
        img.alpha_composite(icon, (int((W - icon_px) / 2), int(40 * ss)))
        d = ImageDraw.Draw(img)
        d.text((W / 2, 164 * ss), name, font=get_font("sans_bold", 36 * ss), fill=(246, 248, 242, 255), anchor="mm")
        d.text((W / 2, 212 * ss), desc, font=get_font("sans", 20 * ss), fill=(186, 206, 206, 232), anchor="mm")
        pill_w, pill_h = 114 * ss, 36 * ss
        px, py = (W - pill_w) / 2, 262 * ss
        d.rounded_rectangle((px, py, px + pill_w, py + pill_h), radius=pill_h // 2, fill=ac + (38,), outline=ac + (120,), width=2)
        d.text((W / 2, py + pill_h / 2 - 1 * ss), badge, font=get_font("sans_bold", 19 * ss), fill=ac + (255,), anchor="mm")
    else:
        icon_px = int(88 * ss)
        icon = icon.resize((icon_px, icon_px), Image.Resampling.LANCZOS)
        img.alpha_composite(icon, (int(48 * ss), int(52 * ss)))
        d = ImageDraw.Draw(img)
        d.text((160 * ss, 84 * ss), name, font=get_font("sans_bold", 37 * ss), fill=(246, 248, 242, 255), anchor="lm")
        d.text((160 * ss, 134 * ss), desc, font=get_font("sans", 21 * ss), fill=(186, 206, 206, 232), anchor="lm")
        tw = get_font("sans_bold", 19 * ss).getlength(badge)
        pill_w = int(tw + 38 * ss)
        pill_h = 36 * ss
        px, py = 160 * ss, 172 * ss
        d.rounded_rectangle((px, py, px + pill_w, py + pill_h), radius=pill_h // 2, fill=ac + (38,), outline=ac + (120,), width=2)
        d.text((px + pill_w / 2, py + pill_h / 2 - 1 * ss), badge, font=get_font("sans_bold", 19 * ss), fill=ac + (255,), anchor="mm")
    return img.resize((w, h), Image.Resampling.LANCZOS)


@functools.lru_cache(maxsize=16)
def compact_platform_pill(key: str, name: str, accent: str) -> Image.Image:
    """Small glass badge with platform glyph for the end card."""
    ss = 2
    size = 20
    font = get_font("sans_bold", size * ss)
    tw = font.getlength(name)
    icon_px = 28 * ss
    w = int(math.ceil((icon_px + 10 * ss + tw + 44 * ss) / ss))
    h = 52
    W, H = w * ss, h * ss
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    ac = hex_rgb(accent)
    d.rounded_rectangle((2, 2, W - 3, H - 3), radius=H // 2, fill=(255, 255, 255, 16), outline=(255, 255, 255, 56), width=3)
    # The iPhone-outline glyph reads as an empty box at this small size; the
    # Apple mark is the familiar compact iOS cue next to the "iOS" label.
    glyph = _load_icon("macos" if key == "ios" else key).resize((icon_px, icon_px), Image.Resampling.LANCZOS)
    img.alpha_composite(glyph, (int(18 * ss), int((H - icon_px) / 2)))
    d = ImageDraw.Draw(img)
    d.text((18 * ss + icon_px + 9 * ss, H / 2 - 1 * ss), name, font=font, fill=(240, 246, 242, 242), anchor="lm")
    return img.resize((w, h), Image.Resampling.LANCZOS)


@functools.lru_cache(maxsize=32)
def weather_toggle_card_sprite(w: int, h: int, state: str = "clear_day") -> Image.Image:
    ss = 2
    W, H = w * ss, h * ss
    meta = WEATHER_META.get(state, WEATHER_META["clear_day"])
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.rounded_rectangle((2, 2, W - 3, H - 3), radius=22 * ss, fill=(248, 252, 252, 228), outline=(255, 255, 255, 235), width=3)
    # blue weather badge
    cx, cy, r = 50 * ss, H // 2, 24 * ss
    d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=(64, 142, 222, 255))
    _draw_weather_icon(img, d, cx, cy, ss, state, color=(255, 255, 255))
    d.text((90 * ss, 27 * ss), "天气动画背景", font=get_font("sans_bold", 23 * ss), fill=(24, 53, 62, 255), anchor="lm")
    sub = f"根据设备 IP 定位播放实时天气：{meta['label']} {meta['temp']}"
    d.text((90 * ss, 58 * ss), sub, font=get_font("sans", 16 * ss), fill=(86, 116, 122, 245), anchor="lm")
    # toggle (on)
    tw, th = 56 * ss, 32 * ss
    tx, ty = W - tw - 28 * ss, (H - th) / 2
    d.rounded_rectangle((tx, ty, tx + tw, ty + th), radius=th // 2, fill=(52, 142, 231, 255))
    kr = 13 * ss
    kx, ky = tx + tw - 16 * ss, H / 2
    d.ellipse((kx - kr, ky - kr, kx + kr, ky + kr), fill=(255, 255, 255, 255))
    return img.resize((w, h), Image.Resampling.LANCZOS)


def _draw_weather_icon(img: Image.Image, d: ImageDraw.ImageDraw, cx: float, cy: float, ss: int, state: str, color: tuple[int, int, int] | tuple[int, int, int, int]) -> None:
    """Small weather glyph centred at (cx, cy); ``color`` is the main light ink."""
    ink = color if len(color) == 4 else (*color, 255)
    if state == "clear_day":
        halo = (*ink[:3], 70)
        r = 6.2 * ss
        d.ellipse((cx - r * 1.75, cy - r * 1.75, cx + r * 1.75, cy + r * 1.75), fill=halo)
        d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=ink)
    elif state == "clear_night":
        r = 7.4 * ss
        moon = Image.new("L", (int(r * 2.4), int(r * 2.4)), 0)
        md = ImageDraw.Draw(moon)
        c = (moon.width - 1) / 2
        md.ellipse((c - r, c - r, c + r, c + r), fill=255)
        ox = r * 0.62
        md.ellipse((c - r + ox, c - r - r * 0.28, c + r + ox, c + r - r * 0.28), fill=0)
        layer = Image.new("RGBA", moon.size, ink[:3] + (0,))
        layer.putalpha(moon.point(lambda v: int(v * ink[3] / 255)))
        img.alpha_composite(layer, (int(cx - moon.width / 2), int(cy - moon.height / 2)))
    elif state == "snow_day":
        r = 8.0 * ss
        for ang in (0, 60, 120):
            a = math.radians(ang)
            dx, dy = math.cos(a) * r, math.sin(a) * r
            d.line((cx - dx, cy - dy, cx + dx, cy + dy), fill=ink, width=max(2, int(1.7 * ss)))
        for ang in (30, 90, 150):
            a = math.radians(ang)
            dx, dy = math.cos(a) * r * 0.55, math.sin(a) * r * 0.55
            d.line((cx - dx, cy - dy, cx + dx, cy + dy), fill=ink, width=max(1, int(1.2 * ss)))
    else:
        # cloud body, optionally with rain / lightning / smaller cloud
        shift = -2.4 * ss if state == "rain_day" else (-2.0 * ss if state == "thunder_day" else 0.0)
        w = 20 * ss
        h = 10 * ss
        d.ellipse((cx - w * 0.50, cy + shift - h * 0.15, cx - w * 0.10, cy + shift + h * 0.55), fill=ink)
        d.ellipse((cx - w * 0.32, cy + shift - h * 0.75, cx + w * 0.16, cy + shift + h * 0.35), fill=ink)
        d.ellipse((cx - w * 0.02, cy + shift - h * 0.35, cx + w * 0.42, cy + shift + h * 0.55), fill=ink)
        d.rounded_rectangle((cx - w * 0.42, cy + shift + h * 0.10, cx + w * 0.36, cy + shift + h * 0.55), radius=h * 0.22, fill=ink)
        if state == "rain_day":
            for off in (-6.5, 0.0, 6.5):
                x0 = cx + off * ss
                d.line((x0, cy + 5.0 * ss, x0 - 2.6 * ss, cy + 10.5 * ss), fill=ink, width=max(2, int(1.8 * ss)))
        elif state == "thunder_day":
            d.polygon(
                [(cx + 1.0 * ss, cy + 2.5 * ss), (cx - 4.5 * ss, cy + 8.5 * ss), (cx + 0.5 * ss, cy + 8.5 * ss),
                 (cx - 2.0 * ss, cy + 14.0 * ss), (cx + 5.5 * ss, cy + 6.5 * ss), (cx + 0.6 * ss, cy + 6.5 * ss)],
                fill=ink,
            )


@functools.lru_cache(maxsize=32)
def weather_status_pill_sprite(state: str = "clear_day") -> Image.Image:
    ss = 2
    meta = WEATHER_META.get(state, WEATHER_META["clear_day"])
    label = meta["label"]
    temp = meta["temp"]
    f_label = get_font("sans_bold", 23 * ss)
    f_temp = get_font("sans_heavy", 27 * ss)
    max_label = max(f_label.getlength(m["label"]) for m in WEATHER_META.values())
    max_temp = max(f_temp.getlength(m["temp"]) for m in WEATHER_META.values())
    w = int(math.ceil((62 * ss + max_label + 44 * ss + 1 + max_temp + 28 * ss) / ss)) + 2
    h = 58
    W, H = w * ss, h * ss
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.rounded_rectangle((2, 2, W - 3, H - 3), radius=H // 2, fill=(8, 26, 35, 170), outline=(255, 255, 255, 58), width=3)
    _draw_weather_icon(img, d, 38 * ss, H / 2, ss, state, color=hex_rgb(meta["icon"]))
    x = 62 * ss
    d.text((x, H / 2 - 1 * ss), label, font=f_label, fill=(243, 246, 238, 250), anchor="lm")
    x += max_label + 22 * ss
    d.line((x, 17 * ss, x, H - 17 * ss), fill=(255, 255, 255, 70), width=2)
    x += 22 * ss
    d.text((x, H / 2 - 1 * ss), temp, font=f_temp, fill=(255, 213, 141, 255), anchor="lm")
    return img.resize((w, h), Image.Resampling.LANCZOS)


# --------------------------------------------------------------------------- #
# Renderer
# --------------------------------------------------------------------------- #


class PromoRenderer:
    def __init__(self, width: int = 1920, height: int = 1080):
        self.w = width
        self.h = height
        self.vertical = height > width
        self.margin = 46 if self.vertical else 64
        self.backdrop = Backdrop(width, height, self.vertical)
        self.ui_weather = WindowWeatherAnimator(self.backdrop.weather)
        self.land = Sequence(RAW_DIR / "landscape")
        self.port = Sequence(RAW_DIR / "portrait")
        self.icon = Image.open(APP_ICON).convert("RGBA")
        self.icon_small = self.icon.resize((36, 36), Image.Resampling.LANCZOS)
        self.cover_a = Image.open(COVERS_DIR / "local_a.png").convert("RGBA")
        self.cover_b = Image.open(COVERS_DIR / "local_b.png").convert("RGBA")
        self.icons = {
            "linux": Image.open(ICONS_DIR / "linux.png").convert("RGBA"),
            "windows": Image.open(ICONS_DIR / "windows.png").convert("RGBA"),
            "macos": Image.open(ICONS_DIR / "macos.png").convert("RGBA"),
            "android": Image.open(ICONS_DIR / "android.png").convert("RGBA"),
            "ios": Image.open(ICONS_DIR / "ios.png").convert("RGBA"),
        }
        # windows are built lazily in scenes, after Sequence metadata is ready
        self._windows: dict[str, DesktopWindow] = {}
        self._phones: dict[str, Phone] = {}
        self._tiles: dict[str, CropTile] = {}
        # Scrims
        self._scrims: dict[str, Image.Image] = {}

    # ---- cached UI shells -------------------------------------------------

    def land_window(self) -> DesktopWindow:
        if "hero" not in self._windows:
            cw = 984 if self.vertical else 1092
            self._windows["hero"] = DesktopWindow(self.land, cw, "小家音乐台  ·  横屏模式", accent="#6FE8C9")
        return self._windows["hero"]

    def land_window_big(self) -> DesktopWindow:
        if "big" not in self._windows:
            cw = 984 if self.vertical else 1110
            self._windows["big"] = DesktopWindow(self.land, cw, "小家音乐台  ·  横屏模式", accent="#6FE8C9")
        return self._windows["big"]

    def land_window_weather(self) -> DesktopWindow:
        if "weather" not in self._windows:
            cw = 944 if self.vertical else 1024
            self._windows["weather"] = DesktopWindow(self.land, cw, "小家音乐台  ·  天气动画背景", accent="#F6B868")
        return self._windows["weather"]

    def land_window_cover(self) -> DesktopWindow:
        if "cover" not in self._windows:
            self._windows["cover"] = DesktopWindow(self.land, 980, "小家音乐台  ·  首页", accent="#F6B868")
        return self._windows["cover"]

    def phone_cover(self) -> Phone:
        if "cover" not in self._phones:
            self._phones["cover"] = Phone(self.port, 320)
        return self._phones["cover"]

    def _weather_raw_idx(self, state: str) -> int:
        base = self.land.marks.get(f"weather_{state}")
        if base is None:
            return 24
        return base + 20

    def land_window_vinyl(self) -> DesktopWindow:
        if "vinyl" not in self._windows:
            cw = 1000 if self.vertical else 1164
            self._windows["vinyl"] = DesktopWindow(self.land, cw)
        return self._windows["vinyl"]

    def land_window_finale(self) -> DesktopWindow:
        if "finale" not in self._windows:
            w = 1080 if not self.vertical else 984
            self._windows["finale"] = DesktopWindow(self.land, w, "小家音乐台  ·  横屏", accent="#6FE8C9")
        return self._windows["finale"]

    def phone_main(self) -> Phone:
        if "main" not in self._phones:
            sw = 408 if not self.vertical else 412
            self._phones["main"] = Phone(self.port, sw)
        return self._phones["main"]

    def phone_finale(self) -> Phone:
        if "finale" not in self._phones:
            sw = 352 if not self.vertical else 350
            self._phones["finale"] = Phone(self.port, sw)
        return self._phones["finale"]

    # ---- common pieces ----------------------------------------------------

    def draw_header(self, frame: Image.Image, t: float, start: float, end: float, chapter: str, accent: tuple[int, int, int] = MINT) -> None:
        a = min(ramp(t, start + 0.15, 0.5), ramp(end - t, 0.0, 0.35))
        if a <= 0.002:
            return
        m = self.margin
        y = 46 if not self.vertical else 58
        paste(frame, self.icon_small, m, y - 6, a * 0.96)
        draw_text(frame, "MiniHomeMusic", m + 46, y - 1, "sans_bold", 19, (236, 244, 241, 245), anchor="lt", alpha=a)
        wx = m + 46 + 150
        bar = Image.new("RGBA", (1, 18), (0, 0, 0, 0))
        # separator
        sep = Image.new("RGBA", (2, 18), (255, 255, 255, 60))
        paste(frame, sep, wx, y + 2, a)
        draw_text(frame, "小家音乐台", wx + 14, y + 1, "sans", 16, (208, 224, 224, 210), anchor="lt", alpha=a)
        # a quiet, persistent product line on the right (the numbered chapter
        # lives in the editorial kicker, so this is never duplicated)
        label = "横屏  ·  竖屏  ·  全终端"
        spr = text_sprite(label, "sans_bold", 16, (232, 241, 236, 190), tracking=2.0, pad=8)
        tw = text_width(spr)
        rx = self.w - m - 8
        draw_text(frame, label, rx, y + 3, "sans_bold", 16, (232, 241, 236, 190), tracking=2.0, anchor="rt", alpha=a * 0.9)
        # accent tick
        tick = Image.new("RGBA", (22, 3), accent + (220,))
        paste(frame, tick, rx - tw - 34, y + 15, a)

    def draw_footer(self, frame: Image.Image, t: float, idx: int) -> None:
        a = smoothstep(0.2, 1.0, t) * (1 - smoothstep(DURATION - 1.5, DURATION - 0.4, t))
        if a <= 0.002:
            return
        m = self.margin
        y = self.h - (34 if self.vertical else 26)
        width = self.w - 2 * m
        prog = clamp(t / DURATION)
        strip = Image.new("RGBA", (width + 8, 8), (0, 0, 0, 0))
        d = ImageDraw.Draw(strip)
        d.rounded_rectangle((2, 3, width + 2, 4), radius=1, fill=(255, 255, 255, 46))
        if prog > 0.002:
            d.rounded_rectangle((2, 3, 2 + int(width * prog), 4), radius=1, fill=(*MINT, 200))
            cx = 2 + int(width * prog)
            d.ellipse((cx - 3, 0, cx + 3, 6), fill=(*CREAM, 235))
        paste(frame, strip, m - 2, y, a)

    def draw_text_column(
        self,
        frame: Image.Image,
        t: float,
        start: float,
        end: float,
        x: float,
        y: float,
        kicker: str,
        title: str,
        body: str,
        pills: list[str] | None = None,
        *,
        title_size: int = 92,
        body_size: int = 30,
        align: str = "left",
        kicker_color: tuple[int, int, int] = MINT,
        title_color: tuple[int, int, int] = CREAM,
        body_color: tuple[int, int, int] = MUTED,
        pills_y_gap: int = 44,
        gap_after_title: int = 42,
        title_gap: float = 0.16,
        out: float = 0.35,
        body_tracking: float = 0.0,
    ) -> float:
        """Draw a staggered editorial text block; returns the y bottom of the block."""
        out_a = ramp(end - t, 0.0, out)
        if out_a <= 0.002:
            return y
        # Kick off once the block's start time arrives.
        if t < start:
            return y

        cx = x
        # ---- kicker ----
        p = ease_out(ramp(t, start, 0.5))
        a = min(p, out_a)
        ks = text_sprite(kicker, "sans_bold", 20, kicker_color + (245,), tracking=2.4, pad=8)
        kw = text_width(ks)
        ky = y + (1 - p) * 18
        bar_w = 28
        total = bar_w + 14 + kw
        if align == "center":
            kx = cx - total / 2
        else:
            kx = cx
        bar = Image.new("RGBA", (bar_w, 3), kicker_color + (235,))
        paste(frame, bar, kx, ky + 16, a)
        draw_text(frame, kicker, kx + bar_w + 14, ky, "sans_bold", 20, kicker_color + (245,), tracking=2.4, anchor="lt", alpha=a)
        cursor_y = y + 56

        # ---- title ----
        p = ease_out(ramp(t, start + 0.14, 0.62))
        a = min(p, out_a)
        ts = text_sprite(title, "serif", title_size, title_color + (255,), align=align if align == "center" else "left", line_gap=title_gap, pad=10)
        if align == "center":
            tx = cx - ts.width / 2
        else:
            tx = cx - 10
        paste(frame, ts.image, tx, cursor_y + (1 - p) * 30, a)
        cursor_y += ts.height - 12

        # ---- body ----
        p = ease_out(ramp(t, start + 0.32, 0.58))
        a = min(p, out_a)
        if body:
            bs = text_sprite(body, "sans", body_size, body_color + (238,), line_gap=0.55, align=align if align == "center" else "left", pad=8)
            if align == "center":
                bx = cx - bs.width / 2
            else:
                bx = cx - 8
            paste(frame, bs.image, bx, cursor_y + gap_after_title + (1 - p) * 24, a)
            cursor_y += gap_after_title + bs.height + 2

        # ---- pills ----
        if pills:
            widths = [pill_sprite(p).width for p in pills]
            gap = 14
            total_w = sum(widths) + gap * (len(pills) - 1)
            px = cx - total_w / 2 if align == "center" else cx
            py = cursor_y + pills_y_gap
            for i, (label, wdt) in enumerate(zip(pills, widths)):
                p = ease_out(ramp(t, start + 0.52 + i * 0.1, 0.45))
                a = min(p, out_a)
                spr = pill_sprite(label)
                paste(frame, spr, px, py + (1 - p) * 16, a)
                px += wdt + gap
            cursor_y = py + 50
        return cursor_y

    def draw_cover_row(self, frame: Image.Image, t: float, start: float, end: float, items: list[tuple[str, str]], y: int, size: int = 170) -> None:
        """Three-up mini album shelf used to balance tall (9:16) feature shots."""
        gap = 40
        total = len(items) * size + (len(items) - 1) * gap
        x = (self.w - total) / 2
        out = ramp(end - t, 0.0, 0.3)
        for i, (name, label) in enumerate(items):
            p = ease_out(ramp(t, start + i * 0.1, 0.55))
            a = p * out
            if a <= 0.002:
                x += size + gap
                continue
            paste(frame, cover_sprite(name, size, 24), x, y + (1 - p) * 20, a)
            draw_text(frame, label, x + size / 2, y + size + 10, "sans_bold", 19, (232, 240, 236, 235), anchor="mt", alpha=a)
            x += size + gap

    # ---- small helpers ----------------------------------------------------

    def icon_at(self, size: int) -> Image.Image:
        if not hasattr(self, "_icon_cache"):
            self._icon_cache: dict[int, Image.Image] = {}
        if size not in self._icon_cache:
            self._icon_cache[size] = self.icon.resize((size, size), Image.Resampling.LANCZOS)
        return self._icon_cache[size]

    def draw_orbit_dots(self, frame: Image.Image, cx: float, cy: float, t: float, alpha: float, scale: float = 1.0) -> None:
        if alpha <= 0.002:
            return
        orbits = [
            (172 * scale, 0.52, 0.0, AMBER),
            (208 * scale, -0.38, 2.1, MINT),
            (246 * scale, 0.28, 4.0, SKY),
        ]
        for radius, speed, phase, color in orbits:
            ang = t * speed + phase
            px = cx + math.cos(ang) * radius
            py = cy + math.sin(ang) * radius * 0.78
            paste_glow(frame, px, py, int(30 * scale), color, int(120 * alpha))
            dot = Image.new("RGBA", (12, 12), (0, 0, 0, 0))
            dd = ImageDraw.Draw(dot)
            dd.ellipse((2, 2, 9, 9), fill=color + (235,))
            paste(frame, dot, px - 6, py - 6, alpha)

    def _get_scrim(self, key: str) -> Image.Image:
        if key in self._scrims:
            return self._scrims[key]
        w, h = self.w, self.h
        if key == "left":
            sw = int(w * 0.62)
            xx = np.linspace(0, 1, sw, dtype=np.float32)[None, :]
            yy = np.linspace(0, 1, h, dtype=np.float32)[:, None]
            a = (1 - np.clip(xx / 0.92, 0, 1)) ** 1.6 * 165
            a = a * (0.82 + 0.18 * np.clip(yy * 1.4, 0, 1))
            arr = np.zeros((h, sw, 4), dtype=np.uint8)
            arr[..., 0:3] = (4, 12, 18)
            arr[..., 3] = np.clip(a, 0, 255).astype(np.uint8)
            img = Image.fromarray(arr, "RGBA")
        else:
            sh = int(h * 0.62)
            yy = np.linspace(0, 1, sh, dtype=np.float32)[:, None]
            xx = np.linspace(0, 1, w, dtype=np.float32)[None, :]
            a = (1 - np.clip(yy / 1.0, 0, 1)) ** 1.35 * 205
            a = a * (0.86 + 0.14 * np.sin(xx * math.pi))
            arr = np.zeros((sh, w, 4), dtype=np.uint8)
            arr[..., 0:3] = (4, 13, 18)
            arr[..., 3] = np.clip(a, 0, 255).astype(np.uint8)
            img = Image.fromarray(arr, "RGBA")
        self._scrims[key] = img
        return img

    def _draw_scrim(self, frame: Image.Image, key: str, alpha: float) -> None:
        if alpha <= 0.002:
            return
        img = self._get_scrim(key)
        paste(frame, img, 0, 0, alpha)

    # ---- scenes -----------------------------------------------------------

    def scene_a(self, frame: Image.Image, t: float, lt: float, dur: float) -> None:
        # Opening cover / home page: composed from the very first frame so the
        # shared thumbnail is a bright cover instead of a fade from black.
        env = ramp(dur - lt, 0.0, 0.45)
        if env <= 0.002:
            return
        plats = [
            ("linux", "Linux", "#F6B868"),
            ("windows", "Windows", "#72C9FF"),
            ("macos", "macOS", "#F1E6C8"),
            ("android", "Android", "#6FE8C9"),
            ("ios", "iOS", "#A596FF"),
        ]
        if not self.vertical:
            col_cx = 420
            self._draw_scrim(frame, "left", 0.62 * env)
            icon_cy, icon_size = 242, 168
            kicker_y, text_size = 376, 20
            title_y, title_size = 408, 104
            en_y, tagline_y, pill_y, plat_y = 560, 618, 680, 772
            win = self.land_window_cover()
            win.render(frame, 24, 856, 214, env)
        else:
            col_cx = self.w / 2
            self._draw_scrim(frame, "top", 0.50 * env)
            icon_cy, icon_size = 248, 164
            kicker_y, text_size = 378, 19
            title_y, title_size = 410, 98
            en_y, tagline_y, pill_y, plat_y = 556, 612, 674, 1596
            phone = self.phone_cover()
            phone.render(frame, 0, (self.w - phone.ow) / 2, 864, env)

        pulse = 0.5 + 0.5 * math.sin(t * 1.25 - 0.6)
        paste_glow(frame, col_cx, icon_cy + 12, 286 if not self.vertical else 306, (4, 20, 30), int(118 * env))
        paste_glow(frame, col_cx, icon_cy + 8, 286 if not self.vertical else 316, (238, 158, 92), int((92 + 24 * pulse) * env))
        paste_glow(frame, col_cx - 150, icon_cy + 62, 240, (48, 210, 178), int(62 * env))
        paste_glow(frame, col_cx + 160, icon_cy - 50, 230, (126, 108, 255), int(42 * env))
        self.draw_orbit_dots(frame, col_cx, icon_cy, t, env, scale=0.92 if not self.vertical else 1.0)

        bob = 4 * math.sin(t * 1.15)
        icon = self.icon_at(icon_size)
        paste(frame, icon, col_cx - icon_size / 2, icon_cy - icon_size / 2 + bob, env)

        draw_text(frame, "MINIHOMEMUSIC  PRESENTS", col_cx, kicker_y, "sans_bold", text_size, MINT + (245,), tracking=7.0, anchor="mt", alpha=env)
        draw_text(frame, "小家音乐台", col_cx, title_y, "serif", title_size, CREAM + (255,), anchor="mt", alpha=env, line_gap=0.12)
        draw_text(frame, "MiniHomeMusic", col_cx, en_y, "sans_bold", 30 if not self.vertical else 29, (244, 248, 244, 238), tracking=9.0, anchor="mt", alpha=env)
        draw_text(frame, "把喜欢的歌，留在身边", col_cx, tagline_y, "sans", 26 if not self.vertical else 25, (240, 246, 242, 232), tracking=1.5, anchor="mt", alpha=env)

        spr = pill_sprite("全终端音乐客户端", accent="#6FE8C9", size=23, dark=True)
        paste(frame, spr, col_cx - spr.width / 2, pill_y, env)

        sprites = [compact_platform_pill(k, n, a) for k, n, a in plats]
        gap = 8 if not self.vertical else 12
        total = sum(s.width for s in sprites) + gap * (len(sprites) - 1)
        xx = (self.w - total) / 2 if self.vertical else col_cx - total / 2
        for s in sprites:
            paste(frame, s, xx, plat_y, env)
            xx += s.width + gap

    def _window_entrance(self, lt: float, dur: float, delay: float = 0.18, slide: int = 84) -> tuple[float, float]:
        p = ease_out(ramp(lt, delay, 0.85))
        a = p * ramp(dur - lt, 0.0, 0.34)
        return p, a

    def scene_b(self, frame: Image.Image, t: float, lt: float, dur: float, a_t: float, b_t: float) -> None:
        self.draw_header(frame, t, a_t, b_t, "01  /  横屏模式", MINT)
        win = self.land_window()
        p, a = self._window_entrance(lt, dur, 0.16, 90)
        if not self.vertical:
            wx, wy = 736 + (1 - p) * 96, 176
            col_x, col_y, tsize, bsize, gap_t, gap_p = 104, 240, 92, 30, 42, 44
        else:
            wx = 48 + (1 - p) * 24
            wy = 716 + (1 - p) * 70
            col_x, col_y, tsize, bsize, gap_t, gap_p = 60, 136, 78, 28, 34, 36
        raw_idx = max(0, min(159, int((lt - 0.55) * 30)))
        win.render(frame, raw_idx, wx, wy, a)
        self.draw_text_column(
            frame, t, a_t + 0.34, b_t - 0.02, col_x, col_y,
            "01  /  横屏模式", "宽屏视野，\n音乐一目了然",
            "歌单、播放队列、封面与歌词同屏展开，\n桌面端与平板，都有从容的掌控感。",
            ["桌面端", "宽屏", "自适应布局"],
            title_size=tsize, body_size=bsize, gap_after_title=gap_t, pills_y_gap=gap_p,
        )
        if self.vertical:
            self.draw_cover_row(
                frame, t, a_t + 1.35, b_t - 0.02,
                [("local_a.png", "晚风"), ("local_b.png", "星河入梦"), ("local_c.png", "晴天漫步")],
                1492, 170,
            )

    def scene_c(self, frame: Image.Image, t: float, lt: float, dur: float, a_t: float, b_t: float) -> None:
        self.draw_header(frame, t, a_t, b_t, "02  /  在线搜歌", SKY)
        win = self.land_window_big()
        p, a = self._window_entrance(lt, dur, 0.16, 90)
        if not self.vertical:
            wx, wy = 712 + (1 - p) * 96, 152
            col_x, col_y, tsize, bsize, gap_t, gap_p = 104, 240, 92, 30, 42, 44
        else:
            wx = 48 + (1 - p) * 24
            wy = 716 + (1 - p) * 70
            col_x, col_y, tsize, bsize, gap_t, gap_p = 60, 136, 78, 28, 34, 36
        marks = self.land.marks
        start = marks.get("search", 270)
        end = marks.get("library_after_search", start + 148)
        count = max(1, end - start)
        raw_idx = start + max(0, min(count - 1, int((lt - 0.55) * 30)))
        win.render(frame, raw_idx, wx, wy, a)

        col_end = self.draw_text_column(
            frame, t, a_t + 0.34, b_t - 0.02, col_x, col_y,
            "02  /  在线搜歌", "想听什么，\n搜一下就到",
            "聚合多个在线来源，输入歌名或歌手即刻呈现。\n点选即播，并自动缓存到本机。",
            ["多源搜索", "即搜即播", "自动缓存"],
            title_size=tsize, body_size=bsize, gap_after_title=gap_t, pills_y_gap=gap_p,
            kicker_color=SKY,
        )
        # "playing + cached" callout appears when the online track starts.
        play_t = a_t + 0.55 + (marks.get("search_playing", start) - start) / 30.0
        pa = min(ease_out(ramp(t, play_t + 0.15, 0.5)), ramp(b_t - t, 0.0, 0.3))
        if pa > 0.002:
            spr = pill_sprite("正在播放 · 晚风 (Live) · 已缓存至本机", accent="#6FE8C9", size=20, dark=True)
            cy = col_end + 26 if not self.vertical else 1400
            paste(frame, spr, col_x, cy + (1 - ease_out(ramp(t, play_t + 0.15, 0.5))) * 14, pa)
        if self.vertical:
            self.draw_cover_row(
                frame, t, a_t + 1.7, b_t - 0.02,
                [("online_2001.png", "晚风 (Live)"), ("online_2002.png", "晚风"), ("online_2003.png", "夏夜晚风")],
                1500, 170,
            )

    def scene_d(self, frame: Image.Image, t: float, lt: float, dur: float, a_t: float, b_t: float) -> None:
        # daylight scrim under the text column
        sc = smoothstep(a_t - 0.25, a_t + 0.15, t) * (1 - smoothstep(b_t - 0.35, b_t, t))
        self._draw_scrim(frame, "top" if self.vertical else "left", sc)
        self.draw_header(frame, t, a_t, b_t, "03  /  天气背景", AMBER)
        win = self.land_window_weather()
        p, a = self._window_entrance(lt, dur, 0.14, 84)
        if not self.vertical:
            wx, wy = 812 + (1 - p) * 80, 180
            col_x, col_y, tsize, bsize, gap_t = 104, 218, 92, 30, 42
            card_x, card_y, card_w = 104, 828, 700
        else:
            wx = 68 + (1 - p) * 20
            wy = 858 + (1 - p) * 54
            col_x, col_y, tsize, bsize, gap_t = 58, 132, 76, 27, 34
            card_x, card_y, card_w = 58, 704, 640
        # The sky, the client's own weather layer and the readouts all advance
        # through the same six-state time-lapse, so every weather change stays
        # in sync across the frame.
        prev_state, cur_state, wmix = weather_timeline(lt)
        raw_idx = self._weather_raw_idx(cur_state)
        blend_idx = self._weather_raw_idx(prev_state) if prev_state is not None and wmix > 0.002 else None
        win.render(frame, raw_idx, wx, wy, a, blend_idx=blend_idx, blend=wmix)
        # The client's own animated weather layer plays inside the app window,
        # matching the sky state and speeding through the same time-lapse.
        ui_layer = self.ui_weather.render(cur_state, t, win.ow, win.oh)
        if prev_state is not None and wmix > 0.002:
            prev_layer = self.ui_weather.render(prev_state, t, win.ow, win.oh)
            ui_layer = Image.blend(prev_layer, ui_layer, clamp(wmix))
        paste(frame, ui_layer, wx, wy, a)

        col_end = self.draw_text_column(
            frame, t, a_t + 0.30, b_t - 0.02, col_x, col_y,
            "03  /  天气背景", "窗外的天气，\n成为界面的底色",
            "实时天气同步到播放界面，\n从晴空到雨雪星夜，让此刻更有氛围。",
            None,
            title_size=tsize, body_size=bsize, gap_after_title=gap_t,
            kicker_color=AMBER, body_color=(230, 241, 239),
        )
        # Weather status pill and settings card follow the time-lapse state;
        # each readout swaps cleanly (old fades up, new settles in) instead of
        # double-exposing two labels during the crossfade.
        swap_out = ease_in_out(clamp(wmix / 0.45)) if prev_state is not None and wmix > 0.002 else 0.0
        swap_in = ease_out(clamp((wmix - 0.45) / 0.55)) if prev_state is not None and wmix > 0.002 else 1.0
        showing_prev = prev_state is not None and wmix > 0.002 and wmix < 0.45
        pp = ease_out(ramp(t, a_t + 0.62, 0.5)) * ramp(b_t - t, 0.0, 0.3)
        if pp > 0.002:
            pill_y = col_end + 16 + (1 - ease_out(ramp(t, a_t + 0.62, 0.5))) * 12
            if showing_prev:
                paste(frame, weather_status_pill_sprite(prev_state), col_x, pill_y - 7 * swap_out, pp * (1 - swap_out))
            else:
                paste(frame, weather_status_pill_sprite(cur_state), col_x, pill_y + 8 * (1 - swap_in), pp * swap_in)
        tp = ease_out(ramp(t, a_t + 0.86, 0.55)) * ramp(b_t - t, 0.0, 0.3)
        if tp > 0.002:
            lab = "本地设置  ·  天气动画背景"
            draw_text(frame, lab, card_x, card_y - 36 + (1 - tp) * 10, "sans_bold", 19, (236, 245, 242, 235), tracking=0.6, anchor="lt", alpha=tp)
            card_y_off = card_y + (1 - ease_out(ramp(t, a_t + 0.86, 0.55))) * 16
            if showing_prev:
                paste(frame, weather_toggle_card_sprite(card_w, 92, prev_state), card_x, card_y_off, tp * (1 - swap_out))
            else:
                paste(frame, weather_toggle_card_sprite(card_w, 92, cur_state), card_x, card_y_off, tp * swap_in)
        if self.vertical:
            feats = [("实时天气", "#F6B868"), ("晴雨风雪", "#72C9FF"), ("动态光斑", "#6FE8C9")]
            sprites = [pill_sprite(lab, accent=acc, size=21) for lab, acc in feats]
            total = sum(s.width for s in sprites) + 16 * 2
            fx = (self.w - total) / 2
            for i, s in enumerate(sprites):
                p = ease_out(ramp(t, a_t + 1.45 + i * 0.1, 0.5)) * ramp(b_t - t, 0.0, 0.3)
                paste(frame, s, fx, 1568 + (1 - p) * 12, p)
                fx += s.width + 16

    @staticmethod
    def _pingpong(i: int, lo: int, hi: int) -> int:
        if hi <= lo:
            return lo
        span = hi - lo
        period = span * 2
        j = i % period
        return lo + j if j <= span else hi - (j - span)

    def scene_e(self, frame: Image.Image, t: float, lt: float, dur: float, a_t: float, b_t: float) -> None:
        self.draw_header(frame, t, a_t, b_t, "04  /  黑胶唱片", AMBER)
        # Extra dark green wash for the vinyl spotlight.
        wash = Image.new("RGBA", (self.w, self.h), (2, 9, 10, 96))
        paste(frame, wash, 0, 0, 1.0)
        win = self.land_window_vinyl()
        # The effect is introduced INSIDE the real client: the full frameless
        # app surface stays visible, already switched to its 特效 tab, with the
        # sidebar, tabs and playback dock all intact. Nothing is cropped out of
        # the program into a detached tile.
        if not self.vertical:
            wx, wy = 660, 140
            col_x, col_y, tsize, bsize = 104, 252, 84, 30
        else:
            wx, wy = (self.w - win.ow) // 2, 596
            col_x, col_y, tsize, bsize = 58, 130, 76, 27

        marks = self.land.marks
        start = marks.get("effects", 160) + 8
        # On-screen 12 RPM calibration. The Flutter capture clock can drift a
        # little with machine load, so before mapping we measure how far the
        # raw vinyl actually rotates over 60 raw frames and retime the SOURCE
        # sampling rate (frames are read strictly in order, no skips) so that
        # the picture on screen turns at the client's real 72 deg/s = 12 RPM.
        raw_fps = self._vinyl_raw_fps()
        raw_idx = start + max(0, min(81, int(round(lt * raw_fps))))
        slide = (1.0 - ease_out(ramp(lt, 0.0, 0.16))) * 18
        wa = min(ramp(lt, 0.0, 0.10), ramp(dur - lt, 0.0, 0.10))
        # Keep the client surface still during the 2.8 s vinyl beat so every
        # frame reads cleanly and rotation can be measured without drift.
        bob = 0.0
        tint_glow = smoothstep(a_t - 0.1, a_t + 0.3, t) * (1 - smoothstep(b_t - 0.3, b_t + 0.05, t))
        paste_glow(frame, wx + win.ow * 0.5, wy + win.oh * 0.5, 500, (44, 186, 172), int(54 * tint_glow * wa))
        win.render(frame, raw_idx, wx + slide, wy + bob, wa)

        self.draw_text_column(
            frame, t, a_t + 0.03, b_t - 0.02, col_x, col_y,
            "04  /  黑胶唱片", "黑胶唱片特效",
            "唱针轻落，黑胶缓缓旋转。\n在「特效」页，听歌更有仪式感。",
            None,
            title_size=tsize, body_size=bsize, gap_after_title=38 if not self.vertical else 30,
            kicker_color=AMBER, out=0.22,
        )

    def _vinyl_raw_fps(self) -> float:
        """Source frames per second that make the vinyl turn at a true 72 deg/s.

        The client spins its record at 12 RPM (72 deg/s). Capture-frame spacing
        in real wall time varies slightly from run to run, so the raw frames
        can encode a faster or slower angular step than 2.4 deg/frame. We match
        the raw label art over 60 source frames (raw effects+12 .. effects+72)
        and derive the playback rate that restores 72 deg/s at 30 fps.
        """
        cached = getattr(self, "_vinyl_fps_cache", None)
        if cached is not None:
            return cached
        e = self.land.marks.get("effects", 160)
        i1, i2 = e + 12, e + 72
        cx, cy, radius = 1156, 620, 84
        half = radius + 6
        a = self.land.get(i1).convert("L").crop((cx - half, cy - half, cx + half, cy + half))
        b = self.land.get(i2).convert("L").crop((cx - half, cy - half, cx + half, cy + half))
        A = np.asarray(a, dtype=np.float32)
        B = np.asarray(b, dtype=np.float32)
        size = A.shape[0]
        yy, xx = np.mgrid[0:size, 0:size].astype(np.float32)
        c = (size - 1) / 2
        mask = ((xx - c) ** 2 + (yy - c) ** 2) <= radius * radius
        base = Image.fromarray(A.astype(np.uint8), "L")
        b_masked = B[mask] - B[mask].mean()

        def corr(theta: float) -> float:
            rot = np.asarray(base.rotate(-theta, resample=Image.Resampling.BICUBIC, center=(c, c)), dtype=np.float32)
            x = rot[mask] - rot[mask].mean()
            denom = float(np.sqrt((x * x).sum() * (b_masked * b_masked).sum()))
            return float((x * b_masked).sum() / denom) if denom > 1e-6 else 0.0

        coarse = max((corr(th), float(th)) for th in np.arange(-180, 180, 2.0))
        best = max((corr(th), float(th)) for th in np.arange(coarse[1] - 2.0, coarse[1] + 2.01, 0.1))[1]
        deg_per_raw_frame = abs(best) / 60.0
        if deg_per_raw_frame < 0.5:  # safety fallback for an unexpected capture
            fps = 25.1
        else:
            fps = max(18.0, min(30.0, 72.0 / deg_per_raw_frame))
        self._vinyl_fps_cache = fps
        print(f"vinyl calibration: raw {deg_per_raw_frame * 30:.1f} deg/s -> sampling {fps:.2f} raw fps for 72.0 deg/s on screen", flush=True)
        return fps

    def _feature_window_geometry(self, p: float, lt: float, t: float) -> tuple[float, float, float, float, int, int, float, float]:
        if not self.vertical:
            wx, wy = 712 + (1 - p) * 96, 152
            col_x, col_y, tsize, bsize, gap_t, gap_p = 104, 240, 90, 30, 42, 44
        else:
            wx = 48 + (1 - p) * 24
            wy = 720 + (1 - p) * 70
            col_x, col_y, tsize, bsize, gap_t, gap_p = 60, 136, 76, 27, 34, 36
        return wx, wy, col_x, col_y, tsize, bsize, gap_t, gap_p

    def _draw_centered_pills(self, frame: Image.Image, t: float, start: float, end: float, labels: list[tuple[str, str]], y: int) -> None:
        sprites = [pill_sprite(lab, accent=acc, size=21) for lab, acc in labels]
        total = sum(s.width for s in sprites) + 16 * (len(sprites) - 1)
        fx = (self.w - total) / 2
        out = ramp(end - t, 0.0, 0.3)
        for i, s in enumerate(sprites):
            p = ease_out(ramp(t, start + i * 0.1, 0.5)) * out
            paste(frame, s, fx, y + (1 - p) * 12, p)
            fx += s.width + 16

    def scene_ai(self, frame: Image.Image, t: float, lt: float, dur: float, a_t: float, b_t: float) -> None:
        self.draw_header(frame, t, a_t, b_t, "05  /  AI 推荐歌单", AMBER)
        win = self.land_window_big()
        p, a = self._window_entrance(lt, dur, 0.14, 90)
        wx, wy, col_x, col_y, tsize, bsize, gap_t, gap_p = self._feature_window_geometry(p, lt, t)
        marks = self.land.marks
        start = marks.get("ai_playlist", 0)
        menu = marks.get("ai_menu", start + 72)
        end = max(menu, marks.get("output_menu", menu + 32) - 1)
        play_frames = max(1, menu - start)
        menu_frames = max(1, end - menu + 1)
        # Spend ~2.4 s on the AI playlist itself, rest briefly on its controls,
        # then open the "more" menu for the refresh action without rushing.
        play_end = 0.35 + play_frames / 30.0
        menu_start = play_end + 0.90
        if lt < play_end:
            off = max(0, min(play_frames - 1, int(round((lt - 0.35) * 30))))
        elif lt < menu_start:
            off = play_frames - 1
        else:
            off = play_frames + max(0, min(menu_frames - 1, int(round((lt - menu_start) * 30))))
        raw_idx = start + off
        win.render(frame, raw_idx, wx, wy, a)
        self.draw_text_column(
            frame, t, a_t + 0.30, b_t - 0.02, col_x, col_y,
            "05  /  AI 推荐歌单", "懂你的歌单，\n每天都有新歌",
            "按主题与个人喜好自动选歌、下载，\n还能定时刷新，让歌单越听越合拍。",
            ["AI 推荐", "定时更新", "越听越合拍"],
            title_size=tsize, body_size=bsize, gap_after_title=gap_t, pills_y_gap=gap_p,
            kicker_color=AMBER,
        )
        if self.vertical:
            cp = ease_out(ramp(t, a_t + 1.15, 0.5)) * ramp(b_t - t, 0.0, 0.3)
            if cp > 0.002:
                spr = pill_sprite("AI 推荐主题 · 晚风夜行 · 4 首", accent="#F6B868", size=20, dark=True)
                paste(frame, spr, col_x, 1368 + (1 - cp) * 12, cp)
            self.draw_cover_row(
                frame, t, a_t + 1.55, b_t - 0.02,
                [("local_a.png", "晚风"), ("local_d.png", "海边来信"), ("local_e.png", "城市微光")],
                1488, 160,
            )

    def scene_out(self, frame: Image.Image, t: float, lt: float, dur: float, a_t: float, b_t: float) -> None:
        self.draw_header(frame, t, a_t, b_t, "06  /  多输出目标", SKY)
        win = self.land_window_big()
        p, a = self._window_entrance(lt, dur, 0.14, 90)
        wx, wy, col_x, col_y, tsize, bsize, gap_t, gap_p = self._feature_window_geometry(p, lt, t)
        marks = self.land.marks
        start = marks.get("output_menu", 0)
        # Raw sequence: 24 frames of the open output menu, 28 frames after
        # choosing 客厅音箱, 36 frames on the real 播放与输出 settings card.
        # The client surface finishes its entrance at ~1.0 s, so playback starts
        # then and holds the open menu for 0.8 s so viewers can read both targets.
        max_off = max(0, min(87, marks.get("output_local", start + 88) - 1 - start))
        if lt < 0.95:
            off = 0
        elif lt < 1.75:
            off = max(0, min(23, int(round((lt - 0.95) * 30))))
        elif lt < 2.55:
            off = 23
        elif lt < 3.48:
            off = 24 + max(0, min(27, int(round((lt - 2.55) * 30))))
        elif lt < 4.68:
            off = 52 + max(0, min(35, int(round((lt - 3.48) * 30))))
        else:
            off = 87
        raw_idx = start + min(max_off, off)
        win.render(frame, raw_idx, wx, wy, a)
        self.draw_text_column(
            frame, t, a_t + 0.30, b_t - 0.02, col_x, col_y,
            "06  /  多输出目标", "想在哪听，\n就切到哪",
            "本机播放自动缓存，离线也能听；\n一键切到小爱音箱，让音乐充满整个房间。",
            ["本机播放", "小爱音箱", "局域网切换"],
            title_size=tsize, body_size=bsize, gap_after_title=gap_t, pills_y_gap=gap_p,
            kicker_color=SKY,
        )
        if self.vertical:
            cp = ease_out(ramp(t, a_t + 2.85, 0.5)) * ramp(b_t - t, 0.0, 0.3)
            if cp > 0.002:
                spr = pill_sprite("已切换到 · 客厅音箱", accent="#72C9FF", size=21, dark=True)
                paste(frame, spr, (self.w - spr.width) / 2, 1372 + (1 - cp) * 12, cp)
            self._draw_centered_pills(
                frame, t, a_t + 3.15, b_t - 0.02,
                [("本机播放", "#6FE8C9"), ("小爱音箱", "#F6B868"), ("随时切换", "#72C9FF")],
                1476,
            )

    def scene_voice(self, frame: Image.Image, t: float, lt: float, dur: float, a_t: float, b_t: float) -> None:
        self.draw_header(frame, t, a_t, b_t, "07  /  语音插件", VIOLET)
        win = self.land_window_big()
        p, a = self._window_entrance(lt, dur, 0.14, 90)
        wx, wy, col_x, col_y, tsize, bsize, gap_t, gap_p = self._feature_window_geometry(p, lt, t)
        marks = self.land.marks
        start = marks.get("voice_plugins", 0)
        end = max(start, marks.get("home_after_features", start + 120) - 1)
        raw_idx = start + max(0, min(end - start, int(round((lt - 0.35) * 30))))
        win.render(frame, raw_idx, wx, wy, a)
        self.draw_text_column(
            frame, t, a_t + 0.30, b_t - 0.02, col_x, col_y,
            "07  /  语音插件", "一句话，\n唤醒智能家居",
            "接入米家、Home Assistant 等插件，\n一句话控制灯光、空调与窗帘。",
            ["米家", "Home Assistant", "NEXHOME"],
            title_size=tsize, body_size=bsize, gap_after_title=gap_t, pills_y_gap=gap_p,
            kicker_color=VIOLET,
        )
        if self.vertical:
            cp = ease_out(ramp(t, a_t + 2.86, 0.5)) * ramp(b_t - t, 0.0, 0.3)
            if cp > 0.002:
                spr = pill_sprite("匹配成功 · Home Assistant · 已打开客厅灯", accent="#A596FF", size=20, dark=True)
                paste(frame, spr, col_x, 1368 + (1 - cp) * 12, cp)
            self._draw_centered_pills(
                frame, t, a_t + 3.1, b_t - 0.02,
                [("客厅灯", "#F6B868"), ("主卧空调", "#72C9FF"), ("观影模式", "#6FE8C9")],
                1480,
            )

    def _phone_frames(self) -> dict[str, tuple[int, int]]:
        marks = self.port.marks
        qd = marks.get("queue_drawer", 208)
        return {
            "F1": (0, marks.get("effects", 156) - 1),
            # 44 frames: the drawer slides fully open and then holds on the
            # fully expanded queue (the close animation is intentionally cut).
            "F2": (qd, min(self.port.frames - 1, qd + 43)),
            "F3": (marks.get("settings", 332), min(self.port.frames - 1, marks.get("home_outro", 368) + 12)),
        }

    def scene_f(self, frame: Image.Image, t: float, lt: float, a1: float, b1: float, a2: float, b2: float, a3: float, b3: float) -> None:
        self.draw_header(frame, t, a1, b3, "08  /  竖屏模式", MINT)
        acts = [
            ("F1", a1, b1),
            ("F2", a2, b2),
            ("F3", a3, b3),
        ]
        frames = self._phone_frames()
        active = None
        for key, a, b in acts:
            if a <= t < b:
                active = (key, a, b)
                break
        if active is None:
            return
        key, a, b = active
        colors = {"F1": MINT, "F2": SKY, "F3": AMBER}
        accent = colors[key]
        start, end = frames[key]
        count = max(1, end - start + 1)
        act_lt = t - a
        if key == "F1":
            idx = start + max(0, min(count - 1, int((act_lt - 0.10) * 30)))
        else:
            idx = start + max(0, min(count - 1, int((act_lt - 0.24) * 30)))

        phone = self.phone_main()
        if not self.vertical:
            cx, top = 1450, 116
        else:
            cx, top = self.w / 2, 138
        x = cx - phone.ow / 2
        # Act transitions fade the phone briefly while text swaps.
        fade_in = ease_out(ramp(t, a + (0.02 if key != "F1" else 0.04), 0.42))
        fade_out = ramp(b - t, 0.0, 0.16) if key != "F3" else ramp(b - t, 0.0, 0.30)
        pa = min(fade_in, fade_out)
        slide = (1 - ease_out(ramp(t, a + 0.02, 0.55))) * (54 if key == "F1" else 26)
        bob = 0.0
        gy = top + phone.oh * 0.5 + 20
        paste_glow(frame, cx, gy, 480, hex_rgb({MINT: "#6FE8C9", SKY: "#72C9FF", AMBER: "#F6B868"}[accent]), int(54 * pa))
        phone.render(frame, idx, x, top + slide + bob, pa)

        # Text column
        if not self.vertical:
            col_x, col_y, tsize, bsize, gap_t, gap_p = 104, 246, 92, 30, 42, 44
        else:
            col_x, col_y, tsize, bsize, gap_t, gap_p = 58, 1108, 72, 26, 28, 34
        content = {
            "F1": (
                "08  /  竖屏模式", "掌心之间，\n也是音乐现场",
                "紧凑布局与单手操作，\n让手机成为随身的播放器。",
                ["单手触控", "紧凑布局", "沉浸播放"],
            ),
            "F2": (
                "08  /  竖屏模式", "轻触之间，\n掌控播放与歌单",
                "迷你播放器一键展开，\n歌词随行，播放队列从侧边唤起。",
                ["迷你播放器", "歌词随行", "队列抽屉"],
            ),
            "F3": (
                "08  /  竖屏模式", "小屏，也有\n完整体验",
                "在线搜歌、天气背景与本地设置，\n在竖屏下同样清晰顺手。",
                ["在线搜歌", "天气背景", "本地设置"],
            ),
        }[key]
        self.draw_text_column(
            frame, t, a + 0.16, b - 0.02, col_x, col_y,
            content[0], content[1], content[2], content[3],
            title_size=tsize, body_size=bsize, gap_after_title=gap_t, pills_y_gap=gap_p,
            kicker_color=accent, out=0.24,
        )

    def scene_g(self, frame: Image.Image, t: float, lt: float, a_t: float, b_t: float) -> None:
        self.draw_header(frame, t, a_t, b_t, "09  /  全终端支持", VIOLET)
        platforms = [
            ("linux", "Linux", "Linux 桌面端", "桌面端", "#F6B868"),
            ("windows", "Windows", "Windows 10 / 11", "桌面端", "#72C9FF"),
            ("macos", "macOS", "Intel / Apple 芯片", "桌面端", "#F1E6C8"),
            ("android", "Android", "Android 7.0+", "移动端", "#6FE8C9"),
            ("ios", "iOS", "iPhone / iPad", "移动端", "#A596FF"),
        ]
        if not self.vertical:
            col_x, col_y, tsize, bsize = self.w / 2, 102, 80, 27
            gap_t = 32
        else:
            col_x, col_y, tsize, bsize = self.w / 2, 122, 74, 25
            gap_t = 30
        self.draw_text_column(
            frame, t, a_t + 0.18, b_t - 0.05, col_x, col_y,
            "09  /  全终端支持", "一个音乐台，\n装进每一块屏幕",
            "桌面端与移动端全面覆盖，横屏、竖屏自动适配。",
            None,
            title_size=tsize, body_size=bsize, align="center",
            kicker_color=VIOLET, gap_after_title=gap_t, out=0.32,
        )

        if not self.vertical:
            cw, ch, gap = 304, 336, 30
            total = cw * 5 + gap * 4
            x0, y0 = (self.w - total) / 2, 530
            out_env = ramp(b_t - t, 0.0, 0.32)
            for i, (key, name, desc, badge, accent) in enumerate(platforms):
                p = ease_out(ramp(t, a_t + 0.62 + i * 0.13, 0.56))
                a = p * out_env
                if a <= 0.002:
                    continue
                spr = platform_card_sprite(key, name, desc, badge, accent, cw, ch, "tall")
                x = x0 + i * (cw + gap)
                y = y0 + (1 - p) * 48
                paste(frame, spr, x, y, a)
            # closing line under the cards
            bp = ease_out(ramp(t, a_t + 1.55, 0.55)) * out_env
            draw_text(frame, "从小屏到大屏，体验始终一致", self.w / 2, 906 + (1 - bp) * 14, "sans", 26, MUTED + (236,), tracking=1.2, anchor="mt", alpha=bp)
        else:
            cw, ch, gapx, gapy = 448, 292, 26, 26
            x0 = (self.w - (cw * 2 + gapx)) / 2
            y0 = 556
            out_env = ramp(b_t - t, 0.0, 0.32)
            for i, (key, name, desc, badge, accent) in enumerate(platforms):
                row, col = divmod(i, 2)
                if i == 4:
                    x = (self.w - cw) / 2
                    y_base = y0 + 2 * (ch + gapy)
                else:
                    x = x0 + col * (cw + gapx)
                    y_base = y0 + row * (ch + gapy)
                p = ease_out(ramp(t, a_t + 0.55 + i * 0.13, 0.56))
                a = p * out_env
                if a <= 0.002:
                    continue
                spr = platform_card_sprite(key, name, desc, badge, accent, cw, ch, "wide")
                y = y_base + (1 - p) * 46
                paste(frame, spr, x, y, a)
            bp = ease_out(ramp(t, a_t + 1.55, 0.55)) * out_env
            draw_text(frame, "从小屏到大屏，体验始终一致", self.w / 2, 1512 + (1 - bp) * 14, "sans", 25, MUTED + (236,), tracking=1.0, anchor="mt", alpha=bp)
            # three reassurance pills
            labels = ["横屏自适应", "竖屏自适应", "本地缓存"]
            ws = [pill_sprite(p, size=20).width for p in labels]
            total = sum(ws) + 16 * 2
            px = (self.w - total) / 2
            for j, (lab, wdt) in enumerate(zip(labels, ws)):
                pp = ease_out(ramp(t, a_t + 1.8 + j * 0.1, 0.5)) * out_env
                paste(frame, pill_sprite(lab, size=20), px, 1580 + (1 - pp) * 12, pp)
                px += wdt + 16

    def scene_h1(self, frame: Image.Image, t: float, lt: float, a_t: float, b_t: float) -> None:
        self.draw_header(frame, t, a_t, b_t, "06  /  横屏 × 竖屏", MINT)
        if not self.vertical:
            self.draw_text_column(
                frame, t, a_t + 0.22, b_t - 0.04, self.w / 2, 84,
                "横屏  ×  竖屏", "一块屏幕，一种生活节奏",
                "在家、在路上，音乐都在手边。",
                None,
                title_size=74, body_size=26, align="center",
                kicker_color=MINT, gap_after_title=24, out=0.32,
            )
            lw, lt_y, ph_x, ph_y = 72, 362, 0, 292
            ph_x = self.w - 64 - self.phone_finale().ow
        else:
            self.draw_text_column(
                frame, t, a_t + 0.22, b_t - 0.04, self.w / 2, 96,
                "横屏  ×  竖屏", "一块屏幕，\n一种生活节奏",
                "在家、在路上，音乐都在手边。",
                None,
                title_size=70, body_size=25, align="center",
                kicker_color=MINT, gap_after_title=24, out=0.32,
            )
            lw, lt_y = 50, 464
            ph_x = self.w - 56 - self.phone_finale().ow
            ph_y = 1030
        out_env = ramp(b_t - t, 0.0, 0.34)
        # landscape window enters from the left
        p = ease_out(ramp(lt, 0.3, 0.85))
        a = p * out_env
        win = self.land_window_finale()
        # Hold both hero surfaces steady: their progress bars must never run
        # backwards during the shared finale shot.
        wx = lw - (1 - p) * 70
        wy = lt_y
        win.render(frame, 54, wx, wy, a)

        # phone enters from lower right
        p = ease_out(ramp(lt, 0.52, 0.9))
        a = p * out_env
        phone = self.phone_finale()
        px = ph_x + (1 - p) * 80
        py = ph_y + (1 - p) * 50
        paste_glow(frame, px + phone.ow / 2, py + phone.oh / 2, 420, (246, 150, 108), int(58 * a))
        phone.render(frame, 92, px, py, a)
        # balance the lower-left negative space in the tall cut with a compact
        # benefit list next to the overlapping devices
        if self.vertical:
            rows = [
                ("宽屏掌控", "歌单、队列、歌词同屏展开", MINT),
                ("随身竖屏", "单手触控，轻触即播", SKY),
                ("全终端", "横屏竖屏，自动适配", AMBER),
            ]
            for i, (head, desc, col) in enumerate(rows):
                pp = ease_out(ramp(lt, 1.15 + i * 0.14, 0.5)) * out_env
                if pp <= 0.002:
                    continue
                ry = 1192 + i * 112 + (1 - pp) * 16
                paste_glow(frame, 66, ry + 18, 24, col, int(120 * pp))
                dot = Image.new("RGBA", (10, 10), (0, 0, 0, 0))
                ImageDraw.Draw(dot).ellipse((1, 1, 8, 8), fill=col + (245,))
                paste(frame, dot, 61, ry + 13, pp)
                draw_text(frame, head, 88, ry, "sans_bold", 27, CREAM + (250,), anchor="lt", alpha=pp)
                draw_text(frame, desc, 88, ry + 40, "sans", 21, MUTED + (230,), anchor="lt", alpha=pp)
                if i < len(rows) - 1:
                    line = Image.new("RGBA", (470, 1), (255, 255, 255, 30))
                    paste(frame, line, 88, ry + 86, pp)

    def scene_h2(self, frame: Image.Image, t: float, lt: float, a_t: float, b_t: float) -> None:
        cx = self.w / 2
        env = ease_out(ramp(t, a_t + 0.05, 0.8))
        if not self.vertical:
            icon_cy, title_y, en_y, div_y, tag_y, lab_y, pills_y = 278, 406, 600, 678, 704, 828, 872
            icon_size, title_size = 186, 132
        else:
            icon_cy, title_y, en_y, div_y, tag_y, lab_y, pills_y = 670, 784, 980, 1060, 1090, 1212, 1258
            icon_size, title_size = 200, 122

        pulse = 0.5 + 0.5 * math.sin(t * 1.3)
        paste_glow(frame, cx, icon_cy + 8, 440, (238, 158, 92), int((94 + 24 * pulse) * env))
        paste_glow(frame, cx - 190, icon_cy + 60, 350, (48, 210, 178), int(58 * env))
        paste_glow(frame, cx + 200, icon_cy - 80, 330, (126, 108, 255), int(48 * env))
        self.draw_orbit_dots(frame, cx, icon_cy, t, env, scale=1.0 if not self.vertical else 1.06)

        p = ease_out(ramp(t, a_t + 0.12, 0.85))
        bob = 5 * math.sin(t * 1.15)
        icon = self.icon_at(icon_size)
        paste(frame, icon, cx - icon_size / 2, icon_cy - icon_size / 2 + (1 - p) * 22 + bob, p)

        p = ease_out(ramp(t, a_t + 0.3, 0.7))
        draw_text(frame, "小家音乐台", cx, title_y + (1 - p) * 26, "serif", title_size, CREAM + (255,), anchor="mt", alpha=p, line_gap=0.12)

        p = ease_out(ramp(t, a_t + 0.5, 0.65))
        draw_text(frame, "MiniHomeMusic", cx, en_y + (1 - p) * 18, "sans_bold", 32, (230, 239, 234, 225), tracking=9.5, anchor="mt", alpha=p)

        # accent divider
        p = ease_out(ramp(t, a_t + 0.68, 0.55))
        if p > 0.002:
            line = Image.new("RGBA", (96, 3), MINT + (235,))
            paste(frame, line, cx - 48, div_y, p)
            dot = Image.new("RGBA", (9, 9), (0, 0, 0, 0))
            ImageDraw.Draw(dot).ellipse((1, 1, 7, 7), fill=AMBER + (245,))
            paste(frame, dot, cx - 4.5, div_y - 3, p)

        p = ease_out(ramp(t, a_t + 0.82, 0.65))
        draw_text(frame, "把喜欢的歌，留在身边", cx, tag_y + (1 - p) * 18, "serif", 44, (242, 238, 224, 250), anchor="mt", alpha=p, line_gap=0.12)

        p = ease_out(ramp(t, a_t + 1.2, 0.55))
        draw_text(frame, "全终端支持", cx, lab_y, "sans_bold", 19, MINT + (235,), tracking=5.0, anchor="mt", alpha=p)

        # platform pills
        plats = [
            ("linux", "Linux", "#F6B868"),
            ("windows", "Windows", "#72C9FF"),
            ("macos", "macOS", "#F1E6C8"),
            ("android", "Android", "#6FE8C9"),
            ("ios", "iOS", "#A596FF"),
        ]
        sprites = [compact_platform_pill(k, n, a) for k, n, a in plats]
        gap = 16 if not self.vertical else 12
        if self.vertical:
            # fit comfortably in one row
            total = sum(s.width for s in sprites) + gap * 4
            if total > self.w - 72:
                # fall back to two balanced rows
                rows = [sprites[:3], sprites[3:]]
                yy = pills_y
                for r, row in enumerate(rows):
                    tw = sum(s.width for s in row) + gap * (len(row) - 1)
                    xx = (self.w - tw) / 2
                    for s in row:
                        pp = ease_out(ramp(t, a_t + 1.38 + r * 0.14, 0.5))
                        paste(frame, s, xx, yy + (1 - pp) * 12, pp)
                        xx += s.width + gap
                    yy += 52 + 12
                return
        total = sum(s.width for s in sprites) + gap * (len(sprites) - 1)
        xx = (self.w - total) / 2
        for i, s in enumerate(sprites):
            pp = ease_out(ramp(t, a_t + 1.38 + i * 0.08, 0.5))
            paste(frame, s, xx, pills_y + (1 - pp) * 12, pp)
            xx += s.width + gap

    # ---- compose & output -------------------------------------------------

    def compose(self, t: float, idx: int) -> Image.Image:
        frame = self.backdrop.render(t)
        A, B, C, D, E = T["A"], T["B"], T["C"], T["D"], T["E"]
        AI, OUT, VOICE = T["AI"], T["OUT"], T["VOICE"]
        F1, F2, F3 = T["F1"], T["F2"], T["F3"]
        G, H1, H2 = T["G"], T["H1"], T["H2"]
        if A[0] <= t < A[1]:
            self.scene_a(frame, t, t - A[0], A[1] - A[0])
        elif B[0] <= t < B[1]:
            self.scene_b(frame, t, t - B[0], B[1] - B[0], B[0], B[1])
        elif C[0] <= t < C[1]:
            self.scene_c(frame, t, t - C[0], C[1] - C[0], C[0], C[1])
        elif D[0] <= t < D[1]:
            self.scene_d(frame, t, t - D[0], D[1] - D[0], D[0], D[1])
        elif E[0] <= t < E[1]:
            self.scene_e(frame, t, t - E[0], E[1] - E[0], E[0], E[1])
        elif AI[0] <= t < AI[1]:
            self.scene_ai(frame, t, t - AI[0], AI[1] - AI[0], AI[0], AI[1])
        elif OUT[0] <= t < OUT[1]:
            self.scene_out(frame, t, t - OUT[0], OUT[1] - OUT[0], OUT[0], OUT[1])
        elif VOICE[0] <= t < VOICE[1]:
            self.scene_voice(frame, t, t - VOICE[0], VOICE[1] - VOICE[0], VOICE[0], VOICE[1])
        elif F1[0] <= t < F3[1]:
            self.scene_f(frame, t, t - F1[0], F1[0], F1[1], F2[0], F2[1], F3[0], F3[1])
        elif G[0] <= t < G[1]:
            self.scene_g(frame, t, t - G[0], G[0], G[1])
        elif H1[0] <= t < H1[1]:
            self.scene_h1(frame, t, t - H1[0], H1[0], H1[1])
        elif H2[0] <= t < H2[1] + 0.01:
            self.scene_h2(frame, t, t - H2[0], H2[0], H2[1])

        self.draw_footer(frame, t, idx)
        # Only fade out at the end; the opening cover is fully visible from
        # frame 0 so shared previews are never black.
        fade = 1.0 - smoothstep(DURATION - 1.6, DURATION - 0.2, t)
        if fade < 0.999:
            frame = Image.blend(Image.new("RGB", (self.w, self.h), (2, 7, 11)), frame, fade)
        return self.backdrop.finalize(frame, idx)

    def save_still(self, t: float, out_path: Path) -> None:
        idx = min(TOTAL_FRAMES - 1, int(round(t * FPS)))
        out_path.parent.mkdir(parents=True, exist_ok=True)
        self.compose(idx / FPS, idx).save(out_path, "PNG")
        print(f"still {out_path}  (t={idx / FPS:.2f}s)")


def run_ffmpeg(args: list[str], **kwargs) -> subprocess.CompletedProcess:
    return subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", *args], **kwargs)


def render_video(renderer: PromoRenderer, audio_path: Path, out_path: Path) -> None:
    out_path.parent.mkdir(parents=True, exist_ok=True)
    w, h = renderer.w, renderer.h
    cmd = [
        "ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
        "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{w}x{h}", "-r", str(FPS), "-i", "-",
        "-i", str(audio_path),
        "-map", "0:v:0", "-map", "1:a:0",
        "-c:v", "libx264", "-preset", "slow", "-crf", "17",
        "-pix_fmt", "yuv420p", "-profile:v", "high", "-level", "4.2",
        "-x264-params", "keyint=60:min-keyint=30:scenecut=0",
        "-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709",
        "-c:a", "aac", "-b:a", "256k", "-ar", "48000",
        "-t", f"{DURATION:.3f}", "-movflags", "+faststart",
        str(out_path),
    ]
    proc = subprocess.Popen(cmd, stdin=subprocess.PIPE)
    assert proc.stdin is not None
    start = time.time()
    try:
        for idx in range(TOTAL_FRAMES):
            t = idx / FPS
            frame = renderer.compose(t, idx)
            proc.stdin.write(frame.convert("RGB").tobytes())
            if idx % 60 == 0:
                elapsed = time.time() - start
                rate = (idx + 1) / max(elapsed, 1e-6)
                print(f"[{w}x{h}] frame {idx + 1}/{TOTAL_FRAMES}  ({rate:.1f} fps, {elapsed:.0f}s elapsed)", flush=True)
    finally:
        proc.stdin.close()
    rc = proc.wait()
    if rc != 0:
        raise SystemExit(f"ffmpeg exited with {rc}")
    print(f"wrote {out_path} in {time.time() - start:.0f}s", flush=True)


def build_audio_mix(audio_dir: Path, out_path: Path) -> None:
    """Mix the 78 s music bed with transition whooshes, sparkles and UI clicks."""
    music = audio_dir / ("music_bed_78.wav" if (audio_dir / "music_bed_78.wav").exists() else "music_bed.wav")
    whoosh = audio_dir / "whoosh.wav"
    sparkle = audio_dir / "sparkle.wav"
    click = audio_dir / "click.wav"
    cuts = [T[k][0] for k in ("B", "C", "D", "E", "AI", "OUT", "VOICE", "F1", "G", "H1", "H2")]
    whoosh_starts = [max(0.0, c - 0.34) for c in cuts]
    sparkles = [0.95, T["H2"][0] + 0.28]
    clicks = [5.60, 8.66, 10.75, 13.82, 24.90, 30.35, 31.15, 38.00]
    parts: list[str] = []
    # music bed (78 s source, trimmed and faded to the 76 s film)
    parts.append(
        f"[0:a]atrim=0:{DURATION:.3f},asetpts=PTS-STARTPTS,"
        f"afade=t=in:st=0:d=0.35,afade=t=out:st={DURATION - 1.8:.3f}:d=1.8,"
        "volume=0.95[m]"
    )
    mix_inputs = ["[m]"]
    # whooshes
    n = len(whoosh_starts)
    parts.append(f"[1:a]volume=0.26,asplit={n}" + "".join(f"[w{i}]" for i in range(n)))
    for i, st in enumerate(whoosh_starts):
        ms = int(round(st * 1000))
        parts.append(f"[w{i}]adelay={ms}|{ms}[wd{i}]")
        mix_inputs.append(f"[wd{i}]")
    # sparkles
    n = len(sparkles)
    parts.append(f"[2:a]volume=0.26,asplit={n}" + "".join(f"[s{i}]" for i in range(n)))
    for i, st in enumerate(sparkles):
        ms = int(round(st * 1000))
        parts.append(f"[s{i}]adelay={ms}|{ms}[sd{i}]")
        mix_inputs.append(f"[sd{i}]")
    # soft UI clicks
    n = len(clicks)
    parts.append(f"[3:a]volume=0.32,asplit={n}" + "".join(f"[c{i}]" for i in range(n)))
    for i, st in enumerate(clicks):
        ms = int(round(st * 1000))
        parts.append(f"[c{i}]adelay={ms}|{ms}[cd{i}]")
        mix_inputs.append(f"[cd{i}]")
    graph = ";".join(parts) + ";" + "".join(mix_inputs) + f"amix=inputs={len(mix_inputs)}:normalize=0:dropout_transition=0[a]"
    cmd = [
        "ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
        "-i", str(music), "-i", str(whoosh), "-i", str(sparkle), "-i", str(click),
        "-filter_complex", graph, "-map", "[a]",
        "-t", f"{DURATION:.3f}", "-ar", "48000", "-c:a", "pcm_s16le", str(out_path),
    ]
    subprocess.run(cmd, check=True)
    print(f"wrote audio mix {out_path}", flush=True)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--stills", help="comma separated times in seconds")
    parser.add_argument("--aspect", choices=["16x9", "9x16", "both"], default="both")
    parser.add_argument("--render", choices=["16x9", "9x16", "both"])
    parser.add_argument("--audio-only", action="store_true")
    parser.add_argument("--stills-dir", default=str(BUILD_DIR / "stills"))
    parser.add_argument("--out-dir", default=str(OUT_DIR))
    args = parser.parse_args()

    audio_mix = BUILD_DIR / "audio" / "promo_mix.wav"
    if args.audio_only or args.render:
        build_audio_mix(AUDIO_DIR, audio_mix)

    aspects = ["16x9", "9x16"] if args.aspect == "both" else [args.aspect]
    if args.stills:
        times = [float(x) for x in args.stills.split(",") if x.strip()]
        for aspect in aspects:
            renderer = PromoRenderer(1920, 1080) if aspect == "16x9" else PromoRenderer(1080, 1920)
            for t in times:
                renderer.save_still(t, Path(args.stills_dir) / f"{aspect}_{t:05.2f}.png")

    if args.render:
        targets = ["16x9", "9x16"] if args.render == "both" else [args.render]
        if not audio_mix.exists():
            build_audio_mix(AUDIO_DIR, audio_mix)
        out_dir = Path(args.out_dir)
        for aspect in targets:
            w, h = (1920, 1080) if aspect == "16x9" else (1080, 1920)
            renderer = PromoRenderer(w, h)
            out_path = out_dir / f"minihomemusic-promo-{aspect}.mp4"
            render_video(renderer, audio_mix, out_path)


if __name__ == "__main__":
    main()
