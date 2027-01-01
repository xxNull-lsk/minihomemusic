"""Original score and Foley for 把约会搬回家. Run: python3 promo/tools/date_audio.py [--extended]"""

import argparse
from pathlib import Path
import wave

import numpy as np

from score import SR, TAU, clock, envelope, hz
from verify_promo import measure_loudness


OUT = Path(__file__).resolve().parents[1] / 'build/audio/date.wav'
SECONDS = 48
EXTENDED_SECONDS = 72
BEAT = 2 / 3  # Six beats per four-second shot.


def render(extended=False):
    rng = np.random.default_rng(29034)
    seconds = EXTENDED_SECONDS if extended else SECONDS
    mix = np.zeros((seconds * SR, 2))
    room = np.zeros_like(mix)

    def play(at, x, gain, pan=0, wet=.4):
        start = round(at * SR)
        dest = mix[start:start + len(x)]
        signal = x[:len(dest), None] * (gain * np.sqrt([1 - pan, 1 + pan]))
        dest += signal
        room[start:start + len(dest)] += wet * signal

    def air(t, width):
        return np.convolve(rng.normal(size=len(t)), np.ones(width) / np.sqrt(width), 'same')

    def key(at, note, gain, pan=0, length=1.9):
        t = clock(length)
        p = TAU * hz(note) * t
        tone = np.sin(p + .65 * np.exp(-13*t) * np.sin(2.003*p))
        tone += .24 * np.sin(2.002*p) + .09 * np.exp(-6*t) * np.sin(3.98*p)
        play(at, tone * envelope(t, .008, .16) * np.exp(-3.4*t/length), gain, pan, .8)

    def harmony(at, notes, length, gain, attack=.45, width=.6):
        root, *upper = notes
        t = clock(length)
        bow = envelope(t, attack, min(1.2, length/3))
        p = TAU * hz(root) * t
        play(at, (np.sin(p) + .35*np.sin(2*p)) * bow, gain*3, wet=.1)
        for i, note in enumerate(upper):
            for side in (-1, 1):
                p = TAU * hz(note) * (1 + side*.0015) * t + rng.uniform(0, TAU)
                tone = np.sin(p) + .23*np.sin(2*p) + .09*np.sin(3*p)
                play(at, tone * bow, gain, side*width, .5)
            key(at + .045*i, note, gain*1.6, (i-1.5)*width/2, 2.6)

    # Rain on glass: independent curtains of rain and close, pitched droplets.
    rain_end = 10 if extended else 8
    t = clock(rain_end)
    for side in (-.88, .88):
        rain = air(t, 11) + .72*air(t, 97)
        play(0, rain * envelope(t, .18, 2.3) * (1 + .14*np.sin(3*t+side)), .026, side, 0)
    t = clock(.092)
    for at in rng.uniform(.03, rain_end - .5, 305 if extended else 245):
        drop = np.sin(TAU * rng.uniform(450, 2200) * t * (1 + 4*t)) + .5*air(t, 4)
        play(at, drop * np.exp(-72*t) * envelope(t, .001, .01),
             rng.uniform(.012, .075) * min(1, (rain_end-at)/2), rng.uniform(-1, 1), 0)
    harmony(.25, (35, 54, 57, 62, 64), 4, .026)
    harmony(4, (33, 52, 55, 59, 62), 4.4, .028)
    for at, note in [(2, 83), (2.16, 86)]:
        key(at, note, .21, -.12, .72)
    for at, note in [(3.3, 74), (4.65, 71), (5.66, 69), (6.34, 64)]:
        key(at, note, .145, .12, 2.3)

    # Playlist arpeggios open into a wider, slower figure on the speaker.
    g = (31, 54, 59, 62, 69)
    d = (38, 54, 57, 61, 64)
    em = (40, 55, 59, 62, 66)
    a = (33, 55, 59, 61, 64)
    t = clock(.45)
    kick = np.sin(TAU*(54*t + 1.65*(1-np.exp(-43*t)))) * np.exp(-10*t) * envelope(t, .004, .05)
    t = clock(.24)
    brush = air(t, 5) * np.exp(-19*t) * envelope(t, .018, .04)
    chords = (g, (30, 52, 57, 62, 66), em, a)
    phrases = ((71, 74, 81, 78), (76, 74, 69, 73), (71, 76, 78, 74), (73, 76, 83, 81))
    # Start, duration, motif, stereo width, pad gain. Six beats per cut.
    bars = [(8 + 4*i, 4, i, w, .041) for i, w in enumerate((.32, .42, .18, .92))]
    if extended:
        harmony(7.7, d, 2.7, .024)
        key(8.35, 69, .1, -.18)
        key(9.12, 73, .1, .18)
        bars = [
            (10, 3, 0, .32, .032), (13, 3, 1, .5, .035),  # AI theme
            (16, 3.5, 2, .55, .04), (19.5, 3.5, 3, .65, .041),  # playlist
            (23, 3.5, 0, .78, .043), (26.5, 3.5, 1, .82, .043),  # live take
            (30, 3, 2, .12, .032), (33, 3, 3, .95, .045),  # speaker
        ]
    for bar, (at, span, motif, width, gain) in enumerate(bars):
        chord = chords[motif]
        beat_len = span/6 if extended else BEAT
        harmony(at, chord, span + .4, gain, width=width)
        for j, index in enumerate((1, 2, 4, 3, 2, 3, 1, 3, 4, 2, 3, 2)):
            if motif >= 2 and j not in (0, 3, 5, 6, 9):
                continue
            key(at + j*beat_len/2, chord[index], .095, (-1)**j*width, 1.05)
        for beat in (0, 3):
            play(at + beat*beat_len, kick, .14 if bar < 2 else .26)
            play(at + (beat+1)*beat_len, brush, .069, width/2)
            play(at + (beat+2.5)*beat_len, brush, .035, -width/2)
        for beat, note in zip((.5, 1.5, 3, 4.5), phrases[motif]):
            key(at + beat*beat_len, note, .178, .09)
            if extended and 23 <= at < 30:
                key(at + beat*beat_len + .12, note, .052, -.8, 1.4)
    switch = 33 if extended else 20
    t = clock(.5)
    play(switch-.5, air(t, 15) * envelope(t, .46, .04), .032, -.55)
    key(switch, 81, .14, .72, .68)

    # Leave space for the voice command. Two contacts close before the light blooms.
    light = 45 if extended else 29
    harmony(36 if extended else 24, (35, 54, 57, 62, 64), 5, .017, 1)
    if extended:
        harmony(40.5, a, 4.5, .015, 1.2, .32)
    t = clock(.055)
    for at, gain in [(light, .16), (light+.034, .09)]:
        click = air(t, 4) + np.sin(TAU*1040*t)
        play(at, click * envelope(t, .0005, .01) * np.exp(-145*t), gain, .27)
    harmony(light+.08, g, 3.45, .05, 1.3, .88)
    for i, note in enumerate((59, 62, 66, 69, 74)):
        key(light+.22 + i*.34, note, .115, -.5+i*.25)

    # Door chime, then a pair of quieter porcelain contacts, left and right.
    door = 48 if extended else 34
    harmony(door if extended else 32, d, 2.4 if extended else 4.4, .038)
    harmony(door+2, g, 4.65, .041)
    for at, note, length, gain, side in [(door, 78, 1.5, .19, -.32), (door+.56, 74, 2, .18, -.32),
                                         (door+2.65, 90, .32, .058, -.55), (door+3.32, 95, .28, .05, .55)]:
        t = clock(length)
        p = TAU * hz(note) * t
        bell = np.sin(p) + .32*np.sin(2.71*p)*np.exp(-7*t) + .12*np.sin(4.18*p)*np.exp(-14*t)
        play(at, bell * envelope(t, .003, .06) * np.exp(-4*t/length), gain, side, .86)
    for at, note in [(door-2, 76), (door-1.33, 74), (door-.67, 69),
                     (door+2, 71), (door+3, 74), (door+4, 81), (door+5, 78)]:
        key(at, note, .165, .16, 2.55)

    if extended:
        # Cover and lyrics, then a soft needle bed under a slowing reprise.
        for at, chord, phrase in [(54, em, phrases[2]), (57, a, phrases[3])]:
            harmony(at, chord, 3.4, .038)
            for i, note in enumerate(phrase):
                key(at + .75*i, note, .15, .12, 2.2)
                play(at + .75*i, brush, .032, -.4)
        t = clock(8)
        play(60, air(t, 6)*envelope(t, .4, 1.5), .006, wet=0)
        t = clock(.012)
        for at in rng.uniform(60, 67, 58):
            play(at, air(t, 3)*np.exp(-490*t), rng.uniform(.005, .026), rng.uniform(-.7, .7), 0)
        harmony(60, g, 4, .031, .75)
        harmony(63.6, a, 4.4, .024, .9)
        for i, note in enumerate(phrases[0] + phrases[1]):
            key(60 + .68*i + .043*i*i, note, .145-.009*i, -.1, 2.9)

    # Resolve the playlist motif at the logo.
    logo = seconds - 4
    harmony(logo, d, 4, .042)
    for offset, note in [(0, 71), (.33, 74), (.83, 81), (1.5, 78), (2, 74)]:
        key(logo + offset, note, .19, 0, 2.6)
    for i, delay in enumerate((.031, .053, .097, .163, .247, .389, .59, .93)):
        n = round(delay * SR)
        mix[n:] += room[:-n, ::(-1)**i] * (.23 * .84**i)
    mix[-SR:] *= np.linspace(1, 0, SR)[:, None] ** 2
    return np.rint(32767 * .82 * np.tanh(1.37 * mix)).astype('<i2')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--extended', action='store_true', help='render the 72-second date-plus.wav')
    extended = parser.parse_args().extended
    path = OUT.with_name('date-plus.wav') if extended else OUT
    seconds = EXTENDED_SECONDS if extended else SECONDS
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), 'wb') as output:
        output.setparams((2, 2, SR, 0, 'NONE', 'not compressed'))
        output.writeframes(render(extended).tobytes())
    with wave.open(str(path), 'rb') as audio:
        print(path, audio.getparams())
        assert audio.getparams()[:4] == (2, 2, 48000, seconds * 48000)
    levels = measure_loudness(path)
    print(levels)
    assert -17 < levels['integrated_lufs'] < -14 and levels['true_peak_dbfs'] <= -1
