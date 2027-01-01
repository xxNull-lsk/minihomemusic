"""2027 New Year short. Run after ny_capture_test and ny_score.py."""
from functools import lru_cache
from math import sin, cos, pi
from pathlib import Path
import subprocess
import sys
from PIL import Image, ImageDraw, ImageFont, ImageFilter
from ny_room import SIZE, room, fireworks
from ny_dance import draw_couple

ROOT = Path(__file__).resolve().parents[1]
BUILD, OUT = ROOT/'build', ROOT/'out'
FPS = 24
GOLD = '#ffdb99'
INK = Image.new('RGB',SIZE,'#100e1a')
LINES = [
    (3,6,'爸偷偷问我：“能找点慢三吗？”'),
    (6,8,'“你还会跳舞？”'),
    (8,11,'“你妈当年就是我教的。”'),
    (11,14.6,'我在小家音乐台里，给爸建了个 AI 推荐主题。'),
    (14.6,18.5,'“前奏长一点啊，我得走过去请她。”'),
    (18.5,21.5,'刷新歌单后，爸挨个听了前奏。'),
    (21.5,24.5,'“就第三首。她会唱。”'),
    (24.5,28,'我用手机打开同一张歌单，选了客厅音箱。'),
    (28,31.8,'电视上刚亮起歌名，妈就跟着哼了起来。'),
    (32,35,'爸却还站在原地。'),
    (35,38,'“灯……灯太亮了。”'),
    (38,42,'“小爱同学，进入舞会模式。”'),
    (42,45.8,'先开落地灯，再关主灯。爸特意交代的。'),
    (45.8,49.5,'怕黑的那一秒，妈会磕着茶几。'),
    (49.5,53.8,'难怪他后来干脆把茶几搬走了。'),
    (54,57.4,'妈一只手牵着爸，另一只手还捏着半瓣橙子。'),
    (57.4,60,'窗外，有人开始倒数。'),
    (63,66.4,'爸跟着数，脚下一乱，踩了妈一下。'),
    (66.4,69.8,'“别倒着数，跟我数。一、二、三……”'),
    (69.8,72.8,'“刚才那首，再放一遍。”'),
    (72.8,75,'妈转身，朝我伸出手。'),
    (75,78.5,'“来，我教你。你爸当年就是我教的。”'),
]


def ease(t):
    t = min(1,max(0,t))
    return t*t*(3-2*t)


