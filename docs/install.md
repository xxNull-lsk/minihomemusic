# MiniHomeMusic 详细安装与卸载指南

本文档介绍如何使用发布包中的 `install.sh` 快速部署和卸载 MiniHomeMusic，适用于 Linux 和 macOS 的 `.tar.gz` 发布包。第一次使用建议先看对应系统的入门教程：[Windows](getting-started-windows.md) / [macOS](getting-started-macos.md) / [Linux / NAS](getting-started-linux.md)。其他平台的部署方式见 [详细部署指南](deployment.md)。

> Windows 用户请使用 `windows-*.zip` 发布包，解压后在 PowerShell 中运行 `minihomemusic.exe`，或参考其中的 `deploy/install-windows-task.ps1` 创建登录启动任务；详细运行方式见 [详细部署指南](deployment.md)。

## 1. 选择发布包

根据设备系统和 CPU 架构选择对应的 `.tar.gz`：

| 系统 / 设备 | 发布包标识 |
| --- | --- |
| 常见 Linux 服务器、NAS、x86 电脑 | `linux-amd64` |
| 64 位 ARM Linux（树莓派 64 位系统、ARM 服务器） | `linux-arm64` |
| 32 位 ARMv7 Linux（部分树莓派、ARM 小主机、路由器） | `linux-arm` |
| Intel 芯片的 Mac | `darwin-amd64` |
| Apple Silicon（M1 / M2 / M3 / M4 等）的 Mac | `darwin-arm64` |

例如名为 `minihomemusic-v1.0.32-linux-arm64.tar.gz` 的发布包，表示适用于 Linux ARM64。

## 2. 解压并一键安装

> 已经安装过 MiniHomeMusic 时，也可以直接下载新版本发布包并重新运行其中的 `install.sh` 完成升级；脚本会保留现有配置、音乐、登录令牌、收藏、插件和启动参数，详见下文“覆盖升级已有安装”。

```bash
tar -xzf minihomemusic-v<版本>-<平台>.tar.gz
cd minihomemusic
sudo ./install.sh
```

脚本会自动完成以下操作：

1. 校验当前发布包的二进制是否可以运行，并打印版本号。
2. 将程序复制到安装目录（root 默认 `/opt/minihomemusic`），同时复制 `README.md`、`config.example.json`、`LICENSE`、`VERSION` 和本安装文档。
3. 创建配置目录 `<安装目录>/conf` 和音乐目录 `<安装目录>/music`；如果目录已存在则保留已有配置、登录令牌、收藏、插件与音乐文件。
4. 安装并启动常驻服务：
   - Linux 且可用 systemd：root 安装系统服务 `/etc/systemd/system/minihomemusic.service`；普通用户安装用户服务 `~/.config/systemd/user/minihomemusic.service`。
   - macOS：root 安装 launchd 系统服务 `/Library/LaunchDaemons/com.minihomemusic.plist`；普通用户安装 `~/Library/LaunchAgents/com.minihomemusic.plist`。
   - 没有可用服务管理器（例如部分容器环境）时，自动使用 `nohup` 后台运行并记录 PID。
5. 在安装目录生成 `uninstall.sh`，方便后续停止服务并卸载。

安装完成后，打开浏览器访问：

**<http://localhost:8090>**

首次打开页面会先进入初始化页面，需要在局域网内创建管理员账号（用户名 2-32 个字符，密码至少 8 位，并确认密码）；创建并登录后，若尚未绑定小米账号，会显示绑定引导，推荐使用米家 App 扫码登录，也可以暂不绑定先使用本地曲库与浏览器播放。首次初始化仅允许从局域网访问，远程 / 公网客户端无法创建账号，请先在局域网内打开页面完成设置。需要从小爱音箱播放时，记得在「系统设置 → 播放与访问」中把「主机地址」设置为这台机器的局域网地址，例如 `http://192.168.1.10:8090`。

### 覆盖升级已有安装

下载新版本发布包并解压后，在发布包目录重新运行同一安装脚本即可升级旧版本（建议使用与原来相同的用户 / `sudo` 权限）：

