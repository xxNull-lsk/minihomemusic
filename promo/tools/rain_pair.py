"""Two listeners leaning together by the living-room speaker."""

from functools import lru_cache
from io import BytesIO
from math import cos, radians, sin
import subprocess

from PIL import Image, ImageDraw


def pair() -> Image.Image:
    return _listeners(None)


def refined_pair(expression='blink') -> Image.Image:
    """Four pixels per logical unit, with the original 480 x 400 framing."""
    return _listeners(expression)


def _listeners(expression, classic=False):
    scale = 4
    art = Image.new('RGBA', (480 * scale, 400 * scale))
    draw = ImageDraw.Draw(art)
    ink, skin, rose = '#55333b', '#ffdbb9', '#ec9c80'
    blue, dark, mint = '#489da6', '#285669', '#8ad3ca'
    apricot, rust, cream = '#ffcb88', '#ae5950', '#fff1cb'
    hair, chestnut = '#492c37', '#804345'
    ox = oy = angle = 0

    def point(x, y):
        return (round(scale * (ox + x*cos(angle) - y*sin(angle))),
                round(scale * (oy + x*sin(angle) + y*cos(angle))))

    def path(fill, stroke, width, x, y, *curves):
        # Each group of six numbers is a cubic Bezier segment.
        pts = [point(x, y)]
        for i in range(0, len(curves), 6):
            a, b, c, d, e, f = curves[i:i+6]
            for j in range(1, 25):
                t = j / 24
                u = 1 - t
                pts.append(point(u**3*x + 3*u*u*t*a + 3*u*t*t*c + t**3*e,
                                 u**3*y + 3*u*u*t*b + 3*u*t*t*d + t**3*f))
            x, y = e, f
        if fill:
            draw.polygon(pts, fill)
            pts.append(pts[0])
        if stroke:
            draw.line(pts, stroke, round(scale*width), joint='curve')

    def line(color, width, *coords):
        path(None, color, width, *coords)

    def dot(x, y, r, color, ry=None):
        x, y = point(x, y)
        h = (ry or r) * scale
        w = r * scale
        draw.ellipse((x-w, y-h, x+w, y+h), color)

    # Long hair behind the shoulders, and his arm around her.
    path(chestnut, hair, 3, 224,119, 220,23,353,12,377,109,
         393,178,448,187,426,249, 441,239,440,231,440,230,
         449,300,378,310,311,270, 245,284,198,222,224,119)
    line('#b76250', 4, 376,159, 391,199,433,205,417,252)
    if expression is not None and not classic:
        for i in range(4):
            line('#603139', 2, 371-i*6,151, 386-i*7,203,445-i*9,205,411-i*7,269)
            line('#cf8160', 1, 379-i*6,176, 392-i*7,201,420-i*8,216,420-i*8,236)
    path(blue, dark, 3, 157,174, 245,158,371,170,403,226,
         433,269,399,317,352,305, 259,292,183,236,157,174)
    path(skin, ink, 2, 128,137, 134,169,116,175,104,181,
         155,233,200,195,206,182, 180,171,182,154,184,139)
    path(rose, None, 0, 126,164, 151,194,176,178,187,170,
         181,163,183,152,183,145, 161,144,139,145,126,164)

    # Sweater yoke, ribbed collar and stranded knit.
    path(blue, dark, 3, 119,168, 139,191,174,194,190,172,
         255,189,259,227,264,344, 225,375,93,371,54,339,
         40,298,23,224,69,193, 81,184,103,179,119,168)
    path('#31798a', None, 0, 83,224, 105,271,130,306,211,301,
         239,300,216,248,226,207, 258,239,249,294,255,338,
         168,363,94,347,74,331)
    line(dark, 14, 111,175, 129,202,176,207,197,178)
    line(mint, 9, 111,174, 129,201,176,206,197,177)
    for i in range(12):
        t = i/11
        x, y = 114+80*t, 177+78*t*(1-t)+3*t
        line(dark, 1.6, x,y-4, x,y-2,x,y,x+7*t-4,y+5)
    for y in (215, 243):
        line(mint, 3, 80,y, 122,y+14,183,y+16,232,y+2)
    for i in range(7):
        x = 95+20*i
        y = 240-((x-155)/20)**2*.6
        draw.polygon([point(x+a,y+b) for a,b in ((-8,0),(0,-9),(8,0),(0,9))], cream)
        dot(x,y,3,blue)
        dot(x+10,y-7,1.6,mint)
        dot(x+10,y+7,1.6,mint)
    for x in range(103,218,14):
        line('#61b6b9', 2, x,262, x-2,273,x+6,280,x+3,295)
    if expression is not None and not classic:
        for x in range(96,218,7):
            y = 206 - (x-155)**2/660
            for dx in (-2,2):
                line('#a0e2d5', 1, x,y+4, x,y+2,x+dx,y+2,x+dx,y)
        for x in range(95,216,20):
            y = 240-((x-155)/20)**2*.6
            for dx,dy in ((4,0),(-4,0),(0,5),(0,-5)):
                line('#cf7856', 1, x,y, x,y,x+dx,y+dy,x+dx,y+dy)
            dot(x,y,1.5,cream)
        for x in range(100,211,7):
            for y in range(266,281,6):
                line('#85cecb', 1, x,y, x+2,y+5,x+2,y+5,x+4,y)

    # Seated silhouette. The lower legs continue beyond the crop.
    path('#37435c','#292a41',3, 42,412, 29,362,49,297,100,308,
         127,311,143,324,155,347, 176,293,240,302,267,335,
         284,359,280,389,280,412)
    line('#232c45', 4, 155,346, 161,364,158,381,159,405)
    for x in (61,177):
        line('#57617a', 5, x,349, x+13,328,x+39,328,x+59,342)
    path(skin, ink, 2, 275,168, 290,188,270,204,258,210,
         281,263,331,244,346,202, 319,200,317,183,319,165)
    path(apricot,rust,3, 270,199, 282,222,313,227,333,197,
         393,207,406,265,388,309, 399,338,434,363,432,411,
         357,414,263,410,193,413, 176,363,192,336,231,317,
         219,294,205,271,220,236, 228,219,246,211,270,199)
    path('#ef9966',None,0, 226,284, 275,316,348,297,363,237,
         384,301,378,302,387,320, 329,305,256,322,205,342,
         214,330,228,323,236,317)
    line(rust, 2, 227,313, 258,303,310,313,358,308)
    for x in (229,267,310,350):
        line('#eda064', 6, x,335, x-18,351,x-23,382,x-19,409)
        line('#ffe0a6', 4, x+6,338, x-10,359,x-12,382,x-9,410)
    path(cream,rust,2, 270,198, 245,204,240,227,252,238,
         269,252,285,238,296,224, 321,255,354,235,345,206,
         344,202,336,200,333,196, 319,221,287,226,270,198)
    for y in (239,259,279):
        dot(295,y,4,rust)
        dot(294,y-1,2.4,cream)

    # Folded sleeves and hands resting one on top of the other.
    path(blue,dark,3, 69,193, 29,205,12,294,42,317,
         64,337,129,331,173,324, 171,314,169,296,166,287,
         135,284,109,282,87,278, 99,236,98,214,69,193)
    path('#31798a',None,0, 32,288, 45,323,101,319,162,309,
         168,315,168,320,166,323, 79,335,36,329,32,288)
    line(dark,2, 61,285, 72,278,80,277,89,278)
    line(mint,4, 43,256, 45,232,57,216,63,212)
    path(skin,ink,2.4, 157,293, 178,296,189,281,210,289,
         232,295,251,314,242,322, 237,329,225,323,221,325,
         203,333,178,317,158,318)
    line(rose,2, 205,313, 215,314,222,323,228,324)
    path(mint,dark,2, 143,285, 154,283,162,284,167,285,
         176,299,176,313,173,326, 163,328,154,330,148,329,
         152,315,151,296,143,285)
    for y in range(290,328,6):
        line('#388593',1.6, 152,y, 157,y,162,y,169,y-1)
    path('#ffe0bf',ink,2, 275,292, 263,292,248,278,228,280,
         215,280,196,293,197,301, 198,305,202,305,206,304,
         206,311,211,312,216,309, 219,317,227,311,233,309,
         242,305,258,316,276,315)
    for x in (206,216):
        line(rose,1.6,x,305+(x-206)*.4, x+4,300,x+9,298,x+16,296)
    path(apricot,rust,2.6, 351,211, 391,202,424,294,391,315,
         358,337,298,322,265,320, 258,307,261,292,269,283,
         302,285,328,285,347,277, 335,249,329,223,351,211)
    line('#ed9869',7, 287,315, 345,327,398,320,400,286)
    line(rust,2, 346,278, 355,274,365,277,373,281)
    line(cream,12, 277,285, 271,296,272,310,275,320)
    line(rust,1.6, 285,285, 279,296,280,310,283,321)
    for x,y in ((358,233),(377,257),(362,302),(316,300),(242,262),(262,277)):
        for dx,dy in ((0,-3),(3,0),(0,3),(-3,0)):
            dot(x+dx,y+dy,2.4,cream)
        dot(x,y,1.8,rust)

    if expression is not None:
        # Cable-knit sleeve, scalloped lace, running stitches and skirt pleats.
        for y in range(218,276,8):
            x = 70 - (y-218)*.29
            for dx in (0,15):
                line('#31798a', 3, x+dx,y, x+dx+10,y+5,x+dx-10,y+4,x+dx-2,y+8)
                line('#83d1cc', 1.5, x+dx-1,y, x+dx+9,y+5,x+dx-11,y+4,x+dx-3,y+8)
        for x in range(53,144,6):
            y = 310 - (x-105)**2/270
            line(mint, 1.2, x,y, x,y-2,x+3,y-3,x+4,y-5)
        for y in range(289,320,5):
            dot(274+(y-303)**2/85,y,2,cream)
            dot(274+(y-303)**2/85,y,.8,'#da8561')
        for x in (267,323):
            for i in range(7):
                a = radians(28+i*20)
                dot(x+17*cos(a),219+18*sin(a),1.2,'#df9d70')
        for x in (229,267,310,350):
            for y in range(341,400,6):
                u = x+13-16*sin((y-338)/40)
                line('#d78256', .85, u,y, u,y+1,u-1,y+2,u-1,y+3)
        for x,y in ((336,259),(311,267),(254,251),(381,286),(327,310),(296,295)):
            path('#ac945e',None,0,x,y, x-6,y-1,x-5,y-6,x-5,y-6, x,y-5,x,y-1,x,y)
            path('#fff1cb',None,0,x,y, x+1,y-6,x+6,y-5,x+6,y-5, x+5,y,x+1,y,x,y)
        for woman,x,y,tilt in ((False,145,102,-8),(True,309,124,11)):
            portrait = head(woman, expression).resize((800,800), Image.Resampling.LANCZOS)
            portrait = portrait.rotate(tilt, Image.Resampling.BICUBIC, expand=True)
            art.alpha_composite(portrait, (x*scale-portrait.width//2, y*scale-portrait.height//2))
        return art

    # Faces in tilted local frames; both listeners turn slightly inward.
    for woman in (False, True):
        ox, oy, angle = (300,125,radians(-19)) if woman else (155,96,radians(10))
        side = 1 if woman else -1
        face = '#ffe1c1' if woman else skin
        if woman:
            path(chestnut,hair,3, -73,24, -98,-72,-22,-99,32,-75,
                 103,-52,85,33,78,79, 63,107,46,87,38,53)
        else:
            dot(-4,-9,80,'#332a39',70)
        dot(68*side,22,17,ink,20)
        dot(68*side,22,14,face,17)
        dot(71*side,23,7,rose,9)
        path(face,ink,2.6, -68,3, -68,-76,63,-82,68,-7,
             73,42,45,73,0,76, -41,73,-71,48,-68,3)
        if woman:
            path(chestnut,hair,2.5, -71,23, -78,-37,-61,-78,0,-69,
                 45,-72,78,-47,69,14, 45,9,23,-12,11,-42,
                 6,-18,-9,-8,-26,-4, -18,-11,-15,-18,-14,-24,
                 -29,-6,-58,-4,-71,23)
            line('#bd7154',4, -61,-23, -54,-45,-31,-54,-21,-55)
            line('#aa5c4c',3, 24,-53, 38,-34,44,-20,61,-12)
            for x in (49,57):
                line('#ffd389',4,x,-12,x+6,-14,x+12,-19,x+15,-24)
        else:
            path('#382d3d','#2b2432',3, -72,13, -91,-17,-89,-44,-63,-61,
                 -73,-63,-77,-57,-82,-56, -72,-74,-50,-77,-36,-74,
                 -41,-79,-48,-80,-49,-81, -31,-87,-17,-83,-7,-80,
                 43,-95,82,-57,78,-15, 84,-5,79,5,71,16,
                 62,-8,50,-7,42,-39, 29,-19,7,-9,-10,-10,
                 0,-16,6,-25,7,-30, -10,-14,-24,-9,-40,-8,
                 -35,-14,-32,-20,-33,-25, -47,-15,-54,5,-58,22)
            line('#654757',5,-67,-32,-48,-58,-16,-48,3,-68)
            line('#554052',3,-45,-30,-19,-44,4,-43,15,-64)
            line('#654757',4,30,-64,45,-62,56,-48,59,-40)
        mid = -8*side
        for s in (-1,1):
            x = mid+s*26
            if classic and woman:
                dot(x+5*s,33,15,'#ffab98',8)
                dot(x+5*s-6,30,2.4,'#fff0d6',1.5)
            elif classic:
                dot(x+5*s,33,11,'#f5b393',5)
            else:
                dot(x+5*s,33,13,'#ffb194',7)
            for k in (-5,0,5):
                line('#ef8a79',1.3,x+5*s+k,35,x+5*s+k,34,x+5*s+k+2,32,x+5*s+k+2,31)
            if classic and not woman:
                line('#332a39',4.2,x-14*s,6,x-6*s,5,x+6*s,-1,x+14*s,2)
                line('#332a39',3.4,x-13,18,x-7,24,x+6,24,x+13,17)
            else:
                line(ink,2.7 if woman else 4,x-10,5,x-6,1,x+4,0,x+10,4)
                line('#3f2833',3.6,x-11,19,x-7,26,x+6,26,x+11,18)
            if woman:
                line(ink,2,x+s*8,21,x+s*11,21,x+s*14,19,x+s*15,16)
                if classic:
                    line(ink,2,x+s*10,20,x+s*12,21,x+s*15,21,x+s*16,20)
        line('#d78269',2,mid,26,mid-4*side,31,mid-5*side,33,mid,34)
        line('#8d4344',2.8,mid-11,44,mid-6,52,mid+6,52,mid+12,44)
        dot(mid,54,4,'#ffb194',1.6)
        if woman:
            dot(66,41,4.4,'#ffc658')
            dot(66,46,4,cream)

    return art if classic else art.resize((480,400), Image.Resampling.LANCZOS)


def head(woman: bool, expression: str = 'smile') -> Image.Image:
    """Isolated portrait; keep the cached master independent of caller edits."""
    return _portrait(woman, expression).copy()


def classic_pair():
    return _listeners(None,classic=True)


def _classic_eye(woman, expression, far):
    x = 138 if far else 76
    scale = .94 if far else -1
    y = (115 if woman else 107) + (5 if expression=='down' else 0)
    if expression=='worry':
        brow='M-11 -29 Q-6 -23 12 -22'
    elif woman:
        brow='M-11 -22 Q1 -29 12 -23'
    else:
        brow='M-15 -15 L6 -21 Q12 -22 17 -18'
    ink='#482830' if woman else '#292536'
    eye = f'''<g transform="translate({x} {y}) scale({scale} 1)">
    <path d="{brow}" fill="none" stroke="{ink}" stroke-width="{2.6 if woman else 4.5}"/>'''
    if expression=='blink':
        eye += f'<path d="M-12 0 Q1 11 14 -1" fill="none" stroke="{ink}" stroke-width="3.8"/>'
        if woman:
            eye += '<path d="M10 2 L16 4 M13 -1 L18 0" stroke="#482830" stroke-width="2.3"/>'
    else:
        down = expression=='down'
        if woman:
            lid = 'M-14 3 Q-12 -14 1 -14 Q11 -14 14 -4'
            shape = lid+' Q15 14 0 14 Q-11 14 -14 3Z'
        else:
            lid = 'M-16 1 Q-5 -11 14 -8 L17 -10'
            shape = lid+' Q12 13 -3 10 Q-12 8 -16 1Z'
        eye += f'''<g transform="scale(1 {0.94 if down else 1})">
        <clipPath id="c{x}"><path d="{shape}"/></clipPath>
        <path d="{shape}" fill="#fffdf5"/>
        <g clip-path="url(#c{x})"><g transform="translate({1 if far else -1} {3 if down else 0})">
          <ellipse rx="{11.8 if woman else 8.6}" ry="{15 if woman else 11}" fill="{ink}"/>
          <ellipse cy="4" rx="{9 if woman else 6.7}" ry="{9 if woman else 6}" fill="{'#b76b39' if woman else '#477480'}"/>
          <ellipse cy="-2" rx="{7 if woman else 5.5}" ry="{10 if woman else 7}" fill="{ink}"/>
          <circle cx="{-4 if far else 4}" cy="{-6 if woman else -3}" r="{3.9 if woman else 2.4}" fill="white"/>
          <circle cx="{4 if far else -4}" cy="{6 if woman else 3}" r="{1.8 if woman else 1.1}" fill="#fff7de"/>
        </g></g><path d="{lid}" stroke="{ink}" stroke-width="3.4" fill="none"/>
        </g>'''
        if woman:
            eye += '<path d="M10 -10 Q15 -10 17 -14 M13 -6 L18 -8" fill="none" stroke="#482830" stroke-width="2.4"/>'
    return eye+'</g>'


@lru_cache(maxsize=10)
def classic_head(woman, expression='smile'):
    """Flat, warm shapes echo the original character art, even at phone size."""
    if woman:
        face='M33 95 Q30 34 104 33 Q175 37 170 113 C174 157 143 179 105 179 C62 179 31 156 33 95Z'
        hair='''<path fill="#804345" stroke="#492c37" stroke-width="3" d="M28 119 C9 47 44 10 99 10 C155 7 186 46 176 104 Q172 125 181 148 Q164 144 162 106 Q157 88 146 72 Q149 82 153 89 Q133 84 120 58 Q121 76 129 84 Q102 82 97 55 Q94 80 66 90 Q75 78 75 69 Q66 86 47 94 Q45 115 49 136 Q33 129 33 104Z"/>
        <path fill="#a95e4e" d="M34 79 Q40 22 99 21 Q53 33 34 79 M115 20 Q155 22 165 66 Q149 31 115 20"/>
        <path fill="none" stroke="#ffd36d" stroke-width="5" d="M32 79 L52 64 M35 89 L54 75"/>
        <circle cx="28" cy="142" r="4.5" fill="#ffda74"/>'''
        tint='#ff9387'
        cheeks='''<ellipse cx="60" cy="137" rx="15" ry="8"/><ellipse cx="151" cy="137" rx="13" ry="8"/>'''
        nose='M106 133 Q108 135 111 134'
        smile='M98 149 Q107 158 117 148'
    else:
        face='M39 99 C38 35 73 25 113 31 Q167 38 166 100 L163 128 Q161 142 151 152 L122 175 Q111 184 100 179 L66 158 Q46 146 40 122Z'
        hair='''<path fill="#302b3e" stroke="#231f30" stroke-width="3" d="M32 121 Q16 96 24 68 L17 74 Q17 51 39 34 L29 37 Q43 19 75 18 Q61 12 51 14 Q69 4 102 13 Q133 3 152 26 Q172 31 178 63 L170 56 Q179 75 165 107 Q159 77 140 57 Q144 71 154 78 Q132 73 122 45 C118 67 95 81 72 85 Q92 72 94 62 Q80 79 53 89 L48 118 L39 102Z"/>
        <path fill="#51475d" d="M28 65 Q44 22 106 23 Q59 31 28 65 M44 73 Q66 39 113 33 Q78 45 44 73 M129 25 Q154 25 166 58 Q148 37 129 25"/>
        <path stroke="#211f30" stroke-width="2.6" fill="none" d="M115 46 Q108 71 85 81 M135 47 Q146 70 164 76"/>'''
        tint='#f7aa8a'
        cheeks='<ellipse cx="61" cy="126" rx="11" ry="4"/><ellipse cx="149" cy="126" rx="9" ry="4"/>'
        nose='M111 119 L116 129 L111 131'
        smile='M98 146 Q111 152 124 142'
    mouth = {'sing':'<path d="M96 145 Q109 149 122 144 Q113 169 96 145" fill="#a54e50"/>',
             'worry':'<path d="M101 152 Q108 146 115 151"/>',
             'down':'<path d="M101 151 Q109 155 118 150"/>'}.get(expression,f'<path d="{smile}"/>')
    svg=f'''<svg xmlns="http://www.w3.org/2000/svg" width="640" height="640" viewBox="0 0 200 200">
      <g stroke-linecap="round" stroke-linejoin="round">
      <ellipse cx="92" cy="83" rx="71" ry="75" fill="{'#804345' if woman else '#302b3e'}"/>
      <ellipse cx="34" cy="117" rx="14" ry="19" fill="#ffcfac" stroke="#55333b" stroke-width="3"/>
      <ellipse cx="34" cy="118" rx="6" ry="9" fill="#ed9983"/>
      <path d="{face}" fill="{'#ffe5cf' if woman else '#ffdbb9'}" stroke="#55333b" stroke-width="3"/>
      <g fill="{tint}" opacity=".65">{cheeks}</g>
      {_classic_eye(woman,expression,False)}{_classic_eye(woman,expression,True)}
      <path d="{nose}" stroke="#d7856d" stroke-width="2" fill="none"/>
      <g stroke="#8d4344" stroke-width="2.9" fill="none">{mouth}</g>{hair}</g></svg>'''
    png=subprocess.run(['rsvg-convert'],input=svg.encode(),stdout=subprocess.PIPE,check=True)
    img=Image.open(BytesIO(png.stdout)).convert('RGBA')
    return img.transpose(Image.Transpose.FLIP_LEFT_RIGHT) if woman else img


def _eye(woman, expression, far):
    # Draw from the inner corner towards the temple in each local eye frame.
    scale = .87 if far else -1
    x = 136 if far else 79
    brow = ('M-14 -24 Q0 -17 14 -18 Q2 -14 -12 -20Z' if expression == 'worry'
            else 'M-14 -17 Q-4 -25 16 -19 Q1 -21 -12 -15Z')
    parts = [f'<g transform="translate({x} 106) scale({scale} 1)">',
             f'<path d="{brow}" fill="#63393a" stroke="#63393a" stroke-width="{.4 if woman else 1.4}"/>']
    if expression == 'blink':
        parts.append('''<path fill="#4a2a34" d="M-14 1Q1 10 16 -2Q5 13 -14 1"/>
            <path fill="none" stroke="#d78a77" d="M-10 7Q-4 10 2 9"/>''')
    else:
        down = expression == 'down'
        lid = ('M-14 3Q0 0 15 1' if down else
               'M-14 2Q-4 -8 6 -6Q12 -5 15 -2' if woman else
               'M-14 2Q-4 -6 6 -5L15 -3')
        eye = lid + ('Q4 14 -14 3Z' if woman else 'Q6 13 -14 3Z')
        iris = 'amber' if woman else 'sea'
        parts.append(f'''<clipPath id="eye{x}"><path d="{eye}"/></clipPath>
          <path d="{eye}" fill="#fffdf5"/>
          <g clip-path="url(#eye{x})">
            <g transform="translate({2 if far else -3} {5 if down else 0})">
              <ellipse rx="7.6" ry="9" fill="url(#{iris})" stroke="#3b2530" stroke-width="1.3"/>
              <ellipse rx="3.8" ry="5.6" cy="-1" fill="#291f2c"/>
              <path d="M-5 4Q0 9 5 4Q1 11 -5 4" fill="#ffdf9a"/>
              <circle cx="{3 if not far else -3}" cy="-2" r="2.1" fill="white"/>
              <circle cx="{ -4 if not far else 4}" cy="3" r="1" fill="#fff9e7"/>
            </g>
          </g>
          <path d="{lid}" fill="none" stroke="#bc7466" transform="translate(0 -4) scale(.8 1)"/>
          <path d="{lid}l3 -2q-2 5 -6 6Q4 {'1' if down else '-9'} -14 {'4' if down else '3'}" fill="#362331"/>
          <path d="{lid}" fill="none" stroke="#392332" stroke-width="1.3"/>
          <path d="M2 8Q7 8 11 5" fill="none" stroke="#96554c"/>''')
    if woman:
        y = 2 if expression == 'down' else 0
        parts.append(f'<path transform="translate(0 {y})" d="M10 2Q16 1 19 -5Q18 1 13 3L17 2Q14 5 9 4Z" fill="#452432"/>')
    return ''.join(parts) + '</g>'


def _fringe(woman):
    if woman:
        outline = '''M29 123C11 56 41 5 102 5C162 5 190 51 171 122
          Q161 149 172 160Q155 157 160 110Q159 85 143 59Q147 76 154 86
          Q131 79 120 47Q121 69 132 78Q112 73 107 53Q105 67 111 77
          Q96 70 95 43Q82 76 49 90Q62 79 65 67Q46 84 47 116
          Q50 149 32 162Q44 142 38 115Q32 95 29 123Z'''
        locks = '''<path fill="#5b3039" d="M94 30Q79 67 43 84Q66 67 69 54Q46 72 39 92Q43 51 94 30
          M106 24Q141 28 158 72Q132 38 120 42L125 57Q115 37 106 24"/>
          <path fill="#b66249" d="M97 14Q46 18 37 69Q53 36 97 14M107 13Q154 24 164 72Q146 32 107 13"/>
          <path fill="none" stroke="#e99b68" stroke-width=".8" d="M87 26Q55 40 48 61M114 24Q137 39 141 56M103 32Q99 49 105 63M34 79Q27 46 64 21M167 86Q174 106 165 128"/>
          <path fill="none" stroke="#67343c" d="M92 39Q79 78 53 89M152 61Q170 82 164 115M41 84Q54 134 37 146M115 36Q122 80 139 81"/>'''
    else:
        outline = '''M34 125Q18 110 21 86L15 94Q14 64 31 45L17 49Q32 25 64 22
          L49 17Q67 10 84 14Q80 8 74 6Q93 5 101 12Q158 -3 176 50L168 44
          Q183 74 169 105L166 96L159 117Q161 75 136 48Q137 69 149 81
          Q128 74 124 54Q113 78 90 84Q99 75 101 65Q86 80 60 85L73 68
          Q51 81 48 111L42 100L39 127Z'''
        locks = '''<path fill="#272333" d="M23 70Q51 31 100 30Q66 41 48 65L56 52Q40 56 23 70
          M49 84Q75 55 113 40Q85 63 78 70L82 61ZM119 25Q157 28 167 78Q151 45 119 25"/>
          <path fill="#655468" d="M39 44Q56 24 96 24Q65 30 39 44M60 60Q74 37 114 33Q82 43 60 60M131 20Q153 23 162 44Q147 27 131 20"/>
          <path fill="none" stroke="#a27b78" stroke-width=".9" d="M25 67Q36 42 60 37M51 33Q75 20 85 21M67 71Q97 55 111 39M111 62Q122 50 123 34M136 30Q154 39 161 59"/>
          <path fill="none" stroke="#312635" d="M57 89Q83 77 94 57M114 12Q158 3 175 43M35 55Q13 78 19 102M135 43Q137 66 155 79"/>'''
    return f'''<path d="{outline}" transform="translate(0 3)" fill="#ad5246" opacity=".21"/>
      <path d="{outline}" fill="url(#hair)" stroke="#392432" stroke-width="2.2"/>
      {locks}
      <g fill="url(#shine)">
        <path d="M37 56Q61 25 96 26L84 30L90 30L68 38L73 32L58 43L59 39Z"/>
        <path d="M121 22Q154 28 163 58L154 45L155 50L144 37L148 38Z"/>
      </g>'''


@lru_cache(maxsize=10)
def _portrait(woman, expression):
    if expression not in ('smile', 'blink', 'down', 'sing', 'worry'):
        raise ValueError(f'Unknown expression: {expression}')
    base, light, shade = (('#804345','#c97852','#502b37') if woman else
                          ('#382f42','#736072','#242030'))
    jaw = ('Q161 151 117 180Q110 184 102 181Q59 164 46 127' if woman else
           'L152 151Q146 160 119 180Q113 184 102 180L66 157Q53 147 46 127')
    mouth = {
        'worry': '<path d="M101 150Q112 144 123 149"/>',
        'sing': '''<path fill="#852f40" d="M94 141Q110 147 129 139Q124 161 112 161Q102 161 94 141Z"/>
          <path stroke="none" fill="#ff8e86" d="M103 155Q112 149 121 155Q112 165 103 155"/>
          <path stroke="none" fill="#fff8e4" d="M97 143Q113 148 126 141L124 146Q112 150 99 147Z"/>''',
        'down': '<path d="M102 146Q112 150 122 145"/>',
    }.get(expression, '<path d="M96 143Q111 155 126 142"/>')
    petals = ''.join(f'<path transform="rotate({a})" d="M0 1C-11 -7 -5 -16 0 -12C5 -16 11 -7 0 1" fill="url(#petal)" stroke="#a85451" stroke-width=".8"/>'
                     for a in range(0,360,72))
    flower = f'''<g transform="translate(39 79) rotate(-23)">
      <path d="M-2 6Q-25 5 -18 -14Q-7 -10 -2 6M2 1Q0 -18 15 -22Q15 -4 2 1" fill="#518579" stroke="#47323a"/>
      <path d="M-8 9Q-19 20 -9 29M-4 8Q-12 21 -4 25" stroke="#ffe2a2" stroke-width="2" fill="none"/>
      {petals}<circle r="4" fill="#ffc355" stroke="#b96442"/><circle cx="-1" cy="-1" r="1.6" fill="#fff5bc"/>
      <g transform="translate(17 -8) scale(.58)">{petals}<circle r="4" fill="#ffbc58"/></g>
    </g><path d="M31 130L31 142" stroke="#aa5e42" stroke-width="2"/>
    <circle cx="31" cy="131" r="3" fill="#ffcb58"/><circle cx="31" cy="142" r="4" fill="#fff3d4" stroke="#ba744a"/>''' if woman else ''
    cheeks = ''.join(f'''<ellipse cx="{x}" cy="127" rx="{r}" ry="13" fill="url(#blush)"/>
      <path d="M{x-6} 128l2 -3m3 4l2 -3m3 3l2 -3" stroke="#e3796e" opacity=".67"/>
      <ellipse cx="{x-4}" cy="122" rx="2.4" ry="1" fill="#fff1dc"/>'''
      for x,r in ((69,23),(144,15)))
    svg = f'''<svg xmlns="http://www.w3.org/2000/svg" width="640" height="640" viewBox="0 0 200 200">
    <defs>
      <radialGradient id="skin" cx="60%" cy="59%" r="55%"><stop stop-color="#fff2db"/><stop offset=".72" stop-color="{'#ffe1c1' if woman else '#ffdbb9'}"/><stop offset="1" stop-color="#e89779"/></radialGradient>
      <radialGradient id="blush"><stop stop-color="#ff8379" stop-opacity=".72"/><stop offset="1" stop-color="#ff8379" stop-opacity="0"/></radialGradient>
      <radialGradient id="hair" cx="45%" cy="22%" r="66%"><stop stop-color="{light}"/><stop offset=".62" stop-color="{base}"/><stop offset="1" stop-color="{shade}"/></radialGradient>
      <linearGradient id="shine"><stop stop-color="#ffcca0" stop-opacity=".1"/><stop offset=".55" stop-color="#ffd4a2" stop-opacity=".56"/><stop offset="1" stop-color="#fff0c1" stop-opacity=".1"/></linearGradient>
      <linearGradient id="petal" x2="0" y2="1"><stop stop-color="#fff9de"/><stop offset="1" stop-color="#fa9278"/></linearGradient>
      <linearGradient id="amber" x2="0" y2="1"><stop stop-color="#341d2b"/><stop offset="1" stop-color="#e59948"/></linearGradient>
      <linearGradient id="sea" x2="0" y2="1"><stop stop-color="#232035"/><stop offset="1" stop-color="#73b9b6"/></linearGradient>
    </defs>
    <g stroke-linejoin="round" stroke-linecap="round">
      <path fill="{shade}" stroke="#392432" stroke-width="2" d="M40 143Q19 94 39 62L159 71L154 137L102 164Z"/>
      <path d="M48 107C22 80 11 119 34 132Q43 137 51 127" fill="#ffccaa" stroke="#63343a" stroke-width="2"/>
      <path d="M28 115Q29 102 41 116Q33 115 38 126" fill="#e99279" stroke="#bd665d"/>
      <path d="M46 127C20 -4 174 -7 160 122{jaw}Z" fill="url(#skin)" stroke="#63343a" stroke-width="2.2"/>
      <g transform="{'translate(0 18) scale(1 .9)' if expression == 'down' else 'translate(0 0)'}">
        {cheeks}{_eye(woman,expression,False)}{_eye(woman,expression,True)}
        <path d="M113 111Q112 121 119 126L111 130" fill="#f2ab8b"/>
        <path d="M116 123L119 126L114 129" fill="none" stroke="#b55e52" stroke-width="1.4"/>
        <ellipse cx="111" cy="124" rx="2" ry="1.2" fill="#fff9e7"/>
        <ellipse cx="111" cy="154" rx="6" ry="1.8" fill="#ed9983" opacity=".65"/>
        <g fill="none" stroke="#8e4046" stroke-width="2">{mouth}</g>
      </g>
      {_fringe(woman)}{flower}
    </g></svg>'''
    png = subprocess.run(['rsvg-convert'], input=svg.encode(), stdout=subprocess.PIPE, check=True)
    with Image.open(BytesIO(png.stdout)) as image:
        portrait = image.convert('RGBA')
    return portrait.transpose(Image.Transpose.FLIP_LEFT_RIGHT) if woman else portrait
