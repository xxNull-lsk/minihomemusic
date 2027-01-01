# MiniHomeMusic 客户端宣传片（小家音乐台）

## 剧情篇 · 来我家，听雨吧（66 秒情景模式版）

### 确认原画版

| 人物出镜方式 | 横版 | 竖版 |
| --- | --- | --- |
| 全剧情 | `promo/out/rain-portrait-story-16x9.mp4` | `promo/out/rain-portrait-story-9x16.mp4` |
| 仅双人结尾 | `promo/out/rain-portrait-finale-16x9.mp4` | `promo/out/rain-portrait-finale-9x16.mp4` |

全剧情版从同一张原画分离单人近景，门铃响起时恢复双人原图，最后在听雨模式中随客厅灯光变暗。人物是静态插画，使用镜头运动和转场，不重画表情或动作。单人镜头中男生被遮住的肩袖使用他另一侧的衣料补齐。仅双人结尾版保留前段的软件镜头。

请保留本地透明原画 `promo/out/rain-portrait-cutout.png`（1086×1448，未纳入版本控制）。分离脚本中的轮廓坐标只适用于这张图。准备好下文的客户端抓帧、情景卡片与 `rain-scene.wav` 后，从仓库根目录运行：

```bash
python3 promo/tools/rain_split.py
for aspect in 16x9 9x16; do
  python3 promo/tools/rain_film.py "$aspect" --portrait --together
  python3 promo/tools/rain_film.py "$aspect" --portrait
done
```

### 早期角色版本

| 人物版本 | 横版 | 竖版 |
| --- | --- | --- |
| 全剧情版 | `promo/out/rain-together-16x9.mp4` | `promo/out/rain-together-9x16.mp4` |
| 精修双人结尾版 | `promo/out/rain-refined-16x9.mp4` | `promo/out/rain-refined-9x16.mp4` |

全剧情版从女生撑伞赴约开始，两人分屏互发消息。男生用 AI 歌单选曲、切到客厅音箱、端茶开灯，女生在门铃响后与他挥手相见。两人跟唱、听黑胶，最后依偎在沙发上开启听雨模式。精修双人结尾版沿用此前的软件特写和节奏，只在沙发镜头换用新人物。两版使用同一条 66 秒音轨，人物渲染需要 `rsvg-convert`。

**双人结尾版**：`promo/out/rain-couple-16x9.mp4`、`promo/out/rain-couple-9x16.mp4`。从「雨没停。约会也没取消。」到听雨模式、关帘熄灯和品牌收尾，两位主角始终并肩坐在沙发上。情景卡片和片尾标识移至人物上方。

`promo/out/rain-scene-16x9.mp4`、`promo/out/rain-scene-9x16.mp4` 延续内心独白版。52 秒切入客户端的自定义情景「听雨模式」，展示两个步骤和触发测试回执。57 秒窗帘开始合拢，台灯同时渐暗，雨声随之减弱，最后在闭帘熄灯的客厅收尾。

「听雨模式」是示例配置，不是内置预设。实际功能由小爱语音口令触发，按设置顺序交给语音插件执行；手动触发测试画面来自真实 Flutter 界面和离线模拟回执。灯光和窗帘为动画演示，不是实机响应时序。

先准备下文雨夜版所用素材，随后从仓库根目录运行：

```bash
(cd client && flutter test integration_test/scene_capture_test.dart -d linux --reporter expanded)
python3 promo/tools/rain_score.py --scene
python3 promo/tools/rain_film.py 16x9 --scene
python3 promo/tools/rain_film.py 9x16 --scene
# 双人结尾版（已包含情景模式和内心独白）
python3 promo/tools/rain_film.py 16x9 --couple
python3 promo/tools/rain_film.py 9x16 --couple
# 精修双人结尾与全剧情版
for aspect in 16x9 9x16; do
  python3 promo/tools/rain_film.py "$aspect" --refined
  python3 promo/tools/rain_film.py "$aspect" --together
done
```

## 剧情篇 · 来我家，听雨吧（56 秒）

