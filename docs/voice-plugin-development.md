# MiniHomeMusic 语音插件开发教程

> 这是面向开发者的详细教程。普通用户先看 [语音控制与智能家居语音插件](voice-plugins.md)，快速上手请回到 [文档首页](README.md)。

本文说明如何为 MiniHomeMusic 编写、调试和发布 JavaScript 语音插件。阅读后可以了解插件脚本的结构、匹配规则、执行上下文 `ctx`、配置项、配置操作、动态匹配、安全限制和测试方法。

仓库中的 [`simple-example.js`](../minihomemusic/examples/voice-plugins/simple-example.js) 是一个可以直接安装运行的最简示例，建议先结合本文阅读并测试。

---

## 1. 语音插件是什么

语音插件是一段 CommonJS 风格的 JavaScript 脚本，保存在服务端配置目录：

- 脚本文件：`conf/voice_plugins/<plugin_id>.js`（权限 `0600`）
- 元数据索引：`conf/voice_plugins/voice_plugins.json`（权限 `0600`）
- 单个脚本大小上限：`256 KB`

服务端通过 `goja` 在隔离的 JS 虚拟机中加载并执行脚本。插件不运行在浏览器中，不需要 Node.js；脚本在服务进程内以服务运行用户的权限执行，可以调用受限的宿主能力（执行外部程序、发起 HTTP 请求、读写插件日志）。

语音匹配顺序固定为：

1. 内置语音口令；
2. AI 推荐主题的语音唤醒命令；
3. 已启用的语音插件，按插件安装顺序依次匹配，**第一个匹配且返回非空结果的插件指令生效**；某个插件动态匹配失败、匹配到未知指令、执行失败或返回空结果时不会停止，会继续尝试后续插件，全部失败时返回第一个失败结果。

插件默认处于禁用状态；只有启用的插件参与第 3 步匹配。管理接口和“测试语音指令”可以指定插件 ID 单独执行某个插件（允许测试已禁用插件）。

> 内置的 Home Assistant、NEXHOME 与米家语音插件已经通过 `go:embed` 编译进可执行文件，并在首次启动时自动安装到 `conf/voice_plugins/`（默认未启用）。它们不属于 `examples/voice-plugins/` 示例目录，不需要随发布包额外复制脚本文件。

---

## 2. 第一个插件：simple-example.js

安装测试步骤：

1. 启动 MiniHomeMusic，进入「系统设置 → 语音插件」；
2. 点击新增脚本并粘贴 [`simple-example.js`](../minihomemusic/examples/voice-plugins/simple-example.js) 的内容，或点击“上传插件文件”选择该文件（仅支持 `.js` / `.cjs`）；
3. 点击“详情 / 配置”，在“插件配置”里可以填写“问候语”，点击“保存插件配置”；
4. 回到插件列表启用该插件；
5. 在列表页底部的“测试语音指令”中输入以下内容测试，无需连接小爱音箱：
   - `你好小助手`
   - `打个招呼`
   - `示例前缀 你好`
   - `计算3+5`

插件的基本骨架如下：

```js
module.exports = {
  name: "示例语音插件",
  version: "1.0.0",
  author: "你的名字",
  description: "插件简介",
  timeout_ms: 10000,

  userVariables: [
    { key: "greeting", name: "问候语", hint: "例如：你好呀", type: "text", group: "示例配置" }
  ],

  commands: [
    {
      id: "greet",
      description: "向小助手打招呼",
      match: ["你好小助手", "打个招呼"],
      examples: ["你好小助手"],
      handler(ctx) {
        return (ctx.config.greeting || "你好") + "，我是" + ctx.plugin.name;
      }
    }
  ]
};
```

---

## 3. 脚本结构

脚本通过 `module.exports` 导出一个对象，或者直接导出一个指令数组（数组会被自动包装成 `{ commands: [...] }`）。不能导出函数、空对象或基本类型。

### 3.1 顶层字段

| 字段 | 类型 | 必需 | 说明 |
| --- | --- | --- | --- |
| `name` | string | 否 | 插件名称，未填写时使用文件名（去掉扩展名） |
| `version` | string | 否 | 插件版本号，用于界面展示和插件更新比较；建议始终填写点分数字版本（如 `1.0.0`） |
| `update_check_url` | string | 否 | 用户插件版本检查地址（`http://` 或 `https://`），可返回 JSON 版本清单或最新脚本，见第 10 节 |
| `author` | string | 否 | 作者 |
| `description` | string | 否 | 插件简介 |
| `timeout_ms` | number | 否 | 单次匹配/指令/配置操作超时时间（毫秒），默认 `30000`，范围会被限制在 `100`～`300000` |
| `help` | object | 否 | “配置帮助”页面展示的说明，见下文 |
| `userVariables` | array | 否 | 插件配置项声明（旧字段名 `variables` 也兼容） |
| `configActions` | object | 否 | 供插件详情页调用的配置辅助函数，见下文 |
| `matchQuery` | function | 否 | 动态匹配函数，见下文 |
| `commands` | array / object | 见下文 | 语音指令列表或口令对象 |
| `handler` | function | 见下文 | 未提供 `commands` 时的单指令简写 |

### 3.2 `help` 使用说明

`help` 会展示在插件详情页的“配置帮助”标签页，适合写面向普通用户的使用步骤、常见问题与安全提示：

```js
help: {
  intro: "插件简介，最多约 3000 字",
  sections: [
    {
      title: "首次使用",
      items: ["第一步说明", "第二步说明"]
    },
    {
      title: "常见问题",
      items: "items 也可以写成单个字符串"
    }
  ]
}
```

限制：最多 12 个小节，每节最多 20 条，每条最多 2000 字符（超出会截断并加省略号）；`intro` 最多约 3000 字符。

