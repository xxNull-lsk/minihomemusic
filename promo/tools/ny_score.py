"""An orange at midnight — original 3/4 cue. Run with python3 promo/tools/ny_score.py."""
from pathlib import Path
import wave

import numpy as np

from score import SR, TAU, clock, envelope, hz
from verify_promo import measure_loudness


OUT = Path(__file__).resolve().parents[1] / 'build' / 'ny_score.wav'
SECONDS = 84
# Bass, then three inner voices.
CHORDS = {
    'D': (38, 57, 62, 66), 'A/C#': (37, 57, 61, 64),
    'Bm': (35, 54, 59, 62), 'D/F#': (42, 57, 62, 66),
    'G': (43, 55, 59, 62), 'Em': (40, 55, 59, 64),
    'A': (33, 55, 61, 64), 'F#m': (42, 54, 57, 61),
}
THEME = [
    ('D', (66, 69, 76, 74)), ('A/C#', (73, 69)),
    ('Bm', (71, 74, 78)), ('F#m', (76, 73, 69)),
    ('G', (67, 71, 76, 74)), ('D/F#', (69, 66)),
    ('Em', (64, 67, 71)), ('A', (73, 71, 69)),
    ('D', (66, 69, 76, 78)), ('A/C#', (76, 73)),
    ('Bm', (74, 78, 81, 78)), ('G', (79, 74, 71)),
    ('Em', (76, 74, 71)), ('A', (69, 73)),
]


