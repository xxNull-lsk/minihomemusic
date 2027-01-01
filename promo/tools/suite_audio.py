"""Render the original MiniHomeMusic suite: python3 promo/tools/suite_audio.py"""

from pathlib import Path
import wave

import numpy as np

from score import SR, TAU, clock, envelope, hz


OUT = Path(__file__).resolve().parents[1] / 'build' / 'audio'
FILMS = {
    'seasons': 'intro player weather vinyl brand',
    'home': 'intro phone speaker voice brand',
    'journey': 'intro library search ai phone speaker voice player weather vinyl screens brand',
}

# Bass and open upper voicings. Each letter occupies four seconds.
CHORDS = {
    'F': (29, 53, 60, 67, 69),
    'A': (33, 53, 60, 64, 69),
    'B': (34, 53, 60, 62, 69),
    'G': (31, 53, 58, 62, 69),
    'C': (36, 55, 60, 64, 74),
    'D': (38, 53, 60, 65, 69),
}
# Harmony, dynamic, melody (beat, MIDI pitch). The opening call returns at the logo.
SCENES = {
    'intro': ('F', .77, [(0, 72), (1, 69), (1.5, 67), (3, 77)]),
    'library': ('BA', .86, [(0, 74), (2, 72), (4.5, 69), (7, 67), (8, 69), (10, 64)]),
    'search': ('GC', .94, [(0, 65), (1.5, 69), (3, 70), (5, 74), (6.5, 76), (8, 72), (10, 67)]),
    'ai': ('DB', .82, [(0, 69), (1, 76), (3.5, 77), (6, 81), (8.5, 77), (10, 74)]),
    'phone': ('AG', .83, [(0, 72), (1, 69), (1.5, 67), (3, 76), (6, 74), (7.5, 69), (9, 70)]),
    'speaker': ('BF', 1.04, [(0, 65), (2, 72), (3, 74), (4.5, 77), (6, 79), (8, 77), (9, 72)]),
    'voice': ('GC', .76, [(.5, 69), (1, 74), (3.5, 65), (4, 70), (7, 67), (8, 72), (10, 76)]),
    'player': ('DC', .96, [(0, 69), (1.5, 72), (3, 77), (4, 76), (6, 74), (8, 72), (9.5, 67), (11, 64)]),
    'weather': ('BD', 1.05, [(0, 65), (2, 69), (3, 72), (5, 74), (7, 77), (9, 76), (11, 77), (12, 81), (14, 84), (16, 81)]),
    'vinyl': ('AG', .71, [(0, 72), (1.66, 69), (4.33, 65), (5, 62)]),
    'screens': ('BC', 1.09, [(0, 70), (1, 72), (1.5, 74), (3, 77), (5, 81), (6, 79), (7.5, 76), (9, 74), (10, 72)]),
    'brand': ('F', 1, [(0, 72), (1, 69), (1.5, 67), (2.5, 77)]),
}


