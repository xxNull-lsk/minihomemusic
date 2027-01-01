"""Rain duet: a 56-second picture-led cut of the Friday date."""
import argparse
import math
import subprocess
from functools import lru_cache

from PIL import Image, ImageDraw, ImageFilter

from date_film import DateFilm, GOLD
from suite_effects import Effects
import render_promo as r


# Leave the first three raindrops, messages, doorbell and record to speak for themselves.
THOUGHTS = [
    (3.25, 7.55, '盼了一周的约会，偏偏赶上了雨。'),
    (12.35, 16.9, '她爱听民谣，我让 AI 照着她的喜好选歌。'),
    (17.55, 22.75, '第一首，竟是我们初见那晚的《晚风》。'),
    (24.05, 29.25, '切到客厅音箱，今晚不用分一只耳机了。'),
    (30.4, 34.75, '手里端着茶，喊一声就能开灯。'),
    (40.45, 44.65, '没说出口的话，正好写在歌词里。'),
]


def camera(image, size, center, width):
    """One continuous camera move, with a floating point crop to avoid stepping."""
    height = width * size[1] / size[0]
    x = max(0, min(image.width-width, center[0]-width/2))
    y = max(0, min(image.height-height, center[1]-height/2))
    return image.resize(size, Image.Resampling.BILINEAR, (x,y,x+width,y+height))