def render():
    rng = np.random.default_rng(2027)
    mix = np.zeros((SECONDS * SR, 2), dtype=np.float32)

    def play(at, signal, gain, pan=0):
        start = round(at * SR)
        dest = mix[start:start + len(signal)]
        for channel, side in enumerate((-1, 1)):
            dest[:, channel] += signal[:len(dest)] * gain * np.sqrt(1 + side * pan)

    def noise(t, stride):
        x = np.arange(0, len(t) + stride, stride)
        return np.interp(np.arange(len(t)), x, rng.standard_normal(len(x)))

    def piano(at, note, gain, length=2.5):
        t = clock(length)
        p = TAU * hz(note) * t
        y = np.sin(p) + .42 * np.sin(p * 1.0016)
        for k, weight in enumerate((.52, .23, .12, .055, .028), 2):
            y += weight * np.sin(k * p * (1 + .00008*k*k)) * np.exp(-.65*k*t)
        y += .055 * noise(t, 6) * np.exp(-85*t)
        y *= envelope(t, .005, min(.65, length*.48)) * np.exp(-(.84 + hz(note)/950)*t)
        play(at, y, gain, (note-60)/85)

    def strings(at, chord, length, gain):
        t = clock(length + .58)
        bow = np.sin(1.57 * envelope(t, .72, .78))**2
        for i, note in enumerate(chord):
            for side in (-1, 1):
                f = hz(note) * (1 + side*rng.uniform(.001, .003))
                p = TAU*f*t + .002*f/5*np.sin(TAU*rng.uniform(4.6, 5.4)*t)
                y = sum(a*np.sin(k*p + rng.uniform(0, TAU))
                        for k, a in enumerate((1, .48, .29, .17, .1, .06), 1))
                play(at, y*bow, gain*(.85 if i else 1), side*.62)

    # Fragments overheard in memory; leave space between the answers.
    for i, name in enumerate('D A/C# Bm G D/F# Em G A Bm G Em A'.split()):
        at = i*7/3
        chord = CHORDS[name]
        strings(at, chord, 7/3, .015 + .0006*i)
        piano(at, chord[0]+12, .061)
        if i % 2 == 0:
            for j, n in enumerate(THEME[i][1][:3]):
                piano(at + (.34, 1.16, 1.58)[j], n, .083-.009*j)
        elif i == 11:
            piano(at+.8, 61, .075)
            piano(at+1.57, 64, .09)

    def waltz(at, bar, name, notes, strength):
        beat = bar/3
        chord = CHORDS[name]
        strings(at, chord, bar, .026*strength)
        piano(at, chord[0], .124*strength, bar)
        for b in (1, 2):
            for j, n in enumerate(chord[1:]):
                piano(at + beat*b + .014*j, n, (.049 if b == 1 else .036)*strength, .96)
        rhythm = {2: (0, 2), 3: (0, 1.04, 2), 4: (0, .54, 1.06, 2)}[len(notes)]
        for j, (b, n) in enumerate(zip(rhythm, notes)):
            piano(at + b*beat + .018, n, strength*(.153, .113, .132, .108)[j], 1.85)

    for i, (name, notes) in enumerate(THEME):
        waltz(28 + i*16/7, 16/7, name, notes, .75 if i in (6, 7, 13) else 1)

    # Three one-second beats before the downbeat at midnight.
    strings(60, CHORDS['A'], 3, .016)
    for i, n in enumerate((64, 69, 73)):
        t = clock(.32)
        tick = noise(t, 4)*np.exp(-190*t) + np.sin(TAU*(780+150*i)*t)*np.exp(-32*t)
        play(60+i, tick*envelope(t, .001, .02), .112)
        piano(60+i, n, .088+.012*i, .95)
    reprise = [('D', (78, 81, 88, 86)), ('A/C#', (85, 81)),
               ('Bm', (83, 78, 74)), ('G', (79, 78, 74)),
               ('Em', (76, 71, 67)), ('A', (69, 73, 76))]
    for i, (name, notes) in enumerate(reprise):
        waltz(63 + 2.5*i, 2.5, name, notes, 1.12-.04*i)
    strings(78, CHORDS['D'], 4.9, .022)
    for dt, n in zip((0, .08, .42, .88, 1.42, 2.54), (38, 54, 66, 69, 76, 74)):
        piano(78+dt, n, .104, 3.4)

    # Short stereo reflections, then dry foreground foley.
    dry = mix.copy()
    for i, delay in enumerate((.026, .047, .081, .127, .213, .341, .541, .83)):
        k = round(delay*SR)
        mix[k:] += dry[:-k, ::(-1)**i] * (.21*.82**i)

    # Table sliding, porcelain settling, shoes brushing the floor.
    for at, duration, level, pan in [(19.3, 1.18, .046, -.38), (30.4, .18, .064, .3)] + [
            (46.4 + i*.79, .29, .024, (-1)**i*.26) for i in range(10)]:
        t = clock(duration)
        play(at, (noise(t, 86)+.21*noise(t, 9))*envelope(t, .052, duration*.64), level, pan)
    t = clock(.6)
    play(30.45, np.sin(TAU*1630*t)*np.exp(-13*t)*envelope(t, .002, .05), .041, .3)
    for at, pan, pitch in [(42, -.52, 1240), (44, .42, 630)]:
        t = clock(.13)
        for dt, scale in [(0, 1), (.029, .63)]:
            click = noise(t, 5)*np.exp(-155*t) + np.sin(TAU*pitch*scale*t)*np.exp(-88*t)
            play(at+dt, click*envelope(t, .0007, .01), .14*scale, pan)

    # Distant shells: low rolling reports and scattered sparks behind glass.
    for at, pan in [(63, -.32), (64.46, .51), (66.3, -.62), (68.1, .23), (71.4, -.15)]:
        t = clock(2.6)
        boom = noise(t, 390) + .33*noise(t, 67) + .48*np.sin(TAU*(49*t - 1.9*np.exp(-10*t)))
        play(at, boom*np.exp(-2.2*t)*envelope(t, .012, .4), .109, pan)
        t = clock(.09)
        for dt in rng.uniform(.14, 1.48, 52):
            play(at+dt, noise(t, 8)*np.exp(-74*t)*envelope(t, .001, .01),
                 rng.uniform(.008, .041), pan+rng.uniform(-.27, .27))
    mix[-2*SR:] *= np.linspace(1, 0, 2*SR)[:, None]**2
    return np.rint(32767*.84*np.tanh(1.74*mix)).astype('<i2')


if __name__ == '__main__':
    pcm = render()
    OUT.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(OUT), 'wb') as audio:
        audio.setparams((2, 2, SR, 0, 'NONE', 'not compressed'))
        audio.writeframes(pcm.tobytes())
    with wave.open(str(OUT), 'rb') as audio:
        print(OUT, audio.getparams())
        assert audio.getparams()[:4] == (2, 2, 48000, 84*48000)
        assert audio.readframes(84*SR) == pcm.tobytes()
    levels = measure_loudness(OUT)
    print(levels)
    assert -17 < levels['integrated_lufs'] < -14 and levels['true_peak_dbfs'] <= -1
