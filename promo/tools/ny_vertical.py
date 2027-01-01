"""One-minute phone edit of the New Year film. Audio starts at bar 11."""
from functools import lru_cache
from math import sin
import subprocess
import sys

from PIL import Image, ImageDraw

from ny_film import BUILD, OUT, ROOT, FPS, GOLD, background, ease, panel, source, typeplate
from ny_room import fireworks, room
from ny_dance import draw_couple

SIZE = (720, 1280)
INK = Image.new('RGB', SIZE, '#100e1a')
CAPTIONS = [
    (0, 3, '跨年夜，爸偷偷问我：\n“能找点慢三吗？”'),
    (3, 5.8, '“你妈当年就是我教的。”'),
    (5.8, 9.5, '爸说：“前奏长一点，\n我得走过去请她。”'),
    (9.5, 12, '“第三首！她会唱。”'),
    (12, 15, '我用手机选了客厅音箱。\n妈跟着哼了起来。'),
    (15, 18, '“小爱同学，\n进入舞会模式。”'),
    (18, 21.8, '先开落地灯，再关主灯。\n爸特意交代的。'),
    (21.8, 25.5, '怕黑的那一秒，\n妈会磕着茶几。'),
    (25.5, 29.8, '难怪他后来干脆\n把茶几搬走了。'),
    (30, 33.4, '妈一手牵着爸，\n一手还捏着半瓣橙子。'),
    (33.4, 36, '窗外，有人开始倒数。'),
    (39, 42.4, '爸跟着数，脚下一乱，\n踩了妈一下。'),
    (42.4, 45.8, '“别倒着数，跟我数。\n一、二、三……”'),
    (45.8, 48.8, '“刚才那首，再放一遍。”'),
    (48.8, 51, '妈转身，朝我伸出手。'),
    (51, 54.5, '“来，我教你。\n你爸当年就是我教的。”'),
]