class RainFilm(DateFilm):
    def __init__(self, aspect, thoughts=False, scene=False):
        super().__init__(aspect)
        self.scene = scene
        self.thoughts = thoughts or self.scene
        self.reserve = self.thoughts and not self.v
        if self.scene:
            from date_room import room
            self.closed_lit = room(*self.size,True,closed=True)
            self.closed_dark = room(*self.size,False,closed=True)
        from rain_glass import Glass
        self.glass = Glass(*self.size)
        self.effects = Effects(self.land)
        self.editor = Image.open(r.BUILD_DIR/'date-ai.png').convert('RGB')
        self.shade = Image.new('RGB',self.size,(5,14,29))
        # A narrow metal tablet edge distinguishes the device from the app itself.
        self.bezel = Image.new('RGBA',(1980,1260))
        d = ImageDraw.Draw(self.bezel)
        d.rounded_rectangle((0,0,1979,1259),54,'#738ca1',outline='#b9ccdb',width=3)
        d.rounded_rectangle((5,5,1974,1254),51,'#0a111c')
        d.ellipse((986,10,994,18),'#344455')
        self.screen_mask = r.rounded_mask(1920,1200,24)

    def tablet(self, f, screen, width, mid, center=None):
        shell = self.bezel.copy()
        shell.paste(screen,(30,30),self.screen_mask)
        width = round(width)
        height = round(width*7/11)
        x,y = (center or self.center)-width//2, round(mid-height/2)
        r.paste(f,shell.resize((width,height),Image.Resampling.BILINEAR),x,y)

    def raw(self,mark,t,duration):
        start = self.land.marks[mark]
        end = min(i for i in self.land.marks.values() if i>start)-1
        return self.land.get(start+round(r.clamp(t/duration)*(end-start))).convert('RGB')

    def rainy_screen(self,t):
        screen = self.raw('weather_rain_day',t-2.35,10)
        d = ImageDraw.Draw(screen,'RGBA')
        for i in range(158):
            y = (t*(350+i%16*14)+i*183)%1025
            x = (i*787-.16*y)%1920
            # Keep post-production streaks in the sky and out of the song rows.
            if y<342 and (x<360 or x>1050):
                d.line((x,y,x+6,y-38),(246,253,255,162),2)
        return screen

    def rain(self,t):
        # The same drops carry the eye from the glass into the rainy player.
        f = self.glass.frame(min(12,t))
        if t<2.35:
            return f
        rise = r.smoothstep(2.35,4.4,t)
        retreat = r.smoothstep(7.1,8.65,t)
        screen = self.rainy_screen(t)
        width = (924 if self.v else 1360) + 92*r.smoothstep(4,7,t) - (66 if self.v else 374)*retreat
        mid = self.h*(.51+.16*retreat) + (1-rise)*self.h*.95
        if self.reserve:
            width -= 90*(1-retreat)
            mid += 50*(1-retreat)
        self.tablet(f,screen,width,mid)
        if t>=8:
            y = 360 if self.v else 52
            self.message(f,'下雨了，还去江边吗？',False,y,t-8)
            self.message(f,'来我家，听雨吧。',True,y+139,t-9.85)
        return f

    @lru_cache(maxsize=2)
    def soft_room(self,lit):
        return (self.light if lit else self.dark).filter(ImageFilter.GaussianBlur(12))

    def selection(self,t):
        # No instructional titles: let the fields, cover and device names tell the story.
        f = self.soft_room(False).copy()
        if t<16.6:
            p = r.smoothstep(12,16.6,t)
            if self.v:
                size = (1010,1310)
                img = camera(self.editor,size,(1080,1440),1320-35*p)
            else:
                size = (1540,852)
                img = camera(self.editor,size,(1080,947+p*30),1300-45*p)
            f.paste(img,((self.w-img.width)//2,(self.h-img.height)//2))
        elif t<21:
            img = self.raw('ai_playlist',t-16.6,4.4)
            p = r.smoothstep(16.6,21,t)
            if self.v:
                img = camera(img,(1000,1450),(703,550+120*p),774)
                f.paste(img,(40,235))
            else:
                size = (1520,894) if self.reserve else (1640,964)
                img = camera(img,size,(743,535+75*p),1740-390*p)
                f.paste(img,(200,140) if self.reserve else (140,58))
        elif t<24:
            img = self.raw('cover',t-21,3)
            p = r.smoothstep(21,24,t)
            if self.v:
                img = camera(img,(990,1350),(1156,610),852-65*p)
                f.paste(img,(45,285))
            elif self.reserve:
                self.tablet(f,img,1390-100*p,584)
            else:
                self.tablet(f,img,1590-171*p,540)
        else:
            p = r.smoothstep(23.95,26.8,t)
            img = self.raw('output_menu',t-24,2) if t<26 else self.raw('output_speaker',t-26,1)
            size = (966,654) if self.v else (1340,792)
            detail = camera(img,size,(1690,128),661-110*p)
            f.paste(detail,((self.w-size[0])//2,(self.h-size[1])//2))
        return f

    def room_shot(self,t):
        w,h = self.size
        p = r.smoothstep(34.03,34.87,t)
        if 0<p<1:
            f = Image.blend(self.dark,self.light,p)
        else:
            f = (self.light if p else self.dark).copy()
        d = ImageDraw.Draw(f,'RGBA')
        for j in range(185):
            y = (132*j+t*(322+j%10*20))%(h*.372)
            x = (.23+.59*((j*103)%181)/181)*w-y*.13
            d.line((x,y,x+4,y-22),(181,212,246,64),1)
        if self.scene and t>=57:
            # Reveal both panels together. The lamp follows the same trigger,
            # but reaches its unlit state before the curtain motor stops.
            progress = r.smoothstep(57,60.35,t)
            off = r.smoothstep(57,59.15,t)
            f = Image.blend(f,self.dark,off)
            fabric = Image.blend(self.closed_lit,self.closed_dark,off)
            if progress>=1:
                f = fabric
            else:
                edges = Image.new('L',self.size)
                pen = ImageDraw.Draw(edges)
                for side in (-1,1):
                    outside = w if side==1 else 0
                    edge = []
                    for j in range(33):
                        y = j/32
                        # The open drapes already cover the outer tenth of the window.
                        depth = .1 + progress*.405 + .008*math.sin(math.pi*progress)*math.sin(5*y+t)
                        edge.append((outside-side*w*depth,y*h))
                    pen.polygon([(outside,0),*edge,(outside,h)],fill=255)
                f.paste(fabric,(0,0),edges.filter(ImageFilter.GaussianBlur(1.2)))
            d = ImageDraw.Draw(f,'RGBA')
        # A small breathing status light on the illustrated speaker.
        a = min(.129*w,.121*h)
        x,y = .775*w,.858*h-.22*a
        glow = .5+.5*math.sin(2*math.pi*(t-26)*1.25)
        r.paste_glow(f,x,y,round(16+glow*12),(125,236,255),142)
        d.ellipse((x-3,y-3,x+3,y+3),'#d0fff9')
        if t<31:
            k = r.smoothstep(26.65,30,t)
            return camera(f,self.size,(x-w*.08*k,y-a*.5),w*(.36+.19*k))
        if t<37.5:
            k = r.smoothstep(34,37.5,t)
            scale = (.57 if self.v else .45)
            return camera(f,self.size,(w*(.22+.28*k),h*.5),w*(scale+(1-scale)*k))
        if t>=48:
            k = r.smoothstep(48,52.4,t)
            return camera(f,self.size,(w*(.43+.06*k),h*(.84-.34*k)),w*(.46+.54*k))
        return f

    def player(self,t):
        if t<44:
            img = self.raw('lyrics',t-40,4)
        else:
            img = self.effects.vinyl(min(239,round(30*(t-44))))
        f = self.soft_room(True).copy()
        if self.v:
            close = camera(img,(1010,1190),(1156,600),1016-38*r.smoothstep(44,48,t))
            f.paste(close,(35,365))
        elif self.reserve:
            p = r.smoothstep(44,48,t)
            self.tablet(f,img,1350+215*p,585-45*p)
        else:
            self.tablet(f,img,1430+155*r.smoothstep(40,48,t),540)
        return f

    def shot(self,key,t):
        if key=='rain':
            return self.rain(t)
        if key=='music':
            return self.selection(t)
        if key=='voice':
            f = self.soft_room(False).copy()
            mark = 'voice_test_ready' if t<32.45 else 'voice_result'
            img = self.raw(mark,t-(30 if t<32.45 else 32.45),1.2)
            box = (740,494,1898,990)
            width = 988 if self.v else 1420
            detail = img.crop(box).resize((width,round(width*496/1158)))
            f.paste(detail,((self.w-width)//2,(self.h-detail.height)//2))
            return f
        if key=='player':
            return self.player(t)
        f = self.room_shot(t)
        if key=='home':
            # Hand the room back to the lamp as the switch clicks.
            if 37.5<=t<=40.5:
                opacity = r.smoothstep(37.5,38.2,t)*(1-r.smoothstep(39.6,40.4,t))
                self.line(f,'「你把晚风也请来了？」',self.h*.22,73,GOLD,opacity=opacity)
        if key=='tea':
            fade = r.smoothstep(51.8,52.25,t) if self.couple else r.smoothstep(52.3,53,t)
            opacity = r.smoothstep(49.6,50.4,t)*(1-fade)
            self.line(f,'雨没停。约会也没取消。',self.h*.20,73,opacity=opacity)
        if key=='end':
            f = Image.blend(f,self.shade,.58)
            y = self.h*.36
            r.paste(f,self.icon,self.center-83,y-177)
            self.line(f,'小家音乐台',y+78,94)
            self.line(f,'MiniHomeMusic',y+183,42,GOLD,'sans')
        return f

    def picture(self,n):
        t = n/30
        if self.scene and t>=52:
            return self.finale(t)
        # Short dissolves bridge location changes. Cut on the beat within the app.
        key = 'rain'
        for at, duration, nxt in [(12,.86,'music'),(27,.52,'home'),(30,.6,'voice'),
                                  (33.72,.44,'home'),(40,.78,'player'),(48.7,1.4,'tea'),(52.65,.9,'end')]:
            if t<at-duration/2:
                break
            if t<at+duration/2:
                return Image.blend(self.shot(key,t),self.shot(nxt,t),r.smoothstep(at-duration/2,at+duration/2,t))
            key = nxt
        return self.shot(key,t)

    @lru_cache(maxsize=2)
    def scene_card(self, state):
        img = Image.open(r.BUILD_DIR/f'scene-{state}.png').crop((40,1400,2120,2000)).convert('RGB')
        width = 1010 if self.v else 1540
        return img.resize((width,round(width*img.height/img.width)))

    def finale(self,t):
        if t<56.95:
            f = self.soft_room(True).copy()
            card = self.scene_card('ready' if t<55 else 'result')
            top = (self.h-card.height)//2+56
            f.paste(card,((self.w-card.width)//2,top))
            self.line(f,'自定义情景模式',top-240,42,GOLD,'sans_bold')
            self.line(f,'「小爱同学，开启听雨模式。」',top-130,
                      61 if self.v else 62)
            if t<52.65:
                return Image.blend(self.shot('tea',t),f,r.smoothstep(52,52.65,t))
            if t>56.35:
                return Image.blend(f,self.room_shot(t),r.smoothstep(56.35,56.95,t))
            return f
        if t>=63.1:
            return self.shot('end',t)
        f = self.room_shot(t)
        alpha = r.smoothstep(57.6,58.4,t)*(1-r.smoothstep(61.7,62.6,t))
        self.line(f,'一句话，合上窗帘，熄了灯。',self.h*.18,60,opacity=alpha)
        self.line(f,'只留下雨声，和我们的歌。',self.h*.18+94,59,GOLD,
                  opacity=alpha*r.smoothstep(59,59.8,t))
        if t>62.2:
            return Image.blend(f,self.shot('end',t),r.smoothstep(62.2,63.1,t))
        return f

    def frame(self,n):
        frame = self.picture(n)
        if self.thoughts:
            t = n/30
            for start, end, text in THOUGHTS:
                if start <= t < end:
                    alpha = r.smoothstep(start,start+.38,t)*(1-r.smoothstep(end-.38,end,t))
                    size = 47 if self.v else 44
                    y = 145 if self.v else 64
                    self.line(frame,text,y+3,size,(4,10,26),'serif',alpha)
                    self.line(frame,text,y,size,(255,239,209),'serif',alpha)
                    break
        return frame


class Together(RainFilm):
    """Follow both sides of the invitation until the doorbell brings them together."""

    def __init__(self, aspect, classic=False):
        super().__init__(aspect,refined=True,classic=classic)
        self.classic = classic
        from rain_cast import actor
        self.actor = lru_cache(maxsize=32)(actor)

    @staticmethod
    @lru_cache(maxsize=2)
    def canopy(width):
        # Scalloped umbrella with alternating silk panels. Its shaft sits to the
        # right of the face; the lower edge stays above the hair.
        cap = Image.new('RGBA',(2400,600))
        d = ImageDraw.Draw(cap)
        d.rounded_rectangle((1187,8,1213,104),13,'#ecb175')
        for i,col in enumerate(['#a94552','#dc6364','#f88876','#f77a70','#d85660','#a84159']):
            left = i*400
            edge = []
            for j in range(81):
                u = j/80
                y = 55+515*u**1.95
                edge.append((1200+(left-1200)*u,y))
            hem = [(left+400*j/50,570-54*math.sin(math.pi*j/50)) for j in range(51)]
            right = [(1200+(left+400-1200)*j/80,55+515*(j/80)**1.95) for j in range(80,-1,-1)]
            d.polygon(edge+hem+right,col)
            d.line(edge,'#ffb490',5)
            d.line(hem,'#ffcd9e',9)
        return cap.resize((width,width//4),Image.Resampling.LANCZOS)

    @lru_cache(maxsize=48)
    def portrait(self,woman,pose,expression,width):
        return self.actor(woman,pose,expression,classic=self.classic).resize((width,round(width*1.375)),Image.Resampling.LANCZOS)

    def person(self,f,t,woman,pose,cx,width,expression='smile',walk=False):
        if (t+(.42 if woman else 0))%3.25<.14:
            expression='blink'
        img = self.portrait(woman,pose,expression,width)
        # Frame the half-length portraits from below the waist cut.
        y = self.h-img.height+round(width*.09 + (12*math.sin(t*10) if walk else 5*math.sin(t*3)))
        x = round(cx-width/2)
        if pose=='umbrella':
            cap = self.canopy(round(width*1.64))
            pole = x+round(.875*width)
            ImageDraw.Draw(f).line((pole,y-cap.height//2,pole,y+4),'#d0a079',7)
            r.paste(f,cap,pole-cap.width//2,y-cap.height-6)
        r.paste(f,img,x,y)

    def street(self,t):
        f = self.glass.frame(t-20 if t>12 else t)
        walk = t>12
        p = r.smoothstep(21,24,t) if walk else r.smoothstep(0,3.2,t)
        cx = self.w*((.53 if self.v else .66)-(.19 if walk else .055)*p)
        self.person(f,t,True,'umbrella',cx,922 if self.v else 578,
                    'smile' if walk else 'worry',walk)
        rain = ImageDraw.Draw(f,'RGBA')
        for i in range(80):
            y = (t*(670+i%9*70)+i*99)%self.h
            x = (i*283-.16*y)%self.w
            rain.line((x,y,x+10,y-62),(223,239,255,86),2)
        return f

    def screen_with_host(self,f,t,screen,pose,expression):
        max_w,max_h = (990,803) if self.v else (1220,820)
        scale = min(max_w/screen.width,max_h/screen.height)
        size = round(scale*screen.width),round(scale*screen.height)
        x,y = (540,648) if self.v else (1254,568)
        f.paste(screen.resize(size,Image.Resampling.BICUBIC),(x-size[0]//2,y-size[1]//2))
        self.person(f,t,False,pose,421 if self.v else 306,641 if self.v else 684,expression)

    def beat(self,key,t):
        if key=='street':
            return self.street(t)
        if key=='rain':
            f = self.glass.frame(t)
            p = r.smoothstep(3,5.1,t)
            self.tablet(f,self.rainy_screen(t),(982 if self.v else 1240)*(.91+.09*p),
                        (641 if self.v else 564)+72*(1-p),540 if self.v else 1250)
            self.person(f,t,False,'phone',398 if self.v else 315,704,'down')
            return f
        if key=='messages':
            f = self.soft_room(False).copy()
            outer = self.glass.frame(t)
            f.paste(outer.crop((self.center,0,self.w,self.h)),(self.center,0))
            for woman in (False,True):
                cx = self.w*(.74 if woman else .26)
                self.person(f,t,woman,'phone',cx,567 if self.v else 556,
                            'smile' if t>10.25 else 'down')
            y = 516 if self.v else 72
            self.message(f,'下雨了，还去江边吗？',True,y,t-8)
            self.message(f,'来我家，听雨吧。',False,y+150,t-9.85)
            return f
        if key=='ai':
            f=self.soft_room(False).copy()
            if t<16.6:
                screen = self.editor.crop((445,620,1715,1400))
            else:
                screen = self.raw('ai_playlist',t-16.6,4.4).crop((0,0,1310,999))
            self.screen_with_host(f,t,screen,'tap' if t<16.6 else 'listen',
                                  'sing' if 18.3<t<19 else 'smile')
            return f
        if key=='speaker':
            f=self.soft_room(False).copy()
            mark = 'output_menu' if t<26 else 'output_speaker'
            screen = self.raw(mark,t-(24 if t<26 else 26),1.2).crop((1420,0,1920,301))
            self.screen_with_host(f,t,screen,'tap','smile')
            return f
        if key=='listening':
            f = super().room_shot(t)
            self.person(f,t,False,'listen',self.w*.19,439 if self.v else 537,'blink')
            return f
        if key=='tea':
            f=self.soft_room(False).copy()
            mark = 'voice_test_ready' if t<32.45 else 'voice_result'
            screen=self.raw(mark,t-(30 if t<32.45 else 32.45),1.2).crop((740,494,1898,990))
            self.screen_with_host(f,t,screen,'tea','sing' if t<32.45 and int(t*5)%2 else 'smile')
            return f
        if key=='lamp':
            f=super().room_shot(t)
            self.person(f,t,False,'tea',self.w*.72,590 if self.v else 570,'smile')
            return f
        if key=='hello':
            f=self.soft_room(True).copy()
            p=r.smoothstep(37.25,38.75,t)
            self.person(f,t,False,'wave',self.w*.265,537 if self.v else 603)
            self.person(f,t,True,'wave',self.w*(.72+.36*(1-p)),542 if self.v else 581,
                        'sing' if int(t*5)%2 else 'smile')
            self.line(f,'「你把晚风也请来了？」',self.h*(.39 if self.v else .16),72,GOLD,
                      opacity=r.smoothstep(37.65,38.2,t))
            return f
        if key=='duet':
            f=self.soft_room(True).copy()
            img=self.raw('lyrics',t-40,4) if t<44 else self.effects.vinyl(min(239,round(30*(t-44))))
            if self.v:
                f.paste(camera(img,(982,875),(1156,605),1010),(49,245))
            else:
                self.tablet(f,img,1172,533)
            for woman in (False,True):
                cx = self.w*((.745 if woman else .255) if self.v else (.895 if woman else .105))
                mood = 'blink' if t>=44 else 'sing' if int(t*3+woman)%3 else 'smile'
                self.person(f,t,woman,'listen',cx,564 if self.v else 415,mood)
            return f
        return super().picture(round(t*30))

    def picture(self,n):
        t=n/30
        key='street'
        for at,nxt in [(3.2,'rain'),(7.8,'messages'),(12,'ai'),(21,'street'),(24,'speaker'),
                       (27,'listening'),(30,'tea'),(33.75,'lamp'),(37.5,'hello'),(40,'duet'),(49,'sofa')]:
            if t<at-.22:
                break
            if t<at+.22:
                return Image.blend(self.beat(key,t),self.beat(nxt,t),r.smoothstep(at-.22,at+.22,t))
            key=nxt
        return self.beat(key,t)


class PortraitStory(Together):
    """Keep the original illustration intact and move the camera, not the faces."""

    def __init__(self,aspect):
        RainFilm.__init__(self,aspect,portrait=True)
        self.singles = [Image.open(r.BUILD_DIR/f'portrait-{name}.png').convert('RGBA')
                        for name in ('man','woman')]

    @lru_cache(maxsize=24)
    def closeup(self, woman, height):
        box = (490,146,1086,1066) if woman else (0,0,730,946)
        art = self.singles[woman].crop(box)
        width = round(art.width*height/art.height)
        return art.resize((width,height),Image.Resampling.LANCZOS)

    def person(self,f,t,woman,pose,cx,width,expression='smile',walk=False):
        # Anchor to the eyes instead of the bounding box: the poses are asymmetric.
        art = self.closeup(woman,round(width*1.39))
        x = cx-art.width*(.33 if woman else .55)
        if self.v and pose in ('tea','listen'):
            x = max(0,min(self.w-art.width,x))
        y = self.h-art.height+round(width*.104+3*math.sin(1.8*t))
        r.paste(f,art,x,y)

    def street(self,t):
        outside = t>12
        elapsed = t-21 if outside else t
        f = self.glass.frame(elapsed+1 if outside else t)
        p = r.smoothstep(0,3.2,elapsed)
        cx = self.w*((.53 if self.v else .66)-(.16 if outside else .055)*p)
        self.person(f,t,True,'street',cx,1110 if self.v else (682 if outside else 766))
        d = ImageDraw.Draw(f,'RGBA')
        for i in range(90):
            y = (t*(655+i%11*63)+i*99)%self.h
            x = (i*283-.16*y)%self.w
            d.line((x,y,x+10,y-62),(223,239,255,68),2)
        return f

    def beat(self,key,t):
        if key=='hello':
            # At the doorbell, restore the original shoulder contact.
            f = self.soft_room(True).copy()
            k = r.smoothstep(37.25,40.2,t)
            width = (1050 if self.v else 1086)-round(62*k)
            y = (575 if self.v else 200)+round(k*25)
            img = self.pair_art.resize((width,round(width*4/3)),Image.Resampling.BILINEAR)
            r.paste(f,img,(self.w-width)/2,y)
            self.line(f,'「你把晚风也请来了？」',360 if self.v else 114,72,GOLD,
                      opacity=r.smoothstep(37.65,38.2,t))
            return f
        return super().beat(key,t)


SAMPLES = [1,3.8,6,11,14,19,22,25,28,31,33,34,36,39,42,46,49.5,51.8,54,55]
if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('aspect',choices=['16x9','9x16'])
    parser.add_argument('--preview',action='store_true')
    parser.add_argument('--thoughts',action='store_true',help='include inner monologue subtitles')
    parser.add_argument('--scene',action='store_true',help='include thoughts and listening scene finale')
    args = parser.parse_args()
    film = RainFilm(args.aspect,args.thoughts,args.scene)
    variant = 'scene' if film.scene else 'story' if args.thoughts else ''
    stem = '-'.join(filter(None,['rain',variant,args.aspect]))
    if args.preview:
        from verify_promo import make_contact_sheet
        times = [51,53,54,56,57,58,58.6,59,60,61,62,64] if film.scene else SAMPLES
        make_contact_sheet([film.frame(round(t*30)) for t in times],list(map(str,times)),4,
                           270 if film.v else 480,r.BUILD_DIR/(stem+'.jpg'))
    else:
        cmd = ['ffmpeg','-v','error','-y','-f','rawvideo','-pix_fmt','rgb24',
               '-s',f'{film.w}x{film.h}','-r','30','-i','-', '-i',str(r.AUDIO_DIR/('rain-scene.wav' if film.scene else 'rain.wav')),
               '-c:v','libx264','-preset','veryfast','-crf','16','-pix_fmt','yuv420p',
               '-c:a','aac','-b:a','256k','-movflags','+faststart',str(r.OUT_DIR/(stem+'.mp4'))]
        with subprocess.Popen(cmd,stdin=subprocess.PIPE) as proc:
            for n in range((66 if film.scene else 56)*30):
                proc.stdin.write(film.frame(n).tobytes())
            proc.stdin.close()
            if proc.wait():
                raise RuntimeError(stem)
