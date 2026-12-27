# macOS 入门教程

这是一份最简单的 macOS 上手教程：下载程序、打开网页、添加音乐，再让小爱音箱唱歌。不需要安装 Python、Node.js 或其他运行环境。

![MiniHomeMusic 音乐库](../screenshots/library.png)

## 开始前准备

- 一台 Mac：
  - Apple 芯片（M1 / M2 / M3 / M4 等）选择 `darwin-arm64`；
  - Intel 芯片选择 `darwin-amd64`。
- Mac 和手机 / 小爱音箱连接在同一个 Wi-Fi 或局域网中。
- 只在本机浏览器播放时，可以先跳过小爱音箱绑定。

## 第 1 步：下载并解压

1. 打开发布页：<https://github.com/xxNull-lsk/minihomemusic/releases>
2. 下载对应的 `minihomemusic-v<版本>-darwin-arm64.tar.gz` 或 `darwin-amd64.tar.gz`。
3. 双击压缩包解压，或在「终端」中执行：

```bash
tar -xzf ~/Downloads/minihomemusic-v<版本>-darwin-arm64.tar.gz
cd ~/Downloads/minihomemusic
```

如果系统提示“无法验证开发者”或“已损坏”，在终端执行一次：

```bash
xattr -dr com.apple.quarantine ./minihomemusic
```

## 第 2 步：启动程序

在解压后的 `minihomemusic` 文件夹打开「终端」，执行：

```bash
./minihomemusic -config ./conf/setting.json
```

第一次运行会自动创建配置和音乐目录。保持终端窗口开着，在浏览器打开：

**<http://localhost:8090>**

> 关闭终端窗口或按 `Control + C` 会停止服务。想长期后台运行，请使用下面的「安装为后台服务」。

## 第 3 步：第一次打开页面

1. 第一次打开页面会要求创建管理员账号：填写用户名（2-32 个字符）和至少 8 位密码。
2. 登录后如果还没有绑定小爱音箱，会出现绑定引导：
   - 推荐用米家 App 扫一扫页面上的二维码登录；
   - 也可以点击「暂不绑定，先进入小家音乐台」，先使用本地曲库、在线搜歌和浏览器播放。
3. 在引导页或「系统设置 → 本地曲库」里设置音乐文件夹，默认是程序旁边的 `music` 文件夹。

![系统设置](../screenshots/settings.png)

## 第 4 步：添加音乐

把音乐文件放进 `~/Downloads/minihomemusic/music`（或你在设置里选择的文件夹），回到网页点击「刷新曲库」。支持 mp3、flac、m4a、wav、ogg、opus、aac；`music` 下的一级子文件夹会自动成为歌单。

也可以在「搜索」页面直接搜索在线歌曲并播放或下载。

![在线搜索](../screenshots/search.png)

## 第 5 步：让小爱音箱播放

1. 在 Mac 的「系统设置 → 网络 / Wi-Fi」中查看本机 IP 地址，例如 `192.168.1.20`（也可以在终端输入 `ipconfig getifaddr en0` 查看）。
2. 在网页进入「系统设置 → 播放与访问」，在「主机地址」填写：

```text
http://192.168.1.20:8090
```

3. 点击右上角「输出」，选择小爱音箱后播放音乐。
4. 如果开启了 macOS 防火墙，请允许 `minihomemusic` 接受传入连接。

> 不要填写 `localhost`，小爱音箱无法通过 `localhost` 访问你的 Mac。

## 第 6 步：用手机当遥控器

1. 确认手机和 Mac 连接同一个 Wi-Fi。
2. 手机浏览器打开 `http://Mac的IP地址:8090`，例如 `http://192.168.1.20:8090`。
3. 登录后即可在手机上点歌、切歌、调音量和搜索。

![手机遥控](../screenshots/mobile.png)

## 设置后台常驻（可选）

在解压后的 `minihomemusic` 目录执行安装脚本：

```bash
./install.sh
```

普通用户运行会安装到 `~/minihomemusic`，并创建用户级后台服务，不需要 `sudo`。常用管理命令：

```bash
# 查看服务状态
launchctl list | grep com.minihomemusic

# 查看日志
tail -f ~/minihomemusic/minihomemusic.log
```

安装完成后打开 <http://localhost:8090>，后续使用与直接运行相同。

## 升级与卸载

- **升级**：进入网页「系统设置 → 关于 → 检查更新」一键升级；也可以下载新版本发布包，保留 `conf` 和 `music` 后重新运行 `./install.sh` 覆盖升级。
- **卸载**：执行安装目录中的卸载脚本：

```bash
~/minihomemusic/uninstall.sh
```

默认会保留配置和音乐目录；要同时删除配置和音乐时可加 `--purge`，执行前请确认路径。

## 遇到问题

- 页面打不开：确认终端窗口还在运行，或后台服务已启动。
- 手机打不开：确认同一 Wi-Fi、防火墙已允许连接，并使用 Mac 的局域网 IP。
- 音箱没声音：检查「主机地址」是否填写正确，以及右上角输出是否选择了小爱音箱。
- 更多问题见 [常见问题](faq.md)。

## 下一步

- [详细使用指南](usage.md)
- [语音控制与智能家居语音插件](voice-plugins.md)
- [详细部署、安装与升级指南](deployment.md)
- 返回 [项目首页](../README.md)
