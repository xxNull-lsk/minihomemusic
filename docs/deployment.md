# 详细部署、安装与升级指南

本文档面向想把 MiniHomeMusic 长期运行在电脑、NAS、小主机或服务器上的用户，覆盖 Windows、macOS、Linux、Docker 的部署方式，以及配置、公网访问、升级和卸载。

第一次使用建议先看对应系统的入门教程：

- [Windows 入门教程](getting-started-windows.md)
- [macOS 入门教程](getting-started-macos.md)
- [Linux / NAS 入门教程](getting-started-linux.md)

其他文档：[文档首页](README.md) · [使用指南](usage.md) · [语音控制与语音插件](voice-plugins.md) · [语音插件开发教程](voice-plugin-development.md) · [开发与部署参考](development.md)

![系统设置](../screenshots/settings.png)

## 1. 选择正确的发布包

发布页下载地址：<https://github.com/xxNull-lsk/minihomemusic/releases>

| 设备 / 系统 | 选择文件 |
| --- | --- |
| Windows 普通电脑（Intel / AMD 64 位） | `minihomemusic-v<版本>-windows-amd64.zip` |
| Windows ARM 设备 | `minihomemusic-v<版本>-windows-arm64.zip` |
| Apple Silicon Mac（M1 / M2 / M3 / M4 等） | `minihomemusic-v<版本>-darwin-arm64.tar.gz` |
| Intel 芯片 Mac | `minihomemusic-v<版本>-darwin-amd64.tar.gz` |
| 常见 Linux 服务器、NAS、x86 电脑 | `minihomemusic-v<版本>-linux-amd64.tar.gz` |
| 64 位 ARM Linux（树莓派 64 位系统、ARM 服务器） | `minihomemusic-v<版本>-linux-arm64.tar.gz` |
| 32 位 ARMv7 Linux（部分树莓派、ARM 小主机、路由器） | `minihomemusic-v<版本>-linux-arm.tar.gz` |

发布压缩包内通常包含：

- `minihomemusic`（Windows 为 `minihomemusic.exe`）主程序
- `install.sh`（Linux / macOS）、`uninstall` 生成逻辑与 `install.md`
- `deploy/`：systemd、launchd、Windows 计划任务模板
- `examples/voice-plugins/`：语音插件开发说明与示例脚本
- `config.example.json`、`README.md`、`update.md`、`LICENSE`、`VERSION`

> 也可以从源码自行构建，构建与打包方式见 [开发与部署参考](development.md)。

## 2. Windows 部署

### 2.1 直接运行

1. 将 `windows-*.zip` 解压到一个当前用户可以读写的目录，例如 `D:\MiniHomeMusic`（不建议直接放在只读的 `Program Files` 下，避免网页升级时没有写入权限）。
2. 打开解压后的 `minihomemusic` 文件夹，在地址栏输入 `powershell` 回车，或在该目录打开 PowerShell。
3. 运行：

```powershell
.\minihomemusic.exe -config .\conf\setting.json
```

4. 首次运行会自动创建 `conf\setting.json` 和 `music\` 目录。浏览器打开：

**<http://localhost:8090>**

5. 首次打开需要在局域网内创建管理员账号（用户名 2-32 个字符，密码至少 8 位）。随后可以按引导使用米家 App 扫码登录小爱音箱，也可以先跳过。
6. 如果 Windows 防火墙弹出询问，请允许在**专用网络**中访问，否则手机和小爱音箱无法连接。
7. 需要从小爱音箱播放时，进入「系统设置 → 播放与访问」，把「主机地址」设置为这台电脑的局域网地址，例如 `http://192.168.1.10:8090`。

关闭 PowerShell 窗口会停止服务。想保持后台运行或开机自动启动，继续看下一节。

### 2.2 开机自动启动

发布包的 `deploy/install-windows-task.ps1` 可以创建一个登录时自动启动的计划任务。建议在管理员 PowerShell 中进入解压后的 `minihomemusic` 目录执行：

```powershell
powershell -ExecutionPolicy Bypass -File .\deploy\install-windows-task.ps1
```

也可以指定配置文件和音乐目录：