def render(film):
    scenes = FILMS[film].split()
    length = sum(4 * len(SCENES[s][0]) for s in scenes)
    mix = np.zeros((length * SR, 2))
    send = np.zeros_like(mix)
    rng = np.random.default_rng(413)

    def play(at, x, gain, pan=0, wet=0):
        start = round(at * SR)
        dest = mix[start:start + len(x)]
        stereo = x[:len(dest), None] * (gain * np.sqrt([1 - pan, 1 + pan]))
        dest += stereo
        if wet:
            send[start:start + len(dest)] += wet * stereo

    def tine(at, note, gain, duration, pan=0, worn=False):
        t = clock(duration)
        p = TAU * hz(note) * t
        if worn:
            p += .95 * np.sin(TAU * .68 * t) + .09 * np.sin(TAU * 5 * t)
        strike = (.32 if worn else 1.18) * np.exp(-10 * t)
        x = np.sin(p + strike * np.sin(2.002 * p)) + .21 * np.sin(2.006 * p)
        x *= envelope(t, .008, .12) * np.exp(-3.4 * t / duration)
        play(at, x, gain, pan, .8)

    def strings(at, notes, gain, duration):
        t = clock(duration)
        swell = envelope(t, .48, .85) * (.8 + .2 * np.sin(TAU * .31 * t))
        for i, note in enumerate(notes):
            for side in (-1, 1):
                p = TAU * hz(note) * t * (1 + side * .002) + rng.uniform(0, TAU)
                p += .24 * np.sin(TAU * .57 * t + i)
                x = np.sin(p) + .31 * np.sin(2 * p) + .16 * np.sin(3 * p)
                play(at, x * swell, gain, side * .82, .44)

    def bass(at, note, gain, duration):
        t = clock(duration)
        p = TAU * hz(note) * t
        x = np.sin(p) + .54 * np.sin(2 * p) + .23 * np.sin(3 * p)
        play(at, x * envelope(t, .045, .12) * np.exp(-.6 * t), gain)

    t = clock(.65)
    kick = np.sin(TAU * (51 * t + 3.9 * (1 - np.exp(-37 * t))))
    kick *= np.exp(-9 * t) * envelope(t, .002, .08)
    t = clock(.24)
    dust = rng.normal(size=len(t))
    hat = np.diff(dust, prepend=0) * np.exp(-47 * t) * envelope(t, .003, .03)
    rim = np.sin(TAU * 212 * t) + .7 * np.convolve(dust, np.ones(5) / 3, 'same')
    rim *= np.exp(-23 * t) * envelope(t, .002, .04)

    start = 0
    for scene in scenes:
        harmony, level, melody = SCENES[scene]
        fast, slow = scene == 'weather', scene == 'vinyl'
        beats = 9 if fast else 4 if slow else 6
        pulse = 4 / beats
        sparse = scene in ('intro', 'brand', 'vinyl')
        width = .18 if scene == 'phone' else .76
        if start and not slow:
            t = clock(.85)
            air = np.convolve(rng.normal(size=len(t)), np.ones(9) / 3, 'same')
            air *= (t / .85) ** 2 * envelope(t, .1, .05)
            play(start - .85, air, .041 * level, -.4, .6)
            play(start, air[::-1], .026 * level, .4, .6)
        if slow:
            # A quiet synthetic needle bed, with the last two seconds left to decay.
            t = clock(6)
            hiss = rng.normal(size=len(t))
            hiss[rng.choice(len(t), 120, replace=False)] *= 18
            play(start, hiss * envelope(t, .2, 1.6), .0026)
        for bar, chord in enumerate(harmony):
            at = start + bar * 4
            root, *notes = CHORDS[chord]
            if slow:
                bass(at, root, .18, 1.75)
                for i, note in enumerate(notes):
                    tine(at + i * .041, note, .105, 2.45, (i - 1.5) * .23, True)
                continue
            strings(at, notes, .044 * level, 3.85 if scene == 'brand' else 4.35)
            if sparse:
                play(at, kick, .45 * level, wet=.55)
                bass(at, root, .34 * level, 3.4)
                continue
            if scene in ('speaker', 'screens'):
                strings(at, [notes[0] + 12, notes[1] + 12], .026, 4.2)
            for b in range(0, beats, 3):
                bass(at + b * pulse, root, .29 * level, pulse * 2.25)
                bass(at + (b + 2.5) * pulse, root + 12, .16 * level, pulse * .48)
            kicks = range(beats) if fast else (0, 2.5, 3, 5)
            for b in kicks:
                play(at + b * pulse, kick, (.54 if b % 3 == 0 else .36) * level)
            for b in range(1, beats, 3):
                play(at + b * pulse, rim, .19 * level, .16, .55)
            for j in range(2 * beats):
                when = at + j * pulse / 2
                side = (-1) ** j * width
                play(when, hat, (.023 if j % 2 else .009) * level, side)
                if scene == 'voice' or (not fast and j % 6 not in (0, 2, 3, 5)):
                    continue
                note = notes[(0, 1, 2, 3, 1, 2)[j % 6]]
                tine(when, note + (12 if scene == 'ai' else 0), .116 * level, pulse, side)
        for i, (beat, note) in enumerate(melody):
            when = start + beat * pulse
            pan = (-1) ** i * width * (.72 if scene == 'voice' else .24)
            tine(when, note, .23 * level, 2.6 if sparse else 1.55, pan, slow)
            if scene in ('ai', 'speaker', 'screens', 'brand'):
                tine(when + .032, note - 12, .104, 1.9, -pan)
        start += 4 * len(harmony)

    for i, delay in enumerate((.029, .047, .083, .137, .223, .353, .537, .817, 1.13)):
        n = round(delay * SR)
        mix[n:] += send[:-n, ::(-1) ** i] * (.23 * .84 ** i)
    mix[-SR:] *= np.linspace(1, 0, SR)[:, None] ** 2
    return np.rint(32767 * .84 * np.tanh(mix * .94)).astype('<i2')


if __name__ == '__main__':
    OUT.mkdir(parents=True, exist_ok=True)
    for film in FILMS:
        audio = render(film)
        path = OUT / f'{film}.wav'
        with wave.open(str(path), 'wb') as output:
            output.setparams((2, 2, SR, 0, 'NONE', 'not compressed'))
            output.writeframes(audio.tobytes())
        print(path, len(audio) / SR, 's')
