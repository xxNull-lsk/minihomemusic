"""A silent, in-place Pillow overlay. Time is in seconds, not frames."""

from math import cos, floor, hypot, pi, sin

from PIL import Image, ImageDraw


INK = '#15121b'
SUIT = '#201a23'
SILK = '#301b28'
FOLD = '#482431'
SKIN = '#392127'
COPPER = '#b96744'
GOLD = '#ffcb86'


def _ease(x):
    x = min(1., max(0., x))
    return x*x*(3-2*x)


def _mix(a, b, u):
    return a[0]+(b[0]-a[0])*u, a[1]+(b[1]-a[1])*u


def _travel(beat):
    # Long step, side step, close; reverse on the next bar.
    positions = (0, 29, 42, 42, 11, -9, -9, -38, -45, -45, -14, 0, 0)
    i = floor(beat) % 12
    return positions[i]+(positions[i+1]-positions[i])*_ease(beat % 1)


def draw_couple(im, t, invite=0.):
    """Paint around (640, 565) without touching pixels outside the dancers."""
    t = max(0., t)
    close = _ease((t-1.42)/1.58)*(1-_ease(invite))
    beat = max(0., t-3)*1.45
    phase = beat*pi/3
    sway = sin(phase)
    turn = sin(phase*.5)
    rise = 5*(1-cos(2*phase))
    bow = sin(pi*_ease(t/1.65))
    cx = 640+_travel(beat)
    half = int(142+60*(1-close)+48*_ease(invite))
    left = round(cx)-half
    layer = Image.new('RGBA', (4*half, 760))
    pen = ImageDraw.Draw(layer)

    def paint(points, color, width=0, smooth=False):
        if smooth:
            pts = points if width else points+[points[0]]
            points = [p for a, b in zip(pts, pts[1:])
                      for p in (_mix(a, b, .22), _mix(a, b, .78))]
            if width:
                points = [pts[0], *points, pts[-1]]
        xy = [(round(2*(x-left)), round(2*(y+370))) for x, y in points]
        if width:
            pen.line(xy, color, round(2*width), joint='curve')
        else:
            pen.polygon(xy, color)

    def oval(p, rx, ry, color):
        x, y = p[0]-left, p[1]+370
        pen.ellipse((2*(x-rx), 2*(y-ry), 2*(x+rx), 2*(y+ry)), color)

    def limb(a, b, r, s, color, rim=None):
        dx, dy = b[0]-a[0], b[1]-a[1]
        length = max(1, hypot(dx, dy))
        nx, ny = dy/length, -dx/length
        if ny > 0:
            nx, ny = -nx, -ny
        edge = [(a[0]+nx*r, a[1]+ny*r), (b[0]+nx*s, b[1]+ny*s)]
        paint(edge+[(b[0]-nx*s, b[1]-ny*s), (a[0]-nx*r, a[1]-ny*r)], color)
        oval(a, r, r, color)
        oval(b, s, s, color)
        if rim:
            paint(edge, rim, 1)

    # Local coordinates face the partner. Shear above the hips for a gentle lean.
    def pose(side):
        x = cx-side*(102-72*close+3*turn)
        lean = side*(.105*bow-.032*close)+.068*sway
        def point(u, v):
            h = max(0, -v-155)
            return x+side*u+lean*h, v-rise+bow*h*.034
        return point

    man, woman = pose(1), pose(-1)
    hold = (cx-close*(77+19*turn)+9*sway, -197-close*67-rise+7*sway)
    offer = _mix(man(40, -166), hold, _ease(t/1.08))
    accept = _mix(woman(31, -157), hold, _ease((t-.52)/.9))
    offer = _mix(offer, man(40, -166), _ease(invite))
    accept = _mix(accept, woman(31, -157), _ease(invite))

    def arm(root, elbow, hand, lady, front):
        cloth = (FOLD if lady else SUIT) if front else INK
        rim = COPPER if front else None
        limb(root, elbow, 11 if lady else 14, 8 if lady else 11, cloth, rim)
        cuff = _mix(elbow, hand, .42 if lady else .82)
        limb(elbow, cuff, 8 if lady else 11, 7 if lady else 9, cloth, rim)
        limb(cuff, hand, 6, 4, SKIN, rim)
        if not lady:
            limb(cuff, _mix(cuff, hand, .25), 7, 7, '#906451')
        oval(hand, 8, 5, SKIN)

    arm(man(14, -266), _mix(man(1, -214), woman(36, -213), close),
        _mix(man(8, -161), woman(-14, -199), close), False, False)
    arm(woman(13, -253), _mix(woman(38, -202), (cx+3, -211-rise), close),
        accept, True, False)

    def legs(p, side):
        for foot in (-1, 1):
            # Each foot holds its landing point through the other foot's swing.
            offset = int(foot == side)
            start = floor((beat-offset)/2)*2+offset
            progress = _ease(beat-start)
            stride = _travel(max(0, start-1))
            stride += (_travel(start+1)-stride)*progress
            lift = 9*sin(pi*progress)
            x = p(foot*11, 0)[0]+stride-_travel(beat)
            y = -lift-(3 if foot < 0 else 0)
            hip = p(foot*10, -151)
            knee = ((hip[0]+x)/2+side*(6+lift), -79-rise*.5-lift)
            ankle = (x, y-13)
            lady = side < 0
            color = (SKIN if lady else SUIT) if foot > 0 else INK
            limb(hip, knee, 17, 10 if lady else 14, color)
            limb(knee, ankle, 10 if lady else 14, 5 if lady else 11, color,
                 COPPER if foot > 0 else None)
            shoe = [(-8,-16),(2,-9),(15,-7),(23,-4),(22,0),(7,0),(-4,-6),
                    (-5,0),(-8,0)] if lady else [(-11,-15),(8,-15),(14,-9),
                    (26,-6),(27,0),(-11,0)]
            paint([(x+side*u, y+v) for u, v in shoe], INK)
            paint([(x+side*u, y+v) for u, v in shoe[1:4]], COPPER, 1)

    def body(p, lady):
        def shape(color, coords, width=0, smooth=True):
            paint([p(u, v) for u, v in coords], color, width, smooth)

        if lady:
            drift = 17*sin(phase-.4)+10*turn
            hem = [(u+drift, -41+6*cos(u*.16)+.0028*u*u+u*sway*.09)
                   for u in range(63, -73, -3)]
            shape(SILK, [(-21,-202),(21,-202),(32,-134),(42+drift,-82),
                         *hem,(-47+drift,-89),(-31,-149)])
            for i in (5, 16, 29, 40):
                u, v = hem[i]
                shape(FOLD, [(u, v-1),(u*.32,-181),(u*.66,-95),(u-10,v-3)])
                shape('#743a38', [(u*.52,-132),(u*.74,-78),(u,v-1)], 1)
            shape(COPPER, hem, 1.5)
            shape(GOLD, [(-23,-194),(-32,-142),(-48+drift,-88),hem[-1]], 1.5)
            shape(SILK, [(-24,-192),(-18,-211),(-31,-252),(-19,-266),(9,-268),
                         (32,-244),(23,-219),(19,-200),(25,-185)])
            shape('#8d4936', [(-22,-200),(2,-195),(21,-201)], 2)
        else:
            shape(SUIT, [(-33,-136),(-26,-208),(-35,-261),(-23,-278),(9,-286),
                         (28,-264),(33,-212),(29,-143),(7,-150),(-4,-141)])
            shape(INK, [(-25,-265),(-11,-213),(-19,-155),(-32,-140)])
            shape('#956854', [(-6,-281),(16,-280),(21,-228)], smooth=False)
            shape(INK, [(1,-274),(10,-276),(19,-238)], smooth=False)
            shape('#402932', [(-10,-282),(-19,-258),(-8,-257),(-14,-250),
                              (21,-220)], smooth=False)
            shape(COPPER, [(-10,-281),(-19,-258),(-8,-257),(-14,-250),(14,-227)], 1)
            shape(GOLD, [(-31,-139),(-27,-206),(-34,-262),(-22,-276),(-10,-280)], 1.5)
            for v in (-207, -188):
                oval(p(21, v), 1.4, 1.4, COPPER)

        # Profile, swept silver temples and a low chignon.
        d = 17 if lady else 0
        def head(color, coords, width=0):
            shape(color, [(u,v+d) for u,v in coords], width)
        head(SKIN, [(-13,-310),(8,-302),(10,-284),(18,-275),(-16,-274)])
        profile = [(15,-330),(21,-322),(20,-315),(26,-307),(21,-306),
                   (21,-302),(19,-301),(20,-296),(16,-292),(5,-293),
                   (-12,-301),(-20,-318),(-12,-332)]
        head(SKIN, profile)
        head(GOLD, profile[:10], 1)
        if lady:
            oval(p(-21,-286), 11, 11, INK)
            head(GOLD, [(-21,-314),(-31,-312),(-33,-302),(-28,-295)], 1.5)
        hair = [(-14,-296),(-24,-308),(-25,-326),(-17,-337),(-4,-342),
                (11,-341),(22,-334),(18,-326),(10,-329),(2,-317),(-7,-312),(-7,-302)]
        head(INK, hair)
        head(GOLD, hair[:8], 2)
        head('#896155', [(-22,-315),(-18,-328),(-7,-335),(11,-337),
                         (-4,-332),(-14,-323),(-16,-308)])
        head(COPPER, [(-19,-312),(-8,-318),(3,-328)], 1)
        oval(p(-6,-307+d), 4, 6, SKIN)
        if lady:
            oval(p(-6,-283), 2, 2.8, GOLD)
            shape(GOLD, [(-12,-265),(6,-249),(17,-248),(20,-255)], 1.5)
        else:
            head('#d29767', [(-5,-314),(13,-316),(22,-315),(20,-309),(14,-309),(12,-315)], 1)

    legs(man, 1)
    body(man, False)
    legs(woman, -1)
    body(woman, True)
    reach = _ease(invite-1)
    elbow = _mix(woman(-31,-202), (cx+19,-228-rise), close)
    hand = _mix(woman(-19,-153), man(-4,-269), close)
    arm(woman(-12,-251), _mix(elbow, woman(-62,-218), reach),
        _mix(hand, woman(-120,-235), reach), True, True)
    arm(man(-15,-263), _mix(man(29,-214), man(-50-14*turn,-217), close),
        offer, False, True)
    oval(accept, 8, 4, '#63362e')
    paint([(accept[0]-7, accept[1]-2), (accept[0], accept[1]-5),
           (accept[0]+7, accept[1]-2)], GOLD, 1.5, True)
    tile = layer.resize((2*half, 380), Image.Resampling.BOX)
    if im.mode == 'RGBA':
        im.alpha_composite(tile, (left, 195))
    else:
        im.paste(tile, (left, 195), tile)
