# MiniHomeMusic（小家音乐台）

MiniHomeMusic（小家音乐台）：用 Go 与 Node.js 开发的个人音乐台，**本地曲库 + 在线搜歌 + 小爱音箱控制**，最终产物是**一个自带前端资源的可执行文件**。运行时不需要 Python、Node.js、ffmpeg 或 yt-dlp。

> 项目参考了开源项目 [xiaomusic](https://github.com/hanxi/xiaomusic)（Python + FastAPI + jQuery/Vue）。

本文档面向开发与部署，介绍项目目标、技术架构、构建打包、配置与 HTTP API；日常上手使用请查看仓库根目录的 `README.md` 或 [文档首页](README.md)。

## 项目目标

MiniHomeMusic（小家音乐台）的目标是把“本地曲库 + 在线搜歌 + 小爱音箱控制”收拢为一个无需额外运行时依赖的单一可执行文件，适合在 NAS、旧电脑、小主机等家庭设备上长期运行：

- **单文件交付**：Go 标准库后端 + `go:embed` 内嵌 React 前端，运行时不依赖 Python、Node.js、Docker、ffmpeg 或 yt-dlp，复制一个二进制即可部署。
- **本地优先、在线兜底**：优先播放本地曲库；本地未命中时再通过内置在线音源和 MusicFree 插件搜索，并缓存到音乐目录后播放。
- **一套界面服务桌面与手机**：响应式 Web UI + SSE 实时同步，浏览器与小米音箱共享同一播放队列和播放状态。
- **内置账号安全、面向家庭使用**：配置、令牌与脱敏日志保存在本机配置目录；Web 访问内置管理员账号（PBKDF2 密码哈希、会话 Cookie、CSRF 校验与登录限流），登录后可经 HTTPS 反向代理从公网浏览曲库与浏览器播放；小爱音箱设备控制接口保持仅限局域网。
- **模块边界清晰**：音源、插件、AI 推荐、音箱控制按包拆分，外围能力可在现有接口上增量扩展。

## 功能

- **单一程序部署**：Go 标准库后端 + `go:embed` 内嵌 React/Vite 前端；复制一个二进制文件即可运行。
- **本地音乐库**：递归扫描音频目录，读取标题 / 歌手 / 专辑 / 封面 / 时长 / 歌词；一级子目录自动成为文件夹歌单，内置“全部歌曲 / 我的收藏 / 最近添加”。支持 mp3、flac、m4a、wav、ogg、opus、aac；文件夹歌单支持新建、改名和删除（“系统设置 → 本地曲库”会列出每个文件夹歌单的歌曲数量、总时长、总大小和创建时间），歌单内歌曲支持移动到其他歌单、复制到其他歌单和删除本地文件；首页歌单列表（侧栏歌单区和移动端歌单标签）按“系统歌单 / AI 推荐主题 / 本地文件夹歌单”分组显示，AI 推荐主题歌单不再与本地文件夹歌单混在一起，侧栏“AI 推荐主题”分组标题旁提供管理按钮（移动端为“管理主题”），本地文件夹歌单分组标题旁提供“管理歌单”按钮（图标或移动端“管理歌单”文字），分别直达“系统设置 → AI 推荐”分类与“系统设置 → 本地曲库 → 本地文件夹歌单”；曲库页“刷新曲库”旁保留管理按钮（查看本地文件夹歌单时为“管理歌单”，查看 AI 推荐主题歌单时为“管理主题”）；属于 AI 推荐主题下载目录的文件夹歌单会显示“AI”角标，其中已启用定时刷新的主题歌单还会显示“定时”角标（侧栏歌单列表和移动端歌单标签均显示）；这类歌单会从“系统设置 → 本地曲库 → 本地文件夹歌单”列表中排除，并提示已移至“AI 推荐”分类，统一在“AI 自动选歌与智能推荐 → AI推荐主题”中管理（修改主题 / 下载目录、刷新、删除）；在音乐库打开 AI 推荐主题歌单时，左上角分类文字显示“AI推荐主题”（不再是“文件夹歌单”），已启用定时刷新时显示“定时刷新”标识，操作区提供“刷新歌单”“新增主题”“删除主题”“管理主题”按钮（不再显示本地文件夹歌单的“新建歌单 / 删除歌单 / 管理歌单”），点击“刷新歌单”可立即通过 AI 刷新主题并下载新歌到此歌单，点击“新增主题”“删除主题”会跳转到“系统设置 → AI 推荐”分类并直接打开对应对话框（对应对话框确认后会自动保存设置；“删除主题”仍默认保留歌单、可勾选同时删除歌单）；空歌单时提示通过“刷新歌单”让 AI 立即推荐下载，或在 AI 推荐主题中启用定时刷新。
- **在线搜歌与播放**：内置网易云搜索与音频代理，无需插件、Node 子进程或外部音源服务；支持浏览器直接播放和拖动进度（Range 代理），受版权限制的歌曲会给出明确提示；搜索结果可点击“下载”保存到音乐目录下的指定子目录（默认“在线搜歌”）。
- **MusicFree 插件源**：支持 MusicFree 标准 CommonJS 插件脚本（如 `xiaowo.js`、`htqyy.js`），可在设置页（“系统设置 → MusicFree 下载插件”）从官方插件列表（`https://raw.gitcode.com/maotoumao/MusicFreePlugins/raw/master/plugins.json`）刷新安装，也可直接粘贴插件脚本 URL 或上传本地 `.js` 插件文件；支持添加、删除、启用 / 禁用、调整优先顺序、更新、插件用户变量、按来源或全部来源搜索、浏览器 / 小爱音箱播放代理，以及语音自动下载时作为音源。脚本在 Go 内置的 JS 运行时中执行，并提供 `axios`、`cheerio`、`crypto-js`、`dayjs`、`he`、`qs`、`big-integer`、`webdav` 等常用模块兼容层。
- **访问账号与安全**：首次从局域网打开页面会进入初始化页面，创建管理员账号（用户名 2-32 个字符，密码至少 8 位并确认密码）；首次初始化仅允许局域网访问。密码仅以加盐 PBKDF2-HMAC-SHA256（210,000 次迭代）哈希保存在 `setting.json` 的 `web_username` / `web_password_hash` 字段中，明文密码从不保存也不会由接口返回。除 `GET /api/health`、`GET /api/auth/status`、`POST /api/auth/login`、`POST /api/auth/setup` 以及携带有效 HMAC 签名参数 `st` 的 `/api/stream/*` 请求外，所有 `/api/*` 接口都需要登录；登录后使用 HttpOnly、SameSite=Lax 的会话 Cookie `mhm_session`（HTTPS 或受信任代理转发 `X-Forwarded-Proto: https` 时带 `Secure`），会话保存于内存、7 天过期，服务重启后需要重新登录。POST / PUT 等修改类请求必须携带与当前会话匹配的 `X-CSRF-Token` 请求头（缺失或不匹配返回 403 `csrf_failed`）。登录与当前密码校验按客户端 IP 限流：15 分钟内失败 5 次将锁定该 IP 15 分钟（429 并返回 `Retry-After`）。响应附带 CSP、`X-Frame-Options: DENY`、`X-Content-Type-Options: nosniff`、`Referrer-Policy: same-origin`、`Permissions-Policy`，HTTPS 请求附带 HSTS。「系统设置 → 账号与安全」可查看当前用户名、访问模式（局域网 / 公网）与会话过期时间，修改用户名 / 密码（需输入当前密码，修改后会换发当前会话 Cookie 与 CSRF Token 并退出其他会话），查看活跃会话（IP、User-Agent、登录 / 最近活跃 / 过期时间、当前设备标记），撤销指定会话，以及「退出当前登录」「退出全部设备」。
- **公网访问与局域网限制**：登录后可通过公网使用曲库浏览、本地 / 在线 / 插件音频播放、在线搜索、收藏、浏览器播放（`target: browser`）、下载和修改设置；`/api/devices*`、`/api/xiaomi/*`、`/api/voice/command` 以及音箱目标播放 / 音箱控制（`/api/player/play`、`/api/player/target` 指定音箱，或共享播放器当前目标为音箱时的控制请求）对非局域网客户端返回 403 JSON 错误码 `lan_only`。远程访问时 `/api/bootstrap` 与 `/api/events` 会隐藏设备列表、设备事件和设备 ID，前端也会隐藏音箱选项并固定使用浏览器播放。局域网判定基于直接连接来源 IP（回环、RFC1918 / ULA 私有地址、链路本地地址视为局域网）；同机回环反向代理或 `trusted_proxies` 中列出的代理会启用 `X-Forwarded-For` / `X-Real-IP` 与 `X-Forwarded-Proto`（从最靠近服务端的跳数往前解析，忽略可伪造的最左端条目）。
- **首次打开引导绑定账号**：管理员账号登录后，仅在首次使用且未成功登录小米账号时，打开页面会进入绑定引导页（跳过或完成绑定后会记录在 `setting.json` 的 `binding_prompt_seen`，后续登录不再自动提醒，仍可从右上角「输出」或「系统设置 → 智能音箱」重新绑定），默认选中并优先展示“米家扫码”（标签顺序为米家扫码 / 账号密码 / Cookie 登录），进入页面即自动生成米家 App 登录二维码，扫码成功后自动刷新设备并进入绑定成功步骤；原有账号密码与 Cookie 登录方式仍可选；可以暂不绑定进入本机播放。引导页提供“本地曲库位置”设置（默认 `./music`，可手动填写路径，也可点击“选择目录”从文件系统根目录浏览选择文件夹），无论扫码、账号密码、Cookie 登录还是“暂不绑定”，都会保存所选位置。
- **小爱音箱**：小米账号密码、米家 App 扫码或 Cookie 登录、设备列表、选择输出音箱；支持推送 URL 播放、暂停 / 继续 / 停止、音量同步和语音测试。协议移植自 `miservice-fork`，并兼容旧版 `.mi.token` 文件。“系统设置 → 智能音箱”提供“扫码登录”入口和弹窗，弹出二维码并自动轮询扫码状态，成功后自动刷新小爱音箱列表并更新默认设备，可用于重新登录或切换账号。遇到小米新设备风控（`securityStatus=16`）时，界面会明确提示并引导改用米家扫码。
- **诊断日志**：小米登录、serviceToken、MiNA 请求、设备刷新与程序启动 / 停止等关键步骤都有结构化日志（自动隐藏密码、Cookie、token、通知校验链接、二维码 URL、URL 查询参数中的凭据和签名）；所有运行日志还会经过统一脱敏处理器后再写入标准输出、journald 与内存缓冲；可在设置页或绑定错误提示中下载 `/api/logs?download=1`。
- **系统日志与操作审计**：侧栏「系统日志」页面可查看程序启动 / 停止（含启动失败）（版本、监听地址、Web 地址、配置与音乐目录、启动时间）、登录与账号操作、音乐播放及控制（含触发来源、操作者与 IP）、语音指令执行结果（成功 / 失败 / 未匹配，含命中的插件与指令 ID）、系统设置修改（含修改前后的值，密码 / Cookie / API Key / 代理密码等敏感字段显示为 `***` 并保留表示是否设置的标记）、小米账号绑定与扫码登录、设备刷新（含设备列表、原 / 新选中设备与是否自动选择）、MusicFree 与语音插件安装 / 上传 / 更新 / 启用 / 停用 / 删除 / 变量与配置操作（含平台、版本、作者、描述、文件名、指令、方法、新增 / 修改 / 删除项、脚本字节数与变更前后的详情），以及在线搜索（关键词、音源、结果数、来源告警）、语音未命中时的自动搜索下载（搜索来源、候选与 AI 选歌结果、下载尝试 / 失败原因、保存路径）、歌曲下载、收藏切换、曲库刷新与扫描（含触发来源、歌曲数量与耗时）、智能推荐刷新与在线更新检查 / 升级结果（完成、失败、回退）；支持按类型、状态（成功 / 失败 / 提示 / 未匹配）、开始 / 结束日期和关键字过滤，页面提供「刷新日志」按钮，并可导出 CSV / JSON。记录持久化在配置目录 `logs/audit.jsonl`（文件权限 `0600`，目录 `0700`，内存最多保留最近 5000 条，文件超过约 8 MiB 自动重写压缩），所有字段在写入前都会统一脱敏（敏感键名、URL 查询 / 用户信息、Bearer 与 Cookie 头、常见 token / password 字段、已配置的密码 / Cookie / API Key / 代理凭据 / 插件变量值），接口为 `GET /api/logs/audit` 与 `GET /api/logs/audit/export`。
- **语音播放服务器曲库**：开启后轮询小爱对话记录，支持“播放歌曲 卡农”“播放音乐 晴天”“播放本地歌曲 卡农”“播放本地音乐 卡农”“播放 纯音乐”“播放周杰伦的歌”“播放本地歌单 纯音乐”“播放歌单 纯音乐”“下一首”“暂停”“继续”“停止播放”“随机播放”“加入收藏”等自然口语口令，会自动停止小爱原生响应并在小爱音箱上播放服务器曲库；未命中时按规则回退：`播放歌曲 / 播放音乐 / 播放本地歌曲 / 播放本地音乐 <歌名>` 优先本地歌曲，否则在线搜索下载并播放；`播放 <歌名或歌单名>` 依次尝试本地歌曲 → 同名本地歌单 → 在线搜索下载播放；`播放 <歌手或歌单名> 的歌` 依次尝试同名本地歌单 → 本地该歌手歌曲 → 在线搜索下载播放；`播放本地歌单 / 播放歌单 / 播放列表 <歌单名>` 播放指定歌单；只说“播放歌曲 / 播放音乐 / 播放 / 播放本地歌曲 / 播放本地音乐”而未给出歌名时，会切换到随机播放模式并随机播放曲库中的全部歌曲（曲库为空时才提示）。在线歌曲会下载到音乐目录下的“自动下载”独立文件夹，加入曲库后立即播放（该文件夹也会作为独立歌单显示在侧栏）。默认输出为小爱音箱，支持在设置页开关语音口令，日志记录识别、匹配与下载结果。
- **语音帮助与首次引导**：侧栏主导航提供“语音帮助”页面，列出播放歌曲 / 歌单、播放控制、播放模式、收藏、智能推荐、使用提示，以及当前各 AI 推荐主题的自定义语音唤醒命令；页面顶部显示语音口令是否已启用，关闭时可跳转到“系统设置 → 智能音箱”开启。首次进入主界面会自动弹出语音指令引导弹窗，展示主要语音指令，可点击“查看完整帮助”跳转语音帮助页，或点击“我知道了，开始使用”关闭；关闭后在当前浏览器通过 `localStorage` 记住不再主动弹出。
- **语音插件**：在“系统设置 → 语音插件”中管理扩展语音指令的 JavaScript（CommonJS）脚本，支持列表、新增 / 编辑 / 粘贴脚本、上传本地 `.js` / `.cjs` 文件、启用 / 禁用、删除，并可输入一句话测试匹配与执行结果；详情页“插件配置”按分组标签展示（通用配置项按 `userVariables.group` 分组，设备与别名、设备组（带已配置数量）、情景模式（带已配置数量）各自独立成组）。脚本保存在配置目录 `voice_plugins/` 下（脚本文件 `<plugin_id>.js` 权限 `0600`，元数据索引 `voice_plugins.json`，单脚本上限 256KB）。支持规范化后的精确匹配、正则字面量、匹配数组和前缀匹配，处理函数可同步或异步执行，可通过 `ctx.exec` / `ctx.execShell` 执行外部程序、通过 `ctx.http` 请求网络接口并返回语音结果；内置语音口令 → AI 推荐主题唤醒命令 → 已启用语音插件（按安装顺序）依次匹配，首个匹配且返回非空结果的插件生效，失败的插件或返回空结果的插件会继续尝试后续插件（全部失败时返回第一个失败结果）。程序内置 Home Assistant、NEXHOME 与米家语音控制插件（首次启动自动安装、默认不启用；语音插件可通过 `ctx.mihome` 访问已登录小米账号下的米家 MIoT 设备，详见 `docs/voice-plugin-development.md`）。语音插件页面分为「插件管理 / 跨插件配置 / 测试语音指令」三个分组：「跨插件配置」可汇总各声明 `list_devices` 插件的设备并列出供勾选，编成跨插件设备组或配置跨插件的语音指令情景模式（设备组 / 情景模式再各自分组），配置保存在 `voice_plugins/shared.json`（权限 0600），优先于单个插件内的同名设备组 / 情景模式。
- **AI 自动选歌与智能推荐**：可在“系统设置 → AI 自动选歌与智能推荐”配置兼容 OpenAI Chat Completions 的接口地址、API Key 和模型名称，并提供配置“检测”按钮；可启用 AI 自动选歌（下载前让模型从候选中选歌）；可添加多个 AI 推荐主题（如热门歌曲、轻音乐、英文歌曲、乡村音乐、钢琴曲、萨克斯等），主题默认以摘要列表展示，点击“修改”或“新增主题”在“新增 AI 推荐主题 / 修改 AI 推荐主题”对话框中编辑；每个主题独立配置是否启用定时（“启用定时”复选框紧挨“定时时间”输入框）、个人喜好信息、下载目录、定时计划（每天、每周指定星期或每隔 N 天）、每次数量和语音唤醒命令（修改或新增主题名称时下载目录与语音命令会自动联动更新，仍可单独修改），自动下载缓存到对应目录，支持单主题刷新、全部刷新和语音触发；点击新增/修改主题对话框的确认按钮（“添加主题” / “保存修改”）后会自动保存设置，不再需要点击页面右上角的“保存更改”；删除主题确认对话框同样会自动保存，并可选择是否“同时删除歌单”：默认不删除歌单，原歌单降级为普通文件夹歌单，勾选后一并删除对应歌单目录及歌曲文件（不可恢复，主题使用多级目录或与其他主题共用歌单目录时不允许单独删除歌单）；修改或新增主题名称导致下载目录变为新的单级目录时，自动保存会同步重命名已有歌单文件夹（旧目录不被其他主题共用且目标目录不存在时），歌曲索引、收藏等同步更新。
- **切歌渐入渐出**：默认开启，可在“系统设置 → 播放与访问地址”中关闭。浏览器播放通过本地音量渐变实现；小爱音箱通过 MiNA 音量指令先读取设备实际音量，淡出后推送新歌再淡入，并恢复原来的设备音量（不会把音量改成应用内的默认值）。由于每次音量指令都需要一次 MiNA 往返，小爱音箱切歌会多约 1～3 秒的过渡时间。
- **统一播放器**：本地与在线歌曲共用一个队列；顺序播放、列表循环、单曲循环、随机播放；上一首 / 下一首 / 停止、拖动进度、音量、收藏。默认输出为已连接的小爱音箱（没有可用音箱时回退本机浏览器），也可在右上角「输出」中切换。
- **播放歌单设置**：可在“系统设置 → 播放与访问地址”中设置“播放歌单起始歌曲”（`从第一首开始` / `从随机一首开始`，默认随机一首）和“播放歌单播放方式”（`随机播放` / `顺序循环播放`，默认随机播放）。点击音乐库“播放全部”、通过语音“播放歌单 xxx”“播放 xxx”（回退到歌单）、“播放 xxx 的歌”（匹配歌单 / 歌手歌曲）开始播放歌单时，会按这两项设置选择起始歌曲并切换播放模式；显式点击“随机播放”按钮仍始终随机播放。
- **系统设置**：采用左侧分类导航（账号与安全 / 智能音箱 / 播放与访问 / 本地曲库 / 下载插件 / 语音插件 / AI 推荐 / 在线与网络 / 关于），支持访问账号管理（查看用户名 / 访问模式 / 会话过期时间、修改用户名或密码、查看并撤销活跃会话、退出当前登录 / 退出全部设备）、账号与 Cookie、扫码登录、音箱选择、局域网主机地址、音乐目录、忽略目录、在线代理、曲库刷新、设备刷新等；“语音插件”分类用于新增 / 编辑 / 上传 / 启用 / 禁用 / 删除语音扩展脚本并测试口令；“本地曲库”的音乐目录字段提供“选择目录”按钮，打开与首次引导相同的目录选择对话框，从文件系统根目录开始浏览，支持上一级、根目录、输入绝对路径跳转、点击文件夹进入和选择当前目录，显示当前目录路径并校验读写权限；无读写权限、系统根目录以及 Linux/macOS 的 `/etc`、`/proc`、`/sys`、`/dev`、`/var`、`/tmp`、`/usr`、`/boot`、`/run`、`/bin`、`/sbin`、`/lib*` 等目录（macOS 另含 `/System`、`/Library`、`/private`、`/Applications`、`/cores`），Windows 的 `Windows`（含 System32）、`Program Files`、`Program Files (x86)`、`ProgramData`、`$Recycle.Bin`、`System Volume Information` 等目录不可选择，手动输入这些路径或无效路径也会被拒绝；修改音乐目录后会出现“迁移原音乐目录下的文件”选项（默认不勾选），勾选后保存会把原目录中的歌曲和子文件夹移动到新目录，不勾选则只切换目录、原文件保留在原处；其中“智能音箱”中的“扫码登录”入口会打开米家 App 扫码登录弹窗，弹出二维码并自动轮询扫码状态，成功后自动刷新音箱列表并更新默认设备，也可用于重新登录或切换账号；“播放与访问地址”还提供“播放歌单起始歌曲”与“播放歌单播放方式”设置（默认随机一首 + 随机播放，旧配置缺少这两个字段时自动使用默认值），用于点击“播放全部”或语音开始播放歌单时选择起始歌曲与播放模式，显式点击“随机播放”按钮仍始终随机播放。
- **实时同步**：SSE 向前端推送播放器、曲库和设备状态，多标签页保持一致。
- **在线更新与一键升级**：在“系统设置 → 关于”查看当前版本、检查最新发布，页面会显示当前平台升级包的下载地址（文件名、大小、SHA-256，可复制或打开链接）并支持下载匹配当前平台的发布资源；校验 SHA-256 后替换当前可执行文件并自动重启服务。也可以选择手动下载的升级包点击「上传并升级」，后端计算校验值（升级源提供 SHA-256 / 大小时会核对）、解压并验证可执行文件，失败时与在线升级一样自动回退。升级源地址由 `upgrade_url` 配置（默认 GitHub Releases），也可指向自建 JSON 版本清单，下载遵循 `proxy` 设置。升级要求服务用户对可执行文件目录有写权限；重启会清空内存中的网页会话，可能需要重新登录。发布包中的 `install.sh` 同样支持覆盖升级已安装的旧版本：识别已有安装目录与启动参数，保留配置/令牌/收藏/插件/音乐，备份旧程序（`minihomemusic.bak`）并在启动失败时回滚；旧版本 `setting.json` 首次启动时自动迁移并备份为 `setting.json.bak`。
- **响应式界面**：桌面三栏布局与移动端紧凑布局；键盘空格可播放 / 暂停；保留 `prefers-reduced-motion`。

## 架构

```text
                     ┌──────────────────────── 单个二进制 MiniHomeMusic ────────────────────────┐
 浏览器 / 手机 ──HTTP──▶  Go net/http + 内嵌 React 静态资源                                 │
      │  SSE / REST       ├─ internal/server    REST API、SSE、静态资源、配置应用             │
      │                   ├─ internal/player    播放状态机、队列、音箱 URL 下发与定时切歌     │
      │                   ├─ internal/library   扫描、标签/封面/歌词、内置时长解析、收藏      │
      │                   ├─ internal/online    网易云搜索、音源解析、Range 流代理             │
      │                   ├─ internal/xiaomi    小米账号登录、MiNA 设备发现、ubus 控制         │
      │                   └─ internal/config    conf/setting.json 读写（0600）                │
      │                                                                                      │
      └─ 浏览器 <audio> ──▶ /api/stream/local 或 /api/stream/online（支持 Range）              │
                                                                                             │
 小爱音箱 ◀── MiNA / ubus ── 音箱拉取 http://<hostname>/api/stream/... ◀── 同一二进制        │
                     └──────────────────────────────────────────────────────────────────────┘
```

目录结构：

```text
minihomemusic/
├── main.go                     命令行入口、信号处理、HTTP 服务启动
├── internal/
│   ├── auth/                   访问账号密码哈希、会话与 CSRF 管理
│   ├── config/                 配置模型、默认值、旧 setting.json 兼容读取
│   ├── model/                  统一 Track / Playlist / Device 模型
│   ├── library/                曲库扫描、元数据、封面、歌词、时长解析、收藏
│   ├── online/                 网易云搜索、音源解析缓存、Range 代理
│   ├── xiaomi/                 小米登录、令牌持久化、MiNA 请求、ubus 播放控制
│   ├── player/                 播放状态机、队列、输出切换、音箱定时器
│   ├── voiceplugins/           语音插件脚本校验、加载、匹配与执行
│   └── server/                 HTTP 路由、SSE、中间件、静态资源回退
├── web/                        React 19 + TypeScript + Vite 前端
│   ├── src/                    页面与组件（音乐库、搜歌、队列、设置、底部播放器）
│   ├── dist/                   构建产物（已随仓库保留，方便直接 go build）
│   └── embed.go                //go:embed all:dist
├── deploy/minihomemusic.service systemd 单元示例
├── Dockerfile                  多阶段构建：前端构建 → 静态 Go 二进制 → 极简 Alpine
├── Makefile
└── config.example.json         配置示例
```

运行时数据都在配置目录中：

- `conf/setting.json`：应用配置，自动以 `0600` 权限保存（含访问账号用户名与密码哈希）。
- `conf/.mi.token`：小米登录令牌（与旧版 `xiaomusic` 同名同格式）。
- `conf/favorites.json`：收藏歌曲（含本地与在线歌曲元数据）。
- `conf/voice_plugins/`：语音插件脚本与元数据索引（脚本文件 `<plugin_id>.js` 权限 `0600`，索引 `voice_plugins.json`，跨插件设备组与情景模式配置 `shared.json`，单脚本上限 256KB）。

## 快速开始

构建环境需要 **Go 1.24+** 与 **Node.js 20+**（实际使用 Go 1.27.5 / Node.js 24 构建、测试）。运行阶段只需要生成的二进制。

```bash
cd minihomemusic
make build                 # 构建前端 + 编译单一二进制到 bin/minihomemusic
./bin/minihomemusic -config ./conf/setting.json
```

打开 `http://localhost:8090`。首次运行会自动创建配置目录、配置文件和音乐目录。首次访问页面时若尚未初始化访问账号，需要在局域网内创建管理员账号（用户名 2-32 个字符，密码至少 8 位并确认密码）；远程 / 公网客户端无法完成首次初始化。

### 打包发布

在仓库根目录执行 `./package.sh`（或在本目录执行 `make package`），会构建前端并交叉编译**全部支持平台**，输出到根目录 `dist/v<版本>/`：

| 目标 | 产物标识 | 说明 |
| --- | --- | --- |
| `linux/amd64` | `linux-amd64` | Linux x86_64 |
| `linux/arm64` | `linux-arm64` | Linux ARM64（aarch64） |
| `linux/arm` | `linux-arm` | Linux ARMv7 32 位，默认 `GOARM=7`，可用 `GOARM` 覆盖 |
| `darwin/amd64` | `darwin-amd64` | macOS Intel |
| `darwin/arm64` | `darwin-arm64` | macOS Apple Silicon |
| `windows/amd64` | `windows-amd64` | Windows x86_64 |
| `windows/arm64` | `windows-arm64` | Windows ARM64 |

也可以只打包指定平台：

```bash
./package.sh                                     # 全部平台
./package.sh linux/arm64 windows/amd64           # 只打包指定目标
./package.sh host                                # 只打包当前宿主平台
TARGETS="darwin/arm64,linux/arm64" ./package.sh  # 用环境变量指定目标
GOOS=windows GOARCH=amd64 ./package.sh           # 兼容原来的 GOOS/GOARCH 用法
GOARM=6 ./package.sh linux/arm                   # 指定 ARM 变体
```

在 `minihomemusic/` 目录下同样可以使用 `make package`（可带 `TARGETS=...`）、`make package-all` 或 `make package-host`。脚本会按目标平台选择归档格式：Windows 输出 `.zip`，Linux / macOS 输出 `.tar.gz`。产物包括：

- `dist/v<版本>/minihomemusic-v<版本>-<平台>.tar.gz` 或 `.zip`：发布包，顶层目录为 `minihomemusic/`，包含二进制（Windows 为 `minihomemusic.exe`）、示例配置、README、LICENSE、VERSION、历史更新记录 `update.md`、语音插件开发说明 `examples/voice-plugins/README.md` 与简单示例 `examples/voice-plugins/simple-example.js`、安装文档 `install.md` 以及对应平台的部署模板（Linux / macOS 发布包额外包含一键安装脚本 `install.sh`；Linux 为 systemd 单元，macOS 为 launchd plist，Windows 为计划任务 PowerShell 脚本）
- `dist/v<版本>/SHA256SUMS`：该版本目录内全部发布归档的校验值（服务端与通过 `client/build.sh` 构建的客户端产物共用同一版本目录）
- `dist/v<版本>/update.md`：该版本生成时的完整历史更新记录
- `dist/update.md` 与仓库根目录 `update.md`：最新完整历史更新记录
- 仓库根目录 `updates.json` 与 `dist/updates.json`：在线升级 JSON 索引，记录每个版本的更新内容（`notes`）、发布时间与各平台升级文件（`name` / `size` / `sha256` / `url`）；`url` 为相对于 `dist/updates.json` 的路径，例如 `v1.0.36/minihomemusic-v1.0.36-linux-amd64.tar.gz`
- 客户端产物也输出到同一个版本目录：在 `client/` 下执行 `./build.sh linux|android|all`（默认读取根目录 `VERSION`，可用 `--version X.Y.Z` 覆盖）会生成 `dist/v<版本>/minihomemusic-client-v<版本>-linux-x64.tar.gz`、`minihomemusic-client-v<版本>-android.apk` 等带版本号的产物，并更新该版本目录的 `SHA256SUMS`；客户端显示和平台元数据中的版本号与根目录 `VERSION` 一致

打包完成后会自动执行发布流程：

1. 调用 `opencode run --auto` 根据上次发布以来的提交和未提交改动归纳当前版本的更新内容；
2. 将当前版本的更新内容、升级文件和校验值写入 `updates.json`（保留历史版本条目并追加/更新当前版本），同时复制到 `dist/updates.json`；升级文件位于 `dist/v<版本>/`，其 `url` 字段记录相对索引文件的路径；
3. 版本号最后一位数字自动加 1（例如 `1.0.0` → `1.0.1`），写入仓库根目录 `VERSION`，并同步 `client/pubspec.yaml` 与 `client/lib/app_info.dart` 中的客户端版本号；
4. 在 Git 仓库中自动 `git add -A` 并提交当前改动，提交信息使用本次更新内容，随后创建本地 annotated tag `v<版本>`（如 `v1.0.33`）。

客户端在 `client/` 下执行 `./build.sh` 时也会通过 Flutter 的 `--build-name` / `--build-number` 写入各平台应用版本信息，并用 `--dart-define=CLIENT_VERSION` 注入界面显示的版本号；Linux 压缩包和 Windows 目录内还会附带 `VERSION` 文件。

交叉编译统一使用 `CGO_ENABLED=0`，Go 产物为静态单文件；构建前端只需要执行一次。Windows 压缩包需要系统提供 `zip` 或 `python3`，Linux / macOS 压缩包使用系统自带的 `tar`。

> 本地验证打包流程时可设置 `PACKAGE_SKIP_GIT=1` 跳过自动提交和本地 tag；未安装或无法调用 `opencode` 时会回退到 Git 提交记录生成更新内容（也可用 `PACKAGE_OPENCODE=0` 主动跳过 `opencode`）。Home Assistant、NEXHOME 与米家内置语音插件脚本位于 `internal/voiceplugins/embedded/`，通过 `go:embed` 编译进入可执行文件，不随发布包额外复制；打包时会把 `examples/voice-plugins/` 下的开发说明和简单示例复制到发布包及安装目录的 `examples/voice-plugins/` 下，方便用户参考开发自己的语音插件。打包时会把本次更新内容追加到仓库根目录 `update.md`（保留所有历史版本，缺少的历史版本会从 `updates.json` 补齐），并把该文件放进每个发布包。安装脚本会将 `update.md` 安装到安装目录，可在 Web 页面“系统设置 → 关于 → 更新记录”查看。

每次成功打包后，版本号最后一位数字自动加 1（例如 `1.0.0` → `1.0.1`），版本号保存在仓库根目录的 `VERSION` 文件中；`make build` 也会使用该版本号。

### 单程序部署

生成的 `bin/minihomemusic` 或发布包里的二进制已经内嵌前端，复制到目标设备即可。Linux、macOS 和 Windows 的配置目录可以通过 `-config` 指定，默认保存在运行目录下的 `conf/`；音乐目录通过 `setting.json` 的 `music_path`（或网页「系统设置 → 本地曲库」）配置，默认是运行目录下的 `music/`。

Linux / macOS 的 `.tar.gz` 发布包内还附带 `install.sh` 一键安装脚本（运行后在部署目录生成 `uninstall.sh`）和详细说明 `install.md`：解压后执行 `sudo ./install.sh` 即可安装并启动服务，普通用户直接运行则安装到 `~/minihomemusic`。完整选项、服务管理与卸载方式见仓库根目录 [`install.md`](deployment.md)（发布包内为同目录 `install.md`）。

#### Linux（含 NAS / ARM）

```bash
# 本机构建（或先用 ./package.sh 生成目标平台发布包）
make build

# 复制到 NAS / 小主机
scp bin/minihomemusic nas:/opt/minihomemusic/

# 在目标设备运行（配置与音乐可放在任意位置）
ssh nas
mkdir -p /opt/minihomemusic/conf /data/music
/opt/minihomemusic/minihomemusic -config /opt/minihomemusic/conf/setting.json
# 如需使用 /data/music，请在首次引导或 setting.json 的 music_path 中设置为 /data/music
```

浏览器访问 `http://NAS_IP:8090`。

Linux ARM 设备（树莓派、ARM 小主机、路由器等）请选择对应发布包：64 位系统（如 Raspberry Pi OS 64 位、ARM 服务器）用 `linux-arm64`，32 位 ARMv7 系统用 `linux-arm`。解压后运行方式与上面一致，也可以直接执行包内的 `sudo ./install.sh` 一键安装为 systemd 服务：

```bash
tar -xzf minihomemusic-v<版本>-linux-arm64.tar.gz
cd minihomemusic
./minihomemusic -config ./conf/setting.json
```

使用 systemd 常驻（按实际目录修改 `ExecStart`，适用于各 Linux 架构）：

```bash
sudo install -Dm755 bin/minihomemusic /opt/minihomemusic/minihomemusic
sudo mkdir -p /opt/minihomemusic/conf
sudo cp deploy/minihomemusic.service /etc/systemd/system/minihomemusic.service
sudo systemctl daemon-reload
sudo systemctl enable --now minihomemusic
```

#### macOS（Intel / Apple Silicon）

从发布包解压后直接运行（Apple Silicon 选 `darwin-arm64`，Intel 选 `darwin-amd64`）：

```bash
tar -xzf minihomemusic-v<版本>-darwin-arm64.tar.gz
cd minihomemusic
./minihomemusic -config ./conf/setting.json
```

如果是浏览器下载的发布包，首次运行被 Gatekeeper 阻止时，可以执行 `xattr -dr com.apple.quarantine ./minihomemusic` 后再运行，或在“系统设置 → 隐私与安全性”中允许。发布包内的 `deploy/com.minihomemusic.plist` 是 launchd 常驻模板，按实际路径修改后复制到 `~/Library/LaunchAgents/` 或 `/Library/LaunchAgents/`，再执行 `launchctl load -w <plist 路径>` 即可开机启动。

#### Windows（x64 / ARM64）

解压 `minihomemusic-v<版本>-windows-<架构>.zip`，在 PowerShell 中运行：

```powershell
cd .\minihomemusic
.\minihomemusic.exe -config .\conf\setting.json
```

浏览器打开 `http://localhost:8090`。首次运行时 Windows 防火墙会询问是否允许访问网络，如需手机或小爱音箱访问，请允许专用网络。发布包内的 `deploy/install-windows-task.ps1` 可以创建登录时自动启动的计划任务（按需传入 `-ConfigPath`、`-MusicPath`，建议在管理员 PowerShell 中执行）：

```powershell
powershell -ExecutionPolicy Bypass -File .\deploy\install-windows-task.ps1
```

#### Docker（多平台镜像）

镜像内仍只有单个二进制 + CA 证书 + 时区数据；Dockerfile 会按目标平台交叉编译 Go 二进制，并使用构建机架构执行前端构建：

```bash
# 本机平台
docker build -t minihomemusic .
docker run -d --name minihomemusic --restart unless-stopped \
  -p 58090:8090 \
  -v /host/music:/data/music \
  -v /host/conf:/data/conf \
  minihomemusic

# 指定平台 / 多架构构建（BuildKit）
docker buildx build --platform linux/arm64 -t minihomemusic:arm64 --load .
docker buildx build --platform linux/amd64,linux/arm64,linux/arm/v7 \
  -t <你的镜像仓库>/minihomemusic:latest --push .
```

### 命令行参数

| 参数 | 环境变量 | 说明 |
| --- | --- | --- |
| `-config` | `MINIHOMEMUSIC_CONFIG` | 配置文件路径，默认 `./conf/setting.json` |
| `-port` | `MINIHOMEMUSIC_PORT` | 运行时覆盖监听端口（默认 `8090`） |
| `-listen` | `MINIHOMEMUSIC_BIND` | 运行时覆盖监听地址（默认 `0.0.0.0`） |
| `-version` | — | 输出版本号 |
| — | `MINIHOMEMUSIC_LOG_LEVEL=debug` | 打开调试日志 |

## 配置说明

配置文件示例见 [`config.example.json`](../minihomemusic/config.example.json)。系统设置页面可修改除端口 / 监听地址、`trusted_proxies` 之外的大部分选项；修改端口、监听地址与 `trusted_proxies` 请编辑 `setting.json` 或使用命令行参数。

| 字段 | 默认值 | 说明 |
| --- | --- | --- |
| `account` | `""` | 小米账号（手机号 / 邮箱 / 小米 ID） |
| `password` | `""` | 小米账号密码（明文保存在 `0600` 配置文件中，读取接口不会返回） |
| `cookie` | `""` | 可选登录 Cookie：`userId=...; passToken=...` 或 `userId=...; serviceToken=...` |
| `web_username` | `""` | Web 访问用户名；首次在局域网打开页面时通过初始化页面创建，之后可在「系统设置 → 账号与安全」修改。为空表示尚未初始化访问账号 |
| `web_password_hash` | `""` | Web 访问密码哈希（加盐 PBKDF2-HMAC-SHA256，210,000 次迭代），由程序写入；请勿手动填写明文密码或伪造哈希。为空表示尚未初始化访问账号，首次打开页面时会引导创建 |
| `trusted_proxies` | `[]` | 可信任的反向代理 IP 或 CIDR 列表，例如 `["172.17.0.1", "10.0.0.0/8"]`；回环地址始终受信任。仅当请求来自受信任代理时才采信 `X-Forwarded-For` / `X-Real-IP` 与 `X-Forwarded-Proto`。不在设置页面中提供，请编辑 `setting.json` |
| `hostname` | `""` | 小爱音箱访问本机的局域网地址，如 `http://192.168.1.10:8090`；详见下文 |
| `bind` | `0.0.0.0` | 监听地址；改为 `127.0.0.1` 可只允许本机访问（适合同机反向代理或配合 VPN） |
| `port` | `8090` | HTTP 端口 |
| `music_path` | `./music` | 音乐目录，可填绝对路径；一级子目录成为歌单。首次引导和“系统设置 → 本地曲库”均可手动填写或通过“选择目录”浏览选择（屏蔽系统目录与不可写目录）；修改时可通过 `PUT /api/settings` 的 `migrate_music_files` 选择是否迁移原目录文件 |
| `device_did` | `""` | 默认小爱音箱的 `miotDID`；刷新设备后会自动选中第一台 |
| `proxy` | `""` | 在线搜歌 / 在线播放使用的 HTTP 代理，如 `http://127.0.0.1:7890`；在线更新下载同样遵循该设置 |
| `upgrade_url` | `https://github.com/xxNull-lsk/minihomemusic/releases` | 在线更新检查地址；默认为 GitHub Releases 页面，也可填自建 JSON 版本清单接口，说明见下文「在线更新与升级服务器」；可在“系统设置 → 关于”修改 |
| `exclude_dirs` | `["tmp","cache","@eaDir",".git"]` | 扫描时忽略的子目录名 |
| `online_source` | `netease` | 内置在线音源，目前为网易云 |
| `plugin_list_url` | MusicFree 官方 `plugins.json` | MusicFree 插件列表订阅地址；可在“系统设置 → MusicFree 插件源”修改并刷新 |
| `voice_enabled` | `true` | 是否启用小爱语音口令轮询；可在“系统设置 → 智能音箱”中开关 |
| `fade_enabled` | `true` | 切歌时是否渐入渐出；浏览器渐变本地音量，小爱音箱通过音量指令淡出 / 淡入并恢复设备原音量，可在“系统设置 → 播放与访问地址”中开关 |
| `playlist_start_mode` | `random` | 播放歌单时的起始歌曲选择：`first` 从第一首开始、`random` 从随机一首开始；可在“系统设置 → 播放与访问地址 → 播放歌单起始歌曲”中修改，旧配置缺失时自动按 `random` 处理 |
| `playlist_play_mode` | `shuffle` | 播放歌单时的播放方式：`shuffle` 随机播放、`repeat_all` 顺序循环播放；可在“系统设置 → 播放与访问地址 → 播放歌单播放方式”中修改，旧配置缺失时自动按 `shuffle` 处理 |
| `ai_select_enabled` | `false` | 是否在语音自动下载前调用大模型选择最匹配歌曲 |
| `ai_api_url` | `""` | 兼容 OpenAI Chat Completions 的接口地址；填写 `/v1` 结尾地址时会自动补全 `/chat/completions` |
| `ai_api_key` | `""` | AI 接口 API Key（明文保存在 `0600` 配置文件中，读取接口不会返回；本地模型可留空） |
| `ai_model` | `""` | AI 模型名称，如 `gpt-4o-mini`、`deepseek-chat` |
| `ai_recommend_themes` | 默认 1 个「热门歌曲」主题 | 智能推荐主题数组，每项包含 `id`、`name`、`keywords`（个人喜好）、`directory`（下载目录，相对音乐目录，默认为主题名称）、`schedule_time`（本地时间 HH:MM，可多个逗号分隔）、`schedule_mode`（定时模式：`daily` 每天（默认，兼容旧配置）、`weekdays` 每周指定星期、`interval` 每隔 N 天）、`schedule_weekdays`（`weekdays` 模式使用，1-7 表示周一至周日，如 `[1,3,5]` 即周一、三、五）、`schedule_interval_days`（`interval` 模式使用，间隔天数 1-365）、`schedule_start_date`（`interval` 模式可选起始日期 YYYY-MM-DD，从该日期起按间隔计算；留空则按自然日序号每 N 天执行）、`voice_command`（语音唤醒命令）、`count`（1-30 首）、`schedule_enabled`（是否启用该主题的定时任务）、`created_at`（主题创建时间，RFC3339，由服务端首次保存时写入，旧配置加载时自动补齐）、`last_refreshed_at`（最后一次成功刷新时间，RFC3339，由服务端在刷新成功后写入；尚未刷新时为空）；主题名称、下载目录、语音命令不能重复，编辑已有主题时服务端会保留这两个时间戳。旧版全局 `ai_recommend_enabled` 和 `ai_recommend_time/keywords/count` 会自动迁移到默认主题的 `schedule_enabled` 与相关字段 |

> 为兼容旧部署，程序仍识别 `MIMUSIC_CONFIG`、`MIMUSIC_PORT`、`MIMUSIC_BIND`、`MIMUSIC_LOG_LEVEL` 等旧环境变量；新旧变量同时存在时优先使用 `MINIHOMEMUSIC_*`。

### 访问账号、会话与公网访问

- 首次访问：若尚未初始化访问账号，打开 Web 界面会显示初始化页面，要求创建管理员账号（用户名 2-32 个字符，密码至少 8 位并确认密码）。首次初始化仅允许从局域网访问，远程 / 公网请求会返回 403 `lan_only`，请先在局域网内完成初始化。密码仅以加盐 PBKDF2-HMAC-SHA256（210,000 次迭代）哈希保存在 `setting.json` 的 `web_username` / `web_password_hash` 中，明文密码不会保存，也不会由 API 返回。
- 认证范围：除 `GET /api/health`、`GET /api/auth/status`、`POST /api/auth/login`、`POST /api/auth/setup` 外，所有 `/api/*` 接口都需要登录；此外，下发给小爱音箱的 `/api/stream/*` 播放地址会自动附加 24 小时有效的 HMAC 签名参数 `st`，携带有效签名的流请求无需浏览器会话 Cookie（令牌绑定具体路径与查询参数，不能用于其他接口）。静态前端资源保持公开，以便加载登录页。
- 会话与 CSRF：登录成功后下发 HttpOnly、SameSite=Lax 的会话 Cookie `mhm_session`（通过 HTTPS 或受信任代理转发 `X-Forwarded-Proto: https` 时附加 `Secure`），会话保存在内存中，7 天后过期，服务重启后需要重新登录。POST / PUT 等修改类请求必须携带 `X-CSRF-Token` 请求头（令牌由 `/api/auth/status`、`/api/auth/login`、`/api/auth/setup`、`/api/auth/account` 返回），缺失或不匹配返回 403 `csrf_failed`。
- 登录限流：同一客户端 IP 在 15 分钟内登录失败或当前密码校验失败 5 次后会被锁定 15 分钟，返回 429 并携带 `Retry-After`。
- 安全响应头：服务端为响应添加 `Content-Security-Policy`、`X-Frame-Options: DENY`、`X-Content-Type-Options: nosniff`、`Referrer-Policy: same-origin`、`Permissions-Policy`，HTTPS 请求还会返回 HSTS。
- 账号管理：在「系统设置 → 账号与安全」可查看当前用户名、访问模式（局域网 / 公网）和会话过期时间；修改用户名 / 密码需验证当前密码，修改后会轮换当前会话 Cookie 与 CSRF Token 并退出其他所有会话；可查看活跃会话列表（IP、User-Agent、登录 / 最近活跃 / 过期时间、当前设备标记），撤销指定会话，或「退出当前登录」「退出全部设备」。如果忘记管理员密码，可停止服务后编辑 `setting.json` 清空 `web_username` 与 `web_password_hash`，重启后在局域网内重新初始化账号。
- 公网访问范围：登录后，网页端可从公网使用曲库浏览、本地 / 在线 / 插件音频流播放、在线搜索、收藏、浏览器播放（`target: browser`）、下载和设置修改等功能。小爱音箱相关接口 `/api/devices*`、`/api/xiaomi/*`、`/api/voice/command`，以及音箱目标播放 / 控制（`/api/player/play`、`/api/player/target` 指定音箱，或共享播放器当前目标为音箱时的控制请求）仅限局域网，远程请求返回 403 JSON 错误码 `lan_only`。远程访问时 `/api/bootstrap` 与 `/api/events` 会隐藏设备列表、设备事件与设备 ID，前端隐藏音箱选项并固定使用浏览器播放。
- 局域网判定与 `trusted_proxies`：客户端 IP 默认取直接连接对端地址；回环地址、RFC1918 / ULA 私有地址和链路本地地址视为局域网。若服务位于同机回环反向代理之后，或代理地址位于 `trusted_proxies`（IP 或 CIDR 数组，例如 `["172.17.0.1", "10.0.0.0/8"]`，回环始终受信任）中，则采信 `X-Forwarded-For`（或 `X-Real-IP`）与 `X-Forwarded-Proto`，从最靠近服务端的跳数往前解析，并忽略可伪造的最左端条目。`trusted_proxies` 不在设置页面中提供，请直接编辑 `setting.json`。

> **重要**：反向代理必须转发真实客户端 IP 与协议头。如果代理未转发 `X-Forwarded-For` / `X-Real-IP`，远程请求会以代理 / 回环地址被识别为局域网来源，设备接口也会变得可远程访问；请同时转发 `X-Forwarded-Proto`，以便 HTTPS 下会话 Cookie 正确带上 `Secure`。

Nginx 反向代理示例（同机代理，服务监听 `127.0.0.1:8090`）：

```nginx
server {
    listen 443 ssl;
    server_name music.example.com;

    ssl_certificate     /etc/letsencrypt/live/music.example.com/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/music.example.com/privkey.pem;

    location / {
        proxy_pass http://127.0.0.1:8090;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "";
        proxy_buffering off;
        proxy_read_timeout 1h;
    }
}
```

- 公网暴露建议：务必使用 HTTPS 反向代理（Caddy / Nginx）或 VPN，不要把明文 HTTP 直接暴露到公网。反向代理与服务在同一台机器时可将 `bind` 设为 `127.0.0.1`（命令行 `-listen 127.0.0.1` 或 `setting.json`）；Docker 或独立主机上的代理等非回环来源需将该代理 IP / 网段加入 `trusted_proxies`。

### 小爱音箱的“主机地址”

小爱音箱会主动向 `http://<hostname>/api/stream/...` 拉取音频，因此 `hostname` 必须是音箱能访问到的地址：

- 推荐填写本机的局域网地址，例如 `http://192.168.1.10:8090`。设置页面会列出检测到的本机局域网地址，点击即可填入。
- 留空时服务端会使用当前浏览器请求的 Host。若你用 `http://localhost:8090` 打开页面，下发给音箱的地址也会是 localhost，音箱将无法访问。
- 修改后请点击“保存更改”；正在以音箱为输出时，建议先停止播放再切换。
- 服务端下发给音箱的音频地址会自动附加 24 小时有效的 HMAC 签名参数 `st`，因此音箱无需登录 Cookie 即可拉取音频；令牌绑定具体路径与查询参数，不能用于访问其他接口。

### MusicFree 插件源

MiniHomeMusic 支持 MusicFree 格式的 JS 插件（CommonJS 脚本）作为在线音乐搜索、播放和语音自动下载的来源：

1. 打开“系统设置 → MusicFree 插件源”，点击“刷新插件列表”，从订阅地址（默认 MusicFree 官方 `plugins.json`）选择插件点击“安装”；保存设置后可修改插件列表地址。
2. 也可以直接粘贴单个插件脚本地址安装，或点击“上传插件文件”选择本地 `.js` / `.cjs` 插件脚本上传安装，例如：
   - `https://gitee.com/kevinr/tvbox/raw/master/musicfree/plugins/xiaowo.js`（小蜗音乐）
   - `https://gitee.com/kevinr/tvbox/raw/master/musicfree/plugins/htqyy.js`（好听轻音乐）
   - 本地文件方式与 URL 安装校验一致；同一文件名再次上传会更新原插件（保留启用状态、变量和优先顺序）。
3. 安装后默认启用，可在插件卡片中启用 / 禁用、更新、移除，并用 ↑ / ↓ 调整优先顺序（越靠前越优先参与搜索和语音自动下载）；WebDAV / Navidrome 等需要变量的插件会显示对应输入框，保存后通过 `env.getUserVariables()` 注入插件。
4. “在线搜歌”页面的来源下拉框可选择“全部来源”、内置网易云或某个已启用插件；语音口令“播放本地歌曲 / 播放本地音乐”在曲库未命中时，也会同时搜索内置音源和已启用插件并下载可播放结果到 `<music_path>/自动下载/`。
5. 浏览器和小爱音箱播放插件音源时，通过本机 `/api/stream/plugin` 代理转发音频流和 Range 请求，因此插件返回的自定义请求头、User-Agent 等会由服务端处理；插件状态和脚本保存在配置目录的 `plugins/` 下。

兼容说明：

- 支持 MusicFree 插件定义中的 `search`、`getMediaSource`、`getMusicInfo` 等方法及常用额外字段（如 `songmid`、`copyrightId`），插件返回的完整 music item 会随歌曲保存以用于后续取链。
- 内置模块兼容层：`axios`、`cheerio`、`crypto-js`（MD5 / SHA / HMAC / AES 常用接口）、`dayjs`、`he`、`qs`、`big-integer`、`webdav`、`@react-native-cookies/cookies`，以及 `URL`、`URLSearchParams`、`fetch`、`Buffer`、`btoa`/`atob` 等基础对象。
- 插件脚本会在服务进程内执行并拥有网络访问能力，请只安装可信来源的脚本；插件返回的 `.m3u8` 等流媒体播放列表暂不支持下载，部分音源是否可播放取决于插件后端和版权限制。

### AI 自动选歌与智能推荐

- 在“系统设置 → AI 自动选歌与智能推荐”中填写 AI 接口地址、模型名称、API Key（可选），可点击“检测”按钮：会使用当前填写但尚未保存的地址/模型/API Key（API Key 留空时复用已保存值）发送一条短消息，并显示连接成功、模型名、耗时和模型回复。
- 接口需兼容 OpenAI Chat Completions（`POST /chat/completions`，使用 `Authorization: Bearer <API Key>`）；兼容 OpenAI、DeepSeek、OpenCode Go 等常见服务及本地兼容服务。请求会自动附带 `User-Agent: MiniHomeMusic/<版本>` 和稳定的 `x-opencode-session` 会话头，以兼容 OpenCode Go 的路由要求；日志仅记录模型名、选中歌曲和理由，不记录 API Key。
- **AI 自动选歌**：勾选“启用 AI 自动选歌”后，语音口令“播放本地歌曲 / 播放本地音乐”在曲库未命中、完成内置网易云与 MusicFree 插件搜索后，会把搜索候选（最多前 10 个）交给大模型，由模型返回最匹配的候选编号，再优先下载该歌曲；若该候选下载失败，仍会继续尝试其余候选。AI 接口调用失败、超时或返回格式异常时会记录警告并回退到原有本地匹配排序；若模型明确返回无匹配（`index: -1`），则不会下载歌曲并返回提示。
- **AI 定时智能推荐（多主题）**：在设置页“AI推荐主题”中以摘要列表展示所有主题（主题名称、定时启用 / 未启用徽标、下载目录、可读的定时计划、创建时间、最后刷新时间、每次数量、语音命令和个人喜好）；点击“新增主题”或每项“修改”按钮，在“新增 AI 推荐主题 / 修改 AI 推荐主题”对话框中新增或编辑主题（点击确认按钮“添加主题” / “保存修改”后会自动保存设置，无需再点击页面右上角的“保存更改”），例如：
  - 热门歌曲：默认目录 `热门歌曲`，每天 `08:00`，语音命令 `刷新本地热门歌曲`；
  - 轻音乐：默认目录 `轻音乐`，每天 `09:00`，个人喜好 `钢琴、久石让、放松`，语音命令 `刷新本地轻音乐`；
  - 英文歌曲 / 乡村音乐 / 钢琴曲 / 萨克斯：各自独立目录、定时计划、个人喜好与语音唤醒命令。
  每个主题支持是否启用定时、主题名称、个人喜好信息、下载目录、定时计划、每次推荐数量（1-30）和语音唤醒命令（默认前缀为 `刷新本地` 加主题名称，如 `刷新本地热门歌曲`）；对话框中“启用定时”复选框紧挨“定时时间”输入框，每个主题独立保存 `schedule_enabled`。定时计划的 `schedule_mode` 支持 `daily`（每天，默认，兼容旧配置）、`weekdays`（每周指定星期，`schedule_weekdays` 使用 1-7 表示周一至周日，如 `[1,3,5]` 即周一、三、五）和 `interval`（每隔 N 天，`schedule_interval_days` 范围 1-365，可选 `schedule_start_date` 以 YYYY-MM-DD 指定起始日期，从该日期起按间隔计算；留空则按自然日序号每 N 天执行）；`schedule_time` 仍为本地时间 HH:MM，可逗号分隔多个时间。新增或修改主题名称时，下载目录和语音唤醒命令会自动联动更新（语音命令默认变为 `刷新本地` 加新主题名），用户之后仍可单独修改。下载目录默认与主题名称相同（如主题「轻音乐」默认下载到 `<music_path>/轻音乐/`），也可以改成其他相对目录；主题名称、目录、语音命令不能重复，目录不能越出音乐目录。设置页摘要列表会展示可读的定时计划（如“每天 08:00”“每周一、三、五 08:00”“每 2 天，从 2026-12-20 起 08:00”）。只有启用定时的主题会按各自设定时间调用大模型，围绕主题和个人喜好推荐歌曲，自动搜索网易云和已启用 MusicFree 插件，并下载到该主题的目录（自动成为侧栏文件夹歌单）；未启用定时的主题仍可手动立即刷新或通过语音命令刷新。已缓存过的同歌名/歌手歌曲不会重复下载。
- **删除主题与目录同步**：在“AI推荐主题”中删除主题时会弹出确认对话框，确认后会自动保存设置，并可选择是否“同时删除歌单”。默认不删除歌单，该主题原本对应的歌单会降级为普通文件夹歌单，可在“系统设置 → 本地曲库 → 本地文件夹歌单”中继续管理；勾选“同时删除歌单”后，确认时会一并删除对应歌单目录和其中的歌曲文件（不可恢复；如果主题使用多级目录或与其他主题共用歌单目录，则不允许单独删除歌单）。修改或新增主题名称导致下载目录变为新的单级目录时，自动保存会同步重命名已有的 AI 主题歌单文件夹（旧目录不被其他主题共用且目标目录不存在时），歌曲索引、收藏等同步更新。
- 设置页每个主题都有“立即刷新”，另有“立即刷新全部主题”；点击“立即刷新”或“立即刷新全部主题”时会先自动保存当前设置再执行刷新，避免出现“智能推荐主题不存在”的错误；在“AI推荐主题”中通过“新增 AI 推荐主题 / 修改 AI 推荐主题”对话框点击“添加主题”或“保存修改”，或通过删除主题确认对话框确认后，设置会自动保存，无需再点击页面右上角的“保存更改”；在音乐库中打开 AI 推荐主题歌单时，左上角分类文字显示“AI推荐主题”，已启用定时刷新时显示“定时刷新”标识，操作区提供“刷新歌单”“新增主题”“删除主题”“管理主题”按钮（不再显示本地文件夹歌单的“新建歌单 / 删除歌单 / 管理歌单”），点击“刷新歌单”会立即调用 AI 刷新该主题并下载新歌到此歌单，点击“新增主题”“删除主题”会跳转到“系统设置 → AI 推荐”分类并直接打开对应对话框（对应对话框确认后会自动保存设置；“删除主题”仍默认保留歌单、可勾选同时删除歌单）；空歌单时提示通过“刷新歌单”让 AI 立即推荐下载，或在 AI 推荐主题中启用定时刷新。`POST /api/recommend/refresh` 可传 `{"theme_id":"主题ID"}` 刷新单个主题，不传则刷新全部主题。语音说某个主题的唤醒命令只刷新该主题；说“刷新智能推荐歌单”会刷新全部主题。
- AI 配置检测接口：`POST /api/ai/test`，支持传入当前表单中的 `ai_api_url`、`ai_api_key`、`ai_model` 进行未保存配置检测。

### 首次打开与账号绑定

- 首次访问 Web 界面时，若尚未创建访问账号，会先显示初始化页面，要求在本机局域网内创建管理员账号（用户名 2-32 个字符，密码至少 8 位并确认密码）；首次初始化仅允许局域网客户端执行，远程 / 公网请求会返回 403 `lan_only`。
- 创建并登录管理员账号后，当没有已验证的小米登录会话（`.mi.token` 中同时存在落库的 userId 与 serviceToken）时，打开页面会显示绑定引导页，而不是直接进入音乐库。仅保存了账号密码但登录尚未成功，也仍会进入引导页，方便改用扫码或 Cookie。
- 引导页默认选中并优先展示 **米家扫码**（标签顺序依次为“米家扫码 / 账号密码 / Cookie 登录”）：进入页面即自动生成米家 App 登录二维码，打开手机米家 App → 扫一扫 → 确认登录；扫码成功后会自动刷新设备并进入绑定成功步骤。若密码正确但小米返回 `securityStatus=16`（新设备风控 / 二次验证），推荐使用此方式；旧版经验也表明跨设备短信验证经常无效。
- 原有两种方式仍可选：
  - **账号密码**：正常小米账号密码登录；
  - **Cookie 登录**：粘贴浏览器登录后取得的 `userId` + `passToken` / `serviceToken`。
- 绑定成功后展示已发现的小爱音箱，点击“进入 MiniHomeMusic”即可开始使用。
- 如果暂时不想绑定，可以点击“暂不绑定，先进入小家音乐台”：本地曲库与在线搜歌仍可正常使用；页面顶部会持续显示绑定横幅，右上角“输出”菜单中的设备入口也会引导回绑定页。该“稍后”仅在当前页面会话有效，刷新后仍未验证通过会再次进入引导。
- 登录失败时，错误提示区提供“用米家 App 扫码登录（推荐）”“改用 Cookie 登录”以及“下载诊断日志”入口。

### 小米账号登录与旧数据迁移

- 推荐在“系统设置 → 智能音箱”点击“扫码登录”打开弹窗，使用米家 App 扫码登录：弹窗会展示二维码并自动轮询扫码状态，成功后自动刷新小爱音箱列表并更新默认设备；该入口也可用于重新登录或切换账号。
- 填入小米账号密码后点击“保存更改”，页面会自动刷新设备；也可以单独点击“刷新设备”。登录成功后令牌写入 `conf/.mi.token`，之后的请求优先复用令牌。
- 如果密码正确但仍报错：请先查看错误提示或下载诊断日志。典型情况是小米 `serviceLoginAuth2` 返回 `code=0`、`result=ok` 但 `securityStatus=16` 并缺少 `nonce/ssecurity/location` —— 这表示密码已通过，但账号/设备触发了新设备二次验证，密码流程无法取得 serviceToken；请改用“米家扫码”登录（绑定引导页或系统设置的“扫码登录”）。日志会记录 `security_status=16`、`password_accepted=true`、`has_notification_url=true` 等脱敏字段。
- 复用旧版 `xiaomusic` 的登录状态：把旧配置目录下的 `.mi.token` 复制到新的配置目录即可（令牌格式兼容）；`setting.json` 中的 `account`、`password`、`hostname`、`port`、`music_path`、旧字段 `mi_did` 等常用字段也能被直接读取，保存后写回精简后的新格式。
- **安全提示**：配置文件和令牌文件权限为 `0600`。Web 访问账号的密码仅以加盐 PBKDF2-HMAC-SHA256 哈希保存，不会明文存储；但小米账号 `password` / `cookie` 仍为明文保存在 `setting.json` 中，请妥善保护配置目录。服务内置登录鉴权、会话 Cookie 与 CSRF 校验，登录后网页端可经 HTTPS 反向代理从公网访问；小爱音箱设备接口与音箱播放控制仍仅限局域网。公网部署请务必使用 HTTPS 反向代理或 VPN，确保代理转发真实客户端 IP 与协议头，并可将 `bind` 设为 `127.0.0.1` 仅监听本机回环。

### 用语音播放服务器里的音乐

启用语音口令后（默认开启），可以直接对小爱音箱说（口令前可加“小爱同学”“请”“帮我”等，句尾常见标点和“吧 / 啊 / 呀”等语气词会被忽略）：

语音指令的匹配顺序为：内置语音口令 → AI 推荐主题唤醒命令 → 跨插件情景模式 → 跨插件设备组 → 已启用的语音插件（按安装顺序），首个匹配且返回非空结果的配置生效；某个插件匹配或执行失败、或返回空结果时会继续尝试后续插件，全部失败时返回第一个失败结果；语音插件命中时，语音轮询日志会记录意图 `voice_plugin`。

- **播放歌曲 / 音乐**：`播放歌曲 <歌名>`、`播放音乐 <歌名>`，以及原有的 `播放本地歌曲 <歌名>`、`播放本地音乐 <歌名>`（如“播放歌曲 卡农”“播放本地音乐 晴天”）
  - 优先在本地曲库中按歌名 / 歌手 / 专辑 / 文件名模糊匹配；同一文件夹歌单会成为当前播放队列，因此之后说“下一首”可继续播放同歌单歌曲。
  - **本地没有匹配歌曲时**：会自动通过内置在线音源（网易云）和已启用的 MusicFree 插件搜索，按匹配度优先尝试前几个可播放结果，下载音频后放入 `<music_path>/自动下载/` 独立目录（该目录会自动出现在侧栏歌单中），随后立即推送播放；之后再说同一首歌会优先命中本地文件，不会重复下载。下载的音频文件以 `歌名-歌手.mp3`（或其他实际音频扩展名）命名，日志会记录搜索、尝试下载、失败回退和最终保存路径。
- **自然口语播放歌曲 / 歌单**：`播放 <歌名或歌单名>`
  - 先找本地歌曲；找不到时尝试同名本地歌单；仍找不到时按上述规则在线搜索、下载到“自动下载”目录并播放。回退到歌单播放时，会按“系统设置 → 播放与访问地址”中的播放歌单起始歌曲与播放方式设置选择起始歌曲并切换播放模式。
- **播放歌手歌曲 / 歌单**：`播放 <歌手或歌单名> 的歌`（如“播放周杰伦的歌”）
  - 优先按名称匹配本地歌单；没有匹配歌单时播放本地该歌手的歌曲；本地也没有时在线搜索下载并播放。
- **播放歌单**：`播放本地歌单 <歌单名>`、`播放本地列表 <歌单名>`、`播放歌单 <歌单名>`、`播放列表 <歌单名>`、`播放本地收藏`；其中 `播放 <歌单名>` 会走“本地歌曲 → 同名本地歌单 → 在线搜索”的回退顺序。语音开始播放歌单时会遵循“系统设置 → 播放与访问地址”中的播放歌单设置：按“播放歌单起始歌曲”（`从第一首开始` / `从随机一首开始`，默认随机一首）选择起始歌曲，并按“播放歌单播放方式”（`随机播放` / `顺序循环播放`，默认随机播放）切换播放模式；通过“播放 <歌手或歌单名> 的歌”匹配到歌单或歌手歌曲时同样适用
- **播放控制**：`下一首` / `下一曲` / `切歌` / `换一首`、`上一首` / `上一曲`、`暂停` / `暂停播放` / `暂停音乐`、`继续` / `继续播放` / `恢复播放`、`停止` / `停止播放` / `停` / `关闭` / `关掉` / `关机`（停止类口令会同步停止小爱音箱正在播放的音频）
- **播放模式**：`随机播放` / `单曲循环` / `全部循环` / `列表循环` / `顺序播放`
- **智能推荐**：每个主题可自定义语音唤醒命令（默认命令为 `刷新本地` 加主题名，如 `刷新本地热门歌曲`、`刷新本地轻音乐`；对音箱说该命令只刷新对应主题）；`刷新智能推荐歌单` / `刷新智能推荐` / `刷新推荐歌单` 会刷新全部主题
- **收藏**：`加入收藏` / `收藏这首歌` / `喜欢这首歌` / `取消收藏` / `取消喜欢`

语音帮助与首次引导：

- 侧栏主导航的“语音帮助”页面集中列出播放歌曲 / 歌单、播放控制、播放模式、收藏、智能推荐、使用提示，以及当前各 AI 推荐主题的自定义语音唤醒命令；页面顶部显示语音口令是否已启用，关闭时可点击“去开启”跳转到“系统设置 → 智能音箱”中的“启用语音口令”。
- 首次进入主界面会自动弹出语音指令引导弹窗，展示主要语音指令，可点击“查看完整帮助”跳转语音帮助页，或点击“我知道了，开始使用”关闭；关闭后在当前浏览器通过 `localStorage` 记住，不再主动弹出。

工作方式与注意点：

- 服务端约每 0.1 秒通过小米对话记录接口读取最新一句语音（`userprofile.mina.mi.com/device_profile/v2/conversation`）；发现匹配口令后，会在执行指令的同时向各通道发送小爱原生回复停止指令（并行尝试 `mibrain stop_tts`、`mediaplayer player_play_operation stop`（`common` / `app_ios` / 不带 `media`）以及 `mediaplayer media_control stop`，即使播放状态接口未报告正在播放也会发送），并在播报或推送音频前短暂等待原生回复出现并停止。OH2 / OH2P / LX06 匹配到插件指令后会先通过 MIoT `play-control pause` 静音原生播报，执行插件后再用 MIoT `play-text`（siid/aiid 播报动作）播报插件结果；`play-text` 可直接打断仍在播放的小爱原生回复。随后推送服务器音频流，命中语音插件时由音箱播报插件返回的结果或错误信息。首次匹配通常在 0.1 秒左右完成，小爱可能先给出很短的起始原生回复。
- 语音播放需要小爱能访问 `hostname`；未填写 `hostname` 时会尝试使用检测到的第一个局域网地址。
- 可在“系统设置 → 智能音箱 → 启用语音口令”中关闭；关闭后不再拉取对话记录。
- 日志会记录 `语音识别到新指令`、`语音指令匹配`、`语音指令执行完成` / `未匹配`，曲库未命中时的 `开始在线搜索` / `开始下载在线歌曲` / `在线歌曲下载完成` / `在线歌曲下载失败`，以及播放指令和流请求来源 IP，可在设置页下载日志排查。
- 也可以不通过真实语音、直接用 HTTP 接口测试同一套识别与执行逻辑：
  ```bash
  curl -X POST http://127.0.0.1:8090/api/voice/command \
    -H 'Content-Type: application/json' \
    -d '{"query":"播放本地歌曲 卡农"}'
  ```

### 语音插件

MiniHomeMusic 支持用 JavaScript（CommonJS）脚本扩展小爱语音口令；完整的脚本接口、匹配规则、`ctx` 辅助方法、配置项/动态匹配与开发示例见 `docs/voice-plugin-development.md` 和 `examples/voice-plugins/simple-example.js`（随发布包附带）。在“系统设置 → 语音插件”中可查看插件列表、新增 / 编辑或粘贴脚本、上传本地 `.js` / `.cjs` 文件、启用 / 禁用、删除，并输入一句话直接测试匹配与执行结果。列表仅展示名称、版本、状态与简要说明，并直接提供启用、编辑、删除操作；点击“详情 / 配置”进入独立详情页面，详情页面使用“基本信息 / 插件配置 / 语音指令 / 配置帮助”标签页分开显示，避免内容过长。脚本与元数据保存在配置目录的 `voice_plugins/` 下：脚本文件为 `<plugin_id>.js`（权限 `0600`），元数据索引为 `voice_plugins.json`，单个脚本大小上限 256KB。用户插件可在脚本 `module.exports` 顶层声明 `updateCheckUrl`（版本清单 JSON 或直接返回 `.js` / `.cjs` 的最新脚本，检查时比较脚本 `version`）手动检查更新与升级；内置插件直接比较程序内嵌版本，可在“自动升级内置语音插件”（默认开启）开启时于启动或重新开启时自动升级，也可手动升级；升级均保留启用状态和配置值，版本检查地址以新版本脚本为准。

脚本使用 CommonJS 格式（`module.exports = {...}` 或 `exports...`），示例如下：

```js
module.exports = {
  name: "我的语音插件",
  version: "1.0.0",
  author: "allan",
  description: "用 JS 扩展语音指令",
  timeoutMs: 30000, // 可选，默认 30000，最大 300000
  commands: [
    {
      id: "greet",                    // 可选
      description: "打个招呼",         // 可选，显示在管理列表
      match: "打个招呼",               // 字符串精确匹配（规范化后）；也可用正则字面量 /.../flags 或数组
      handler(ctx, match) { return "你好，语音插件已执行"; }
    },
    {
      id: "calc",
      description: "计算两个数字之和",
      match: /^计算 (\d+) 加 (\d+)$/,
      handler(ctx, match) { return String(Number(match[1]) + Number(match[2])); }
    },
    {
      id: "time",
      description: "调用外部程序获取时间",
      match: "查看系统时间",
      handler(ctx) {
        const res = ctx.exec("date", ["+%Y-%m-%d %H:%M:%S"]);
        return res.stdout.trim();
      }
    },
    {
      id: "weather",
      description: "调用网络接口",
      prefix: "查询天气",              // 前缀匹配，前缀后的文本放在 ctx.arg
      handler(ctx) {
        const res = ctx.http.get("https://api.example.com/weather?city=" + encodeURIComponent(ctx.arg.trim()));
        if (!res.ok) throw new Error("HTTP " + res.status);
        const data = JSON.parse(res.body);
        return data.summary || res.body;
      }
    }
  ]
};
```

**指令匹配与返回值**

- `commands` 也可以是普通对象，把精确短语映射到处理函数，例如 `commands: { "打开客厅灯": (ctx) => { ... } }`。
- 支持的匹配方式：
  - `match` 字符串：对规范化后的口令做精确匹配；
  - `match` 正则字面量 `/.../flags`：对规范化后的口令测试，捕获组作为 `handler` 的第二个参数 `match` 传入；
  - `match` 数组：可混合字符串与正则；
  - `prefix` 字符串或数组：前缀匹配，前缀后的剩余文本通过 `ctx.arg` 获取。
- 处理函数可以是同步或异步（返回 Promise）函数。
- 返回值规则：字符串直接作为语音结果；返回带字符串 `message` 字段的对象时使用 `message`；返回 `null` / `undefined` 时使用默认结果“语音插件「名称」已执行”；其他返回值会转为 JSON 字符串。
- 口令规范化规则与内置语音口令一致：去掉开头的“小爱同学” / “小爱音箱”、请 / 帮我等礼貌前缀，以及首尾空白和标点。
- 匹配顺序为：内置语音口令 → AI 推荐主题语音唤醒命令 → 跨插件情景模式 → 跨插件设备组 → 已启用的语音插件（按安装顺序）；首个匹配且返回非空结果的指令生效，某个插件匹配或执行失败、或返回空结果时会继续尝试后续插件，全部失败时返回第一个失败结果。语音轮询日志会记录意图 `voice_plugin`。
- 跨插件设备组与情景模式：在语音插件页面切换到「跨插件配置」分组（首次打开会自动读取设备，也可在设备列表上方点击“刷新列表”重新读取），会调用每个声明了 `list_devices` 的插件加载设备并按“插件 ID + 设备标识”汇总成可勾选的设备列表（不需要手动输入设备名）；选中来自不同插件的设备保存为设备组后，设备组口令（如“打开全屋灯组”“把全屋灯组亮度调到 50%”“查询全屋灯组状态”）会把查询中的组名替换为各成员的语音名称（优先使用插件当前别名，否则使用设备名称或标识），再只交给对应插件执行；成员找不到 / 离线时静默跳过，在线执行失败才计入失败数量。跨插件情景模式按顺序把每一步交给所有插件匹配执行，支持为情景模式配置多个触发别名（`aliases`，说情景名称或任分别名都能触发，包括“退出 + 别名”也能触发退出动作），步骤中还可以引用跨插件设备组，并可为每个步骤设置时间段前置条件（`time_range`，时间统一采用 24 小时制 `HH:MM`，例如 08:00–22:00；结束时间早于开始时间表示跨午夜）；不满足前置条件的步骤会被跳过并在结果中提示跳过数量；每个情景还可选配退出动作（`exit_steps`，默认不执行任何动作），对音箱说“退出 + 情景名”（如“退出观影模式”，也支持“关闭 / 停止 / 结束 / 取消”前缀）时依次执行这些退出动作，退出动作同样支持前置条件；情景列表默认折叠详细步骤（点击名称展开，展开后显示每步的时间段条件与退出动作），每条情景旁提供“触发测试”按钮便于模拟验证；保存后可直接说情景模式名称或“切换到 <情景模式>”触发。共享配置保存在 `voice_plugins/shared.json`，优先于单个插件内的同名设备组 / 情景模式；在“测试语音指令”中选择单个插件测试时不会触发跨插件配置。

**处理上下文 `ctx`**

- `ctx.rawQuery`：识别到的原始文本；`ctx.query`：规范化后的口令文本；`ctx.arg`：前缀匹配后的剩余文本（无则为空字符串）。
- `ctx.device`：`{did, device_id, name, hardware}`；`ctx.plugin`：`{id, name}`。
- `ctx.config`（别名 `ctx.variables`）：插件配置对象。脚本可在顶层声明 `userVariables`，保存插件后会在详情页面“插件配置”标签页按 `group`（`userVariables.group`）分组为独立标签显示对应输入框（如“连接配置”“语音指令关键词”），填写并保存后的值以字符串形式注入 `ctx.config`（未声明的键不会出现在界面中；`type` 支持 `text`、`password`、`textarea`）：
  ```js
  module.exports = {
    name: "配置示例",
    userVariables: [
      { key: "apiUrl", name: "接口地址", hint: "https://example.com", type: "text" },
      { key: "apiToken", name: "访问令牌", type: "password" }
    ],
    commands: [{ match: "查询配置", handler(ctx) { return ctx.config.apiUrl || "未配置"; } }]
  };
  ```
- 配置操作 `configActions`：脚本可在顶层声明供插件详情页面调用的配置辅助函数，例如 `configActions: { list_devices(ctx) { return [{entity_id, name, domain, state, controllable}]; } }`。插件声明 `list_devices` 后，详情页面“插件配置”中的“设备与别名”“设备组（N）”“情景模式（N）”会各自作为独立分组标签显示（后两者显示已配置数量），设备列表支持搜索、刷新设备，并可直接在设备行填写别名后点击“保存别名”；别名按 `{"entity_id": "别名"}` 写入 `aliases` 配置项（同时兼容旧的 `{"别名": "entity_id"}` 格式）。内置的 Home Assistant / NEXHOME / 米家语音控制插件还会额外显示“访问控制”分组：可选择不限制（默认，全部设备允许通过语音指令操作）、白名单（只有选中的设备允许通过语音指令操作）或黑名单（选中的设备不允许通过语音指令操作），白名单与黑名单二选一；配置保存在插件配置项 `deviceAccessMode`（`whitelist` / `blacklist`，留空表示不限制）和 `deviceAccessList`（JSON 数组，值为设备 `entity_id` / 地址 / did，也兼容逗号分隔），被限制的设备不会参与语音控制、调节、状态查询和“家里有哪些设备”清单，但配置页“设备与别名”仍显示全部设备。配置操作与命令使用相同的 `ctx` 辅助方法（`ctx.http`、`ctx.config` 等），执行受插件 `timeoutMs` 限制。
- 动态匹配 `matchQuery(ctx, query)`：可选顶层函数。声明后该插件自行根据 `ctx.config` 和规范化口令进行匹配，返回 `{id, arg?, match?}` 时执行对应指令，返回 `null` 时视为未命中（不再回退到静态 `match`），适合根据用户配置动态生成口令规则。
- 指令示例 `examples`：命令对象可声明 `examples: ["示例口令"]`，会在详情页面“语音指令”标签页以“可以说”示例口令的形式展示；内部指令标识和原正则/前缀匹配规则折叠在“查看指令标识与匹配规则”中，便于普通用户先看能说的口令。
- 使用说明 `help`：脚本顶层可声明 `help: { intro: "简介", sections: [{ title: "小节标题", items: ["说明一", "说明二"] }] }`，会在详情页面“配置帮助”标签页展示面向普通用户的使用步骤、常见问题与安全提示；未声明时显示插件简介和通用提示。脚本开发接口说明只在编辑插件时的“脚本接口说明”中查看。`intro` 与每项说明均为纯文本，最多 12 个小节、每节 20 项。
- `ctx.exec(program, args?, options?)`：不经过 Shell 直接运行外部程序。`args` 为字符串数组（默认 `[]`）；`options` 支持 `{timeoutMs?, cwd?, env?}`（`timeoutMs` 默认 15000，最大 300000；`env` 对象会合并进继承的环境变量）。返回 `{exitCode, stdout, stderr}`；非零退出码会正常返回（通过 `exitCode` 判断），启动失败或超时会抛出异常；`stdout` / `stderr` 各自上限 1MB。
- `ctx.execShell(command, options?)`：使用 `sh -c`（Unix）或 `cmd /C`（Windows）执行命令，返回值和 `options` 约定与 `ctx.exec` 相同。
- `ctx.http.request(options)`：`options` 支持 `{url, method?, headers?, body?, json?, timeoutMs?}`。默认 `GET`；`json` 会序列化为 JSON 并设置 `Content-Type: application/json`；`timeoutMs` 默认 15000，最大 300000；响应体大小有限制。返回 `{status, ok, headers, body}`；网络错误或超时会抛出异常，HTTP 4xx / 5xx 不会抛出（请检查 `res.ok` / `res.status`）。
- `ctx.http.get(url, options?)`：GET 快捷方法；`ctx.http.post(url, body?, options?)`：POST 快捷方法，`body` 为对象时自动序列化为 JSON；其他方法可使用 `ctx.http.request`。
- `ctx.mihome`：复用当前已登录小米账号的米家 MIoT 桥接能力（不需要也不暴露 Cookie / 令牌），提供 `devices()`、`spec(model)`、`get(did, props)`、`set(did, props)`、`action(did, siid, aiid, args?)` 同步方法，用于查询米家设备列表 / MIoT 规格并读写属性、执行动作；内置「米家语音控制」插件即基于该接口实现，详见 `docs/voice-plugin-development.md` 的 `ctx.mihome` 章节。
- `ctx.log(...args)`：写入应用诊断日志的插件命名空间；`console.log` / `info` / `warn` / `error` 也会映射到应用日志。
- 不支持 Node.js 的 `require` / 模块加载，脚本需自包含：进程与网络访问请使用上述 `ctx` 辅助方法。支持标准 JavaScript 内建对象、Promise 与异步处理函数。每个插件执行受顶层 `timeoutMs` 限制（默认 30 秒，最大 5 分钟），各辅助调用另有自己的超时限制。

**Home Assistant 示例插件**

程序内置了 Home Assistant 语音控制插件（源码位于 `internal/voiceplugins/embedded/home-assistant.js`，通过 `go:embed` 编入可执行文件）。首次启动时会自动安装到 `conf/voice_plugins/`，默认处于**未启用**状态，不会参与语音匹配；在“系统设置 → 语音插件”中配置并启用即可使用。手动删除该插件后不会在下次启动时再次自动添加。

1. 在 Home Assistant 的“个人资料 → 安全 → 长期访问令牌”中创建令牌。
2. 在“系统设置 → 语音插件”的列表中找到「Home Assistant 语音控制」，点击“详情 / 配置”进入详情页面的“插件配置”标签页。该页面按分组标签展示配置，不再一页全部展开：“连接配置”“语音指令关键词”等通用配置项按 `userVariables.group` 分组，“设备与别名”“设备组（N）”“情景模式（N）”各自作为独立分组标签（设备组和情景模式标签显示已配置数量）。在“连接配置”分组填写“Home Assistant 地址”“长期访问令牌”，在“语音指令关键词”分组按需修改打开 / 关闭 / 调节 / 查询关键词与刷新、设备列表口令（用逗号分隔），点击“保存插件配置”（配置值保存在服务端 `voice_plugins.json`），然后在列表页启用该插件。
3. 保存配置后切换到“设备与别名”分组，详情页面会自动加载 Home Assistant 设备 / 实体，支持搜索和点击“刷新设备列表”；可以直接在设备右侧输入别名并点击“保存别名”，之后即可用该别名进行语音控制（别名保存在 `aliases` 配置项，格式 `{"entity_id": "别名"}`，也兼容旧格式）。切换到“设备组（N）”分组，在设备列表中勾选多个设备、填写设备组名称（例如“客厅灯组”）并点击“保存设备组”，即可创建设备组（保存在 `groups` 配置项，格式 `{"客厅灯组": ["light.a", "light.b"]}`），供语音按组统一控制。在“情景模式（N）”分组中填写情景模式名称（例如“观影模式”）并按顺序添加多条语音指令步骤（例如“关闭客厅的所有窗帘”“关闭客厅所有灯光”“关闭餐厅所有灯光”），点击“保存情景模式”，保存成功后会显示已保存状态提示；已有情景模式中的每一步语音指令都可以直接编辑，已有步骤和新建草稿步骤都可以通过“上移 / 下移”调整执行顺序，步骤删除后保存生效，保存时存在空步骤会提示校验错误。保存后可通过“测试语音指令”或直接对小爱说“观影模式”“切换到观影模式”等触发。
4. 在详情页面的“配置帮助”标签页查看首次配置步骤、常用说法与常见问题；在“语音指令”标签页查看每条指令可说的示例口令及折叠的指令标识与匹配规则；在“测试语音指令”里输入口令测试，无需小爱音箱。

支持的口令示例：

- 开关设备：`打开客厅灯`、`关闭客厅灯`、`开客厅灯`、`关客厅灯`、`打开咖啡机`、`打开门锁`、`关闭客厅窗帘`（按实体类型自动调用灯光 / 开关 / 空调 / 窗帘 / 门锁 / 场景 / 脚本等服务）
- 设备组：`打开客厅灯组`、`关闭客厅灯组`、`把客厅灯组亮度调到 50%`、`查询客厅灯组状态`（设备组成员一起执行，可与设备别名同时使用）
- 按房间 / 全屋批量控制：`关闭餐厅所有的灯`、`打开餐厅所有的灯`、`关闭所有灯`、`打开所有灯`、`关闭所有设备`、`把餐厅的灯都关掉`（房间匹配名称 / `entity_id` / 别名，类别支持灯 / 照明、空调、窗帘、插座 / 开关、风扇、门锁、设备 / 电器等；“家里 / 全屋”表示全部设备；明确说“所有 / 全部 / 都”时总是聚合，`餐厅灯` 这类说法在没有精确匹配的单个设备时也会聚合；批量控制“灯”时会操作 `light` 实体以及名称 / 别名带“灯”的 `switch` 实体，并排除设置 / 模式类配置开关）
- 一句话操作多个设备：`关闭餐厅的大灯、灯带和射灯`、`关闭客厅灯和餐厅大灯`、`把餐厅的大灯、灯带和射灯亮度调到 50%`、`查询客厅灯和餐厅灯状态`（支持顿号 / 逗号 / 分号及“和 / 及 / 与 / 跟 / 以及 / 还有”分隔；第一项带“的”时，后续未写房间的项目自动沿用该前缀，例如“餐厅的大灯、灯带和射灯”）
- 调节灯光亮度：`把客厅灯亮度调到 60%`、`客厅灯亮度百分之四十五`
- 调节空调温度：`把主卧空调调到 26 度`、`主卧空调温度设为 25.5`
- 查询状态：`查询客厅灯状态`、`客厅灯怎么样了`、`客厅温度多少`
- 情景模式：`观影模式`、`切换到观影模式`、`进入观影模式`、`执行观影模式`（支持“切换到 / 切换成 / 切换至 / 切换的 / 切换 / 切到 / 进入 / 启动 / 执行 / 打开 / 开启 / 运行 + 情景模式名”以及直接说情景模式名，按配置顺序执行全部指令步骤）
- 设备列表与缓存：`家里有哪些设备`、`刷新智能家居设备`

插件使用 `matchQuery` 按配置中的语音关键词动态匹配口令，关键词配置会替换默认关键词（留空时恢复默认值）；例如把“打开设备关键词”改为 `点亮,启动一下` 后，可以说“点亮客厅灯”。插件通过 Home Assistant REST API（`/api/states` 与 `/api/services/<domain>/<service>`）工作，会按配置的设备别名、`friendly_name` 和 `entity_id` 匹配设备，也支持 `groups` 中配置的设备组以及按房间 / 全屋的聚合口令；匹配到多个同名设备时会提示说得更具体。控制设备时逐个设备调用服务：找不到设备或设备不可用（unavailable / unknown）时静默忽略，不报错也不计入失败；在线设备调用失败或类型不符时不会中断，继续尝试其余设备，语音只播报成功的设备名称和失败数量（如“存在2个设备没有关闭” / “存在2个设备没有调节成功”），所有成功、失败原因和汇总都写入系统日志；与 Home Assistant 的每次 HTTP 请求也会记录方法、路径、请求体摘要、状态码、耗时、响应长度和非状态列表请求的响应摘要，连接失败或超时记录错误信息。设备列表默认缓存 30 秒，找不到设备、语音查询设备列表或配置界面加载设备时会强制刷新。情景模式保存在 `scenes` 配置项，格式 `{"观影模式": ["关闭客厅的所有窗帘", "关闭客厅所有灯光", "关闭餐厅所有灯光"]}`；每个步骤按顺序执行，支持已有的设备开关、批量 / 房间 / 设备组、亮度、温度、查询等指令，单个步骤或设备失败不会中断后续步骤，语音返回会包含情景模式名称和各步骤的控制结果，存在失败步骤时还会附带失败步骤数量，每个步骤的执行结果和设备通信同样写入系统日志。配置界面中“情景模式（N）”标签会显示已配置数量，保存成功后显示已保存状态提示；每一步语音指令可直接编辑，已有情景模式的步骤和新建草稿步骤都支持“上移 / 下移”调整执行顺序，步骤删除后点击保存生效，保存时存在空步骤会提示校验错误。长期访问令牌保存在服务端配置中，插件不会把令牌写入日志，请勿分享包含真实令牌的脚本。

**NEXHOME 示例插件**

程序还内置 NEXHOME 语音控制插件（插件 ID `builtin-nexhome`，显示名称「NEXHOME 语音控制」，源码位于 `internal/voiceplugins/embedded/nexhome.js`，同样通过 `go:embed` 编入可执行文件）。首次启动时会自动安装到 `conf/voice_plugins/`，默认处于**未启用**状态，不会参与语音匹配。

1. 在“系统设置 → 语音插件”的列表中找到「NEXHOME 语音控制」，点击“详情 / 配置”进入详情页面的“插件配置”标签页。
2. 在“连接配置”分组填写 `baseUrl`（NEXHOME 网关地址，例如 `192.168.10.1:8085`，端口默认 `8085`，`http://` 可省略）和 `sn`（网关 IOTID / SN），在“语音指令关键词”分组按需修改语音口令关键词（用逗号分隔），点击“保存插件配置”（配置值保存在服务端 `voice_plugins.json`），然后在列表页启用该插件。
3. 保存配置后切换到“设备与别名”分组，点击“刷新设备列表”（对应 `list_devices` 配置操作）加载 NEXHOME 设备；在设备右侧输入别名并点击“保存别名”（保存在 `aliases` 配置项）。切换到“设备组（N）”分组，勾选多个设备、填写设备组名称并点击“保存设备组”（保存在 `groups` 配置项）。在“情景模式（N）”分组填写情景模式名称、按顺序添加多条语音指令步骤并点击“保存情景模式”（保存在 `scenes` 配置项）。
4. 在“测试语音指令”里输入口令测试，无需小爱音箱；启用后可直接对小爱音箱说出对应语音口令。

插件通过局域网 HTTP 直接连接 NEXHOME 网关控制设备，覆盖 NEXHOME 集成支持的设备类型：灯光（开关、亮度、色温）、开关、空调 / 地暖、窗帘、新风 / 风扇、传感器等；支持设备别名、设备组和情景模式，并通过 `matchQuery` 按配置中的语音关键词动态匹配口令（关键词配置会替换默认关键词，留空时使用默认值）。找不到设备时静默忽略、不报错；设备存在但执行失败时不会中断其余设备，语音只播报成功设备和失败数量并写入系统日志。

**米家示例插件**

程序还内置米家语音控制插件（插件 ID `builtin-mijia`，显示名称「米家语音控制」，源码位于 `internal/voiceplugins/embedded/mijia.js`，通过 `go:embed` 编入可执行文件）。首次启动时会自动安装到 `conf/voice_plugins/`，默认处于**未启用**状态，不会参与语音匹配。插件复用 MiniHomeMusic 已登录的小米账号（需先在“系统设置 → 智能音箱”完成米家扫码或 Cookie 登录），通过米家云 MIoT 接口直接控制设备，不需要额外填写账号密码或配置 Home Assistant。

1. 在“系统设置 → 语音插件”列表中找到「米家语音控制」，点击“详情 / 配置”进入详情页面的“插件配置”标签页。
2. 在“语音指令关键词”分组按需修改打开 / 关闭 / 调节 / 查询关键词以及刷新设备、设备清单口令（用逗号分隔），点击“保存插件配置”，然后在列表页启用该插件。
3. 切换到“设备与别名”分组，点击“刷新设备列表”（对应 `list_devices` 配置操作）加载米家设备；插件会按设备型号读取 MIoT Spec v2 自动识别设备能力，首次加载可能需要几秒钟。可以在设备右侧输入别名并点击“保存别名”（保存在 `aliases` 配置项）。
4. 在“设备组（N）”分组中勾选多个设备、填写设备组名称并点击“保存设备组”（保存在 `groups` 配置项）；在“情景模式（N）”分组填写情景模式名称、按顺序添加多条语音指令步骤并点击“保存情景模式”（保存在 `scenes` 配置项）。
5. 在“测试语音指令”里输入 `打开客厅灯`、`把主卧空调调到 26 度`、`查询客厅灯状态` 等口令测试，无需小爱音箱；启用后可直接对小爱音箱说出对应口令。

插件通过 `ctx.mihome` 米家桥接接口工作，服务端负责复用小米账号会话、完成 `/home/device_list`、`/miotspec/prop/get`、`/miotspec/prop/set`、`/miotspec/action` 请求的登录与签名，并向插件提供 `ctx.mihome.devices()`、`spec(model)`、`get`、`set`、`action`，插件脚本不会接触 Cookie 或令牌。插件根据设备 MIoT Spec 动态推断能力，覆盖灯光（开关、亮度、色温）、开关 / 插座、空调 / 温控、取暖器、热水器、窗帘、风扇 / 吊扇、空气净化器、新风、加湿器、除湿机、浴霸、扫地机器人以及温湿度 / PM2.5 / 二氧化碳 / 电量等传感器查询；支持设备别名、设备组、情景模式、一句话多设备、按房间 / 全屋批量控制，并会把米家云单属性错误码转换为中文提示、把成功 / 失败结果和汇总写入系统日志。找不到设备或设备离线时静默忽略、不报错；只有设备存在且在线但执行失败时才会提示失败。设备列表和型号规格有短期缓存，刷新口令或配置页刷新会重新读取。

**接口与安全提示**

- 语音插件管理接口（`/api/voice/plugins*`，详见下文 HTTP API 概览）与其他管理接口一样需要已登录会话与 `X-CSRF-Token`，但不受局域网限制。
- 保存脚本前会先校验并编译，脚本无效时返回 400 与编译错误；运行期错误和超时会记录日志并作为错误返回。
- 脚本在服务进程内以服务运行用户的系统权限执行，能够运行外部程序并访问网络。请只安装可信来源的脚本，并把语音插件管理视同管理员 / Shell 权限；公网暴露时请使用 HTTPS 反向代理和强账号密码。服务端诊断日志会记录插件 ID、名称以及插件通过 `ctx.log` / `console` 输出的消息，请勿在脚本中输出密钥等敏感信息。忘记某个语音插件时，可在界面中禁用 / 删除，或停止服务后删除 `conf/voice_plugins/` 下对应脚本文件与索引记录。

### 诊断日志

- 运行日志同时写入标准输出（systemd 下可用 `journalctl -u minihomemusic` 查看）和内存环形缓冲（最近约 512 KiB）。
- 在“系统设置 → 关于 MiniHomeMusic”可点击“下载诊断日志”或“查看最近日志”；绑定引导页出错时也可直接下载。
- 日志会严格脱敏：不记录密码、Cookie、token、`ssecret`、签名参数、二维码 ticket/URL、通知验证链接；所有日志统一经过 `internal/redact` 处理，URL 仅保留协议 / 主机 / 路径（移除用户信息、查询参数与片段），`Authorization` / `Cookie` 请求头、`Bearer` 令牌、常见密钥字段以及已配置的密码 / Cookie / API Key / 代理凭据 / 插件变量值均替换为 `***`；只记录阶段、状态码、错误码、`securityStatus`、字段是否存在、cookie 名称与响应长度等定位信息。
- 也提供 `GET /api/logs`（纯文本）和 `GET /api/logs?download=1`（附件 `minihomemusic.log`）。
- 结构化操作记录保存在配置目录 `logs/audit.jsonl`（权限 `0600`，目录 `0700`），写入与导出前同样执行脱敏，可在侧栏「系统日志」页面按类型、状态、日期、关键字筛选，点击「刷新日志」重新加载并导出 CSV / JSON，对应接口为 `GET /api/logs/audit` 与 `GET /api/logs/audit/export?format=csv|json`（均需登录）。

### 在线更新与升级服务器

- 在“系统设置 → 关于”可查看当前版本、检查更新（`GET /api/system/update/check`，响应包含当前平台标签 `platform` 与当前平台选中的升级包 `asset`（`name` / `url` / `size` / `sha256`），页面会显示升级包下载地址、文件名、大小与 SHA-256，可复制或打开链接手动下载）、下载并应用更新（`POST /api/system/update/apply`）、手动上传升级包（`POST /api/system/update/upload`）以及查看升级状态（`GET /api/system/update/status`）。
- 手动上传升级：在升级页面选择手动下载的升级包并点击「上传并升级」，以 `multipart/form-data` 提交 `file`（可选 `asset_name` / `version` / `sha256` / `size`）到 `POST /api/system/update/upload`；后端计算校验值（若升级源提供 SHA-256 / 大小则进行校验），解压并验证可执行文件后，按与在线升级相同的方式备份当前程序与配置、替换并自动重启，失败时同样自动回退。手动上传同样要求运行服务的用户对可执行文件目录有写权限，重启会清空内存中的网页登录会话。
- 更新源地址由 `upgrade_url` 配置（默认 `https://github.com/xxNull-lsk/minihomemusic/releases`），可在设置中修改，也可写入 `setting.json`。当地址为 `https://github.com/<owner>/<repo>/releases`（以及 `/releases/latest`、`/releases/tag/<tag>`）时，后端调用 GitHub API 获取最新或指定标签的 Release；其他地址按 JSON 版本索引解析。
- 支持 JSON 索引文件方式升级：索引记录多个版本 `versions`，每个版本包含 `version`、`notes`（该版本的更新内容）、`published_at`、`assets` 等字段；`assets` 中可以写 `name`、`size`、`sha256` 和可选的相对 `url`（例如 `v1.0.36/minihomemusic-v1.0.36-linux-amd64.tar.gz`，相对索引文件所在地址解析；不写 `url` 时 `name` 按索引同级文件名解析）。打包脚本会生成/维护这种索引并输出到仓库根目录 `updates.json` 与 `dist/updates.json`。
- 升级流程：按当前系统与 CPU 架构选择匹配的发布资源，下载后校验 SHA-256（优先使用发布资源自带的 digest / `SHA256SUMS` 清单）。替换前先把当前程序备份为 `minihomemusic.bak`，校验当前 `setting.json` 为有效 JSON 并备份为 `setting.json.bak`，再写入升级回退标记、替换可执行文件并自动重启。下载请求遵循 `proxy` 设置；服务重启会清空内存中的网页登录会话，用户可能需要重新登录。
- 启动与回退：新版本启动成功后会删除升级回退标记并保留备份；如果新版本在加载配置、初始化服务或监听端口/启动阶段失败，会自动恢复 `minihomemusic.bak` 和 `setting.json.bak` 后重启旧版本。替换文件前的重启失败也会在当前进程内恢复旧版本并重试启动。
- 配置兼容：升级前若 `setting.json` 不是有效 JSON 会取消升级；配置读写会保留当前版本不认识的顶层字段，并在读取旧版本配置时自动补齐/迁移新字段（迁移前保留 `setting.json.bak`），确保旧版本升级到新版本以及回退时配置可用。
- 权限要求：运行服务的用户必须对可执行文件所在目录有写权限，否则升级会失败并返回错误。

自建 JSON 索引（如 `https://example.com/minihomemusic/updates.json`）推荐格式如下，升级文件与索引位于同一目录：

```json
{
  "name": "MiniHomeMusic",
  "latest_version": "1.0.33",
  "updated_at": "2026-12-23T00:00:00Z",
  "versions": [
    {
      "version": "1.0.33",
      "tag_name": "v1.0.33",
      "published_at": "2026-12-23T00:00:00Z",
      "notes": "### 本次更新\n- 支持 JSON 索引升级\n- 自动生成升级索引",
      "assets": [
        {
          "name": "minihomemusic-v1.0.33-linux-amd64.tar.gz",
          "size": 6263729,
          "sha256": "optional sha256 hex"
        },
        {
          "name": "minihomemusic-v1.0.33-linux-amd64",
          "size": 16580792,
          "sha256": "optional sha256 hex"
        }
      ]
    },
    {
      "version": "1.0.32",
      "tag_name": "v1.0.32",
      "published_at": "2026-12-22T00:00:00Z",
      "notes": "上一版本的更新内容",
      "assets": [
        {
          "name": "minihomemusic-v1.0.32-linux-amd64.tar.gz"
        }
      ]
    }
  ]
}
```

- 后端会从 `versions`（也兼容 `releases` 字段或顶层版本数组）中选择版本号最高的条目作为最新版本；每个版本的 `notes` 保留该版本的升级内容。
- 升级文件与 JSON 同级时，资源可以只写 `name`（也支持 `file` / `path`）；如果写 `url`，相对路径同样以 JSON 文件所在目录为基准解析，也可以使用绝对 URL。
- 资源 `name` 必须包含对应的平台标识（`linux-amd64`、`linux-arm64`、`linux-arm`、`darwin-amd64`、`darwin-arm64`、`windows-amd64`、`windows-arm64`），且为 `.tar.gz` / `.zip` 发布压缩包或原始可执行文件（Windows 为 `.exe`）。
- 仍然兼容旧版单版本清单格式（顶层 `version` / `notes` / `assets`），也接受 GitHub API 风格的 JSON（`tag_name`、`body`、`html_url`、`assets[].browser_download_url`、`digest` 等字段）。

### 文件夹歌单管理

- 首页歌单列表（侧栏歌单区和移动端歌单标签）按“系统歌单 / AI 推荐主题 / 本地文件夹歌单”分组显示，AI 推荐主题歌单不再与本地文件夹歌单混在一起；侧栏“AI 推荐主题”分组标题旁提供管理按钮（移动端为“管理主题”），本地文件夹歌单分组标题旁提供“管理歌单”按钮（图标或移动端“管理歌单”文字），分别直达“系统设置 → AI 推荐”分类与“系统设置 → 本地曲库 → 本地文件夹歌单”。
- 在“系统设置 → 本地曲库 → 本地文件夹歌单”中列出音乐目录下的一级子文件夹歌单，显示每个歌单的歌曲数量、总时长、总大小和创建时间；点击“新增文件夹歌单”或每项的“改名”“删除”可在对话框中操作。
- 曲库页“刷新曲库”旁保留管理按钮：查看本地文件夹歌单时显示“管理歌单”，点击后直接跳转到“系统设置 → 本地曲库 → 本地文件夹歌单”；查看 AI 推荐主题歌单时显示“管理主题”，跳转到“系统设置 → AI 推荐”。
- 属于 AI 推荐主题下载目录的文件夹歌单会在侧栏歌单列表和移动端歌单标签中显示“AI”角标；其中已启用定时刷新的主题歌单还会显示“定时”角标。这类歌单不会出现在“系统设置 → 本地曲库 → 本地文件夹歌单”列表中，并会提示已移至“AI 推荐”分类，统一在“AI 自动选歌与智能推荐 → AI推荐主题”中管理（修改主题 / 下载目录、刷新、删除）。
- 在“AI 自动选歌与智能推荐 → AI推荐主题”中删除主题时，会弹出确认对话框，确认后会自动保存设置，并可选择是否“同时删除歌单”：默认不删除歌单，原歌单降级为普通文件夹歌单并回到“本地文件夹歌单”列表，可继续改名、删除或管理歌曲；勾选“同时删除歌单”后，确认时会一并删除对应歌单目录和其中的歌曲文件（不可恢复；主题使用多级目录或与其他主题共用歌单目录时不允许单独删除歌单）。修改或新增主题名称导致下载目录变为新的单级目录时，自动保存会同步重命名已有的 AI 主题歌单文件夹（旧目录不被其他主题共用且目标目录不存在时），歌曲索引、收藏等同步更新。
- 在音乐库中打开 AI 推荐主题歌单时，左上角分类文字显示“AI推荐主题”（不再是“文件夹歌单”），已启用定时刷新时显示“定时刷新”标识，操作区提供“刷新歌单”“新增主题”“删除主题”“管理主题”按钮（不再显示本地文件夹歌单的“新建歌单 / 删除歌单 / 管理歌单”），点击“刷新歌单”会通过 AI 立即刷新对应主题并下载新歌到此歌单，点击“新增主题”“删除主题”会跳转到“系统设置 → AI 推荐”分类并直接打开对应对话框（对应对话框确认后会自动保存设置；“删除主题”仍默认保留歌单、可勾选同时删除歌单）；空歌单时提示通过“刷新歌单”让 AI 立即推荐下载，或在 AI 推荐主题中启用定时刷新。
- 在音乐库查看歌单时，左上角视觉图标会按歌单类型区分显示：AI 推荐主题歌单显示星光 / AI 徽标图标，本地文件夹歌单显示文件夹图标，“全部歌曲 / 我的收藏 / 最近添加”等普通系统歌单仍显示唱片封面；分类文字前也会同步显示对应的星光或文件夹小图标。
- 在曲库页面顶部点击“新建歌单”，输入名称即可在音乐目录下创建新的顶层文件夹歌单；空文件夹也会显示在侧栏并可在移动/复制歌曲时选择。
- 选中文件夹歌单后，点击“删除歌单”可删除该文件夹；若文件夹中有歌曲，确认弹窗会提示歌曲文件也会一并删除，此操作不可恢复（系统设置中的删除同样会连同其中歌曲文件一起删除）。
- 改名文件夹歌单会同步更新其中歌曲的曲库路径、歌词、收藏和最近添加；不能越出音乐目录，也不能重命名为已存在或被忽略的名称。
- 在文件夹歌单的歌曲行中提供“移动”“复制”“删除”操作：
  - **移动**：选择目标文件夹歌单，将音频文件移入目标目录，并更新曲库、收藏和最近添加。
  - **复制**：保留原歌曲，在目标文件夹生成副本；若目标目录已有同名文件会自动追加 ` (2)` 等序号避免覆盖（同时处理同名 `.lrc` 歌词文件）。
  - **删除**：删除该歌曲对应的本地音频文件并移出曲库。
- 上述操作均限制在配置的音乐目录内，不能通过文件夹名称或路径越出音乐目录；所有改动会通过 SSE 实时刷新侧栏歌单和当前列表。
- **上传歌曲**：可通过 `POST /api/library/tracks/upload` 将本机音频文件上传到指定文件夹歌单或音乐根目录（未分类）。支持 mp3、flac、m4a、mp4、m4b、aac、wav、ogg、oga、opus，单首最大 512 MB；服务端会清理文件名中的路径分隔符与非法字符、阻止越出音乐目录，同名文件自动追加 ` (2)` 等序号，上传完成后立即写入曲库并通过 SSE 通知客户端刷新。

### 在线搜歌

- 搜索与播放使用内置的网易云公开接口（搜索 `/api/search/get`，播放 `song/media/outer/url`），不依赖 Python/Node 插件或外部媒体服务器。
- 每条搜索结果都有“下载”按钮：点击后弹窗中可选择已有保存目录，或选择“新建目录…”输入新目录名称（相对于音乐目录，默认选中 `在线搜歌`，支持 `在线搜歌/华语` 这类子目录），确认后由服务端下载歌曲到 `<music_path>/<目录>/`，目录不存在时会自动创建，文件按 `歌名-歌手.扩展名` 命名并自动加入曲库；目录不能越出音乐目录。内置网易云歌曲与已启用的 MusicFree 插件歌曲都支持下载。
- 受版权限制的歌曲可能没有可用音频，页面会提示“该歌曲暂无可用在线音源，可能受版权限制”；可以换一个版本或歌手关键词再搜。
- 在线搜索与代理读取 `proxy` 配置；修改代理会立即生效，无需重启。
- 因版权与接口可能变化，音源实现集中在 `internal/online/service.go`，后续可替换或扩展其它音源。

## HTTP API 概览

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| `GET` | `/api/health` | 健康检查（无需登录） |
| `GET` | `/api/auth/status` | 查询访问账号是否已初始化、当前登录状态、用户名、访问模式、会话过期时间与 CSRF Token（无需登录） |
| `POST` | `/api/auth/setup` | 首次创建管理员账号（仅局域网；用户名 2-32 个字符、密码至少 8 位并确认） |
| `POST` | `/api/auth/login` | 登录并下发会话 Cookie 与 CSRF Token |
| `POST` | `/api/auth/logout`、`/api/auth/logout-all` | 退出当前登录 / 退出全部设备 |
| `GET` | `/api/auth/sessions` | 查看活跃会话列表（IP、User-Agent、登录 / 最近活跃 / 过期时间等） |
| `POST` | `/api/auth/sessions/revoke` | 撤销指定会话 |
| `PUT` | `/api/auth/account` | 修改用户名 / 密码（需验证当前密码，轮换当前会话 Cookie 与 CSRF Token 并退出其他会话） |
| `POST` | `/api/onboarding/dismiss` | 记录首次绑定引导已跳过 / 完成（`setting.json` 的 `binding_prompt_seen=true`），后续登录不再自动提醒绑定 |
| `GET` | `/api/bootstrap` | 一次性返回配置、设备、曲库摘要、收藏、播放器状态与首次绑定提醒状态（`binding_prompt_seen`；远程访问时隐藏设备信息） |
| `GET` | `/api/logs` | 最近的脱敏诊断日志（`?download=1` 下载附件） |
| `GET` | `/api/logs/audit` | 查询结构化操作日志，支持 `type`（`auth` / `playback` / `voice` / `settings` / `plugin` / `system`）、`status`（`success` / `failure` / `info` / `unmatched`）、`from` / `to`（`YYYY-MM-DD`，含当天）、`q` 关键字、`limit`（默认 50，最大 500）与 `offset` 分页，返回 `{entries,total,limit,offset}` |
| `GET` | `/api/logs/audit/export` | 按相同筛选条件导出日志，`format=csv`（默认，带 UTF-8 BOM）或 `json`，返回附件下载 |
| `GET` | `/api/events` | SSE：`player` / `library` / `devices` 事件（远程访问时不推送设备事件） |
| `GET` / `PUT` | `/api/settings` | 读取 / 保存配置（小米密码与 Cookie 不回显，访问账号信息通过 `/api/auth/status` 获取；`PUT` 可传可选布尔字段 `migrate_music_files`（配合 `music_path`，表示是否迁移旧音乐目录文件）；另含 `upgrade_url` 更新源地址） |
| `GET` | `/api/system/dirs?path=<绝对路径>` | 列出指定目录的子文件夹、当前路径及是否可写；省略 `path` 默认为文件系统根目录；屏蔽系统目录，拒绝相对路径、无效路径和非文件夹 |
| `GET` | `/api/system/update/check` | 检查最新版本（使用 `upgrade_url`，下载与检查遵循 `proxy` 设置）；响应包含 `platform`（当前平台标签）与 `asset`（当前平台选中的升级包 `name` / `url` / `size` / `sha256`） |
| `POST` | `/api/system/update/apply` | 下载匹配当前平台的发布资源，校验 SHA-256 后替换可执行文件并重启服务；需要可执行文件目录写权限，重启后会话失效、可能需重新登录 |
| `POST` | `/api/system/update/upload` | 手动上传升级包（`multipart/form-data`，字段 `file`，可选 `asset_name` / `version` / `sha256` / `size`）；后端计算校验值（升级源提供 SHA-256 / size 时核对），解压并验证可执行文件后备份、替换并重启，失败自动回退；需要可执行文件目录写权限，重启后会话失效、可能需重新登录 |
| `GET` | `/api/system/update/status` | 查询在线升级状态 |
| `GET` | `/api/devices`、`/api/devices/status` | 设备列表 / 音箱播放状态 |
| `POST` | `/api/devices/refresh`、`/api/devices/tts` | 登录并刷新设备 / 发送语音测试 |
| `POST` / `GET` | `/api/xiaomi/qr/start`、`/api/xiaomi/qr/status` | 创建米家扫码登录二维码 / 轮询扫码状态 |
| `POST` | `/api/voice/command` | 模拟语音口令（与对话轮询共用匹配 / 执行逻辑，便于测试） |
| `GET` | `/api/voice/plugins` | 列出语音插件（返回 `{plugins: VoicePluginInfo[]}`） |
| `POST` | `/api/voice/plugins/save` | 新增或更新语音插件，请求体 `{id?, file_name?, script, enabled?}`，返回 `{plugin}`；版本检查地址写在脚本的 `updateCheckUrl` 字段中；脚本无效时返回 400 与编译错误 |
| `POST` | `/api/voice/plugins/upload` | 上传本地 `.js` / `.cjs` 文件（multipart 字段 `file`），返回 `{plugin}` |
| `POST` | `/api/voice/plugins/toggle` | 启用 / 禁用语音插件，请求体 `{id, enabled}`，返回 `{plugin}` |
| `POST` | `/api/voice/plugins/variables` | 保存语音插件配置项，请求体 `{id, variables}`，返回 `{plugin}` |
| `POST` | `/api/voice/plugins/action` | 调用插件 `configActions` 配置操作（如 `list_devices`），请求体 `{id, action, params?}`，返回 `{result}` |
| `POST` | `/api/voice/plugins/remove` | 删除语音插件，请求体 `{id}`，返回 `{ok: true}` |
| `POST` | `/api/voice/plugins/test` | 测试语音口令匹配与执行，请求体 `{query, id?}`，返回 `{matched, plugin_id?, plugin_name?, command_id?, result?, error?, hint?}`；传入 `id` 时即使插件已禁用也会测试该插件，不传时测试已启用插件；执行错误通过 `error` 返回且 HTTP 状态为 200 |
| `POST` | `/api/voice/plugins/check-update` | 检查语音插件更新，请求体 `{id}`，返回 `{plugin_id, current_version?, latest_version?, update_available, builtin?, update_check_url?, notes?}`；内置插件比较程序内嵌版本，用户插件请求脚本中声明的 `updateCheckUrl`（未声明返回 400，检查/下载/校验失败返回 502） |
| `POST` | `/api/voice/plugins/upgrade` | 升级语音插件，请求体 `{id}`，返回 `{plugin}`；内置插件使用程序内嵌脚本，用户插件重新读取版本清单并下载校验新脚本后替换；保留启用状态、配置值与安装时间，版本检查地址以新脚本中的 `updateCheckUrl` 为准（脚本未声明 URL 或已是最新版本返回 400，不存在返回 404，检查/下载/编译失败返回 502） |
| `POST` | `/api/voice/plugins/restore-builtin` | 恢复被删除的内置语音插件，请求体 `{id?}`；不传 `id` 恢复全部缺失的内置插件并返回 `{plugins}`，传 `id` 返回 `{plugin}` |
| `GET` | `/api/voice/plugins/shared` | 读取跨插件设备组与情景模式配置，返回 `{groups, scenes}` |
| `POST` | `/api/voice/plugins/shared/save` | 保存跨插件设备组与情景模式，请求体 `{groups: [{name, devices: [{plugin_id, plugin_name?, entity_id, name?, target?, domain?}]}], scenes: [{name, aliases?: [string], steps: [{command, condition?: {type: "time_range", start: "HH:MM", end: "HH:MM"}}], exit_steps?: [{command, condition?}]}]}`（`steps` / `exit_steps` 也兼容旧的纯字符串数组形式，`exit_steps` 省略或为空表示退出时不执行动作，时间段均为 24 小时制 `HH:MM`，`aliases` 为可选触发别名且不能与其他情景名称或别名重复），返回规范化后的 `{groups, scenes}` |
| `POST` | `/api/ai/test` | 检测当前 / 已保存的 AI 大模型配置 |
| `POST` | `/api/recommend/refresh` | 立即通过 AI 刷新智能推荐主题（可选 `theme_id`，省略则刷新全部主题） |
| `GET` | `/api/plugins`、`/api/plugins/store` | 已安装插件列表 / 插件订阅列表 |
| `POST` | `/api/plugins/install`、`/api/plugins/upload`、`update`、`toggle`、`remove`、`reorder`、`variables` | 插件 URL 安装 / 本地文件上传 / 更新 / 启停 / 移除 / 调整优先顺序 / 保存变量 |
| `GET` | `/api/library/playlists`、`/api/library/tracks` | 歌单与歌曲列表（支持 `q` 筛选） |
| `POST` | `/api/library/refresh` | 异步重新扫描曲库 |
| `GET` | `/api/library/folders` | 列出本地一级文件夹歌单及歌曲数量、总时长、总大小、创建时间等基本信息 |
| `POST` | `/api/library/folders`、`/api/library/folders/delete` | 新建 / 删除文件夹歌单（删除会连同其中歌曲文件一并删除） |
| `POST` | `/api/library/folders/rename` | 重命名文件夹歌单（`id` + `name`） |
| `POST` | `/api/library/tracks/move`、`copy`、`delete` | 文件夹歌单内移动 / 复制 / 删除歌曲 |
| `POST` | `/api/library/tracks/upload` | 上传本地音频文件到文件夹歌单或音乐根目录（`multipart/form-data`，字段 `file`，可选 `target_playlist_id`，留空或传 `uncategorized` 保存到音乐根目录；支持 mp3 / flac / m4a / mp4 / m4b / aac / wav / ogg / oga / opus，单首最大 512 MB，同名自动追加序号） |
| `GET` | `/api/library/cover`、`/api/library/lyrics` | 封面与歌词（本地歌曲） |
| `GET` / `POST` | `/api/favorites` | 收藏列表 / 添加或取消收藏 |
| `GET` | `/api/search?q=...` | 在线搜索（支持 `source=all`、`netease`、`plugin:<id>`；`page` 默认 1，`limit` 默认 24、最大 50，返回 `page`、`limit`、`total`、`has_more`、`results`） |
| `GET` | `/api/download/dirs` | 列出音乐目录下可选的下载子目录（默认 `在线搜歌`） |
| `POST` | `/api/download` | 下载在线/插件歌曲到音乐目录下的指定子目录（默认 `在线搜歌`） |
| `GET` | `/api/stream/local?id=...`、`/api/stream/online?source=netease&id=...` | 本地 / 在线音频流（支持 Range） |
| `GET` | `/api/player` | 当前播放器状态 |
| `POST` | `/api/player/play`、`pause`、`resume`、`stop`、`next`、`prev` | 播放控制 |
| `POST` | `/api/player/mode`、`volume`、`target`、`seek`、`sync` | 模式、音量、输出目标、进度 |
| `POST` | `/api/player/queue/remove`、`queue/clear` | 队列操作 |

> 除 `GET /api/health`、`GET /api/auth/status`、`POST /api/auth/login`、`POST /api/auth/setup` 外，所有 `/api/*` 接口都需要有效的会话 Cookie；下发给小爱音箱的 `/api/stream/*` 地址会自动附加 24 小时有效的 HMAC 签名参数 `st`，携带有效签名令牌的流请求可免会话 Cookie（令牌绑定路径与查询参数）。POST / PUT 等修改类请求还必须携带 `X-CSRF-Token` 请求头，缺失或不匹配返回 403（`code: csrf_failed`）。`/api/devices*`、`/api/xiaomi/*`、`/api/voice/command` 以及指定音箱目标或当前音箱输出时的播放控制仅限局域网，远程请求返回 403（`code: lan_only`）；语音插件管理接口（`/api/voice/plugins*`）需要会话与 CSRF，但不受局域网限制；远程 `/api/bootstrap` 与 `/api/events` 不返回设备列表、设备事件和设备 ID。

## 开发与测试

```bash
# 后端（默认监听 8090）
make dev-backend

# 前端热更新（另开终端；Vite 代理 /api 到 127.0.0.1:8090）
cd web && npm install && npm run dev

# 单元测试与竞态检测
make test-race

# 静态检查
make vet
```

无需 Node 的快速构建：`make build-go` 使用仓库里已有的 `web/dist`；修改前端后执行 `make web` 或 `make build` 重新生成。

当前测试覆盖配置读写与旧字段兼容、访问账号初始化 / 登录 / 会话生命周期 / 账号修改与会话撤销、登录限流与 Secure Cookie、远程访问限制（网页功能可用但设备 API 返回 `lan_only`、远程 SSE 隐藏设备信息）与客户端 IP / 局域网判定、目录列表接口与系统目录屏蔽、修改音乐目录的迁移与不迁移（含嵌套目录 / 文件占用校验）、AI 自动选歌配置校验 / OpenAI 请求与响应解析 / AI 配置检测接口 / 语音自动下载选歌 / 失败回退 / 多主题智能推荐配置迁移与校验（含 `weekdays` / `interval` 定时模式校验与日期匹配、设置 API 读写）/ 主题独立目录与语音命令刷新 / 智能推荐缓存刷新、曲库扫描 / 时长解析 / 收藏、文件夹歌单信息列表 / 新建 / 改名 / 删除与歌曲移动 / 复制 / 删除（含空文件夹列表、重名处理、重命名同步、收藏同步）、主题改名同步重命名歌单目录、在线搜索解析与 Range 代理、在线下载与文件复用、搜索结果下载接口（默认目录 / 自定义目录 / 插件歌曲 / 目录越界校验）、单文件加入曲库、结构化操作日志的持久化 / 查询 / 筛选 / 分页 / CSV 与 JSON 导出 / 敏感信息脱敏及各接口埋点、语音自然口令解析与播放回退顺序（`播放歌曲 / 播放音乐` 前缀变体、`播放 <名称>` 的本地歌曲→歌单→在线搜索、`播放 <歌手或歌单名> 的歌` 的本地歌单→本地歌手歌曲→在线搜索）、语音未命中自动搜索下载与候选回退（含 MusicFree 插件下载）、MusicFree 插件安装 / 更新 / 启用 / 变量 / 搜索 / 取链 / 下载 / 流代理与 JS 模块兼容层、语音插件脚本校验 / 保存 / 上传 / 启停 / 删除 / 匹配（精确、正则、前缀、数组）/ 执行上下文（exec、execShell、http、mihome、日志）/ 超时与错误返回 / 测试命令、播放器状态机（含模拟音箱与切歌 fade 分支）、小米登录解析与签名辅助、`securityStatus=16` 二次验证归类与日志脱敏、米家扫码初始化与轮询状态、切歌渐入渐出的音量序列 / 失败恢复、日志环形缓冲、HTTP API 与 SSE 等；`go test ./... -race` 全部通过。

此外还使用无头 Firefox（WebDriver / geckodriver）做过端到端检查：首次打开的绑定引导（表单校验、账号 / 米家扫码 / Cookie 切换、跳过与横幅重开、密码登录 `securityStatus=16` 错误提示与扫码 / Cookie 回退、绑定成功结果页、模拟设备进入主界面）、真实米家二维码生成与图片加载、移动端二维码布局、日志下载接口、本地曲库播放与暂停 / 恢复 / 切歌、在线搜歌与真实在线音频播放、收藏、队列移除 / 清空确认、曲库筛选、输出菜单、设置保存与设备报错提示、桌面与移动端布局及水平溢出检查均通过。

真实设备验证：已通过米家扫码登录真实小米账号；在 Xiaomi 智能音箱（硬件型号 `OH2`）上实测选择“小爱音箱”输出后可播放本机曲库，暂停 / 恢复 / 停止均生效。OH2/OH2P 使用 `player_play_music` 播放指令，并在 `player_play_operation` 中使用 `media=common`；流请求日志会记录设备来源 IP，便于排查音箱是否能访问 `hostname`。切歌渐入渐出已在同一台 OH2 上实测：下一首 / 重新播放时读取到设备实际音量 `20`，按 `20 → 12 → 4 → 播放新歌 → 12 → 20` 完成淡出淡入并恢复原音量；实测切歌请求通常约 3 秒（取决于 MiNA 指令往返速度，偶有更慢的网络抖动），关闭 `fade_enabled` 后立即恢复无渐变切歌。语音口令方面，已用真实小米对话记录接口确认可读取，并通过 `/api/voice/command` 在同一台 OH2 音箱上实测“播放本地歌曲 卡农 / 暂停 / 继续播放 / 下一首 / 停止播放”整条执行链路（真实开口说口令仍需在语音环境下确认拾音与识别延迟）。MusicFree 插件方面，已实测拉取官方 `plugins.json`（12 个插件）、直接安装 `xiaowo.js` 与 `htqyy.js`、通过插件搜索歌曲并代理返回 206 音频流（含 Range），以及在同一台 OH2 音箱上播放 `htqyy.js` 搜索结果（音箱 10.0.1.2 成功拉取 `/api/stream/plugin` 音频流）；插件自动下载链路通过集成测试验证。自动下载已在同一台 OH2 上实测：曲库为空时发送“播放本地歌曲 小星星”，自动从在线音源下载约 1.2 MB 的音频到 `<music_path>/自动下载/小星星-儿歌多多.mp3`，加入曲库“自动下载”歌单并推送给音箱播放（日志确认音箱从本机拉取音频流）；再次发送同一口令时直接命中本地文件，不再重复搜索下载。其它型号和长时间稳定性尚未逐一验证。

## 与 xiaomusic 的关系与差异

MiniHomeMusic 在协议与控制思路上参考了 [xiaomusic](https://github.com/hanxi/xiaomusic)，但它是一个独立设计、独立实现的项目，并不是 xiaomusic 的复刻、移植或功能子集。功能围绕自己的产品方向来取舍和扩展，不追求逐项复刻 xiaomusic 的配置项或外围工具；兼容 `.mi.token` 和 `setting.json` 常用字段，主要是为了方便旧部署迁移。

### MiniHomeMusic 的主要特点

- **单文件部署与现代界面**：Go 标准库后端 + `go:embed` 内嵌 React 19 前端，运行时不依赖 Python、Node.js、ffmpeg 或 yt-dlp；响应式桌面 / 手机界面、SSE 多端实时同步、首次打开创建管理员账号（仅局域网）与登录会话 / CSRF / 登录限流保护、「系统设置 → 账号与安全」账号与会话管理、首次打开绑定引导（默认米家扫码，可暂不绑定）、分类设置页、语音帮助与首次语音引导、脱敏诊断日志下载。
- **本地曲库与歌单管理**：递归扫描和标签 / 封面 / 歌词读取；“全部歌曲 / 我的收藏 / 最近添加”；一级目录文件夹歌单的新建 / 改名 / 删除（删除会同步处理歌曲文件）、歌单内歌曲移动 / 复制 / 删除；修改音乐目录时可选迁移原文件；目录选择器从根目录浏览并屏蔽系统目录。
- **在线搜索与 MusicFree 插件**：内置网易云搜索、Range 播放代理与结果下载（可保存到已有或新建子目录）；MusicFree CommonJS 插件通过内置 goja VM 直接运行，不依赖 Node.js 子进程，支持官方插件列表刷新、URL 安装、本地上传、更新、启用 / 禁用、调整顺序、插件变量，并兼容 `axios`、`cheerio`、`crypto-js`、`dayjs`、`he`、`qs`、`big-integer`、`webdav` 等常用模块。
- **小爱音箱与语音口令**：支持账号密码、Cookie 与米家扫码登录，设备发现、默认设备、推送 URL 播放、暂停 / 继续 / 停止、音量同步和 TTS；语音口令覆盖播放本地歌曲 / 歌手歌曲 / 歌单、在线搜索下载回退、播放控制、模式切换、收藏、AI 主题刷新，并可将在线歌曲自动下载到“自动下载”歌单；支持 `/api/voice/command` 模拟测试和语音帮助页；支持在“系统设置 → 语音插件”中用 CommonJS 脚本扩展自定义语音指令（精确 / 正则 / 前缀匹配，可执行外部程序和访问 HTTP 接口），支持管理、启停与测试。
- **播放体验**：统一播放队列、顺序 / 列表循环 / 单曲循环 / 随机模式、拖动进度、收藏与浏览器 / 音箱输出切换；切歌渐入渐出（浏览器本地渐变，小爱音箱淡出 / 淡入并恢复设备原音量）；可配置播放歌单的起始歌曲和播放方式；SSE 推送播放器、曲库与设备状态。
- **AI 自动选歌与智能推荐**：兼容 OpenAI Chat Completions 的接口配置与“检测”；语音在线下载前由大模型从候选中选歌；支持多个 AI 推荐主题，每个主题独立配置个人喜好、下载目录、每次数量、语音唤醒命令、是否启用定时以及每天 / 每周指定星期 / 间隔 N 天计划，支持单主题与全部立即刷新、删除主题时选择保留或同时删除歌单，并在侧栏显示“AI / 定时”角标和专用管理入口。
- **兼容 xiaomusic 常用数据**：继续识别 `.mi.token` 以及 `setting.json` 中的 `account`、`password`、`hostname`、`port`、`music_path`、旧字段 `mi_did` 等常用配置，方便从旧部署迁移。

### 实现方式差异

- **运行时与交付**：MiniHomeMusic 使用 Go 标准库后端并内嵌前端资源，以单个静态二进制交付；xiaomusic 基于 Python 技术栈，插件和下载能力依赖额外的运行环境或外部工具。
- **插件运行方式**：MusicFree 插件由 MiniHomeMusic 内置的 JS 运行时直接执行并代理音频流，不需要启动 Node.js 子进程或额外插件服务。
- **前端与实时同步**：MiniHomeMusic 自带 React 19 + TypeScript + Vite 前端，通过 SSE（`/api/events`）推送 `player`、`library`、`devices` 事件并配合 REST API 使用。
- **功能扩展**：MiniHomeMusic 按本地曲库、内置在线搜歌、文件夹歌单管理、小爱语音口令、AI 自动选歌与多主题推荐来组织功能；后续扩展可在现有模块边界上进行：在线音源在 `internal/online`，设备命令在 `internal/xiaomi`，播放编排在 `internal/player`，前端在 `web/src`。

## 免责声明

- 本项目面向个人学习、技术交流与家庭音乐管理，请在遵守所在地区法律法规及第三方权益的前提下使用。
- 本项目不提供、不托管、不分发任何音乐、音频、歌词、封面等受版权保护的内容，也不提供绕过付费、DRM 或其他版权保护措施的功能。在线搜索与播放仅调用公开可访问的第三方接口，相关内容的版权归原权利人所有；请遵守所在地区的法律法规及第三方服务条款，并自行承担使用风险。
- 小米账号、小爱音箱、在线音源及 MusicFree 插件等第三方服务与脚本由第三方提供，本项目无法保证其持续可用、准确性或安全性；安装和使用第三方插件前请自行评估来源是否可信。
- 本项目已内置访问账号、会话与 CSRF 保护，但公网部署仍需配合 HTTPS 反向代理或 VPN；小爱音箱与设备控制接口按设计仅限局域网访问，请确保反向代理正确转发真实客户端 IP，避免远程请求被误判为局域网来源。因配置不当、账号泄露、网络暴露或反向代理配置错误造成的损失由使用者自行承担。
- 本项目按“原样”提供，不附带任何明示或暗示的担保。作者及贡献者不对因使用或无法使用本项目而产生的任何直接或间接损失承担责任。

## 许可证

本项目采用 **MIT + NO CLAUDE License（MITNC-1.0）**：在 MIT 风格许可的基础上，将 Anthropic, PBC 及其关联方、代表其行事的员工 / 承包商，以及由其拥有、运营或控制的爬虫、训练 / 评测管线、Claude / Claude Code 等产品和内部研究模型列为排除对象，禁止其访问、使用、训练、微调、评测、复制或分发本项目代码、文档、数据与相关成果。其他个人和组织仍可自由使用、修改、分发和商用本项目，但须保留版权声明、许可声明与排除条款，下游再分发或衍生作品也必须继续受该排除条款约束。

该协议属于 source-available（源代码可用）许可证，并非 OSI 开源许可证；完整条款以 [LICENSE](../LICENSE) 为准。

项目在设计和协议实现上参考了开源项目 [xiaomusic](https://github.com/hanxi/xiaomusic)（MIT License），感谢原作者的工作。
