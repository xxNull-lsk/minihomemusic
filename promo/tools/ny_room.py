"""Paint the New Year's Eve set, with separate practical lights."""
from functools import lru_cache
from math import sin, cos, pi
from random import Random
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

SIZE = (1280, 720)
Y, X = np.ogrid[:720, :1280]


def glow(im, x, y, w, h, color):
    weight = np.exp(-((X-x)/w)**2-((Y-y)/h)**2)
    return Image.fromarray(np.clip(np.asarray(im)+weight[..., None]*color, 0, 255).astype('uint8'))


@lru_cache(None)
def room(lamp, ceiling):
    rng = Random(2027)
    sky = Image.new('RGB', SIZE)
    d = ImageDraw.Draw(sky)
    for y in range(500):
        u = (y/500)**1.7
        d.line((0,y,1280,y), (int(10+220*u),int(18+106*u),int(48+64*u)))
    for i in range(500):
        d.point((rng.randrange(1280),rng.randrange(400)), '#b1bae2')
    d.ellipse((862,107,916,161),'#fff1c8')
    sky = glow(sky,889,134,85,85,(62,50,31))
    d = ImageDraw.Draw(sky)
    for k,color in enumerate(['#735675','#453d60','#22243e']):
        x = 0
        while x<1280:
            w = rng.randint(18,53)
            y = rng.randint(272+50*k,410+35*k)
            d.rectangle((x,y,x+w,500),color)
            d.rectangle((x+4,y-8,x+w-6,y),color)
            if w>41:
                d.line((x+10,y-27,x+10,y),color,2)
                d.ellipse((x+9,y-29,x+11,y-27),'#ffa274')
            for a in range(x+4,x+w-4,7):
                for b in range(y+5,493,9):
                    if rng.random()<.42:
                        d.rectangle((a,b,a+2,b+3),rng.choice(['#f8ae77','#ffc88a','#8392bc','#ed8e66']))
            x += w+1
    im = sky.filter(ImageFilter.GaussianBlur(1.35))
    d = ImageDraw.Draw(im)
    d.rectangle((0,485,1280,720),'#291a2b')
    for x in range(-1700,2900,220):
        d.line((640+(x-640)*.17,490,x,720),'#180f22',2)
    for y in [510,544,593,662]:
        d.line((0,y,1280,y),'#180f22',2)
    for x in [166,435,845,1114]:
        d.rectangle((x-6,0,x+6,492),'#130f21')
        d.line((x+6,0,x+6,492),'#946052')
    d.rectangle((0,477,1280,496),'#160f20')
    d.line((0,477,1280,477),'#a66853',3)
    for side in [0,1]:
        for i in range(215):
            x = 1279-i if side else i
            c = int(19+16*cos(i*.15)+6*sin(i*.36))
            d.line((x,0,x+(-1 if side else 1)*int(13*sin(i*.045)),507+5*sin(i*.16)),(32+c,14+c//3,29+c//3),2)
    im = glow(im,626,548,370,60,(73,39,34))
    d = ImageDraw.Draw(im)
    d.ellipse((154,531,299,550),'#160f20')
    d.line((226,257,226,540),'#130e1a',9)
    d.line((229,257,229,540),'#ad7653',2)
    d.polygon([(174,185),(278,185),(306,286),(146,286)],'#ffc77e' if lamp else '#7e4f48')
    d.ellipse((146,275,306,297),'#fff5b4' if lamp else '#402035')
    for i in range(21):
        d.line((174+i*5,185,146+8*i,282),'#e8a058' if lamp else '#673b41')
    if lamp:
        im = glow(im,226,273,190,144,(142,80,22))
        im = glow(im,255,515,240,92,(117,59,16))
    # A speaker, a tangerine bowl and the table pushed to the wall.
    d = ImageDraw.Draw(im)
    for x in [1007,1230]:
        d.rectangle((x,460,x+14,553),'#170e1b')
    d.rounded_rectangle((966,439,1270,470),7,'#361923',outline='#955244',width=2)
    d.rounded_rectangle((1124,339,1212,443),22,'#171423',outline='#956372')
    for y in range(365,433,4):
        d.line((1129,y,1207,y),'#383148')
    d.ellipse((1126,338,1210,354),'#292032',outline='#8df2ec',width=3)
    for x,y in [(1040,402),(1066,405),(1022,415),(1052,416),(1081,416)]:
        d.ellipse((x-16,y-14,x+16,y+14),'#dd602a')
        d.arc((x-11,y-10,x+12,y+11),190,262,'#ffc471',3)
    d.chord((993,381,1109,441),0,180,'#ecb891')
    if ceiling:
        im = glow(im,650,40,890,550,(117,76,45))
    d = ImageDraw.Draw(im)
    for i in range(42):
        x = i*32
        y = int(23+55*abs(sin(pi*x/640)))
        if i:
            d.line((*last,x,y),'#301a24',2)
        last = x,y
        d.line((x,y,x,y+11),'#301a24',2)
        d.ellipse((x-4,y+9,x+4,y+18),'#ffdf95')
    return im


def fireworks(im,t):
    d = ImageDraw.Draw(im,'RGBA')
    for i,(start,x,y) in enumerate([(63,362,202),(64.46,947,235),(66.3,338,153),(68.1,900,230),(71.4,512,198),(74,841,212),(76,344,205),(78,966,186),(80,325,206),(81,921,215)]):
        age = t-start
        if not 0<=age<2.6:
            continue
        rng = Random(i)
        rgb = [(255,207,129),(255,145,132),(199,221,255)][i%3]
        for j in range(115):
            angle = j*2.4
            radius = rng.uniform(45,159)*(1-(1-age/2.6)**4)
            dx,dy = radius*cos(angle),radius*sin(angle)
            a = int(249*(1-age/2.6)*(.85+.15*sin(j+age*18)))
            fy = y+age**2*16
            d.line((x+.93*dx,fy+.93*dy,x+dx,fy+dy),rgb+(a//2,),2)
            d.ellipse((x+dx-1,fy+dy-1,x+dx+1,fy+dy+1),rgb+(a,))
