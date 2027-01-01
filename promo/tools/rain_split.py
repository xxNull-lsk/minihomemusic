"""Split the approved rain portrait in place on two transparent canvases."""

from pathlib import Path

import numpy as np
from PIL import Image


ROOT = Path(__file__).resolve().parents[1]


def split(src):
    h, w, _ = src.shape
    y = np.arange(h)
    x = np.arange(w)[None, :]

    # Follow the transparent gap, then the hair, puff sleeve, arm and skirt.
    guide = np.interp(y,
        [170, 200, 260, 320, 400, 420, 426, 440, 465, 500, 530, 542,
         550, 570, 590, 650, 710, 750, 770, 790, 810, 850, 930, 970,
         990, 1030, 1050, 1100, 1170, 1185, 1300, 1447],
        [600, 585, 542, 500, 500, 518, 524, 535, 533, 547, 570, 583,
         569, 545, 532, 525, 525, 518, 521, 533, 546, 551, 565, 562,
         568, 592, 596, 581, 564, 560, 543, 525])
    edge = guide.copy()
    for row in range(430, h):
        # Locate the green-to-warm transition. Below the hem both fabrics
        # are warm, so follow the dark ink line just before the skirt.
        i = int(guide[row])
        if row < 1167:
            strip = src[row, i-10:i+11].astype(float)
            warm = strip[:, 0] - strip[:, 1]
            edge[row] = i - 10 + np.clip((4 - warm) / 10, 0, 1).sum()
        elif row >= 1180:
            edge[row] = i - 4 + src[row, i-4:i+5, 0].argmin()
    edge[430:-1] = np.convolve(edge, [0.25, 0.5, 0.25], 'same')[430:-1]
    distance = x - edge[:, None]
    woman = src.copy()
    woman[..., 3] = np.rint(src[..., 3] * np.clip((distance + 1) / 2, 0, 1))
    # Isolated flecks in the source matte, well outside either head.
    woman[:170] = 0
    woman[:200, :600] = 0
    woman[440:460, 950:] = 0

    # Borrow only his own opposite sleeve and trouser edge. Vary the
    # reflection axis down the body to match the shoulder slope and stance.
    axis2 = np.interp(y, [420, 540, 840, 1030, 1180, 1447],
                      [647, 670, 712, 748, 766, 750]).round().astype(int)
    donor = src[y[:, None], np.maximum(axis2[:, None] - x, 0)]
    donor[x > axis2[:, None]] = 0
    width = np.interp(y, [420, 440, 550, 950, 1030, 1160, 1190],
                      [3, 10, 42, 42, 14, 14, 30])[:, None]
    mix = np.clip(1 + (distance + 4) / width, 0, 1)
    mix = (mix * mix * (3 - 2 * mix))[..., None]
    man = src.copy()
    man[:420, :, 3][distance[:420] >= 0] = 0
    man[:300, :250] = 0
    man[:200, 565:] = 0
    man[420:] = np.rint((src * (1 - mix) + donor * mix)[420:])
    for layer in (man, woman):
        layer[layer[..., 3] == 0] = 0
    return man, woman


if __name__ == '__main__':
    source = Image.open(ROOT / 'out/rain-portrait-cutout.png').convert('RGBA')
    if source.size != (1086, 1448):
        raise ValueError('Expected the approved 1086x1448 portrait')
    (ROOT / 'build').mkdir(exist_ok=True)
    for name, pixels in zip(('man', 'woman'), split(np.asarray(source))):
        Image.fromarray(pixels).save(ROOT / f'build/portrait-{name}.png')
