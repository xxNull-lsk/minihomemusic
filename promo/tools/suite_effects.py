"""Client-only landscape shots, indexed locally at 30 fps for eight seconds."""

from PIL import Image, ImageDraw


_STATES = ('clear_day', 'cloudy_day', 'rain_day', 'thunder_day',
           'snow_day', 'clear_night')
_FRAMES = 240
_HOLD = _FRAMES // len(_STATES)


def state(n: int) -> str:
    return _STATES[n // _HOLD]


class Effects:
    def __init__(self, land):
        self.land = land
        self.start = land.marks['effects'] + 8  # Skip the tab entrance.
        self.end = land.marks['library_return'] - 1
        # Label centre (1156, 620) in the 1920x1200 landscape capture.
        self.label = (1060, 524, 1252, 716)
        self.mask = Image.new('L', (192, 192))
        ImageDraw.Draw(self.mask).ellipse((3, 3, 188, 188), fill=255)

    def weather(self, n: int) -> Image.Image:
        # Sample settled frames 10..59 directly; never mix weather layers.
        base = self.land.marks['weather_' + state(n)]
        offset = 10 + round((n % _HOLD) * 49 / (_HOLD - 1))
        return self.land.get(base + offset).convert('RGB')

    def vinyl(self, n: int) -> Image.Image:
        step, rem = divmod(n * (self.end - self.start), _FRAMES - 1)
        idx = self.start + step
        a = self.land.get(idx)
        if not rem:
            return a.convert('RGB')
        b = self.land.get(idx + 1)
        t = rem / (_FRAMES - 1)
        frame = Image.blend(a, b, t).convert('RGB')
        # Align the two captured labels before blending to avoid double edges.
        # The recorded clockwise motion averages 2.5 degrees per source frame.
        left = a.crop(self.label).convert('RGB').rotate(-2.5 * t, Image.Resampling.BICUBIC)
        right = b.crop(self.label).convert('RGB').rotate(2.5 * (1 - t), Image.Resampling.BICUBIC)
        frame.paste(Image.blend(left, right, t), self.label, self.mask)
        return frame