**内心独白版**：`promo/out/rain-story-16x9.mp4`、`promo/out/rain-story-9x16.mp4`。六句第一人称字幕交代约会、AI 选歌、共同的回忆、切换客厅音箱、语音开灯和同步歌词。字幕淡入淡出，避开聊天气泡和人物对白，不加旁白。原版的音乐、雨声和镜头时间点保持不变。

`promo/out/rain-16x9.mp4` 与 `promo/out/rain-9x16.mp4` 是同一故事的少字幕剪辑。开场为程序绘制的雨窗与客户端雨天播放页，0.8、1.6、2.4 秒的水滴在 3.2 秒交给第一声琴音。中段从 AI 偏好切到「晚风夜行」歌单、封面，再从设备列表切到客厅音箱。语音插件测试和室内灯光由开关声衔接，门铃后回到歌词、黑胶和两杯茶。

音乐和音效是单独创作的影片声轨，不是播放器内演示曲目的录音，也不代表软件能自动按天气选曲。客户端画面来自离线演示，窗景、设备外观和客厅响应为后期绘制。

先准备下文 72 秒版使用的 `date-ai.png`、客户端抓帧、图标与字体，然后从仓库根目录运行：

```bash
python3 promo/tools/rain_score.py
python3 promo/tools/rain_film.py 16x9 --thoughts
python3 promo/tools/rain_film.py 9x16 --thoughts
# 不加 --thoughts 则生成原少字幕版
python3 promo/tools/rain_film.py 16x9
python3 promo/tools/rain_film.py 9x16
```

加 `--preview` 可从对应画幅的时间线生成分镜预览，不编码视频。

## 剧情篇 · 把约会搬回家（72 秒软件体验版）

输出 `promo/out/date-plus-16x9.mp4` 和 `promo/out/date-plus-9x16.mp4`，不覆盖 48 秒原版。第 6–45 秒和 50–68 秒共 57 秒为客户端画面。横版从全景推近到具体操作，竖版将全景与操作特写上下排列，AI 编辑页则直接展示完整表单。

| 时间 | 画面 |
| --- | --- |
| 0–6 秒 | 雨夜，江边听歌的约定临时改到家里 |
| 6–23 秒 | 雨天背景、AI 主题偏好、每天 20:00 定时刷新、推荐曲目与手动刷新入口 |
| 23–36 秒 | 搜索《晚风》现场版、点播、从本机切换到客厅音箱 |
| 36–50 秒 | Home Assistant 插件、测试开灯指令、显示匹配结果、客厅灯亮、门铃响起 |
| 50–72 秒 | 从队列重听原版、查看封面和歌词、黑胶慢放、品牌收尾 |

沿用下文的离线客户端抓帧、图标与字体。首次生成时需额外抓取主题编辑页；[采集测试](../client/integration_test/date_capture_test.dart) 用 FakeServer 打开已有主题，不请求 AI 或真实设备。已存在的 `promo/build/date-ai.png` 不会被覆盖。开灯画面是插件测试结果与场景插画的剪辑。

```bash
mkdir -p promo/build
(cd client && flutter test integration_test/date_capture_test.dart -d linux --reporter expanded)
python3 promo/tools/date_audio.py --extended
python3 promo/tools/date_film.py 16x9 --extended
python3 promo/tools/date_film.py 9x16 --extended
```

在视频命令后追加 `--preview` 可以只检查 20 格分镜，不编码成片。

## 剧情篇 · 把约会搬回家（48 秒）

周五的雨打乱了江边听歌的约定。用「夜晚、晚风、城市民谣」做 AI 推荐主题，选中「晚风夜行」，把播放设备切到客厅音箱，再用「打开客厅灯」为两杯热茶点亮一盏灯。

横版 `promo/out/date-16x9.mp4`、竖版 `promo/out/date-9x16.mp4`。人物对白以消息和字幕呈现，配乐与雨声、消息提示、开灯、门铃及茶杯轻碰均为原创合成。客厅为原创插画，客户端操作为离线演示帧，开灯结果来自 Home Assistant 语音指令测试，不是实际家电录像。

准备下文的客户端抓帧、图标与字体后，在仓库根目录运行：

```bash
python3 promo/tools/date_audio.py
python3 promo/tools/date_film.py 16x9
python3 promo/tools/date_film.py 9x16
```

