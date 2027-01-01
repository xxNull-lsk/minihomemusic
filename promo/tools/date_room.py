"""A rainy evening for two. Static, registered plates for a lighting dissolve."""

from math import copysign, cos, sin, pi
from random import Random

from PIL import Image, ImageChops, ImageDraw, ImageFilter


def room(w, h, lit, closed=False):
    """Return a registered RGB room plate, optionally with the curtains drawn."""
    rng = Random(2719)
    rand = rng.uniform
    tall = h > w
    size = (2*w, 2*h)
    im = Image.new('RGB', size)
    d = ImageDraw.Draw(im, 'RGBA')

    def pts(xy):
        return [(round(2*x), round(2*y)) for x, y in xy]

    def line(xy, color, width=1):
        d.line(pts(xy), color, max(1, round(2*width)), joint='curve')

    def poly(xy, color):
        d.polygon(pts(xy), color)

    def oval(x, y, a, b, color):
        d.ellipse(pts([(x-a, y-b), (x+a, y+b)]), color)

    def box(x, y, a, b, radius, color):
        d.rounded_rectangle(pts([(x, y), (a, b)]), 2*radius, color)

    def wash(x, y, a, b, colors, radius=0, horizontal=False, ellipse=False):
        (l, t), (r, u) = pts([(x, y), (a, b)])
        dims = r-l, u-t
        strip = Image.new('RGB', (1, len(colors)))
        for i, c in enumerate(colors):
            ImageDraw.Draw(strip).point((0, i), c)
        if horizontal:
            strip = strip.transpose(Image.Transpose.TRANSPOSE)
        mask = None
        if radius or ellipse:
            mask = Image.new('L', dims)
            md = ImageDraw.Draw(mask)
            bounds = (0, 0, dims[0]-1, dims[1]-1)
            if ellipse:
                md.ellipse(bounds, 255)
            else:
                md.rounded_rectangle(bounds, 2*radius, 255)
        im.paste(strip.resize(dims, Image.Resampling.BILINEAR), (l, t), mask)

    radial = Image.radial_gradient('L').point(lambda v: round(255*(1-v/255)**2))

    def glow(x, y, a, b, color, strength):
        mask = radial.point(lambda v: v*strength).resize((round(4*a), round(4*b)))
        l, t = round(2*(x-a)), round(2*(y-b))
        im.paste(color, (l, t, l+mask.width, t+mask.height), mask)

    # Keep the central sky quiet; the lights start just below the title area.
    sill = .59*h
    wash(0, 0, w, sill+10, ['#081228', '#102442', '#193b60', '#5782a0'])
    for layer, ink in enumerate(['#29476a', '#203755', '#142840']):
        x = -30
        while x < w:
            a = rand(48, 132)
            y = h*(rand(.375, .475)+layer*.049)
            box(x, y, x+a, sill, 0, ink)
            box(x+12, y-10, x+a*.55, y, 0, ink)
            if rng.random() < .32:
                line([(x+20, y), (x+20, y-33)], ink, 2)
                oval(x+20, y-33, 2, 2, '#f38874')
            for j in range(int((sill-y)/17)):
                for k in range(int(a/13)):
                    if rng.random() < .33:
                        xx, yy = x+8+k*13, y+10+j*17
                        box(xx, yy, xx+6, yy+8, 1, rng.choice(
                            ['#ffcc86', '#ff9772', '#8dcad9', '#577da0', '#587490']))
            x += a+rand(1, 15)
    im = im.filter(ImageFilter.GaussianBlur(5))
    d = ImageDraw.Draw(im, 'RGBA')
    for _ in range(w//9):
        x, y, a = rand(0, w), rand(.449*h, sill), rand(2, 10)
        c = rng.choice([(255, 164, 91), (255, 219, 148), (126, 221, 255)])
        glow(x, y, 4*a, 4*a, c, .52)
        oval(x, y, a, a, c+(115,))
    for _ in range(w*h//1450):
        x, y = rand(0, w), rand(0, sill-8)
        alpha = int(rand(14, 89)*(.32+y/sill))
        if rng.random() < .58:
            length = rand(8, 69)
            line([(x, y), (x+length*.23, y-length)], (165, 215, 255, alpha), .7)
        else:
            a = rand(.7, 3.8)
            oval(x, y, a, a*1.6, (3, 14, 36, alpha+22))
            oval(x-.3*a, y+a, a*.6, a*.4, (193, 230, 255, alpha+20))
            line([(x, y), (x+1, y-rand(3, 22))], (160, 215, 245, alpha//2))

    # Grade only the interior, not the view through the glass.
    window = im.copy()
    for x in (.135*w, .865*w):
        wash(x-13, 0, x+13, sill, ['#080e20', '#26334a', '#10162a'], horizontal=True)
    wash(0, sill-16, w, h, ['#754f47', '#382537', '#17152a'])
    box(0, sill-12, w, sill, 0, '#171529')
    for side in (-1, 1):
        edge = w if side == 1 else 0
        for i in range(9):
            x = edge-side*w*(.105-i*.014)
            bend = side*w*.037
            poly([(x, 0), (x+bend, sill*.8), (x, h), (edge, h), (edge, 0)],
                 ['#1b1a31', '#38304a', '#282138', '#17172d'][i % 4])
            line([(x, 0), (x+bend, sill*.8), (x, h)], (208, 153, 138, 35), 2)

    if closed:
        # An opaque backing keeps even the meeting edges free of city light.
        # The folds continue behind the cabinet and sofa, independent of rng.
        depth = .72*h
        velvet = Image.new('L', (2*w, round(2*depth)), 0)
        folds = ImageDraw.Draw(velvet)
        count = 6 if tall else 10
        pitch = w/(2*count)
        for side in (-1, 1):
            def ridge(i):
                if i == 0:
                    return [(w/2, depth*j/32) for j in range(33)]
                phase = 2.4*i+side
                x = i+.12*sin(phase)
                return [(w/2+side*pitch*(x+.13*t*sin(phase+2*t)+.06*t*t), depth*t)
                        for t in (j/32 for j in range(33))]

            left = ridge(0)
            for i in range(count+1):
                right = ridge(i+1)
                # A narrow return fold beside a broad, softly lit velvet roll.
                peak = .43+.09*sin(3.7*i+side)
                strength = .84+.15*cos(i*2.1+side)
                prev = left
                for k in range(1, 49):
                    u = k/48
                    edge = [(x+(b-x)*u, y) for (x, y), (b, _) in zip(left, right)]
                    shade = (sin(pi*u)**2*.36 + .64*cos(2*(u-peak))**8
                             + .24*max(0, cos(3.5*(u-.84)))**28)
                    folds.polygon(pts(prev+edge[::-1]), round(245*strength*shade))
                    prev = edge
                left = right
        velvet = velvet.filter(ImageFilter.GaussianBlur(max(1, pitch*.025)))

        def dye(low, high):
            return Image.merge('RGB', [velvet.point(lambda v: a+(b-a)*v/255)
                                       for a, b in zip(low, high)])

        cloth = dye((13, 13, 34), (74, 65, 110))
        if lit:
            warm = dye((30, 16, 36), (214, 125, 86))
            span = min(.6*w, .91*h)
            light = radial.resize((round(4*span), round(2.4*h)))
            mask = Image.new('L', velvet.size)
            mask.paste(light, (round(2*(.186*w-span)), round(-.28*h)))
            cloth = Image.composite(warm, cloth, mask)
        im.paste(cloth, (0, 0))

    # Deep petrol velvet, rolled arm and piped seat cushions.
    sx, sy = .23*w, .571*h
    wash(sx, sy, w+60, .866*h, ['#709091', '#365966', '#193144', '#101c30'], 70)
    for i in range(3):
        x, a = sx+18+i*w*.26, w*.26-7
        wash(x, sy+11, x+a, .752*h, ['#679095', '#355863', '#203649'], 42)
        line([(x+35, sy+13), (x+a-38, sy+13)], '#90aa9f', 2)
        for xx in (x+a*.33, x+a*.67):
            glow(xx, .652*h, 43, 26, '#071927', .8)
            oval(xx, .652*h+2, 6, 6, '#56777a')
            oval(xx, .652*h, 6, 6, '#172f41')
        wash(x, .742*h, x+a, .836*h, ['#527378', '#35505c', '#162536'], 27)
    wash(.91*w, .688*h, w+55, .91*h, ['#577480', '#293f52', '#142138'], 42)

    def pillow(cx, cy, a, tilt, colors):
        def p(x, y):
            return cx+a*(x*cos(tilt)-y*sin(tilt)), cy+a*(y*cos(tilt)+x*sin(tilt))

        def edge(t, scale):
            x, y = cos(t), sin(t)
            return p(scale*copysign(abs(x)**.41, x), scale*copysign(abs(y)**.41, y))

        glow(cx, cy+a*.7, a*1.85, a, '#071122', .95)
        for i, col in enumerate(colors):
            poly([edge(j*pi/64, 1-i*.035) for j in range(128)], col)
        for i in range(-2, 3):
            for j in range(-2, 3):
                x, y = i*.32, j*.32
                line([p(x, y-.13), p(x+.12, y), p(x, y+.13), p(x-.12, y),
                      p(x, y-.13)], (255, 228, 172, 120), 2)
                poly([p(x, y-.065), p(x+.05, y), p(x, y+.065), p(x-.05, y)],
                     (255, 224, 169, 135))
        glow(cx, cy+a, a*1.6, a*.9, '#32172b', .68)

    cushion = min(.092*h, .109*w)
    pillow(.381*w, .672*h, cushion, -.2, ['#ffd086', '#9d4b37', '#d98244'])
    pillow(.817*w, .668*h, cushion, .23, ['#efa18a', '#743041', '#aa4747'])

    # Arching leaves with separate sunlit and shaded halves.
    px, py = .952*w, .664*h
    for i in range(11):
        tx, ty = px+rand(-.156*w, .095*w), py-rand(.095*h, .261*h)
        line([(px, py), ((tx+px)/2, ty+50), (tx, ty)], '#45675c', 3)
        for j in range(3):
            x, y = tx+(px-tx)*j*.17, ty+36*j
            dx, dy = (-1 if (i+j)%2 else 1)*rand(39, 93), rand(-53, 19)
            for s, c in [(1, '#174447'), (-1, rng.choice(['#376a5b', '#528467', '#286056']))]:
                poly([(x+dx*t, y+dy*t+(s*17-9)*sin(pi*t)) for t in
                      [k/18 for k in range(19)]] + [(x+dx*.5, y+dy*.5-9)], c)
            line([(x, y), (x+dx*.5, y+dy*.5-9), (x+dx, y+dy)], '#81965e')
    wash(px-63, py-18, px+64, py+106, ['#b77858', '#76463e', '#352537'], 20, True)
    box(px-68, py-20, px+68, py, 7, '#ac6850')

    # Brass lamp on a walnut side cabinet, with a pleated silk shade.
    lx, ly, base = .186*w, .405*h, .713*h
    a = min(.15*w, .152*h)
    rim = ly+a*.91
    wash(-15, base, lx+a*.98, h, ['#99553a', '#472733', '#25192c'], 9)
    box(-15, base, lx+a, base+14, 5, '#d08a50')
    box(15, base+30, lx+a-29, base+111, 6, '#522c2a')
    oval(lx-24, base+68, 11, 9, '#c38748')
    oval(lx, base, a*.51, 14, '#311f29')
    oval(lx, base-6, a*.47, 13, '#ae6532')
    oval(lx, base-10, a*.4, 10, '#ffc364')
    wash(lx-11, rim, lx+11, base-9, ['#77422a', '#ffcf77', '#91522b', '#422332'], 5, True)
    for y in (base-28, rim+36):
        oval(lx, y, 20, 13, '#95522d')
        oval(lx-5, y-4, 12, 6, '#ffcb68')
    line([(lx+a*.54, rim), (lx+a*.54, rim+75)], '#dc9e55', 2)
    oval(lx+a*.54, rim+77, 5, 9, '#ffcc75')
    oval(lx, ly, a*.59, 12, '#a35b33')
    for i in range(36):
        u, v = cos(i*pi/36), cos((i+1)*pi/36)
        def fold(t):
            return [(lx+.59*a*t, ly+8*(1-t*t)), (lx+a*t, rim+16*(1-t*t))]
        f = int(56*u*u)+13*(i%2)
        poly(fold(u)+fold(v)[::-1], (255, 213-f, 116-f))
        line(fold(u), (255, 240, 156, 125), 1.5)
    oval(lx, rim, a, 17, '#ffb452')
    oval(lx, rim, a-4, 13, '#fff3ae')
    if lit:
        glow(lx, rim, a*3.2, rim-.325*h, '#ff992d', .38)
        glow(lx, rim-38, a*1.48, a*1.25, '#fff8ae', .76)
        glow(lx, base, a*1.7, 60, '#ffad40', .49)

    # Oval coffee table with curved grain and reflected lamplight.
    cx, cy = .534*w, .874*h
    rx, ry = (.612 if tall else .442)*w, .122*h
    oval(cx, cy+57, rx, ry, '#221626')
    oval(cx, cy+35, rx, ry, '#58302b')
    oval(cx, cy+9, rx, ry, '#d5804d')
    wash(cx-rx, cy-ry, cx+rx, cy+ry, ['#a95533', '#c17645', '#86402f', '#4b2630'], ellipse=True)
    for _ in range(185):
        t = rand(-.98, .98)
        half = rx*(1-t*t)**.5
        x = cx+rand(-half, half)
        length = min(rand(28, 380), cx+half-x)
        line([(x+length*j/24, cy+t*ry+2*sin(j*.26)) for j in range(25)],
             rng.choice([(255, 195, 115, 39), (63, 23, 30, 45)]), rand(.6, 2))
    glow(.31*w, cy, rx*.63, ry*1.23, '#ffb950', .54)

    # Small fabric-covered stereo speaker with brass trim and top controls.
    x, y = .775*w, .858*h
    a = min(.129*w, .121*h)
    oval(x+17, y, a*1.21, a*.178, '#502a2b')
    wash(x-a, y-1.09*a, x+a, y, ['#eba668', '#a8603b', '#52282b'], 26)
    for i in (-1, 0, 1):
        oval(x+i*33, y-1.065*a, 11, 5, '#533434')
        oval(x+i*33, y-1.085*a, 10, 4, '#ffd089')
    box(x-a+5, y-a, x+a-5, y-6, 21, '#d79959')
    wash(x-a+9, y-a+4, x+a-9, y-10, ['#443338', '#201d29'], 18)
    for s in (-1, 1):
        oval(x+s*a*.48, y-.53*a, a*.368, a*.368, '#151621')
        oval(x+s*a*.48, y-.53*a, a*.29, a*.29, '#27242e')
        oval(x+s*a*.48, y-.53*a, a*.16, a*.16, '#151521')
    for j in range(int((a-29)/5)):
        for i in range(int((2*a-35)/5)):
            oval(x-a+18+i*5+2*(j%2), y-a+14+j*5, 1.1, 1.55, (243, 181, 120, 83))
    oval(x, y-.22*a, 3, 3, '#ffda84')

    def tea(x, y, r, side, colors):
        oval(x+r*.36, y+6, 1.69*r, .39*r, (53, 19, 25, 144))
        oval(x, y, 1.42*r, .41*r, colors[-1])
        oval(x, y-5, 1.42*r, .4*r, colors[0])
        oval(x, y-5, 1.25*r, .31*r, colors[1])
        oval(x, y-3, .92*r, .26*r, colors[-1])
        top = y-1.26*r
        handle = [(x+side*r*(.88+.55*sin(i*pi/32)), top+r*(.61-.36*cos(i*pi/32)))
                  for i in range(33)]
        line(handle, colors[-1], 14)
        line([(u, v-3) for u, v in handle], colors[1], 10)
        wash(x-r, top, x+r, y, colors, .37*r, True)
        wash(x-r, top, x+r, top+.4*r, colors, horizontal=True)
        oval(x, top, r, .28*r, colors[0])
        oval(x, top, r-5, .28*r-4, '#693221')
        oval(x, top+3, r-8, .28*r-8, '#b7551d')
        oval(x-r*.39, top+6, .28*r, 2, '#ffd17c')
        line([(x-.79*r, top+.32*r), (x-.79*r, y-.39*r)], (255, 249, 203, 121), 4)
        for j in range(3):
            for i in range(64):
                t = i/64
                u = x+r*((j-1)*.34+.16*sin(8*t+j)+.21*t)
                v = top-r*(.13+t*(1.63+.2*j))
                oval(u, v, 2+t*7, 4+t*6, (255, 241, 213, int(22*(1-t))))

    r = min(.066*w, .064*h)
    tea(.291*w if tall else .353*w, .873*h, r, -1,
        ['#fff0c1', '#ffd397', '#d28554', '#834239'])
    tea(.513*w, .914*h, r*1.05, 1, ['#fae3aa', '#90b5a4', '#508080', '#234254'])

    if not lit:
        # A cool exposure of the exact same drawing, including steam and grain.
        changed = ImageChops.difference(im, window)
        red, green, blue = changed.split()
        mask = ImageChops.lighter(red, ImageChops.lighter(green, blue)).point(lambda n: min(255, n*24))
        if closed:
            # No exposed glass: the night view must not modulate the fabric.
            mask.paste(255, (0, 0, 2*w, round(2*sill)))
        cool = im.convert('L').convert('RGB').convert('RGB', (
            .32, 0, 0, 3, 0, .46, 0, 9, 0, 0, .67, 21))
        im = Image.composite(Image.blend(cool, im, .13), im, mask)
    im = im.resize((w, h), Image.Resampling.LANCZOS)
    grain = Image.frombytes('L', (w, h), rng.randbytes(w*h)).point(lambda v: 128+(v-128)*.046)
    return ImageChops.add(im, grain.convert('RGB'), offset=-128)
