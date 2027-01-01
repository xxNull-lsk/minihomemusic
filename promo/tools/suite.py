"""Render the listening, smart home and complete editions from shared chapters."""
import argparse
from functools import lru_cache
import math
import subprocess

import numpy as np
from PIL import Image, ImageDraw

import render_promo as r


# Each chapter lasts eight seconds. Cut on the action, then hold the result.
# Entries are (output frame, capture mark, caption). No interpolation across UI changes.
CHAPTERS = {
    'library': ('从一首喜欢的歌开始', [
        (0, 'home', '打开音乐库'), (75, 'playing', '点播《晚风》'),
        (155, 'queue', '看看接下来听什么')]),
    'search': ('同一首歌，换个听法', [
        (0, 'search', '打开在线搜歌'), (37, 'search_typed', '输入「晚风」'),
        (75, 'search_results', '找到现场版'), (155, 'search_playing', '播放《晚风 (Live)》')]),
    'ai': ('AI 歌单，随心所欲', [
        (0, 'ai_home', '今晚，想听一点城市民谣'), (54, 'ai_playlist', '选个主题：晚风夜行'),
        (165, 'ai_menu', '定时推荐，也能手动刷新')]),
    'mobile': ('把喜欢的歌带出门', [
        (0, 'home', '打开手机曲库'), (48, 'playing', '点播《星河入梦》'),
        (99, 'now_playing', '展开正在播放'), (168, 'lyrics', '跟着歌词，轻轻唱')]),
    'speaker': ('回到家，摘下耳机', [
        (0, 'ai_playlist', '电脑正在播放'), (55, 'output_menu', '选择客厅音箱'),
        (130, 'output_speaker', '把歌放给家人听'), (180, 'output_settings', '查看播放与输出')]),
    'voice': ('一句话，点亮客厅', [
        (0, 'voice_plugins', '打开语音插件'), (75, 'voice_test_ready', '测试指令：打开客厅灯'),
        (140, 'voice_result', '匹配成功，客厅灯亮了')]),
    'player': ('一首歌的三个视角', [
        (0, 'queue', '从播放队列开始'), (66, 'cover', '看看封面'),
        (150, 'lyrics', '读一句喜欢的词')]),
    'weather': ('窗外一日，屏上八秒', []),
    'vinyl': ('让时间，慢一拍', []),
    'duo': ('多屏合一，随心而行', [
        (0, 'playing', '从桌面到掌心，共用一座曲库'), (120, 'queue', '在每一块屏幕上，听你喜欢')]),
}
EDITIONS = {
    'seasons': ('听见时间', '从风云变换，到一圈黑胶', ['player', 'weather', 'vinyl']),
    'home': ('回家，有声有光', '手机点歌，客厅听歌，一句话开灯', ['mobile', 'speaker', 'voice']),
    'journey': ('从一首歌到一个家', '小家音乐台  /  完整体验', list(CHAPTERS)),
}


