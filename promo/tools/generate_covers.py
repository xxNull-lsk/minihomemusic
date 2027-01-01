#!/usr/bin/env python3
"""Generate original demo album covers for the MiniHomeMusic promo film."""
from __future__ import annotations

import math
import random
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "client" / "build" / "promo_covers"
SIZE = 640
SS = 2  # supersampling factor

SANS_HEAVY = "/home/allan/.local/share/fonts/阿里巴巴普惠体/Alibaba-PuHuiTi-Heavy.ttf"
SANS_BOLD = "/home/allan/.local/share/fonts/阿里巴巴普惠体/Alibaba-PuHuiTi-Bold.ttf"
SANS_REG = "/home/allan/.local/share/fonts/阿里巴巴普惠体/Alibaba-PuHuiTi-Regular.ttf"
SERIF_BOLD = "/home/allan/.local/share/fonts/思源宋体 CN/SourceHanSerifCN-Bold-2.otf"
SERIF_REG = "/home/allan/.local/share/fonts/思源宋体 CN/SourceHanSerifCN-Regular-1.otf"


def font(path: str, size: int) -> ImageFont.FreeTypeFont:
    return ImageFont.truetype(path, size * SS)


def hex_rgb(value: str) -> tuple[int, int, int]:
    value = value.lstrip("#")
    return tuple(int(value[i : i + 2], 16) for i in (0, 2, 4))  # type: ignore[return-value]


def linear_gradient(w: int, h: int, top: str, bottom: str, angle: float = 90.0) -> Image.Image:
    """Linear gradient rendered as RGB."""
    c1 = np.array(hex_rgb(top), dtype=np.float32)
    c2 = np.array(hex_rgb(bottom), dtype=np.float32)
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    xx /= max(1, w - 1)
    yy /= max(1, h - 1)
    theta = math.radians(angle)
    t = xx * math.cos(theta) + yy * math.sin(theta)
    t = (t - t.min()) / max(1e-6, (t.max() - t.min()))
    arr = c1[None, None, :] * (1 - t[..., None]) + c2[None, None, :] * t[..., None]
    return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGB")


def add_radial(
    img: Image.Image,
    cx: float,
    cy: float,
    radius: float,
    color: str,
    alpha: float = 0.7,
    power: float = 1.8,
) -> Image.Image:
    w, h = img.size
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    dist = np.sqrt((xx - cx * w) ** 2 + (yy - cy * h) ** 2) / (radius * max(w, h))
    mask = np.clip(1 - dist, 0, 1) ** power * alpha
    arr = np.array(img.convert("RGB"), dtype=np.float32)
    c = np.array(hex_rgb(color), dtype=np.float32)
    arr = arr * (1 - mask[..., None]) + c[None, None, :] * mask[..., None]
    return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGB")


def add_grain(img: Image.Image, strength: float = 10.0, seed: int = 1) -> Image.Image:
    rng = np.random.default_rng(seed)
    arr = np.array(img, dtype=np.float32)
    noise = rng.normal(0, strength, arr.shape[:2])[..., None]
    arr = np.clip(arr + noise, 0, 255).astype(np.uint8)
    return Image.fromarray(arr, "RGB")


def paste_layer(base: Image.Image, layer: Image.Image, blur: float = 0.0) -> Image.Image:
    if blur > 0:
        layer = layer.filter(ImageFilter.GaussianBlur(blur))
    return Image.alpha_composite(base.convert("RGBA"), layer.convert("RGBA")).convert("RGB")


def vignette(img: Image.Image, strength: float = 0.55) -> Image.Image:
    w, h = img.size
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    nx = (xx / (w - 1) - 0.5) * 2
    ny = (yy / (h - 1) - 0.5) * 2
    d = np.clip(np.sqrt(nx * nx + ny * ny) * 0.72, 0, 1)
    mask = (d**2) * strength
    arr = np.array(img, dtype=np.float32)
    arr *= (1 - mask[..., None])
    return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGB")