给任一 `date_film.py` 命令追加 `--preview` 可生成 12 格分镜样张而不编码视频。

## 操作体验系列 · 32 秒和 88 秒

| 主题 | 横屏 1920×1080 | 竖屏 1080×1920 |
| --- | --- | --- |
| 听见时间 · 32 秒 | `seasons-16x9.mp4` | `seasons-9x16.mp4` |
| 回家，有声有光 · 32 秒 | `home-16x9.mp4` | `home-9x16.mp4` |
| 从一首歌到一个家 · 88 秒 | `journey-16x9.mp4` | `journey-9x16.mp4` |

完整篇 0–4 秒开场，4–28 秒从曲库点播、搜索现场版到 AI 主题和刷新菜单，28–52 秒展示手机播放、客厅音箱与语音指令测试，52–76 秒从队列切到封面、歌词、天气和黑胶，76–84 秒双屏同框，最后 4 秒品牌收尾。两支短片分别聚焦听歌氛围和家庭使用，复用完整篇的操作镜头。客户端运行帧使用离线演示数据，语音插件画面来自测试面板，不是实拍家电联动。

常规配乐 90 BPM。天气段用 135 BPM，每三拍换一次天气；云、雨雪与闪电只在窗口外合成，窗口内直接显示客户端抓帧。黑胶段降至 60 BPM，撤去鼓组，将唱片慢放至八秒，尾音留白。竖版另排操作步骤，不裁切横版。

按下文准备客户端抓帧、封面及 `promo/build/app_icon_512.png` 后，从仓库根目录运行：

```bash
python3 promo/tools/suite_audio.py
python3 promo/tools/suite.py 16x9
python3 promo/tools/suite.py 9x16
python3 promo/tools/verify_suite.py
```

六支视频输出到 `promo/out/`。校验脚本检查时长、帧数、音视频规格、响度、黑胶转动角度，并比较六种天气下成片与原始客户端的窗口亮度误差。分镜联系表在 `promo/build/verify/<片名>-<画幅>/`。如仅修改某段分镜，可用 `python3 promo/tools/suite.py 16x9 --chapters weather vinyl` 更新对应章节，再以 `python3 promo/tools/suite.py 16x9 --mux` 复用其他已渲染章节重新合成。

## 32 秒系列短片

每篇都按横屏和竖屏分别排版，使用同一时间线与同一篇配乐。文件在 `promo/out/`，视频和 WAV 在本地生成，不入库。

| 篇名 | 16:9 · 1920×1080 | 9:16 · 1080×1920 |
| --- | --- | --- |
| 功能篇 · 想听什么，由你定 | `feature-16x9.mp4` | `feature-9x16.mp4` |
| 场景篇 · 留一首歌的时间 | `story-16x9.mp4` | `story-9x16.mp4` |

- 功能篇：从专注时刻、周末咖啡、晚风夜行三个主题切入，展示 AI 定时推荐、天气背景、黑胶、多屏共用曲库和客厅音箱。AI 推荐需配置相应服务，片中使用离线演示数据。
- 场景篇：从晚高峰的车流到回家后的客厅，24 秒处撤去鼓组，让黑胶画面和尾音留出安静的四秒。两篇在 28 秒以同一品牌音型收尾。
- [分镜和合成](tools/shorts.py) 每 4 秒切镜，[两首原创配乐](tools/score.py) 均为 120 BPM、48 kHz 立体声，纯合成，无外部采样。

在仓库根目录运行。依赖见下方「重新生成」，先完成步骤 1、2 的客户端抓帧；已有 `client/build/promo_raw/` 且横版元数据包含 `ai_playlist`、`output_menu` 和六种天气标记时可以直接执行：

```bash
mkdir -p promo/build
rsvg-convert -w 512 -h 512 client/assets/brand/app_icon.svg -o promo/build/app_icon_512.png
for film in feature story; do
  python3 promo/tools/score.py "$film" || exit 1
  for aspect in 16x9 9x16; do
    python3 promo/tools/shorts.py "$film" "$aspect" || exit 1
  done
done
```

单独检查版式可运行 `python3 promo/tools/shorts.py story 9x16 --preview`，八镜联系表输出到 `promo/build/story-9x16.jpg`。以下时间线、校验报告与海报仅对应原版长片。