### 3.3 指令对象的 `matchQuery` 与静态匹配

> 重要：如果脚本声明了顶层 `matchQuery`，所有口令匹配都由 `matchQuery` 负责；它返回 `null` 时视为该插件未命中，**不会**再回退到 `commands` 中声明的静态 `match` / `prefix`。静态字段仍会显示在“语音指令”页面的匹配规则说明中，也方便在其他地方复用，但实际匹配必须写在 `matchQuery` 里。

---

## 4. 语音指令声明

### 4.1 `commands` 为数组

```js
commands: [
  {
    id: "open-light",
    description: "打开客厅灯",
    match: ["打开客厅灯", /^打开(.+)$/],
    prefix: "打开",
    examples: ["打开客厅灯", "打开卧室灯"],
    handler(ctx, match) {
      return "已打开";
    }
  }
]
```

指令对象字段：

| 字段 | 类型 | 必需 | 说明 |
| --- | --- | --- | --- |
| `id` | string | 否 | 指令标识；省略时自动生成 `cmd-1`、`cmd-2`…；重复时会自动追加 `-2`、`-3`… |
| `description` | string | 否 | 指令说明，展示在详情页“语音指令”标签页 |
| `handler` | function | 是 | 执行函数，签名为 `handler(ctx, match)` |
| `match` | string / RegExp / 数组 | 否 | 精确匹配字符串、正则表达式或它们的数组 |
| `prefix` | string / string[] | 否 | 前缀匹配口令（可以是数组）；`ctx.arg` 得到前缀后剩余文本 |
| `examples` | string / string[] | 否 | 可说的示例口令，最多展示 8 条 |

每个指令至少需要 `match` 或 `prefix` 之一（如果通过对象形式定义且 key 本身是口令，则 key 会作为精确匹配口令）。

### 4.2 `commands` 为对象

```js
commands: {
  "打开客厅灯": function (ctx) {
    return "已打开";
  },
  "查询状态": {
    description: "查询设备状态",
    handler(ctx) { return "状态正常"; }
  }
}
```

对象形式的 key 会作为精确匹配口令；value 可以是函数，也可以是带 `handler` 的指令对象（对象里仍可另外声明 `match` / `prefix`）。

### 4.3 顶层 `handler` 简写

当没有声明 `commands` 时，可以使用顶层 `handler` 加 `match` / `prefix` 定义单条指令：

```js
module.exports = {
  name: "单指令插件",
  match: ["测试一下"],
  handler(ctx) { return "收到"; }
};
```

如果同时声明了 `commands`，顶层 `handler` 不会生效。

### 4.4 口令规范化

所有语音文本在匹配前都会调用与内置语音口令相同的规范化逻辑，主要包括：

- 去掉首尾空白及中英文标点，例如 `。！？!?，,.;；:：` 和引号；
- 去掉开头的唤醒词 `小爱同学`、`小爱音箱`；
- 去掉开头的一次礼貌前缀：`请帮我`、`帮我`、`请`、`麻烦`；
- 再去除首尾空白。

例如用户说 `小爱同学，请帮我打开客厅灯。`，规范化后是 `打开客厅灯`。`match` 字符串和 `prefix` 字符串也会用同样规则规范化。

### 4.5 匹配规则细节

匹配单个指令时按 **精确匹配 → 前缀匹配 → 正则匹配** 的顺序尝试；多个指令按 `commands` 声明顺序依次尝试。

- **精确匹配**：规范化后的用户口令与规范化后的字符串完全相等。此时 `ctx.arg` 为空字符串。
- **前缀匹配**：规范化后的用户口令以某个前缀开头且比前缀更长；`ctx.arg` 是去掉前缀并 `trim()` 后的剩余文本。
- **正则匹配**：用正则匹配规范化后的用户口令。Go 侧使用 RE2 正则引擎，仅支持 RE2 语法，不支持 JavaScript 正则中的反向引用、lookbehind 等特性；标志仅 `i`（忽略大小写）、`m`（多行）、`s`（点号匹配换行）有效，`g` / `y` / `u` / `d` / `v` 会被忽略，其他未知标志会导致编译失败。正则匹配结果会作为 handler 的第二个参数传入（格式同 JavaScript `exec` 的结果数组，`match[0]` 是整体匹配，`match[1]`… 是捕获组）。
- **动态匹配**：如果声明了 `matchQuery`，则由它自行判断，规则见第 6 节。

handler 的第二个参数在精确匹配 / 前缀匹配时为 `null`；在正则匹配时为匹配结果数组；在动态匹配 `matchQuery` 返回 `{ match: [...] }` 时为该数组。

### 4.6 处理函数返回值

`handler(ctx, match)` 可以返回：

- 字符串：直接作为语音播报内容；
- `null` / `undefined`：返回默认提示 `语音插件「<插件名>」已执行`；
- 带 `message` 字符串属性的对象：取 `message` 作为播报内容；
- 其他值：会尝试 `JSON.stringify` 后作为播报内容。

抛出异常（`throw new Error("...")`）会被宿主捕获并记录日志，然后继续尝试后续语音插件；如果没有其他插件成功执行，该错误会作为语音插件结果返回。异步函数 / Promise 也受支持，但所有 `ctx` 辅助方法都是同步的；如果 `async` 函数等待真实的异步 I/O 或永远不结束，会得到“异步操作未完成，请使用 ctx 的同步辅助函数”的错误。推荐普通同步函数。

---

## 5. 执行上下文 `ctx`

每次匹配 / 执行都会传入一个 `ctx` 对象：

