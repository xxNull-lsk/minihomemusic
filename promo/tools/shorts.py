"""Two 16-bar campaigns, using the same offline captures as render_promo."""
import argparse
from functools import lru_cache
import math
import random
import subprocess

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

import render_promo as r

shadow = lru_cache(maxsize=5)(r.shadow_plate)

FILMS = {
    'feature': [
        ('duo', '小家音乐台', '想听什么', '由你定', '一座曲库，装进每一块屏幕'),
        ('themes', 'AI 歌单', '随心所欲', '从心情选起', '给 AI 一个主题，让它来挑歌'),
        ('ai', 'AI 歌单  /  定时刷新', '今晚八点', '晚风准时来', '城市民谣，留给散步的夜晚'),
        ('weather', '动态天气背景', '晴雨之间', '换个底色', '窗外的天气，也在播放器里'),
        ('vinyl', '黑胶唱片特效', '唱片转起来', '时间慢下来', '看着封面，跟着节拍转动'),
        ('duo', '多屏合一', '从桌面到掌心', '随心而行', '电脑和手机，共用一个曲库'),
        ('speaker', '切换播放设备', '回到家', '交给客厅音箱', '点一下，让音乐铺满房间'),
        ('end', '', '小家音乐台', 'MiniHomeMusic', '随时随地，静享一刻宁静'),
    ],
    'story': [
        ('city', '18:30   /   晚高峰', '世界再嘈杂', '也留一首歌的时间', '给自己'),
        ('phone', '18:35   /   地铁上', '戴上耳机', '人潮退远了', '在手机上，点开喜欢的那首歌'),
        ('weather', '19:10   /   窗边', '雨落在窗上', '也落在屏幕上', '天气背景，陪你听雨'),
        ('duo', '19:30   /   书桌前', '手机放下', '电脑打开', '多屏合一，熟悉的曲库就在眼前'),
        ('ai', '20:00   /   夜色里', '想听点民谣', '有晚风的那种', 'AI 歌单，按你的心意选歌'),
        ('speaker', '20:10   /   客厅', '今晚的歌', '两个人听', '切到客厅音箱，把晚风分你一半'),
        ('vinyl', '20:15   /   沙发上', '黑胶转着', '谁也没说话', '这一刻，刚刚好'),
        ('end', '', '小家音乐台', 'MiniHomeMusic', '随时随地，静享一刻宁静'),
    ],
}