## 原版 76 秒长片

76 秒客户端宣传片，横版与竖版两套成片。成片第 0 帧即完整的明亮首页封面（品牌标识 + 真实客户端首页画面 + 五平台徽标），分享出去的视频预览不会黑屏；客户端主画面与全部界面操作序列来自 Flutter 客户端的真实运行帧（离线假数据，无真实账号与网络请求），配合原创封面、原创配乐与后期动效合成。

> **关于窗口形态**：客户端本身是无边框窗口。横屏画面直接呈现抓取到的真实客户端像素，**不添加标题栏、红绿灯、描边或圆角窗口框**，只用柔和投影把画面与背景区分开。竖屏画面外的手机机身只是设备示意，不属于客户端界面。

## 成片

| 文件 | 画幅 | 用途 |
| --- | --- | --- |
| `promo/out/minihomemusic-promo-16x9.mp4` | 1920×1080 / 30 fps / 16:9 | 官网、发布会、横屏播放 |
| `promo/out/minihomemusic-promo-9x16.mp4` | 1080×1920 / 30 fps / 9:16 | 抖音、视频号、小红书等竖屏平台 |
| [`promo/out/poster-16x9.png`](out/poster-16x9.png) | 1920×1080 | 横版封面图（横竖屏合奏镜头） |
| [`promo/out/poster-9x16.png`](out/poster-9x16.png) | 1080×1920 | 竖版封面图（横竖屏合奏镜头） |
| [`promo/out/verify.json`](out/verify.json) | — | 成片自动校验报告（规格、响度、黑胶转速、天气快进、首帧封面亮度实测） |

> 两个 MP4 成片各约 148 MB，超过 GitHub 100 MB 的单文件上限，所以没有提交进 git（`promo/out/*.mp4` 已在 `.gitignore` 中）；需要成片时按下面「重新生成」运行 `render_promo.py --render both`，脚本会把两套成片重新输出到 `promo/out/`。

- 视频：H.264 High，yuv420p，30 fps，CRF 17，76.000 秒，`faststart`。
- 音频：AAC 256 kbps / 48 kHz 立体声；78 秒原创合成配乐（124 BPM，F 大调，明亮清澈的钟琴 / 马林巴 / 拨弦与轻打击编曲，无底噪与黑胶爆豆声，截取并淡出到 76 秒）+ 轻量转场与界面音效，约 -15 LUFS。
- 两套画幅共用同一条 76 秒时间线与同一条混音音轨。
- 客户端画面、手机与平台卡片在入场动画完成后保持完全静止，不做悬浮或抖动；只有背景光晕、文字与进度线保留缓慢动效。天气章节（0:16.4–0:21.8）例外：整幅天空、客户端窗口内部的天气层与天气读数一起进入加速快进。

## 内容时间线