| 属性 / 方法 | 说明 |
| --- | --- |
| `ctx.rawQuery` | 用户说出的原始语音文本 |
| `ctx.query` | 规范化后的语音文本 |
| `ctx.arg` | 匹配附加参数：前缀匹配时是剩余文本；动态匹配 `matchQuery` 返回对象中的 `arg`；精确匹配为空字符串 |
| `ctx.device` | 触发语音的设备信息：`{ did, device_id, name, hardware }`，字段可能为空字符串 |
| `ctx.plugin` | 当前插件信息：`{ id, name }` |
| `ctx.config` / `ctx.variables` | 已保存的插件配置对象（字符串键值）；声明了 `userVariables` 但未填写的项会提供空字符串 |
| `ctx.log(...args)` | 写入系统日志（带插件 ID/名称），多个参数会用空格拼接，过长会截断 |
| `ctx.exec(program, args?, options?)` | 直接执行外部程序，不经过 Shell |
| `ctx.execShell(command, options?)` | 通过 Shell 执行命令（Unix 使用 `sh -c`，Windows 使用 `cmd /C`） |
| `ctx.http.request(options)` | 发起 HTTP 请求 |
| `ctx.http.get(url, options?)` | GET 快捷方式 |
| `ctx.http.post(url, body?, options?)` | POST 快捷方式 |
| `ctx.mihome.devices()` | 列出当前已登录小米账号下的米家设备 |
| `ctx.mihome.spec(model)` | 读取设备型号对应的 MIoT Spec v2 设备规格 |
| `ctx.mihome.get(did, props)` | 读取 MIoT 设备属性 |
| `ctx.mihome.set(did, props)` | 写入 MIoT 设备属性 |
| `ctx.mihome.action(did, siid, aiid, args?)` | 执行 MIoT 设备动作 |

脚本中还可以使用预置的 `console.log` / `console.info` / `console.warn` / `console.error`，它们等价于写入插件日志。不支持 `require` 或任何 Node.js 模块（调用会抛出错误）；请使用 `ctx.http`、`ctx.exec` 等宿主能力。

### 5.1 外部程序：`ctx.exec` / `ctx.execShell`

```js
const res = ctx.exec("ping", ["-c", "1", "127.0.0.1"], { timeout_ms: 3000 });
// res = { exit_code, stdout, stderr }

const out = ctx.execShell("echo hello && uname -a", {
  timeout_ms: 5000,
  cwd: "/tmp",
  env: { LANG: "C" }
});
```

- `ctx.exec(program, args?, options?)`：`args` 必须是字符串数组；程序名和参数分开传递，不经过 Shell。
- `ctx.execShell(command, options?)`：把完整命令字符串交给 Shell 执行。
- `options` 支持：
  - `timeout_ms`：默认 `15000`，最大 `300000`；超时会抛异常；
  - `cwd`：工作目录；
  - `env`：对象，合并进继承的环境变量（同名覆盖）。
- 返回 `{ exit_code, stdout, stderr }`。**非零退出码不会自动抛异常**，通过 `exit_code` 判断；程序无法启动、超时或取消会抛异常。
- `stdout` 与 `stderr` 各自最多保留 `1 MB`，超出部分会被截断。
- 如果命令可能包含用户输入的参数，优先使用 `ctx.exec` 而不是拼接 `ctx.execShell`，避免命令注入。

### 5.2 HTTP 请求：`ctx.http`

```js
const res = ctx.http.request({
  url: "http://192.168.1.10:8080/api/status",
  method: "GET",
  headers: { Accept: "application/json" },
  timeout_ms: 5000
});

if (!res.ok) {
  throw new Error("请求失败：HTTP " + res.status);
}
const data = JSON.parse(res.body);
```

`ctx.http.request(options)` 支持：

| 字段 | 说明 |
| --- | --- |
| `url` | 必需，完整 URL |
| `method` | HTTP 方法，默认 `GET` |
| `headers` | 请求头对象，键值均为字符串 |
| `json` | 作为 JSON 请求体发送，自动序列化并补充 `Content-Type: application/json`（若未手动设置） |
| `body` | 请求体：字符串会原样发送；对象会按 JSON 序列化并补充 `Content-Type: application/json`（若未手动设置）。`json` 优先于 `body` |
| `timeout_ms` | 超时时间，默认 `15000`，最大 `300000` |
| `max_bytes` | 响应体大小上限，默认且最大约 `4 MB` |

返回对象：`{ status, ok, headers, body }`：

- `status`：HTTP 状态码数字；
- `ok`：`status >= 200 && status < 300` 的布尔值；
- `headers`：响应头对象，同名多值用 `", "` 拼接；
- `body`：响应体字符串。

注意：

- HTTP `4xx` / `5xx` **不会**抛异常，需要自行检查 `res.ok` / `res.status`；
- 网络错误、DNS 失败、连接超时、响应超过 `max_bytes` 会抛异常；
- 默认 `User-Agent` 为 `MiniHomeMusic-VoicePlugin`，未手动设置 `User-Agent` 时使用；`headers` 中的键会覆盖默认值；
- `ctx.http.get(url, options?)` 等价于 `request({ url, method: "GET", ...options })`；
- `ctx.http.post(url, body?, options?)` 等价于 `POST`，`body` 省略时可以不传或用 `options.json` / `options.body` 指定。

### 5.3 米家 MIoT：`ctx.mihome`

`ctx.mihome` 复用 MiniHomeMusic 当前已登录的小米账号（包括米家扫码或 Cookie 登录保存的会话），在服务端完成登录、签名和重试，插件不需要也不应该自行处理账号密码或令牌。插件脚本中拿不到任何 Cookie、serviceToken 或签名。需要已在「系统设置 → 智能音箱」完成小米账号登录；未登录时会抛出可读的中文错误。

所有方法在 JS 侧都是同步的（内部带请求超时），失败时抛出异常：