class Film:
    def __init__(self, name, aspect):
        self.story = name == 'story'
        self.shots = FILMS[name]
        self.vertical = aspect == '9x16'
        self.size = (1080, 1920) if self.vertical else (1920, 1080)
        self.w, self.h = self.size
        self.accent = (255, 202, 141) if self.story else (126, 247, 215)
        self.land = r.Sequence(r.RAW_DIR / 'landscape')
        self.port = r.Sequence(r.RAW_DIR / 'portrait')
        self.sky = r.WeatherBackdrop(*self.size, self.vertical)
        self.icon = Image.open(r.APP_ICON).convert('RGBA').resize((190, 190))
        self.vinyl_rate = r.PromoRenderer._vinyl_raw_fps(self)

    @lru_cache(maxsize=3)
    def gradient(self, shot):
        y, x = np.mgrid[0:1:240j, 0:1:240j]
        cx, cy = (.5, .61) if self.vertical else (.74, .48)
        if shot in ('city', 'end'):
            cx, cy = .5, .77
        glow = np.exp(-5 * ((x-cx)**2 + (y-cy)**2))
        rgb = [9, 15, 33] + glow[..., None] * np.array([43, 61, 93] if self.story else [4, 97, 106])
        rgb += np.exp(-13*((x-.75)**2+(y-.91)**2))[..., None] * [119, 43, 23]
        return Image.fromarray(rgb.astype('uint8')).resize(self.size)

    @lru_cache(maxsize=2)
    def skyline(self, layer):
        rng = random.Random(layer)
        img = Image.new('RGBA', (self.w+1500, 600))
        d = ImageDraw.Draw(img)
        x = 0
        while x < img.width:
            top = rng.randrange(80, 400) + 115*layer
            width = rng.randrange(55, 180)
            d.rectangle((x, top, x+width, 600), [(28, 42, 66), (10, 19, 38)][layer])
            for i in range(x+10, x+width-10, 19):
                for j in range(top+15, 600, 25):
                    if rng.random() < .29:
                        d.rectangle((i,j,i+7,j+8), rng.choice(['#f2bb86', '#729ab3', '#45556e']))
            x += width + 5
        return img.filter(ImageFilter.GaussianBlur(1.3))

    @lru_cache(maxsize=4)
    def screen(self, idx, width, crop):
        img = self.land.get(idx)
        if crop:
            img = img.crop(crop)
        return img.convert('RGB').resize((width, round(width*img.height/img.width)))

    @lru_cache(maxsize=2)
    def phone(self, width):
        return r.Phone(self.port, width)

    def frame(self, n):
        i, tick = divmod(n, 120)
        t = tick / 30
        shot, label, first, second, sub = self.shots[i]
        v, w, h = self.vertical, self.w, self.h
        f = self.gradient(shot).copy()
        d = ImageDraw.Draw(f)
        cx, cy = (540, 1170) if v else (1305, 540)
        pulse = math.exp(-8*(t % .5))
        if shot == 'city':
            for layer in range(2):
                r.paste(f, self.skyline(layer), -t*(65+240*layer), h-600)
            for k in range(42):
                x = (k*731-t*(860+k*16)) % (w+340)-300
                y = h-135+k*31%114
                d.line((x,y,x+64+k*5,y), ['#ffa270','#b0e9fa','#d26453'][k%3], 3)
        elif shot == 'weather':
            state = 'rain_day' if self.story else r.WEATHER_ORDER[min(5, tick//20)]
            f = self.sky.render(state, t).convert('RGB')
            f = f.point(lambda c: c*.55)
        else:
            if shot == 'end':
                cx, cy = w//2, h//2
            for j in range(15):
                radius = 348 + j*25 + 10*math.sin(t*2+j*.2)
                angle = j*4 + t*8
                d.arc((cx-radius,cy-radius,cx+radius,cy+radius),angle,angle+277,
                      '#405975' if self.story else '#256674', 2)

        def text(value, x, y, size, color=r.CREAM, delay=0, center=False, face='sans_bold'):
            p = 1 if i == 0 and (not self.story or not delay) else r.ease_out(r.ramp(t, delay, .46))
            r.draw_text(f, value, x, y+28*(1-p), face, size, color, anchor='mm' if center else 'lm', alpha=p)

        if shot in ('city', 'end'):
            mid = h//2 - (110 if v else 65)
            if shot == 'end':
                r.paste(f, self.icon, w/2-95, mid-230)
                text(first, w/2, mid+45, 114, center=True, face='serif')
                text(second, w/2, mid+155, 44, self.accent, .18, True)
                text(sub, w/2, mid+277, 54, delay=.5, center=True)
            else:
                text(label,w/2,mid-254,36,self.accent,center=True)
                text(first,w/2,mid-128,105,center=True,face='serif')
                text(second,w/2,mid+4,96,delay=.78,center=True,face='serif')
                text(sub,w/2,mid+142,86,self.accent,1.9,True,'serif')
            return f

        slide = 0 if i == 0 else round(65*(1-r.ease_out(r.ramp(t,0,.5))))
        marks = self.land.marks
        width = 956 if v else 1096
        crop = None
        if shot == 'themes':
            for j, (name, mood) in enumerate([('专注时刻','钢琴'), ('周末咖啡','爵士'), ('晚风夜行','民谣')]):
                y = cy + (j-1)*195
                active = j == min(2, int(t))
                color = self.accent if active else r.MUTED
                text(name,cx-340,y,96,color,j*.12,face='serif')
                text(mood,cx+200,y,44,color,j*.12)
                if active:
                    d.line((cx-340,y+78,cx+315,y+78),color,4)
        elif shot != 'phone':
            if shot == 'ai':
                idx = marks['ai_playlist'] + min(103, tick)
                crop = (0, 0, 1216, 950) if v else (0, 0, 1410, 955)
            elif shot == 'weather':
                idx = marks['weather_'+state] + (tick//2 if self.story else 18+tick%20)
            elif shot == 'speaker':
                idx = marks['output_menu'] + min(87, max(0,tick-18))
                if tick < 42:
                    crop = (1260, 0, 1920, 405)
            elif shot == 'vinyl':
                start = marks['effects'] + 8
                available = marks['library_return'] - 1 - start
                idx = start + max(0, available - round((119-tick)*self.vinyl_rate/30))
            else:
                idx = marks['playing'] + 26
                width = 910 if v else 942
            img = self.screen(idx, width, crop)
            x = cx-width//2 - ((12 if v else 84) if shot == 'duo' else 0)
            y = cy-img.height//2 + slide - (140 if v and shot == 'duo' else 0)
            plate, pad, _ = shadow(*img.size, 2, 36, -4, 155, 22)
            r.paste(f, plate, x-pad, y-pad)
            f.paste(img, (x,y))
        if shot in ('duo', 'phone'):
            solo = shot == 'phone'
            phone = self.phone((490 if v else 410) if solo else (340 if v else 314))
            x = cx-phone.ow//2 if solo else (600 if v else 1504)
            y = cy-phone.oh//2 + (190 if v and not solo else 0)
            phone.render(f, 28+tick if solo else 95, x, y+slide)

        x, y = (78, 195) if v else (88, 335)
        face = 'serif' if self.story else 'sans_heavy'
        text(label,x,y,39,self.accent)
        text(first,x,y+128,108 if v else 91,delay=.09,face=face)
        text(second,x,y+258,108 if v else 91,self.accent,.35,face=face)
        text(sub,x,y+383,44 if v else 35,delay=.72,face='sans')
        d = ImageDraw.Draw(f)
        for j in range(32):
            a = (10+18*pulse)*(1+.72*math.sin(j*.55+t*6))
            bx = x+j*9
            d.line((bx,h-110-a,bx,h-110+a),self.accent,4)
        text('MiniHomeMusic',w-342,h-110,34)
        return f


def render(name, aspect, preview):
    film = Film(name, aspect)
    stem = f'{name}-{aspect}'
    if preview:
        tile = (270,480) if film.vertical else (480,270)
        sheet = Image.new('RGB',(tile[0]*4,tile[1]*2))
        for i in range(8):
            sheet.paste(film.frame(i*120+51).resize(tile), (i%4*tile[0], i//4*tile[1]))
        sheet.save(r.BUILD_DIR / f'{stem}.jpg', quality=92)
        return
    cmd = ['ffmpeg','-v','error','-y','-f','rawvideo','-pix_fmt','rgb24','-s',
           f'{film.w}x{film.h}','-r','30','-i','-', '-i',str(r.OUT_DIR / f'{name}.wav'),
           '-c:v','libx264','-preset','veryfast','-crf','17','-pix_fmt','yuv420p',
           '-c:a','aac','-b:a','256k','-ar','48000','-movflags','+faststart',
           str(r.OUT_DIR / f'{stem}.mp4')]
    with subprocess.Popen(cmd, stdin=subprocess.PIPE) as proc:
        for n in range(960):
            proc.stdin.write(film.frame(n).tobytes())
        proc.stdin.close()
        if proc.wait():
            raise RuntimeError(stem)


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('film', choices=FILMS)
    parser.add_argument('aspect', choices=['16x9','9x16'])
    parser.add_argument('--preview', action='store_true')
    args = parser.parse_args()
    render(args.film, args.aspect, args.preview)