def text(im, msg, y, size, color=GOLD, serif=True, alpha=1):
    lines = msg.splitlines()
    for i, line in enumerate(lines):
        tile = typeplate(line, size, color, serif)
        assert tile.width <= 616, line
        top = round(y + (i-(len(lines)-1)/2)*size*1.48)-size
        mask = tile.getchannel('A')
        if alpha < 1:
            mask = mask.point(lambda v: v*alpha)
        im.paste(tile, ((720-tile.width)//2, top), mask)


@lru_cache(None)
def backdrop():
    return background().resize(SIZE, box=(437.5,0,842.5,720))


def demo(t):
    im = backdrop().copy()
    if t<9.5:
        text(im, '电脑  /  后台管理', 162, 26, serif=False)
        text(im, 'AI 推荐歌单', 246, 54)
        p = ease((t-5.8)/3.7)
        panel(im, source('theme'), 50, 350, 620, 285,
              (450+625*p,610+212*p,1710-30*p,1190-90*p))
        text(im, '八九十年代的华语老歌\n适合跳慢三，前奏长一点', 762, 34, '#ffefdf')
    elif t<12:
        text(im, '电脑选歌，手机接手', 162, 40)
        p = ease((t-9.5)/2.5)
        panel(im, source('list'), 46, 232, 568, 253, (420,90,1690,656))
        panel(im, source('phone'), 104, round(465-25*p), 532, 491, (0,248,860,1042))
    elif t<15:
        text(im, '23:57    /    多屏合一', 156, 35)
        panel(im, source('output'), 64, 230, 592, 272, (0,0,860,395))
        tv = Image.new('RGB',(584,328),'#161328')
        cover = Image.open(ROOT.parent/'client/build/promo_covers/local_e.png')
        tv.paste(cover.resize((196,196)),(34,66))
        draw = ImageDraw.Draw(tv)
        for i in range(41):
            h = int(5+32*abs(sin(t*4+i*.23)*sin(t*3+i*.8)))
            draw.line((266+6*i,215-h,266+6*i,215+h), GOLD, 3)
        panel(im,tv,68,580,584,328)
        tile = typeplate('第一支舞', 43, '#fff0d3', True)
        im.paste(tile,(359,649),tile)
    else:
        text(im, '语音插件  /  情景模式', 205, 30, serif=False)
        text(im, '灯太亮，爸不敢动了。', 319, 42)
        p = ease((t-15)/3)
        panel(im, source('scene'), 52, 433, 616, 449, (45,192+45*p,1035,914+45*p))
    return im


def living_room(t):
    # Move from the lamp to the dancers; keep space under their feet for captions.
    lamp = ease((t-18)/.4)
    dark = ease((t-20)/.6)
    if t<18:
        im = room(False,True).copy()
    elif t<20:
        im = Image.blend(room(False,True),room(True,True),lamp)
    else:
        im = Image.blend(room(True,True),room(True,False),dark)
    d = ImageDraw.Draw(im,'RGBA')
    for i in range(200):
        x = 225+((i*179+17*sin(t+i))%830)
        y = (i*117+t*(13+i%15))%475
        d.ellipse((x,y,x+1+i%3,y+1+i%3),(255,244,227,104))
    if t>=39:
        # Reframe the wide bursts inside the narrow window.
        bursts = Image.new('RGBA',im.size)
        fireworks(bursts,t+24)
        bursts = bursts.resize((632,621),Image.Resampling.BILINEAR)
        im.paste(bursts,(324,0),bursts)
    beat = min(12,max(0,t-24))*21/16+min(3,max(0,t-36))+min(10,max(0,t-39))*1.2
    draw_couple(im,min(3,max(0,t-21))+beat/1.45,max(0,t-48.7))
    center = 640 if t<18 else 333+307*ease((t-18.7)/2.6)+39*ease((t-48)/3)
    w = 405-36*sin(t*.4)**2*ease(t-22)*ease(48-t)
    h = w*16/9
    im = im.resize(SIZE, Image.Resampling.BILINEAR, (center-w/2,360-h/2,center+w/2,360+h/2))
    if t<5.8:
        text(im, '小家音乐台    /    2027 新年故事', 177, 27, serif=False)
        text(im, '别倒着数，跟我数', 287, 60, '#fff4da')
    elif 36<=t<39:
        text(im, str(39-int(t)), 236, 145, '#fff4da')
    elif 39<=t<45:
        text(im, '2027', 235, 113, '#fff4da', alpha=ease((t-39)*4)*ease(45-t))
    elif t>=54.5:
        im = Image.blend(im, INK, .74)
        icon = Image.open(BUILD/'app_icon_512.png').convert('RGBA').resize((148,148))
        im.paste(icon,(286,207),icon)
        text(im,'小家音乐台',468,66,'#fff3d4')
        text(im,'多屏合一   ·   AI 推荐歌单\n智能家居语音控制',638,33,serif=False)
        text(im,'2027，让家里多一点音乐，\n多一点在一起的时间。',862,37,'#fff3d4')
        text(im,'离线演示数据  /  家居动画示意  /  原创配乐',1050,21,serif=False)
    return im


def shot(t):
    return demo(t) if 5.8<=t<17.75 else living_room(max(t,18) if 17.75<=t<18 else t)


def frame(t):
    im = shot(t)
    for cut in (5.8,9.5,12,15,17.75,54.5):
        if cut<=t<cut+.24:
            im = Image.blend(shot(cut-.01),im,ease((t-cut)/.24))
    for start,end,msg in CAPTIONS:
        if start<=t<end:
            text(im,msg,1071,41,'#fff6e8',False,ease((t-start)*7)*ease((end-t)*7))
            break
    if t<.24 or t>59:
        im = Image.blend(INK,im,ease(min(t/.24,60-t)))
    return im


if __name__ == '__main__':
    OUT.mkdir(exist_ok=True)
    if '--preview' in sys.argv:
        sheet = Image.new('RGB',(1080,1920))
        for i,t in enumerate([1,4,7,10,13,16,19,21,24,31,37,40,44,49,52,56]):
            sheet.paste(frame(t).resize((270,480)),(270*(i%4),480*(i//4)))
        sheet.save(BUILD/'ny-vertical.jpg', quality=94)
    else:
        with subprocess.Popen(['ffmpeg','-loglevel','error','-y','-f','rawvideo','-pix_fmt','rgb24',
                '-s','720x1280','-r',str(FPS),'-i','-','-ss','24','-i',str(BUILD/'ny_score.wav'),
                '-af','afade=t=in:d=0.45','-c:v','libx264','-preset','veryfast','-crf','16',
                '-pix_fmt','yuv420p','-c:a','aac','-b:a','224k','-movflags','+faststart',
                str(OUT/'new-year-2027-9x16.mp4')],stdin=subprocess.PIPE) as proc:
            for i in range(60*FPS):
                proc.stdin.write(frame(i/FPS).tobytes())
            proc.stdin.close()
            sys.exit(proc.wait())