| 时间 | 章节 | 画面与文字重点 |
| --- | --- | --- |
| 0:00–0:04 | 首页封面 · 品牌开场 | 明亮首页封面，第 0 帧即完整展示：唱片图标、`小家音乐台 / MiniHomeMusic`、`把喜欢的歌，留在身边`、`全终端音乐客户端`、五平台徽标，以及真实客户端首页画面（横版为桌面端窗口、竖版为手机端界面） |
| 0:04–0:10.2 | 01 横屏模式 | 无边框客户端画面：音乐库 → 播放《晚风》→ 播放队列 → 封面 → 歌词；卖点「宽屏视野，音乐一目了然」 |
| 0:10.2–0:16.4 | 02 在线搜歌 | 进入在线搜歌 → 输入「晚风」→ 7 条结果 → 点播《晚风 (Live)》；卖点「想听什么，搜一下就到」，正在播放 + 已缓存提示 |
| 0:16.4–0:21.8 | 03 天气背景 | **天气快进**：5.4 秒内依次快进 6 种天气「晴 → 阴 → 雨 → 雷雨 → 雪 → 晴夜」，背景天空、客户端窗口内的天气动画与天气读数同步切换；天气标签依次「南京 · 晴 24°C / 阴 22°C / 雨 19°C / 雷雨 18°C / 雪 -2°C / 晴 12°C」，天气动画背景开关卡片同步更新；卖点「窗外的天气，成为界面的底色」 |
| 0:21.8–0:24.6 | 04 黑胶唱片特效 | **只展示黑胶唱片，并且在客户端程序内部展示**：完整无边框客户端画面停在「播放队列 → 特效」页；屏幕转速校准为 12 RPM，持续 2.8 秒；不裁切、不推近，也没有额外悬浮参数牌 |
| 0:24.6–0:30.0 | 05 AI 推荐歌单 | 打开 AI 推荐主题「晚风夜行」：AI 推荐主题标识、定时刷新徽标、4 首自动推荐歌曲、侧栏其它 AI 主题；展开菜单显示「刷新歌单」；卖点「懂你的歌单，每天都有新歌」 |
| 0:30.0–0:35.4 | 06 多输出目标 | 本机播放 → 打开输出设备菜单（本机播放 / 客厅音箱）→ 切到「客厅音箱」弹出确认提示 → 本地设置「播放与输出」卡片显示客厅音箱已选中；卖点「想在哪听，就切到哪」 |
| 0:35.4–0:41.4 | 07 语音插件 · 智能家居 | 后台管理 → 语音插件：Home Assistant、米家、NEXHOME 均内置且已启用；切到「测试语音指令」，输入「打开客厅灯」→ `匹配成功 · Home Assistant · 已打开客厅灯 · light.living_room → on`；卖点「一句话，唤醒智能家居」 |
| 0:41.4–0:46.6 | 08 竖屏模式 · 掌心之间 | 手机竖屏：首页 → 播放《星河入梦》→ 展开正在播放 → 歌词；卖点「掌心之间，也是音乐现场」 |
| 0:46.6–0:50.2 | 08 竖屏模式 · 轻触之间 | 竖屏正在播放 → 侧边播放队列抽屉；卖点「轻触之间，掌控播放与歌单」 |
| 0:50.2–0:53.0 | 08 竖屏模式 · 小屏完整体验 | 本地设置 → 返回首页；卖点「小屏，也有完整体验」 |
| 0:53.0–0:59.8 | 09 全终端支持 | Linux、Windows、macOS、Android、iOS 五张平台卡片依次出现；卖点「一个音乐台，装进每一块屏幕」 |
| 0:59.8–1:05.8 | 横屏 × 竖屏 | 无边框横屏画面与手机竖屏同框，「一块屏幕，一种生活节奏」 |
| 1:05.8–1:16 | 品牌收尾 | 品牌图标、`小家音乐台 / MiniHomeMusic`、`把喜欢的歌，留在身边`、五平台徽标，渐黑收尾 |

### 黑胶唱片特效说明

- **在程序内部呈现**：章节 E 直接显示完整的无边框客户端界面，画面本身停在「播放队列 → 特效」页，侧栏、标签与播放器全部保留；不把唱片从界面里裁切出来单独做成外部特写，也没有额外悬浮字幕牌。
- **素材区间**：`promo_raw/landscape` 第 168–238 帧（`effects` 标记后第 8–78 帧，共 71 个连续源帧；抓帧里第 168–249 帧可用）。
- **抓帧时钟漂移与校准**：Flutter 抓帧期间动画时钟按 `timeDilation` 放慢，但实际帧间隔会随机器负载浮动，所以源帧里的转速不等于真实 12 RPM：本次抓帧实测源帧转速约 85.3°/s（折合 14.2 RPM，每源帧约 2.84°）。`render_promo.py::_vinyl_raw_fps()` 在合成前对第 180 帧与第 240 帧的唱片标签做旋转匹配，按 `72 / 每源帧角度 ≈ 25.3 源帧/秒` 采样，使 30 fps 成片上屏幕转速回到客户端的 72°/s = 12 RPM。
- **成片映射**：21.8 s 起按 `raw_idx = 168 + min(81, round(local_t × raw_fps))` 顺序读取源帧，不跳帧、不插值补帧、不做缩放推近；2.8 s 章节内读取约 71 个连续源帧，每 5 个输出帧左右自然停留一个源帧一次（为了抵消抓帧时钟偏快，而不是慢动作）。最后 0.1 s 淡出。
- **成片实测**：`verify_promo.py` 从最终 MP4 取 22.2 s 与 24.2 s 两帧，在屏幕唱片标签区域做旋转匹配：16:9 为 145.4°（相对 144° 误差 +1.4°，折合 12.12 RPM），9:16 为 138.7°（误差 -5.3°，折合 11.56 RPM）。见 `promo/out/verify.json`。
- **只出现黑胶**：全片其他章节均未进入「特效」页；横屏流程到「歌词」为止，竖屏流程在「歌词」后回到封面再打开队列抽屉。特效切换器（环形音波 / 柱状音谱 / 波浪音谱）从未被点选。