```bash
tar -xzf minihomemusic-v<新版本>-<平台>.tar.gz
cd minihomemusic
sudo ./install.sh
```

升级时会自动处理已有安装场景：

- 未显式指定 `--prefix` 时，脚本会从现有 systemd / launchd 服务配置中识别原安装目录，避免旧版本装在自定义目录时被重复安装到默认目录。
- 保留已有 `conf/` 目录（`setting.json`、`.mi.token`、`favorites.json`、`plugins/`、`voice_plugins/` 等）和音乐目录，不会覆盖访问账号、收藏与插件数据。
- 未显式指定 `--music`、`--port`、`--listen` 时，沿用现有服务定义或后台进程中的启动参数；显式传入的选项优先。`--music` 会写入 `conf/setting.json` 的 `music_path`，配置文件中的自定义音乐目录优先于旧服务的 `-music` 启动参数。
- 旧版本程序会备份为 `<安装目录>/minihomemusic.bak`，新程序先写入同目录临时文件再原子替换，避免中断留下损坏文件。
- 新版本服务启动后会检查运行状态；如启动失败，自动恢复 `minihomemusic.bak` 并尝试重启旧版本服务，同时返回非零退出码。
- 旧版本生成的 `setting.json` 在新程序首次启动时会自动补齐/迁移新字段，迁移后的文件仍保留原权限；原配置会先备份为 `conf/setting.json.bak`。

> 如果当前旧版本还没有「系统设置 → 关于 → 检查更新」功能，需要用上述 `install.sh` 方式升级一次；升级到新版本后即可在网页中检查并一键升级后续版本。从未启用网页访问账号的更早版本升级后，首次打开页面需要在局域网内创建管理员账号。

### 不使用 sudo（安装到当前用户目录）

普通用户直接运行脚本时，默认安装到 `~/minihomemusic`，音乐目录为 `~/minihomemusic/music`，不会写入系统目录：

```bash
./install.sh
```

如果当前系统支持用户级 systemd，安装脚本会创建用户服务。希望退出登录后服务仍继续运行，可以执行一次：

```bash
loginctl enable-linger "$USER"
```

### 指定安装目录和音乐目录

```bash
# 安装到 /opt/minihomemusic，音乐放在 /data/music
sudo ./install.sh --music /data/music

# 指定安装目录
sudo ./install.sh --dir /srv/minihomemusic --music /data/music

# 普通用户安装到自定义目录
./install.sh --prefix ~/apps/minihomemusic --music ~/Music
```

### 由源码仓库安装

在仓库根目录也可以使用同一个脚本。先构建出本机二进制，再执行安装脚本：

```bash
cd minihomemusic
make build
cd ..
./install.sh
```

## 3. install.sh 选项

| 选项 | 说明 |
| --- | --- |
| `-d, --dir, --prefix DIR` | 安装目录。root 默认 `/opt/minihomemusic`，普通用户默认 `~/minihomemusic` |
| `-m, --music DIR` | 音乐目录，默认 `<安装目录>/music`；目录会写入 `conf/setting.json` 的 `music_path`。如果指定已有音乐文件夹，建议确认其中的文件可被当前服务用户读写 |
| `-p, --port PORT` | 在服务启动参数中追加 `-port PORT`；不指定时使用配置文件中的端口（默认 `8090`） |
| `--listen ADDR` | 在服务启动参数中追加 `-listen ADDR`（如 `0.0.0.0`、`127.0.0.1`） |
| `--background` | 不安装 systemd / launchd 服务，直接使用 `nohup` 在后台运行 |
| `--no-service` | 只复制程序与文档、生成 `uninstall.sh`，不注册也不启动服务，适合手动管理启动方式的场景 |
| `-h, --help` | 显示帮助 |

示例：

```bash
# 自定义端口和音乐目录
sudo ./install.sh --music /data/music --port 8090

# 容器 / 无 systemd 环境，显式使用后台进程
./install.sh --prefix /app/minihomemusic --music /app/music --background

# 只安装文件，稍后手动执行
sudo ./install.sh --music /data/music --no-service
```

## 4. 安装后的目录与服务管理

默认安装目录结构（以 root 安装 `/opt/minihomemusic` 为例）：