def draw_text(
    img: Image.Image,
    xy: tuple[int, int],
    text: str,
    f: ImageFont.FreeTypeFont,
    fill: tuple[int, ...],
    anchor: str = "la",
    spacing: int = 4,
) -> Image.Image:
    layer = Image.new("RGBA", img.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    d.text(xy, text, font=f, fill=fill, anchor=anchor, spacing=spacing)
    return Image.alpha_composite(img.convert("RGBA"), layer).convert("RGB")


def base_canvas(top: str, bottom: str, angle: float = 90.0) -> Image.Image:
    W = SIZE * SS
    return linear_gradient(W, W, top, bottom, angle)


def finish(img: Image.Image, seed: int, vig: float = 0.55, grain: float = 5.0) -> Image.Image:
    img = img.resize((SIZE, SIZE), Image.Resampling.LANCZOS)
    img = add_grain(img, grain, seed)
    return vignette(img, vig)


# --------------------------------------------------------------------------- #
# Cover recipes
# --------------------------------------------------------------------------- #


def cover_evening_breeze() -> Image.Image:
    """晚风 — warm sunset over layered teal dunes."""
    W = SIZE * SS
    img = base_canvas("#F5A05A", "#1D4B58", 105)
    img = add_radial(img, 0.72, 0.34, 0.55, "#FFD9A0", 0.85, 1.6)
    # Sun
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    d.ellipse((W * 0.57, W * 0.19, W * 0.88, W * 0.50), fill=(255, 239, 200, 238))
    img = paste_layer(img, layer)
    # Dunes (bezier-like layered polygons)
    for i, (y0, col, amp) in enumerate(
        [
            (0.58, "#2E6E72", 0.05),
            (0.65, "#245861", 0.06),
            (0.74, "#173C48", 0.07),
            (0.84, "#0E2935", 0.08),
        ]
    ):
        layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        pts = [(0, W)]
        for x in range(0, W + 12, 12):
            t = x / W
            y = y0 + math.sin(t * math.pi * (1.25 + i * 0.25) + i) * amp + 0.035 * math.sin(
                t * 7 + i * 2
            )
            pts.append((x, y * W))
        pts += [(W, W)]
        d.polygon(pts, fill=hex_rgb(col) + (255,))
        img = paste_layer(img, layer)
    # Bird strokes
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    for bx, by, s in [(0.24, 0.30, 0.022), (0.32, 0.25, 0.016), (0.40, 0.32, 0.013)]:
        for sign in (-1, 1):
            d.arc(
                (bx * W + sign * s * W * 0.5 - s * W, by * W - s * W, bx * W + sign * s * W * 0.5 + s * W, by * W + s * W),
                200 if sign < 0 else 260,
                340 if sign < 0 else 280,
                fill=(20, 48, 58, 190),
                width=int(2.5 * SS),
            )
    img = paste_layer(img, layer, blur=0.6 * SS)
    # Typography
    img = draw_text(img, (int(W * 0.09), int(W * 0.72)), "晚风", font(SERIF_BOLD, 92), (255, 244, 229, 248))
    img = draw_text(img, (int(W * 0.095), int(W * 0.86)), "林深 · 夏夜来信", font(SANS_REG, 24), (255, 240, 220, 200))
    img = draw_text(img, (int(W * 0.92), int(W * 0.91)), "01", font(SANS_HEAVY, 34), (255, 236, 210, 120), anchor="ra")
    return finish(img, 11, 0.45)


def cover_starry_dream() -> Image.Image:
    """星河入梦 — deep indigo starfield with a crescent moon."""
    W = SIZE * SS
    img = base_canvas("#090D28", "#1D2459", 120)
    img = add_radial(img, 0.24, 0.28, 0.62, "#6A4BC2", 0.55, 2.0)
    img = add_radial(img, 0.80, 0.74, 0.55, "#1C7A93", 0.55, 2.0)
    # Nebula streaks
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    rng = random.Random(7)
    for _ in range(18):
        x = rng.uniform(0.05, 0.95) * W
        y = rng.uniform(0.05, 0.85) * W
        rw = rng.uniform(0.08, 0.3) * W
        rh = rng.uniform(0.02, 0.09) * W
        col = rng.choice([(122, 92, 255), (59, 160, 219), (255, 154, 190)])
        d.ellipse((x - rw, y - rh, x + rw, y + rh), fill=col + (rng.randint(20, 60),))
    img = paste_layer(img, layer, blur=32 * SS)
    # Stars
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    for _ in range(360):
        x = rng.uniform(0, W)
        y = rng.uniform(0, W * 0.9)
        r = rng.choice([1, 1, 1.5, 2, 3]) * SS
        a = rng.randint(90, 235)
        d.ellipse((x - r, y - r, x + r, y + r), fill=(255, 248, 232, a))
    # Big sparkle
    for cx, cy, s in [(0.68, 0.22, 0.035), (0.2, 0.56, 0.026), (0.82, 0.51, 0.022)]:
        x, y = cx * W, cy * W
        d.line((x - s * W, y, x + s * W, y), fill=(255, 247, 228, 210), width=SS)
        d.line((x, y - s * W, x, y + s * W), fill=(255, 247, 228, 210), width=SS)
        d.ellipse((x - s * W * 0.33, y - s * W * 0.33, x + s * W * 0.33, y + s * W * 0.33), fill=(255, 252, 244, 250))
    img = paste_layer(img, layer, blur=0.4 * SS)
    # Moon: crescent through offset masking
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    cx, cy, r = 0.71 * W, 0.31 * W, 0.13 * W
    d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=(255, 241, 199, 245))
    cut = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    dc = ImageDraw.Draw(cut)
    dc.ellipse((cx - r * 1.28, cy - r * 1.38, cx + r * 0.72, cy + r * 0.62), fill=(16, 20, 52, 255))
    layer = Image.alpha_composite(layer, cut)
    img = paste_layer(img, layer)
    # Mountain silhouettes
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    d.polygon(
        [(0, W), (0, W * 0.84), (W * 0.22, W * 0.75), (W * 0.4, W * 0.83), (W * 0.62, W * 0.71), (W * 0.83, W * 0.8), (W, W * 0.73), (W, W)],
        fill=(8, 11, 30, 255),
    )
    img = paste_layer(img, layer)
    img = draw_text(img, (int(W * 0.09), int(W * 0.10)), "星河入梦", font(SERIF_BOLD, 78), (255, 247, 230, 246))
    img = draw_text(img, (int(W * 0.095), int(W * 0.245)), "苏禾 · 夜航", font(SANS_REG, 24), (224, 225, 255, 190))
    img = draw_text(img, (int(W * 0.91), int(W * 0.91)), "02", font(SANS_HEAVY, 34), (236, 232, 255, 110), anchor="ra")
    return finish(img, 22, 0.52)