### 天气快进章节说明

- **六种天气依次切换**：章节 0:16.4–0:21.8（5.4 秒）按 `clear_day 晴 → cloudy_day 阴 → rain_day 雨 → thunder_day 雷雨 → snow_day 雪 → clear_night 晴夜` 快进；每种天气停留约 0.75–1.35 秒，相邻状态用约 0.26 秒交叉过渡（`render_promo.py::WEATHER_SWITCHES / WEATHER_FADE / weather_timeline`）。
- **整幅天空加速**：`WeatherBackdrop` 只用客户端自带的 `cloud-*.webp`、`sun.webp`、`bokeh-*.webp` 素材与程序化雨、雪、星月、闪电合成；云层按画面宽度 4.5%–11.5%/秒漂移（约为客户端实时云速的 8–11 倍），雨滴 760–1280 px/s、雪花 260–480 px/s 下落，雷雨每 0.42 秒闪烁，晴夜有闪烁星空与月牙。
- **客户端界面内也有天气动画**：`WindowWeatherAnimator` 按照客户端 `WeatherScene` 的布局（云层带只占窗口上方 34% 并渐隐；雨、雷、雪铺满窗口；晴夜星月；晴日太阳与光斑），把同一套加速天气绘制在无边框客户端窗口内部并随状态切换同步交叉过渡，而不是静止的界面截图。天气标签与「天气动画背景」开关卡片（含“根据设备 IP 定位播放实时天气：…”副标题）也逐个状态更新，画面内三处读数与天气一致。
- **真实客户端帧同步**：客户端抓帧时为六种天气各保存了 60 帧（`weather_clear_day` 514 起、`weather_cloudy_day` 574、`weather_rain_day` 634、`weather_thunder_day` 694、`weather_snow_day` 754、`weather_clear_night` 814），成片在每个状态内取对应真实帧并交叉过渡，保证界面底色与天气状态一致。

### 新功能章节的画面来源

- **AI 推荐歌单**（真实客户端帧 530–633）：选择「晚风夜行」AI 播放列表 → 展示 4 首推荐歌曲与「定时刷新」标识 → 打开更多菜单展示「刷新歌单」。
- **多输出目标**（真实客户端帧 634–721）：打开顶栏输出设备菜单 → 点击「客厅音箱」→ 顶栏弹出「已切换到「客厅音箱」」→ 本地设置「播放与输出」卡片显示「客厅音箱」被选中。
- **语音插件**（真实客户端帧 758–877）：后台管理 → 语音插件页展示三个已启用内置插件 → 测试页输入「打开客厅灯」→ 显示 Home Assistant 匹配成功与执行结果。

## 目录结构

```
promo/
├── README.md
├── tools/
│   ├── render_promo.py      # 时间线合成、文字动效、背景、ffmpeg 编码、混音
│   ├── verify_promo.py      # 成片规格 / 响度 / 黑胶转速自动校验 + 抽帧海报 / 联系表 / SHA256SUMS
│   ├── generate_covers.py   # 生成演示专辑封面
│   ├── make_icons.py        # 生成 Linux/Windows/macOS/Android/iOS 图标
│   ├── make_audio.py        # 纯 numpy 合成配乐与音效（62 s 版）
│   └── make_audio_ext.py    # 原创明亮编曲合成 78 s 配乐（成片使用）
├── build/                   # 中间产物（可重新生成，已被 git 忽略）
│   ├── audio/               # 配乐、音效、混音
│   ├── icons/               # 平台图标
│   ├── stills/              # 版式样张
│   └── verify/              # 从最终成片抽出的校验帧与联系表
└── out/                     # 最终成片、海报与校验文件（*.mp4 体积过大，本地生成、不入库）
```