```powershell
powershell -ExecutionPolicy Bypass -File .\deploy\install-windows-task.ps1 `
  -ConfigPath "D:\MiniHomeMusic\minihomemusic\conf\setting.json" `
  -MusicPath "D:\Music"
```

管理脚本创建的计划任务（任务名称为 `MiniHomeMusic`）：

```powershell
# 立即启动
Start-ScheduledTask -TaskName "MiniHomeMusic"

# 停止
Stop-ScheduledTask -TaskName "MiniHomeMusic"

# 查看状态
Get-ScheduledTask -TaskName "MiniHomeMusic" | Get-ScheduledTaskInfo

# 删除自动启动任务
Unregister-ScheduledTask -TaskName "MiniHomeMusic" -Confirm:$false
```

### 2.3 升级与卸载

- **网页升级**：进入「系统设置 → 关于 → 检查更新」，按提示一键升级。运行程序的用户需要对程序所在目录有写权限。
- **手动升级**：下载新版本 zip，关闭正在运行的程序，备份并保留原来的 `conf\` 和音乐目录，用新程序替换旧程序后重新启动即可。
- **卸载**：停止程序，删除自动启动任务（如果创建过），再删除程序文件夹即可；删除前请确认音乐目录是否需要保留。

## 3. macOS 部署

### 3.1 直接运行

Apple Silicon Mac 选择 `darwin-arm64`，Intel Mac 选择 `darwin-amd64`：

```bash
tar -xzf minihomemusic-v<版本>-darwin-arm64.tar.gz
cd minihomemusic
./minihomemusic -config ./conf/setting.json
```

如果系统提示“无法验证开发者”或被 Gatekeeper 阻止，可以执行：

```bash
xattr -dr com.apple.quarantine ./minihomemusic
```

然后再运行，或在「系统设置 → 隐私与安全性」中允许运行。

### 3.2 一键安装为后台服务

在解压后的 `minihomemusic` 目录执行：

```bash
./install.sh
```

普通用户运行会安装到 `~/minihomemusic`，并创建用户级 launchd 服务，不需要 `sudo`；也可以使用 `sudo ./install.sh` 安装到系统目录（默认 `/opt/minihomemusic`）。更多参数见 [详细安装与卸载指南](install.md)。

管理服务：

```bash
launchctl list | grep com.minihomemusic
tail -f ~/minihomemusic/minihomemusic.log
```

卸载：

```bash
~/minihomemusic/uninstall.sh
```

### 3.3 手机访问与音箱播放

1. 在「系统设置 → 网络 / Wi-Fi」中查看 Mac 的局域网 IP，例如 `192.168.1.20`。
2. 手机连接同一个 Wi-Fi 后打开 `http://192.168.1.20:8090`。
3. 在「系统设置 → 播放与访问 → 主机地址」填写 `http://192.168.1.20:8090`，供小爱音箱访问。
4. 如果开启了 macOS 防火墙，请允许 `minihomemusic` 接受传入连接。

## 4. Linux / NAS 部署

### 4.1 一键安装

Linux 服务器、NAS、树莓派等设备推荐使用发布包内的 `install.sh`：

```bash
tar -xzf minihomemusic-v<版本>-linux-amd64.tar.gz
cd minihomemusic
sudo ./install.sh
```

脚本会安装到 `/opt/minihomemusic`，创建 `conf/` 和 `music/` 目录，并注册 systemd 服务、启动服务；普通用户直接运行 `./install.sh` 时会安装到 `~/minihomemusic` 并创建用户级 systemd 服务。

常用安装参数：

```bash
# 把音乐放到已有音乐目录
sudo ./install.sh --music /data/music

# 自定义安装目录
sudo ./install.sh --dir /srv/minihomemusic --music /data/music

# 只安装文件，不注册服务
sudo ./install.sh --no-service

# 没有 systemd 的容器环境，使用后台进程模式
./install.sh --prefix /app/minihomemusic --music /app/music --background
```

完整选项、升级、服务管理和卸载说明见 [详细安装与卸载指南](install.md)。

### 4.2 手动运行

如果不想使用安装脚本，也可以直接解压运行：