def cover_sunny_walk() -> Image.Image:
    """晴天漫步 — bright sky, clouds and a warm sun."""
    W = SIZE * SS
    img = base_canvas("#8FD2F0", "#F7E8C8", 120)
    img = add_radial(img, 0.2, 0.18, 0.55, "#FFF3C4", 0.8, 1.8)
    # Sun
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    d.ellipse((W * 0.67, W * 0.10, W * 0.86, W * 0.29), fill=(255, 244, 197, 245))
    img = paste_layer(img, layer)
    # Clouds
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    for cx, cy, scale, alpha in [(0.24, 0.30, 0.11, 235), (0.58, 0.40, 0.085, 220), (0.82, 0.48, 0.07, 200)]:
        for ox, oy, rx, ry in [(-0.9, 0.15, 0.75, 0.5), (0, -0.25, 0.9, 0.72), (0.95, 0.12, 0.8, 0.52), (0.3, 0.34, 0.95, 0.45)]:
            d.ellipse(
                ((cx + ox * scale * 0.6) * W - rx * scale * W, (cy + oy * scale * 0.6) * W - ry * scale * W,
                 (cx + ox * scale * 0.6) * W + rx * scale * W, (cy + oy * scale * 0.6) * W + ry * scale * W),
                fill=(255, 255, 250, alpha),
            )
    img = paste_layer(img, layer, blur=6 * SS)
    # Green hill + path
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    d.ellipse((-W * 0.3, W * 0.68, W * 0.85, W * 1.3), fill=(83, 150, 112, 255))
    d.ellipse((W * 0.42, W * 0.76, W * 1.3, W * 1.34), fill=(55, 117, 98, 255))
    d.polygon([(W * 0.46, W), (W * 0.62, W * 0.76), (W * 0.68, W * 0.76), (W * 0.72, W)], fill=(245, 221, 170, 240))
    img = paste_layer(img, layer, blur=1.2 * SS)
    # Leaves
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    rng = random.Random(4)
    for _ in range(16):
        x = rng.uniform(0.05, 0.9) * W
        y = rng.uniform(0.55, 0.8) * W
        s = rng.uniform(0.006, 0.012) * W
        d.ellipse((x - s, y - s * 0.45, x + s, y + s * 0.45), fill=(38, 96, 78, 160))
    img = paste_layer(img, layer, blur=1.5 * SS)
    img = draw_text(img, (int(W * 0.09), int(W * 0.70)), "晴天漫步", font(SERIF_BOLD, 76), (22, 62, 58, 246))
    img = draw_text(img, (int(W * 0.095), int(W * 0.835)), "陈屿 · 晴日手记", font(SANS_REG, 24), (24, 70, 64, 200))
    return finish(img, 33, 0.3, 4.5)