class Suite:
    def __init__(self, aspect):
        self.v = aspect == '9x16'
        self.size = (1080, 1920) if self.v else (1920, 1080)
        self.w, self.h = self.size
        self.work = r.BUILD_DIR / 'suite' / aspect
        self.work.mkdir(parents=True, exist_ok=True)
        self.land = r.Sequence(r.RAW_DIR / 'landscape')
        self.port = r.Sequence(r.RAW_DIR / 'portrait')
        self.phone = r.Phone(self.port, 620 if self.v else 442)
        self.small = r.Phone(self.port, 318 if self.v else 332)
        self.icon = Image.open(r.APP_ICON).convert('RGBA').resize((194, 194))
        self.sky = r.WeatherBackdrop(*self.size, self.v)
        self.effects = None

    @lru_cache(maxsize=3)
    def background(self, mood):
        y, x = np.mgrid[0:1:240j, 0:1:240j]
        colors = {'blue': ([25, 78, 115], [31, 123, 108]),
                  'warm': ([106, 52, 65], [141, 82, 48]),
                  'night': ([23, 31, 66], [56, 49, 85])}
        a, b = colors[mood]
        rgb = [9,15,27] + np.exp(-5*((x-.1)**2+(y-.7)**2))[...,None]*a
        rgb += np.exp(-6*((x-.98)**2+(y-.45)**2))[...,None]*b
        return Image.fromarray(rgb.astype('uint8')).resize(self.size)

    def title(self, key, n):
        w, h = self.size
        end = key == 'end'
        f = self.background({'seasons':'night','home':'warm'}.get(key,'blue')).copy()
        if end:
            mid = h//2
            r.paste(f, self.icon, w/2-97, mid-283)
            r.draw_text(f,'小家音乐台',w/2,mid+14,'serif',106,anchor='mm')
            r.draw_text(f,'MiniHomeMusic',w/2,mid+130,'sans',45,r.MINT,anchor='mm')
            r.draw_text(f,'随时随地，静享一刻宁静',w/2,mid+264,'sans',52,
                        anchor='mm',alpha=r.smoothstep(0,.8,n/30))
        else:
            title, sub, _ = EDITIONS[key]
            side = 298 if self.v else 320
            mid = h*.42 if self.v else h*.37
            covers = {'home':'efabd','seasons':'cabde','journey':'abcde'}[key][:3 if self.v else 5]
            for i, letter in enumerate(covers):
                x = w/2 + (i-len(covers)//2)*side*1.07 - side/2
                y = mid-side/2 + 34*math.sin(i+n/50)
                r.paste(f, r.cover_sprite(f'local_{letter}.png',side),x,y)
            r.draw_text(f,'MiniHomeMusic',w/2,mid-side/2-105,'sans_bold',38,r.CREAM,3,'mm')
            r.draw_text(f,title,w/2,mid+side/2+163,'serif',98,anchor='mm')
            r.draw_text(f,sub,w/2,mid+side/2+292,'sans',44,anchor='mm',alpha=r.smoothstep(.15,.85,n/30))
        return f

    @lru_cache(maxsize=6)
    def desktop(self, idx, width):
        return self.land.get(idx).convert('RGB').resize((width, round(width*.625)))

    def frame(self, key, n):
        if key not in CHAPTERS:
            return self.title(key,n)
        title, cuts = CHAPTERS[key]
        w,h = self.size
        v = self.v
        mood = 'warm' if key in ('voice','speaker') else 'night' if key=='vinyl' else 'blue'
        f = self.background(mood).copy()
        width = 1000 if v else 1360
        accent = r.AMBER if mood == 'warm' else r.MINT
        if cuts:
            seq = self.port if key == 'mobile' else self.land
            step = max(j for j, cut in enumerate(cuts) if n >= cut[0])
            start, mark, caption = cuts[step]
            base = seq.marks[mark]
            limit = min(idx for idx in seq.marks.values() if idx > base)
            # Play the transition at capture speed, then leave a stable reading interval.
            idx = base + min(n-start, limit-base-1)
            if key != 'mobile':
                img = self.desktop(idx, (958 if v else 1152) if key=='duo' else width)
        else:
            import suite_effects
            if self.effects is None:
                self.effects = suite_effects.Effects(self.land)
            if key == 'weather':
                state = suite_effects.state(n)
                meta = r.WEATHER_META[state]
                caption = meta['label'] + '   ' + meta['temp']
                # All post-production clouds, lightning and shading stay BEHIND the opaque client.
                f = self.sky.render(state,n/22).convert('RGB').point(lambda c: c*.42)
                raw = self.effects.weather(n)
            else:
                caption = '黑胶转着，世界静了。'
                raw = self.effects.vinyl(n)
            img = raw.resize((width,round(width*.625)))

        if key=='mobile':
            self.phone.render(f,idx,(w-self.phone.ow)//2 if v else 1170,410 if v else 86)
        elif key=='duo':
            f.paste(img, (61,496) if v else (180,207))
            self.small.render(f, 86 if n<120 else 144, 369 if v else 1380,1124 if v else 209)
        else:
            f.paste(img, ((w-width)//2, (h-img.height)//2 + (0 if v else 40)))

        if v:
            r.draw_text(f,title,w/2,235 if key=='mobile' else 304,'serif',82,anchor='mm')
            r.draw_text(f,caption,w/2,349 if key=='mobile' else 430,'sans_bold',46,accent,anchor='mm')
        elif key=='mobile':
            r.draw_text(f,title,170,462,'serif',91,anchor='lm')
            r.draw_text(f,caption,170,613,'sans_bold',50,accent,anchor='lm')
        else:
            r.draw_text(f,title,280,84,'serif',62,anchor='lm')
            r.draw_text(f,caption,1640,88,'sans_bold',38,accent,anchor='rm')

        if cuts and key!='duo':
            # Small chapter markers live outside the capture, never over the controls.
            x,y = (110,1780) if v else (170,747) if key=='mobile' else (280,1040)
            d = ImageDraw.Draw(f)
            length = (860 if v else 650 if key=='mobile' else 1360) / len(cuts)
            for j in range(len(cuts)):
                d.line((x+j*length,y,x+(j+1)*length-10,y),accent if j<=step else '#526573',5)
            if v and key!='mobile':
                for j, (_, _, action) in enumerate(cuts):
                    color = accent if j==step else r.MUTED
                    r.draw_text(f,f'0{j+1}',120,1390+j*90,'sans',36,color,anchor='lm')
                    r.draw_text(f,action,226,1390+j*90,'sans_bold' if j==step else 'sans',42,color,anchor='lm')
        elif v and not cuts:
            r.draw_text(f,'动态天气背景' if key=='weather' else '黑胶唱片特效',w/2,1500,
                        'sans',42,r.CREAM,5,anchor='mm')
        return f

    def encode(self, key):
        cmd = ['ffmpeg','-loglevel','error','-y','-f','rawvideo','-pix_fmt','rgb24',
               '-s',f'{self.w}x{self.h}','-r','30','-i','-', '-c:v','libx264',
               '-preset','veryfast','-crf','16','-pix_fmt','yuv420p',str(self.work/f'{key}.mp4')]
        with subprocess.Popen(cmd, stdin=subprocess.PIPE) as proc:
            for n in range(240 if key in CHAPTERS else 120):
                proc.stdin.write(self.frame(key,n).tobytes())
            proc.stdin.close()
            if proc.wait():
                raise RuntimeError(key)

    def assemble(self):
        for name, (_, _, chapters) in EDITIONS.items():
            parts = [name, *chapters, 'end']
            playlist = ''.join(f"file 'file:{key}.mp4'\n" for key in parts)
            subprocess.run(['ffmpeg','-loglevel','error','-y','-f','concat','-safe','0',
                            '-protocol_whitelist','file,pipe','-i','pipe:0',
                            '-i',str(r.AUDIO_DIR/f'{name}.wav'),'-c:v','copy','-c:a','aac',
                            '-b:a','256k','-movflags','+faststart',str(r.OUT_DIR/f'{name}-{self.work.name}.mp4')],
                           input=playlist.encode(), cwd=self.work,check=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('aspect',choices=['16x9','9x16'])
    parser.add_argument('--chapters',nargs='+',choices=[*CHAPTERS,*EDITIONS,'end'])
    parser.add_argument('--mux',action='store_true',help='reuse previously rendered chapters')
    args = parser.parse_args()
    suite = Suite(args.aspect)
    if not args.mux:
        for key in args.chapters or [*EDITIONS,'end',*CHAPTERS]:
            suite.encode(key)
    if not args.chapters:
        suite.assemble()