```js
const devices = ctx.mihome.devices();
// [{ did, name, model, online, local_ip, mac, home_name, room_name }]

const spec = ctx.mihome.spec(devices[0].model);
// MIoT Spec v2：{ type, description, services: [{ iid, type, properties, actions }] }

const results = ctx.mihome.get("设备 did", [
  { siid: 2, piid: 1 },
  { siid: 2, piid: 2 }
]);
// [{ did, siid, piid, code, value }]，code === 0 表示成功

const setResults = ctx.mihome.set("设备 did", [
  { siid: 2, piid: 1, value: true },
  { siid: 2, piid: 2, value: 60 }
]);
// [{ did, siid, piid, code }]，code === 0 表示成功

ctx.mihome.action("设备 did", 2, 1, ["参数1"]);
```

| 方法 | 说明 |
| --- | --- |
| `ctx.mihome.devices()` | 调用米家云设备列表，返回当前账号下的设备；包含 `did`、名称、型号、在线状态、局域网 IP、MAC 及房间 / 家庭名称（如能获取） |
| `ctx.mihome.spec(model)` | 按设备型号查询 MIoT Spec v2，服务端缓存型号映射与规格；返回对象包含设备类型 `type` 与 `services`，可用于动态推断设备能力 |
| `ctx.mihome.get(did, props)` | 批量读取属性；`props` 为 `{ siid, piid }` 数组，返回数组中的 `code` 是 MIoT 单属性状态码（非 0 不抛异常，由插件自行判断） |
| `ctx.mihome.set(did, props)` | 批量写入属性；`props` 为 `{ siid, piid, value }` 数组，`value` 支持布尔、数字、字符串；`false` / `0` / 空字符串会原样发送。返回每个属性的 `code` |
| `ctx.mihome.action(did, siid, aiid, args?)` | 执行 MIoT 动作；`args` 为可选参数数组；设备返回非 0 状态码或请求失败时抛异常 |

注意事项：

- `props` 默认一次调用最多 1000 项，服务端会自动分批请求米家云；
- `spec` 返回的属性 / 服务 / 设备类型 URN 形如 `urn:miot-spec-v2:property:on:...`，常用标识是冒号分段后的类型名（例如 `on`、`brightness`、`target-temperature`、`motor-control`）；
- `value-list` 中的 `value` 是该属性的真实写入值，`description` / `comment` 用于匹配中文口令；
- 内置的「米家语音控制」插件（`internal/voiceplugins/embedded/mijia.js`）就是基于 `ctx.mihome` 动态读取 MIoT 设备规格，实现灯光、开关、空调、取暖器、热水器、窗帘、风扇、净化器、加湿器、扫地机器人和传感器查询；可以参考它的写法；
- `ctx.mihome` 仅在服务端支持米家桥接时提供；如果没有该属性，脚本应给出明确提示而不是调用报错。

---

## 6. 动态匹配 `matchQuery`

当匹配规则需要依赖插件配置、设备列表或运行时状态时，可以声明顶层 `matchQuery(ctx, normalizedQuery)`。它会在每次实际匹配时调用：

```js
module.exports = {
  name: "动态口令插件",
  userVariables: [
    { key: "wakeWords", name: "唤醒词", hint: "多个用逗号分隔，例如：开灯,亮灯" }
  ],
  commands: [
    {
      id: "turn_on",
      description: "打开设备",
      match: ["打开设备"],
      handler(ctx) { return "已打开：" + ctx.arg; }
    },
    {
      id: "prefix_cmd",
      description: "前缀指令",
      handler(ctx, match) { return "参数：" + ctx.arg; }
    }
  ],
  matchQuery(ctx, query) {
    const words = String(ctx.config.wakeWords || "打开")
      .split(/[,，]/)
      .map((item) => item.trim())
      .filter(Boolean);
    for (let i = 0; i < words.length; i++) {
      const word = words[i];
      if (query.indexOf(word) === 0 && query.length > word.length) {
        return { id: "prefix_cmd", arg: query.slice(word.length).trim(), match: [query, word] };
      }
    }
    if (query === "打开设备") {
      return "turn_on";
    }
    return null;
  }
};
```

返回值规则：

- 返回 `null` / `undefined`：该插件不匹配，继续尝试下一个插件；
- 返回字符串：作为命中的指令 `id`，`ctx.arg` 为空字符串，handler 的第二个参数为 `null`；
- 返回对象：`{ id: "指令ID", arg?: "附加参数", match?: ["正则/动态匹配数组"] }`；`arg` 会写入 `ctx.arg`，`match` 数组会作为 handler 的第二个参数传入；`id` 必须对应 `commands` 中声明的指令 ID，不存在时会报“匹配到未知指令”；
- 抛出异常会被记录日志（包含插件名称）并继续尝试后续语音插件；如果所有插件都失败，该错误会作为匹配失败返回给用户。

> 再强调一次：一旦声明了 `matchQuery`，插件所有口令都必须由它返回，静态 `commands.match` 不会参与实际匹配。`commands` 仍然需要存在，用于提供可执行的 `handler`、指令 ID、描述和示例。

---

## 7. 插件配置项 `userVariables`

在顶层声明 `userVariables`（也兼容旧名 `variables`），插件详情页的“插件配置”标签页会按 `group` 分组渲染输入框并保存到服务端配置中：

```js
userVariables: [
  { key: "baseUrl", name: "网关地址", hint: "例如 192.168.1.10:8080", type: "text", group: "连接配置" },
  { key: "token", name: "访问令牌", hint: "只保存在服务端", type: "password", group: "连接配置" },
  { key: "keywords", name: "关键词", hint: "每行一个", type: "textarea", group: "语音指令" }
]
```

字段：

