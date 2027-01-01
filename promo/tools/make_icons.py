#!/usr/bin/env python3
"""Build MiniHomeMusic promo platform glyphs and the contact sheet.

Outputs (all under promo/build/icons/):
  linux.svg / linux.png
  windows.svg / windows.png
  macos.svg / macos.png
  android.svg / android.png
  ios.svg / ios.png
  contact_sheet.png

The SVGs are hand-authored, pure-white vector marks on a transparent
512x512 canvas. rsvg-convert rasterizes them; Pillow composes the sheet.
"""

from __future__ import annotations

import shutil
import subprocess
import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

HERE = Path(__file__).resolve().parent
PROMO = HERE.parent
OUT_DIR = PROMO / "build" / "icons"

WHITE = "#ffffff"
CANVAS = 512

# ---------------------------------------------------------------------------
# Vector marks (512 x 512, transparent background, white only)
# ---------------------------------------------------------------------------

LINUX_SVG = f"""<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 512 512">
  <title>Linux / Tux</title>
  <defs>
    <mask id="tux" maskUnits="userSpaceOnUse" x="0" y="0" width="512" height="512">
      <rect width="512" height="512" fill="#000000"/>
      <g fill="{WHITE}">
        <ellipse cx="256" cy="150" rx="84" ry="80"/>
        <path d="M256 186 C202 186 178 236 174 312 C170 384 200 444 256 444 C312 444 342 384 338 312 C334 236 310 186 256 186 Z"/>
        <path d="M190 300 C166 304 138 334 122 370 C110 396 110 418 122 425 C134 431 152 414 168 388 C183 364 194 332 198 306 Z"/>
        <path d="M322 300 C346 304 374 334 390 370 C402 396 402 418 390 425 C378 431 360 414 344 388 C329 364 318 332 314 306 Z"/>
        <path d="M250 408 C218 408 170 430 126 441 C96 448 70 456 68 468 C66 482 96 488 132 482 C168 476 208 474 248 482 C254 462 258 432 250 408 Z"/>
        <path d="M262 408 C294 408 342 430 386 441 C416 448 442 456 444 468 C446 482 416 488 380 482 C344 476 304 474 264 482 C258 462 254 432 262 408 Z"/>
      </g>
      <g fill="#000000">
        <circle cx="224" cy="140" r="12.5"/>
        <circle cx="288" cy="140" r="12.5"/>
        <path d="M256 148 C266 148 284 156 286 166 C288 176 268 186 256 190 C244 186 224 176 226 166 C228 156 246 148 256 148 Z"/>
        <path d="M256 254 C228 254 214 286 210 332 C206 376 224 406 256 406 C288 406 306 376 302 332 C298 286 284 254 256 254 Z"/>
      </g>
    </mask>
  </defs>
  <g transform="translate(0 -21)">
    <rect width="512" height="512" fill="{WHITE}" mask="url(#tux)"/>
  </g>
</svg>
"""

WINDOWS_SVG = f"""<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 512 512">
  <title>Windows</title>
  <g fill="{WHITE}">
    <rect x="80" y="80" width="167" height="167" rx="8"/>
    <rect x="265" y="80" width="167" height="167" rx="8"/>
    <rect x="80" y="265" width="167" height="167" rx="8"/>
    <rect x="265" y="265" width="167" height="167" rx="8"/>
  </g>
</svg>
"""

# Apple mark, adapted from the Font Awesome 6 Apple path (CC BY 4.0),
# scaled and centred on the 512 canvas.
MACOS_SVG = f"""<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 512 512">
  <title>macOS / Apple</title>
  <path fill="{WHITE}" transform="translate(88 34.6) scale(0.866)"
    d="M318.7 268.7c-.2-36.7 16.4-64.4 50-84.8-18.8-26.9-47.2-41.7-84.7-44.6-35.5-2.8-74.3 20.7-88.5 20.7-15 0-49.4-19.7-76.4-19.7C63.3 141.2 4 184.8 4 273.5q0 39.3 14.4 81.2c12.8 36.7 59 126.7 107.2 125.2 25.2-.6 43-17.9 75.8-17.9 31.8 0 48.3 17.9 76.4 17.9 48.6-.7 90.4-82.5 102.6-119.3-65.2-30.7-61.7-90-61.7-91.9zm-56.6-164.2c27.3-32.4 24.8-61.9 24-72.5-24.1 1.4-52 16.4-67.9 34.9-17.5 19.8-27.8 44.3-25.6 71.9 26.1 2 49.9-11.4 69.5-34.3z"/>
</svg>
"""