```bash
tar -xzf minihomemusic-v<版本>-linux-amd64.tar.gz
cd minihomemusic
./minihomemusic -config ./conf/setting.json
```

或者复制到 NAS / 小主机上的任意目录运行：

```bash
mkdir -p /opt/minihomemusic/conf /data/music
/opt/minihomemusic/minihomemusic -config /opt/minihomemusic/conf/setting.json
```

然后在浏览器打开 `http://服务器局域网IP:8090`。

### 4.3 systemd 服务管理

```bash
# root 安装的系统服务
systemctl status minihomemusic
systemctl restart minihomemusic
journalctl -u minihomemusic -f

# 普通用户安装的用户服务
systemctl --user status minihomemusic
systemctl --user restart minihomemusic
journalctl --user -u minihomemusic -f
```

如果用户级服务希望退出登录后继续运行：

```bash
loginctl enable-linger "$USER"
```

### 4.4 防火墙

如果无法从手机或局域网其他设备访问，需要放行 8090 端口（或你自定义的端口）：

```bash
# Ubuntu / Debian 使用 ufw
sudo ufw allow 8090/tcp

# CentOS / Rocky / Fedora 使用 firewalld
sudo firewall-cmd --add-port=8090/tcp --permanent
sudo firewall-cmd --reload
```

### 4.5 卸载

```bash
# 默认保留 conf 和音乐目录
sudo /opt/minihomemusic/uninstall.sh

# 确认要同时删除配置和音乐目录时
sudo /opt/minihomemusic/uninstall.sh --purge
```

> `--purge` 会永久删除配置目录与音乐目录，请先确认路径和备份。

## 5. Docker 部署

仓库提供 `minihomemusic/Dockerfile`，镜像内只需要单个二进制、CA 证书和时区数据。进入 `minihomemusic` 目录后：

```bash
# 本机平台构建
docker build -t minihomemusic .
docker run -d --name minihomemusic --restart unless-stopped \
  -p 58090:8090 \
  -v /host/music:/data/music \
  -v /host/conf:/data/conf \
  minihomemusic
```

说明：

- `-p 58090:8090` 把容器内 8090 端口映射到宿主机的 58090 端口，浏览器访问 `http://宿主机IP:58090`。
- `/host/music` 替换为宿主机音乐目录，容器内路径固定为 `/data/music`。
- `/host/conf` 替换为宿主机配置目录，容器内路径固定为 `/data/conf`。
- 如需指定平台 / 多架构：

```bash
docker buildx build --platform linux/arm64 -t minihomemusic:arm64 --load .
docker buildx build --platform linux/amd64,linux/arm64,linux/arm/v7 \
  -t <你的镜像仓库>/minihomemusic:latest --push .
```

如果通过独立反向代理访问 Docker 中的服务，请把代理的 IP 或网段加入 `conf/setting.json` 的 `trusted_proxies`。Docker 部署通常无法使用局域网扫描或小爱音箱直接访问容器内的 `localhost`，需要正确填写可被音箱访问的宿主机局域网地址作为 `hostname`。

## 6. 命令行参数

| 参数 | 环境变量 | 说明 |
| --- | --- | --- |
| `-config` | `MINIHOMEMUSIC_CONFIG` | 配置文件路径，默认 `./conf/setting.json` |
| `-port` | `MINIHOMEMUSIC_PORT` | 运行时覆盖监听端口（默认 `8090`） |
| `-listen` | `MINIHOMEMUSIC_BIND` | 运行时覆盖监听地址（默认 `0.0.0.0`） |
| `-version` | — | 输出版本号 |
| — | `MINIHOMEMUSIC_LOG_LEVEL=debug` | 打开调试日志 |

旧版环境变量 `MIMUSIC_CONFIG`、`MIMUSIC_PORT`、`MIMUSIC_BIND`、`MIMUSIC_LOG_LEVEL` 仍可使用；新旧变量同时存在时优先使用 `MINIHOMEMUSIC_*`。

## 7. 配置文件与常用设置

配置文件默认位于 `conf/setting.json`（权限 `0600`），首次启动时自动创建。完整字段说明、语音插件、HTTP API 和开发说明见 [开发与部署参考](development.md) 的「配置说明」章节。