| 字段 | 说明 |
| --- | --- |
| `key` | 必需，配置键名，最多 128 字符，重复的 key 只会保留第一个 |
| `name` | 显示名称，未填时显示 key |
| `hint` | 输入框占位提示 |
| `type` | `text`、`password`、`textarea`；其他值会被当作 `text` |
| `group` | 分组标签名称，例如“连接配置”“语音指令关键词”；未填时归入“基本配置” |

限制：每个插件最多 64 个配置项。所有配置值都以字符串保存并传入 `ctx.config`（旧别名 `ctx.variables`）。未保存或未声明的值在 JS 中按普通对象属性读取；声明过但未填写的项会得到空字符串。

保存后的配置：

- 保存在 `conf/voice_plugins/voice_plugins.json`（权限 `0600`）；
- 修改插件脚本不会清除已有配置值（按插件 ID 保留）；
- 插件日志文本与返回的错误文本会用已保存的配置值进行脱敏替换，但脚本仍应避免主动把令牌、密码等拼进日志或错误信息；
- `password` 类型仅控制界面输入框掩码，服务端仍会保存明文值供插件读取，请把它视为敏感配置。

---

## 8. 配置操作 `configActions`

`configActions` 是供插件详情页“插件配置”区域调用的辅助函数，例如加载设备列表、测试连接、刷新令牌等：

```js
module.exports = {
  name: "带配置操作的插件",
  userVariables: [
    { key: "baseUrl", name: "服务地址", type: "text", group: "连接配置" }
  ],
  configActions: {
    ping(ctx, params) {
      const res = ctx.http.get(String(ctx.config.baseUrl || "").replace(/\/+$/, "") + "/ping", {
        timeout_ms: 3000
      });
      return { ok: res.ok, status: res.status, echo: params && params.text };
    }
  },
  commands: [
    { match: "测试", handler() { return "好的"; } }
  ]
};
```

约定：

- `configActions` 的每个 key 是操作名（最多 64 字符），value 必须是函数，签名 `action(ctx, params)`；
- `params` 是调用时传入的对象（未传时为空对象）；返回结果会按 JSON 序列化后返回给调用方，因此不要返回无法 JSON 序列化的值（例如循环引用对象、函数、DOM 对象等）；
- 配置操作也复用完整的 `ctx`（`ctx.config`、`ctx.http`、`ctx.exec`、`ctx.log` 等），并且**允许在插件未启用时调用**，方便用户先配置、加载设备、保存别名后再启用插件；
- 配置操作受插件顶层 `timeout_ms` 限制；通过 HTTP 管理接口调用时单次请求还有约 60 秒总超时；
- 执行结果和错误也会写入系统日志，配置值同样会脱敏；
- 成功后可通过 HTTP 接口 `POST /api/voice/plugins/action` 调用，请求体形如 `{ "id": "插件ID", "action": "操作名", "params": {} }`。

### 8.1 特殊操作 `list_devices` 与设备别名 / 设备组 / 情景模式

如果插件声明了名为 `list_devices` 的配置操作，插件详情页的“插件配置”会自动增加“设备与别名”“设备组（N）”“情景模式（N）”三个分组标签：

- “设备与别名”会自动调用 `list_devices` 获取设备列表并展示搜索、刷新按钮和别名输入框；
- 设备组和情景模式由页面以 JSON 形式保存在插件配置的 `groups`、`scenes` 键中；如果需要跨多个插件组合设备组或情景模式，请使用语音插件页面的「跨插件配置」分组（由宿主统一执行，保存在 `voice_plugins/shared.json`）；
- `aliases`、`groups`、`scenes` 不需要声明在 `userVariables` 中，页面保存时会保留这些额外配置键；
- 这三个键不会在普通配置分组里重复展示输入框。

`list_devices(ctx)` 建议返回以下结构的数组（按 `entity_id` 唯一）：

```js
[
  {
    entity_id: "设备唯一标识或地址",
    name: "客厅灯",
    domain: "灯光",          // 可选，界面上显示的设备类型/领域
    state: "开启",           // 可选，界面上显示的状态
    controllable: true       // 可选，是否可控
  }
]
```

页面只强制要求每项包含字符串 `entity_id`，其余字段缺失时会回退为默认值。

别名与设备组的配置格式：

```json
{
  "aliases": { "设备地址A": "客厅主灯", "设备地址B": ["备用灯", "小灯"] },
  "groups": { "客厅灯组": ["设备地址A", "设备地址B"], "全屋组": ["客厅灯组", "设备地址C"] },
  "scenes": { "观影模式": ["关闭客厅所有的灯", "关闭客厅窗帘"] }
}
```

- `aliases` 也兼容旧格式 `{ "别名": "设备标识" }` 或 `{ "别名": ["标识1", "标识2"] }`；
- `groups` 的值可以是字符串数组或逗号分隔字符串；页面解析时也兼容数组形式的 `[{ name, entities }]` 等结构；
- `scenes` 的值是步骤口令字符串数组；页面解析时也兼容数组形式 `[{ name, steps }]`；
- 这些数据结构完全由插件自己解释；如果不需要特殊界面，可以不声明 `list_devices`，就不显示上述额外分组。

---

## 9. 生命周期、状态与缓存

- 保存脚本时，宿主会先编译并校验脚本；校验失败不会写入磁盘，并返回具体编译错误；
- 插件保存/更新后，下一次启动或更新时会重新创建全新的 JS 运行环境；原来的全局变量、缓存对象都会清空；
- 同一插件的多次执行/配置操作会串行进行（插件运行环境有互斥锁），但不同插件之间可以独立运行；
- 插件运行环境中定义的模块级变量（例如缓存对象 `let stateCache = ...`）会在同一运行环境内的多次调用之间保留，可以用于短期缓存；不要假设它跨服务重启或跨插件更新保留；
- 服务端不会自动清理缓存；需要刷新数据时请在脚本中按时间戳或显式“刷新口令”重新请求；
- 插件执行有超时中断机制；长时间阻塞的同步计算或大量串行请求可能触发超时，请合理设置 `timeout_ms`、单次请求超时并在循环中检查数量。