def cover_seaside_letter() -> Image.Image:
    """海边来信 — turquoise sea, horizon and a low sun."""
    W = SIZE * SS
    img = base_canvas("#F8D9B8", "#7CC7C6", 145)
    img = add_radial(img, 0.5, 0.52, 0.5, "#FFEBCB", 0.85, 1.8)
    # Sea
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    d.rectangle((0, W * 0.52, W, W), fill=(38, 132, 148, 230))
    d.rectangle((0, W * 0.52, W, W * 0.57), fill=(128, 196, 190, 220))
    for i in range(16):
        yy = W * (0.57 + i * 0.025)
        d.rectangle((0, yy, W, yy + (2 + i * 0.4) * SS), fill=(17, 95, 118, 38 + i * 4))
    img = paste_layer(img, layer, blur=1.0 * SS)
    # Sun on horizon
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    d.ellipse((W * 0.40, W * 0.37, W * 0.60, W * 0.57), fill=(255, 242, 214, 248))
    img = paste_layer(img, layer)
    # Sun reflection dashes
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    rng = random.Random(9)
    for i in range(22):
        yy = W * (0.55 + i * 0.018)
        half = W * (0.02 + i * 0.011) * rng.uniform(0.5, 1.0)
        xoff = rng.uniform(-0.02, 0.02) * W
        d.rounded_rectangle((W * 0.5 + xoff - half, yy, W * 0.5 + xoff + half, yy + 3.2 * SS), radius=3 * SS, fill=(255, 236, 201, 100 - i * 3))
    img = paste_layer(img, layer, blur=0.7 * SS)
    # Foreground wave arcs
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    for k in range(4):
        pts = []
        for x in range(0, W + 8, 8):
            t = x / W
            y = (0.80 + k * 0.045) * W + math.sin(t * (5 + k) + k * 1.3) * 0.016 * W
            pts.append((x, y))
        pts += [(W, W), (0, W)]
        d.polygon(pts, fill=(21, 98, 121, 95 + k * 35))
    img = paste_layer(img, layer, blur=1.0 * SS)
    img = draw_text(img, (int(W * 0.09), int(W * 0.79)), "海边来信", font(SERIF_BOLD, 78), (247, 241, 224, 250))
    img = draw_text(img, (int(W * 0.095), int(W * 0.915)), "许知 · 潮汐", font(SANS_REG, 23), (240, 245, 236, 215))
    return finish(img, 44, 0.34, 4.5)