## 素材来源

- **客户端界面**：`client/integration_test/promo_test.dart` 在 Linux 桌面端真实运行 Flutter 客户端并逐帧抓取。横屏 1920×1200（窗口 1280×800，pixelRatio 1.5，894 帧），竖屏 840×1680（窗口 420×840，pixelRatio 2.0，412 帧）。演示数据来自 `client/test/support/fakes.dart` 的 `FakeServer`，没有真实网络或小米账号调用。客户端窗口本身无边框，后期不再加任何窗口框。
- **信息图元素**：天气章节的「天气动画背景」开关提示卡、天气状态胶囊、五张平台卡片、场记文字与进度线是后期设计的信息图，不是客户端截图；客户端里的天气开关状态、天气文案与设置页保持一致，并随快进状态同步变化。
- **演示封面**：`generate_covers.py` 生成的 13 张原创封面，只使用本地字体和程序化几何/噪点，不含第三方图片。
- **天气素材**：天气章节的背景与客户端窗口内的天气动画都使用客户端自带的 `client/assets/weather/` 云朵、太阳、光斑素材重新编排，雨、雪、星月、闪电为程序化绘制，与客户端内的天气动效同源；六种天气的客户端底图来自真实抓帧（`client/build/promo_raw/landscape` 第 514–873 帧）。
- **配乐与音效**：`make_audio.py` 纯 numpy 合成基础音色与音效，`make_audio_ext.py` 以 124 BPM 重新编曲并合成为更清澈欢快的 78 秒成片配乐（钟琴、马林巴、明亮拨弦、干净贝斯与轻量手打击乐，减少低频浑浊并提高空气感；不含黑胶爆豆、噪声铺底或嘶声层）；无采样、无版权素材。详见 `build/audio/AUDIO_NOTES_78.md`。
- **平台图标**：`make_icons.py` 手工矢量路径；macOS 苹果图形来自 Font Awesome 6 Free（CC BY 4.0），详见 `build/icons/NOTES.md`。片中五平台按需求并列展示；仓库现有客户端构建脚本覆盖 Android / Linux / Windows / macOS，尚未生成 `ios/` 工程目录。

## 重新生成

依赖：Flutter 3.41+（Linux 桌面端）、CMake、Python 3.11+、Pillow、numpy、ffmpeg（libx264 + AAC）、rsvg-convert。字体使用本机的思源宋体 CN 与阿里巴巴普惠体（路径见 `render_promo.py` 顶部，可按环境调整）。

```bash
# 1. 生成演示封面（输出到 client/build/promo_covers）
python3 promo/tools/generate_covers.py

# 2. 抓取真实客户端帧（输出到 client/build/promo_raw/{landscape,portrait}）
cd client
export DISPLAY=:1
export PATH=/home/allan/apps/cmake-3.26.1-linux-x86_64/bin:$PATH   # 本机 CMake 所在目录
flutter test integration_test/promo_test.dart -d linux --reporter expanded
cd ..

# 3. 生成音频、图标（若尚未存在）
python3 promo/tools/make_audio.py
python3 promo/tools/make_audio_ext.py
python3 promo/tools/make_icons.py

# 4. 合成并编码两套成片（含 78 s 配乐混音，输出到 promo/out）
python3 promo/tools/render_promo.py --render both

# 5. 自动校验 + 从成片抽帧生成海报与联系表，并更新 verify.json 与 SHA256SUMS
python3 promo/tools/verify_promo.py

# 可选：只出样张检查版式
python3 promo/tools/render_promo.py --stills 6.5,13.4,19.4,23.2,27.5,32.7,38.2,44.6,51.0,56.5,62.8,70 --aspect both
```

## 成片校验

`python3 promo/tools/verify_promo.py` 对最终两个 MP4 逐项实测，**20/20 项全部通过**，完整机器可读结果见 [`promo/out/verify.json`](out/verify.json)。