ANDROID_SVG = f"""<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 512 512">
  <title>Android</title>
  <defs>
    <mask id="android-head" maskUnits="userSpaceOnUse" x="0" y="0" width="512" height="512">
      <rect width="512" height="512" fill="#000000"/>
      <path fill="{WHITE}" d="M118 244 A138 138 0 0 1 394 244 Z"/>
      <circle cx="198" cy="184" r="15" fill="#000000"/>
      <circle cx="314" cy="184" r="15" fill="#000000"/>
    </mask>
  </defs>
  <g fill="{WHITE}" transform="translate(0 -12.5)">
    <path d="M180 146 L136 70" fill="none" stroke="{WHITE}" stroke-width="18" stroke-linecap="round"/>
    <path d="M332 146 L376 70" fill="none" stroke="{WHITE}" stroke-width="18" stroke-linecap="round"/>
    <rect width="512" height="512" fill="{WHITE}" mask="url(#android-head)"/>
    <path d="M174 270 H338 A22 22 0 0 1 360 292 V366 C360 404 330 432 292 432 H220 C182 432 152 404 152 366 V292 A22 22 0 0 1 174 270 Z"/>
    <rect x="88" y="278" width="42" height="118" rx="21"/>
    <rect x="382" y="278" width="42" height="118" rx="21"/>
    <rect x="180" y="418" width="44" height="58" rx="22"/>
    <rect x="288" y="418" width="44" height="58" rx="22"/>
  </g>
</svg>
"""

IOS_SVG = f"""<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 512 512">
  <title>iOS / iPhone</title>
  <g fill="none" stroke="{WHITE}" stroke-width="18">
    <rect x="140" y="52" width="232" height="406" rx="60"/>
  </g>
  <rect x="222" y="86" width="68" height="20" rx="10" fill="{WHITE}"/>
  <rect x="219" y="416" width="74" height="9" rx="4.5" fill="{WHITE}"/>
</svg>
"""

ICONS = [
    ("linux", "Linux", LINUX_SVG),
    ("windows", "Windows", WINDOWS_SVG),
    ("macos", "macOS", MACOS_SVG),
    ("android", "Android", ANDROID_SVG),
    ("ios", "iOS", IOS_SVG),
]

# ---------------------------------------------------------------------------
# Rasterization + contact sheet
# ---------------------------------------------------------------------------

FONT_CANDIDATES = {
    "bold": [
        "/usr/share/fonts/noto/NotoSans-Bold.ttf",
        "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
        "/usr/share/fonts/TTF/DejaVuSans-Bold.ttf",
    ],
    "medium": [
        "/usr/share/fonts/noto/NotoSans-Medium.ttf",
        "/usr/share/fonts/noto/NotoSans-Regular.ttf",
        "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
        "/usr/share/fonts/TTF/DejaVuSans.ttf",
    ],
}


def find_font(weight: str) -> str:
    for candidate in FONT_CANDIDATES[weight]:
        if Path(candidate).exists():
            return candidate
    raise FileNotFoundError(f"No usable {weight} font found")


def render_svg(svg_path: Path, png_path: Path) -> None:
    subprocess.run(
        [
            "rsvg-convert",
            "--format=png",
            "--width=512",
            "--height=512",
            "--output",
            str(png_path),
            str(svg_path),
        ],
        check=True,
    )


def tracked_text(draw: ImageDraw.ImageDraw, xy, text, font, fill, tracking=0.0, anchor="l"):
    """Draw text with extra letter tracking. anchor: l, m, r (vertical centre)."""
    widths = [draw.textlength(ch, font=font) for ch in text]
    total = sum(widths) + tracking * max(0, len(text) - 1)
    x, y = xy
    if anchor == "m":
        x -= total / 2
    elif anchor == "r":
        x -= total
    for ch, width in zip(text, widths):
        draw.text((x, y), ch, font=font, fill=fill, anchor="lm")
        x += width + tracking
    return total


def vertical_gradient(size, top, bottom):
    width, height = size
    base = Image.new("RGBA", size)
    pixels = base.load()
    for y in range(height):
        t = y / (height - 1)
        # ease the blend slightly so the middle stays rich and the bottom falls away
        ease = t * t * (3 - 2 * t)
        colour = tuple(round(top[i] + (bottom[i] - top[i]) * ease) for i in range(3)) + (255,)
        for x in range(width):
            pixels[x, y] = colour
    return base


