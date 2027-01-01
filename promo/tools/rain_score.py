"""Rain date, original score and Foley. Run: python3 promo/tools/rain_score.py"""

import argparse
from pathlib import Path
import wave

import numpy as np

from score import SR, TAU, clock, envelope, hz
from verify_promo import measure_loudness


OUT = Path(__file__).resolve().parents[1] / 'build/audio/rain.wav'
SECONDS = 56


def render(scene=False):
    rng = np.random.default_rng(8024)
    time = clock(SECONDS)
    rain = np.zeros((len(time), 2))
    music = np.zeros_like(rain)
    room = np.zeros_like(rain)

    def play(at, sound, gain, pan=0, wet=.55, bus=None):
        if bus is None:
            bus = music
        start = round(at * SR)
        dest = bus[start:start + len(sound)]
        stereo = sound[:len(dest), None] * (gain * np.sqrt([1-pan, 1+pan]))
        dest += stereo
        if wet:
            room[start:start + len(dest)] += wet * stereo

    def texture(t, stride):
        # Random pressure fluctuations with a soft high-frequency rolloff.
        grid = np.arange(0, len(t) + stride, stride)
        return np.interp(np.arange(len(t)), grid, rng.normal(size=len(grid)))

    # Distant runoff, then thousands of individual splashes on sill and glass.
    for side in (-.94, .94):
        wash = texture(time, 32) + .58*texture(time, 8) + .44*texture(time, 104)
        gust = 1 + .21*texture(time, SR) + .09*texture(time, SR//6)
        play(0, wash*gust, .014, side, 0, rain)
    t = clock(.066)
    for at in rng.uniform(0, SECONDS, 9800):
        f = rng.uniform(620, 4200)
        splash = texture(t, rng.integers(3, 13)) + .46*np.sin(TAU*f*t*(1+3*t))
        splash *= np.exp(-rng.uniform(85, 320)*t) * envelope(t, .0004, .008)
        play(at, splash, .004 + .033*rng.random()**4, rng.uniform(-1, 1), 0, rain)
    rain *= np.interp(time, [0, .08, 3, 8, 21, 26, 29, 31, 34, 36, 52, 54, 55.65, 56],
                     [0, 1.4, 1.4, 1, .95, .76, .8, 1.44, 1.3, .92, .9, 1.35, 1.35, 0])[:, None]

    extra = 10 if scene else 0
    if scene:
        # Extend only the rain bed, dampening the window as the curtains close.
        time = clock(SECONDS+extra)
        rain = np.concatenate((rain[:52*SR],rain[9*SR:23*SR]))
        rain *= np.interp(time,[57,60.35,65.6,66],[1,.24,.24,0])[:,None]
        music = np.zeros_like(rain)
        room = np.zeros_like(rain)

    def drop(at, note, pan, gain=.155, sustain=.07):
        t = clock(.65)
        # A wet impact slides up into the glass resonance. Later hits ring longer.
        p = TAU*hz(note)*(t - .0032*(1-np.exp(-84*t)))
        x = (np.sin(p) + .36*np.sin(2.63*p)*np.exp(-45*t))*np.exp(-t/sustain)
        x += (.8*texture(t, 6) + .42*np.sin(.48*p))*np.exp(-95*t)
        play(at, x*envelope(t, .0008, .08), gain, pan, .32, rain)

    def piano(at, note, gain, pan=0, length=2.6, vinyl=False):
        t = clock(length)
        phase = t + .00045*np.sin(TAU*.56*t) if vinyl else t
        p = TAU*hz(note)*phase
        x = np.sin(p) + .43*np.sin(1.0016*p)
        for ratio, level, decay in [(2.001, .52, 1), (3.005, .24, 2), (4.013, .12, 4), (6.04, .07, 9)]:
            x += level*np.sin(p*ratio)*np.exp(-decay*t)
        x += .12*texture(t, 11)*np.exp(-66*t)
        play(at, x*envelope(t, .009, .26)*np.exp(-3.7*t/length), gain, pan, .84)

    def chord(at, notes, length, gain, attack=.35):
        t = clock(length)
        swell = envelope(t, attack, min(1.1, length*.4))**1.5
        for i, note in enumerate(notes):
            for side in (-1, 1):
                p = TAU*hz(note)*t*(1 + side*.0018) + rng.uniform(0, TAU)
                tone = np.sin(p) + .21*np.sin(2*p) + .07*np.sin(3*p)
                play(at, tone*swell, gain, side*.88, .46)
        piano(at, notes[0]-12, gain*3, 0, length)

    # The window sets a 75 BPM pulse. The piano answers one octave below.
    for i, note in enumerate((83, 86, 81)):
        drop(.8*(i+1), note, (-.56, .48, -.22)[i])
    for i, note in enumerate((71, 74, 69)):
        piano(3.2 + 1.6*i, note, .106, .18)
        drop(4 + 1.6*i, (86, 81, 78)[i], -.44, .105, .11 + .045*i)
    for at, note in [(8, 86), (8.14, 90)]:
        t = clock(.54)
        play(at, np.sin(TAU*hz(note)*t)*np.exp(-10*t)*envelope(t, .005, .1), .077, .37)
    piano(8.8, 66, .089)
    drop(9.6, 81, -.48, .094, .17)
    piano(10.4, 62, .096, .23)

    g = (43, 54, 59, 62, 69)
    d = (50, 54, 57, 61, 64)
    em = (40, 55, 59, 62, 66)
    a = (45, 52, 55, 59, 62)
    # Three search phrases: droplets gradually acquire hammers and bass.
    for bar, notes in enumerate((g, em, a)):
        at = 12 + bar*3
        piano(at, notes[0], .074, 0, 3)
        for i, n in enumerate((1, 3, 4, 2, 3)):
            when = at + i*.5
            side = (-1)**i*.5
            if i in (0, 2, 4):
                drop(when, notes[n]+12, side, .086-.018*bar, .14)
            piano(when+.022, notes[n], .052+.009*bar, -side, 1.56)

    for at, notes, phrase in [(21, d, (71, 74, 69, 66)), (23.5, g, (67, 71, 76, 74)),
                              (26, em, (78, 76, 71, 67)), (28, a, (69, 64, 62))]:
        chord(at, notes, 2.85 if at < 26 else 2.12, .024)
        for i, note in enumerate(phrase):
            piano(at + .5*i, note, .101-.009*i, (-1)**i*.55, 1.95)
        drop(at+.75, phrase[1]+12, -.77, .074)

    # Leave only the window in the pause. A two-part switch closes at 34.
    drop(31.6, 83, .57, .119)
    t = clock(.08)
    for at, f, gain in [(34, 1540, .13), (34.032, 710, .083)]:
        click = texture(t, 4) + np.sin(TAU*f*t)
        play(at, click*np.exp(-147*t)*envelope(t, .0003, .01), gain, -.38)
    chord(34.06, g, 4.9, .032, 1.42)
    for i, note in enumerate((59, 62, 66, 69)):
        piano(34.42+.41*i, note, .072, -.5+.3*i)
    for at, note in [(37.5, 74), (38.13, 69)]:
        t = clock(1.86)
        p = TAU*hz(note)*t
        bell = np.sin(p) + .32*np.sin(2.73*p)*np.exp(-5*t) + .19*np.sin(4.09*p)*np.exp(-9*t)
        play(at, bell*np.exp(-2.8*t)*envelope(t, .003, .26), .126, .53, 1)

    chord(40, d, 4.35, .026)
    for i, note in enumerate((71, 74, 69, 66, 64, 66, 62)):
        piano(40+.53*i, note, .111-.006*i, .27*(-1)**i)
    # Record surface, gentle wow and progressively wider gaps between keys.
    t = clock(.032)
    for at in rng.uniform(44, 51.88, 104):
        play(at, texture(t, 3)*np.exp(-410*t)*envelope(t, .0002, .004),
             rng.uniform(.009, .056), rng.uniform(-.9, .9), 0)
    chord(44, em, 3.52, .022)
    chord(47.2, a, 4.59, .019)
    for i, note in enumerate((59, 66, 71, 74, 67, 64, 69, 62, 57)):
        piano(44+.45*i+.055*i*i, note, .092-.004*i, .38*(-1)**i, 2.7, True)
    if scene:
        chord(52, d, 4.7, .017)
        for offset,note in [(0,71),(1.2,74),(2.8,69)]:
            piano(52+offset,note,.075,0,2.4)
        drop(55,81,.1,.09)
        t = clock(3.35)
        fabric = .025*texture(t,25) + .01*texture(t,6)
        motor = .014*np.sin(TAU*(145*t+.46*np.sin(TAU*2*t)))
        play(57,(fabric+motor)*envelope(t,.47,.65),1,wet=.1)
        t = clock(.065)
        play(57.04,texture(t,3)*np.exp(-115*t),.17,-.35)
        chord(57,g,5.3,.019)
        for i,note in enumerate((69,66,62,59)):
            piano(57.15+i*1.17,note,.08-i*.009,0,2.7)
    for i, note in enumerate((71, 69, 62)):
        piano(52+extra+.62*i, note, .093-.014*i, 0, 2)
    drop(54.4+extra, 81, -.42, .095)

    for i, delay in enumerate((.019, .037, .067, .113, .179, .263, .389, .557, .791, 1.07)):
        n = round(delay*SR)
        music[n:] += room[:-n, ::(-1)**i] * (.21*.84**i)
    # Widen only the score, keeping the listener at the same window.
    mid = music.mean(axis=1, keepdims=True)
    width = np.interp(time, [0, 25.95, 26.12, 44, 52], [.46, .46, 1.38, 1.18, .64])
    music = mid + (music-mid)*width[:, None]
    music *= np.interp(time, [0, 29.8, 30.48, 33.9, 34, 53.42+extra, 54.83+extra],
                       [1, 1, 0, 0, 1, 1, 0])[:, None]
    return rain + music


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--scene',action='store_true')
    scene = parser.parse_args().scene
    if scene:
        OUT = OUT.with_name('rain-scene.wav')
    OUT.parent.mkdir(parents=True, exist_ok=True)
    mix = render(scene)
    gain = 1.4
    for _ in range(5):
        pcm = np.rint(32767*.86*np.tanh(gain*mix)).astype('<i2')
        with wave.open(str(OUT), 'wb') as audio:
            audio.setparams((2, 2, SR, 0, 'NONE', 'not compressed'))
            audio.writeframes(pcm.tobytes())
        levels = measure_loudness(OUT)
        error = -16 - levels['integrated_lufs']
        if abs(error) < .1:
            break
        gain *= 10**(error/20)
    with wave.open(str(OUT), 'rb') as audio:
        print(OUT, audio.getparams(), levels)
        assert audio.getparams()[:4] == (2, 2, SR, len(mix))
    assert abs(error) <= .2 and levels['true_peak_dbfs'] <= -1