---

## 10. 插件更新

语音插件支持内置插件更新和用户插件更新两种方式。内置插件直接比较程序内嵌版本；用户安装的插件在脚本中声明 `update_check_url` 检查更新，并在插件列表页手动升级。

### 10.1 版本号规则

- 在脚本顶层的 `module.exports` 中填写 `version`，例如 `version: "1.2.0"`。新版本脚本同样必须能读出 `version`。
- 版本号按点分数字逐段比较（例如 `1.10.0` 大于 `1.9.0`），支持 `v` 前缀（`v1.2.0` 与 `1.2.0` 等价），缺少的段按 `0` 处理。
- 支持 `-beta`、`-rc.1` 这类预发布后缀；同一版本号的预发布版低于正式版；`+` 之后的构建信息不参与比较。
- 空字符串、`latest`、日期等无法解析为点分数字的值视为无效版本，低于任何有效版本，因此请始终使用 `1.2.0` 这样的格式。
- 只有新版本号**大于**当前版本号才会提示更新；相同或更低不会提示，也不会自动降级。

### 10.2 用户安装的插件

#### 在脚本中声明 `update_check_url`

在插件脚本 `module.exports` 顶层声明版本检查地址，例如：

```js
module.exports = {
  name: "我的语音插件",
  version: "1.2.0",
  update_check_url: "https://example.com/voice-plugins/my-plugin.json",
  commands: [
    // ...
  ]
};
```

- `update_check_url` 是插件脚本自身的字段，不是界面或接口的外部配置；插件列表、详情页和接口返回的 `update_check_url` 都来自当前已加载脚本的该字段。
- URL 必须以 `http://` 或 `https://` 开头，最长 2048 字符；保存脚本时会校验，格式无效会返回编译错误且不会保存。
- 不需要检查更新时省略该字段即可，插件列表不会显示“检查更新”按钮；内置插件不需要声明该字段。
- 修改或删除脚本中的 `update_check_url` 并保存后立即生效；升级到新版本时以新版本脚本中的 `update_check_url` 为准，因此新版本如需继续支持在线更新，也应在脚本中保留该字段。
- 版本检查 URL 只保存在脚本本身（`conf/voice_plugins/<plugin_id>.js`）中，`voice_plugins.json` 不再保存该字段。

检查更新和下载脚本由服务端发起，单次请求超时约 30 秒，遵循“系统设置 → 在线与网络”的代理设置，请求头使用 `User-Agent: MiniHomeMusic-VoicePlugin`。

#### 版本检查 URL 的响应格式

版本检查 URL 支持两种响应方式。

**方式一：直接返回最新版脚本**

响应体本身就是完整的 CommonJS 语音插件脚本（UTF-8 文本，上限 256 KB），脚本中必须声明新的 `version`。适合直接指向 GitHub Raw、对象存储或静态服务器上的 `.js` / `.cjs` 文件。

**方式二：返回 JSON 版本清单**

响应体为 JSON 对象（建议 `Content-Type: application/json`，上限 1 MB）：

```json
{
  "version": "1.2.0",
  "url": "./my-plugin-1.2.0.js",
  "file_name": "my-plugin.js",
  "notes": "修复了设备离线时的报错"
}
```

清单字段：

| 字段 | 必需 | 说明 |
| --- | --- | --- |
| `version` | 否 | 最新版本号；如果下载/内联的新脚本自身声明了 `version`，以脚本内的版本号为准 |
| `url` / `download_url` / `script_url` | 与 `script` 二选一 | 新版本脚本地址，按 `url` → `download_url` → `script_url` 的顺序取第一个非空值；支持相对地址，会相对版本检查 URL 解析 |
| `script` | 与脚本地址二选一 | 直接内联最新版脚本内容；同时提供时优先使用 `script`，不再下载 `url` |
| `file_name` | 否 | 升级后保存/展示的脚本文件名；省略时若下载地址以 `.js` / `.cjs` 结尾则取其文件名，否则保留原文件名 |
| `notes` / `changelog` | 否 | 更新说明文本，会通过检查结果的 `notes` 字段返回 |

> 新版本脚本会先完整下载并在隔离 JS 运行环境中编译校验，校验通过后才会替换旧脚本；新版本脚本也必须保持可正常加载。

#### 检查与升级流程

- 打开“系统设置 → 语音插件”页面时，前端会对脚本中声明了 `update_check_url` 的用户插件自动检查一次；检查失败会静默忽略，可点击卡片上的“检查更新”手动重试。页面不会持续轮询，需要再次检查时可以刷新页面或调用接口。
- 检查到新版本后，插件卡片会显示“有新版本 vX”标记和“升级”按钮；点击“升级”会重新读取版本清单/脚本并校验安装，成功后提示升级到的版本。
- 用户插件不会自动升级（“自动升级内置语音插件”设置只对内置插件生效），必须点击“升级”或调用升级接口确认。
- 升级会保留插件 ID、已启用/停用状态、所有配置值（包括设备别名 `aliases`、设备组 `groups`、情景模式 `scenes`）和安装时间；更新 `updated_at` 和脚本内容；版本检查地址以新脚本声明的 `update_check_url` 为准。新脚本声明的配置项若没有旧值会按空字符串处理。升级后会重建 JS 运行环境，之前缓存的全局变量会清空，详见第 9 节。
- 检查/下载失败、非 2xx 响应、响应超过大小限制、新脚本无法编译、缺少版本号或版本没有比当前版本更高时，都会返回错误，原插件脚本和配置保持不变。
- 也可以不在脚本中声明 `update_check_url`，直接通过“编辑”或“上传插件文件”替换脚本完成手动更新；仍建议同步递增脚本中的 `version`，便于界面显示和后续启用在线更新。

