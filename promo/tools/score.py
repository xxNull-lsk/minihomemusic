"""Original 120 BPM promo cues. Usage: python3 promo/tools/score.py feature|story"""

import argparse
from pathlib import Path
import wave

import numpy as np


SR = 48000
BEAT = 60 / 120
CUT = 8 * BEAT
LENGTH = 8 * CUT
TAU = 2 * np.pi


def clock(seconds):
    return np.arange(round(seconds * SR)) / SR


def hz(note):
    return 440 * 2 ** ((note - 69) / 12)


def envelope(t, attack, release):
    return np.minimum(1, t / attack) * np.minimum(1, (t[-1] - t) / release)


def render(story):
    rng = np.random.default_rng(1287)
    mix = np.zeros((round(LENGTH * SR), 2))
    room = np.zeros_like(mix)

    def put(at, sound, gain, pan=0, wet=0):
        start = round(at * SR)
        dest = mix[start:start + len(sound)]
        signal = sound[:len(dest), None] * (gain * np.sqrt([1 - pan, 1 + pan]))
        dest += signal
        if wet:
            room[start:start + len(dest)] += signal * wet

    def noise(t, low, high):
        f = np.fft.rfftfreq(len(t), 1 / SR)
        spectrum = np.fft.rfft(rng.standard_normal(len(t)))
        band = np.minimum(1, f / low) ** 3 / (1 + (f / high) ** 4)
        x = np.fft.irfft(spectrum * band, n=len(t))
        return x / x.std()

    def key(at, note, gain, pan=0, duration=1.5):
        t = clock(duration)
        p = TAU * hz(note) * t
        tone = np.sin(p + 1.1 * np.sin(2.003 * p) * np.exp(-15 * t))
        tone += .27 * np.sin(2.001 * p) + .12 * np.sin(4.09 * p) * np.exp(-6 * t)
        x = tone * np.exp(-4.5 * t / duration) * envelope(t, .004, .08)
        put(at, x, gain, pan, .65)
        put(at + .375, x, gain * .19, -.6 * np.sign(pan or 1))

    def pad(at, notes, gain, duration=4.2):
        t = clock(duration)
        for i, note in enumerate(notes):
            p = TAU * hz(note) * t
            bow = envelope(t, .35 if story else .13, .65)
            bow *= .87 + .13 * np.sin(TAU * (.37 * t + i / 5))
            for side in (-1, 1):
                phase = p * (1 + side * .0018) + rng.uniform(0, TAU)
                tone = np.sin(phase) + .33 * np.sin(2 * phase)
                if not story:
                    tone += .24 * np.sin(3 * phase) + .12 * np.sin(5 * phase)
                put(at, tone * bow, gain, side * .72, .35)

    def bass(at, note, duration, gain):
        t = clock(duration)
        p = TAU * hz(note) * t
        tone = np.sin(p) + .46 * np.sin(2 * p) + .18 * np.sin(3 * p)
        put(at, tone * envelope(t, .05, .09) * np.exp(-.65 * t), gain)

    # Separate pitch sweeps for the close kick and the larger cut drum.
    t = clock(.48)
    kick = np.sin(TAU * (49 * t + 3.3 * (1 - np.exp(-48 * t))))
    kick += .21 * noise(t, 900, 3800) * np.exp(-180 * t)
    kick *= np.exp(-10 * t) * envelope(t, .001, .04)
    t = clock(1.7)
    boom = sum(np.sin(TAU * (f * t + 4 * (1 - np.exp(-19 * t)))) * a
               for f, a in [(36.7, 1), (73.4, .45), (111, .28)])
    boom += .55 * noise(t, 120, 950) * np.exp(-7 * t)
    boom *= envelope(t, .003, .3) * np.exp(-2.7 * t)
    t = clock(.36)
    snare = .72 * np.sin(TAU * (183 * t + .8 * (1 - np.exp(-55 * t)))) * np.exp(-24 * t)
    snare += noise(t, 1250, 6800) * np.exp(-16 * t) * .53
    snare *= envelope(t, .001, .03)

    if story:
        # Passing traffic: tyre hiss, engine Doppler and a distant two-tone horn.
        for i, at in enumerate([0, .8, 2.45, 4, 6, 8, 10]):
            t = clock(3)
            pass_by = envelope(t, .3, .7) / (1 + (2.4 * (t - 1)) ** 2)
            engine = TAU * (rng.uniform(82, 125) * t - 8 * t ** 2)
            road = noise(t, 150, 610) + .28 * noise(t, 1700, 5700)
            road += .53 * np.sin(engine) + .25 * np.sin(2 * engine)
            for side in (-1, 1):
                motion = np.sqrt(1 + side * np.tanh(2 * (t - 1)))
                put(at, road * pass_by * motion, .102 * .76 ** i, side * (-1) ** i)
        for at, duration in [(1.48, .17), (1.75, .36)]:
            t = clock(duration)
            horn = sum(np.sin(TAU * f * t) for f in (370, 440, 740, 880))
            put(at, horn * envelope(t, .035, .08), .023, -.4, .9)
        chords = [(38, 57, 61, 64, 66), (35, 54, 57, 62, 66),
                  (31, 55, 59, 62, 69), (33, 52, 59, 61, 64),
                  (35, 54, 57, 62, 69), (31, 55, 59, 62, 66)]
        levels = [0, .54, .82, .91, 1, .95]
    else:
        chords = [(38, 50, 57, 65, 76), (34, 53, 58, 62, 69),
                  (29, 53, 60, 65, 69), (36, 55, 60, 64, 74),
                  (34, 53, 58, 62, 72), (36, 55, 60, 67, 76),
                  (38, 50, 57, 65, 76)]
        levels = [.8, .91, 1, .89, 1.05, 1.1, 1.15]

    for bar, ((root, *notes), level) in enumerate(zip(chords, levels)):
        at = bar * CUT
        quiet_intro = story and bar == 0
        last = bar == len(chords) - 1
        pad(at, notes, .016 if quiet_intro else .053 * level, 3.75 if last else 4.2)
        if not story:
            put(at, boom, .62, wet=.65)
        if bar:
            t = clock(.95)
            rush = noise(t, 600, 5400) * (t / .95) ** 2 * envelope(t, .1, .04)
            put(at - .95, rush, .048 if story else .095, .32, .48)
            put(at, rush[::-1], .05, -.42, .6)
        if not quiet_intro:
            for beat in (0, 2, 3.5, 4, 6, 7.5):
                if last and beat >= 7:
                    break
                short = beat % 1 != 0
                bass(at + beat * BEAT, root + (12 if short else 0),
                     .2 if short else (.7 if beat % 4 else .93), .31 * level)
            kicks = [0, 3, 4, 5.5, 7] if story else [0, 1.5, 2, 3.5, 4, 5, 6, 7.5]
            for beat in kicks:
                if not (last and beat >= 7):
                    put(at + beat * BEAT, kick, level * (.84 if beat % 2 == 0 else .58))
            for beat in ([2, 6] if story or bar < 2 else [1, 3, 5, 7]):
                put(at + beat * BEAT, snare, .46 * level, wet=.68)
            if not story:
                for j, beat in enumerate([3.25, 6.5, 7, 7.25, 7.5, 7.75]):
                    if last and beat >= 7:
                        break
                    put(at + beat * BEAT, boom[::2], .23 + j * .037, (-1) ** j * .45, .45)
        for step in range(16):
            if (quiet_intro and step < 8) or (last and step >= 14):
                continue
            when = at + step * BEAT / 2 + (.018 if story and step % 2 else 0)
            t = clock(.16)
            hat = noise(t, 5800, 11500) * envelope(t, .002, .02)
            put(when, hat * np.exp(-(29 if step % 4 == 3 else 73) * t),
                .043 if step % 2 else .022, (-1) ** step * .45)
            if not quiet_intro and (not story or step in [0, 3, 6, 9, 10, 13]):
                idx = [0, 1, 2, 1, 0, 2, 3, 1][step % 8]
                key(when, notes[idx], .135 * level, (-1) ** step * .38, .68 if story else .38)
        for beat, idx in [(0, 1), (1.5, 3), (3, 2), (4.5, 0), (6, 2)]:
            if quiet_intro and beat < 3:
                continue
            key(at + beat * BEAT, notes[idx] + 12, .13 if quiet_intro else .19, .12, 1.65)

    if story:
        pad(24, [55, 62, 69], .023, 3.8)
        key(24.5, 76, .12, -.3, 2.5)
        key(26, 69, .095, .35, 1.8)

    # Shared D major sonic signature, with a gentler landing for the story.
    put(28, boom, .29 if story else .88, wet=.65)
    bass(28, 38, 3.25, .24 if story else .37)
    pad(28, [50, 57, 64, 66], .047 if story else .065, 3.8)
    for beat, note in [(0, 69), (.75, 76), (1.5, 78), (2, 74)]:
        key(28 + beat * BEAT, note, .25 if story else .33, 0, 2.8)

    for i, delay in enumerate([.033, .059, .091, .149, .213, .307, .447, .621, .819]):
        n = round(delay * SR)
        mix[n:] += room[:-n, :: (-1) ** i] * .24 * .81 ** i
    mix[-SR:] *= np.linspace(1, 0, SR)[:, None] ** 2
    mix = .89 * np.tanh(mix * (.96 if story else .70))
    return np.rint(mix * 32767).astype('<i2')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('cue', choices=('feature', 'story'))
    cue = parser.parse_args().cue
    path = Path(__file__).resolve().parents[1] / 'out' / f'{cue}.wav'
    path.parent.mkdir(exist_ok=True)
    audio = render(cue == 'story')
    with wave.open(str(path), 'wb') as output:
        output.setparams((2, 2, SR, 0, 'NONE', 'not compressed'))
        output.writeframes(audio.tobytes())
    print(path)
