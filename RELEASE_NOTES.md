# Release Notes

## 首次发布 · 2026-12-20

MiniHomeMusic（小家音乐台）首个版本上线：一个可执行文件，内置 Web 界面，把本地音乐库、在线搜歌和小爱音箱控制装进你的电脑或 NAS。

### 本次发布包含

- 本地曲库与文件夹歌单，支持收藏、最近添加和歌单管理
- 内置网易云搜索、MusicFree 插件与歌曲下载
- 米家扫码登录小爱音箱，支持语音点歌和播放控制
- 语音插件：在「系统设置 → 语音插件」中通过 JS 脚本扩展自定义语音指令，支持精确 / 正则 / 前缀匹配、调用外部程序与网络接口、启停删除和口令测试，脚本保存在配置目录 `voice_plugins/` 下
- AI 自动选歌与多主题智能推荐
- Web 访问账号与安全：首次在局域网创建管理员账号，内置会话 Cookie、CSRF 校验与登录限流；「系统设置 → 账号与安全」可修改账号密码、管理活跃会话与退出全部设备；登录后可从公网使用网页功能，小爱音箱设备接口与音箱控制在设计上仍仅限局域网
- 桌面 / 手机自适应界面，支持浏览器与音箱切换播放
- 支持 Linux、macOS、Windows 及 Linux ARM 发布包
- 许可证调整为 MIT + NO CLAUDE License（MITNC-1.0，source-available），详见 `LICENSE`

### 开始使用

- Linux / macOS：解压 `.tar.gz` 后运行 `sudo ./install.sh`
- Windows：解压 `.zip` 后运行 `minihomemusic.exe`
- 启动后访问 <http://localhost:8090>
- 首次打开需在局域网内创建管理员账号（用户名 2-32 个字符，密码至少 8 位），再按引导绑定小米账号或先进入使用
- 公网访问请使用 HTTPS 反向代理或 VPN，并让反向代理转发真实客户端 IP 与协议头（`X-Forwarded-For` / `X-Real-IP`、`X-Forwarded-Proto`）

部署与卸载详见 [install.md](install.md)。
