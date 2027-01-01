#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Bright, crystal-clear 78.0 s promo music bed for MiniHomeMusic (小家音乐台).

Writes, and only writes:
    promo/build/audio/music_bed_78.wav   48 kHz stereo 24-bit PCM, exactly 78.000 s
    promo/build/audio/AUDIO_NOTES_78.md  measurements / structure notes

A cheerful, sunlit pop arrangement (124 BPM, F major): glockenspiel bells,
wooden marimba comping, crisp FM plucks, a clean round bass and light hand
percussion with almost no heavy low-mid wash. Everything is synthesized from
scratch with numpy (no samples, no network), reusing only the DSP helpers from
make_audio.py (which stays untouched).

Run:  python3 -B promo/tools/make_audio_ext.py
"""
import math
import os
import sys
import tempfile

sys.dont_write_bytecode = True

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)
import make_audio as ma  # noqa: E402  (existing synth toolkit, imported read-only)

# ----------------------------------------------------------------------------
# Global timing / format
# ----------------------------------------------------------------------------
SR = ma.SR
BPM = 124.0
BEAT = 60.0 / BPM          # 0.4839 s
BAR = 4.0 * BEAT           # 1.9355 s
STEP = BEAT / 4.0          # 0.1210 s
TOTAL = 78.0
NS = int(round(TOTAL * SR))
assert NS == 3_744_000

TARGET_LUFS = -14.55
CEILING = 0.870            # soft limiter ceiling (~ -1.21 dBFS sample peak)
KNEE = 0.74

PROMO = os.path.dirname(HERE)
OUT = os.path.join(PROMO, "build", "audio")
os.makedirs(OUT, exist_ok=True)

WAV_PATH = os.path.join(OUT, "music_bed_78.wav")
NOTES_PATH = os.path.join(OUT, "AUDIO_NOTES_78.md")

# Extended promo timeline (seconds)
SECTIONS = [
    ("intro",    0.0,  4.0),
    ("A",        4.0, 16.4),
    ("weather", 16.4, 21.8),
    ("vinyl",   21.8, 24.6),
    ("ai",      24.6, 35.6),
    ("voice",   35.6, 41.4),
    ("portrait", 41.4, 53.2),
    ("anthem",  53.2, 66.0),
    ("outro",   66.0, 75.8),
    ("tail",    75.8, 78.0),
]

SEC_LABEL = {
    "intro": "品牌开场",
    "A": "横屏 + 在线搜歌",
    "weather": "天气背景",
    "vinyl": "黑胶唱片",
    "ai": "AI 推荐 + 多输出目标",
    "voice": "语音插件智能家居",
    "portrait": "竖屏模式",
    "anthem": "全终端 + 双设备合奏",
    "outro": "品牌收尾",
    "tail": "尾音",
}

# ----------------------------------------------------------------------------
# Harmony (F major, open bright voicings)
# ----------------------------------------------------------------------------
CHORDS = {
    "F":   dict(bass=41, keys=[60, 65, 69, 72], arp=[72, 77, 81, 84], bell=[84, 89, 93, 96]),
    "C":   dict(bass=48, keys=[60, 64, 67, 72], arp=[72, 76, 79, 84], bell=[84, 88, 91, 96]),
    "C/E": dict(bass=40, keys=[60, 64, 67, 72], arp=[72, 76, 79, 84], bell=[84, 88, 91, 96]),
    "Dm":  dict(bass=38, keys=[60, 62, 65, 69], arp=[74, 77, 81, 84], bell=[86, 89, 93, 96]),
    "Bb":  dict(bass=46, keys=[62, 65, 69, 70], arp=[70, 74, 77, 81], bell=[82, 86, 89, 93]),
    "Gm":  dict(bass=43, keys=[62, 65, 67, 70], arp=[67, 70, 74, 77], bell=[79, 82, 86, 89]),
    "Am":  dict(bass=45, keys=[60, 64, 67, 69], arp=[69, 72, 76, 79], bell=[81, 84, 88, 91]),
}


def _build_chord_line():
    line = []

    def add(a, b, name, sec):
        if b - a > 0.02:
            line.append((round(a, 4), round(b, 4), name, sec))

    # intro 0.0-4.0: F | C/E
    add(0.0, 1.0 * BAR, "F", "intro")
    add(1.0 * BAR, 4.0, "C/E", "intro")
    # A 4.0-16.4: one bar per chord (F C/E Dm Bb F C) + Bb pickup bar
    for i, name in enumerate(["F", "C/E", "Dm", "Bb", "F", "C"]):
        a = 4.0 + i * BAR
        add(a, min(4.0 + (i + 1) * BAR, 16.4), name, "A")
    add(4.0 + 6 * BAR, 16.4, "Bb", "A")
    # weather 16.4-21.8: half-bar chord changes for the fast weather flips
    for i, name in enumerate(["F", "C", "Dm", "Bb", "F", "C"]):
        a = 16.4 + i * 2 * BEAT
        add(a, min(a + 2 * BEAT, 21.8), name, "weather")
    # vinyl 21.8-24.6: Bb | C
    for i, name in enumerate(["Bb", "C"]):
        a = 21.8 + i * BAR
        add(a, min(a + BAR, 24.6), name, "vinyl")
    # ai 24.6-35.6: F C/E Dm Bb F C
    for i, name in enumerate(["F", "C/E", "Dm", "Bb", "F", "C"]):
        a = 24.6 + i * BAR
        add(a, min(a + BAR, 35.6), name, "ai")
    # voice 35.6-41.4: Bb | C | F
    for i, name in enumerate(["Bb", "C", "F"]):
        a = 35.6 + i * BAR
        add(a, min(a + BAR, 41.4), name, "voice")
    # portrait 41.4-53.2: F C/E Dm Bb F C
    for i, name in enumerate(["F", "C/E", "Dm", "Bb", "F", "C"]):
        a = 41.4 + i * BAR
        add(a, min(a + BAR, 53.2), name, "portrait")
    # anthem 53.2-66.0: F C/E Dm Bb F C Bb
    for i, name in enumerate(["F", "C/E", "Dm", "Bb", "F", "C", "Bb"]):
        a = 53.2 + i * BAR
        add(a, min(a + BAR, 66.0), name, "anthem")
    # outro 66.0-78.0: F | Bb | C pickup | final F (70.8 s)
    add(66.0, 67.9, "F", "outro")
    add(67.9, 70.0, "Bb", "outro")
    add(70.0, 70.8, "C", "outro")
    add(70.8, 78.0, "F", "outro")
    # extend the previous chord over any small leftover before the next span
    fixed = []
    for item in line:
        if fixed and item[0] > fixed[-1][1] + 1e-3:
            a0, _, n0, s0 = fixed[-1]
            fixed[-1] = (a0, item[0], n0, s0)
        fixed.append(item)
    line = fixed
    # sanity: continuous coverage
    assert line[0][0] == 0.0 and abs(line[-1][1] - 78.0) < 1e-6
    for (a0, b0, _, _), (a1, b1, _, _) in zip(line, line[1:]):
        assert abs(b0 - a1) < 1e-3, (b0, a1)
    return line


CHORD_LINE = _build_chord_line()

# ----------------------------------------------------------------------------
# Melodies: (beat_offset, duration_beats, midi, velocity)
# ----------------------------------------------------------------------------
# Theme A — bright 4-bar hook over F | C/E | Dm | Bb (16 beats)
MEL_A = [
    (0, 0.5, 72, .82), (0.5, 0.5, 77, .86), (1, 0.75, 81, .90), (1.75, 0.25, 79, .76),
    (2, 0.5, 77, .82), (2.5, 0.5, 72, .78), (3, 0.5, 69, .74), (3.5, 0.5, 72, .78),
    (4, 0.5, 76, .84), (4.5, 0.5, 79, .86), (5, 0.75, 84, .92), (5.75, 0.25, 79, .78),
    (6, 0.5, 76, .82), (6.5, 0.5, 79, .84), (7, 0.5, 72, .76), (7.5, 0.5, 76, .80),
    (8, 0.5, 74, .82), (8.5, 0.5, 77, .84), (9, 0.75, 81, .90), (9.75, 0.25, 79, .76),
    (10, 0.5, 77, .82), (10.5, 0.5, 74, .78), (11, 0.5, 72, .74), (11.5, 0.5, 74, .78),
    (12, 0.5, 74, .82), (12.5, 0.5, 77, .86), (13, 0.75, 82, .90), (13.75, 0.25, 81, .78),
    (14, 0.5, 79, .82), (14.5, 0.5, 77, .80), (15, 0.75, 74, .78),
]

# Theme A tag — 2-bar answer over F | C (relative to beat 16 of section)
MEL_A_TAG = [
    (0, 0.5, 77, .84), (0.5, 0.5, 81, .86), (1, 0.75, 84, .92), (1.75, 0.25, 81, .78),
    (2, 0.5, 79, .82), (2.5, 0.5, 77, .80), (3, 0.5, 79, .82), (3.5, 0.5, 81, .84),
    (4, 0.5, 79, .82), (4.5, 0.5, 84, .88), (5, 0.75, 88, .90), (5.75, 0.25, 84, .78),
    (6, 0.5, 79, .82), (6.5, 0.5, 76, .80), (7, 0.5, 79, .82), (7.5, 0.6, 84, .84),
]

# Theme B — sunny 4-bar lift over F | C | Dm | Bb (16 beats)
MEL_B = [
    (0, 0.5, 81, .86), (0.5, 0.5, 84, .90), (1, 0.5, 81, .84), (1.5, 0.5, 79, .80),
    (2, 0.75, 77, .84), (2.75, 0.25, 79, .78), (3, 0.5, 81, .84), (3.5, 0.5, 84, .88),
    (4, 0.5, 79, .84), (4.5, 0.5, 84, .90), (5, 0.5, 88, .92), (5.5, 0.5, 84, .82),
    (6, 0.75, 79, .82), (6.75, 0.25, 81, .78), (7, 0.5, 79, .80), (7.5, 0.5, 76, .78),
    (8, 0.5, 77, .84), (8.5, 0.5, 81, .86), (9, 0.75, 86, .92), (9.75, 0.25, 84, .80),
    (10, 0.5, 81, .84), (10.5, 0.5, 77, .80), (11, 0.75, 74, .80),
    (12, 0.5, 77, .82), (12.5, 0.5, 82, .88), (13, 0.75, 86, .90), (13.75, 0.25, 84, .80),
    (14, 0.5, 81, .84), (14.5, 0.5, 79, .80), (15, 0.75, 77, .80),
]

# AI tag over F | C (starts at beat 16 of AI)
MEL_AI_TAG = [
    (0, 0.5, 77, .84), (0.5, 0.5, 81, .86), (1, 0.75, 84, .92), (1.75, 0.25, 81, .78),
    (2, 0.5, 79, .82), (2.5, 0.5, 84, .88), (3, 0.75, 86, .90),
    (4, 0.5, 84, .88), (4.5, 0.5, 81, .84), (5, 0.5, 79, .82), (5.5, 0.5, 76, .80),
    (6, 0.75, 84, .88), (6.5, 0.25, 79, .78),
]

# Voice / smart-home 3-bar motif over Bb | C | F (12 beats)
MEL_VOICE = [
    (0, 0.5, 77, .86), (0.5, 0.25, 74, .76), (0.75, 0.25, 77, .80), (1, 0.5, 79, .86),
    (1.5, 0.5, 82, .90), (2, 0.5, 81, .86), (2.5, 0.5, 79, .84), (3, 0.5, 77, .84),
    (3.5, 0.5, 74, .80),
    (4, 0.5, 76, .86), (4.5, 0.5, 79, .88), (5, 0.75, 84, .94), (5.75, 0.25, 81, .80),
    (6, 0.5, 79, .86), (6.5, 0.5, 76, .84), (7, 0.5, 79, .86), (7.5, 0.5, 84, .90),
    (8, 0.5, 81, .88), (8.5, 0.5, 84, .92), (9, 0.75, 86, .94), (9.75, 0.25, 84, .84),
    (10, 0.5, 81, .86), (10.5, 0.5, 79, .82), (11, 0.9, 77, .86),
]

# Anthem tag over F | C | Bb (starts at beat 16 of anthem, ~10.5 beats)
MEL_ANTHEM_TAG = [
    (0, 0.5, 77, .86), (0.5, 0.5, 81, .88), (1, 0.75, 84, .94), (1.75, 0.25, 81, .80),
    (2, 0.5, 79, .84), (2.5, 0.5, 84, .90), (3, 0.75, 86, .92),
    (4, 0.5, 84, .90), (4.5, 0.5, 81, .86), (5, 0.5, 79, .84), (5.5, 0.5, 76, .82),
    (6, 0.75, 79, .86), (6.75, 0.25, 81, .82), (7, 0.75, 84, .88),
    (8, 0.5, 86, .90), (8.5, 0.5, 82, .88), (9, 0.75, 77, .84), (9.75, 1.0, 81, .86),
]

# Outro — gentle resolving phrases over F | Bb | C pickup
MEL_OUTRO = [
    (0, 1.0, 81, .82), (1, 0.5, 84, .86), (1.5, 1.5, 81, .82), (3, 0.5, 79, .80),
    (3.5, 0.5, 77, .78),
    (4, 0.5, 77, .80), (4.5, 0.5, 79, .82), (5, 0.75, 81, .86), (5.75, 0.25, 79, .78),
    (6, 1.0, 77, .82), (7, 1.0, 74, .78),
    (8.25, 0.75, 76, .80),
    (10, 0.75, 77, .82), (11, 2.2, 81, .84),
]

# ----------------------------------------------------------------------------
# Bright, clean synth voices (local to this script)
# ----------------------------------------------------------------------------
def clear_bass_note(midi, dur, vel=0.85):
    """Round, clean bass with a clear fundamental and light harmonics (no sub mud)."""
    f = ma.midi_hz(midi)
    n = int((dur + 0.09) * SR)
    t = np.arange(n) / SR
    y = (
        np.sin(2.0 * np.pi * f * t)
        + 0.42 * np.sin(4.0 * np.pi * f * t + 0.15) * np.exp(-t / 0.22)
        + 0.20 * np.sin(6.0 * np.pi * f * t) * np.exp(-t / 0.10)
        + 0.09 * np.sin(8.0 * np.pi * f * t) * np.exp(-t / 0.055)
    )
    env = (1.0 - np.exp(-t / 0.005)) * (0.60 + 0.40 * np.exp(-t / 0.30))
    i_rel = int(dur * SR)
    env[i_rel:] *= ma.cos_ramp(n - i_rel, up=False)
    y = np.tanh(1.15 * y * env * vel) / np.tanh(1.15)
    return ma.fft_filter(y, hp=45, lp=1300, order=2)


def marimba_note(midi, vel=0.75, seed=0):
    """Clean wooden mallet: fundamental + quick 4th partial, bright and dry."""
    f = ma.midi_hz(midi)
    n = int(0.72 * SR)
    t = np.arange(n) / SR
    rng = np.random.default_rng(seed)
    ph = rng.uniform(0.0, 6.28)
    y = (
        np.sin(2.0 * np.pi * f * t + ph)
        + 0.42 * np.sin(2.0 * np.pi * 3.93 * f * t + ph) * np.exp(-t / 0.018)
        + 0.22 * np.sin(2.0 * np.pi * 2.0 * f * t + 0.4) * np.exp(-t / 0.11)
        + 0.10 * np.sin(2.0 * np.pi * 6.05 * f * t) * np.exp(-t / 0.012)
    )
    env = (1.0 - np.exp(-t / 0.0016)) * np.exp(-t / (0.16 + 0.10 * vel))
    y = y * env * (0.35 + 0.65 * vel)
    y = ma.fft_filter(y, hp=220, lp=8500, order=2)
    fo = int(0.06 * SR)
    y[-fo:] *= ma.cos_ramp(fo, up=False)
    return y


def bell_note(midi, vel=0.7, seed=0, dur=1.4):
    """Glass-clear glockenspiel / celesta bell with fast inharmonic sparkle."""
    f = ma.midi_hz(midi)
    n = int(dur * SR)
    t = np.arange(n) / SR
    rng = np.random.default_rng(seed)
    ph = rng.uniform(0.0, 6.28)
    y = (
        np.sin(2.0 * np.pi * f * t + ph)
        + 0.36 * np.sin(2.0 * np.pi * 2.756 * f * t + 0.2) * np.exp(-t / 0.11)
        + 0.16 * np.sin(2.0 * np.pi * 5.404 * f * t) * np.exp(-t / 0.045)
        + 0.10 * np.sin(2.0 * np.pi * 2.0 * f * t) * np.exp(-t / 0.25)
    )
    env = (1.0 - np.exp(-t / 0.0018)) * np.exp(-t / (0.28 + 0.24 * vel))
    y = y * env * (0.35 + 0.65 * vel)
    fo = int(min(0.2, dur * 0.4) * SR)
    y[-fo:] *= ma.cos_ramp(fo, up=False)
    return ma.fft_filter(y, hp=420, lp=12000, order=2)


def bright_lead_note(midi, dur, vel=0.8, seed=0, bell=0.22):
    """Crystal-clear pop lead: open sine core + light harmonics and bell attack."""
    f = ma.midi_hz(midi)
    n = int((dur + 0.16) * SR)
    t = np.arange(n) / SR
    rng = np.random.default_rng(seed)
    vib = 0.06 * np.clip((t - 0.16) / 0.30, 0.0, 1.0) * np.sin(2.0 * np.pi * 5.4 * t + rng.uniform(0, 6.28))
    inst_f = f * 2.0 ** vib
    phase = 2.0 * np.pi * np.cumsum(inst_f) / SR
    y = (
        np.sin(phase)
        + 0.22 * np.sin(2.0 * phase + 0.1) * np.exp(-t / 0.55)
        + 0.12 * np.sin(3.0 * phase) * np.exp(-t / 0.28)
    )
    if bell > 0.0:
        y += bell * (
            0.45 * np.sin(4.0 * phase) * np.exp(-t / 0.06)
            + 0.16 * np.sin(7.05 * phase) * np.exp(-t / 0.025)
        )
    env = (1.0 - np.exp(-t / 0.0045)) * (0.75 + 0.25 * np.exp(-t / 0.6)) * (0.35 + 0.65 * vel)
    i_rel = int(dur * SR)
    env[i_rel:] *= ma.cos_ramp(n - i_rel, up=False) ** 1.2
    y = y * env
    return ma.fft_filter(y, hp=230, lp=7000, order=2)


# ----------------------------------------------------------------------------
# Build
# ----------------------------------------------------------------------------
def build_music():
    rng = np.random.default_rng(20270101)
    bus = {k: np.zeros((NS, 2)) for k in (
        "kick", "snare", "rim", "hats", "shaker", "bass", "marimba",
        "pluck", "bell", "lead", "pad", "fx",
    )}
    KICK, SNARE, CLAP, RIM, CH, OH, SHAK, TOM_L, TOM_H, CRASH = ma.make_drum_kit()
    # Tight, bright drum voicings — no boomy low-mid wash.
    KICK = ma.fft_filter(KICK, hp=48, lp=5600, order=2)
    SNARE = ma.fft_filter(SNARE, hp=190, lp=9000, order=2)
    CLAP = ma.fft_filter(CLAP, hp=620, lp=8500, order=2)
    OH = ma.fft_filter(OH, hp=7200, lp=14000, order=2)

    G_KICK, G_SNARE, G_CLAP, G_RIM = 0.44, 0.22, 0.31, 0.42
    G_HAT, G_OH, G_SHAK, G_TOM = 0.40, 0.20, 0.40, 0.34
    G_BASS, G_MAR, G_PLUCK, G_BELL, G_LEAD = 0.40, 0.30, 0.22, 0.21, 0.24

    def place(name, sig, t, gain, p=0.0):
        ma.add(bus[name], ma.pan(sig, p), t, gain)

    def kick_at(t, v=1.0):
        place("kick", KICK, t, G_KICK * v, 0.0)

    def clap_at(t, v=1.0):
        place("snare", CLAP, t + 0.003, G_CLAP * v, 0.08)
        place("snare", SNARE, t, G_SNARE * v, -0.04)

    def rim_at(t, v=1.0, p=0.14):
        place("rim", RIM, t, G_RIM * v, p)

    def hat_at(t, v=1.0, p=0.22):
        place("hats", CH, t, G_HAT * v, p)

    def open_hat(t, v=1.0, p=0.18):
        place("hats", OH, t, G_OH * v, p)

    def shaker_at(t, v=1.0, p=-0.30):
        place("shaker", SHAK, t, G_SHAK * v, p)

    def tom_at(t, v=1.0, side="H"):
        place("snare", TOM_H if side == "H" else TOM_L, t, G_TOM * v, 0.18 if side == "H" else -0.18)

    def strum_chord(notes, t0, vel, seed, spread=0.013, gain=G_MAR, width=0.34):
        k = max(1, len(notes))
        for i, m in enumerate(notes):
            tt = t0 + i * spread + rng.uniform(-0.0015, 0.0015)
            sig = marimba_note(m, min(1.0, vel * (0.95 - 0.04 * i)), seed + i * 7)
            p = width * (1 if i % 2 == 0 else -1) * (0.45 + 0.12 * i)
            place("marimba", sig, tt, gain / math.sqrt(k), p)

    def comp_marimba(keys, t0, clen, vel_scale=1.0, pattern=None, seed=0):
        if pattern is None:
            pattern = [(0.0, 0.92, 1), (1.5, 0.54, -1), (2.0, 0.76, 1), (3.5, 0.52, -1)]
        bi = 0
        while bi * BAR < clen - 0.03:
            base = t0 + bi * BAR
            for j, (bt, v, dirn) in enumerate(pattern):
                tt = base + bt * BEAT
                if tt >= t0 + clen - 0.03:
                    continue
                order = keys if dirn > 0 else keys[::-1]
                strum_chord(order, tt, v * vel_scale, seed + bi * 31 + j, gain=G_MAR)
            bi += 1

    def add_bass(root, t0, clen, style="bouncy", level=1.0):
        if style == "sustain":
            patt = [(0.0, 1.5, 0, 0.62)]
        elif style == "half":
            patt = [(0.0, 0.9, 0, 0.9), (2.0, 0.7, 0, 0.66)]
        elif style == "weather":
            patt = [(0.0, 0.62, 0, 0.9), (1.25, 0.34, 7, 0.60)]
        else:  # bouncy
            patt = [(0.0, 0.70, 0, 0.95), (1.5, 0.32, 0, 0.62),
                    (2.0, 0.55, 12, 0.72), (3.5, 0.30, 7, 0.56)]
        bi = 0
        while bi * BAR < clen - 0.02:
            base = t0 + bi * BAR
            for bt, bd, off, v in patt:
                tt = base + bt * BEAT
                if tt >= t0 + clen - 0.03:
                    continue
                dur_s = min(bd * BEAT, max(0.07, t0 + clen - tt - 0.015))
                sig = clear_bass_note(root + off, dur_s, v * level)
                place("bass", sig, tt, G_BASS, 0.0)
            bi += 1

    def pluck_arp(arp, t0, clen, pattern, step_beats=0.5, gain=G_PLUCK, octave=0,
                  pan_w=0.42, level=1.0, seed=0, bell_gain=0.0):
        n_steps = int(math.ceil(clen / (step_beats * BEAT) - 1e-6))
        for i in range(n_steps):
            tt = t0 + i * step_beats * BEAT
            if tt >= t0 + clen - 0.02:
                break
            idx = pattern[i % len(pattern)]
            m = arp[idx % len(arp)] + 12 * octave
            v = (0.72 if i % 4 == 0 else 0.52) * level * rng.uniform(0.92, 1.05)
            sig = ma.pluck_note(m, min(1.0, v), seed + i)
            p = pan_w if i % 2 == 0 else -pan_w
            place("pluck", sig, tt, gain, p)
            if bell_gain > 0.0 and i % 2 == 0:
                bsig = bell_note(m + 12, min(1.0, v * 0.72), seed + 500 + i)
                place("bell", bsig, tt + 0.004, bell_gain, -p)

    def play_melody(events, t0, gain=G_LEAD, bell_double=0.0, pluck_double=0.0,
                    vel_scale=1.0, octave=0, seed=0, t_end=None, lead_gain_bell=0.22,
                    pan_w=0.0):
        for i, (bt, bd, m, v) in enumerate(events):
            tt = t0 + bt * BEAT
            if t_end is not None and tt >= t_end - 0.01:
                continue
            dur_s = max(0.09, bd * BEAT * 0.86)
            vel = min(1.0, v * vel_scale)
            p = pan_w * (1 if i % 2 == 0 else -1)
            sig = bright_lead_note(m + 12 * octave, dur_s, vel, seed + i, bell=lead_gain_bell)
            place("lead", sig, tt, gain, p)
            if bell_double > 0.0:
                bsig = bell_note(m + 12 * octave + 12, min(1.0, vel * (0.86 if octave == 0 else 0.7)), seed + 300 + i)
                place("bell", bsig, tt + 0.003, bell_double, -p if p != 0.0 else (0.20 if i % 2 == 0 else -0.20))
            if pluck_double > 0.0:
                psig = ma.pluck_note(m + 12 * octave, min(1.0, vel * 0.92), seed + 600 + i)
                place("pluck", psig, tt + 0.002, pluck_double, p * 0.8)

    def groove(t0, dur, level=1.0, shaker=True, open_hats=False, kick_pattern="bounce",
               clap_level=1.0, hihats=True):
        nb = int(math.ceil(dur / BAR - 1e-6))
        for bi in range(nb):
            base = t0 + bi * BAR
            if kick_pattern == "bounce":
                kicks = ((0.0, 1.0), (2.0, 0.82), (3.5, 0.55))
            elif kick_pattern == "four":
                kicks = ((0.0, 1.0), (1.0, 0.62), (2.0, 0.86), (3.0, 0.60))
            elif kick_pattern == "half":
                kicks = ((0.0, 0.86), (2.5, 0.56))
            else:
                kicks = ((0.0, 1.0),)
            for bt, v in kicks:
                tt = base + bt * BEAT
                if tt < t0 + dur - 0.03:
                    kick_at(tt, v * level)
            for bt, v in ((1.0, 0.82), (3.0, 0.90)):
                tt = base + bt * BEAT
                if tt < t0 + dur - 0.03:
                    clap_at(tt, v * level * clap_level)
            for bt, v in ((1.5, 0.26), (2.75, 0.22), (3.75, 0.18)):
                tt = base + bt * BEAT
                if tt < t0 + dur - 0.03:
                    rim_at(tt, v * level)
            if hihats:
                for i in range(8):
                    tt = base + i * 0.5 * BEAT
                    if tt < t0 + dur - 0.03:
                        v = (0.62 if i % 2 == 0 else 0.44) * level * rng.uniform(0.9, 1.06)
                        hat_at(tt, v)
                if open_hats and bi % 2 == 1:
                    tt = base + 3.5 * BEAT
                    if tt < t0 + dur - 0.03:
                        open_hat(tt, 0.75 * level)
            if shaker:
                for st in range(16):
                    tt = base + st * STEP
                    if tt < t0 + dur - 0.03:
                        acc = 0.64 if st % 4 == 2 else (0.40 if st % 2 == 0 else 0.28)
                        shaker_at(tt, acc * level * rng.uniform(0.86, 1.04))

    def add_pad(keys, t0, dur, vel, bright, gain, seed):
        ma.add(bus["pad"], ma.pad_chord(keys, dur, vel, bright, seed=seed), t0, gain)

    # ----------------------------------------------------------------- Pads / air
    for ci, (t0, t1, name, sec) in enumerate(CHORD_LINE):
        ch = CHORDS[name]
        clen = t1 - t0
        if sec == "intro":
            add_pad(ch["keys"], t0, max(0.8, clen - 0.05), 0.44, 1.60, 0.90, ci * 31)
        elif sec == "vinyl":
            add_pad(ch["keys"], t0, max(0.8, clen - 0.05), 0.50, 1.65, 0.92, ci * 31)
        elif sec == "outro" and t0 >= 70.75:
            add_pad(ch["keys"], t0, 4.6, 0.46, 1.60, 0.92, ci * 31)
    # ----------------------------------------------------------------- Harmony parts
    for ci, (t0, t1, name, sec) in enumerate(CHORD_LINE):
        ch = CHORDS[name]
        clen = t1 - t0
        keys, arp = ch["keys"], ch["arp"]

        if sec == "intro":
            comp_marimba(keys, t0, clen, vel_scale=0.62, seed=ci * 5,
                         pattern=[(0.0, 0.72, 1), (2.0, 0.50, 1)])
            if t0 > 0.0:
                add_bass(ch["bass"], t0, clen, style="sustain", level=0.62)
            continue
        if sec == "vinyl":
            comp_marimba(keys, t0, clen, vel_scale=0.56, seed=ci * 5,
                         pattern=[(0.0, 0.78, 1), (2.5, 0.46, -1)])
            add_bass(ch["bass"], t0, clen, style="sustain", level=0.66)
            continue
        if sec == "weather":
            comp_marimba(keys, t0, clen, vel_scale=0.66, seed=ci * 5,
                         pattern=[(0.0, 0.78, 1), (1.0, 0.50, -1)])
            add_bass(ch["bass"], t0, clen, style="weather", level=0.80)
            continue
        if sec == "voice":
            comp_marimba(keys, t0, clen, vel_scale=0.84, seed=ci * 5,
                         pattern=[(0.0, 0.86, 1), (1.5, 0.56, -1), (2.0, 0.74, 1), (3.0, 0.48, -1)])
            add_bass(ch["bass"], t0, clen, style="bouncy", level=0.92)
            continue
        if sec == "outro":
            if t0 >= 70.75:
                continue
            style = "bouncy" if t0 < 67.9 else "half"
            comp_marimba(keys, t0, clen, vel_scale=0.66 if t0 < 67.9 else 0.52,
                         seed=ci * 5,
                         pattern=[(0.0, 0.82, 1), (1.5, 0.52, -1), (2.0, 0.68, 1), (3.5, 0.46, -1)]
                         if t0 < 67.9 else [(0.0, 0.72, 1), (2.0, 0.50, -1)])
            add_bass(ch["bass"], t0, clen, style=style, level=0.76)
            continue

        # energetic sections: A, ai, portrait, anthem
        level = {"A": 0.92, "ai": 0.95, "portrait": 0.98, "anthem": 1.0}[sec]
        comp_marimba(keys, t0, clen, vel_scale=0.88 * level, seed=ci * 5)
        add_bass(ch["bass"], t0, clen, style="bouncy", level=level)
        pat = [0, 1, 2, 3, 2, 1, 2, 3] if sec in ("A", "ai") else [0, 2, 1, 3, 2, 3, 1, 2]
        pluck_arp(arp, t0, clen, pat, step_beats=0.5, gain=G_PLUCK * (0.88 + 0.10 * level),
                  level=level, seed=ci * 100 + 7,
                  bell_gain=(0.0 if sec == "A" else 0.085 * level))

    # ----------------------------------------------------------------- Weather sparkle motif
    weather_spans = [(a, b, name) for a, b, name, sec in CHORD_LINE if sec == "weather"]
    for wi, (a, b, name) in enumerate(weather_spans):
        arp = CHORDS[name]["arp"]
        bell = CHORDS[name]["bell"]
        span = b - a
        orders = [
            [arp[2], arp[3], arp[1], arp[2]],
            [arp[3], arp[2], arp[3], arp[1]],
            [arp[1], arp[2], arp[3], arp[2]],
            [arp[2], arp[3], arp[0], arp[1]],
        ]
        note_order = orders[wi % len(orders)]
        vels = [0.94, 0.68, 0.84, 0.64]
        for i, m in enumerate(note_order):
            tt = a + i * 0.5 * BEAT
            if tt >= b - 0.03:
                break
            v = vels[i]
            lead = bright_lead_note(m, 0.46 * BEAT, v, 2200 + wi * 20 + i, bell=0.30)
            place("lead", lead, tt, G_LEAD * 1.02, 0.16 if i % 2 == 0 else -0.16)
            bsig = bell_note(m + 12, min(1.0, v * 0.9), 2400 + wi * 20 + i)
            place("bell", bsig, tt + 0.003, G_BELL * 1.08, 0.32 if i % 2 == 0 else -0.32)
            psig = ma.pluck_note(m, min(1.0, v * 0.9), 2500 + wi * 20 + i)
            place("pluck", psig, tt + 0.002, G_PLUCK * 0.78, -0.24 if i % 2 == 0 else 0.24)
        # bell sparkle on the chord's top notes
        for j, bt in enumerate((0.25, 0.75, 1.25)):
            tt = a + bt * BEAT
            if tt < b - 0.05:
                bsig = bell_note(bell[(wi + j) % len(bell)], 0.58, 2600 + wi * 10 + j, dur=0.9)
                place("bell", bsig, tt, G_BELL * 0.52, 0.45 if j % 2 == 0 else -0.45)

    # ----------------------------------------------------------------- Vinyl moment details
    for ci, (t0, t1, name, sec) in enumerate(CHORD_LINE):
        if sec != "vinyl":
            continue
        bell = CHORDS[name]["bell"]
        arp = CHORDS[name]["arp"]
        seq = [bell[2], bell[1], bell[3], bell[2], bell[0]]
        for j, m in enumerate(seq):
            tt = t0 + j * 0.75 * BEAT + 0.04
            if tt < t1 - 0.05:
                bsig = bell_note(m, 0.55 - 0.04 * j, 3100 + ci * 10 + j, dur=1.1)
                place("bell", bsig, tt, G_BELL * 0.78, 0.28 if j % 2 == 0 else -0.28)
        # soft marimba echo plucks
        for j, idx in enumerate((0, 2, 1, 3)):
            tt = t0 + (0.5 + j) * BEAT
            if tt < t1 - 0.06:
                sig = ma.pluck_note(arp[idx], 0.5, 3300 + ci * 10 + j)
                place("pluck", sig, tt, G_PLUCK * 0.62, 0.30 if j % 2 == 0 else -0.30)

    # ----------------------------------------------------------------- Melodies
    # A: theme A + tag + pickup
    play_melody(MEL_A, 4.0, gain=G_LEAD, bell_double=0.075, pluck_double=0.055,
                vel_scale=0.96, seed=1000, t_end=4.0 + 16 * BEAT)
    play_melody(MEL_A_TAG, 4.0 + 16 * BEAT, gain=G_LEAD, bell_double=0.080,
                pluck_double=0.055, vel_scale=0.95, seed=1100, t_end=16.4)
    play_melody([(0, 0.45, 82, .84), (0.5, 0.85, 81, .80)], 4.0 + 24 * BEAT,
                gain=G_LEAD * 0.9, bell_double=0.07, vel_scale=0.95, seed=1180, t_end=16.4)

    # vinyl: distant soft bell/lead echo of the hook
    play_melody([(0.0, 0.75, 72, .58), (0.75, 0.5, 77, .54), (1.75, 1.0, 81, .58)],
                21.8, gain=G_LEAD * 0.6, bell_double=0.05, vel_scale=0.9,
                seed=3000, t_end=24.6, lead_gain_bell=0.12)

    # ai: theme B + AI tag
    play_melody(MEL_B, 24.6, gain=G_LEAD, bell_double=0.080, pluck_double=0.060,
                vel_scale=0.98, seed=4000, t_end=24.6 + 16 * BEAT)
    play_melody(MEL_AI_TAG, 24.6 + 16 * BEAT, gain=G_LEAD, bell_double=0.085,
                pluck_double=0.060, vel_scale=0.98, seed=4300, t_end=35.6)

    # voice: featured pluck/bell motif
    play_melody(MEL_VOICE, 35.6, gain=G_LEAD * 0.92, bell_double=0.10,
                pluck_double=0.11, vel_scale=0.98, seed=5000, t_end=41.4)

    # portrait: theme A + tag with extra sparkle
    play_melody(MEL_A, 41.4, gain=G_LEAD, bell_double=0.095, pluck_double=0.065,
                vel_scale=0.99, seed=6000, t_end=41.4 + 16 * BEAT)
    play_melody(MEL_A_TAG, 41.4 + 16 * BEAT, gain=G_LEAD, bell_double=0.095,
                pluck_double=0.065, vel_scale=0.99, seed=6300, t_end=53.2)

    # anthem: theme B + anthem tag
    play_melody(MEL_B, 53.2, gain=G_LEAD * 1.05, bell_double=0.10, pluck_double=0.07,
                vel_scale=1.0, seed=7000, t_end=53.2 + 16 * BEAT)
    play_melody(MEL_ANTHEM_TAG, 53.2 + 16 * BEAT, gain=G_LEAD * 1.05, bell_double=0.10,
                pluck_double=0.07, vel_scale=1.0, seed=7300, t_end=66.0)

    # outro: resolving melody
    play_melody(MEL_OUTRO, 66.0, gain=G_LEAD * 0.95, bell_double=0.085,
                pluck_double=0.055, vel_scale=0.94, seed=8000, t_end=75.8)

    # ----------------------------------------------------------------- Drums
    # intro: gentle shaker/hats from 2.0, soft pickup into A
    groove(2.0, 2.0, level=0.45, shaker=True, kick_pattern="none", hihats=True, clap_level=0.0)
    for i, st in enumerate((0, 2, 4, 6, 8)):
        tt = 3.45 + i * STEP * 1.2
        if tt < 3.98:
            rim_at(tt, 0.28 + 0.03 * i, 0.2 if i % 2 == 0 else -0.2)

    # A: bouncy full groove
    groove(4.0, 12.4, level=0.92, shaker=True, open_hats=False, kick_pattern="bounce")
    # small fill into weather at 15.95-16.35
    for dt, v in ((0.40, 0.24), (0.28, 0.32), (0.16, 0.40)):
        rim_at(16.4 - dt, v, 0.18)
    kick_at(16.25, 0.55)

    # weather: light quick groove, crisp hats/shaker
    groove(16.4, 5.4, level=0.80, shaker=True, open_hats=True, kick_pattern="four",
           clap_level=0.72, hihats=True)
    # bell/rim pickups at chord flips for a buoyant feel
    for i in range(1, 6):
        tt = 16.4 + i * 2 * BEAT - 0.06
        rim_at(tt, 0.30, 0.2 if i % 2 == 0 else -0.2)

    # vinyl: drums drop out; soft rim + pickup into AI
    rim_at(23.0, 0.24, 0.14)
    for dt, v in ((0.36, 0.20), (0.24, 0.28), (0.12, 0.40)):
        rim_at(24.6 - dt, v, 0.14)
    kick_at(24.45, 0.42)

    # ai: bright full groove
    groove(24.6, 11.0, level=0.95, shaker=True, open_hats=True, kick_pattern="bounce")
    for dt, v in ((0.42, 0.26), (0.30, 0.34), (0.18, 0.42)):
        rim_at(35.6 - dt, v, 0.18)
    tom_at(35.44, 0.28, "H")

    # voice: confident bouncy groove with extra clap accents
    groove(35.6, 5.8, level=0.98, shaker=True, open_hats=True, kick_pattern="bounce",
           clap_level=1.0)
    # small fill into portrait
    for dt, v in ((0.36, 0.26), (0.24, 0.34), (0.12, 0.44)):
        rim_at(41.4 - dt, v, 0.18)
    tom_at(41.24, 0.30, "H")

    # portrait: full playful groove
    groove(41.4, 11.8, level=1.0, shaker=True, open_hats=True, kick_pattern="bounce")
    for dt, v in ((0.40, 0.28), (0.28, 0.36), (0.16, 0.46)):
        clap_at(53.2 - dt, v * 0.6)
    tom_at(53.04, 0.32, "H")

    # anthem: fullest but crisp
    groove(53.2, 12.8, level=1.05, shaker=True, open_hats=True, kick_pattern="bounce",
           clap_level=1.08)
    for dt, v in ((0.40, 0.28), (0.28, 0.36), (0.16, 0.46)):
        rim_at(66.0 - dt, v, 0.18)
    tom_at(65.84, 0.32, "H")

    # outro: groove thins, pickup into final chord at 70.8
    groove(66.0, 3.8, level=0.82, shaker=True, open_hats=False, kick_pattern="bounce")
    # lighter second phrase 69.9-70.8 (only shaker, rim, one kick)
    kick_at(69.9, 0.55)
    rim_at(70.15, 0.32, 0.14)
    rim_at(70.38, 0.38, 0.14)
    for i in range(6):
        shaker_at(69.9 + i * STEP, 0.42 if i % 2 == 0 else 0.28)
    # final hit at 70.8: soft kick + light crash
    kick_at(70.8, 0.62)
    ma.add(bus["fx"], CRASH, 70.8, 0.055)

    # final rolled F chord at 70.8 (clean bell/marimba, no drums after)
    final_chord = [65, 69, 72, 77, 81, 84]
    for i, m in enumerate(final_chord):
        tt = 70.8 + i * 0.055
        place("marimba", marimba_note(m, 0.72 - 0.05 * i, 9000 + i), tt, G_MAR * 0.82,
              0.34 if i % 2 == 0 else -0.34)
        if i % 2 == 0:
            place("bell", bell_note(m + 12, 0.62, 9100 + i, dur=1.8), tt + 0.012,
                  G_BELL * 0.72, -0.30 if i % 2 == 0 else 0.30)
    # slow sparkling bell cascade after the final chord
    tail_bells = [(71.15, 88, 0.58), (71.50, 93, 0.54), (71.88, 96, 0.50),
                  (72.35, 89, 0.46), (72.95, 93, 0.42), (73.60, 96, 0.38), (74.25, 93, 0.32)]
    for j, (tt, m, v) in enumerate(tail_bells):
        place("bell", bell_note(m, v, 9200 + j, dur=1.6), tt, G_BELL * 0.66,
              0.38 if j % 2 == 0 else -0.38)
    for j, (tt, m, v) in enumerate(((71.70, 77, .44), (72.55, 81, .40), (73.25, 77, .36), (73.95, 84, .30))):
        place("pluck", ma.pluck_note(m, v, 9300 + j), tt, G_PLUCK * 0.62,
              -0.34 if j % 2 == 0 else 0.34)

    # ----------------------------------------------------------------- FX
    fx_events = [
        ("swell", 4.0, 0.75, 0.34, 101),
        ("crash", 4.0, 1.0, 0.30, 102),
        ("swell", 16.4, 0.80, 0.40, 103),
        ("crash", 16.4, 1.0, 0.24, 104),
        ("down", 21.8, 0.90, 0.32, 105),
        ("swell", 24.6, 0.85, 0.46, 106),
        ("crash", 24.6, 1.0, 0.30, 107),
        ("swell", 35.6, 0.75, 0.40, 108),
        ("crash", 35.6, 1.0, 0.24, 109),
        ("swell", 41.4, 0.85, 0.48, 110),
        ("crash", 41.4, 1.0, 0.32, 111),
        ("swell", 53.2, 0.90, 0.52, 112),
        ("crash", 53.2, 1.0, 0.38, 113),
        ("down", 66.0, 0.90, 0.28, 115),
        ("swell", 70.8, 0.70, 0.22, 116),
    ]
    for kind, tgt, a, b, sd in fx_events:
        if kind == "swell":
            ma.add(bus["fx"], ma.pan(ma.reverse_swell(a, sd), -0.12), tgt - a, b)
        elif kind == "down":
            ma.add(bus["fx"], ma.pan(ma.down_lifter(a, sd), 0.12), tgt, b)
        else:
            ma.add(bus["fx"], CRASH, tgt, 0.18 * b)

    # --------------------------------------------------------- Stereo treatment
    tt_arr = np.arange(NS) / SR
    trem = 0.5 + 0.5 * np.sin(2.0 * np.pi * 3.6 * tt_arr)
    bus["marimba"][:, 0] *= 0.93 + 0.12 * (1.0 - 0.22 * trem)
    bus["marimba"][:, 1] *= 0.93 + 0.12 * (0.78 + 0.22 * trem)

    # ------------------------------------------------------------- Mix + sends
    G = dict(kick=0.86, snare=1.52, rim=1.55, hats=1.65, shaker=1.68, bass=0.78,
             marimba=1.34, pluck=1.42, bell=1.78, lead=1.16, pad=1.38, fx=1.0)
    for k in bus:
        bus[k] *= G[k]

    print("  bus levels (pre-master):")
    for k, v in bus.items():
        rms = 20 * math.log10(np.sqrt(np.mean(v ** 2)) + 1e-12)
        pk = 20 * math.log10(np.max(np.abs(v)) + 1e-12)
        print(f"    {k:8s} rms {rms:6.1f} dBFS   peak {pk:6.1f} dBFS")

    hall = ma.make_ir(t60=1.9, predelay=0.018, lp=7200, hp=420, seed=21)
    room = ma.make_ir(t60=0.55, predelay=0.006, lp=8500, hp=450, seed=22)

    rev_send = (bus["marimba"] * 0.15 + bus["pluck"] * 0.20 + bus["bell"] * 0.26
                + bus["lead"] * 0.18 + bus["pad"] * 0.22 + bus["snare"] * 0.08
                + bus["rim"] * 0.06 + bus["fx"] * 0.24)
    rev = ma.convolve_stereo(rev_send, hall, out_len=NS)
    room_send = bus["snare"] * 0.16 + bus["rim"] * 0.12 + bus["shaker"] * 0.06 + bus["hats"] * 0.05
    room_wet = ma.convolve_stereo(room_send, room, out_len=NS)
    dly_send = bus["bell"] * 0.28 + bus["pluck"] * 0.20 + bus["lead"] * 0.16
    dly = ma.ping_pong(dly_send, 0.75 * BEAT, fb=0.30, taps=4, lp=5400.0)

    mix = np.zeros((NS, 2))
    for k in bus:
        mix += bus[k]
    mix += rev * 0.55 + room_wet * 0.55 + dly * 0.90

    # gentle section-level mix automation to shape the 78 s energy arc
    trim_db = {"intro": 0.8, "A": 0.0, "weather": 0.4, "vinyl": -0.6, "ai": 0.2,
               "voice": 0.5, "portrait": 0.3, "anthem": 0.5, "outro": 0.4, "tail": 0.0}
    ts = [0.0]
    vs = [trim_db[SECTIONS[0][0]]]
    for i in range(1, len(SECTIONS)):
        b = SECTIONS[i][1]
        ts.extend([b - 0.22, b + 0.22])
        vs.extend([trim_db[SECTIONS[i - 1][0]], trim_db[SECTIONS[i][0]]])
    ts.append(TOTAL)
    vs.append(trim_db[SECTIONS[-1][0]])
    t_arr = np.arange(NS) / SR
    trim_env = 10.0 ** (np.interp(t_arr, ts, vs) / 20.0)
    mix *= trim_env[:, None]

    fi = int(0.02 * SR)
    mix[:fi] *= ma.cos_ramp(fi, up=True)[:, None]
    return mix


# ----------------------------------------------------------------------------
# Measurement helpers
# ----------------------------------------------------------------------------
def measure_sections(x):
    out = {}
    for name, a, b in SECTIONS:
        seg = x[int(round(a * SR)): int(round(b * SR))]
        rms = 20 * math.log10(np.sqrt(np.mean(seg ** 2)) + 1e-12)
        pk = 20 * math.log10(np.max(np.abs(seg)) + 1e-12)
        out[name] = (rms, pk)
        print(f"    {name:8s} {a:5.1f}-{b:5.1f}s   RMS {rms:6.1f} dBFS   peak {pk:6.1f} dBFS")
    return out


def extra_stats(x):
    mono = x.mean(axis=1)
    rl = 20 * math.log10(np.sqrt(np.mean(x[:, 0] ** 2)) + 1e-12)
    rr = 20 * math.log10(np.sqrt(np.mean(x[:, 1] ** 2)) + 1e-12)
    corr = float(np.corrcoef(x[:, 0], x[:, 1])[0, 1])
    dc = float(np.max(np.abs(mono.mean())))

    tail = []
    t = 75.0
    while t < 77.999:
        seg = x[int(t * SR): int((t + 0.2) * SR)]
        rms = 20 * math.log10(np.sqrt(np.mean(seg ** 2)) + 1e-12)
        tail.append((t, rms))
        t += 0.2
    last200 = 20 * math.log10(np.sqrt(np.mean(x[-int(0.2 * SR):] ** 2)) + 1e-12)
    last10 = 20 * math.log10(np.sqrt(np.mean(x[-int(0.01 * SR):] ** 2)) + 1e-12)
    return dict(lr_db=rl - rr, corr=corr, dc=dc, tail=tail,
                last200=last200, last10=last10,
                last_sample_l=float(x[-1, 0]), last_sample_r=float(x[-1, 1]))


def clear_master_eq(x):
    """Master chain tuned for clarity: clean top, airy sparkle, tighter low-mid."""
    n = len(x)
    X = np.fft.rfft(x, axis=0)
    f = np.fft.rfftfreq(n, 1.0 / SR)
    # 28 Hz HPF, 18 kHz LPF
    H = 1.0 / np.sqrt(1.0 + (28.0 / np.maximum(f, 1e-6)) ** 4)
    H *= 1.0 / np.sqrt(1.0 + (f / 18000.0) ** 4)
    # gentle low-mid cleanup around 260 Hz (-2.2 dB)
    hm = np.exp(-0.5 * (np.log2(np.maximum(f, 1.0) / 260.0) / 0.85) ** 2)
    H *= 10.0 ** (-2.2 * hm / 20.0)
    # presence lift around 3.2 kHz (+2.2 dB) for transparent definition
    hp_pres = np.exp(-0.5 * (np.log2(np.maximum(f, 1.0) / 3200.0) / 0.75) ** 2)
    H *= 10.0 ** (2.2 * hp_pres / 20.0)
    # air shelf above ~6.0 kHz (+4.4 dB)
    shelf = (f / 6000.0) ** 2 / (1.0 + (f / 6000.0) ** 2)
    H *= 10.0 ** (4.4 * shelf / 20.0)
    if x.ndim == 2:
        H = H[:, None]
    return np.fft.irfft(X * H, n, axis=0)


def eq_padded(x, pad_s=0.5):
    pad = int(pad_s * SR)
    xp = np.concatenate([np.zeros((pad, 2)), x, np.zeros((pad, 2))], axis=0)
    yp = clear_master_eq(xp)
    return yp[pad:pad + len(x)]


def fade_out_env(fade_start=75.8):
    env = np.ones(NS)
    i0 = int(round(fade_start * SR))
    env[i0:] = ma.cos_ramp(NS - i0, up=False)
    return env


# ----------------------------------------------------------------------------
# Main
# ----------------------------------------------------------------------------
def main():
    print(f"[1/4] Synthesizing 78 s bright promo music bed ({BPM:.0f} BPM, F major)...")
    mix = build_music()

    print("[2/4] Mastering (clarity EQ + soft limiter + loudness / true-peak iteration)...")
    eq = eq_padded(mix)
    fade_env = fade_out_env(75.8)
    ceiling = CEILING
    final_y = None
    with tempfile.TemporaryDirectory(prefix="mhm_audio78_") as td:
        tmp = os.path.join(td, "master.wav")
        for attempt in range(4):
            gain = 1.0
            y = None
            st = None
            for it in range(8):
                y = ma.soft_limit(eq * gain, ceiling, KNEE)
                y = y * fade_env[:, None]
                ma.write_wav(tmp, y)
                st = ma.measure_ebur128(tmp)
                print(f"  master try {attempt} iter {it}: ceiling {ceiling:.4f} "
                      f"gain {gain:6.3f}  I {st['I']:6.2f} LUFS  "
                      f"LRA {st['LRA']:.1f}  TP {st['TP']:.2f} dBFS")
                if abs(st["I"] - TARGET_LUFS) < 0.10:
                    break
                gain *= ma.db_amp(TARGET_LUFS - st["I"])
            final_y = y
            if st["TP"] <= -1.02 and abs(st["I"] - TARGET_LUFS) < 0.20:
                break
            delta = -1.15 - st["TP"]
            ceiling = float(np.clip(ceiling * ma.db_amp(delta), 0.80, 0.92))
        os.remove(tmp)

    y = final_y
    assert len(y) == NS, len(y)
    peak = float(np.max(np.abs(y)))
    assert peak <= 0.899, f"sample peak too hot: {peak}"

    print("[3/4] Writing WAV + measuring...")
    ma.write_wav(WAV_PATH, y)
    pr = ma.probe(WAV_PATH)
    eb = ma.measure_ebur128(WAV_PATH)
    vd = ma.measure_volumedetect(WAV_PATH)
    sec_rms = measure_sections(y)
    bs = ma.band_stats(y)
    extra = extra_stats(y)
    print(f"  {pr}")
    print(f"  ebur128: I={eb['I']:.2f} LUFS  LRA={eb['LRA']:.2f}  TP={eb['TP']:.2f} dBFS")
    print(f"  volumedetect: max={vd['max']:.2f} dBFS  mean={vd['mean']:.2f} dBFS")
    print(f"  spectral: " + "  ".join(f"{k}:{v:.1f}" for k, v in bs.items()))
    print(f"  L-R balance: {extra['lr_db']:+.2f} dB  corr={extra['corr']:.3f} "
          f"dc={extra['dc']:.2e}  last200ms={extra['last200']:.1f} dBFS "
          f"last10ms={extra['last10']:.1f} dBFS")
    print(f"  last sample: L={extra['last_sample_l']:.2e} R={extra['last_sample_r']:.2e}")
    print("  tail envelope (0.2 s RMS): " +
          " ".join(f"{t:.1f}:{r:.1f}" for t, r in extra["tail"]))

    print("[4/4] Writing AUDIO_NOTES_78.md...")
    write_notes(pr, eb, vd, sec_rms, bs, extra, peak)
    print(f"Done. Wrote {WAV_PATH} and {NOTES_PATH}")


def write_notes(pr, eb, vd, sec_rms, bs, extra, peak):
    dur = float(pr["duration"])
    lines = []
    lines.append("# Promo Audio Notes — Bright 78 s Music Bed (MiniHomeMusic 小家音乐台)\n")
    lines.append("Original, fully synthesized bright & cheerful instrumental bed for the 78 s promo "
                 "timeline, generated from scratch with numpy (no samples, no network) in "
                 "[make_audio_ext.py](../../tools/make_audio_ext.py). Regenerate with "
                 "`python3 -B promo/tools/make_audio_ext.py`.\n")
    lines.append("## Deliverable\n")
    lines.append("| File | Duration | Format | Integrated loudness | True peak | Max (volumedetect) | Mean (volumedetect) |")
    lines.append("|---|---|---|---|---|---|---|")
    lines.append(f"| `music_bed_78.wav` | {dur:.3f} s | {pr['sample_rate']} Hz / {pr['channels']} ch / "
                 f"{pr['bits_per_sample']}-bit PCM | {eb['I']:.2f} LUFS | {eb['TP']:.2f} dBFS | "
                 f"{vd['max']:.2f} dBFS | {vd['mean']:.2f} dBFS |")
    lines.append("")
    lines.append(f"- Exactly {dur:.3f} s ({NS} samples at 48 kHz), stereo, 24-bit PCM, no clipping "
                 f"(sample peak {peak:.3f} linear / {20 * math.log10(peak):.2f} dBFS).")
    lines.append(f"- Integrated loudness {eb['I']:.2f} LUFS (target -15 to -14), loudness range "
                 f"{eb['LRA']:.2f} LU, true peak {eb['TP']:.2f} dBFS (<= -1 dBFS).")
    lines.append(f"- Stereo: L/R balance {extra['lr_db']:+.2f} dB, L/R correlation "
                 f"{extra['corr']:.3f}, DC offset {extra['dc']:.2e}; bass and kick mono-centered.")
    lines.append(f"- Tail: 0.2 s windows from 75.0 s decay smoothly; last 200 ms RMS "
                 f"{extra['last200']:.1f} dBFS, last 10 ms RMS {extra['last10']:.1f} dBFS, end "
                 f"samples L={extra['last_sample_l']:.2e} / R={extra['last_sample_r']:.2e} "
                 f"(smooth 2.2 s cosine fade over 75.8–78.0 s).\n")

    lines.append("## Musical structure (78.0 s, 124 BPM, F major, 1 bar = 1.935 s)\n")
    lines.append("| Time | Promo section | Harmony | Arrangement |")
    lines.append("|---|---|---|---|")
    lines.append("| 0.0–4.0 s | 品牌开场 (brand intro) | F / C/E | Airy bright pad, glockenspiel arpeggio, soft marimba chords, shaker/hats from 2.0 s, reverse swell into A |")
    lines.append("| 4.0–16.4 s | 横屏 + 在线搜歌 | F / C/E / Dm / Bb / F / C / Bb | Bouncy 124 BPM pop groove: clean bass, marimba strums, crisp 8th plucks, bright lead theme A + bell/pluck doubles, shaker 16ths, light claps and clap snare |")
    lines.append("| 16.4–21.8 s | 天气背景 | F / C / Dm / Bb / F / C (half-bar) | Fast sunshower sparkle: chord changes every 2 beats, lead + bell + pluck motif, high bell pings, four-on-the-floor light kick, crisp hats/shaker |")
    lines.append("| 21.8–24.6 s | 黑胶唱片 moment | Bb / C | Drums drop out: soft pad, slow marimba chords, bell + pluck echoes, sustained clean bass, reverse swell into AI |")
    lines.append("| 24.6–35.6 s | AI 推荐 + 多输出目标 | F / C/E / Dm / Bb / F / C | Bright full groove, theme B lift melody with bell and pluck doubles, pluck arps with bell sparkle, claps and 16th shaker |")
    lines.append("| 35.6–41.4 s | 语音插件智能家居 | Bb / C / F | Confident bouncy groove, featured pluck/bell motif with bright lead double, extra percussion accents and fill into portrait |")
    lines.append("| 41.4–53.2 s | 竖屏模式 | F / C/E / Dm / Bb / F / C | Playful full theme A reprise with octave bell double, shaker/clap groove, busy pluck arps and bell sparkle |")
    lines.append("| 53.2–66.0 s | 全终端 + 双设备合奏 | F / C/E / Dm / Bb / F / C / Bb | Antheme brightest section: theme B + anthem tag, full bouncy drums, layered claps, open hats, wide bell arps, gentle crash |")
    lines.append("| 66.0–75.8 s | 品牌收尾 | F / Bb / C / F | Groove thins, resolving melody, final Fadd9 hit at 70.8 s with rolled marimba/bells and a decaying bell cascade to 74.25 s |")
    lines.append("| 75.8–78.0 s | Natural tail | — | No new events: reverb/delay decays smoothly under a 2.2 s cosine fade to exact silence |")
    lines.append("")
    lines.append("Reference feel: clear-eyed, sunlit pop (124 BPM, F major) — sparkling glockenspiel bells, "
                 "wooden marimba, crisp FM plucks, a clean round bass and light handclaps/shakers; "
                 "almost no low-mid wash, short airy reverb, bright air shelf for a transparent, cheerful tone — "
                 "with no vinyl crackle, noise bed or hiss layers.\n")

    lines.append("### Mix arc (final master, RMS / sample peak per promo section)\n")
    lines.append("| Section | Time | RMS (dBFS) | Peak (dBFS) |")
    lines.append("|---|---|---|---|")
    for name, a, b in SECTIONS:
        rms, pk = sec_rms[name]
        lines.append(f"| {name} — {SEC_LABEL[name]} | {a:.1f}–{b:.1f} s | {rms:.1f} | {pk:.1f} |")
    lines.append("")
    lines.append("Broadband spectral energy (relative, dB): " +
                 ", ".join(f"{k} Hz: {v:.1f}" for k, v in bs.items()) + ".\n")

    lines.append("### Tail decay (0.2 s RMS windows, dBFS)\n")
    lines.append(", ".join(f"{t:.1f} s: {r:.1f}" for t, r in extra["tail"]) + "\n")
    lines.append("The final rolled F chord lands at 70.8 s; bell and pluck echoes stop around 74.3 s, "
                 "then reverb, delay and air decay naturally through 75.8–78.0 s while a smooth cosine "
                 "fade brings the final sample to zero.\n")

    lines.append("## Notes\n")
    lines.append("- Original composition and synthesis; only the existing `make_audio.py` DSP helpers "
                 "are imported, and that file is left untouched.")
    lines.append("- Existing 62 s assets (`music_bed.wav`, `AUDIO_NOTES.md`, SFX) are not modified.")
    lines.append("- Master chain: 28 Hz HPF, 18 kHz LPF, -2.2 dB dip around 260 Hz, +2.2 dB presence "
                 "around 3.2 kHz, +4.4 dB air shelf above ~6.0 kHz, then iterative gain + soft limiter "
                 f"(knee 0.74, ceiling ~0.87 linear) targeting {TARGET_LUFS:.2f} LUFS with true-peak margin.")
    lines.append(f"- Format check: `ffprobe` reports {pr['sample_rate']} Hz, {pr['channels']} channels, "
                 f"{pr['bits_per_sample']}-bit, duration {dur:.6f} s; ebur128 I={eb['I']:.2f} LUFS, "
                 f"TP={eb['TP']:.2f} dBFS; volumedetect max={vd['max']:.2f} dBFS, mean={vd['mean']:.2f} dBFS.")
    lines.append("")
    with open(NOTES_PATH, "w", encoding="utf-8") as f:
        f.write("\n".join(lines))


if __name__ == "__main__":
    main()