def cover_city_glow() -> Image.Image:
    """城市微光 — neon bokeh over a night skyline."""
    W = SIZE * SS
    img = base_canvas("#180D35", "#3B1450", 100)
    img = add_radial(img, 0.22, 0.28, 0.55, "#C0398B", 0.55, 2.0)
    img = add_radial(img, 0.8, 0.45, 0.6, "#F28A4B", 0.5, 2.2)
    img = add_radial(img, 0.55, 0.85, 0.6, "#2689C9", 0.4, 2.0)
    # Bokeh
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    rng = random.Random(13)
    for _ in range(46):
        x, y = rng.uniform(0, W), rng.uniform(0.05, 0.8) * W
        r = rng.uniform(0.012, 0.065) * W
        col = rng.choice([(255, 170, 96), (255, 107, 154), (127, 189, 255), (255, 220, 168)])
        d.ellipse((x - r, y - r, x + r, y + r), fill=col + (rng.randint(25, 85),))
    img = paste_layer(img, layer, blur=5 * SS)
    # Skyline
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    x = 0.0
    rng = random.Random(21)
    while x < W:
        bw = rng.uniform(0.04, 0.085) * W
        bh = rng.uniform(0.15, 0.40) * W
        d.rectangle((x, W - bh, x + bw - 2 * SS, W), fill=(15, 9, 35, 255))
        for wy in range(int((W - bh) / (0.025 * W)), int(W / (0.025 * W))):
            for wx in range(2):
                if rng.random() > 0.55:
                    px = x + bw * (0.25 + 0.35 * wx)
                    py = wy * 0.025 * W + 0.008 * W
                    d.rectangle((px, py, px + 4 * SS, py + 3 * SS), fill=(255, 200, 120, rng.randint(90, 200)))
        x += bw
    img = paste_layer(img, layer, blur=0.6 * SS)
    img = draw_text(img, (int(W * 0.09), int(W * 0.09)), "城市微光", font(SERIF_BOLD, 78), (255, 240, 228, 246))
    img = draw_text(img, (int(W * 0.095), int(W * 0.225)), "白昼乐队 · 霓虹之前", font(SANS_REG, 22), (242, 219, 244, 195))
    return finish(img, 55, 0.5)


def cover_after_rain() -> Image.Image:
    """雨停之后 — raindrops on a blue window."""
    W = SIZE * SS
    img = base_canvas("#172C49", "#537A9B", 130)
    img = add_radial(img, 0.3, 0.28, 0.6, "#B7DCFF", 0.35, 2.1)
    img = add_radial(img, 0.72, 0.58, 0.5, "#FFD2A0", 0.45, 2.2)
    # Blurred lights behind glass
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    rng = random.Random(31)
    for _ in range(26):
        x, y = rng.uniform(0, W), rng.uniform(0.15, 0.9) * W
        r = rng.uniform(0.02, 0.075) * W
        col = rng.choice([(255, 204, 139), (159, 214, 255), (255, 156, 170)])
        d.ellipse((x - r, y - r, x + r, y + r), fill=col + (rng.randint(28, 75),))
    img = paste_layer(img, layer, blur=18 * SS)
    # Window frame
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    d.rectangle((0, 0, W * 0.06, W), fill=(11, 22, 37, 235))
    d.rectangle((W * 0.94, 0, W, W), fill=(11, 22, 37, 235))
    d.rectangle((0, W * 0.87, W, W), fill=(10, 20, 34, 242))
    img = paste_layer(img, layer, blur=2.5 * SS)
    # Raindrops and trails
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    for _ in range(90):
        x, y = rng.uniform(0.07, 0.93) * W, rng.uniform(0.04, 0.84) * W
        r = rng.uniform(2.5, 7.5) * SS
        d.ellipse((x - r, y - r * 1.25, x + r, y + r * 1.25), fill=(215, 238, 255, rng.randint(30, 95)))
        if rng.random() < 0.35:
            ln = rng.uniform(0.02, 0.09) * W
            d.line((x, y - r, x + rng.uniform(-5, 5) * SS, y - r - ln), fill=(210, 235, 255, 42), width=int(2 * SS))
    img = paste_layer(img, layer, blur=0.8 * SS)
    # Sharp highlights
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    for _ in range(18):
        x, y = rng.uniform(0.08, 0.92) * W, rng.uniform(0.05, 0.82) * W
        r = rng.uniform(2.5, 5.5) * SS
        d.ellipse((x - r, y - r * 1.2, x + r, y + r * 1.2), fill=(235, 247, 255, 130))
        d.ellipse((x - r * 0.5, y - r, x, y - r * 0.35), fill=(255, 255, 255, 200))
    img = paste_layer(img, layer, blur=0.3 * SS)
    img = draw_text(img, (int(W * 0.09), int(W * 0.73)), "雨停之后", font(SERIF_BOLD, 74), (248, 249, 244, 248))
    img = draw_text(img, (int(W * 0.095), int(W * 0.86)), "顾南 · 蓝色窗台", font(SANS_REG, 23), (224, 236, 246, 205))
    return finish(img, 66, 0.45)