```text
/opt/minihomemusic/
├── minihomemusic          主程序
├── minihomemusic.bak      升级时保留的上一版本主程序（脚本升级与网页升级都会生成）
├── uninstall.sh           卸载脚本（install.sh 自动生成）
├── config.example.json    配置示例
├── README.md              项目说明
├── install.md             本安装文档
├── update.md              历史版本更新记录（可在 Web「系统设置 → 关于」查看）
├── LICENSE
├── VERSION
├── examples/voice-plugins/
│   ├── README.md          语音插件开发说明
│   └── simple-example.js  简单示例语音插件
├── conf/                  运行时数据（首次启动自动创建配置与令牌）
│   ├── setting.json
│   ├── setting.json.bak   升级/旧配置迁移前的配置备份
│   ├── .mi.token
│   ├── favorites.json
│   └── plugins/
├── music/                 默认音乐目录（可以通过 --music 指定其他位置）
├── minihomemusic.log      后台模式日志（如果使用后台模式）
└── minihomemusic.pid      后台模式 PID 文件（如果使用后台模式）
```

配置文件路径为 `<安装目录>/conf/setting.json`，首次启动时自动创建；在线播放到的歌曲会保存到 `<音乐目录>/自动下载/` 等目录。

### Linux systemd

root 安装（系统服务）：

```bash
systemctl status minihomemusic
systemctl restart minihomemusic
journalctl -u minihomemusic -f
```

普通用户安装（用户服务）：

```bash
systemctl --user status minihomemusic
systemctl --user restart minihomemusic
journalctl --user -u minihomemusic -f
```

### macOS launchd

```bash
launchctl list | grep com.minihomemusic
# 查看日志
tail -f /opt/minihomemusic/minihomemusic.log
```

如果通过非 root 用户安装，日志和 plist 位于 `~/minihomemusic/minihomemusic.log` 与 `~/Library/LaunchAgents/com.minihomemusic.plist`。

### 后台进程模式

如果输出提示使用后台进程模式（或使用了 `--background`），可以通过 PID 文件查看和管理：

```bash
cat /opt/minihomemusic/minihomemusic.pid
tail -f /opt/minihomemusic/minihomemusic.log
kill "$(cat /opt/minihomemusic/minihomemusic.pid)"
```

### 通过网页升级

「系统设置 → 关于」支持检查更新并一键下载升级：程序会下载匹配当前系统与 CPU 架构的发布资源，校验 SHA-256 后替换当前可执行文件并自动重启服务。升级时请注意：

- 运行服务的用户需要对可执行文件所在目录有写权限（例如可执行文件位于 `/opt/minihomemusic` 时，该目录需允许服务用户写入）；权限不足时升级会失败，可调整目录权限，或重新下载发布包执行 `install.sh` 覆盖更新。
- 网页升级前会先备份当前程序为 `minihomemusic.bak`，并校验、备份当前配置为 `conf/setting.json.bak`；配置文件不是有效 JSON 时会取消升级。升级完成后备份会保留，可用于手动回退。
- 新版本启动成功后会清理回退标记（`minihomemusic.upgrade.json`）；如果新版本启动失败，会自动恢复 `minihomemusic.bak` 与 `conf/setting.json.bak` 并重启旧版本，避免升级失败后服务不可用。
- 配置文件兼容旧版本字段，并会保留当前版本不认识的额外字段，不会在升级或保存设置时丢失；旧版本字段首次启动时自动迁移并保留配置备份。
- 升级完成后服务会自动重启，重启会清空内存中的网页登录会话，可能需要重新登录。
- 默认从 GitHub Releases 检查更新，也可在设置中填写自建的 JSON 升级索引地址（如打包生成的 `updates.json`，升级文件与 JSON 放在同一目录，索引记录每个版本的更新内容）；下载遵循 `proxy` 设置。

## 5. 卸载

安装完成后，安装目录中会生成 `uninstall.sh`。使用与安装时相同的权限执行即可：

```bash
# root 安装到默认目录
sudo /opt/minihomemusic/uninstall.sh

# 普通用户安装到默认目录
~/minihomemusic/uninstall.sh

# 自定义安装目录
sudo /srv/minihomemusic/uninstall.sh
```

