# Windows 入门教程

这是一份最简单的 Windows 上手教程：下载程序、打开网页、添加音乐，再让小爱音箱唱歌。整个过程不需要安装 Python、Node.js 或其他运行环境。

![MiniHomeMusic 音乐库](../screenshots/library.png)

## 开始前准备

- 一台 Windows 10 / 11 电脑（大部分电脑选择 `windows-amd64`，ARM 设备选择 `windows-arm64`）。
- 电脑和手机 / 小爱音箱连接在同一个 Wi-Fi 或局域网中。
- 如果只在本机浏览器播放音乐，可以先跳过小爱音箱绑定。

## 第 1 步：下载并解压

1. 打开发布页：<https://github.com/xxNull-lsk/minihomemusic/releases>
2. 下载 `minihomemusic-v<版本>-windows-amd64.zip`（普通 Intel / AMD 电脑）。
3. 右键压缩包选择「全部解压缩」，放到一个自己可以读写的文件夹，例如：

```text
D:\MiniHomeMusic
```

解压后应该能看到 `minihomemusic` 文件夹，里面有 `minihomemusic.exe`、`conf`、`music`、`deploy` 等文件。

> 不建议直接放在需要管理员权限的 `C:\Program Files` 目录，网页一键升级时可能没有写入权限。

## 第 2 步：启动程序

1. 打开解压后的 `minihomemusic` 文件夹。
2. 在文件夹上方的地址栏输入 `powershell` 并按回车，会打开 PowerShell 窗口。
3. 输入下面的命令并回车：

```powershell
.\minihomemusic.exe -config .\conf\setting.json
```

4. 第一次运行会自动创建配置和音乐目录。如果 Windows 防火墙询问是否允许访问网络，请勾选「专用网络」并点击「允许访问」。
5. 保持这个窗口开着，打开浏览器访问：

**<http://localhost:8090>**

> 关闭 PowerShell 窗口或按 `Ctrl + C` 会停止 MiniHomeMusic。想让它后台常驻，请看下面的「设置开机自动启动」。

## 第 3 步：第一次打开页面

1. 第一次打开页面会要求创建管理员账号：填写用户名（2-32 个字符）和至少 8 位密码。
2. 登录后如果还没有绑定小爱音箱，会出现绑定引导：
   - 推荐使用手机米家 App 右上角的「扫一扫」，扫描页面二维码登录；
   - 暂时不想绑定可以点击页面底部「暂不绑定，先进入小家音乐台」，本地和在线播放仍可正常使用；
   - 以后可以在「系统设置 → 智能音箱」里重新扫码绑定。
3. 在引导页或「系统设置 → 本地曲库」里设置音乐文件夹。默认是程序旁边的 `music` 文件夹。

![系统设置](../screenshots/settings.png)

## 第 4 步：添加音乐

把电脑里的音乐文件复制到 `D:\MiniHomeMusic\minihomemusic\music` 文件夹（支持 mp3、flac、m4a、wav、ogg、opus、aac）。

回到网页，点击「刷新曲库」，音乐就会出现在左侧列表里。`music` 里的一级子文件夹会自动变成歌单，例如 `music/轻音乐/` 会显示为「轻音乐」歌单。

也可以只使用在线搜索：在「搜索」页面搜索歌曲，直接播放或下载到音乐目录。

![在线搜索](../screenshots/search.png)

## 第 5 步：让小爱音箱播放

1. 确认电脑和小爱音箱在同一个局域网。
2. 在电脑上查看本机局域网地址：打开 PowerShell 输入 `ipconfig`，找到当前网络连接的「IPv4 地址」，例如 `192.168.1.10`。
3. 回到网页，进入「系统设置 → 播放与访问」，在「主机地址」填写：

```text
http://192.168.1.10:8090
```

4. 点击页面右上角的「输出」，选择你的小爱音箱，然后播放歌曲即可。

> 不要填写 `localhost`，因为小爱音箱无法通过 `localhost` 访问你的电脑。如果音箱没声音，先检查主机地址和防火墙。

## 第 6 步：用手机当遥控器

1. 确认手机连的是同一个 Wi-Fi。
2. 在手机浏览器打开 `http://电脑的IPv4地址:8090`，例如 `http://192.168.1.10:8090`。
3. 登录后就可以在手机上点歌、切歌、调音量和搜索歌曲。

![手机遥控](../screenshots/mobile.png)

## 设置开机自动启动（可选）

如果希望登录 Windows 后自动启动 MiniHomeMusic，可以在解压后的 `minihomemusic` 文件夹打开管理员 PowerShell，执行：

```powershell
powershell -ExecutionPolicy Bypass -File .\deploy\install-windows-task.ps1
```

它会创建一个名为 `MiniHomeMusic` 的计划任务。常用管理命令：

```powershell
# 立即启动
Start-ScheduledTask -TaskName "MiniHomeMusic"

# 停止
Stop-ScheduledTask -TaskName "MiniHomeMusic"

# 删除自动启动
Unregister-ScheduledTask -TaskName "MiniHomeMusic" -Confirm:$false
```

## 升级与卸载

- **升级**：进入网页「系统设置 → 关于 → 检查更新」，按提示一键升级；也可以下载新版本 zip，保留原来的 `conf` 和 `music` 文件夹，用新程序替换旧程序。
- **卸载**：先停止程序（关闭窗口或删除计划任务），再删除程序文件夹；删除前确认音乐是否需要备份。

## 遇到问题

- 页面打不开：确认 PowerShell 窗口还在运行，没有关闭。
- 手机打不开：确认手机和电脑同一 Wi-Fi，Windows 防火墙允许专用网络访问，且访问的是电脑的局域网 IP。
- 音箱没声音：检查「系统设置 → 播放与访问 → 主机地址」和右上角的输出设备。
- 更多问题见 [常见问题](faq.md)。

## 下一步

- [详细使用指南](usage.md)
- [语音控制与智能家居语音插件](voice-plugins.md)
- [详细部署、安装与升级指南](deployment.md)
- 返回 [项目首页](../README.md)