@lru_cache(120)
def typeplate(text, size, color, serif):
    face = 'SerifCJK-Bold' if serif else 'SansCJK-Medium'
    font = ImageFont.truetype('/usr/share/fonts/noto-cjk/Noto'+face+'.ttc',size,index=2)
    tile = Image.new('RGBA',(round(font.getlength(text))+16,2*size))
    ImageDraw.Draw(tile).text((tile.width//2,size),text,font=font,anchor='mm',fill=color,stroke_width=1,stroke_fill='#1a1125')
    return tile


def title(im,text,y,size,color=GOLD,x=640,serif=True,alpha=1):
    tile = typeplate(text,size,color,serif)
    assert tile.width<=min(x,1280-x)*2, text
    mask = tile.getchannel('A')
    if alpha<1:
        mask = mask.point(lambda v:v*alpha)
    im.paste(tile,(x-tile.width//2,y-size),mask)


@lru_cache(None)
def source(label):
    return Image.open(BUILD/f'ny-{label}.png').convert('RGB')


def panel(im, img, x,y,w,h,box=None):
    shot = img.resize((w,h),Image.Resampling.BILINEAR,box)
    d = ImageDraw.Draw(im)
    d.rounded_rectangle((x-9,y-9,x+w+8,y+h+8),20,'#14111d',outline='#b78362',width=2)
    mask = Image.new('L',(w,h))
    ImageDraw.Draw(mask).rounded_rectangle((0,0,w-1,h-1),12,255)
    im.paste(shot,(x,y),mask)


@lru_cache(None)
def background():
    return Image.blend(room(True,False).filter(ImageFilter.GaussianBlur(10)),INK,.54)


def screen(t):
    im = background().copy()
    if t<18.5:
        p = ease((t-11)/7.5)
        title(im,'小家音乐台    /    后台管理    /    AI 推荐',69,25,serif=False)
        panel(im,source('theme'),105,122,1070,447,(410+48*p,580+55*p,1750-48*p,1140+15*p))
    elif t<24.5:
        p = ease((t-18.5)/5.5)
        panel(im,source('list'),92,68,936,501,(345+116*p,62+539*p,2465-750*p,1197+75*p))
        panel(im,source('phone'),939,40,262,548)
    elif t<28:
        title(im,'23:57',165,48,x=310)
        title(im,'手机点歌',263,44,'#fff2dc',310)
        title(im,'选择输出设备',336,25,x=310,serif=False)
        p = ease((t-25.1)/2.9)
        panel(im,source('output' if t>=25.1 else 'phone'),568,84,603,451,(180*p,0,860,643-135*p))
    elif t<32:
        # Illustrated TV display, not a purported capture of the web player.
        tv = Image.new('RGB',(800,450),'#15132a')
        cover = Image.open(ROOT.parent/'client/build/promo_covers/local_e.png').convert('RGB')
        tv.paste(cover.resize((265,265)),(60,86))
        d = ImageDraw.Draw(tv)
        for i in range(56):
            h = int(5+35*abs(sin(t*4+i*.23)*cos(t*3+i*.8)))
            d.line((371+6*i,290-h,371+6*i,290+h),GOLD,3)
        panel(im,tv,240,82,800,450)
        title(im,'第一支舞',227,50,'#fff4dd',741)
        title(im,'爸妈的跨年舞会',294,24,x=710,serif=False)
        panel(im,source('phone'),126,187,190,398,(0,0,860,1800))
        speaker(im,t)
    else:
        title(im,'语音插件   /   情景模式',78,26,serif=False)
        p = ease((t-38)/3.7)
        panel(im,source('scene'),275,120,730,453,(50,219+70*p,1030,827+70*p))
    return im


def speaker(im,t):
    d = ImageDraw.Draw(im)
    d.rounded_rectangle((959,392,1105,581),30,'#171523',outline='#ad8260',width=2)
    for i in range(25):
        d.line((969,442+i*5,1095,442+i*5),'#433444',2)
    d.ellipse((960,391,1104,425),'#292032',outline='#91f9ef',width=3+int(2*sin(7*t)))


def stage(t):
    im = room(False,True).copy() if t<42 else room(True,True).copy()
    if 42<=t<42.4:
        im = Image.blend(room(False,True),im,ease((t-42)/.4))
    if t>=44:
        im = Image.blend(im,room(True,False),ease((t-44)/.6))
    d = ImageDraw.Draw(im,'RGBA')
    for i in range(165):
        x = 225+((i*179+17*sin(t+i))%830)
        y = (i*117+t*(13+i%15))%475
        d.ellipse((x,y,x+1+i%3,y+1+i%3),(255,244,227,104))
    fireworks(im,t)
    if t<11 or t>=32:
        beat = min(12,max(0,t-48))*21/16+min(3,max(0,t-60))+min(10,max(0,t-63))*1.2
        draw_couple(im,min(3,max(0,t-45))+beat/1.45,max(0,t-72.7))
    if t<3:
        im = Image.blend(im,INK,.65)
        title(im,'小 家 音 乐 台     /     2 0 2 7   新 年 故 事',223,23,serif=False)
        title(im,'别倒着数，跟我数',334,79,'#fff1d2')
        title(im,'一 支 跨 年 圆 舞 曲',447,24)
    elif t<11:
        title(im,'2026.12.31    /    跨年夜',119,28,serif=False)
    elif 60<=t<63:
        title(im,str(63-int(t)),140,110,'#fff5cd')
    elif 63<=t<69:
        title(im,'2027',135,83,'#fff3d4',alpha=ease((t-63)*3)*ease(69-t))
    elif t>=78.5:
        im = Image.blend(im,INK,.76)
        icon = Image.open(BUILD/'app_icon_512.png').convert('RGBA').resize((116,116))
        im.paste(icon,(582,116),icon)
        title(im,'小家音乐台',302,57,'#fff4d8')
        title(im,'多屏合一    ·    AI 推荐歌单    ·    智能家居语音控制',403,26,serif=False)
        title(im,'2027，让家里多一点音乐，多一点在一起的时间。',527,32,'#fff4d8')
        title(im,'离线演示数据   /   家居响应为动画示意   /   原创配乐',641,17,'#baa99a',serif=False)
    return im


def shot(t):
    if 11<=t<32 or 38<=t<41.7:
        return screen(t)
    im = stage(t)
    if 3<=t<11 or 32<=t<38 or 45<=t<60 or 69<=t<78.5:
        z = (50*ease((t-3)/8) if t<11 else 60*ease((t-32)/6) if t<38 else
             66*sin(pi*(t-45)/15)**2 if t<60 else 71*ease((t-69)/9.5))
        im = im.resize(SIZE,Image.Resampling.BILINEAR,(z,z*9/16,1280-z,720-z*9/16))
    return im


def frame(t):
    im = shot(t)
    for cut in (3,11,18.5,24.5,28,32,38,41.7,78.5):
        if cut<=t<cut+.28:
            prev = shot(cut-.01)
            im = Image.blend(prev,im,ease((t-cut)/.28))
    for start,end,text in LINES:
        if start<=t<end:
            title(im,text,646,34,'#fff8e9',serif=False,alpha=ease((t-start)*6)*ease((end-t)*6))
            break
    if t<.45 or t>83:
        im = Image.blend(INK,im,ease(min(t/.45,84-t)))
    return im


if __name__ == '__main__':
    OUT.mkdir(exist_ok=True)
    if '--preview' in sys.argv:
        sheet = Image.new('RGB',(1440,1620))
        for i,t in enumerate([1,5,12,17,20,23,26,30,34,40,43,47,54,61.3,64,68,76,80]):
            sheet.paste(frame(t).resize((480,270)),(480*(i%3),270*(i//3)))
        sheet.save(BUILD/'ny-preview.jpg',quality=94)
    else:
        with subprocess.Popen(['ffmpeg','-loglevel','error','-y','-f','rawvideo','-pix_fmt','rgb24',
                '-s','1280x720','-r',str(FPS),'-i','-','-i',str(BUILD/'ny_score.wav'),
                '-c:v','libx264','-preset','veryfast','-crf','16','-pix_fmt','yuv420p',
                '-c:a','aac','-b:a','224k','-movflags','+faststart',str(OUT/'new-year-2027.mp4')],stdin=subprocess.PIPE) as proc:
            for i in range(84*FPS):
                proc.stdin.write(frame(i/FPS).tobytes())
            proc.stdin.close()
            sys.exit(proc.wait())