def make_contact_sheet(icon_paths, labels, out_path: Path) -> None:
    W, H = 1280, 512
    sheet = vertical_gradient((W, H), (17, 22, 31), (6, 9, 14))

    # Soft cool pool of light behind the icon row.
    glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse((60, 40, W - 60, 420), fill=(92, 124, 176, 34))
    gd.ellipse((250, 96, 1030, 360), fill=(126, 156, 204, 22))
    glow = glow.filter(ImageFilter.GaussianBlur(92))
    sheet = Image.alpha_composite(sheet, glow)

    # Per-column halo for gentle separation.
    halo = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    hd = ImageDraw.Draw(halo)
    centres = [128, 384, 640, 896, 1152]
    for cx in centres:
        hd.ellipse((cx - 104, 122, cx + 104, 316), fill=(150, 180, 226, 20))
    halo = halo.filter(ImageFilter.GaussianBlur(46))
    sheet = Image.alpha_composite(sheet, halo)

    draw = ImageDraw.Draw(sheet, "RGBA")
    muted = (128, 142, 162, 255)
    faint = (255, 255, 255, 20)
    label_colour = (244, 247, 252, 255)
    index_colour = (112, 128, 150, 255)

    bold18 = ImageFont.truetype(find_font("bold"), 18)
    bold30 = ImageFont.truetype(find_font("bold"), 30)
    medium14 = ImageFont.truetype(find_font("medium"), 14)
    medium12 = ImageFont.truetype(find_font("medium"), 12)

    # Header
    brand_w = tracked_text(draw, (60, 47), "MINIHOMEMUSIC", bold18, (238, 243, 250, 255), tracking=2.6)
    draw.text((60 + brand_w + 20, 47), "/", font=bold18, fill=(84, 99, 121, 255), anchor="lm")
    tracked_text(draw, (60 + brand_w + 44, 47), "PLATFORM GLYPHS", medium14, muted, tracking=2.4)
    tracked_text(
        draw,
        (W - 60, 47),
        "512 × 512   ·   WHITE MONOCHROME",
        medium12,
        muted,
        tracking=1.8,
        anchor="r",
    )

    # Header rule + column rules
    draw.line((60, 84, W - 60, 84), fill=(255, 255, 255, 30), width=1)
    for x in (256, 512, 768, 1024):
        draw.line((x, 112, x, 438), fill=faint, width=1)

    # Icons
    icon_size = 184
    icon_top = 122
    for index, ((icon_id, label, _svg), cx) in enumerate(zip(ICONS, centres), start=1):
        icon = Image.open(icon_paths[icon_id]).convert("RGBA")
        icon = icon.resize((icon_size, icon_size), Image.Resampling.LANCZOS)
        sheet.alpha_composite(icon, (cx - icon_size // 2, icon_top))

        # Divider tick + label + index
        draw.line((cx - 16, 336, cx + 16, 336), fill=(255, 255, 255, 70), width=2)
        draw.text((cx, 374), labels[icon_id], font=bold30, fill=label_colour, anchor="mm")
        tracked_text(draw, (cx, 414), f"{index:02d}", medium12, index_colour, tracking=2.2, anchor="m")

    sheet.convert("RGB").save(out_path, "PNG", optimize=True)


def validate_icon(png_path: Path) -> dict:
    im = Image.open(png_path).convert("RGBA")
    if im.size != (CANVAS, CANVAS):
        raise AssertionError(f"{png_path.name}: expected 512x512, got {im.size}")
    alpha = im.getchannel("A")
    hist = alpha.histogram()
    total = CANVAS * CANVAS
    visible = total - hist[0]
    coverage = visible / total
    if coverage < 0.05 or coverage > 0.55:
        raise AssertionError(f"{png_path.name}: unexpected coverage {coverage:.1%}")
    for corner in ((0, 0), (511, 0), (0, 511), (511, 511)):
        if alpha.getpixel(corner) != 0:
            raise AssertionError(f"{png_path.name}: corner {corner} is not transparent")
    # Every visible pixel must be pure white; transparent pixels may carry any RGB.
    visible_mask = alpha.point(lambda value: 255 if value > 0 else 0)
    white = Image.new("RGB", im.size, (255, 255, 255))
    non_white = ImageChops.difference(im.convert("RGB"), white)
    non_white = Image.composite(non_white, Image.new("RGB", im.size, (0, 0, 0)), visible_mask)
    if non_white.getbbox() is not None:
        raise AssertionError(f"{png_path.name}: visible pixel is not pure white")
    bbox = im.getbbox()
    return {
        "coverage": coverage,
        "bbox": bbox,
        "solid_alpha": hist[255] / total,
    }


def main() -> int:
    if shutil.which("rsvg-convert") is None:
        print("error: rsvg-convert is required", file=sys.stderr)
        return 1
    OUT_DIR.mkdir(parents=True, exist_ok=True)

    icon_paths = {}
    labels = {}
    for icon_id, label, svg in ICONS:
        svg_path = OUT_DIR / f"{icon_id}.svg"
        png_path = OUT_DIR / f"{icon_id}.png"
        svg_path.write_text(svg, encoding="utf-8")
        render_svg(svg_path, png_path)
        icon_paths[icon_id] = png_path
        labels[icon_id] = label
        stats = validate_icon(png_path)
        print(
            f"{icon_id:8s} {png_path.stat().st_size:6d} B  "
            f"coverage={stats['coverage']:.1%}  bbox={stats['bbox']}  solid={stats['solid_alpha']:.1%}"
        )

    sheet_path = OUT_DIR / "contact_sheet.png"
    make_contact_sheet(icon_paths, labels, sheet_path)
    with Image.open(sheet_path) as sheet:
        if sheet.size != (1280, 512) or sheet.mode != "RGB":
            raise AssertionError(f"contact sheet is {sheet.size} {sheet.mode}")
    print(f"sheet    {sheet_path.stat().st_size:6d} B  1280x512 RGB")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
