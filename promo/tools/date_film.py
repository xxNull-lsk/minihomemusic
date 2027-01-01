"""A rainy Friday, a playlist, and a change of plans. 48 or 72 s at 30 fps."""
import argparse
from functools import lru_cache
import math
import subprocess

from PIL import Image, ImageDraw, ImageFilter

import render_promo as r


GOLD = (255, 211, 148)
INK = (17, 29, 48)
SAMPLES = [1, 7, 10, 14, 18, 22, 28, 29, 32, 38, 42, 46]


class DateFilm:
    def __init__(self, aspect):
        from date_room import room
        self.v = aspect == '9x16'
        self.w, self.h = (1080,1920) if self.v else (1920,1080)
        self.size = self.w, self.h
        self.center = self.w//2
        self.land = r.Sequence(r.RAW_DIR/'landscape')
        self.dark, self.light = [room(*self.size, on).convert('RGB') for on in (False,True)]
        self.dark = self.dark.point(lambda c: min(255,1.12*c))
        self.icon = Image.open(r.APP_ICON).convert('RGBA').resize((166,166))
        self.back = self.dark.filter(ImageFilter.GaussianBlur(24)).point(lambda c: c*.47)
        self.end = self.light.filter(ImageFilter.GaussianBlur(32)).point(lambda c: c*.33)

    def line(self, f, msg, y, size, color=r.CREAM, font='serif', opacity=1):
        r.draw_text(f,msg,self.center,y,font,size,color,anchor='mm',alpha=opacity)

    def message(self, f, msg, reply, y, elapsed):
        if elapsed < 0:
            return
        p = r.ease_out(r.ramp(elapsed,0,.4))
        bubble = Image.new('RGBA',(870,128))
        size = 48
        width = r.text_sprite(msg,'sans_bold',size,INK).width + 74
        color = GOLD if reply else r.CREAM
        ImageDraw.Draw(bubble).rounded_rectangle((0,0,width,112),radius=37,fill=color)
        r.draw_text(bubble,msg,width/2,56,'sans_bold',size,INK,anchor='mm')
        x = self.center+444-width if reply else self.center-444
        r.paste(f,bubble,x,y+34*(1-p),p)

    @lru_cache(maxsize=5)
    def capture(self, idx, box, width):
        src = self.land.get(idx)
        if box:
            src = src.crop(box)
        return src.convert('RGB').resize((width,round(src.height*width/src.width)))

    def software(self,t):
        f = self.back.copy()
        v = self.v
        box = None
        width = 982 if v else 1220
        if t < 12:
            self.line(f,'我把她喜欢的几个词',self.h*.28,78)
            self.line(f,'交给 AI 歌单。',self.h*.28+121,86,GOLD)
            for j,word in enumerate(('夜晚','晚风','城市民谣')):
                p = r.ease_out(r.ramp(t,8.7+j*.55,.6))
                x = self.center + (j-1)*(308 if v else 386)
                y = self.h*.65+40*(1-p)
                r.draw_text(f,word,x,y,'sans_bold',62,r.CREAM,anchor='mm',alpha=p)
                if p:
                    ImageDraw.Draw(f).line((x-86*p,y+70,x+86*p,y+70),GOLD,3)
            return f
        if t < 16:
            heading, sub = '她喜欢的晚风，来了。','AI 推荐主题  /  晚风夜行'
            mark, start = ('ai_home',12) if t<12.6 else ('ai_playlist',12.6)
            if v:
                box = (0,0,1130,1030)
            else:
                box = (0,0,1480,954)
        elif t < 20:
            heading, sub = '今晚，不用分一只耳机。','选择播放设备  /  客厅音箱'
            mark, start = 'output_menu',16
            box = (1470,0,1920,275)
            width = 910 if v else 1020
        elif t < 24:
            heading, sub = '让整个客厅，都是晚风。','已切换到客厅音箱'
            mark, start = 'output_speaker',20
        else:
            heading = '「打开客厅灯。」'
            sub = '语音指令测试  /  Home Assistant' if t<27 else '匹配成功  /  已打开客厅灯'
            mark, start = ('voice_test_ready',24) if t<27 else ('voice_result',27)
            box = (616,450,1876,1030)
            width = 982 if v else 1490
        base = self.land.marks[mark]
        last = min(k for k in self.land.marks.values() if k>base)-1
        idx = min(base+round((t-start)*30),last)
        img = self.capture(idx,box,width)
        top = (self.h-img.height)//2 + (70 if v else 82)
        f.paste(img,((self.w-width)//2,top))
        self.line(f,heading,top-(235 if v else 159),75 if v else 66)
        self.line(f,sub,top-(103 if v else 66),43 if v else 35,GOLD,'sans_bold')
        if v and 16<=t<24:
            for i in range(-23,24):
                amp = (12+25*abs(math.sin(i*.47+t*4)))*(1 if t>=20 else .36)
                x = self.center+i*15
                ImageDraw.Draw(f).line((x,1490-amp,x,1490+amp),GOLD,6)
        return f

    def frame(self,n):
        t = n/30
        if 8<=t<29:
            return self.software(t)
        if t>=44:
            f = self.end.copy()
            mid = self.h//2
            r.paste(f,self.icon,self.center-83,mid-270)
            self.line(f,'小家音乐台',mid+4,104)
            self.line(f,'AI 歌单  ×  智能家居',mid+130,46,GOLD,'sans_bold')
            self.line(f,'把约会搬回家',mid+250,57,opacity=r.smoothstep(44.3,45.3,t))
            return f

        if t<8:
            f = self.dark.copy()
        elif t<30:
            f = Image.blend(self.dark,self.light,r.smoothstep(29.08,29.85,t))
        else:
            f = self.light.copy()
        rain = ImageDraw.Draw(f,'RGBA')
        for i in range(174):
            y = (i*197 + t*(392+i%7*34)) % (self.h*.405)
            x = self.w*(.2+.63*((i*137)%179)/179) - .16*y
            rain.line((x,y,x+4,y-24),(180,217,243,22+i%37),1)
        if 30<=t<44:
            zoom = .024*r.smoothstep(30,44,t)
            dx, dy = self.w*zoom, self.h*zoom
            f = f.resize(self.size,Image.Resampling.BILINEAR,box=(dx,dy,self.w-dx,self.h-dy))
        y = 310 if self.v else 148
        if t<8:
            self.line(f,'周五  19:42',y-80,36,GOLD,'sans_bold')
            self.line(f,'说好今晚去江边听歌。',y+15,78)
            self.message(f,'雨这么大，改天吧？',False,y+113,t-2)
            self.message(f,'来我家，我有个主意。',True,y+251,t-4.8)
        elif t<34:
            self.line(f,'灯亮了。',y,78,opacity=r.smoothstep(29.9,30.6,t))
            self.line(f,'茶也刚好。',y+110,72,GOLD,opacity=r.smoothstep(31,31.7,t))
        elif t<40:
            self.line(f,'她一进门，笑了。',y-25,63,opacity=r.smoothstep(34,34.65,t))
            self.line(f,'「你把晚风也请来了？」',y+100,77,GOLD,opacity=r.smoothstep(35.3,36,t))
        else:
            self.line(f,'雨没停。约会也没取消。',y+48,77,opacity=r.smoothstep(40,40.8,t))
        return f


# Source marks, story beats and detail crops in the 1920x1200 capture.
# Landscape pushes in on the control; portrait keeps the full UI above its detail.
BEATS = [
    (6, 'weather_rain_day', '窗外的雨，落进了播放器。', '实时天气背景', (0,0,1080,585)),
    (10, 'editor', '她说，最喜欢江边的晚风。', 'AI 歌单  /  夜晚、晚风、城市民谣', None),
    (13, 'editor', '那就让晚风，每晚八点来。', '每天 20:00  /  定时刷新', None),
    (16, 'ai_home', '今晚，先听听 AI 挑了什么。', '选择主题  /  晚风夜行', (0,338,620,730)),
    (18, 'ai_playlist', '第一首，恰好叫《晚风》。', 'AI 推荐  /  四首歌', (395,465,1215,1000)),
    (21, 'ai_menu', '想换一批？随时都行。', '更多操作  /  刷新歌单', (643,235,1243,820)),
    (23, 'search', '等等，她最爱的是现场版。', '在线搜歌', (380,0,1430,510)),
    (24, 'search_typed', '等等，她最爱的是现场版。', '搜索  /  晚风', (380,0,1430,510)),
    (25, 'search_results', '找到了，那晚一起听的版本。', '搜索结果  /  晚风 (Live)', (385,180,1185,600)),
    (27.5, 'search_playing', '就是这一首。', '点播现场版', (400,224,1050,532)),
    (30, 'output_menu', '今晚，不用分一只耳机。', '播放设备  /  客厅音箱', (1450,0,1920,285)),
    (33, 'output_speaker', '让整个客厅，都是晚风。', '已切换到客厅音箱', (1450,0,1920,285)),
    (36, 'voice_plugins', '还差一盏灯。', '语音插件  /  Home Assistant', (732,365,1902,1030)),
    (39, 'voice_test_ready', '「打开客厅灯。」', '测试语音指令', (741,492,1891,964)),
    (42, 'voice_result', '「打开客厅灯。」', '匹配成功  /  已打开客厅灯', (740,680,1888,979)),
    (50, 'queue', '「再听一遍原版吧。」', '播放队列  /  晚风', (400,175,1240,743)),
    (53, 'cover', '「这张封面，还记得吗？」', '正在播放  /  封面', (760,163,1552,970)),
    (56, 'lyrics', '唱到这一句，她也跟着唱。', '同步歌词', (670,284,1640,900)),
    (60, 'vinyl', '「你把晚风也请来了？」', '黑胶唱片', None),
    (64, 'vinyl', '雨没停。约会也没取消。', '黑胶唱片', None),
]


class ExtendedDate(DateFilm):
    def __init__(self, aspect):
        super().__init__(aspect)
        from suite_effects import Effects
        self.effects = Effects(self.land)
        editor = Image.open(r.BUILD_DIR/'date-ai.png').convert('RGB')
        self.form = editor.crop((440,610,1720,2270))
        self.editor = self.form.resize((1020,1323) if self.v else (694,900))
        self.fields = [self.form.crop(b).resize((922,round((b[3]-b[1])*922/1280)))
                       for b in [(0,0,1280,627),(0,936,1280,1660)]]

    def editor_view(self, f, t):
        # Keep the theme editor legible, with a separate close-up of the active field.
        if self.v:
            f.paste(self.editor,(30,397))
            top, bottom = (540,744) if t<13 else (1126,1556)
            ImageDraw.Draw(f).rounded_rectangle((39,top,1040,bottom),18,outline='#c67527',width=4)
        else:
            f.paste(self.editor, (128,135))
            detail = self.fields[int(t>=13)]
            f.paste(detail,(864,585-detail.height//2))

    def frame(self,n):
        t = n/30
        if t<6:
            return super().frame(n if t<3 else 90+(n-90)*5/3)
        if 45<=t<50:
            # Keep the original lamp transition, then hold her entrance until the queue.
            # Save the line about the evening breeze for the vinyl scene.
            if t<48:
                return super().frame((t-16+max(0,t-46))*30)
            return super().frame((34+(t-48)*.64)*30)
        if t>=68:
            return super().frame(n-24*30)
        start, mark, title, caption, box = next(b for b in reversed(BEATS) if t>=b[0])
        f = (self.end if t>=50 else self.back).copy()
        if self.v:
            self.line(f,title,171,66)
            self.line(f,caption,295,44,GOLD,'sans_bold')
        else:
            r.draw_text(f,title,144,61,'serif',52,anchor='lm')
            r.draw_text(f,caption,1776,65,'sans_bold',36,GOLD,anchor='rm')
        if mark=='editor':
            self.editor_view(f,t)
            return f
        if mark=='vinyl':
            img = self.effects.vinyl(n-1800)
            if self.v:
                # Keep the tabs and player visible above a large view of the turning label.
                box = (760,233,1552,1010)
        else:
            base = self.land.marks[mark]
            last = min(k for k in self.land.marks.values() if k>base)-1
            idx = min(base+n-round(start*30),last)
            img = self.land.get(idx)
        if self.v:
            f.paste(img.convert('RGB').resize((1024,640)),(28,388))
            width = min(970,round(737*(box[2]-box[0])/(box[3]-box[1])))
            detail = img.crop(box).convert('RGB')
            height = round(detail.height*width/detail.width)
            f.paste(detail.resize((width,height)),((1080-width)//2,1447-height//2))
        else:
            # Preserve the frame ratio as the camera moves from the whole app to a control.
            crop = (0,0,1920,1200)
            if box and mark not in ('search','search_typed','weather_rain_day'):
                left, top, right, bottom = box
                target = max(right-left,(bottom-top)*1.6,680)
                # Keep the selected device in place across the menu dismissal.
                amount = 1 if mark=='output_speaker' else r.smoothstep(.35,1.08,t-start)
                width = round(1920+(target-1920)*amount)
                height = round(width/1.6)
                x = round(min(max((left+right-width)/2,0),1920-width))
                y = round(min(max((top+bottom-height)/2,0),1200-height))
                crop = (x,y,x+width,y+height)
            view = img.resize((1488,930)) if mark=='vinyl' else self.capture(idx,crop,1488)
            f.paste(view,(216,117))
        return f


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('aspect',choices=('16x9','9x16'))
    parser.add_argument('--preview',action='store_true')
    parser.add_argument('--extended',action='store_true')
    args = parser.parse_args()
    film = (ExtendedDate if args.extended else DateFilm)(args.aspect)
    name = 'date-plus' if args.extended else 'date'
    stem = name+'-'+args.aspect
    if args.preview:
        from verify_promo import make_contact_sheet
        times = [5,8,11,15,17.5,20,22.5,26.5,29,32,35,38,41,44,47,52,55,59,63,70] if args.extended else SAMPLES
        make_contact_sheet([film.frame(round(t*30)) for t in times],list(map(str,times)),4,
                           270 if film.v else 480,r.BUILD_DIR/(stem+'.jpg'))
    else:
        cmd = ['ffmpeg','-v','error','-y','-f','rawvideo','-pix_fmt','rgb24',
               '-s',f'{film.w}x{film.h}','-r','30','-i','-', '-i',str(r.AUDIO_DIR/(name+'.wav')),
               '-c:v','libx264','-preset','veryfast','-crf','16','-pix_fmt','yuv420p',
               '-c:a','aac','-b:a','256k','-movflags','+faststart',str(r.OUT_DIR/(stem+'.mp4'))]
        with subprocess.Popen(cmd,stdin=subprocess.PIPE) as proc:
            for n in range((72 if args.extended else 48)*30):
                proc.stdin.write(film.frame(n).tobytes())
            proc.stdin.close()
            if proc.wait():
                raise RuntimeError(stem)
