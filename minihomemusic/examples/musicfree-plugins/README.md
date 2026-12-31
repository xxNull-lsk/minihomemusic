# flac.music.hi.cn MusicFree 下载插件

本目录的 `flac-music-hi-cn.js` 是针对 `https://flac.music.hi.cn/` 编写的 MusicFree 兼容插件，可在 MiniHomeMusic 的「系统设置 → 下载插件」中上传 `.js` 文件安装，或直接粘贴脚本 URL 安装。

## 站点分析摘要

该站是一个 React 单页应用，核心是 PHP JSON 接口：

```http
POST https://flac.music.hi.cn/ajax.php?act=<action>
Content-Type: application/x-www-form-urlencoded;charset=UTF-8
```

统一响应：

```json
{"code":0,"msg":"ok","data":{}}
```

主要动作：

| `act` | 作用 | 关键参数 |
|---|---|---|
| `search` | 搜索歌曲 | `platform=kuwo&keyword=&page=&size=`；包装源为 `platform=myhkw&type=kw` |
| `song` | 按酷我 ID 查询单曲详情并刷新签名 | `platform=kuwo&id=` |
| `getUrl` | 解析可播放/下载直链 | `platform=kuwo&songid=&format=&bitrate=&time=&sign=` |
| `getLyric` | 返回 LRC 歌词文本 | `platform=kuwo&songid=&time=&sign=` |
| `album` / `playlist` | 专辑 / 歌单详情 | `platform=kuwo&id=` |

下载链路：

1. `search` 返回歌曲元数据、`minfo` 音质列表，以及有时效的 `time` / `sign`；
2. 点击音质时携 `format` / `bitrate` / `time` / `sign` 请求 `getUrl`；
3. `getUrl` 返回酷我或网易 CDN 直链（酷我直链通常提供 FLAC 无损、320K MP3、128K MP3）；
4. 直链支持 Range，请求头无额外 Cookie / Referer 要求；链接带时间令牌，应即时解析使用。

注意点：

- 站点无登录、无强制 Cookie；`time` / `sign` 由接口签发，过期后返回 `code=-2`，需要重新查单曲详情刷新。
- `platform=myhkw` 包装源的 `getUrl` 对部分歌曲只返回十几秒的试听 AAC 片段；本插件只把包装源当作搜索补全，拿到 `myhkw:kw:<id>` 后重新查酷我详情并使用酷我直链，避免把试听片段当成完整歌曲下载。
- `quark` 源只返回夸克网盘分享链接，不能直接播放或下载，本插件未接入。
- 站点在网页端多次点击下载后会弹出快手扫码 / 口令验证；本插件不自动化该验证流程，只使用公开接口并保持低请求频率。
- 该站聚合的音频多来自第三方商业曲库，使用时请遵守当地版权法律及站点条款，仅用于你有权访问的内容。

## 插件能力

- `search`：酷我搜索；无结果时（`source=auto`）用包装源补搜；支持 `page` 分页，默认每页 24 首，可用第 4 个参数 `limit` 指定每页数量（上限 50）。
- `getMediaSource`：按 `quality` 变量选择音质并解析直链；失败时自动刷新签名并重试，FLAC 失败时回退到较低音质。
- `getMusicInfo`：歌曲字段缺失（例如重启后只有 ID）时重新查询酷我详情。
- `getLyric`：获取 LRC 歌词。
- 5 分钟搜索缓存，减少重复请求。

## 配置项

在插件卡片的变量表单中填写：

| 变量 | 默认 | 说明 |
|---|---|---|
| `source` | `auto` | `auto`：酷我优先，无结果用包装源补搜并转酷我直链；`kuwo`：仅酷我；`myhkw`：仅包装源搜索，取链仍转酷我直链 |
| `quality` | `best` | `best`：无损优先（FLAC → 320K → 128K）；`mp3`：320K 优先；`low`：128K 优先 |

MiniHomeMusic 在播放和下载时都会以 `standard` 调用取链，因此插件不依赖宿主传入的音质，而是按上述 `quality` 变量选择。

## 安装与验证

1. 在 MiniHomeMusic 的「系统设置 → 下载插件」上传 `flac-music-hi-cn.js`，或复制到配置目录下的 `plugins/` 后重启。
2. 搜索「晴天」或「hello」，在结果中播放或点击下载。
3. 默认应解析到 `flac-2000`，下载文件为 `.flac` 且以 `fLaC` 开头；将 `quality` 改为 `mp3` 应解析到 `mp3-320`。

仓库内的离线元数据测试：

```bash
cd minihomemusic
go test ./internal/plugins -run TestFlacMusicHiCnExamplePlugin -v
```
