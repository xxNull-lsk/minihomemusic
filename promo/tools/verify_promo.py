#!/usr/bin/env python3
"""Objective checks for the rendered MiniHomeMusic promo films.

- container/stream specs (resolution, fps, duration, codecs)
- audio loudness
- stills pulled from the final MP4s for visual review
- vinyl rotation speed estimated from final pixels (expected 12 RPM = 72 deg/s,
  measured across a 2.0 s window inside the 2.8 s normal-speed shot)
"""
from __future__ import annotations

import hashlib
import json
import math
import re
import shutil
import subprocess
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "promo" / "out"
VERIFY = ROOT / "promo" / "build" / "verify"

EXPECTED = {
    "16x9": dict(file="minihomemusic-promo-16x9.mp4", width=1920, height=1080),
    "9x16": dict(file="minihomemusic-promo-9x16.mp4", width=1080, height=1920),
}
STILL_TIMES = [1.8, 6.5, 13.4, 19.4, 23.4, 27.5, 32.7, 38.2, 45.0, 51.2, 56.5, 62.8, 70.0]
POSTER_TIMES = {"16x9": 62.8, "9x16": 62.8}
# One sampled frame inside each stable weather state of chapter 03
# (clear -> cloudy -> rain -> thunder -> snow -> clear night).
WEATHER_TIMES = [17.3, 18.25, 18.98, 19.72, 20.48, 21.25]

# Vinyl disc centres in final-frame pixels (full frameless client window).
VINYL_CENTERS = {"16x9": (1361, 516), "9x16": (642, 919)}
VINYL_RADII = {"16x9": 48, "9x16": 40}


def run(cmd: list[str]) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, check=True)


def ffprobe(path: Path) -> dict:
    cp = run([
        "ffprobe", "-v", "error", "-print_format", "json", "-show_format", "-show_streams", str(path),
    ])
    return json.loads(cp.stdout)


def extract_frame(video: Path, t: float, out: Path) -> Image.Image:
    out.parent.mkdir(parents=True, exist_ok=True)
    run(["ffmpeg", "-y", "-hide_banner", "-loglevel", "error", "-ss", f"{t:.3f}", "-i", str(video), "-frames:v", "1", str(out)])
    return Image.open(out).convert("RGB")


def measure_loudness(video: Path) -> dict:
    cp = subprocess.run(
        ["ffmpeg", "-hide_banner", "-nostats", "-i", str(video), "-filter_complex", "ebur128=peak=true", "-f", "null", "-"],
        stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
    )
    text = cp.stderr
    summary = text[text.rfind("Integrated loudness:"):] if "Integrated loudness:" in text else text
    m_i = re.search(r"I:\s*(-?[\d.]+)\s*LUFS", summary)
    m_lra = re.search(r"LRA:\s*(-?[\d.]+)\s*LU", summary)
    m_peak = re.search(r"Peak:\s*(-?[\d.]+)\s*dBFS", summary)
    return {
        "integrated_lufs": float(m_i.group(1)) if m_i else None,
        "lra_lu": float(m_lra.group(1)) if m_lra else None,
        "true_peak_dbfs": float(m_peak.group(1)) if m_peak else None,
    }


def estimate_rotation(video: Path, t1: float, t2: float, center: tuple[int, int], radius: int = 68) -> dict:
    """Estimate clockwise rotation between two final frames via label matching."""
    work = VERIFY / "_rot"
    work.mkdir(parents=True, exist_ok=True)
    a_img = extract_frame(video, t1, work / "a.png")
    b_img = extract_frame(video, t2, work / "b.png")
    cx, cy = center
    half = radius + 6

    def crop_gray(img: Image.Image) -> np.ndarray:
        c = img.crop((cx - half, cy - half, cx + half, cy + half)).convert("L")
        return np.asarray(c, dtype=np.float32)

    a = crop_gray(a_img)
    b = crop_gray(b_img)
    size = a.shape[0]
    yy, xx = np.mgrid[0:size, 0:size].astype(np.float32)
    c = (size - 1) / 2
    mask = ((xx - c) ** 2 + (yy - c) ** 2) <= radius * radius
    base = Image.fromarray(a.astype(np.uint8), "L")

    def corr(theta: float) -> float:
        # PIL rotates counter-clockwise for positive angles, so -theta is clockwise.
        rot = np.asarray(base.rotate(-theta, resample=Image.Resampling.BICUBIC, center=(c, c)), dtype=np.float32)
        x = rot[mask] - rot[mask].mean()
        y = b[mask] - b[mask].mean()
        denom = float(np.sqrt((x * x).sum() * (y * y).sum()))
        return float((x * y).sum() / denom) if denom > 1e-6 else 0.0

    coarse = [(round(corr(th), 5), th) for th in np.arange(-180, 180, 2.0)]
    best_c, best_th = max(coarse)
    fine = [(round(corr(th), 5), round(float(th), 2)) for th in np.arange(best_th - 2.0, best_th + 2.01, 0.1)]
    best_c, best_th = max(fine)
    # also report the zero-rotation correlation for contrast
    return {
        "t1": t1, "t2": t2, "window_s": round(t2 - t1, 3),
        "center": list(center), "mask_radius_px": radius,
        "estimated_clockwise_deg": best_th, "correlation": best_c,
        "zero_rotation_correlation": round(corr(0.0), 5),
    }