默认卸载会：

- 停止并禁用 minihomemusic 的 systemd / launchd 服务，移除对应的服务文件；
- 如果使用后台模式，停止 PID 文件中记录的进程；
- 删除主程序、文档、日志、PID 文件以及 `uninstall.sh` 自身；
- **保留** `conf/` 和音乐目录，避免误删登录令牌、收藏、插件与音乐文件。

### 同时删除配置和音乐

确认不再需要配置和音乐文件时，可以加 `--purge`：

```bash
# 会再次输入 yes 确认
sudo /opt/minihomemusic/uninstall.sh --purge

# 跳过确认（谨慎使用）
sudo /opt/minihomemusic/uninstall.sh --purge --yes
```

> **警告**：`--purge` 会永久删除配置目录和音乐目录。如果安装时通过 `--music` 指向了已有的音乐收藏文件夹，请先确认路径无误再执行，并建议提前备份。

卸载脚本自身的帮助信息：

```bash
./uninstall.sh --help
```

## 6. 常见问题

**安装脚本提示“无法运行二进制”或 “Exec format error”**
确认下载了与当前系统和 CPU 架构匹配的发布包（见本文第 1 节）。macOS 从浏览器下载的发布包如果被隔离，可执行 `xattr -dr com.apple.quarantine ./minihomemusic` 后重试。

**提示没有权限创建 /opt/minihomemusic**
使用 `sudo ./install.sh`，或者改用 `./install.sh --prefix ~/minihomemusic` 安装到用户目录。

**安装成功但浏览器打不开**
查看服务状态与日志（见第 4 节）。如果提示端口被占用，可以用 `--port 其他端口` 重新安装，或者停止占用 8090 端口的程序后重启服务。如果只想本机访问，也可以在「系统设置 → 播放与访问」中调整监听地址。

**小爱音箱没有声音**
确认页面右上角输出选择了小爱音箱，并在「系统设置 → 播放与访问 → 主机地址」填写这台机器的局域网地址（如 `http://192.168.1.10:8090`），同时确认音箱与服务器在同一局域网且防火墙已放行端口。

**重装或升级会覆盖我的配置和音乐吗？**
不会。重复执行 `install.sh` 会更新程序并保留已有 `conf/`、登录令牌、访问账号配置、收藏、插件、音乐文件以及原有的音乐目录/端口/监听地址启动参数；旧程序备份为 `minihomemusic.bak`，新版本启动失败会自动恢复旧版本。旧版 `setting.json` 首次启动时自动迁移，并在 `conf/setting.json.bak` 保留原配置。需要彻底清理时再使用卸载脚本。

**可以部署到公网吗？**
可以。MiniHomeMusic 内置登录鉴权：首次需在局域网创建管理员账号，之后可通过 HTTPS 反向代理（Caddy / Nginx 等）或 VPN 从公网访问曲库、在线搜歌、下载、设置和浏览器播放。小爱音箱设备接口与音箱播放控制仍仅限局域网，远程调用会返回 403 `lan_only`。公网部署时请务必使用 HTTPS（不要直接暴露明文 HTTP），并让反向代理转发真实客户端 IP 与协议头（`X-Forwarded-For` 或 `X-Real-IP`、`X-Forwarded-Proto`）；反向代理与服务同机时可把 `bind` 设为 `127.0.0.1`，非回环代理地址可写入 `setting.json` 的 `trusted_proxies`。配置示例、账号与安全说明见 [开发与部署参考](development.md)。

**想手动卸载但找不到 uninstall.sh**
正常情况下 `install.sh` 会在安装目录生成 `uninstall.sh`。如果已手动删除，可以按第 4 节的路径停止服务并删除对应文件；systemd 系统服务可执行 `sudo systemctl disable --now minihomemusic` 后删除 `/etc/systemd/system/minihomemusic.service`，macOS 可执行 `sudo launchctl unload -w /Library/LaunchDaemons/com.minihomemusic.plist` 后删除对应 plist。


---

返回 [文档首页](README.md) 或查看 [详细部署指南](deployment.md)。