### 10.3 内置插件更新

- 内置的 Home Assistant、NEXHOME 与米家语音插件编译在程序中，更新检查直接将程序内嵌的插件版本与已安装脚本版本比较，不需要在脚本中声明 `update_check_url`。
- 当程序内嵌版本高于已安装版本时，插件列表会显示“有新版本 vX”和“升级”按钮；手动点击“升级”即可用当前程序内置的新版本替换旧脚本。
- “系统设置 → 语音插件”中的“自动升级内置语音插件”（配置项 `voice_plugin_auto_upgrade`，默认开启）开启时，程序启动以及从关闭切换为开启时，会自动升级所有仍存在于列表中的旧版内置插件；升级同样保留启用状态、配置值（含设备别名、设备组和情景模式）及安装时间。
- 已删除的内置插件不会被自动升级重新创建；需要时请在插件管理页的“可恢复的内置语音插件”区域恢复。若手动把内置插件改成不低于程序内嵌版本，程序不会把它降级。

---

## 11. 日志、错误与脱敏

- `ctx.log(...)` / `console.*` 会写入系统日志（可在“系统设置 → 系统日志”或诊断日志中查看），前缀包含插件 ID/名称；过长消息会被截断（约 2048 字节）。
- 每次插件命中、执行结果、配置操作、保存/启停/删除操作都会写入审计记录；审计记录不包含完整脚本内容和配置值。
- 错误建议写成面向用户的简短中文，例如：

```js
if (!token) {
  throw new Error("请先在插件配置中填写访问令牌");
}
```

宿主会返回 `语音插件「插件名」执行失败：...`，并把错误写入日志。
- 已配置的所有插件变量值都会在插件日志和错误文本中替换为脱敏占位，但配置值如果出现在请求 URL、服务器错误信息等位置也仍应避免直接记录；不要在脚本中把真实密码/令牌通过 `console` 或返回值播报出来。
- 与外部 HTTP 服务通信时建议记录方法、路径、状态码和耗时用于排查，但避免记录 `Authorization`、Cookie、令牌和完整请求签名。

---

## 12. 限制与兼容性

| 项目 | 限制 |
| --- | --- |
| 脚本大小 | 最多 `256 KB` |
| 脚本顶层加载/初始化 | 约 `5 秒` 超时 |
| 插件 `timeout_ms` | 默认 `30000`，最小 `100`，最大 `300000`（毫秒） |
| `ctx.exec` / `ctx.execShell` 默认超时 | `15000`，最大 `300000`（毫秒） |
| `ctx.exec` 输出 | `stdout`、`stderr` 各自最多保留 `1 MB` |
| `ctx.http` 默认超时 | `15000`，最大 `300000`（毫秒） |
| `ctx.http` 响应体 | 默认且最大约 `4 MB` |
| `userVariables` 数量 | 最多 `64` 个，key 最多 128 字符且不重复 |
| `help` 小节/条目 | 最多 12 节、每节最多 20 条，每条最多 2000 字符 |
| 指令 `examples` | 最多 8 条 |
| `configActions` 操作名 | 最多 64 字符 |
| 上传文件类型 | `.js` / `.cjs` |

兼容性：

- 不支持 `require` / `import` / Node.js 模块；不支持 `setTimeout` 等未提供的宿主异步 API；
- `console.*` 与 `ctx.log` 可用；
- 标准 JavaScript 内建对象可用，推荐使用普通 `function` 而不是依赖复杂语法；如果需要异步函数，请确保不等待未完成的真实异步操作；
- 脚本必须是 CommonJS 风格并通过 `module.exports` 导出。

---

## 13. 调试与测试流程

### 13.1 界面操作

1. 打开「系统设置 → 语音插件」；
2. 点击“新增”，填写脚本文件名（可选，默认使用生成的插件 ID）并粘贴/编辑脚本；也可以“上传插件文件”上传 `.js` / `.cjs`；需要在线检查更新时，在脚本顶层声明 `update_check_url`（见第 10 节）；
3. 保存时会立即编译校验，错误会显示在编辑器附近；
4. 进入「详情 / 配置」：
   - “基本信息”查看插件 ID、版本、脚本大小、状态和元数据；
   - “插件配置”填写 `userVariables` 并在有 `list_devices` 时管理设备与别名、设备组、情景模式；
   - “语音指令”查看每条指令的描述、示例口令以及折叠的匹配规则；
   - “配置帮助”查看 `help` 内容；
5. 返回列表启用插件；
6. 在列表页底部“测试语音指令”输入一句话测试匹配与执行结果；测试会按插件 ID 单独调用，即使是禁用状态也可以测试；
7. 在“系统设置 → 系统日志”查看插件通信、步骤和错误日志。

### 13.2 HTTP API 概览

