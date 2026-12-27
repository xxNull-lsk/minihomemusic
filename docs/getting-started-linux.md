# Linux / NAS 入门教程

这份教程适合 Linux 电脑、服务器、NAS、树莓派或小主机。MiniHomeMusic 是单个可执行程序，只需要下载对应的发布包即可运行，不需要额外安装 Python、Node.js 等运行环境。

![MiniHomeMusic 音乐库](../screenshots/library.png)

## 开始前准备

根据设备选择发布包：

| 设备 | 选择文件 |
| --- | --- |
| 普通 x86_64 Linux / NAS / 服务器 | `minihomemusic-v<版本>-linux-amd64.tar.gz` |
| 64 位 ARM Linux（树莓派 64 位系统等） | `minihomemusic-v<版本>-linux-arm64.tar.gz` |
| 32 位 ARMv7 Linux | `minihomemusic-v<版本>-linux-arm.tar.gz` |

下载地址：<https://github.com/xxNull-lsk/minihomemusic/releases>

## 第 1 步：解压并安装

用 SSH 登录 Linux / NAS，或直接在终端进入下载目录：

```bash
tar -xzf minihomemusic-v<版本>-linux-amd64.tar.gz
cd minihomemusic
```

推荐直接运行安装脚本：

```bash
sudo ./install.sh
```

脚本会：

- 把程序安装到 `/opt/minihomemusic`；
- 自动创建配置目录 `conf/` 和音乐目录 `music/`；
- 注册并启动 systemd 服务，之后开机自动运行；
- 生成卸载脚本 `/opt/minihomemusic/uninstall.sh`。

如果你没有 `sudo`，或者想安装到当前用户目录，可以执行：

```bash
./install.sh
```

这样会安装到 `~/minihomemusic`，并创建用户级服务。

### 指定音乐目录

如果音乐已经放在其他磁盘或 NAS 共享目录，例如 `/data/music`：

```bash
sudo ./install.sh --music /data/music
```

也可以同时指定安装目录：

```bash
sudo ./install.sh --dir /srv/minihomemusic --music /data/music
```

更多参数见 [详细安装与卸载指南](install.md)。

### 不使用安装脚本，手动运行

只想先试试看也可以直接运行：

```bash
./minihomemusic -config ./conf/setting.json
```

然后在浏览器打开 `http://服务器IP:8090`。

## 第 2 步：检查服务并打开页面

安装脚本完成后，可以检查服务状态：

```bash
sudo systemctl status minihomemusic
```

在服务器本机浏览器打开：

**<http://localhost:8090>**

如果服务器没有图形界面，用同一局域网内的电脑或手机打开：

```text
http://服务器局域网IP:8090
```

例如服务器 IP 是 `192.168.1.30`，就打开 `http://192.168.1.30:8090`。

如果打不开，先检查防火墙是否放行 8090 端口：

```bash
# Ubuntu / Debian（ufw）
sudo ufw allow 8090/tcp

# CentOS / Rocky / Fedora（firewalld）
sudo firewall-cmd --add-port=8090/tcp --permanent
sudo firewall-cmd --reload
```

## 第 3 步：第一次打开页面

1. 首次访问需要在局域网内创建管理员账号（用户名 2-32 个字符，密码至少 8 位）。不能直接从公网完成首次初始化。
2. 登录后按引导用米家 App 扫码绑定小爱音箱；也可以点击「暂不绑定，先进入小家音乐台」。
3. 在「系统设置 → 本地曲库」确认音乐目录，把音乐复制进去后点击「刷新曲库」。

![系统设置](../screenshots/settings.png)

## 第 4 步：添加音乐

把音乐文件放到你设置的音乐目录（默认 `/opt/minihomemusic/music`，如果使用了 `--music` 就是指定目录；普通用户安装默认是 `~/minihomemusic/music`）。

支持 mp3、flac、m4a、wav、ogg、opus、aac；一级子文件夹会自动成为歌单。放好后在网页点击「刷新曲库」。

也可以用「搜索」页面直接在线搜歌、播放或下载。

![在线搜索](../screenshots/search.png)

## 第 5 步：让小爱音箱播放

1. 确认服务器、电脑 / 手机和小爱音箱在同一个局域网。
2. 在网页进入「系统设置 → 播放与访问」，在「主机地址」填写服务器可被音箱访问的地址，例如：

```text
http://192.168.1.30:8090
```

3. 点击右上角「输出」，选择小爱音箱后播放音乐。
4. 如果服务器运行在 Docker 或虚拟机中，请确保 8090 端口已经映射或转发到宿主机局域网地址。

> 不要填写 `localhost`，小爱音箱无法访问服务器本机的 `localhost`。

## 第 6 步：手机遥控

手机连接同一个 Wi-Fi 后，打开 `http://服务器IP:8090`，登录后即可点歌、切歌、调音量、搜索歌曲。

![手机遥控](../screenshots/mobile.png)

## 日常管理

```bash
# 查看状态
sudo systemctl status minihomemusic

# 重启
sudo systemctl restart minihomemusic

# 查看实时日志
journalctl -u minihomemusic -f

# 如果是普通用户安装的用户级服务
systemctl --user status minihomemusic
journalctl --user -u minihomemusic -f
```

如果普通用户安装后希望退出登录时服务继续运行，执行一次：

```bash
loginctl enable-linger "$USER"
```

## 升级与卸载

- **升级**：进入网页「系统设置 → 关于 → 检查更新」一键升级；也可以下载新版本发布包，在解压目录重新执行 `sudo ./install.sh` 覆盖升级，配置、音乐和收藏会保留。
- **卸载**：

```bash
sudo /opt/minihomemusic/uninstall.sh
```

默认只删除程序和服务，保留 `conf/` 和音乐目录。确认要同时删除配置和音乐时加 `--purge`：

```bash
sudo /opt/minihomemusic/uninstall.sh --purge
```

> `--purge` 会永久删除配置与音乐，执行前请确认路径并做好备份。

## NAS / Docker 用户

- 群晖、威联通等 NAS 可以选择对应 CPU 架构的 `linux-*` 发布包，用 SSH 解压运行；也可以参考 [详细部署指南](deployment.md) 的 Docker 章节。
- Docker 部署需要把音乐和配置目录挂载到容器中，并把 8090 端口映射到宿主机。

## 遇到问题

- 浏览器打不开：确认服务已启动、端口已放行；如果从另一台设备访问，请使用服务器局域网 IP。
- 权限问题：音乐目录需要服务用户可读写；使用 `sudo ./install.sh --music /data/music` 安装时确认音乐文件权限。
- 音箱没声音：检查「主机地址」、局域网连通性和防火墙端口。
- 更多问题见 [常见问题](faq.md)。

## 下一步

- [详细使用指南](usage.md)
- [语音控制与智能家居语音插件](voice-plugins.md)
- [详细部署、安装与升级指南](deployment.md)
- 返回 [项目首页](../README.md)
