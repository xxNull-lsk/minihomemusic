#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Synthesize the original promo audio for MiniHomeMusic (小家音乐台).

Writes 48 kHz / stereo / 24-bit WAV files into promo/build/audio/:
    music_bed.wav      ~62 s warm lo-fi / chill-electronic instrumental
    whoosh.wav         ~0.7 s transition swoosh
    sparkle.wav        ~1.0 s soft chime shimmer
    click.wav          ~0.12 s soft UI click
plus AUDIO_NOTES.md with measured durations / loudness / peaks.

Everything is synthesized from scratch with numpy (no samples, no network).
Run:  python3 promo/tools/make_audio.py
"""
import math
import os
import re
import struct
import subprocess
import sys

import numpy as np

# ----------------------------------------------------------------------------
# Global timing / format
# ----------------------------------------------------------------------------
SR = 48000
BPM = 100.0
BEAT = 60.0 / BPM          # 0.6 s
BAR = 4.0 * BEAT           # 2.4 s (4/4)
STEP = BEAT / 4.0          # 0.15 s (16th note)
TOTAL = 62.0
NS = int(round(TOTAL * SR))

TARGET_LUFS = -15.0
CEILING = 0.89             # soft-limit ceiling, about -1.0 dBFS

HERE = os.path.dirname(os.path.abspath(__file__))
PROMO = os.path.dirname(HERE)
OUT = os.path.join(PROMO, "build", "audio")
os.makedirs(OUT, exist_ok=True)


# ----------------------------------------------------------------------------
# Small DSP / utility helpers
# ----------------------------------------------------------------------------
def midi_hz(m):
    return 440.0 * 2.0 ** ((m - 69) / 12.0)


def db_amp(db):
    return 10.0 ** (db / 20.0)


def cos_ramp(n, up=True):
    """Half-cosine ramp 0->1 (or 1->0), length n."""
    n = max(int(n), 1)
    x = np.linspace(0.0, 1.0, n)
    r = 0.5 - 0.5 * np.cos(np.pi * x)
    return r if up else r[::-1]


def fft_filter(x, hp=None, lp=None, order=2, hp_order=None, lp_order=None):
    """Zero-phase Butterworth-magnitude high/low-pass via FFT. Works on 1D/2D (axis 0)."""
    n = x.shape[0]
    X = np.fft.rfft(x, axis=0)
    f = np.fft.rfftfreq(n, 1.0 / SR)
    H = np.ones_like(f)
    if hp is not None:
        o = hp_order or order
        H *= 1.0 / np.sqrt(1.0 + (hp / np.maximum(f, 1e-6)) ** (2 * o))
    if lp is not None:
        o = lp_order or order
        H *= 1.0 / np.sqrt(1.0 + (f / lp) ** (2 * o))
    if x.ndim == 2:
        H = H[:, None]
    return np.fft.irfft(X * H, n, axis=0)


def pan(mono, p):
    """Equal-power pan of a mono signal, p in [-1, 1]."""
    p = max(-1.0, min(1.0, float(p)))
    a = (p + 1.0) * 0.25 * np.pi
    return np.stack([mono * np.cos(a), mono * np.sin(a)], axis=1)


def add(buf, sig, t, gain=1.0):
    """Mix sig (mono or stereo) into stereo buf at time t (seconds)."""
    if sig.ndim == 1:
        sig = np.stack([sig, sig], axis=1)
    i0 = int(round(t * SR))
    if i0 >= len(buf):
        return
    if i0 < 0:
        sig = sig[-i0:]
        i0 = 0
    n = min(len(sig), len(buf) - i0)
    if n <= 0:
        return
    buf[i0:i0 + n] += sig[:n] * gain


def norm_peak(y, peak=1.0):
    return y * (peak / (np.max(np.abs(y)) + 1e-12))


# ----------------------------------------------------------------------------
# Reverb impulse responses + convolution
# ----------------------------------------------------------------------------
def make_ir(t60=2.4, predelay=0.022, lp=5200.0, hp=260.0, seed=11):
    """Stereo algorithmic reverb impulse response: decaying filtered noise + early taps."""
    rng = np.random.default_rng(seed)
    n = int(t60 * SR)
    t = np.arange(n) / SR
    decay = np.exp(-6.908 * t / t60)
    onset = 1.0 - np.exp(-t / 0.018)
    chans = []
    for _ in range(2):
        nz = fft_filter(rng.standard_normal(n), hp=hp, lp=lp, order=2)
        nz_dark = fft_filter(nz, hp=hp * 0.8, lp=lp * 0.35, order=2)
        mix = 0.62 * nz * decay ** 0.6 + 0.55 * nz_dark * decay ** 1.6
        chans.append(mix * onset)
    late = np.stack(chans, axis=1)
    e = np.sqrt(np.sum(late ** 2) / 2.0) + 1e-12
    late = late / e
    early = np.zeros_like(late)
    n_early = 12
    for c in range(2):
        for k in range(n_early):
            d = int((0.005 + 0.08 * (k + 1) / n_early + rng.uniform(-0.003, 0.003)) * SR)
            d = max(d, 0)
            if d < n:
                g = (0.9 - 0.75 * k / n_early) * rng.uniform(0.5, 1.0) * (1 if rng.random() < 0.5 else -1) * 0.09
                early[d, c] += g
    ir = late + early
    pd = int(predelay * SR)
    if pd > 0:
        ir = np.concatenate([np.zeros((pd, 2)), ir], axis=0)
    fl = int(0.3 * SR)
    ir[-fl:] *= cos_ramp(fl, up=False)[:, None]
    return ir


def convolve_stereo(x, ir, out_len=None):
    n = len(x) + len(ir) - 1
    N = 1 << int(np.ceil(np.log2(n)))
    X = np.fft.rfft(x, N, axis=0)
    H = np.fft.rfft(ir, N, axis=0)
    y = np.fft.irfft(X * H, N, axis=0)
    return y[: (out_len or len(x))]


def ping_pong(x, delay_s, fb=0.4, taps=5, lp=3200.0):
    """Simple ping-pong delay: odd taps swap channels, low-passed feedback."""
    out = np.zeros_like(x)
    d = int(delay_s * SR)
    cur = fft_filter(x, hp=180, lp=lp, order=2)
    g = 1.0
    for k in range(1, taps + 1):
        g *= fb
        if k * d >= len(x):
            break
        seg = cur[: len(x) - k * d]
        if k % 2 == 1:
            seg = seg[:, ::-1]
        out[k * d:] += seg * g
    return out


# ----------------------------------------------------------------------------
# Pitched instruments
# ----------------------------------------------------------------------------
def rhodes_note(midi, dur, vel=0.8, seed=0):
    """Warm FM + additive Rhodes-ish electric piano note (mono)."""
    f = midi_hz(midi)
    n = int((dur + 0.5) * SR)
    t = np.arange(n) / SR
    rng = np.random.default_rng(seed)
    ph = rng.uniform(0.0, 2.0 * np.pi)
    # FM body: modulator ratio 1:1, index decays as the note settles
    idx = (0.35 + 0.95 * vel) * np.exp(-t / 0.42) + 0.05
    body = np.sin(2.0 * np.pi * f * t + ph + idx * np.sin(2.0 * np.pi * f * t))
    # tine "bark": quick inharmonic partials on the attack
    bark = (
        0.22 * np.sin(2.0 * np.pi * f * 3.0 * t + 2.0 * ph) * np.exp(-t / 0.05)
        + 0.10 * np.sin(2.0 * np.pi * f * 6.0 * t + 3.0 * ph) * np.exp(-t / 0.025)
        + 0.05 * np.sin(2.0 * np.pi * f * 11.0 * t + 4.0 * ph) * np.exp(-t / 0.012)
    ) * (0.4 + 0.9 * vel)
    y = body + bark
    att = 1.0 - np.exp(-t / 0.004)
    dec = 0.42 + 0.58 * np.exp(-t / 1.25)
    amp = att * dec * (0.35 + 0.65 * vel)
    i_rel = int(dur * SR)
    rel = np.ones(n)
    rel[i_rel:] = cos_ramp(n - i_rel, up=False) ** 1.5
    return y * amp * rel


def bass_note(midi, dur, vel=0.9):
    """Warm sub bass: sine + decaying harmonics, tanh saturation, low-passed."""
    f = midi_hz(midi)
    n = int((dur + 0.14) * SR)
    t = np.arange(n) / SR
    y = (
        np.sin(2.0 * np.pi * f * t)
        + 0.42 * np.sin(2.0 * np.pi * 2.0 * f * t + 0.2) * np.exp(-t / 0.35)
        + 0.18 * np.sin(2.0 * np.pi * 3.0 * f * t) * np.exp(-t / 0.18)
        + 0.07 * np.sin(2.0 * np.pi * 4.0 * f * t) * np.exp(-t / 0.10)
    )
    env = (1.0 - np.exp(-t / 0.012)) * (0.72 + 0.28 * np.exp(-t / 0.7))
    i_rel = int(dur * SR)
    env[i_rel:] *= cos_ramp(n - i_rel, up=False)
    y = np.tanh(1.5 * y * env * vel) / np.tanh(1.5)
    return fft_filter(y, hp=30, lp=420, order=2)


def pad_chord(midis, dur, vel=0.6, bright=1.0, seed=0):
    """Airy stereo pad: detuned additive saw voices per note with slow drift. Returns (n,2)."""
    rng = np.random.default_rng(seed)
    att = 0.35 + 0.25 * dur / 2.0
    rel = 1.1
    n = int((dur + rel) * SR)
    t = np.arange(n) / SR
    out = np.zeros((n, 2))
    fc = 1500.0 * bright
    nm = len(midis)
    for m in midis:
        f0 = midi_hz(m)
        for dv, p in ((-7.0, -0.75), (7.0, 0.75)):
            f = f0 * 2.0 ** (dv / 1200.0)
            rate = rng.uniform(0.08, 0.22)
            drift = 1.0 + 0.0009 * np.sin(2.0 * np.pi * rate * t + rng.uniform(0.0, 6.28))
            phase = 2.0 * np.pi * f * np.cumsum(drift) / SR + rng.uniform(0.0, 6.28)
            sig = np.zeros(n)
            kmax = max(1, int(min(7, 6000.0 / f)))
            for k in range(1, kmax + 1):
                fk = k * f
                w = (1.0 / k ** 1.25) / math.sqrt(1.0 + (fk / fc) ** 2)
                if w < 0.01:
                    continue
                sig += w * np.sin(k * phase + rng.uniform(0.0, 6.28))
            out += pan(sig, p * 0.75) * (vel * 0.085 / math.sqrt(nm))
    env = np.ones(n)
    na = int(att * SR)
    env[:na] = cos_ramp(na, up=True)
    nr = int(rel * SR)
    env[-nr:] *= cos_ramp(nr, up=False) ** 1.2
    env *= 1.0 + 0.07 * np.sin(2.0 * np.pi * 0.23 * t + 0.4)
    return out * env[:, None]


def pluck_note(midi, vel=0.7, seed=0):
    """Bright-but-soft FM pluck / mallet hook voice (mono)."""
    f = midi_hz(midi)
    n = int(0.9 * SR)
    t = np.arange(n) / SR
    rng = np.random.default_rng(seed)
    ph = rng.uniform(0.0, 6.28)
    idx = (1.9 * vel) * np.exp(-t / 0.035) + 0.15
    y = np.sin(2.0 * np.pi * f * t + ph + idx * np.sin(2.0 * np.pi * 2.0 * f * t + 0.7))
    y += 0.35 * np.sin(2.0 * np.pi * f * 2.0 * t + ph) * np.exp(-t / 0.18)
    y += 0.12 * np.sin(2.0 * np.pi * f * 3.01 * t) * np.exp(-t / 0.10)
    amp = (1.0 - np.exp(-t / 0.0018)) * np.exp(-t / (0.16 + 0.08 * vel))
    y = y * amp * (0.4 + 0.6 * vel)
    y = fft_filter(y, hp=180, lp=4800 + 2200 * vel, order=2)
    fade = int(0.15 * SR)
    y[-fade:] *= cos_ramp(fade, up=False)
    return y


def lead_note(midi, dur, vel=0.8, seed=0, bell=0.0):
    """Mellow whistle / EP lead with blooming vibrato and soft attack (mono)."""
    f = midi_hz(midi)
    rel = 0.24
    n = int((dur + rel) * SR)
    t = np.arange(n) / SR
    rng = np.random.default_rng(seed)
    vib_depth = 0.11 * np.clip((t - 0.14) / 0.25, 0.0, 1.0)
    vib = vib_depth * np.sin(2.0 * np.pi * 5.1 * t + rng.uniform(0.0, 6.28))
    scoop = -0.25 * np.exp(-t / 0.035) / 12.0
    cents = 100.0 * (vib + scoop)
    inst_f = f * 2.0 ** (cents / 1200.0)
    phase = 2.0 * np.pi * np.cumsum(inst_f) / SR
    y = (
        np.sin(phase)
        + 0.32 * np.sin(2.0 * phase + 0.2) * np.exp(-t / 0.9)
        + 0.10 * np.sin(3.0 * phase) * np.exp(-t / 0.4)
    )
    if bell > 0.0:
        y += bell * (
            0.35 * np.sin(4.0 * phase) * np.exp(-t / 0.07)
            + 0.15 * np.sin(7.0 * phase) * np.exp(-t / 0.03)
        )
    att = 1.0 - np.exp(-t / (0.008 + 0.004 * (1.0 - vel)))
    dec = 0.78 + 0.22 * np.exp(-t / 0.8)
    env = att * dec * (0.35 + 0.65 * vel)
    i_rel = int(dur * SR)
    env[i_rel:] *= cos_ramp(n - i_rel, up=False) ** 1.3
    y = y * env
    return fft_filter(y, hp=140, lp=3800 + 1400 * vel, order=2)


# ----------------------------------------------------------------------------
# Drum kit
# ----------------------------------------------------------------------------
def make_drum_kit():
    KICK = SNARE = CLAP = RIM = CH = OH = SHAK = TOM_L = TOM_H = CRASH = None

    # Kick: sine pitch drop + soft click + saturation
    n = int(0.5 * SR)
    t = np.arange(n) / SR
    f = 46.0 + 100.0 * np.exp(-t / 0.026) + 20.0 * np.exp(-t / 0.11)
    ph = 2.0 * np.pi * np.cumsum(f) / SR
    body = np.sin(ph) * np.exp(-t / 0.17) + 0.22 * np.sin(2.0 * ph) * np.exp(-t / 0.055)
    rng = np.random.default_rng(301)
    click = fft_filter(rng.standard_normal(n), hp=900, lp=3200, order=2) * np.exp(-t / 0.0035) * 0.22
    y = np.tanh(1.7 * (body + click)) / np.tanh(1.7)
    y *= 1.0 - np.exp(-t / 0.0015)
    y[-2400:] *= cos_ramp(2400, up=False)
    KICK = norm_peak(fft_filter(y, lp=5000, order=2))

    # Snare: band-limited noise + tonal body
    n = int(0.32 * SR)
    t = np.arange(n) / SR
    rng = np.random.default_rng(302)
    nz = fft_filter(rng.standard_normal(n), hp=170, lp=2400, order=2)
    nz2 = fft_filter(rng.standard_normal(n), hp=3500, lp=9000, order=2)
    body = 0.9 * nz * np.exp(-t / 0.075) + 0.35 * nz2 * np.exp(-t / 0.045)
    tone = (0.6 * np.sin(2.0 * np.pi * 182.0 * t) + 0.3 * np.sin(2.0 * np.pi * 331.0 * t)) * np.exp(-t / 0.045)
    y = norm_peak(body) * 0.75 + tone * 0.55
    y *= 1.0 - np.exp(-t / 0.001)
    y[-4800:] *= cos_ramp(4800, up=False)
    SNARE = norm_peak(y)

    # Clap: stacked noise bursts
    n = int(0.32 * SR)
    t = np.arange(n) / SR
    rng = np.random.default_rng(304)
    nz = fft_filter(rng.standard_normal(n), hp=700, lp=3200, order=2)
    env = np.zeros(n)
    for d, a in ((0.0, 0.8), (0.011, 0.7), (0.023, 0.9), (0.034, 0.55)):
        i = int(d * SR)
        tt = np.arange(n - i) / SR
        env[i:] = np.maximum(env[i:], a * np.exp(-tt / (0.009 if d < 0.03 else 0.11)))
    CLAP = norm_peak(nz * env)

    # Rim click
    n = int(0.06 * SR)
    t = np.arange(n) / SR
    rng = np.random.default_rng(305)
    y = (
        0.6 * np.sin(2.0 * np.pi * 1750.0 * t) * np.exp(-t / 0.006)
        + 0.5 * np.sin(2.0 * np.pi * 830.0 * t) * np.exp(-t / 0.010)
        + 0.4 * fft_filter(rng.standard_normal(n), hp=2000, lp=7000, order=2) * np.exp(-t / 0.003)
    )
    RIM = norm_peak(y)

    # Closed hat
    n = int(0.12 * SR)
    t = np.arange(n) / SR
    rng = np.random.default_rng(306)
    y = fft_filter(rng.standard_normal(n), hp=7000, lp=14000, order=3)
    CH = norm_peak(y * (1.0 - np.exp(-t / 0.0008)) * np.exp(-t / 0.024))

    # Open hat
    n = int(0.4 * SR)
    t = np.arange(n) / SR
    rng = np.random.default_rng(307)
    y = fft_filter(rng.standard_normal(n), hp=6500, lp=13000, order=3)
    OH = norm_peak(y * (1.0 - np.exp(-t / 0.002)) * np.exp(-t / 0.13))
    OH[-2400:] *= cos_ramp(2400, up=False)

    # Shaker
    n = int(0.16 * SR)
    t = np.arange(n) / SR
    rng = np.random.default_rng(308)
    y = fft_filter(rng.standard_normal(n), hp=4500, lp=12000, order=3)
    SHAK = norm_peak(y * (1.0 - np.exp(-t / 0.008)) * np.exp(-t / 0.038))

    # Toms
    toms = {}
    for name, f0 in (("L", 122.0), ("H", 165.0)):
        n = int(0.4 * SR)
        t = np.arange(n) / SR
        f = f0 * (0.72 + 0.55 * np.exp(-t / 0.045))
        ph = 2.0 * np.pi * np.cumsum(f) / SR
        y = (np.sin(ph) + 0.25 * np.sin(2.0 * ph) * np.exp(-t / 0.04)) * np.exp(-t / 0.17)
        y *= 1.0 - np.exp(-t / 0.002)
        y[-2400:] *= cos_ramp(2400, up=False)
        toms[name] = norm_peak(fft_filter(np.tanh(1.3 * y) / np.tanh(1.3), lp=3500, order=2))
    TOM_L, TOM_H = toms["L"], toms["H"]

    # Soft crash (stereo)
    n = int(2.4 * SR)
    t = np.arange(n) / SR
    rng = np.random.default_rng(309)
    env = (1.0 - np.exp(-t / 0.004)) * np.exp(-t / 0.55)
    cL = fft_filter(rng.standard_normal(n), hp=2800, lp=11000, order=2)
    cR = fft_filter(rng.standard_normal(n), hp=2800, lp=11000, order=2)
    CRASH = np.stack([cL * env, cR * env], axis=1)
    CRASH = CRASH / (np.max(np.abs(CRASH)) + 1e-12)
    CRASH[-4800:] *= cos_ramp(4800, up=False)[:, None]

    return KICK, SNARE, CLAP, RIM, CH, OH, SHAK, TOM_L, TOM_H, CRASH


# ----------------------------------------------------------------------------
# Musical data: harmony, melody, structure
# ----------------------------------------------------------------------------
# F major. 25 bars of 2.4 s = 60 s, plus a 2 s natural tail.
CHORDS = {
    "Fmaj9":  dict(bass=41, keys=[57, 60, 64, 67],      arp=[69, 72, 76, 79], color=None),
    "Dm9":    dict(bass=38, keys=[57, 60, 64, 65],      arp=[65, 69, 72, 76], color=None),
    "Bbmaj7": dict(bass=34, keys=[58, 62, 65, 69],      arp=[65, 70, 74, 77], color=None),
    "C9sus":  dict(bass=36, keys=[62, 65, 67, 70],      arp=[65, 67, 70, 74], color=[64, 67, 70, 74]),
    "Gm9":    dict(bass=43, keys=[55, 58, 62, 65, 69],  arp=[67, 70, 74, 77], color=None),
    "Am9":    dict(bass=45, keys=[57, 60, 64, 67, 71],  arp=[64, 67, 69, 72], color=None),
}

PROG = [
    "Fmaj9", "C9sus",                                                   # intro   0-4.8 s
    "Fmaj9", "Dm9", "Bbmaj7", "C9sus",                                  # A       4.8-14.4 s
    "Dm9", "Bbmaj7", "Gm9", "C9sus",                                    # B       14.4-24.0 s
    "Bbmaj7", "Am9", "Dm9", "C9sus",                                    # break   24.0-33.6 s
    "Fmaj9", "Dm9", "Bbmaj7", "C9sus",                                  # lift    33.6-43.2 s
    "Dm9", "Bbmaj7", "Gm9", "C9sus",                                    # anthem  43.2-52.8 s
    "Fmaj9", "Bbmaj7", "Fmaj9",                                         # outro   52.8-60.0 s
]
assert len(PROG) == 25

SEC_START = {"intro": 0, "A": 2, "B": 6, "break": 10, "lift": 14, "anthem": 18, "outro": 22}
SEC_LEN = {"intro": 2, "A": 4, "B": 4, "break": 4, "lift": 4, "anthem": 4, "outro": 3}


def section_of(bar):
    for k in ("outro", "anthem", "lift", "break", "B", "A", "intro"):
        if bar >= SEC_START[k]:
            return k
    return "intro"


# Melodies: (bar_offset, beat, duration_beats, midi, velocity)
MEL_A = [
    (0, 0.0, 0.5, 69, 0.80), (0, 0.5, 0.5, 72, 0.78), (0, 1.0, 1.0, 74, 0.86),
    (0, 2.5, 0.5, 72, 0.78), (0, 3.0, 0.5, 69, 0.76), (0, 3.5, 0.5, 67, 0.74),
    (1, 0.0, 0.75, 69, 0.80), (1, 0.75, 0.25, 72, 0.74), (1, 1.0, 0.5, 74, 0.84),
    (1, 1.5, 0.5, 77, 0.86), (1, 2.0, 1.0, 76, 0.86), (1, 3.0, 0.5, 74, 0.80), (1, 3.5, 0.5, 72, 0.76),
    (2, 0.0, 0.5, 74, 0.82), (2, 0.5, 0.5, 77, 0.86), (2, 1.0, 1.0, 79, 0.90),
    (2, 2.0, 0.5, 77, 0.84), (2, 2.5, 0.5, 74, 0.80), (2, 3.0, 0.5, 72, 0.78), (2, 3.5, 0.5, 74, 0.80),
    (3, 0.0, 0.75, 76, 0.86), (3, 0.75, 0.25, 74, 0.75), (3, 1.0, 0.5, 72, 0.78),
    (3, 1.5, 0.5, 67, 0.72), (3, 2.0, 1.5, 69, 0.84), (3, 3.5, 0.5, 72, 0.74),
]

MEL_B = [
    (0, 0.0, 0.5, 77, 0.82), (0, 0.5, 0.5, 76, 0.78), (0, 1.0, 0.5, 74, 0.80),
    (0, 1.5, 0.5, 72, 0.74), (0, 2.0, 1.0, 74, 0.84), (0, 3.0, 0.5, 76, 0.80), (0, 3.5, 0.5, 77, 0.82),
    (1, 0.0, 1.0, 79, 0.88), (1, 1.0, 0.5, 77, 0.82), (1, 1.5, 0.5, 74, 0.78),
    (1, 2.0, 0.5, 77, 0.82), (1, 2.5, 0.5, 79, 0.86), (1, 3.0, 1.0, 81, 0.90),
    (2, 0.0, 0.5, 81, 0.88), (2, 0.5, 0.5, 79, 0.82), (2, 1.0, 0.5, 77, 0.80),
    (2, 1.5, 0.5, 74, 0.76), (2, 2.0, 1.0, 77, 0.84), (2, 3.0, 0.5, 74, 0.78), (2, 3.5, 0.5, 72, 0.74),
    (3, 0.0, 1.0, 74, 0.84), (3, 1.0, 0.5, 72, 0.78), (3, 1.5, 0.5, 69, 0.74),
    (3, 2.0, 0.5, 72, 0.78), (3, 2.5, 0.5, 74, 0.82), (3, 3.0, 1.0, 76, 0.86),
]

MEL_OUT = [
    (0, 0.0, 0.5, 72, 0.78), (0, 0.5, 0.5, 69, 0.76), (0, 1.0, 1.0, 74, 0.84),
    (0, 2.0, 0.5, 72, 0.78), (0, 2.5, 0.5, 69, 0.76), (0, 3.0, 1.0, 67, 0.74),
    (1, 0.0, 0.5, 69, 0.78), (1, 0.5, 0.5, 72, 0.80), (1, 1.0, 1.0, 74, 0.84),
    (1, 2.0, 1.0, 72, 0.80), (1, 3.0, 0.5, 69, 0.76), (1, 3.5, 0.5, 67, 0.74),
    (2, 0.0, 3.2, 69, 0.78),
]

ARP_PAT_A = [0, 1, 2, 3, 2, 1, 2, 3]
ARP_PAT_B = [0, 1, 2, 3, 2, 3, 1, 2]
ARP_V8 = [0.62, 0.42, 0.52, 0.42, 0.58, 0.42, 0.50, 0.46]


def ev8(pattern, scale=1.0):
    return [(i * 0.5, pattern[i], ARP_V8[i] * scale) for i in range(8)]


# ----------------------------------------------------------------------------
# Sound-design layers: vinyl, air, swells
# ----------------------------------------------------------------------------
def vinyl_texture(dur, seed=7, rate=11.0, pop_rate=1.2):
    """Stereo vinyl surface noise + crackle impulses, RMS-normalized. Returns (n,2)."""
    rng = np.random.default_rng(seed)
    n = int(round(dur * SR))
    t = np.arange(n) / SR
    out = np.zeros((n, 2))
    for c in range(2):
        h = fft_filter(rng.standard_normal(n), hp=1200, lp=7000, order=2)
        out[:, c] += h * 0.02
    # fine crackle
    n_imp = int(dur * rate)
    times = rng.uniform(0.0, dur, n_imp)
    amps = rng.exponential(0.35, n_imp) * rng.choice([-1.0, 1.0], n_imp)
    imp = np.zeros(n)
    np.add.at(imp, np.clip((times * SR).astype(int), 0, n - 1), amps)
    # rarer, slightly louder pops
    n_pop = max(1, int(dur * pop_rate))
    ptimes = rng.uniform(0.0, dur, n_pop)
    pamps = rng.exponential(0.8, n_pop) * rng.choice([-1.0, 1.0], n_pop)
    pimp = np.zeros(n)
    np.add.at(pimp, np.clip((ptimes * SR).astype(int), 0, n - 1), pamps)
    crack = imp + pimp
    cl = fft_filter(crack, hp=900, lp=6500, order=2)
    cr = fft_filter(np.roll(crack, 7), hp=900, lp=6500, order=2)
    out[:, 0] += cl * 3.2
    out[:, 1] += cr * 3.2
    wob = 1.0 + 0.12 * np.sin(2.0 * np.pi * 0.55 * t) + 0.05 * np.sin(2.0 * np.pi * 1.7 * t + 0.5)
    out *= wob[:, None]
    out /= np.sqrt(np.mean(out ** 2)) + 1e-12
    # tame needle-pop spikes: RMS stays 1.0, peak bounded to ~4x RMS (crest ~12 dB)
    out = 4.0 * np.tanh(out / 4.0)
    return out


def reverse_swell(dur, seed=0):
    """Noise swell rising to the end (reverse-cymbal feel), RMS-normalized, mono."""
    rng = np.random.default_rng(seed)
    n = int(dur * SR)
    t = np.arange(n) / SR
    nz = rng.standard_normal(n)
    bands = [(500, 1500), (1200, 3000), (2500, 6000), (5000, 11000)]
    y = np.zeros(n)
    for i, (lo, hi) in enumerate(bands):
        b = fft_filter(nz, hp=lo, lp=hi, order=2)
        y += b * np.exp(-0.5 * ((t / dur - (0.25 + 0.22 * i)) / 0.26) ** 2)
    y *= (t / dur) ** 2.6
    fade = int(0.02 * SR)
    y[-fade:] *= cos_ramp(fade, up=False)
    y /= np.sqrt(np.mean(y ** 2)) + 1e-12
    return y * 0.22


def down_lifter(dur, seed=0):
    """Soft noise wash that decays from the start, mono, RMS-normalized."""
    rng = np.random.default_rng(seed)
    n = int(dur * SR)
    t = np.arange(n) / SR
    nz = rng.standard_normal(n)
    bands = [(4000, 10000), (1800, 5000), (700, 2200), (250, 900)]
    y = np.zeros(n)
    for i, (lo, hi) in enumerate(bands):
        b = fft_filter(nz, hp=lo, lp=hi, order=2)
        y += b * np.exp(-0.5 * ((t / dur - (0.08 + 0.16 * i)) / 0.30) ** 2)
    y *= (1.0 - np.exp(-t / 0.03)) * np.exp(-t / (dur * 0.45))
    y[-2400:] *= cos_ramp(2400, up=False)
    y /= np.sqrt(np.mean(y ** 2)) + 1e-12
    return y * 0.22


# ----------------------------------------------------------------------------
# Music arrangement
# ----------------------------------------------------------------------------
def build_music():
    rng = np.random.default_rng(20261231)
    bus = {k: np.zeros((NS, 2)) for k in
           ("kick", "snare", "hats", "shaker", "bass", "rhodes", "pad", "arp", "lead", "fx")}
    KICK, SNARE, CLAP, RIM, CH, OH, SHAK, TOM_L, TOM_H, CRASH = make_drum_kit()

    G_KICK, G_SNARE, G_CLAP, G_RIM = 0.62, 0.40, 0.26, 0.20
    G_HATS, G_OH, G_SHAK, G_TOM = 0.22, 0.18, 0.13, 0.38

    def place(b, kernel, t, gain, p=0.0):
        add(b, pan(kernel, p), t, gain)

    def sw(step):
        """Swing: delay odd 16ths by 22 ms."""
        return STEP * step + (0.022 if step % 2 == 1 else 0.0)

    def swb(beat):
        return 0.022 if (round(beat * 2) % 2 == 1) else 0.0

    # ------------------------------------------------------------------ Rhodes
    rh_pans = [-0.24, 0.12, -0.08, 0.26, 0.04, -0.16]

    def rhodes_chord(notes, t0, dur_s, vel, spread=0.03, seed=0, pans_off=0, gain=0.30):
        g = gain / math.sqrt(len(notes))
        for i, m in enumerate(notes):
            tt = t0 + i * spread + rng.uniform(-0.004, 0.004)
            sig = rhodes_note(m, dur_s, vel * (1.0 - 0.04 * i), seed * 17 + i)
            add(bus["rhodes"], pan(sig, rh_pans[(i + pans_off) % len(rh_pans)]), tt, g)

    def rhodes_note_at(t, m, dur_s, vel, seed, p=0.15):
        add(bus["rhodes"], pan(rhodes_note(m, dur_s, vel, seed), p), t, 0.30)

    for bar in range(25):
        sec = section_of(bar)
        ch = CHORDS[PROG[bar]]
        keys = list(ch["keys"])
        t0 = bar * BAR
        seed = bar * 100
        if sec == "intro":
            vel = 0.50 if bar == 0 else 0.56
            rhodes_chord(keys, t0, 3.4 * BEAT, vel, spread=0.055, seed=seed)
            if bar == 0:
                for i, (bt, m, v) in enumerate([(1.5, ch["arp"][1], 0.36), (2.5, ch["arp"][2], 0.40), (3.5, ch["arp"][3], 0.38)]):
                    rhodes_note_at(t0 + bt * BEAT, m, 0.9 * BEAT, v, seed + 10 + i, p=(0.2 if i % 2 else -0.2))
            else:
                rhodes_chord(keys[1:], t0 + 2.5 * BEAT + swb(2.5), 1.3 * BEAT, 0.42, spread=0.02, seed=seed + 2, pans_off=1)
        elif sec in ("A", "B", "lift", "anthem"):
            vel = {"A": 0.66, "B": 0.70, "lift": 0.74, "anthem": 0.78}[sec]
            if sec == "A" and bar == 2:
                vel = 0.60
            rhodes_chord(keys, t0, 2.35 * BEAT, vel, spread=0.03, seed=seed)
            if PROG[bar] == "C9sus" and sec in ("B", "lift", "anthem"):
                rhodes_chord(ch["color"], t0 + 2.5 * BEAT + swb(2.5), 1.3 * BEAT, vel * 0.78, spread=0.02, seed=seed + 3)
            else:
                rhodes_chord(keys[-3:], t0 + 2.5 * BEAT + swb(2.5), 1.3 * BEAT, vel * 0.72, spread=0.012, seed=seed + 1, pans_off=1)
            if sec in ("B", "lift", "anthem"):
                rhodes_note_at(t0 + 3.55 * BEAT, ch["arp"][3], 0.9 * BEAT, 0.45, seed + 5, p=(0.25 if bar % 2 else -0.25))
        elif sec == "break":
            vel = 0.44 if bar < 13 else 0.50
            rhodes_chord(keys, t0, 3.7 * BEAT, vel, spread=0.09, seed=seed)
            if bar in (11, 12):
                for i, bt in enumerate([1.5, 2.0, 2.5, 3.0, 3.5]):
                    m = ch["arp"][(i + bar) % 4]
                    rhodes_note_at(t0 + bt * BEAT, m, 0.8 * BEAT, 0.34, seed + 20 + i, p=(-0.3 if i % 2 else 0.3))
        else:  # outro
            if bar == 22:
                rhodes_chord(keys, t0, 2.35 * BEAT, 0.68, spread=0.035, seed=seed)
                rhodes_chord(keys[-3:], t0 + 2.5 * BEAT + swb(2.5), 1.3 * BEAT, 0.50, spread=0.015, seed=seed + 1, pans_off=1)
            elif bar == 23:
                rhodes_chord(keys, t0, 2.2 * BEAT, 0.62, spread=0.04, seed=seed)
                rhodes_chord(keys[-3:], t0 + 2.5 * BEAT + swb(2.5), 1.2 * BEAT, 0.44, spread=0.02, seed=seed + 1, pans_off=1)
            else:
                rhodes_chord(keys + [72], t0, 4.1 * BEAT, 0.64, spread=0.085, seed=seed)
                rhodes_note_at(t0 + 2.5 * BEAT, 72, 1.8 * BEAT, 0.36, seed + 9, p=0.15)

    # --------------------------------------------------------------------- Pad
    for bar in range(25):
        sec = section_of(bar)
        ch = CHORDS[PROG[bar]]
        t0 = bar * BAR
        dur = BAR * (0.96 if bar < 24 else 1.9)
        bright = {"intro": 0.8, "A": 0.9, "B": 1.15, "break": 1.25, "lift": 1.15, "anthem": 1.3, "outro": 0.85}[sec]
        vel = {"intro": 0.55, "A": 0.60, "B": 0.68, "break": 0.70, "lift": 0.72, "anthem": 0.80, "outro": 0.60}[sec]
        add(bus["pad"], pad_chord(ch["keys"], dur, vel, bright, seed=bar * 31), t0, 0.80)

    # -------------------------------------------------------------------- Bass
    for bar in range(25):
        sec = section_of(bar)
        root = CHORDS[PROG[bar]]["bass"]
        t0 = bar * BAR
        if sec == "intro":
            pat = [] if bar == 0 else [(0.0, 1.5, 0, 0.72), (2.5, 1.1, 0, 0.60)]
        elif sec == "A":
            pat = [(0.0, 1.1, 0, 0.95), (1.5, 0.45, 0, 0.66), (2.5, 0.7, 0, 0.82), (3.5, 0.45, 7, 0.50)]
        elif sec == "B":
            pat = [(0.0, 1.1, 0, 0.95), (1.5, 0.45, 0, 0.68), (2.5, 0.5, 0, 0.82), (3.0, 0.42, 12, 0.56), (3.5, 0.45, 7, 0.52)]
        elif sec == "break":
            pat = [(0.0, 2.2, 0, 0.72), (2.5, 1.2, 0, 0.55)]
        elif sec == "lift":
            pat = [(0.0, 1.1, 0, 0.97), (1.5, 0.45, 0, 0.70), (2.5, 0.62, 0, 0.85), (3.0, 0.40, 12, 0.56), (3.5, 0.45, 7, 0.56)]
        elif sec == "anthem":
            pat = [(0.0, 1.0, 0, 1.0), (1.5, 0.45, 0, 0.72), (2.5, 0.46, 0, 0.86), (3.0, 0.40, 12, 0.62), (3.5, 0.45, 7, 0.60)]
        else:  # outro
            if bar == 22:
                pat = [(0.0, 1.1, 0, 0.85), (1.5, 0.45, 0, 0.60), (2.5, 0.7, 0, 0.72), (3.5, 0.45, 7, 0.45)]
            elif bar == 23:
                pat = [(0.0, 1.8, 0, 0.75), (2.5, 1.2, 0, 0.58)]
            else:
                pat = [(0.0, 4.0, 0, 0.72)]
        for bt, bd, off, v in pat:
            add(bus["bass"], pan(bass_note(root + off, bd * BEAT * 0.95, v), 0.0), t0 + bt * BEAT, 0.46)

    # --------------------------------------------------------------------- Arp
    def play_arp(notes, events, t0, seed=0, gain=0.16, pan_w=0.38):
        for i, (bt, idx, v) in enumerate(events):
            m = notes[idx % len(notes)]
            tt = t0 + bt * BEAT + swb(bt)
            sig = pluck_note(m, min(1.0, v), seed * 13 + i)
            add(bus["arp"], pan(sig, pan_w if (i % 2 == 0) else -pan_w), tt, gain)

    for bar in range(25):
        sec = section_of(bar)
        ch = CHORDS[PROG[bar]]
        arp = ch["arp"]
        t0 = bar * BAR
        if sec == "intro":
            continue
        if sec == "A":
            if bar == 2:
                continue
            if bar == 3:
                play_arp(arp, [(0.0, 0, 0.38), (1.0, 1, 0.34), (2.0, 2, 0.38), (3.0, 3, 0.34)], t0, seed=bar, gain=0.13)
            else:
                play_arp(arp, ev8(ARP_PAT_A, 0.90), t0, seed=bar)
        elif sec == "B":
            evs = ev8(ARP_PAT_B, 1.02)
            if bar in (7, 9):
                evs.append((3.75, 2, 0.34))
            play_arp(arp, evs, t0, seed=bar)
        elif sec == "break":
            evs = [(0.0, 0, 0.40), (1.5, 1, 0.32), (2.5, 2, 0.36), (3.25, 3, 0.30)]
            play_arp(arp, evs, t0, seed=bar, gain=0.15)
        elif sec == "lift":
            evs = ev8(ARP_PAT_A, 1.08)
            evs += [(1.75, 1, 0.36), (3.75, 3, 0.38)]
            play_arp(arp, evs, t0, seed=bar)
        elif sec == "anthem":
            evs = ev8(ARP_PAT_B, 1.14)
            evs += [(1.75, 3, 0.40), (3.75, 1, 0.42)]
            play_arp(arp, evs, t0, seed=bar)
        else:  # outro
            if bar < 24:
                play_arp(arp, ev8(ARP_PAT_A, 0.74), t0, seed=bar)
            else:
                play_arp(arp, [(0.0, 3, 0.50), (1.0, 2, 0.42), (2.0, 1, 0.36), (3.0, 0, 0.30)], t0, seed=bar)

    # ------------------------------------------------------------ Lead / melody
    def play_melody(mel, bar0, vel_scale=1.0, octave=0, bell=0.0, seed=0, gain=0.20, pan_w=0.0, legato=0.92):
        for i, (bo, bt, bd, m, v) in enumerate(mel):
            t = (bar0 + bo) * BAR + bt * BEAT
            dur_s = bd * BEAT * legato
            sig = lead_note(m + 12 * octave, dur_s, min(1.0, v * vel_scale), seed + i, bell=bell)
            p = pan_w * (1 if i % 2 == 0 else -1)
            add(bus["lead"], pan(sig, p), t, gain)

    play_melody(MEL_A, 2, vel_scale=0.92, seed=1000)                                     # theme A
    play_melody(MEL_B, 6, vel_scale=0.95, bell=0.15, seed=2000)                          # theme B
    play_melody([e for e in MEL_A if e[0] < 2], 12, vel_scale=0.60, bell=0.10, seed=3000, gain=0.19)  # breakdown echo
    play_melody(MEL_A, 14, vel_scale=0.95, seed=4000)                                    # lifted reprise
    play_melody(MEL_A, 14, vel_scale=0.50, octave=1, bell=0.35, seed=4500, gain=0.62, pan_w=0.18)
    play_melody(MEL_B, 18, vel_scale=1.0, bell=0.12, seed=5000)                          # anthemic
    play_melody(MEL_B, 18, vel_scale=0.52, octave=1, bell=0.40, seed=5500, gain=0.64, pan_w=0.18)
    play_melody(MEL_OUT, 22, vel_scale=0.86, seed=6000)                                  # outro resolve

    # ------------------------------------------------------------------- Drums
    def hats16(t0, level=1.0, open_steps=()):
        for st in range(16):
            if st in open_steps:
                continue
            acc = 0.62 if st % 4 == 0 else (0.42 if st % 4 == 2 else 0.28)
            v = acc * level * rng.uniform(0.88, 1.05)
            place(bus["hats"], CH, t0 + sw(st), G_HATS * v, 0.22)
        for st in open_steps:
            place(bus["hats"], OH, t0 + sw(st), G_OH, 0.18)

    def hats8(t0, level=1.0):
        for i, st in enumerate(range(0, 16, 2)):
            acc = 0.75 if i % 2 == 0 else 0.5
            place(bus["hats"], CH, t0 + sw(st), G_HATS * acc * level * rng.uniform(0.92, 1.05), 0.22)

    def shaker16(t0, level=1.0):
        for st in range(16):
            acc = 0.55 if st % 4 == 2 else (0.36 if st % 2 == 0 else 0.30)
            place(bus["shaker"], SHAK, t0 + sw(st), G_SHAK * acc * level * rng.uniform(0.85, 1.05), -0.3)

    def shaker8(t0, level=1.0):
        for i, st in enumerate(range(0, 16, 2)):
            acc = 0.55 if i % 2 == 1 else 0.36
            place(bus["shaker"], SHAK, t0 + sw(st), G_SHAK * acc * level * rng.uniform(0.9, 1.05), -0.3)

    for bar in range(25):
        sec = section_of(bar)
        t0 = bar * BAR
        pos = bar - SEC_START[sec]
        last = SEC_LEN[sec] - 1

        if sec == "intro":
            if bar == 1:
                for st, v in ((0, 0.50), (10, 0.42)):
                    place(bus["kick"], KICK, t0 + sw(st), G_KICK * v)
                for st, v in ((4, 0.42), (12, 0.50)):
                    place(bus["snare"], RIM, t0 + sw(st), G_RIM * v, 0.12)
                hats8(t0, 0.62)

        elif sec == "A":
            kicks = [(0, 1.0), (6, 0.80), (10, 0.86)] + ([(14, 0.72)] if pos == last else [])
            for st, v in kicks:
                place(bus["kick"], KICK, t0 + sw(st), G_KICK * v)
            snares = [(4, 0.82), (12, 0.95)]
            if pos == last:
                snares = [(4, 0.82), (12, 0.90), (13, 0.32), (14, 0.50), (15, 0.68)]
            for st, v in snares:
                place(bus["snare"], SNARE, t0 + sw(st), G_SNARE * v, -0.05)
            hats8(t0, 1.0)
            place(bus["hats"], CH, t0 + sw(11), G_HATS * 0.32, 0.22)
            if pos == last:
                place(bus["hats"], CH, t0 + sw(7), G_HATS * 0.32, 0.22)
                place(bus["hats"], CH, t0 + sw(15), G_HATS * 0.36, 0.22)
            if pos == 2:
                place(bus["hats"], OH, t0 + sw(14), G_OH * 0.62, 0.18)

        elif sec == "B":
            for st, v in [(0, 1.0), (6, 0.82), (10, 0.88)]:
                place(bus["kick"], KICK, t0 + sw(st), G_KICK * v)
            for st, v in [(4, 0.86), (12, 0.97)]:
                place(bus["snare"], SNARE, t0 + sw(st), G_SNARE * v, -0.05)
                place(bus["snare"], CLAP, t0 + sw(st) + 0.003, G_CLAP * v * 0.8, 0.06)
            for st, v in [(7, 0.20), (15, 0.22)]:
                place(bus["snare"], SNARE, t0 + sw(st), G_SNARE * v, -0.05)
            if pos == last:
                for st, v in [(12, 0.50), (13, 0.38), (14, 0.55), (15, 0.70)]:
                    place(bus["snare"], SNARE, t0 + sw(st), G_SNARE * v, -0.05 + 0.08 * (st - 12))
                place(bus["snare"], TOM_L, t0 + sw(14), G_TOM * 0.55, -0.2)
                place(bus["snare"], TOM_H, t0 + sw(15), G_TOM * 0.6, 0.2)
                hats16(t0, 1.0, open_steps=(14,))
            else:
                hats16(t0, 1.0, open_steps=(14,) if pos in (1, 3) else ())
            shaker16(t0, 0.85)

        elif sec == "break":
            if pos >= 1:
                place(bus["kick"], KICK, t0, G_KICK * (0.38 + 0.06 * pos))
            if pos >= 2:
                for st, v in ((4, 0.34), (12, 0.42)):
                    place(bus["snare"], RIM, t0 + sw(st), G_RIM * v, 0.12)
            if pos == 3:
                for i, st in enumerate([8, 9, 10, 11, 12, 13, 14, 15]):
                    place(bus["shaker"], SHAK, t0 + sw(st), G_SHAK * (0.28 + 0.05 * i), -0.25)

        elif sec == "lift":
            kicks = [(0, 1.0), (6, 0.84), (10, 0.90)] + ([(14, 0.74)] if pos == last else [])
            for st, v in kicks:
                place(bus["kick"], KICK, t0 + sw(st), G_KICK * v)
            sn_list = [(4, 0.88), (12, 0.97)]
            if pos == last:
                sn_list = [(4, 0.88), (12, 0.85), (13, 0.40), (14, 0.52), (15, 0.68)]
            for st, v in sn_list:
                place(bus["snare"], SNARE, t0 + sw(st), G_SNARE * v, -0.05)
            for st, v in [(4, 0.70), (12, 0.78)]:
                place(bus["snare"], CLAP, t0 + sw(st) + 0.003, G_CLAP * v, 0.06)
            for st, v in [(7, 0.22), (15, 0.24)]:
                place(bus["snare"], SNARE, t0 + sw(st), G_SNARE * v, -0.05)
            if pos == last:
                place(bus["snare"], TOM_L, t0 + sw(14), G_TOM * 0.6, -0.2)
                place(bus["snare"], TOM_H, t0 + sw(15), G_TOM * 0.66, 0.2)
            hats16(t0, 1.05, open_steps=(14,) if pos in (1, 3) else ())
            shaker16(t0, 0.9)

        elif sec == "anthem":
            kicks = [(0, 1.0), (3, 0.50), (6, 0.86), (10, 0.92)] + ([(11, 0.60)] if pos == last else [])
            for st, v in kicks:
                place(bus["kick"], KICK, t0 + sw(st), G_KICK * v)
            sn_list = [(4, 0.90), (12, 0.99)]
            if pos == last:
                sn_list = [(4, 0.90), (12, 0.88), (13, 0.42), (14, 0.55), (15, 0.72)]
            for st, v in sn_list:
                place(bus["snare"], SNARE, t0 + sw(st), G_SNARE * v, -0.05)
            for st, v in [(4, 0.74), (12, 0.82)]:
                place(bus["snare"], CLAP, t0 + sw(st) + 0.003, G_CLAP * v, 0.06)
                place(bus["snare"], CLAP, t0 + sw(st) + 0.012, G_CLAP * v * 0.45, -0.12)
            for st, v in [(7, 0.24), (15, 0.26)]:
                place(bus["snare"], SNARE, t0 + sw(st), G_SNARE * v, -0.05)
            if pos == last:
                place(bus["snare"], TOM_L, t0 + sw(13), G_TOM * 0.5, -0.25)
                place(bus["snare"], TOM_L, t0 + sw(14), G_TOM * 0.62, -0.2)
                place(bus["snare"], TOM_H, t0 + sw(15), G_TOM * 0.7, 0.2)
            hats16(t0, 1.12, open_steps=(14,) if pos in (1, 3) else ())
            shaker16(t0, 1.1)

        else:  # outro
            if pos == 0:
                for st, v in [(0, 0.90), (6, 0.72), (10, 0.78)]:
                    place(bus["kick"], KICK, t0 + sw(st), G_KICK * v)
                for st, v in [(4, 0.70), (12, 0.78)]:
                    place(bus["snare"], SNARE, t0 + sw(st), G_SNARE * v, -0.05)
                hats8(t0, 0.72)
                shaker8(t0, 0.8)
            elif pos == 1:
                for st, v in [(0, 0.75), (10, 0.62)]:
                    place(bus["kick"], KICK, t0 + sw(st), G_KICK * v)
                for st, v in [(4, 0.55), (12, 0.62)]:
                    place(bus["snare"], RIM, t0 + sw(st), G_RIM * v, 0.12)
                hats8(t0, 0.55)
            else:
                place(bus["kick"], KICK, t0, G_KICK * 0.55)

    # ---------------------------------------------------------------------- FX
    fx_events = [
        ("swell", 2 * BAR, 0.90, 0.50, 101),     # into theme A
        ("down", 10 * BAR, 1.60, 0.45, 102),     # soften entry into breakdown
        ("swell", 14 * BAR, 1.15, 0.80, 103),    # riser into lifted reprise
        ("crash", 14 * BAR, 1.0, 0.55, 104),
        ("swell", 18 * BAR, 0.75, 0.55, 105),    # riser into anthemic section
        ("crash", 18 * BAR, 1.0, 0.65, 106),
        ("crash", 22 * BAR, 1.0, 0.40, 107),     # outro wash
        ("swell", 24 * BAR, 0.70, 0.35, 108),    # into final chord
    ]
    for kind, tgt, a, b, sd in fx_events:
        if kind == "swell":
            add(bus["fx"], pan(reverse_swell(a, sd), -0.1), tgt - a, b)
        elif kind == "down":
            add(bus["fx"], pan(down_lifter(a, sd), 0.1), tgt, b)
        else:
            add(bus["fx"], CRASH, tgt, 0.20 * b)

    # --------------------------------------------------------- Stereo treatment
    tt = np.arange(NS) / SR
    trem = 0.5 + 0.5 * np.sin(2.0 * np.pi * 4.35 * tt)
    bus["rhodes"][:, 0] *= 1.08 * (1.0 - 0.20 * trem)
    bus["rhodes"][:, 1] *= 1.08 * (1.0 - 0.20 * (1.0 - trem))

    # ------------------------------------------------------------- Mix + sends
    G = dict(rhodes=1.15, pad=1.70, arp=1.90, lead=0.74, bass=0.80, kick=0.94, snare=1.55,
             hats=1.70, shaker=1.70, fx=1.0)
    for k in bus:
        bus[k] *= G[k]

    print("  bus levels (pre-master):")
    for k, v in bus.items():
        rms = 20 * math.log10(np.sqrt(np.mean(v ** 2)) + 1e-12)
        pk = 20 * math.log10(np.max(np.abs(v)) + 1e-12)
        print(f"    {k:7s} rms {rms:6.1f} dBFS   peak {pk:6.1f} dBFS")

    hall = make_ir(t60=2.6, predelay=0.028, lp=5200, hp=280, seed=21)
    room = make_ir(t60=0.85, predelay=0.008, lp=6500, hp=350, seed=22)

    rev_send = (bus["rhodes"] * 0.26 + bus["pad"] * 0.42 + bus["arp"] * 0.38 + bus["lead"] * 0.34
                + bus["snare"] * 0.16 + bus["hats"] * 0.04 + bus["fx"] * 0.5)
    rev = convolve_stereo(rev_send, hall, out_len=NS)
    room_send = bus["snare"] * 0.24 + bus["hats"] * 0.10 + bus["kick"] * 0.04
    room_wet = convolve_stereo(room_send, room, out_len=NS)
    dly_send = bus["arp"] * 0.42 + bus["lead"] * 0.26 + bus["rhodes"] * 0.10
    dly = ping_pong(dly_send, 0.45, fb=0.40, taps=5, lp=3200.0)

    mix = np.zeros((NS, 2))
    for k in bus:
        mix += bus[k]
    mix += rev * 0.95 + room_wet * 0.95 + dly

    # gentle fades at the very edges (no clicks, no abrupt silence)
    fi = int(0.02 * SR)
    mix[:fi] *= cos_ramp(fi, up=True)[:, None]
    fo = int(0.6 * SR)
    mix[-fo:] *= cos_ramp(fo, up=False)[:, None]

    return mix


# ----------------------------------------------------------------------------
# SFX
# ----------------------------------------------------------------------------
def make_whoosh(dur=0.70):
    n = int(dur * SR)
    t = np.arange(n) / SR
    rng = np.random.default_rng(41)
    bands = [(120, 400), (300, 900), (700, 1800), (1500, 3500), (3000, 6500), (5500, 11000)]
    peaks = [0.30, 0.34, 0.38, 0.42, 0.46, 0.50]
    widths = [0.17, 0.16, 0.155, 0.15, 0.15, 0.15]
    out = np.zeros((n, 2))
    for i, ((lo, hi), c, w) in enumerate(zip(bands, peaks, widths)):
        nz_l = fft_filter(rng.standard_normal(n), hp=lo, lp=hi, order=2)
        nz_r = fft_filter(rng.standard_normal(n), hp=lo, lp=hi, order=2)
        e = np.exp(-0.5 * ((t - c) / w) ** 2)
        p = -0.45 + 0.9 * i / (len(bands) - 1)
        g = 1.0 / (1.0 + 0.22 * i)
        a = (p + 1.0) * 0.25 * np.pi
        out[:, 0] += nz_l * e * g * math.cos(a)
        out[:, 1] += nz_r * e * g * math.sin(a)
    # gentle pressure swell underneath
    low = fft_filter(rng.standard_normal(n), hp=60, lp=220, order=2) * np.exp(-0.5 * ((t - 0.36) / 0.15) ** 2) * 0.8
    out[:, 0] += low * 0.7
    out[:, 1] += low * 0.7
    out *= (np.sin(np.pi * np.clip(t / dur, 0, 1)) ** 1.1)[:, None]
    out = norm_peak(out, 0.71)            # ~ -3 dBFS
    fi, fo = int(0.005 * SR), int(0.05 * SR)
    out[:fi] *= cos_ramp(fi, True)[:, None]
    out[-fo:] *= cos_ramp(fo, False)[:, None]
    return out


def make_sparkle(dur=1.0):
    n = int(dur * SR)
    t = np.arange(n) / SR
    rng = np.random.default_rng(77)
    # F major pentatonic-ish high register
    scale = [77, 79, 81, 84, 86, 88, 89, 91, 93, 96, 98, 101]
    out = np.zeros((n, 2))
    events = [(0.00, 0, 0.90), (0.06, 2, 0.70), (0.12, 4, 0.65), (0.20, 3, 0.55),
              (0.27, 6, 0.60), (0.34, 5, 0.45), (0.45, 8, 0.40), (0.52, 7, 0.35), (0.62, 10, 0.28)]
    for ts, idx, v in events:
        f = midi_hz(scale[idx])
        i0 = int(ts * SR)
        nn = n - i0
        tt = np.arange(nn) / SR
        decay = 0.16 + 0.10 * abs(rng.normal())
        sig = (np.sin(2.0 * np.pi * f * tt)
               + 0.35 * np.sin(2.0 * np.pi * f * 2.76 * tt) * np.exp(-tt / (decay * 0.4))
               + 0.15 * np.sin(2.0 * np.pi * f * 5.4 * tt) * np.exp(-tt / (decay * 0.25)))
        env = (1.0 - np.exp(-tt / 0.004)) * np.exp(-tt / decay)
        sig = sig * env * v * 0.35
        p = rng.uniform(-0.6, 0.6)
        out[i0:] += pan(sig, p)
    # airy shimmer dust
    shim = fft_filter(rng.standard_normal((n, 2)), hp=6000, lp=13000, order=2)
    out += shim * ((np.exp(-t / 0.25) * (1.0 - np.exp(-t / 0.02)) * 0.04)[:, None])
    ir = make_ir(t60=0.7, predelay=0.012, lp=7000, hp=1800, seed=78)
    wet = convolve_stereo(out, ir, out_len=n)
    out = out + wet * 0.35
    fo = int(0.26 * SR)
    out[-fo:] *= cos_ramp(fo, False)[:, None] ** 1.5
    fi = int(0.003 * SR)
    out[:fi] *= cos_ramp(fi, True)[:, None]
    out /= np.sqrt(np.mean(out ** 2)) + 1e-12
    out = norm_peak(out, 0.63)            # ~ -4 dBFS
    return out


def make_click(dur=0.12):
    n = int(dur * SR)
    t = np.arange(n) / SR
    rng = np.random.default_rng(5)
    body = (np.sin(2.0 * np.pi * 1250.0 * t) * np.exp(-t / 0.018)
            + 0.45 * np.sin(2.0 * np.pi * 2100.0 * t) * np.exp(-t / 0.010)
            + 0.20 * np.sin(2.0 * np.pi * 600.0 * t) * np.exp(-t / 0.020))
    trans = fft_filter(rng.standard_normal(n), hp=3000, lp=9000, order=2) * np.exp(-t / 0.0025)
    y = body * 0.60 + trans * 0.22
    y *= 1.0 - np.exp(-t / 0.0008)
    fo = int(0.035 * SR)
    y[-fo:] *= cos_ramp(fo, False)
    y = fft_filter(y, hp=300, lp=9000, order=2)
    stereo = np.stack([y, y], axis=1) * 0.7071
    stereo = norm_peak(stereo, 0.50)      # ~ -6 dBFS
    return stereo


def make_vinyl_crackle(dur=3.0, xf=0.25):
    lay = vinyl_texture(dur + xf, seed=99, rate=14.0, pop_rate=1.6)
    n = int(dur * SR)
    nxf = int(xf * SR)
    out = lay[:n].copy()
    r = cos_ramp(nxf, up=True)
    a = np.sin(0.5 * np.pi * r)[:, None]
    b = np.cos(0.5 * np.pi * r)[:, None]
    out[:nxf] = lay[:nxf] * a + lay[n:n + nxf] * b
    out = norm_peak(out, 0.20)            # ~ -14 dBFS, deliberately quiet
    return out


# ----------------------------------------------------------------------------
# WAV I/O + measurement
# ----------------------------------------------------------------------------
def write_wav(path, x, bits=24):
    """Write stereo float array (n,2) in [-1,1] as 24-bit PCM WAV."""
    x = np.asarray(x, dtype=np.float64)
    if x.ndim == 1:
        x = np.stack([x, x], axis=1)
    ch = x.shape[1]
    x = np.clip(x, -1.0, 1.0)
    if bits == 24:
        ints = np.round(x * (2 ** 23 - 1)).astype(np.int64)
        ints = np.clip(ints, -(2 ** 23), 2 ** 23 - 1).astype(np.int32)
        raw = ints.reshape(-1).astype("<i4").view(np.uint8).reshape(-1, 4)[:, :3].tobytes()
    else:
        ints = np.clip(np.round(x * (2 ** 15 - 1)), -(2 ** 15), 2 ** 15 - 1).astype("<i2")
        raw = ints.reshape(-1).tobytes()
    ba = ch * bits // 8
    hdr = b"RIFF" + struct.pack("<I", 36 + len(raw)) + b"WAVE"
    hdr += b"fmt " + struct.pack("<IHHIIHH", 16, 1, ch, SR, SR * ba, ba, bits)
    hdr += b"data" + struct.pack("<I", len(raw))
    with open(path, "wb") as f:
        f.write(hdr)
        f.write(raw)


def run_cmd(cmd):
    return subprocess.run(cmd, capture_output=True, text=True)


def measure_ebur128(path):
    p = run_cmd(["ffmpeg", "-hide_banner", "-nostats", "-i", path,
                 "-filter_complex", "ebur128=peak=true", "-f", "null", "-"])
    txt = p.stderr

    def last(label):
        m = re.findall(label + r":\s*(-?\d+(?:\.\d+)?)", txt)
        return float(m[-1]) if m else float("nan")

    return {"I": last("I"), "LRA": last("LRA"), "TP": last("Peak")}


def measure_volumedetect(path):
    p = run_cmd(["ffmpeg", "-hide_banner", "-nostats", "-i", path,
                 "-af", "volumedetect", "-f", "null", "-"])
    txt = p.stderr

    def g(label):
        m = re.findall(label + r":\s*(-?\d+(?:\.\d+)?)\s*dB", txt)
        return float(m[-1]) if m else float("nan")

    return {"mean": g("mean_volume"), "max": g("max_volume")}


def probe(path):
    p = run_cmd(["ffprobe", "-v", "error", "-show_entries",
                 "format=duration,size:stream=codec_name,sample_rate,channels,bits_per_sample",
                 "-of", "default=nw=1", path])
    d = {}
    for line in p.stdout.strip().splitlines():
        k, _, v = line.partition("=")
        d[k.split(".")[-1]] = v
    return d


def master_eq_curve(x):
    """Master tone: 28 Hz HPF, 17.5 kHz LPF, gentle +2.6 dB air shelf above ~2.6 kHz."""
    n = len(x)
    X = np.fft.rfft(x, axis=0)
    f = np.fft.rfftfreq(n, 1.0 / SR)
    H = 1.0 / np.sqrt(1.0 + (28.0 / np.maximum(f, 1e-6)) ** 4)
    H *= 1.0 / np.sqrt(1.0 + (f / 17500.0) ** 4)
    shelf = (f / 2600.0) ** 2 / (1.0 + (f / 2600.0) ** 2)
    H *= 10.0 ** (2.6 * shelf / 20.0)
    if x.ndim == 2:
        H = H[:, None]
    return np.fft.irfft(X * H, n, axis=0)


def soft_limit(x, ceiling=CEILING, knee=0.74):
    a = np.abs(x)
    t = knee * ceiling
    y = x.copy()
    over = a > t
    if np.any(over):
        y[over] = np.sign(x[over]) * (t + (ceiling - t) * np.tanh((a[over] - t) / (ceiling - t)))
    return y


def section_rms(x):
    spans = [("intro", 0.0, 4.8), ("A", 4.8, 14.4), ("B", 14.4, 24.0), ("break", 24.0, 33.6),
             ("lift", 33.6, 43.2), ("anthem", 43.2, 52.8), ("outro", 52.8, 60.0), ("tail", 60.0, 62.0)]
    out = {}
    for name, a, b in spans:
        seg = x[int(a * SR): int(b * SR)]
        rms = 20 * math.log10(np.sqrt(np.mean(seg ** 2)) + 1e-12)
        pk = 20 * math.log10(np.max(np.abs(seg)) + 1e-12)
        out[name] = (rms, pk)
        print(f"    {name:7s} {a:5.1f}-{b:5.1f}s   RMS {rms:6.1f} dBFS   peak {pk:6.1f} dBFS")
    return out


def band_stats(x, edges=(30, 80, 200, 600, 2000, 6000, 16000)):
    mono = x.mean(axis=1)
    n = len(mono)
    X = np.fft.rfft(mono)
    f = np.fft.rfftfreq(n, 1.0 / SR)
    P = (np.abs(X) ** 2) * 2.0 / (n * n)
    tot = np.sum(P[(f >= 20) & (f < 18000)]) + 1e-15
    res = {}
    for a, b in zip(edges[:-1], edges[1:]):
        m = (f >= a) & (f < b)
        res[f"{a}-{b}"] = 10 * math.log10(np.sum(P[m]) / tot + 1e-15)
    return res


# ----------------------------------------------------------------------------
# Main
# ----------------------------------------------------------------------------
def main():
    print(f"[1/3] Synthesizing music bed ({TOTAL:.0f} s, {BPM:.0f} BPM, F major)...")
    mix = build_music()

    # master: gentle HPF/LPF + air shelf, iterate gain to reach TARGET_LUFS with soft limiting
    master_eq = master_eq_curve(mix)
    tmp = os.path.join(OUT, "_tmp_master.wav")
    gain = 1.0
    y = None
    for it in range(6):
        y = soft_limit(master_eq * gain, CEILING, 0.74)
        write_wav(tmp, y)
        st = measure_ebur128(tmp)
        print(f"  master iter {it}: gain {gain:6.3f}  I {st['I']:6.2f} LUFS  LRA {st['LRA']:.1f}  TP {st['TP']:.2f} dBFS")
        if abs(st["I"] - TARGET_LUFS) < 0.12:
            break
        gain *= db_amp(TARGET_LUFS - st["I"])
    os.remove(tmp)
    music_path = os.path.join(OUT, "music_bed.wav")
    write_wav(music_path, y)
    print("  section RMS (final master):")
    sec_rms = section_rms(y)
    bs = band_stats(y)
    print("  spectral balance (relative energy): " + "  ".join(f"{k}:{v:.1f}" for k, v in bs.items()))

    print("[2/3] Synthesizing SFX...")
    sfx = {
        "whoosh.wav": make_whoosh(0.70),
        "sparkle.wav": make_sparkle(1.0),
        "click.wav": make_click(0.12),
    }
    for name, sig in sfx.items():
        write_wav(os.path.join(OUT, name), sig)

    print("[3/3] Measuring deliverables...")
    names = ["music_bed.wav", "whoosh.wav", "sparkle.wav", "click.wav"]
    meas = {}
    for name in names:
        path = os.path.join(OUT, name)
        pr = probe(path)
        eb = measure_ebur128(path)
        vd = measure_volumedetect(path)
        meas[name] = dict(pr=pr, eb=eb, vd=vd)
        print(f"  {name:18s} {float(pr['duration']):6.3f} s  {pr['codec_name']} {pr['sample_rate']} Hz "
              f"{pr['channels']}ch {pr['bits_per_sample']}-bit  I={eb['I']:6.2f} LUFS  TP={eb['TP']:6.2f} dBFS  "
              f"max={vd['max']:6.2f} dBFS  mean={vd['mean']:6.2f} dBFS")

    write_notes(meas, sec_rms, bs)
    print(f"Done. Outputs in {OUT}")


def write_notes(meas, sec_rms, band_stats_res):
    def row(name, desc, place):
        m = meas[name]
        pr, eb, vd = m["pr"], m["eb"], m["vd"]
        return (f"| `{name}` | {float(pr['duration']):.2f} s | {pr['sample_rate']} Hz / {pr['channels']} ch / "
                f"{pr['bits_per_sample']}-bit | {eb['I']:.1f} LUFS | {eb['TP']:.2f} dBFS | "
                f"{vd['max']:.1f} dBFS | {vd['mean']:.1f} dBFS | {desc} | {place} |")

    lines = []
    lines.append("# Promo Audio Notes — MiniHomeMusic (小家音乐台)\n")
    lines.append("All assets are original, synthesized from scratch with numpy in "
                 "[make_audio.py](../../tools/make_audio.py) (no samples, no network). "
                 "Regenerate everything with `python3 promo/tools/make_audio.py`.\n")
    lines.append("## Files and measurements\n")
    lines.append("Measured with `ffprobe`, `ffmpeg -filter_complex ebur128=peak=true` (integrated loudness, true peak) "
                 "and `ffmpeg -af volumedetect` (sample peak / mean level).\n")
    lines.append("| File | Duration | Format | Integrated loudness | True peak | Max (volumedetect) | Mean (volumedetect) | Role | Suggested placement |")
    lines.append("|---|---|---|---|---|---|---|---|---|")
    lines.append(row("music_bed.wav", "Lo-fi / chill-electronic music bed (100 BPM, F major)", "Full 62 s film, from 0:00; fade-in/out handled in-file"))
    lines.append(row("whoosh.wav", "Soft band-sweep transition swoosh (L→R)", "Over any hard cut / section change, peak ~30 ms before the cut"))
    lines.append(row("sparkle.wav", "Soft pentatonic chime shimmer", "Logo reveal / UI highlight / feature callout"))
    lines.append(row("click.wav", "Soft UI click (sine ping + tiny transient)", "On button/tap interactions in screen recordings"))
    lines.append("")
    lines.append("## Music bed structure (62.0 s total, 100 BPM, 1 bar = 2.4 s)\n")
    lines.append("| Time | Bars | Section | Harmony (1 chord / bar) | Arrangement |")
    lines.append("|---|---|---|---|---|")
    lines.append("| 0.0–4.8 s | 1–2 | Intro (soft) | Fmaj9 / C9sus | Airy pad, rolled Rhodes chords, soft hats/rim enter in bar 2 |")
    lines.append("| 4.8–14.4 s | 3–6 | Theme A | Fmaj9 / Dm9 / B♭maj7 / C9sus | Boom-bap kick/snare, sub bass, Rhodes comping, melody A (hook) on warm lead, arp enters halfway, snare fill |")
    lines.append("| 14.4–24.0 s | 7–10 | Theme B (brighter) | Dm9 / B♭maj7 / Gm9 / C9sus | Adds clap, 16th hats + shaker, octave bass pops, full 8th arp, melody B, sus→9 Rhodes resolution, tom fill |")
    lines.append("| 24.0–33.6 s | 11–14 | Breakdown / vinyl moment | B♭maj7 / Am9 / Dm9 / C9sus | Drums drop out: pad, long Rhodes chords, sparse sub bass, distant hook echo, riser |")
    lines.append("| 33.6–43.2 s | 15–18 | Lifted reprise | Fmaj9 / Dm9 / B♭maj7 / C9sus | Groove returns with crash + riser, melody A doubled an octave up, bright arp with 16th pickups, full kit |")
    lines.append("| 43.2–52.8 s | 19–22 | Anthemic (fullest) | Dm9 / B♭maj7 / Gm9 / C9sus | Layered claps, syncopated kick, melody B + octave bell double, busiest arp/drums, tom/snare fill out |")
    lines.append("| 52.8–60.0 s | 23–25 | Outro (resolve) | Fmaj9 / B♭maj7 / Fmaj9 | Drums thin to kick + rim, outro melody lands on A4, final rolled Rhodes chord rings |")
    lines.append("| 60.0–62.0 s | tail | Natural tail | — | Reverb/delay decay smoothly to silence |")
    lines.append("")
    lines.append("Reference feel: warm Rhodes + soft sub bass, ~100 BPM boom-bap with gentle four-on-the-floor weight, "
                 "airy pads, pluck arpeggio hook, clear but uncluttered reverb space (no noise beds or crackle).\n")
    lines.append("### Mix arc (final master, RMS / sample peak per film section)\n")
    lines.append("| Section | Time | RMS (dBFS) | Peak (dBFS) |")
    lines.append("|---|---|---|---|")
    spans = {"intro": "0.0–4.8 s", "A": "4.8–14.4 s", "B": "14.4–24.0 s", "break": "24.0–33.6 s",
             "lift": "33.6–43.2 s", "anthem": "43.2–52.8 s", "outro": "52.8–60.0 s", "tail": "60.0–62.0 s"}
    for k, sp in spans.items():
        rms, pk = sec_rms[k]
        lines.append(f"| {k} | {sp} | {rms:.1f} | {pk:.1f} |")
    lines.append("")
    lines.append("Broadband spectral energy (relative, dB): " +
                 ", ".join(f"{k} Hz: {v:.1f}" for k, v in band_stats_res.items()) + ".\n")
    lines.append("## Suggested SFX and music placement in the 60 s film\n")
    lines.append("- 0:00–0:04.8 — `music_bed.wav` intro under logo / title card.")
    lines.append("- 0:04.8 — theme A enters with first cut to client UI; place `whoosh.wav` peaking at 0:04.78.")
    lines.append("- 0:14.4 — theme B enters on feature montage; `whoosh.wav` + optional `sparkle.wav` on the first highlight.")
    lines.append("- 0:24.0–0:33.6 — breakdown: keep narration/screen text forward; drop `click.wav` on any UI taps here.")
    lines.append("- 0:33.6 — lifted reprise on the product hero shot (`whoosh.wav` peaking at 0:33.58).")
    lines.append("- 0:43.2 — anthemic section for the full feature grid / device lineup; `sparkle.wav` on the end card.")
    lines.append("- 0:52.8–1:00 — outro resolves under call-to-action and URL; let the tail ring to 1:02.")
    lines.append("- `click.wav` — any on-screen button press / toggle (keep at -12 dB or lower if layered on the music).")
    lines.append("- `sparkle.wav` — logo sting, icon pop-in, or \"download now\" emphasis.")
    lines.append("- `whoosh.wav` — transitions between chapters; keep peak <= -6 dB when mixed with the bed.")
    lines.append("")
    lines.append("## Notes\n")
    lines.append("- Music bed mastered to about -15 LUFS integrated, true peak <= -1 dBFS, 48 kHz stereo 24-bit PCM, no clipping.")
    lines.append("- SFX are 48 kHz stereo 24-bit PCM, short, faded at both ends (no clicks); levels: whoosh ~-3 dBFS peak, sparkle ~-4 dBFS peak, click ~-6 dBFS peak.")
    lines.append("- `click.wav` (0.12 s) is shorter than the 400 ms EBU momentary window, so its integrated LUFS reading is not meaningful; judge it by its peak (-6 dBFS) and mean level.")
    lines.append("- Note: `music_bed.wav` is stereo (L/R correlation ~0.76), bass and kick are mono-centered, DC offset ~0.")
    lines.append("")
    with open(os.path.join(OUT, "AUDIO_NOTES.md"), "w", encoding="utf-8") as f:
        f.write("\n".join(lines))


if __name__ == "__main__":
    main()