以下接口都需要已登录管理会话，并携带 `X-CSRF-Token`（与其它管理接口一致）；仅用于开发调试或脚本化管理，普通用户建议使用网页界面：

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/voice/plugins` | 列出所有语音插件（含元数据、配置项、配置值、指令列表、更新检查地址等） |
| POST | `/api/voice/plugins/save` | 新建或更新插件，body：`{ "id"?, "file_name"?, "script": "...", "enabled"?: true }`；版本检查地址写在脚本的 `update_check_url` 字段中 |
| POST | `/api/voice/plugins/upload` | 上传 `.js` / `.cjs`；multipart 字段名 `file` |
| POST | `/api/voice/plugins/toggle` | 启用/停用，body：`{ "id", "enabled" }` |
| POST | `/api/voice/plugins/variables` | 保存配置项，body：`{ "id", "variables": { "key": "value" } }` |
| POST | `/api/voice/plugins/action` | 调用 `configActions`，body：`{ "id", "action", "params" }` |
| POST | `/api/voice/plugins/remove` | 删除插件，body：`{ "id" }` |
| POST | `/api/voice/plugins/test` | 测试指令，body：`{ "id"?, "query": "口令" }`；不传 `id` 时按正常启用插件顺序匹配，传 `id` 时只测试该插件（可测已禁用插件） |
| POST | `/api/voice/plugins/check-update` | 检查指定插件更新，body：`{ "id" }`；返回 `{ "plugin_id", "current_version"?, "latest_version"?, "update_available", "builtin"?, "update_check_url"?, "notes"? }`。内置插件比较程序内嵌版本；用户插件请求脚本中声明的 `update_check_url`，未声明返回 400、网络/下载/校验失败返回 502 |
| POST | `/api/voice/plugins/upgrade` | 升级指定插件，body：`{ "id" }`；返回 `{ "plugin": PluginInfo }`。内置插件使用程序内嵌脚本；用户插件重新下载并校验新脚本后替换，保留启用状态和配置值（版本检查地址以新脚本中的 `update_check_url` 为准）。脚本未声明 URL 或已是最新版本返回 400、插件不存在返回 404、检查/下载/编译失败返回 502 |
| POST | `/api/voice/plugins/restore-builtin` | 恢复被删除的内置语音插件，body：`{ "id"? }`；不传 `id` 时恢复全部缺失的内置插件并返回 `{ "plugins": PluginInfo[] }`，传 `id` 时返回 `{ "plugin": PluginInfo }` |

### 13.3 常见问题排查

- **保存时报“缺少可调用的 handler 函数”**：检查 `commands` 中每条指令是否有 `handler`，以及 `match` / `prefix` 是否至少有一个；
- **保存时报正则表达式无法编译**：Go RE2 不支持部分 JS 正则语法，尝试简化正则或改成字符串/前缀匹配；
- **测试时提示“没有匹配该指令”**：检查是否有 `matchQuery` 且它返回 `null`；如果有 `matchQuery`，静态 `match` 不会参与匹配；同时确认启用了插件；
- **命令执行超时**：减少循环中的请求数量或增大 `timeout_ms`，并给 `ctx.http` / `ctx.exec` 设置合理的单次超时；
- **外部命令没有按预期返回**：`ctx.exec` / `ctx.execShell` 对非零退出码不抛异常，请检查 `res.exit_code` 与 `res.stderr`；
- **HTTP 4xx / 5xx 没有抛异常**：`ctx.http` 不会对非 2xx 抛错，请检查 `res.ok` / `res.status` 并处理响应体；
- **日志里看不到敏感值**：这是脱敏机制生效；不要依赖日志输出令牌来调试，改为只记录状态码、是否为空、耗时等信息；
- **插件列表没有“升级”按钮**：确认脚本顶层声明了 `update_check_url`，且版本清单/脚本中的新版本号大于当前脚本的 `version`；用户插件可先点击“检查更新”，自动升级只对内置插件生效；
- **检查更新提示“插件脚本未声明 update_check_url”**：在插件脚本 `module.exports` 顶层添加 `update_check_url` 并保存；
- **保存脚本提示 `update_check_url` 无效**：检查该字段是否为 `http://` 或 `https://` 开头且不超过 2048 字符；
- **检查更新提示最新版脚本无法加载或读取不到版本号**：新脚本需要能通过编译并在顶层声明点分数字格式的 `version`，先在本地通过“编辑”保存验证后再发布。

---

## 14. 安全事项

- 语音插件在服务进程内以运行 MiniHomeMusic 的系统用户权限执行，**等同于管理员 / Shell 权限**：可以执行外部程序、访问本机文件（通过外部命令）和发起网络请求；请只安装可信来源的脚本，不要运行来路不明的插件；
- 保存插件脚本会写入配置目录并设置 `0600` 权限，但插件仍然可以读取服务进程有权限读取的内容；请限制服务器访问权限；
- 脚本中的 `update_check_url` 及其版本清单中指向的脚本会在服务端下载并以相同的插件权限执行；请使用可信的 HTTPS 地址并保护清单与脚本文件，避免更新地址被替换成恶意脚本，也不要把令牌、签名等敏感参数写进 URL；
- 暴露到公网时请使用 HTTPS 反向代理、强账号密码，并保护好管理会话与 `X-CSRF-Token`；
- 处理用户语音输入时，优先使用参数化调用（`ctx.exec` 传入参数数组）而不是拼接 Shell 命令；对外部 HTTP 返回的数据做校验和错误处理；
- 不要在日志、语音返回、错误文本中输出密码、令牌、Cookie、签名或完整二维码链接；
- 不再使用的插件请在界面中删除，或停止服务后删除 `conf/voice_plugins/` 中对应脚本和索引记录。

---

## 15. 打包与分发说明

仓库的 `minihomemusic/examples/voice-plugins/` 目录包含本开发说明和 `simple-example.js`，会随发布包一起打包到 `examples/voice-plugins/`，方便用户解压后直接参考和上传测试。

内置的 Home Assistant / NEXHOME / 米家语音插件源码位于 `minihomemusic/internal/voiceplugins/embedded/`，通过 `go:embed` 编译进主程序，首次启动时自动释放到 `conf/voice_plugins/`（默认未启用），无需也不依赖发布包中的示例脚本。