def cover_evening_breeze_live() -> Image.Image:
    """晚风 (Live) — stage spotlights and a live tag."""
    W = SIZE * SS
    img = base_canvas("#160E26", "#42203C", 110)
    img = add_radial(img, 0.5, 0.25, 0.65, "#FFB35E", 0.55, 2.0)
    img = add_radial(img, 0.16, 0.68, 0.55, "#3E8ED0", 0.42, 2.2)
    img = add_radial(img, 0.84, 0.64, 0.55, "#E05086", 0.42, 2.2)
    # Light beams
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    for ox, spread, col, alpha in [
        (0.10, 0.30, (255, 181, 92), 60),
        (0.30, 0.25, (255, 226, 166), 55),
        (0.68, 0.28, (255, 132, 182), 52),
        (0.90, 0.30, (98, 170, 255), 60),
    ]:
        d.polygon([(ox * W, -0.05 * W), ((ox - spread) * W, W), ((ox + spread) * W, W)], fill=col + (alpha,))
    img = paste_layer(img, layer, blur=10 * SS)
    # Stage haze bands
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    for y, col, alpha in [(0.62, (255, 173, 117), 55), (0.72, (117, 166, 227), 40), (0.82, (16, 10, 30), 160)]:
        d.ellipse((-W * 0.2, y * W, W * 1.2, (y + 0.25) * W), fill=col + (alpha,))
    img = paste_layer(img, layer, blur=20 * SS)
    # Crowd silhouette
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    rng = random.Random(17)
    for _ in range(55):
        x = rng.uniform(0, W)
        y = rng.uniform(0.80, 0.92) * W
        r = rng.uniform(0.015, 0.03) * W
        d.ellipse((x - r, y - r, x + r, y + r), fill=(8, 5, 18, 255))
    d.rectangle((0, W * 0.88, W, W), fill=(8, 5, 18, 255))
    for _ in range(26):
        x, y = rng.uniform(0.05, 0.95) * W, rng.uniform(0.55, 0.85) * W
        r = rng.uniform(1.5, 2.8) * SS
        d.ellipse((x - r, y - r, x + r, y + r), fill=(255, 222, 170, rng.randint(90, 200)))
    img = paste_layer(img, layer, blur=0.7 * SS)
    # Live pill + text
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    d.rounded_rectangle((W * 0.08, W * 0.08, W * 0.34, W * 0.165), radius=W * 0.04, fill=(255, 244, 231, 235))
    img = paste_layer(img, layer)
    img = draw_text(img, (int(W * 0.21), int(W * 0.122)), "LIVE", font(SANS_HEAVY, 26), (71, 28, 53, 255), anchor="mm")
    img = draw_text(img, (int(W * 0.08), int(W * 0.70)), "晚风", font(SERIF_BOLD, 80), (255, 245, 232, 248))
    img = draw_text(img, (int(W * 0.32), int(W * 0.742)), "(Live)", font(SERIF_REG, 40), (255, 214, 176, 235))
    img = draw_text(img, (int(W * 0.085), int(W * 0.855)), "林深 · 夏夜现场", font(SANS_REG, 23), (242, 226, 232, 205))
    return finish(img, 77, 0.45)