def make_contact_sheet(images: list[Image.Image], labels: list[str], cols: int, cell_w: int, out: Path) -> None:
    cell_h = int(round(cell_w * images[0].height / images[0].width))
    rows = math.ceil(len(images) / cols)
    sheet = Image.new("RGB", (cols * cell_w, rows * cell_h), (6, 12, 16))
    d = ImageDraw.Draw(sheet)
    for i, (img, label) in enumerate(zip(images, labels)):
        x, y = (i % cols) * cell_w, (i // cols) * cell_h
        sheet.paste(img.resize((cell_w, cell_h), Image.Resampling.LANCZOS), (x, y))
        d.rectangle((x + 8, y + 8, x + 8 + 8 * len(label) + 14, y + 32), fill=(4, 12, 16))
        d.text((x + 14, y + 13), label, fill=(238, 246, 240))
    sheet.save(out, "JPEG", quality=92)


def main() -> None:
    if VERIFY.exists():
        shutil.rmtree(VERIFY)
    VERIFY.mkdir(parents=True, exist_ok=True)
    report: dict = {"films": {}, "checks": []}
    for aspect, spec in EXPECTED.items():
        video = OUT / spec["file"]
        if not video.exists():
            raise SystemExit(f"missing {video}")
        meta = ffprobe(video)
        v = next(s for s in meta["streams"] if s["codec_type"] == "video")
        a = next(s for s in meta["streams"] if s["codec_type"] == "audio")
        duration = float(meta["format"]["duration"])
        fps_num, fps_den = (int(x) for x in v["r_frame_rate"].split("/"))
        fps = fps_num / fps_den
        info = {
            "file": str(video.relative_to(ROOT)),
            "size_bytes": video.stat().st_size,
            "duration_s": duration,
            "video": {
                "codec": v["codec_name"], "profile": v.get("profile"), "width": v["width"], "height": v["height"],
                "pix_fmt": v["pix_fmt"], "fps": fps, "frames": int(v.get("nb_frames", 0)),
            },
            "audio": {
                "codec": a["codec_name"], "sample_rate": int(a["sample_rate"]), "channels": a["channels"],
                "bit_rate": int(a.get("bit_rate", 0)), "duration_s": float(a.get("duration", 0)),
            },
            "loudness": measure_loudness(video),
        }
        report["films"][aspect] = info

        def check(name: str, ok: bool, detail: str = "") -> None:
            report["checks"].append({"aspect": aspect, "name": name, "ok": bool(ok), "detail": detail})

        # Opening cover/home page must be visible from frame 0 (not black).
        first_img = extract_frame(video, 0.0, VERIFY / aspect / "first_frame.png")
        first_arr = np.asarray(first_img.convert("RGB"), dtype=np.float32)
        luma = 0.2126 * first_arr[..., 0] + 0.7152 * first_arr[..., 1] + 0.0722 * first_arr[..., 2]
        mean_luma = float(luma.mean())
        bright_fraction = float((luma > 35.0).mean())
        report.setdefault("first_frame", {})[aspect] = {
            "mean_luma": round(mean_luma, 1),
            "bright_fraction": round(bright_fraction, 3),
        }
        check("first frame cover visible (not black)", mean_luma >= 60.0 and bright_fraction >= 0.70,
              f"mean luma {mean_luma:.1f}/255, pixels >35 luma {bright_fraction * 100:.0f}%")

        check("resolution", v["width"] == spec["width"] and v["height"] == spec["height"], f"{v['width']}x{v['height']}")
        check("video codec h264", v["codec_name"] == "h264" and v["pix_fmt"] == "yuv420p", f"{v['codec_name']} {v['pix_fmt']}")
        check("30 fps", abs(fps - 30.0) < 0.01, f"{fps:.3f}")
        check("duration 76.000s", abs(duration - 76.0) <= 0.06, f"{duration:.3f}s")
        check("audio aac 48k stereo", a["codec_name"] == "aac" and int(a["sample_rate"]) == 48000 and a["channels"] == 2,
              f"{a['codec_name']} {a['sample_rate']}Hz {a['channels']}ch {int(a.get('bit_rate', 0)) // 1000}kbps")
        lu = info["loudness"]
        check("loudness sane (-17..-12 LUFS)", lu["integrated_lufs"] is not None and -17 <= lu["integrated_lufs"] <= -12, str(lu))
        check("no clipping (true peak <= -0.5 dBTP)", lu["true_peak_dbfs"] is not None and lu["true_peak_dbfs"] <= -0.5, str(lu.get("true_peak_dbfs")))

        # Stills from the final MP4 + contact sheet.
        imgs, labels = [], []
        for t in STILL_TIMES:
            frame = extract_frame(video, t, VERIFY / aspect / f"t{t:05.2f}.jpg")
            imgs.append(frame)
            labels.append(f"{t:05.2f}s")
        make_contact_sheet(imgs, labels, cols=5, cell_w=384, out=VERIFY / f"contact_{aspect}.jpg")

        # Poster frame (shared-device hero shot) taken straight from the MP4.
        poster = OUT / f"poster-{aspect}.png"
        extract_frame(video, POSTER_TIMES[aspect], poster)
        info["poster"] = {"file": str(poster.relative_to(ROOT)), "t": POSTER_TIMES[aspect]}

        # Vinyl rotation on screen: 12 RPM -> 72 deg/s -> 144 deg over 2.0 s.
        rot = estimate_rotation(video, 22.2, 24.2, VINYL_CENTERS[aspect], radius=VINYL_RADII[aspect])
        expected = 72.0 * rot["window_s"]
        diff = rot["estimated_clockwise_deg"] - expected
        rot["expected_clockwise_deg"] = expected
        rot["error_deg"] = round(diff, 2)
        report.setdefault("vinyl_rotation", {})[aspect] = rot
        check("vinyl 12 RPM on-screen (2.0 s window)", abs(diff) <= 8.0 and rot["correlation"] > 0.5,
              f"estimated {rot['estimated_clockwise_deg']} deg vs expected {expected:.1f} deg (err {diff:+.2f}), corr {rot['correlation']}")

        # Weather time-lapse: six distinct states must visibly sweep chapter 03.
        weather_arrays = [
            np.asarray(extract_frame(video, wt, VERIFY / aspect / f"weather_{wt:05.2f}.png"), dtype=np.float32)
            for wt in WEATHER_TIMES
        ]
        diffs = []
        for prev_arr, cur_arr in zip(weather_arrays, weather_arrays[1:]):
            d = np.abs(cur_arr - prev_arr)
            diffs.append((float(d.mean()), float((d.max(axis=2) > 15).mean())))
        min_mean = min(m for m, _ in diffs)
        min_changed = min(c for _, c in diffs)
        report.setdefault("weather_timelapse", {})[aspect] = {
            "times": WEATHER_TIMES,
            "adjacent_mean_abs_diff": [round(m, 2) for m, _ in diffs],
            "adjacent_changed_fraction": [round(c, 3) for _, c in diffs],
        }
        check("weather time-lapse switches six states", min_mean >= 5.0 and min_changed >= 0.12,
              f"min adjacent mean diff {min_mean:.1f}/255, min changed pixels {min_changed * 100:.0f}%")

    (OUT / "verify.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    hashed = [OUT / spec["file"] for spec in EXPECTED.values()]
    hashed += [OUT / f"poster-{aspect}.png" for aspect in EXPECTED]
    hashed.append(OUT / "verify.json")
    sums = [
        f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.name}"
        for path in hashed
    ]
    (OUT / "SHA256SUMS").write_text("\n".join(sums) + "\n")
    print(json.dumps(report, ensure_ascii=False, indent=2))
    failed = [c for c in report["checks"] if not c["ok"]]
    print(f"\n{len(report['checks']) - len(failed)}/{len(report['checks'])} checks passed")
    if failed:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
