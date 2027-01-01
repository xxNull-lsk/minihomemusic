"""Waist-up cutouts for the rain story. Coordinates are in the 800x1100 frame."""

from math import cos, hypot, pi, sin

from PIL import Image, ImageDraw

from rain_pair import head, classic_head


def actor(woman: bool, pose: str, expression: str = 'smile', *, classic=False) -> Image.Image:
    if pose not in ('phone', 'tea', 'umbrella', 'wave', 'listen', 'tap'):
        raise ValueError(f'Unknown pose: {pose}')
    scale = 2
    art = Image.new('RGBA', (800 * scale, 1100 * scale))
    draw = ImageDraw.Draw(art)
    ink, skin, blush = '#55333b', '#ffe1c1' if woman else '#ffdbb9', '#ec9c80'
    cream, rust, mint = '#fff6db', '#ae5950', '#8ad3ca'
    cloth, seam, shade, light = (('#ffcb88', rust, '#ef9866', '#ffe6ad') if woman
                                 else ('#489da6', '#285669', '#31798a', mint))
    turn = -1 if woman else 1
    ox, oy, side = 0, 0, 1

    def pt(x, y):
        return round((ox + side*x)*scale), round((oy + y)*scale)

    def oval(x, y, w, h, color, edge=None, width=5):
        a, b = pt(x-side*w, y-h), pt(x+side*w, y+h)
        draw.ellipse((a, b), color, edge, width*scale)

    def path(fill, edge, width, x, y, *segments):
        points = [pt(x, y)]
        for segment in segments:
            if len(segment) == 2:
                x, y = segment
                points.append(pt(x, y))
                continue
            a, b, c, d, e, f = segment
            for i in range(1, 25):
                t = i/24
                u = 1-t
                points.append(pt(u**3*x+3*u*u*t*a+3*u*t*t*c+t**3*e,
                                 u**3*y+3*u*u*t*b+3*u*t*t*d+t**3*f))
            x, y = e, f
        if fill:
            draw.polygon(points, fill)
            points.append(points[0])
        if edge:
            draw.line(points, edge, width*scale, joint='curve')

    def line(color, width, x, y, *segments):
        path(None, color, width, x, y, *segments)

    def flower(x, y, r):
        for i in range(5):
            a = i*2*pi/5
            oval(x+r*cos(a), y+r*sin(a), r*.78, r*.78, cream)
        oval(x, y, r*.62, r*.62, rust)
        oval(x+2*r, y+r, r*.7, r*.35, '#9a975e')

    if woman:
        path('#804345', '#492c37', 8, 205,224,
             (230,60,543,35,599,213), (638,362,586,409,694,541),
             (753,632,711,739,609,758), (458,800,189,760,129,682),
             (71,603,168,534,180,405), (188,337,176,276,205,224))
        for i in range(3):
            line('#b76250', 7, 574+i*15,350, (578,475,711+i*16,524,651+i*13,637))
            line('#602f3c', 6, 219+i*14,365, (218,505,104+i*17,552,160+i*20,642))

    # Neck and curved yoke, offset toward the visible cheek.
    ox, side = 400, turn
    path(skin, ink, 7, -78,387, (-69,498,-81,506,-126,536),
         (-82,662,114,657,139,532), (80,510,76,488,79,383))
    path(blush, None, 0, -74,411, (-73,487), (-30,536,49,514,80,487), (75,407))
    waist = 190 if woman else 232
    path(cloth, seam, 8, -110,514, (-53,605,91,596,119,516),
         (289,555,303,641,237,780), (270,875,waist-19,960,waist,1110),
         (-waist,1110), (-waist+18,927,-279,811,-265,668),
         (-258,567,-186,550,-110,514))
    path(shade, None, 0, -224,691, (-169,994,144,957,221,815),
         (211,927,waist-16,997,waist-6,1105), (-waist+6,1105))
    if woman:
        for j in range(6):
            for i in (-2,-1,1,2):
                flower(74*i+13*(j%2), 663+j*67+11*(i%2), 7+(i+j)%3)
        path(cream, rust, 6, -107,503, (-227,551,-118,724,15,591),
             (110,699,198,554,114,504), (80,582,-42,592,-107,503))
        line('#f3bf98', 4, -141,555, (-151,618,-67,647,11,583),
             (65,646,140,617,140,551))
        line(rust, 3, 15,598, (38,746,25,907,22,1017))
        for y in range(647,1002,76):
            oval(26,y,12,12,cream,rust,4)
            oval(24,y-2,3,3,'#f1ae69')
        path('#ee9061', rust, 5, -188,1008, (-55,1024,111,1024,190,1007),
             (187,1050), (93,1068,-96,1068,-187,1051))
    else:
        for color, w in ((seam,62),(mint,48)):
            line(color,w,-121,516, (-80,620,87,633,133,518))
        for i in range(17):
            t = i/16
            x, y = -119+250*t, 518+320*t*(1-t)
            line('#357a86',4,x+10-20*t,y-17,(x-10+20*t,y+17))
        for y in (666,685,777,796):
            line(mint,7,-223,y,( -67,y+34,114,y+29,227,y))
        for i in range(-3,4):
            x, y = 62*i+8, 755-1.6*i*i
            for r, color in ((28,cream),(15,seam),(7,mint)):
                path(color,None,0,x-r,y,(x,y-r*1.22),(x+r,y),(x,y+r*1.22))
            for dy in (-24,24):
                oval(x-31,y+dy,5,5,mint)
        for x in range(-186,205,26):
            for y in range(850,1091,32):
                line('#65b7b7',4,x-6,y,(x,y+9),(x+6,y))

    portrait = classic_head if classic else head
    face = portrait(woman, expression).resize((510*scale,510*scale), Image.Resampling.LANCZOS)
    art.alpha_composite(face, (145*scale,10*scale))

    def sleeve(elbow, wrist):
        # Local x grows outwards on either side. Round the elbow before ribbing the cuff.
        x, y = elbow
        a, b = wrist
        length = hypot(a-x,b-y)
        u, v = (a-x)/length, (b-y)/length
        for color, r in ((seam,80),(cloth,73)):
            line(color,2*r,207,640,(242,676,x,y-85,x,y))
            oval(207,640,r,r,color)
            oval(x,y,r,r,color)
            path(color,None,0,x-v*r,y+u*r,(a-v*54,b+u*54),
                 (a+v*54,b-u*54),(x+v*r,y-u*r))
        line(shade,12,x-52,y-20,(x-54,y+64,x+37,y+68,x+54,y+10))
        line(light,8,212,582,(249,590,272,631,274,675))
        if woman:
            flower(224,630,9)
            flower(x-12,y-36,8)
            flower(x+.54*(a-x),y+.54*(b-y),8)
        else:
            line(mint,5,184,610,(206,629,214,648,217,674))
        for color,w in ((seam,50),(cream if woman else mint,39)):
            line(color,w,a-16*u-57*v,b-16*v+57*u,(a-16*u+57*v,b-16*v-57*u))
        for i in range(-48,49,16):
            line(shade,4,a-32*u-i*v,b-32*v+i*u,(a-i*v,b+i*u))

    def resting(chest=False):
        y = 742 if chest else 994
        sleeve((243,y+68),(102,y))
        path(skin,ink,6,118,y-37,(74,y-44,60,y-101,34,y-81),
             (25,y-72,47,y-58,44,y-48),(-44,y-85,-68,y-56,-47,y-45),
             (-78,y-50,-78,y-22,-55,y-19),(-76,y-11,-64,y+8,-44,y+8),
             (-49,y+38,54,y+39,90,y+36))
        for i in range(3):
            line(blush,4,-47,y-45+i*26,(-23,y-43+i*26,0,y-39+i*24,15,y-33+i*23))

    ox = 400
    if pose == 'listen':
        resting()
        side = -turn
        resting(True)
    elif pose == 'wave':
        side = -turn
        resting()
        side = turn
        sleeve((244,853),(305,548))
        path(skin,ink,6,264,546,(269,483,209,468,216,433),
             (221,411,245,432,257,450),(261,426,222,347,248,339),
             (267,332,270,381,283,409),(280,380,265,305,290,308),
             (312,309,301,378,311,405),(322,380,317,320,339,327),
             (359,331,341,391,340,416),(354,397,359,364,376,375),
             (398,393,349,483,346,502),(345,559))
        line(blush,5,256,450,(281,444,303,461,304,483))
        line(blush,4,311,435,(329,433,342,440,346,454))
    elif pose == 'tap':
        side = 1
        resting()
        side = -1
        sleeve((224,858),(-154,735))
        side = 1
        path(skin,ink,6,143,696,(190,674,202,647,254,645),
             (316,639,384,600,390,630),(396,652,316,664,282,682),
             (325,679,334,709,310,718),(328,733,314,750,299,751),
             (306,785,243,781,211,774),(170,774))
        line(blush,5,216,690,(235,660,268,674,283,682))
        for x,y in ((310,718),(299,751)):
            line(blush,4,x,y,(x-31,y-4))
    elif pose == 'umbrella':
        side = -1
        resting()
        side = 1
        sleeve((229,903),(287,720))
        line(ink,23,300,0,(300,807),(300,867,369,864,369,811))
        line('#efae67',12,300,0,(300,807),(300,867,369,864,369,811))
        oval(369,810,12,12,ink)
        path(skin,ink,6,244,706,(242,662,243,592,281,590),
             (315,574,363,593,346,618),(361,630,354,646,347,649),
             (358,660,353,673,342,679),(352,704,328,702,325,733))
        for i in range(3):
            line(blush,5,346-i*2,618+i*30,(309,611+i*30,287,616+i*30,289,629+i*30))
        path(skin,ink,5,249,646,(250,621,285,596,311,609),
             (335,628,278,630,276,670))
    elif pose == 'tea':
        for side in (-1,1):
            sleeve((239,931),(213,798))
            oval(211,728,62,64,cream,ink,6)
            oval(211,728,37,38,cloth,ink,5)
            path(cream,ink,6,24,661,(28,767,37,821,113,821),
                 (183,821,196,783,200,661))
            oval(112,661,91,23,cream,ink,6)
            oval(112,665,80,13,'#b9643e')
            line('#fcb875',4,53,664,(65,657,91,657,104,660))
            for y in (704,780):
                line(shade,6,42 if y==704 else 56,y,(78,y+18,150,y+18,171,y))
            path(rust,None,0,112,765,(62,731,112,712,112,737),
                 (117,710,161,736,112,765))
            path(skin,ink,6,174,806,(147,776,149,724,172,703),
                 (184,693,194,698,197,712),(252,686,272,739,252,757),(253,792))
            for j in range(3):
                line(blush,5,182,731+j*22,(200,716+j*22,229,720+j*22,235,730+j*22))
            for x in (93,137):
                line(cream,7,x,620,(x+27,589,x-30,584,x,547))
    else:  # Phone back faces the viewer, with the screen toward the actor.
        side = -turn
        sleeve((232,893),(-49,786))
        side = turn
        sleeve((252,892),(222,754))
        path(skin,ink,6,178,767,(159,703,195,617,228,632),
             (270,645,254,710,261,741))
        path('#35465b',ink,7,37,561,(35,541,43,534,61,533),(169,520),
             (186,519,193,525,195,543),(222,777),(225,794,219,800,202,802),
             (91,815),(73,818,66,810,65,792))
        line('#7797a2',5,50,568,(75,788))
        oval(83,580,27,27,'#88afba',ink,4)
        oval(83,580,17,17,'#243146')
        oval(77,574,6,6,cream)
        oval(124,572,7,7,'#ffd895')
        path(skin,ink,5,248,674,(245,649,174,653,178,675),
             (179,686,189,686,195,687),(166,694,176,712,194,715),
             (177,731,200,741,226,736),(242,732,248,712,248,674))
        for y in (687,715):
            line(blush,4,193,y,(222,y-3))
        path(skin,ink,6,34,746,(32,723,29,662,56,667),
             (76,670,58,721,86,739),(122,757,165,730,169,755),
             (174,767,154,771,152,774),(178,792,148,806,131,806),
             (130,829,87,830,62,827))
        for x,y in ((152,774),(131,806)):
            line(blush,4,x,y,(x-42,y+2))

    return art.resize((800,1100), Image.Resampling.LANCZOS)
