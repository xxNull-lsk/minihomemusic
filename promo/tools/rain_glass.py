"""Rain on glass, in focus against a distant night street. Time is in seconds."""

from functools import lru_cache
from math import exp, sin
from random import Random

import numpy as np
from PIL import Image, ImageDraw, ImageFilter


def _city(w, h):
    # Work at quarter resolution; the lens never resolves individual windows.
    rng = Random(817)
    rand = rng.uniform
    a, b = max(1, w // 4), max(1, h // 4)
    unit = min(a, b) / 270
    y, x = np.ogrid[:b, :a]
    sky = np.exp(-((y / b - .52) / .32)**2)
    plate = np.zeros((b, a, 3), np.float32)
    plate[:] = (5, 14, 34) + sky[..., None] * (13, 43, 61)
    blocks = Image.new('RGB', (a, b))
    draw = ImageDraw.Draw(blocks)
    amber = (255, 143, 58)
    ice = (101, 194, 255)
    for row in range(2):
        left = -5
        while left < a:
            right = left + rand(14, 52) * unit
            top = b * (rand(.13, .52) + .21 * row)
            k = rng.randrange(7, 24) - row * 5
            draw.rectangle((left, top, right, b), (k // 2, k, k + 17))
            color = rng.choice([amber, ice, ice, (255, 207, 151)])
            for j in range(1, int((.78 * b - top) / (7 * unit))):
                for i in range(1, int((right - left) / (6 * unit))):
                    if rng.random() < .18:
                        u, v = left + i * 6 * unit, top + j * 7 * unit
                        draw.rectangle((u, v, u + 2 * unit, v + unit), color)
            left = right
    plate += np.asarray(blocks.filter(ImageFilter.GaussianBlur(4 * unit)))
    plate *= (1 - .58 * np.clip((y / b - .49) * 3, 0, 1))[..., None]

    def light(cx, cy, r, color, power):
        # Soft aperture disk with a slightly brighter rim and broad bloom.
        l, t = max(0, int(cx - 4*r)), max(0, int(cy - 4*r))
        m, n = min(a, int(cx + 4*r)), min(b, int(cy + 4*r))
        d = np.hypot(x[:, l:m] - cx, y[t:n] - cy) / r
        glow = .18 * np.exp(-.32*d*d) + .71 * np.clip((1.22-d)*2.1, 0, 1)
        glow += .18 * np.exp(-((d-.85)/.16)**2)
        plate[t:n, l:m] += glow[..., None] * color * power

    # Two receding strings of headlights and tail lights.
    for side, color in [(-1, (255, 87, 42)), (1, (175, 226, 255))]:
        for i in range(14):
            depth = rand(.04, 1)**2
            u = a * (.53 + side * (.025 + .42 * depth))
            v = b * (.61 + .22 * depth + rand(-.018, .018))
            light(u, v, (3 + 10 * depth)*unit, color, rand(.15, .55))
    for _ in range(85):
        light(rand(0, a), rng.triangular(.24, .95, .62)*b,
              rand(2, 10)*unit, rng.choice([ice, amber, (27, 119, 239)]), rand(.08, .42))
    for u, v, r, color in [(.15, .45, 16, amber), (.205, .46, 9, amber),
                            (.81, .34, 13, ice), (.74, .55, 19, (255, 180, 95)),
                            (.32, .76, 17, ice), (.91, .79, 24, amber)]:
        light(u*a, v*b, r*unit, color, .73)
    plate *= (1 - .87*(x/a-.5)**2 - .92*(y/b-.5)**2)[..., None]
    im = Image.fromarray(plate.clip(0, 255).astype('uint8'))
    return im.filter(ImageFilter.GaussianBlur(1.45*unit)).resize((w, h))


@lru_cache(maxsize=128)
def _lens(r, height, lean):
    """Reusable refraction offsets, transmission, highlights and coverage."""
    y, x = np.mgrid[-height:height+1, -r:r+1].astype('f')
    x /= r
    y /= height
    x = (x + lean*y*.12 + .04*np.sin(5*y)) / (.92 + .14*y)
    d = np.hypot(x, y)
    mask = Image.fromarray((255 * np.clip((1-d)*r+.45, 0, 1)).astype('uint8'))
    bend = 1 + .55*d*d
    transmission = .89 - .62*np.exp(-((d-.83)/.17)**2)
    shine = 144*np.exp(-((x+.34)**2/.033 + (y+.61)**2/.012))
    shine += 65*np.exp(-((d-.83)/.062)**2) * np.maximum(0, -y-.34*x)**5
    shine += 82*np.exp(-((d-.72)/.15)**2) * np.maximum(0, y+.22*x)**4
    return x*bend, y*bend, transmission[..., None], shine[..., None]*(.78, .93, 1), mask


class Glass:
    def __init__(self, w, h):
        self.w, self.h = w, h
        self.scale = s = min(w, h) / 1080
        self.base = _city(w, h)
        self.city = np.asarray(self.base)
        rng = Random(409)
        rand = rng.uniform
        for _ in range(1450):
            r = max(1, round((1.3 + 9*rng.random()**5)*s))
            self._drop(self.base, rng.randrange(w), rng.randrange(h), r,
                       max(1, round(r*rand(.88, 1.4))), rng.choice((-1, 1)))
        self.rain = [(rand(0, w), rand(0, h+60*s), rand(320, 1120)*s,
                      rand(.13, .19), rng.randrange(12, 45)) for _ in range(470)]
        self.slides = [(rand(-7, 10), rand(.02, .98), rand(-.1, .82),
                        rand(5, 12), rand(20, 85), rng.choice((-1, 1))) for _ in range(34)]
        self.slides += [(.8, .39, .24, 24, 118, 1), (1.6, .65, .32, 21, 143, -1),
                        (2.4, .51, .16, 29, 166, 1)]

    def _drop(self, im, x, y, r, height, lean):
        dx, dy, light, shine, mask = _lens(r, height, lean)
        # Inverted, compressed street image inside each convex bead.
        span = min(self.w, self.h)*.23
        u = np.clip(self.w*.5 + (x-self.w*.5)*.49 - span*dx, 0, self.w-1).astype(int)
        v = np.clip(self.h*.59 + (y-self.h*.5)*.18 - span*dy, 0, self.h-1).astype(int)
        rgb = self.city[v, u]*light + shine
        im.paste(Image.fromarray(rgb.clip(0, 255).astype('uint8')), (x-r, y-height), mask)

    def frame(self, t):
        """Return a fresh RGB frame; seeking does not change the simulation."""
        im = self.base.copy()
        draw = ImageDraw.Draw(im, 'RGBA')
        s = self.scale
        for x, y, speed, slope, alpha in self.rain:
            v = (y + speed*t) % (self.h+60*s) - 60*s
            u = (x - slope*speed*t) % (self.w+12*s)
            length = speed*.039
            draw.line((u, v, u-slope*length, v+length), (142, 189, 226, alpha))

        for start, x, y, radius, speed, lean in self.slides:
            age = t - start
            if age < 0:
                continue
            # Initial impact, then gravity with intermittent sticking.
            distance = speed*(age - .16*(1-exp(-age*6)) + .074*sin(8*age))
            cy = y*self.h + distance*s
            if cy > self.h + 250*s:
                continue
            r = max(1, round(radius*s*(1-.35*exp(-age*25))))
            height = max(1, round(r*(1.29 + .14*sin(8*age))))
            trail = []
            for i in range(17):
                z = distance - min(distance, radius*8)*(1-i/16)
                u = x*self.w + lean*s*(.029*z + 3*sin(z*.037) + 1.2*sin(z*.087))
                trail.append((round(u), round(y*self.h + z*s)))
            for i in range(16):
                width = max(1, round(r*(.06 + .36*(i/16)**3)))
                draw.line(trail[i:i+2], (4, 17, 34, 64), width)
                draw.line([(u-width//2, v) for u, v in trail[i:i+2]], (156, 202, 233, 43))
            self._drop(im, *trail[-1], r, height, lean)
        return im