def cover_simple(title: str, artist: str, c1: str, c2: str, motif: str, accent: str, seed: int) -> Image.Image:
    """Minimal typographic cover for extra online search results."""
    W = SIZE * SS
    img = base_canvas(c1, c2, 120)
    img = add_radial(img, 0.75, 0.2, 0.6, accent, 0.62, 1.8)
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    if motif == "rings":
        for i in range(7):
            r = (0.16 + i * 0.065) * W
            d.ellipse((W * 0.70 - r, W * 0.42 - r, W * 0.70 + r, W * 0.42 + r), outline=(255, 255, 255, 34), width=int(2.2 * SS))
    elif motif == "wave":
        for i in range(5):
            pts = [(x, (0.48 + i * 0.07) * W + math.sin(x / W * 9 + i * 1.2) * 0.055 * W) for x in range(0, W + 8, 8)]
            d.line(pts, fill=(255, 255, 255, 60), width=int(3 * SS))
    elif motif == "dots":
        for i in range(10):
            for j in range(7):
                x = (0.48 + i * 0.05) * W
                y = (0.18 + j * 0.055) * W
                rad = (0.006 + 0.003 * ((i + j) % 3)) * W
                d.ellipse((x - rad, y - rad, x + rad, y + rad), fill=(255, 255, 255, 58))
    elif motif == "sun":
        d.ellipse((W * 0.56, W * 0.14, W * 0.88, W * 0.46), fill=(255, 244, 218, 205))
        for y in (0.60, 0.66, 0.72, 0.78):
            d.rounded_rectangle((0, W * y, W, W * (y + 0.02)), radius=W * 0.01, fill=(10, 20, 35, 90))
    elif motif == "beam":
        d.polygon([(W * 0.72, 0), (W * 0.36, W), (W * 0.88, W)], fill=(255, 255, 255, 38))
        d.ellipse((W * 0.66, W * 0.16, W * 0.82, W * 0.32), fill=(255, 250, 236, 220))
    img = paste_layer(img, layer, blur=1.5 * SS)
    img = draw_text(img, (int(W * 0.08), int(W * 0.68)), title, font(SERIF_BOLD, 66), (255, 248, 236, 248))
    img = draw_text(img, (int(W * 0.085), int(W * 0.86)), artist, font(SANS_REG, 24), (255, 244, 230, 205))
    return finish(img, seed, 0.42, 4.5)


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    covers = {
        "local_a.png": cover_evening_breeze(),
        "local_b.png": cover_starry_dream(),
        "local_c.png": cover_sunny_walk(),
        "local_d.png": cover_seaside_letter(),
        "local_e.png": cover_city_glow(),
        "local_f.png": cover_after_rain(),
        "online_2001.png": cover_evening_breeze_live(),
        "online_2002.png": cover_simple("晚风", "林深", "#2E4A62", "#E9A46B", "wave", "#FFD6A0", 101),
        "online_2003.png": cover_simple("夏夜晚风", "苏禾", "#26325C", "#A35C8D", "dots", "#FFC0A8", 102),
        "online_2004.png": cover_simple("晚风吹过", "陈屿", "#0E4C55", "#CDB27A", "rings", "#FFF0C2", 103),
        "online_2005.png": cover_simple("晚风钢琴版", "白昼乐队", "#1A1C2E", "#536C9B", "beam", "#B9D6FF", 104),
        "online_2006.png": cover_simple("晚风与你", "许知", "#5D2E3F", "#F1A66E", "sun", "#FFE7BA", 105),
        "online_2007.png": cover_simple("晚风轻轻", "顾南", "#123A4E", "#4C98A6", "rings", "#B6F2EA", 106),
    }
    for name, image in covers.items():
        image.save(OUT / name, "PNG", optimize=True)
        print("wrote", OUT / name)


if __name__ == "__main__":
    main()