很多常用选项可以直接在网页「系统设置」中修改：

- **音乐目录**：在「系统设置 → 本地曲库」选择或填写，也可以在启动参数 / 配置中设置。
- **主机地址**：小爱音箱访问本机的局域网地址，例如 `http://192.168.1.10:8090`，位于「系统设置 → 播放与访问」。
- **端口与监听地址**：默认端口 `8090`、监听 `0.0.0.0`；可通过命令行参数或编辑 `setting.json` 的 `port` / `bind` 修改。
- **反向代理信任列表**：`trusted_proxies` 需直接编辑 `setting.json`，例如 `["172.17.0.1", "10.0.0.0/8"]`。
- **小米账号与网页账号**：小米账号密码 / Cookie 仅保存在本机配置文件中；网页访问账号密码只保存加盐哈希。网页「系统设置 → 账号与安全」可以修改网页账号和管理登录设备。

如果忘记网页管理员密码：停止服务，编辑 `conf/setting.json`，清空 `web_username` 和 `web_password_hash`，重启服务后在局域网重新打开页面创建管理员账号。

## 8. 公网访问与反向代理

公网访问建议只通过 HTTPS 反向代理（Caddy、Nginx）或 VPN，不要把明文 HTTP 直接暴露到公网。

- 小爱音箱相关设备接口与音箱播放控制按设计仅限局域网访问，公网访问返回 403 `lan_only`；公网可以使用曲库浏览、在线搜歌、下载、浏览器播放和设置。
- 反向代理必须转发真实客户端 IP 与协议头：`X-Forwarded-For` 或 `X-Real-IP`，以及 `X-Forwarded-Proto`。
- 反向代理与服务在同一台机器时，可让服务只监听 `127.0.0.1`（`bind: "127.0.0.1"` 或 `-listen 127.0.0.1`）。
- 非本机回环代理的地址 / 网段写入 `setting.json` 的 `trusted_proxies`。
- HTTPS 下会话 Cookie 会自动带 `Secure` 标记。

Nginx 示例：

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

> 重要：如果反向代理没有转发真实客户端 IP，公网请求会被识别成局域网来源，设备接口也会暴露给公网。请务必确认代理配置正确。

## 9. 在线升级与回退

「系统设置 → 关于」支持检查更新并一键升级：

1. 下载与当前系统和 CPU 架构匹配的升级文件并校验 SHA-256。
2. 备份当前程序为 `minihomemusic.bak`，校验当前配置并在升级前备份为 `setting.json.bak`。
3. 替换程序并自动重启服务。
4. 如果新版本启动失败，自动恢复上一版本程序和配置并重新启动旧版本。
5. 升级会清空内存中的网页登录会话，可能需要重新登录。

升级需要运行服务的用户对程序所在目录有写权限；权限不足时请调整目录权限，或下载新发布包重新执行 `install.sh` 覆盖升级（会保留原有配置、音乐、收藏和插件）。

默认更新地址为 GitHub Releases 页面，也可以在「系统设置 → 关于」填写自建升级地址（GitHub Releases 页面或 JSON 版本索引文件）。索引格式说明见 [开发与部署参考](development.md) 的「在线更新与升级服务器」章节。

## 10. 常见问题

**程序启动失败或提示端口被占用？**
确认 8090 端口没有被其他程序占用，或者通过 `-port 8091` 换一个端口；使用安装脚本时可以加 `--port 8091`。

**手机打不开页面？**
确认手机和服务器在同一局域网，服务器防火墙放行端口，并访问服务器局域网 IP 而不是 `localhost`。

**小爱音箱没有声音？**
检查「系统设置 → 播放与访问 → 主机地址」是否填写了音箱能访问的局域网地址，并确认右上角输出选择的是小爱音箱。

**升级后打不开？**
查看程序日志；如果新版启动失败，程序会自动回退到 `minihomemusic.bak`。也可以手动恢复 `minihomemusic.bak` 与配置备份 `conf/setting.json.bak`。

更多问题见 [常见问题](faq.md) 和 [详细安装与卸载指南](install.md)。

---

返回 [文档首页](README.md) 或回到 [根目录 README](../README.md)。