| 项目 | 16:9 成片 | 9:16 成片 |
| --- | --- | --- |
| 分辨率 | 1920×1080 | 1080×1920 |
| 帧率 / 总帧数 | 30.000 fps / 2280 帧 | 30.000 fps / 2280 帧 |
| 时长 | 76.000 s | 76.000 s |
| 视频编码 | H.264 High，yuv420p，CRF 17，约 16.1 Mbps | H.264 High，yuv420p，CRF 17，约 16.1 Mbps |
| 音频编码 | AAC-LC，48 kHz，立体声，255–256 kbps | AAC-LC，48 kHz，立体声，255–256 kbps |
| 响度 / 真峰值（ebur128） | -15.0 LUFS / -2.0 dBFS | -15.0 LUFS / -2.0 dBFS |
| 文件大小 | 148.05 MiB（155,238,714 字节） | 148.44 MiB（155,655,300 字节） |
| 黑胶屏幕转速实测（22.2 → 24.2 s，2.0 s 窗口） | 145.4°（期望 144.0°，误差 +1.4°，≈12.12 RPM，匹配度 0.900） | 138.7°（期望 144.0°，误差 -5.3°，≈11.56 RPM，匹配度 0.895） |
| 天气快进 6 状态切换（17.3 → 21.25 s 取 6 帧） | 相邻帧平均差最小 14.1/255，变化像素最小 43% | 相邻帧平均差最小 11.1/255，变化像素最小 43% |
| 首帧首页封面亮度（t=0） | 平均亮度 138.1/255，98% 像素 >35 | 平均亮度 135.0/255，97% 像素 >35 |
| 自动检查 | 10 / 10 通过 | 10 / 10 通过 |

自动检查项（每个画幅各 10 项）：分辨率、H.264/yuv420p、30 fps、时长 76.000 s、AAC 48 kHz 立体声、综合响度在 -17…-12 LUFS 区间、真峰值 ≤ -0.5 dBTP、黑胶 12 RPM 实测误差 ≤ 8°、天气章节六种天气切换实测（相邻采样帧平均绝对差 ≥ 5/255 且变化像素 ≥ 12%）、首帧首页封面非黑屏实测（平均亮度 ≥ 60/255 且亮度 >35 的像素 ≥ 70%）。

从最终 MP4 直接抽出的 13 个时间点联系表：`promo/build/verify/contact_16x9.jpg`、`promo/build/verify/contact_9x16.jpg`（`promo/build/stills/` 是制作期样张，不用于成片验收）。抽帧覆盖：开场（1.8 s）、横屏（6.5 s）、在线搜歌（13.4 s）、天气背景（19.4 s）、黑胶（23.4 s）、AI 推荐（27.5 s）、多输出目标（32.7 s）、语音插件（38.2 s）、竖屏（45.0 s / 51.2 s）、全终端（56.5 s）、横竖屏合奏（62.8 s）与片尾品牌（70.0 s）。

人工复核结论：
- 横屏与竖屏模式均有独立章节和完整的文字说明；竖屏章节包含「掌心之间」「轻触之间」「小屏完整体验」三个递进小节。
- 在线搜歌、天气背景、黑胶唱片特效、AI 推荐歌单、多输出目标、语音插件智能家居全部同时具备真实客户端操作画面与对应标题/说明文字。
- 天气章节在 5.4 秒内以加速动画完成「晴 → 阴 → 雨 → 雷雨 → 雪 → 晴夜」六种天气切换，整幅天空、客户端窗口内的天气动画（云、雨、雪、星月、闪电）与天气标签/开关卡片读数同步变化。
- 黑胶唱片只出现在 21.8–24.6 s 章节，且位于客户端「播放队列 → 特效」页内部；全片没有出现其他特效画面。
- Linux、Windows、macOS、Android、iOS 五个平台在「全终端支持」卡片与片尾徽标中均有图标和名称。
- 无边框客户端画面全程没有额外标题栏、红绿灯、描边或圆角窗口框；画面入场后保持静止，无抖动或悬浮。
- 配乐为原创合成（78 s 源轨，成片使用前 76 s 并淡出）；除 macOS/iOS 使用的 Font Awesome 苹果图形（CC BY 4.0）外，全片无第三方图片、采样或版权音效。

校验文件哈希见 [`promo/out/SHA256SUMS`](out/SHA256SUMS)。
