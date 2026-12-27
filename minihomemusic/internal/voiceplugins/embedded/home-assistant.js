// Home Assistant 语音控制插件（MiniHomeMusic 语音插件示例）
//
// 使用步骤：
// 1. 在 Home Assistant 中：个人资料 → 安全 → 长期访问令牌，创建一个令牌。
// 2. MiniHomeMusic 已默认内置本插件（首次启动自动安装，默认未启用）。进入
//    「系统设置 → 语音插件」找到「Home Assistant 语音控制」，打开“详情 / 配置”页面填写
//    “Home Assistant 地址”和“长期访问令牌”并保存；保存后可在“设备列表”中点击“刷新设备列表”
//    加载设备，并直接在设备列表中给设备起别名后点击“保存别名”，最后在列表页启用插件。
//    也可以把本脚本单独上传为新的语音插件使用。
// 3. 在同一页面的“测试语音指令”里输入“打开客厅灯”测试，无需小爱音箱。
//
// 支持的口令示例：
//   打开客厅灯 / 关闭客厅灯 / 开客厅灯 / 关客厅灯
//   打开客厅灯组 / 关闭客厅灯组（多个设备组成的设备组）
//   关闭餐厅所有的灯 / 打开餐厅所有的灯 / 关闭所有灯（按房间或全屋批量控制）
//   把客厅灯亮度调到 50% / 客厅灯亮度百分之五十
//   把主卧空调调到 26 度 / 主卧空调温度设为 26
//   查询客厅灯状态 / 客厅灯怎么样了 / 客厅温度多少
//   家里有哪些设备 / 刷新智能家居设备
//
// 配置通过语音插件的 userVariables / ctx.config 保存；如果直接编辑本脚本，也可以修改下方
// DEFAULTS 作为没有填写配置项时的默认值。令牌保存在服务端 conf/voice_plugins/ 下（权限 0600），
// 插件不会在日志中输出令牌，请勿分享包含真实令牌的脚本。

const DEFAULTS = {
  // Home Assistant 地址，例如局域网地址 http://192.168.1.10:8123 或带域名的 HTTPS 地址
  baseUrl: "http://homeassistant.local:8123",
  // 长期访问令牌（Long-Lived Access Token），建议在界面配置项中填写
  token: "",
  // 设备别名由详情页面的“设备列表 / 保存别名”写入，格式 {"entity_id": "别名"}，
  // 例如 {"light.living_room":"客厅灯"}；也兼容旧格式 {"别名": "entity_id"} 或数组
  aliases: "",
  // 设备组由详情页面的“设备组 / 保存设备组”写入，格式 {"设备组名称": ["entity_id1", "entity_id2"]}，
  // 例如 {"客厅灯组": ["light.living_room", "light.living_strip"]}
  groups: "",
  // 情景模式由详情页面的“情景模式 / 保存情景模式”写入，格式 {"情景名称": ["步骤口令1", "步骤口令2"]}，
  // 例如 {"观影模式": ["关闭客厅的所有窗帘", "关闭客厅所有灯光", "关闭餐厅所有灯光"]}
  scenes: "",
  // 设备访问控制：mode 为空表示不限制（默认允许所有设备），可选 "whitelist" 或 "blacklist"；
  // list 为 JSON 数组（也兼容逗号分隔），保存允许/禁止通过语音指令操作的 entity_id。
  deviceAccessMode: "",
  deviceAccessList: "",
  // 可在界面“语音指令关键词”中修改的默认口令关键词（用逗号分隔）
  onWords: "打开,开启,启动,开",
  offWords: "关闭,关掉,关上,停用,关",
  setWords: "调到,调成,调节到,设置为,设为",
  queryWords: "查询,查看,看看,检查",
  refreshCommands: "刷新智能家居,刷新智能家居设备,刷新HomeAssistant,刷新HomeAssistant设备,刷新HA设备",
  deviceListCommands: "家里有哪些设备,智能家居设备,智能家居设备列表,查看智能家居设备,查看家里设备",
  // 设备列表缓存时间（毫秒）；语音控制前会按需读取一次 /api/states
  cache_ttl_ms: 30000,
  // 单次 Home Assistant HTTP 请求超时（毫秒）
  http_timeout_ms: 10000
};

const CONTROL_DOMAINS = {
  light: true,
  switch: true,
  fan: true,
  cover: true,
  climate: true,
  media_player: true,
  humidifier: true,
  vacuum: true,
  lock: true,
  scene: true,
  script: true,
  automation: true,
  input_boolean: true,
  button: true,
  number: true,
  select: true,
  siren: true,
  water_heater: true,
  valve: true,
  lawn_mower: true,
  group: true
};

// 按房间批量控制时识别的设备类别（“关闭餐厅所有的灯”“打开所有空调”等）。
// "__controllable__" 表示所有可控设备。
const CATEGORY_DOMAINS = {
  "灯光": ["light"],
  "电灯": ["light"],
  "照明": ["light"],
  "灯饰": ["light"],
  "灯": ["light"],
  "空调": ["climate"],
  "温控": ["climate", "water_heater"],
  "热水器": ["water_heater"],
  "窗帘": ["cover"],
  "门窗": ["cover"],
  "插座": ["switch"],
  "开关": ["switch"],
  "电扇": ["fan"],
  "风扇": ["fan"],
  "加湿器": ["humidifier"],
  "扫地机器人": ["vacuum"],
  "扫地机": ["vacuum"],
  "门锁": ["lock"],
  "智能设备": ["__controllable__"],
  "电器": ["__controllable__"],
  "设备": ["__controllable__"]
};

// 这些房间说法表示“整个家”，不做房间过滤。
const GLOBAL_ROOM_WORDS = {
  "家里": true,
  "家中": true,
  "家": true,
  "全屋": true,
  "全家": true,
  "整屋": true,
  "整个家": true,
  "屋里": true
};

// 智能灯设备常常同时暴露很多设置项 / 模式开关（如“凌动开关”“助眠模式”
// “设置默认灯光”），批量控制“所有的灯”时不应把这些配置实体当成真实灯具；
// 普通名称带“灯”的 switch（如“餐厅灯开关”）仍然按灯处理。
const AUXILIARY_LIGHT_LABEL = /(?:设置|配置|参数|模式|延时|延迟|定时|默认|凌动|唤醒|助眠|记忆|校准|重置|复位|情景|场景|指示|夜灯开关|联动)/;

const STATE_LABELS = {
  on: "开启",
  off: "关闭",
  open: "打开",
  closed: "关闭",
  opening: "正在打开",
  closing: "正在关闭",
  locked: "已上锁",
  unlocked: "未上锁",
  unavailable: "不可用",
  unknown: "未知",
  playing: "正在播放",
  paused: "已暂停",
  idle: "空闲",
  standby: "待机",
  home: "在家",
  not_home: "离家",
  heating: "正在制热",
  cooling: "正在制冷",
  drying: "正在除湿",
  fan_only: "送风",
  auto: "自动",
  heat: "制热",
  cool: "制冷",
  heat_cool: "自动",
  docked: "已回充",
  charging: "充电中",
  cleaning: "清扫中",
  returning: "回充中"
};

const CN_DIGITS = {
  "零": 0,
  "〇": 0,
  "一": 1,
  "二": 2,
  "两": 2,
  "三": 3,
  "四": 4,
  "五": 5,
  "六": 6,
  "七": 7,
  "八": 8,
  "九": 9
};

let stateCache = {
  at: 0,
  base: "",
  states: null
};

function configString(ctx, key, fallback) {
  const cfg = ctx && ctx.config ? ctx.config : {};
  const value = cfg[key];
  if (value !== undefined && value !== null && String(value).trim() !== "") {
    return String(value).trim();
  }
  return fallback;
}

let aliasCache = { raw: null, parsed: {} };

function configuredAliases(ctx) {
  const raw = configString(ctx, "aliases", DEFAULTS.aliases);
  if (raw === aliasCache.raw) {
    return aliasCache.parsed;
  }
  let parsed = {};
  if (raw) {
    let data;
    try {
      data = JSON.parse(raw);
    } catch (_) {
      throw new Error("设备别名配置不是有效 JSON，请重新在设备列表中保存别名");
    }
    if (!data || typeof data !== "object" || Array.isArray(data)) {
      throw new Error("设备别名配置必须是 JSON 对象，例如 {\"客厅灯\":\"light.living_room\"}");
    }
    parsed = data;
  }
  aliasCache = { raw: raw, parsed: parsed };
  return parsed;
}

let accessRuleCache = { modeRaw: null, listRaw: null, rule: null };

function configuredAccessRule(ctx) {
  const modeRaw = configString(ctx, "deviceAccessMode", "").toLowerCase();
  const listRaw = configString(ctx, "deviceAccessList", "");
  if (
    accessRuleCache.rule &&
    accessRuleCache.modeRaw === modeRaw &&
    accessRuleCache.listRaw === listRaw
  ) {
    return accessRuleCache.rule;
  }
  let mode = "all";
  if (modeRaw === "whitelist" || modeRaw === "allowlist" || modeRaw === "allow") {
    mode = "whitelist";
  } else if (modeRaw === "blacklist" || modeRaw === "denylist" || modeRaw === "deny") {
    mode = "blacklist";
  }
  const ids = {};
  if (mode !== "all" && listRaw) {
    let items = null;
    try {
      const parsed = JSON.parse(listRaw);
      if (Array.isArray(parsed)) {
        items = parsed;
      }
    } catch (_) {
      items = null;
    }
    if (!items) {
      items = listRaw.split(/[,，、\n]/);
    }
    for (let i = 0; i < items.length; i++) {
      const id = String(items[i] === undefined || items[i] === null ? "" : items[i]).trim();
      if (id) {
        ids[id] = true;
      }
    }
  }
  const rule = { mode: mode, ids: ids };
  accessRuleCache = { modeRaw: modeRaw, listRaw: listRaw, rule: rule };
  return rule;
}

function isDeviceAccessAllowed(ctx, entityId) {
  const rule = configuredAccessRule(ctx);
  if (rule.mode === "all") {
    return true;
  }
  const id = String(entityId === undefined || entityId === null ? "" : entityId).trim();
  if (!id) {
    return false;
  }
  if (rule.mode === "whitelist") {
    return Boolean(rule.ids[id]);
  }
  return !rule.ids[id];
}

function filterAccessibleList(ctx, list) {
  const rule = configuredAccessRule(ctx);
  if (rule.mode === "all" || !Array.isArray(list)) {
    return list;
  }
  const out = [];
  for (let i = 0; i < list.length; i++) {
    const item = list[i];
    if (item && isDeviceAccessAllowed(ctx, item.entity_id)) {
      out.push(item);
    }
  }
  return out;
}

let groupCache = { raw: null, parsed: [] };

function configuredGroups(ctx) {
  const raw = configString(ctx, "groups", DEFAULTS.groups);
  if (raw === groupCache.raw) {
    return groupCache.parsed;
  }
  const groups = [];
  if (raw) {
    let data;
    try {
      data = JSON.parse(raw);
    } catch (_) {
      throw new Error("设备组配置不是有效 JSON，请重新在设备组中保存");
    }
    const indexByName = {};
    const addGroup = function (name, rawTargets) {
      const label = String(name === undefined || name === null ? "" : name).trim();
      const key = normalizeName(label);
      if (!key) {
        return;
      }
      let source = rawTargets;
      if (source && typeof source === "object" && !Array.isArray(source)) {
        source = source.entities || source.members || source.devices || source.targets;
      }
      if (typeof source === "string") {
        source = source.split(/[,，、\n]/);
      }
      if (!Array.isArray(source)) {
        return;
      }
      const targets = [];
      const seenTargets = {};
      for (let i = 0; i < source.length; i++) {
        const ref = String(source[i] === undefined || source[i] === null ? "" : source[i]).trim();
        if (!ref || seenTargets[ref]) {
          continue;
        }
        seenTargets[ref] = true;
        targets.push(ref);
      }
      if (targets.length === 0) {
        return;
      }
      if (Object.prototype.hasOwnProperty.call(indexByName, key)) {
        const existing = groups[indexByName[key]];
        for (let i = 0; i < targets.length; i++) {
          if (existing.targets.indexOf(targets[i]) < 0) {
            existing.targets.push(targets[i]);
          }
        }
        return;
      }
      indexByName[key] = groups.length;
      groups.push({ name: label, targets: targets });
    };

    if (Array.isArray(data)) {
      for (let i = 0; i < data.length; i++) {
        const item = data[i];
        if (!item || typeof item !== "object") {
          continue;
        }
        addGroup(item.name || item.group || item.id, item);
      }
    } else if (data && typeof data === "object") {
      const keys = Object.keys(data);
      for (let i = 0; i < keys.length; i++) {
        addGroup(keys[i], data[keys[i]]);
      }
    } else {
      throw new Error("设备组配置必须是 JSON 对象，例如 {\"客厅灯组\":[\"light.a\",\"light.b\"]}");
    }
  }
  groupCache = { raw: raw, parsed: groups };
  return groups;
}

function groupTargetsFor(ctx, cleanName) {
  const q = normalizeName(cleanName);
  if (!q) {
    return null;
  }
  const groups = configuredGroups(ctx);
  for (let i = 0; i < groups.length; i++) {
    if (normalizeName(groups[i].name) === q) {
      return groups[i].targets;
    }
  }
  return null;
}

let sceneCache = { raw: null, parsed: [] };

function configuredScenes(ctx) {
  const raw = configString(ctx, "scenes", DEFAULTS.scenes);
  if (raw === sceneCache.raw) {
    return sceneCache.parsed;
  }
  const scenes = [];
  if (raw) {
    let data;
    try {
      data = JSON.parse(raw);
    } catch (_) {
      throw new Error("情景模式配置不是有效 JSON，请重新在情景模式中保存");
    }
    const indexByName = {};
    const addScene = function (name, rawSteps) {
      const label = String(name === undefined || name === null ? "" : name).trim();
      const key = normalizeName(label);
      if (!key) {
        return;
      }
      let source = rawSteps;
      if (source && typeof source === "object" && !Array.isArray(source)) {
        source = source.steps || source.commands || source.actions;
      }
      if (typeof source === "string") {
        source = source.split(/\n/);
      }
      if (!Array.isArray(source)) {
        return;
      }
      const steps = [];
      for (let i = 0; i < source.length; i++) {
        const step = String(source[i] === undefined || source[i] === null ? "" : source[i]).trim();
        if (step) {
          steps.push(step);
        }
      }
      if (steps.length === 0) {
        return;
      }
      if (Object.prototype.hasOwnProperty.call(indexByName, key)) {
        const existing = scenes[indexByName[key]];
        for (let i = 0; i < steps.length; i++) {
          existing.steps.push(steps[i]);
        }
        return;
      }
      indexByName[key] = scenes.length;
      scenes.push({ name: label, steps: steps });
    };

    if (Array.isArray(data)) {
      for (let i = 0; i < data.length; i++) {
        const item = data[i];
        if (!item || typeof item !== "object") {
          continue;
        }
        addScene(item.name || item.scene || item.id, item);
      }
    } else if (data && typeof data === "object") {
      const keys = Object.keys(data);
      for (let i = 0; i < keys.length; i++) {
        addScene(keys[i], data[keys[i]]);
      }
    } else {
      throw new Error("情景模式配置必须是 JSON 对象，例如 {\"观影模式\":[\"关闭客厅的所有窗帘\",\"关闭客厅所有灯光\"]}");
    }
  }
  sceneCache = { raw: raw, parsed: scenes };
  return scenes;
}

function findSceneByName(ctx, rawName) {
  const q = normalizeName(cleanArg(rawName));
  if (!q) {
    return null;
  }
  const scenes = configuredScenes(ctx);
  for (let i = 0; i < scenes.length; i++) {
    if (normalizeName(scenes[i].name) === q) {
      return scenes[i];
    }
  }
  return null;
}

function ensureConfigured(ctx) {
  const base = configString(ctx, "baseUrl", DEFAULTS.baseUrl).replace(/\/+$/, "");
  const token = configString(ctx, "token", DEFAULTS.token);
  if (!/^https?:\/\//i.test(base)) {
    throw new Error("请在语音插件配置中填写 Home Assistant 地址（baseUrl，例如 http://192.168.1.10:8123）");
  }
  if (!token || token.indexOf("YOUR_") === 0 || token.indexOf("请填写") === 0) {
    throw new Error("请在语音插件配置中填写 Home Assistant 长期访问令牌（token）");
  }
  return { base: base, token: token };
}

function logHAComm(ctx, message) {
  if (!ctx || typeof ctx.log !== "function") {
    return;
  }
  let text = "HA通信：" + message;
  if (text.length > 1900) {
    text = text.slice(0, 1900) + "...(截断)";
  }
  ctx.log(text);
}

function formatHAPayload(payload) {
  if (payload === undefined || payload === null) {
    return "";
  }
  let text;
  try {
    text = JSON.stringify(payload);
  } catch (_) {
    text = String(payload);
  }
  if (text.length > 400) {
    text = text.slice(0, 400) + "...(截断)";
  }
  return text;
}

function formatHAResponseBody(body) {
  const raw = String(body === undefined || body === null ? "" : body);
  let text = raw.replace(/\s+/g, " ").trim();
  if (text.length > 600) {
    text = text.slice(0, 600) + "...(截断，总长度" + raw.length + ")";
  }
  return text;
}

function haRequest(ctx, method, path, payload) {
  const cfg = ensureConfigured(ctx);
  const timeoutMS = DEFAULTS.http_timeout_ms || 10000;
  const opts = {
    url: cfg.base + path,
    method: method,
    headers: {
      "Authorization": "Bearer " + cfg.token,
      "Accept": "application/json"
    },
    timeout_ms: timeoutMS
  };
  if (payload !== undefined && payload !== null) {
    opts.json = payload;
  }
  const payloadText = formatHAPayload(payload);
  // 不记录 baseUrl 与令牌：日志统一脱敏会隐藏配置值，这里只记录请求方法和路径。
  const requestDesc =
    method + " " + path +
    (payloadText ? " 请求=" + payloadText : "") +
    " 超时=" + timeoutMS + "ms";
  const startedAt = Date.now();
  let res;
  try {
    res = ctx.http.request(opts);
  } catch (err) {
    const message = err && err.message ? err.message : String(err);
    logHAComm(ctx, "失败 " + requestDesc + " 耗时=" + (Date.now() - startedAt) + "ms 错误=" + message);
    throw new Error("无法连接 Home Assistant：" + message);
  }
  const elapsed = Date.now() - startedAt;
  const bodyText = formatHAResponseBody(res.body);
  let detail =
    (res.ok ? "成功 " : "失败 ") + requestDesc +
    " HTTP=" + res.status +
    " 耗时=" + elapsed + "ms" +
    " 响应长度=" + String(res.body === undefined || res.body === null ? 0 : String(res.body).length);
  const isNormalStatesResponse =
    res.ok && method === "GET" && path === "/api/states" &&
    /^\s*\[/.test(String(res.body === undefined || res.body === null ? "" : res.body));
  if (!isNormalStatesResponse) {
    if (bodyText) {
      detail += " 响应=" + bodyText;
    }
  }
  logHAComm(ctx, detail);
  if (res.status === 401 || res.status === 403) {
    throw new Error("Home Assistant 认证失败，请检查长期访问令牌");
  }
  if (!res.ok) {
    let detailText = "";
    try {
      const data = JSON.parse(res.body);
      if (data && (data.message || data.error)) {
        detailText = String(data.message || data.error);
      }
    } catch (_) {
      // 忽略非 JSON 错误响应体
    }
    throw new Error("Home Assistant 请求失败（HTTP " + res.status + "）" + (detailText ? "：" + detailText : ""));
  }
  return res;
}

function fetchStates(ctx, force) {
  const cfg = ensureConfigured(ctx);
  const now = Date.now();
  const ttl = Number(DEFAULTS.cache_ttl_ms);
  if (
    !force &&
    stateCache.states &&
    stateCache.base === cfg.base &&
    now - stateCache.at < (isFinite(ttl) ? ttl : 30000)
  ) {
    return stateCache.states;
  }

  const res = haRequest(ctx, "GET", "/api/states");
  let data;
  try {
    data = JSON.parse(res.body);
  } catch (_) {
    throw new Error("解析 Home Assistant 状态列表失败");
  }
  if (!Array.isArray(data)) {
    throw new Error("Home Assistant 返回的状态列表格式无效");
  }

  const states = [];
  for (let i = 0; i < data.length; i++) {
    const item = data[i];
    if (!item || typeof item.entity_id !== "string") {
      continue;
    }
    const entityID = item.entity_id;
    const dot = entityID.indexOf(".");
    const domain = dot > 0 ? entityID.slice(0, dot) : "";
    const attributes = item.attributes && typeof item.attributes === "object" ? item.attributes : {};
    const name = attributes.friendly_name ? String(attributes.friendly_name) : entityID;
    states.push({
      entity_id: entityID,
      domain: domain,
      state: item.state === undefined || item.state === null ? "" : String(item.state),
      attributes: attributes,
      name: name
    });
  }
  stateCache = { at: now, base: cfg.base, states: states };
  logHAComm(ctx, "解析 /api/states 成功，实体数=" + states.length);
  return states;
}

function cleanArg(value) {
  let s = String(value || "").trim();
  s = s.replace(/^[把将]/, "");
  s = s.replace(/^一下/, "");
  s = s.replace(/[吧啊呀呢嘛了吗哦呵]+$/g, "");
  s = s.replace(/^[：:，,。.、\s\u3000]+/, "");
  s = s.replace(/[：:，,。.、\s\u3000]+$/, "");
  s = s.replace(/的$/, "");
  return s.trim();
}

function normalizeName(value) {
  return String(value || "")
    .toLowerCase()
    .replace(/[\s\u3000_\-－·•,，。.、;；:：'"“”‘’()（）\[\]【】]/g, "")
    .replace(/的/g, "");
}

function parseNumber(text) {
  let raw = String(text === undefined || text === null ? "" : text).trim();
  raw = raw.replace(/[０-９]/g, function (ch) {
    return String.fromCharCode(ch.charCodeAt(0) - 0xfee0);
  });
  if (/^\d+(?:\.\d+)?$/.test(raw)) {
    return Number(raw);
  }
  let total = 0;
  let current = 0;
  let hasDigit = false;
  for (let i = 0; i < raw.length; i++) {
    const ch = raw.charAt(i);
    if (Object.prototype.hasOwnProperty.call(CN_DIGITS, ch)) {
      current = CN_DIGITS[ch];
      hasDigit = true;
    } else if (ch === "十") {
      if (current === 0) {
        current = 1;
      }
      total += current * 10;
      current = 0;
      hasDigit = true;
    } else if (ch === "百") {
      if (current === 0) {
        current = 1;
      }
      total += current * 100;
      current = 0;
      hasDigit = true;
    } else {
      return NaN;
    }
  }
  if (!hasDigit) {
    return NaN;
  }
  return total + current;
}

function isSubsequence(needle, haystack) {
  let i = 0;
  for (let j = 0; j < haystack.length && i < needle.length; j++) {
    if (haystack.charAt(j) === needle.charAt(i)) {
      i++;
    }
  }
  return i === needle.length;
}

function entityNameCandidates(entity) {
  const names = [normalizeName(entity.name)];
  const dot = entity.entity_id.indexOf(".");
  if (dot >= 0) {
    const objectID = entity.entity_id.slice(dot + 1).replace(/_/g, "");
    if (objectID) {
      names.push(normalizeName(objectID));
    }
  }
  return names;
}

function scoreEntity(query, entity) {
  const q = normalizeName(query);
  if (!q) {
    return 0;
  }
  let best = 0;
  const names = entityNameCandidates(entity);
  for (let i = 0; i < names.length; i++) {
    const name = names[i];
    if (!name) {
      continue;
    }
    if (name === q) {
      best = Math.max(best, 1000 + Math.min(name.length, 50));
    } else if (name.indexOf(q) >= 0) {
      best = Math.max(best, 700 + Math.floor((200 * q.length) / name.length));
    } else if (q.indexOf(name) >= 0) {
      best = Math.max(best, 650 + Math.floor((200 * name.length) / q.length));
    } else if (q.length >= 2 && name.length <= q.length + 6 && isSubsequence(q, name)) {
      best = Math.max(best, 300 + Math.floor((150 * q.length) / name.length));
    }
  }
  return best;
}

function aliasTargetList(ctx, states, cleanName) {
  const q = normalizeName(cleanName);
  const aliases = configuredAliases(ctx);
  const entityIDs = {};
  for (let i = 0; i < states.length; i++) {
    entityIDs[states[i].entity_id] = true;
  }
  const keys = Object.keys(aliases);
  // 新格式：{ entity_id: "别名" }（多个设备可使用同一别名，别名值也可以是数组）
  const canonicalMatches = [];
  for (let i = 0; i < keys.length; i++) {
    const key = keys[i];
    if (!entityIDs[key]) {
      continue;
    }
    const value = aliases[key];
    const names = Array.isArray(value) ? value : [value];
    for (let j = 0; j < names.length; j++) {
      if (normalizeName(names[j]) === q) {
        canonicalMatches.push(key);
        break;
      }
    }
  }
  if (canonicalMatches.length > 0) {
    return canonicalMatches;
  }
  // 兼容旧格式：{ "别名": "entity_id" 或 ["entity_id1", "entity_id2"] }
  for (let i = 0; i < keys.length; i++) {
    const key = keys[i];
    if (entityIDs[key]) {
      continue;
    }
    if (normalizeName(key) === q) {
      const value = aliases[key];
      return Array.isArray(value) ? value : [value];
    }
  }
  return null;
}

function resolveAliasEntities(states, targets) {
  const resolved = [];
  const seen = {};
  for (let i = 0; i < targets.length; i++) {
    const target = String(targets[i] || "").trim();
    if (!target) {
      continue;
    }
    let found = null;
    for (let j = 0; j < states.length; j++) {
      if (states[j].entity_id === target) {
        found = states[j];
        break;
      }
    }
    if (!found) {
      for (let j = 0; j < states.length; j++) {
        if (normalizeName(states[j].name) === normalizeName(target)) {
          found = states[j];
          break;
        }
      }
    }
    if (found && !seen[found.entity_id]) {
      seen[found.entity_id] = true;
      resolved.push(found);
    }
  }
  return resolved;
}

function aliasNamesByEntity(ctx, states) {
  const aliases = configuredAliases(ctx);
  const stateIDs = {};
  for (let i = 0; i < states.length; i++) {
    stateIDs[states[i].entity_id] = true;
  }
  const map = {};
  const push = function (entityID, name) {
    const text = String(name === undefined || name === null ? "" : name).trim();
    if (!stateIDs[entityID] || !text) {
      return;
    }
    if (!map[entityID]) {
      map[entityID] = [];
    }
    if (map[entityID].indexOf(text) < 0) {
      map[entityID].push(text);
    }
  };
  const keys = Object.keys(aliases);
  for (let i = 0; i < keys.length; i++) {
    const key = keys[i];
    const value = aliases[key];
    if (stateIDs[key]) {
      const names = Array.isArray(value) ? value : [value];
      for (let j = 0; j < names.length; j++) {
        push(key, names[j]);
      }
      continue;
    }
    const targets = Array.isArray(value) ? value : [value];
    for (let j = 0; j < targets.length; j++) {
      const target = String(targets[j] === undefined || targets[j] === null ? "" : targets[j]).trim();
      if (target) {
        push(target, key);
      }
    }
  }
  return map;
}

function resolveGroupMembers(ctx, states, targets, visitedGroups) {
  visitedGroups = visitedGroups || {};
  const stateByID = {};
  for (let i = 0; i < states.length; i++) {
    stateByID[states[i].entity_id] = states[i];
  }
  const resolved = [];
  const seen = {};
  const addEntity = function (entity) {
    if (!entity || seen[entity.entity_id]) {
      return false;
    }
    seen[entity.entity_id] = true;
    resolved.push(entity);
    return true;
  };

  for (let i = 0; i < targets.length; i++) {
    const ref = String(targets[i] === undefined || targets[i] === null ? "" : targets[i]).trim();
    if (!ref) {
      continue;
    }
    if (stateByID[ref]) {
      addEntity(stateByID[ref]);
      continue;
    }
    const nestedTargets = groupTargetsFor(ctx, ref);
    if (nestedTargets) {
      const groupKey = normalizeName(ref);
      if (!visitedGroups[groupKey]) {
        visitedGroups[groupKey] = true;
        const nested = resolveGroupMembers(ctx, states, nestedTargets, visitedGroups);
        for (let j = 0; j < nested.length; j++) {
          addEntity(nested[j]);
        }
      }
      continue;
    }
    const aliasTargets = aliasTargetList(ctx, states, ref);
    if (aliasTargets) {
      const viaAlias = resolveAliasEntities(states, aliasTargets);
      if (viaAlias.length > 0) {
        for (let j = 0; j < viaAlias.length; j++) {
          addEntity(viaAlias[j]);
        }
        continue;
      }
    }
    const norm = normalizeName(ref);
    if (!norm) {
      continue;
    }
    let matched = false;
    for (let j = 0; j < states.length; j++) {
      const entity = states[j];
      const dot = entity.entity_id.indexOf(".");
      const objectID = dot >= 0 ? normalizeName(entity.entity_id.slice(dot + 1).replace(/_/g, "")) : "";
      if (normalizeName(entity.name) === norm || (objectID && objectID === norm)) {
        addEntity(entity);
        matched = true;
      }
    }
    if (matched) {
      continue;
    }
  }
  return resolved;
}

function parseAggregateIntent(rawName) {
  let s = cleanArg(rawName);
  if (!s) {
    return null;
  }
  s = s.replace(/(?:都|全都|全部|全)$/, "");
  const catWords = Object.keys(CATEGORY_DOMAINS).sort(function (a, b) {
    return b.length - a.length;
  });
  let category = "";
  for (let i = 0; i < catWords.length; i++) {
    const word = catWords[i];
    if (s.length >= word.length && s.slice(s.length - word.length) === word) {
      category = word;
      s = s.slice(0, s.length - word.length);
      break;
    }
  }
  let rest = s.replace(/[的\s\u3000]+$/g, "");
  let hasQuantity = false;
  const quantityMatch = /(?:所有|全部|全都|都|全)$/.exec(rest);
  if (quantityMatch) {
    hasQuantity = true;
    rest = rest.slice(0, rest.length - quantityMatch[0].length);
  }
  rest = rest.replace(/[的\s\u3000]+$/g, "");
  rest = rest.replace(/(?:里面|里|中|内)$/g, "");
  rest = rest.replace(/^[的\s\u3000]+/g, "");
  if (!category && !hasQuantity) {
    return null;
  }
  const room = rest.trim();
  const roomNorm = normalizeName(room);
  const globalRoom = Boolean(roomNorm && GLOBAL_ROOM_WORDS[roomNorm]);
  return {
    room: globalRoom ? "" : room,
    roomNorm: globalRoom ? "" : roomNorm,
    category: category,
    domains: category ? CATEGORY_DOMAINS[category] : null,
    hasQuantity: hasQuantity
  };
}

function candidateLabels(entity, aliasMap) {
  const labels = [entity.name];
  const dot = entity.entity_id.indexOf(".");
  if (dot >= 0) {
    labels.push(entity.entity_id.slice(dot + 1).replace(/_/g, ""));
  }
  const aliases = aliasMap && aliasMap[entity.entity_id] ? aliasMap[entity.entity_id] : [];
  for (let i = 0; i < aliases.length; i++) {
    labels.push(aliases[i]);
  }
  return labels;
}

function isAuxiliaryLightLabel(labels) {
  for (let i = 0; i < labels.length; i++) {
    if (AUXILIARY_LIGHT_LABEL.test(String(labels[i] || ""))) {
      return true;
    }
  }
  return false;
}

function entityMatchesAggregateDomain(entity, intent, labels) {
  if (!intent.category) {
    return Boolean(CONTROL_DOMAINS[entity.domain]);
  }
  const domains = intent.domains || [];
  let lightLike = false;
  for (let i = 0; i < domains.length; i++) {
    const domain = domains[i];
    if (domain === "__controllable__") {
      if (CONTROL_DOMAINS[entity.domain]) {
        return true;
      }
      continue;
    }
    if (domain === "light") {
      lightLike = true;
    }
    if (entity.domain === domain) {
      // 批量控制灯光时排除配置/模式类附属实体。
      if (domain === "light" && isAuxiliaryLightLabel(labels)) {
        return false;
      }
      return true;
    }
  }
  // 名称或别名带“灯”的 switch 也按灯处理（排除设置/模式类的配置开关）。
  if (lightLike && entity.domain === "switch") {
    if (isAuxiliaryLightLabel(labels)) {
      return false;
    }
    for (let i = 0; i < labels.length; i++) {
      if (/灯|lamp|light|照明/i.test(String(labels[i] || ""))) {
        return true;
      }
    }
  }
  return false;
}

function resolveAggregateEntities(states, intent, aliasMap) {
  const matched = [];
  for (let i = 0; i < states.length; i++) {
    const entity = states[i];
    const labels = candidateLabels(entity, aliasMap);
    if (!entityMatchesAggregateDomain(entity, intent, labels)) {
      continue;
    }
    if (intent.roomNorm) {
      let roomMatched = false;
      for (let j = 0; j < labels.length; j++) {
        const label = normalizeName(labels[j]);
        if (label && label.indexOf(intent.roomNorm) >= 0) {
          roomMatched = true;
          break;
        }
      }
      if (!roomMatched) {
        continue;
      }
    }
    matched.push(entity);
  }
  return matched;
}

function resolveAggregateEntitiesWithGroups(ctx, states, intent, aliasMap) {
  const matched = resolveAggregateEntities(states, intent, aliasMap);
  if (!intent.roomNorm) {
    return matched;
  }
  // 允许用同名设备组定义一个房间：例如设备组“餐厅”包含各种设备，
  // “关闭餐厅所有的灯”会取其中属于灯的成员。
  const roomGroupTargets = groupTargetsFor(ctx, intent.room);
  if (!roomGroupTargets) {
    return matched;
  }
  const seen = {};
  for (let i = 0; i < matched.length; i++) {
    seen[matched[i].entity_id] = true;
  }
  const members = resolveGroupMembers(ctx, states, roomGroupTargets, {});
  for (let i = 0; i < members.length; i++) {
    const member = members[i];
    if (seen[member.entity_id]) {
      continue;
    }
    const labels = candidateLabels(member, aliasMap);
    if (entityMatchesAggregateDomain(member, intent, labels)) {
      seen[member.entity_id] = true;
      matched.push(member);
    }
  }
  return matched;
}

function aggregateMissingMessage(intent) {
  if (intent.room && intent.category) {
    return "没有找到“" + intent.room + "”里的" + intent.category;
  }
  if (intent.room) {
    return "没有找到“" + intent.room + "”里的可控设备";
  }
  if (intent.category) {
    return "没有找到可控的" + intent.category;
  }
  return "没有找到可控的智能设备";
}

function rankEntities(states, cleanName, includeAllDomains) {
  const matches = [];
  for (let i = 0; i < states.length; i++) {
    const entity = states[i];
    if (!includeAllDomains && !CONTROL_DOMAINS[entity.domain]) {
      continue;
    }
    const score = scoreEntity(cleanName, entity);
    if (score > 0) {
      matches.push({ entity: entity, score: score });
    }
  }
  matches.sort(function (a, b) {
    return b.score - a.score;
  });
  return matches;
}

function splitMultiTargets(rawName) {
  const text = String(rawName || "").trim();
  if (!text) {
    return [];
  }
  const parts = text.split(/\s*(?:、|，|,|；|;|以及|还有|和|及|与|跟)\s*/);
  const out = [];
  for (let i = 0; i < parts.length; i++) {
    const part = parts[i].trim();
    if (part) {
      out.push(part);
    }
  }
  return out.length >= 2 ? out : [];
}

function logMissingTarget(ctx, message) {
  if (ctx && typeof ctx.log === "function") {
    ctx.log("未找到设备，已忽略：" + message);
  }
}

function resolveMultiEntities(ctx, rawName, includeAllDomains) {
  const name = cleanArg(rawName);
  if (!name) {
    return null;
  }
  const parts = splitMultiTargets(name);
  if (parts.length < 2) {
    return null;
  }
  let prefix = "";
  const firstDe = /^(.+?)的(.+)$/.exec(parts[0]);
  if (firstDe) {
    const candidate = firstDe[1].trim();
    if (candidate && !/^(?:所有|全部|全都|都|全)$/.test(candidate)) {
      prefix = candidate;
    }
  }
  const prefixNorm = prefix ? normalizeName(prefix) : "";
  const resolved = [];
  const seen = {};
  let failed = 0;
  let firstError = null;
  for (let i = 0; i < parts.length; i++) {
    let part = parts[i];
    if (i > 0 && prefix) {
      const norm = normalizeName(part);
      if (part.indexOf("的") < 0 && !(prefixNorm && norm.indexOf(prefixNorm) === 0)) {
        part = prefix + part;
      }
    }
    try {
      const list = resolveEntitiesSingle(ctx, part, includeAllDomains);
      if (list.length === 0) {
        logMissingTarget(ctx, "多设备指令中的“" + part + "”");
        continue;
      }
      for (let j = 0; j < list.length; j++) {
        const entity = list[j];
        if (!seen[entity.entity_id]) {
          seen[entity.entity_id] = true;
          resolved.push(entity);
        }
      }
    } catch (err) {
      failed++;
      if (!firstError) {
        firstError = err;
      }
      if (ctx && typeof ctx.log === "function") {
        ctx.log("多设备指令匹配失败：" + part + "：" + errorText(err));
      }
    }
  }
  if (resolved.length === 0) {
    if (firstError) {
      throw firstError;
    }
    return resolved;
  }
  if (failed > 0) {
    resolved.__failedTargets = failed;
  }
  return resolved;
}

function resolveEntities(ctx, rawName, includeAllDomains) {
  const multi = resolveMultiEntities(ctx, rawName, includeAllDomains);
  if (multi) {
    return multi;
  }
  return resolveEntitiesSingle(ctx, rawName, includeAllDomains);
}

function resolveEntitiesSingle(ctx, rawName, includeAllDomains) {
  const name = cleanArg(rawName);
  if (!name) {
    throw new Error("没有指定设备名称");
  }
  let states = filterAccessibleList(ctx, fetchStates(ctx, false));

  // 1. 设备组优先：把组内所有设备一起返回。
  const groupTargets = groupTargetsFor(ctx, name);
  if (groupTargets) {
    let resolved = resolveGroupMembers(ctx, states, groupTargets, {});
    if (resolved.length === 0) {
      states = filterAccessibleList(ctx, fetchStates(ctx, true));
      resolved = resolveGroupMembers(ctx, states, groupTargets, {});
    }
    if (resolved.length === 0) {
      logMissingTarget(ctx, "设备组“" + name + "”中没有找到可用设备");
      return resolved;
    }
    return resolved;
  }

  const aliasTargets = aliasTargetList(ctx, states, name);
  if (aliasTargets) {
    let resolved = resolveAliasEntities(states, aliasTargets);
    if (resolved.length === 0) {
      states = filterAccessibleList(ctx, fetchStates(ctx, true));
      resolved = resolveAliasEntities(states, aliasTargets);
    }
    if (resolved.length === 0) {
      logMissingTarget(ctx, "别名“" + name + "”指向的设备不存在");
      return resolved;
    }
    return resolved;
  }

  // 2. 明确的批量指令（“关闭餐厅所有的灯”“关闭所有灯”“打开全部设备”）。
  const intent = parseAggregateIntent(name);
  let aliasMap = null;
  if (intent && intent.hasQuantity) {
    aliasMap = aliasNamesByEntity(ctx, states);
    let aggregated = resolveAggregateEntitiesWithGroups(ctx, states, intent, aliasMap);
    if (aggregated.length === 0) {
      states = filterAccessibleList(ctx, fetchStates(ctx, true));
      aliasMap = aliasNamesByEntity(ctx, states);
      aggregated = resolveAggregateEntitiesWithGroups(ctx, states, intent, aliasMap);
    }
    if (aggregated.length === 0) {
      logMissingTarget(ctx, aggregateMissingMessage(intent));
      return aggregated;
    }
    return aggregated;
  }

  let matches = rankEntities(states, name, includeAllDomains);
  if (matches.length === 0) {
    // 设备可能是刚添加到 Home Assistant 的，强制刷新一次缓存再查找。
    states = filterAccessibleList(ctx, fetchStates(ctx, true));
    matches = rankEntities(states, name, includeAllDomains);
    if (matches.length === 0 && intent && (intent.category || intent.roomNorm)) {
      aliasMap = aliasNamesByEntity(ctx, states);
      const aggregated = resolveAggregateEntitiesWithGroups(ctx, states, intent, aliasMap);
      if (aggregated.length > 0) {
        return aggregated;
      }
    }
    logMissingTarget(ctx, "没有找到名为“" + name + "”的设备");
    return [];
  }
  const topScore = matches[0].score;
  const top = [];
  for (let i = 0; i < matches.length; i++) {
    if (matches[i].score === topScore) {
      top.push(matches[i].entity);
    }
  }
  // “餐厅灯”“客厅灯”没有精确同名设备时，按房间 + 类别批量匹配。
  if (topScore < 1000 && intent && (intent.category || intent.roomNorm)) {
    aliasMap = aliasNamesByEntity(ctx, states);
    const aggregated = resolveAggregateEntitiesWithGroups(ctx, states, intent, aliasMap);
    if (aggregated.length > 0) {
      return aggregated;
    }
  }
  if (top.length > 1) {
    const labels = [];
    for (let i = 0; i < top.length && i < 4; i++) {
      labels.push(top[i].name + "（" + top[i].entity_id + "）");
    }
    const suffix = top.length > 4 ? " 等" : "";
    throw new Error("“" + name + "”匹配到多个设备：" + labels.join("、") + suffix + "，请说得更具体");
  }
  return [matches[0].entity];
}

function entityStateText(entity) {
  return String(entity && entity.state !== undefined && entity.state !== null ? entity.state : "")
    .trim()
    .toLowerCase();
}

function isUnusableEntityState(state) {
  return state === "" || state === "unavailable" || state === "unknown" || state === "none";
}

function errorText(err) {
  if (err && err.message) {
    return String(err.message);
  }
  return String(err);
}

function entityLogLabel(entity) {
  return entity.name + "（" + entity.entity_id + "）";
}

function logControlDevice(ctx, action, entity, ok, detail) {
  if (!ctx || typeof ctx.log !== "function") {
    return;
  }
  const label = entityLogLabel(entity);
  if (ok) {
    ctx.log("控制成功：" + action + " " + label + (detail ? "（" + detail + "）" : ""));
  } else {
    ctx.log("控制失败：" + action + " " + label + (detail ? "：" + detail : ""));
  }
}

function logControlSkip(ctx, action, entity, detail) {
  if (!ctx || typeof ctx.log !== "function") {
    return;
  }
  ctx.log("跳过不可用设备：" + action + " " + entityLogLabel(entity) + (detail ? "：" + detail : ""));
}

function logControlSummary(ctx, action, successes, failures) {
  if (!ctx || typeof ctx.log !== "function") {
    return;
  }
  ctx.log("控制汇总：" + action + "，成功 " + successes + " 个，失败 " + failures + " 个");
}

function formatControlResult(successParts, failures, failureAction) {
  const parts = [];
  for (let i = 0; i < successParts.length; i++) {
    if (successParts[i]) {
      parts.push(successParts[i]);
    }
  }
  if (failures > 0) {
    parts.push("存在" + failures + "个设备没有" + failureAction);
  }
  return parts.join("，");
}

function unusableStateReason(entity) {
  const state = entityStateText(entity);
  return "当前状态不可用（" + (state || "unavailable") + "）";
}

function callService(ctx, domain, service, data) {
  haRequest(
    ctx,
    "POST",
    "/api/services/" + encodeURIComponent(domain) + "/" + encodeURIComponent(service),
    data
  );
}

function serviceForToggle(entity, on) {
  const domain = entity.domain;
  if (domain === "cover") {
    return on ? "open_cover" : "close_cover";
  }
  if (domain === "lock") {
    return on ? "unlock" : "lock";
  }
  if (domain === "button") {
    if (!on) {
      throw new Error("“" + entity.name + "”是按钮，不支持关闭");
    }
    return "press";
  }
  if (domain === "scene") {
    if (!on) {
      throw new Error("场景“" + entity.name + "”不支持关闭");
    }
    return "turn_on";
  }
  return on ? "turn_on" : "turn_off";
}

function toggleSuccessMessage(entity, on) {
  let verb = on ? "已打开" : "已关闭";
  if (entity.domain === "lock") {
    verb = on ? "已开锁" : "已上锁";
  } else if (entity.domain === "button") {
    verb = "已按下";
  } else if (entity.domain === "scene") {
    verb = "已执行";
  }
  return verb + entity.name;
}

function toggleEntities(ctx, entities, on) {
  const action = on ? "开启" : "关闭";
  const successParts = [];
  let failures = entities.__failedTargets || 0;
  for (let i = 0; i < entities.length; i++) {
    const entity = entities[i];
    if (isUnusableEntityState(entityStateText(entity))) {
      logControlSkip(ctx, action, entity, unusableStateReason(entity));
      continue;
    }
    const callDomain = entity.domain === "group" ? "homeassistant" : entity.domain;
    let service = "";
    try {
      service = serviceForToggle(entity, on);
      callService(ctx, callDomain, service, { entity_id: entity.entity_id });
    } catch (err) {
      logControlDevice(ctx, action, entity, false, errorText(err));
      failures++;
      continue;
    }
    logControlDevice(ctx, action, entity, true, "服务 " + callDomain + "." + service);
    successParts.push(toggleSuccessMessage(entity, on));
  }
  logControlSummary(ctx, action, successParts.length, failures);
  return formatControlResult(successParts, failures, action);
}

function setBrightness(ctx, rawName, rawValue) {
  const value = parseNumber(rawValue);
  if (!isFinite(value)) {
    throw new Error("亮度数值无效：" + rawValue);
  }
  const percent = Math.round(value);
  if (percent < 0 || percent > 100) {
    throw new Error("亮度百分比应在 0 到 100 之间");
  }
  const entities = resolveEntities(ctx, rawName, false);
  const action = percent === 0 ? "关闭" : "调节亮度至" + percent + "%";
  const successParts = [];
  let failures = entities.__failedTargets || 0;
  for (let i = 0; i < entities.length; i++) {
    const entity = entities[i];
    if (isUnusableEntityState(entityStateText(entity))) {
      logControlSkip(ctx, action, entity, unusableStateReason(entity));
      continue;
    }
    if (entity.domain !== "light") {
      logControlDevice(ctx, action, entity, false, "不是灯光设备，不能调节亮度");
      failures++;
      continue;
    }
    try {
      if (percent === 0) {
        callService(ctx, "light", "turn_off", { entity_id: entity.entity_id });
      } else {
        callService(ctx, "light", "turn_on", {
          entity_id: entity.entity_id,
          brightness_pct: percent
        });
      }
    } catch (err) {
      logControlDevice(ctx, action, entity, false, errorText(err));
      failures++;
      continue;
    }
    if (percent === 0) {
      logControlDevice(ctx, action, entity, true, "服务 light.turn_off");
      successParts.push("已关闭" + entity.name);
    } else {
      logControlDevice(ctx, action, entity, true, "服务 light.turn_on");
      successParts.push("已将" + entity.name + "亮度调至" + percent + "%");
    }
  }
  logControlSummary(ctx, action, successParts.length, failures);
  return formatControlResult(successParts, failures, percent === 0 ? "关闭" : "调节成功");
}

function setTemperature(ctx, rawName, rawValue) {
  const value = parseNumber(rawValue);
  if (!isFinite(value)) {
    throw new Error("温度数值无效：" + rawValue);
  }
  const entities = resolveEntities(ctx, rawName, false);
  const action = "设置温度至" + value + "度";
  const successParts = [];
  let failures = entities.__failedTargets || 0;
  for (let i = 0; i < entities.length; i++) {
    const entity = entities[i];
    if (isUnusableEntityState(entityStateText(entity))) {
      logControlSkip(ctx, action, entity, unusableStateReason(entity));
      continue;
    }
    if (entity.domain !== "climate" && entity.domain !== "water_heater") {
      logControlDevice(ctx, action, entity, false, "不是空调或温控设备，不能设置温度");
      failures++;
      continue;
    }
    try {
      callService(ctx, entity.domain, "set_temperature", {
        entity_id: entity.entity_id,
        temperature: value
      });
    } catch (err) {
      logControlDevice(ctx, action, entity, false, errorText(err));
      failures++;
      continue;
    }
    logControlDevice(ctx, action, entity, true, "服务 " + entity.domain + ".set_temperature");
    successParts.push("已将" + entity.name + "温度调至" + value + "度");
  }
  logControlSummary(ctx, action, successParts.length, failures);
  return formatControlResult(successParts, failures, "调节成功");
}

function describeState(entity) {
  const attrs = entity.attributes || {};
  const label = STATE_LABELS[entity.state] || entity.state;
  if (entity.domain === "sensor") {
    const unit = typeof attrs.unit_of_measurement === "string" ? " " + attrs.unit_of_measurement : "";
    if (entity.state === "unavailable" || entity.state === "unknown") {
      return entity.name + "当前" + label;
    }
    return entity.name + "当前为 " + entity.state + unit;
  }
  if (entity.domain === "light") {
    let extra = "";
    if (entity.state === "on" && typeof attrs.brightness === "number") {
      const pct = Math.round((attrs.brightness * 100) / 255);
      extra = "，亮度" + pct + "%";
    }
    return entity.name + "当前状态：" + label + extra;
  }
  if (entity.domain === "climate" || entity.domain === "water_heater") {
    const extra = [];
    if (typeof attrs.current_temperature === "number") {
      extra.push("当前温度" + attrs.current_temperature + "度");
    }
    if (typeof attrs.temperature === "number") {
      extra.push("目标温度" + attrs.temperature + "度");
    }
    return entity.name + "当前状态：" + label + (extra.length ? "，" + extra.join("，") : "");
  }
  if (entity.domain === "cover" && typeof attrs.current_position === "number") {
    return entity.name + "当前状态：" + label + "，开合度" + attrs.current_position + "%";
  }
  return entity.name + "当前状态：" + label;
}

function listDevices(ctx) {
  const states = filterAccessibleList(ctx, fetchStates(ctx, false));
  const names = [];
  let controllable = 0;
  for (let i = 0; i < states.length; i++) {
    if (!CONTROL_DOMAINS[states[i].domain]) {
      continue;
    }
    controllable++;
    if (names.length < 12) {
      names.push(states[i].name);
    }
  }
  if (controllable === 0) {
    return "没有找到可控的 Home Assistant 设备";
  }
  const suffix = controllable > names.length ? " 等" : "";
  return "共找到 " + controllable + " 个可控设备：" + names.join("、") + suffix;
}

function refreshDevices(ctx) {
  const states = fetchStates(ctx, true);
  let controllable = 0;
  for (let i = 0; i < states.length; i++) {
    if (CONTROL_DOMAINS[states[i].domain]) {
      controllable++;
    }
  }
  return "已刷新 Home Assistant 设备，共 " + states.length + " 个实体，其中 " + controllable + " 个可控设备";
}

function listDevicesForConfig(ctx) {
  const states = fetchStates(ctx, true);
  const devices = [];
  for (let i = 0; i < states.length; i++) {
    const entity = states[i];
    devices.push({
      entity_id: entity.entity_id,
      name: entity.name,
      domain: entity.domain,
      state: entity.state,
      controllable: Boolean(CONTROL_DOMAINS[entity.domain])
    });
  }
  devices.sort(function (a, b) {
    if (a.controllable !== b.controllable) {
      return a.controllable ? -1 : 1;
    }
    const an = String(a.name || a.entity_id);
    const bn = String(b.name || b.entity_id);
    if (an < bn) {
      return -1;
    }
    if (an > bn) {
      return 1;
    }
    return a.entity_id < b.entity_id ? -1 : a.entity_id > b.entity_id ? 1 : 0;
  });
  return devices;
}

function splitWordList(raw) {
  const out = [];
  const seen = {};
  const parts = String(raw || "").split(/[,，、\n]/);
  for (let i = 0; i < parts.length; i++) {
    const word = String(parts[i] || "").trim();
    if (!word) {
      continue;
    }
    const key = word.toLowerCase();
    if (seen[key]) {
      continue;
    }
    seen[key] = true;
    out.push(word);
  }
  out.sort(function (a, b) {
    return b.length - a.length;
  });
  return out;
}

function configuredWords(ctx, key, fallback) {
  const primary = splitWordList(configString(ctx, key, ""));
  if (primary.length > 0) {
    return primary;
  }
  return splitWordList(fallback);
}

function escapeRegExp(value) {
  return String(value).replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

function wordsPattern(words) {
  return words.map(escapeRegExp).join("|");
}

function matchPrefixArg(words, query) {
  for (let i = 0; i < words.length; i++) {
    const word = words[i];
    if (query.length > word.length && query.indexOf(word) === 0) {
      return query.slice(word.length).trim();
    }
  }
  return "";
}

function matchSceneQuery(ctx, query) {
  const scenes = configuredScenes(ctx);
  if (scenes.length === 0) {
    return null;
  }
  const raw = String(query || "").trim();
  if (!raw) {
    return null;
  }
  const candidates = [raw];
  const scenePrefixes = [
    "切换到", "切换成", "切换至", "切换的", "切换", "切到",
    "进入", "启动", "执行", "运行", "打开", "开启"
  ];
  for (let i = 0; i < scenePrefixes.length; i++) {
    const prefix = scenePrefixes[i];
    if (raw.indexOf(prefix) === 0 && raw.length > prefix.length) {
      candidates.push(raw.slice(prefix.length).trim());
    }
  }
  const normalized = [];
  for (let i = 0; i < candidates.length; i++) {
    const candidate = cleanArg(candidates[i]);
    if (!candidate) {
      continue;
    }
    const norm = normalizeName(candidate);
    if (norm && normalized.indexOf(norm) < 0) {
      normalized.push(norm);
    }
  }
  for (let i = 0; i < scenes.length; i++) {
    const sceneNorm = normalizeName(scenes[i].name);
    if (!sceneNorm) {
      continue;
    }
    for (let j = 0; j < normalized.length; j++) {
      const cand = normalized[j];
      if (
        sceneNorm === cand ||
        sceneNorm === normalizeName(cand + "模式") ||
        normalizeName(sceneNorm + "模式") === cand
      ) {
        return scenes[i];
      }
    }
  }
  return null;
}

function normalizeSceneStepQuery(text) {
  let q = String(text === undefined || text === null ? "" : text).trim();
  q = q.replace(/^[。！？!?，,.;；:："“”‘’\s\u3000]+|[。！？!?，,.;；:："“”‘’\s\u3000]+$/g, "");
  const wakes = ["小爱同学", "小爱音箱"];
  for (let i = 0; i < wakes.length; i++) {
    if (q.indexOf(wakes[i]) === 0) {
      q = q.slice(wakes[i].length).replace(/^[，,。.\s\u3000]+/, "");
      break;
    }
  }
  const polites = ["请帮我", "帮我", "请", "麻烦"];
  for (let i = 0; i < polites.length; i++) {
    if (q.indexOf(polites[i]) === 0) {
      q = q.slice(polites[i].length).trim();
      break;
    }
  }
  return q.trim();
}

function executeSceneStep(ctx, stepText) {
  const q = normalizeSceneStepQuery(stepText);
  if (!q) {
    throw new Error("步骤内容为空");
  }
  const matched = matchDynamicQuery(ctx, q);
  if (!matched) {
    throw new Error("没有匹配到可执行的语音指令");
  }
  if (matched.id === "scene") {
    throw new Error("情景模式步骤不支持嵌套执行其他情景模式");
  }
  const parts = matched.match || [];
  switch (matched.id) {
    case "refresh":
      return refreshDevices(ctx);
    case "devices":
      return listDevices(ctx);
    case "set_temperature":
      return setTemperature(ctx, parts[1], parts[2]);
    case "set_brightness":
      return setBrightness(ctx, parts[1], parts[2]);
    case "turn_on": {
      const entities = resolveEntities(ctx, matched.arg, false);
      return toggleEntities(ctx, entities, true);
    }
    case "turn_off": {
      const entities = resolveEntities(ctx, matched.arg, false);
      return toggleEntities(ctx, entities, false);
    }
    case "query_state": {
      fetchStates(ctx, true);
      const entities = resolveEntities(ctx, matched.arg, true);
      const items = [];
      for (let i = 0; i < entities.length; i++) {
        const entity = entities[i];
        if (isUnusableEntityState(entityStateText(entity))) {
          logControlSkip(ctx, "查询", entity, unusableStateReason(entity));
          continue;
        }
        items.push(describeState(entity));
      }
      return items.join("；");
    }
    default:
      throw new Error("不支持的指令类型：" + matched.id);
  }
}

function runScene(ctx, rawName) {
  const scene = findSceneByName(ctx, rawName) || matchSceneQuery(ctx, rawName);
  if (!scene) {
    throw new Error("没有找到情景模式“" + cleanArg(rawName) + "”");
  }
  const steps = scene.steps;
  if (!steps || steps.length === 0) {
    throw new Error("情景模式“" + scene.name + "”没有配置步骤");
  }
  if (ctx && typeof ctx.log === "function") {
    ctx.log("情景模式开始：" + scene.name + "（共" + steps.length + "步）");
  }
  const results = [];
  let failedSteps = 0;
  let skippedSteps = 0;
  for (let i = 0; i < steps.length; i++) {
    const step = steps[i];
    try {
      const result = executeSceneStep(ctx, step);
      const text = String(result === undefined || result === null ? "" : result).trim();
      if (text) {
        results.push(text);
      } else {
        skippedSteps++;
      }
      if (ctx && typeof ctx.log === "function") {
        ctx.log(
          "情景模式步骤 " + (i + 1) + "/" + steps.length + "：" + step +
          " → " + (text || "未找到可用设备，已忽略")
        );
      }
    } catch (err) {
      failedSteps++;
      if (ctx && typeof ctx.log === "function") {
        ctx.log(
          "情景模式步骤 " + (i + 1) + "/" + steps.length + " 失败：" + step +
          "：" + errorText(err)
        );
      }
    }
  }
  if (ctx && typeof ctx.log === "function") {
    ctx.log(
      "情景模式完成：" + scene.name + "，成功步骤 " + (steps.length - failedSteps - skippedSteps) +
      " 个，失败步骤 " + failedSteps + " 个" +
      (skippedSteps > 0 ? "，跳过步骤 " + skippedSteps + " 个" : "")
    );
  }
  if (results.length > 0) {
    let out = "已执行情景模式“" + scene.name + "”：" + results.join("；");
    if (failedSteps > 0) {
      out += "，存在" + failedSteps + "个步骤没有执行成功";
    }
    return out;
  }
  if (failedSteps === 0) {
    return "";
  }
  return "情景模式“" + scene.name + "”执行失败，存在" + failedSteps + "个步骤没有执行成功";
}

function matchDynamicQuery(ctx, query) {
  const q = String(query || "").trim();
  if (!q) {
    return null;
  }
  const refreshCommands = configuredWords(ctx, "refreshCommands", DEFAULTS.refreshCommands);
  for (let i = 0; i < refreshCommands.length; i++) {
    if (q === refreshCommands[i]) {
      return { id: "refresh" };
    }
  }
  const deviceListCommands = configuredWords(ctx, "deviceListCommands", DEFAULTS.deviceListCommands);
  for (let i = 0; i < deviceListCommands.length; i++) {
    if (q === deviceListCommands[i]) {
      return { id: "devices" };
    }
  }

  const scene = matchSceneQuery(ctx, q);
  if (scene) {
    return { id: "scene", arg: scene.name, match: [q, scene.name] };
  }

  const onWords = configuredWords(ctx, "onWords", DEFAULTS.onWords);
  const onArg = matchPrefixArg(onWords, q);
  if (onArg) {
    return { id: "turn_on", arg: onArg, match: [q, onArg] };
  }
  const offWords = configuredWords(ctx, "offWords", DEFAULTS.offWords);
  const offArg = matchPrefixArg(offWords, q);
  if (offArg) {
    return { id: "turn_off", arg: offArg, match: [q, offArg] };
  }

  // 后置开关说法：“把餐厅的灯都关掉”“客厅灯打开”“餐厅所有灯全部关闭”。
  const suffixOnPattern = wordsPattern(onWords);
  let suffix = new RegExp(
    "^(?:把|将)?(.+?)(?:都|全部|全都|全)?(?:" + suffixOnPattern + ")$"
  ).exec(q);
  if (suffix && suffix[1].trim()) {
    return { id: "turn_on", arg: suffix[1].trim(), match: [q, suffix[1].trim()] };
  }
  const suffixOffPattern = wordsPattern(offWords);
  suffix = new RegExp(
    "^(?:把|将)?(.+?)(?:都|全部|全都|全)?(?:" + suffixOffPattern + ")$"
  ).exec(q);
  if (suffix && suffix[1].trim()) {
    return { id: "turn_off", arg: suffix[1].trim(), match: [q, suffix[1].trim()] };
  }

  const setPattern = wordsPattern(configuredWords(ctx, "setWords", DEFAULTS.setWords));
  const queryPattern = wordsPattern(configuredWords(ctx, "queryWords", DEFAULTS.queryWords));
  let m = new RegExp(
    "^(?:把)?(.+?)(?:的)?(?:温度)?(?:" + setPattern + ")([零〇一二两三四五六七八九十百\\d.]+)\\s*(?:度|℃)$"
  ).exec(q);
  if (m) {
    return { id: "set_temperature", arg: m[1], match: [q, m[1], m[2]] };
  }
  m = new RegExp(
    "^(?:把)?(.+?)(?:的)?温度(?:" + setPattern + ")([零〇一二两三四五六七八九十百\\d.]+)$"
  ).exec(q);
  if (m) {
    return { id: "set_temperature", arg: m[1], match: [q, m[1], m[2]] };
  }

  m = new RegExp(
    "^(?:把)?(.+?)(?:的)?(?:亮度)?(?:" + setPattern + ")([零〇一二两三四五六七八九十百\\d]+)\\s*(?:%|％)$"
  ).exec(q);
  if (m) {
    return { id: "set_brightness", arg: m[1], match: [q, m[1], m[2]] };
  }
  m = new RegExp(
    "^(?:把)?(.+?)(?:的)?(?:亮度)?(?:" + setPattern + ")?百分之([零〇一二两三四五六七八九十百\\d]+)$"
  ).exec(q);
  if (m) {
    return { id: "set_brightness", arg: m[1], match: [q, m[1], m[2]] };
  }
  m = new RegExp(
    "^(?:把)?(.+?)(?:的)?亮度(?:" + setPattern + ")?([零〇一二两三四五六七八九十百\\d]+)\\s*(?:%|％)?$"
  ).exec(q);
  if (m) {
    return { id: "set_brightness", arg: m[1], match: [q, m[1], m[2]] };
  }

  m = new RegExp("^(?:" + queryPattern + ")(.+?)(?:的)?(?:状态|情况|怎么样了|状态怎么样)$").exec(q);
  if (m) {
    return { id: "query_state", arg: m[1], match: [q, m[1]] };
  }
  m = /^(.+?)(?:的)?(?:状态|情况|怎么样了)$/.exec(q);
  if (m) {
    return { id: "query_state", arg: m[1], match: [q, m[1]] };
  }
  m = new RegExp("^(?:" + queryPattern + ")(.+?(?:温度|湿度|亮度|电量))$").exec(q);
  if (m) {
    return { id: "query_state", arg: m[1], match: [q, m[1]] };
  }
  m = /^(.+?)(?:是多少|多少|几度)$/.exec(q);
  if (m) {
    return { id: "query_state", arg: m[1], match: [q, m[1]] };
  }
  return null;
}

module.exports = {
  name: "Home Assistant 语音控制",
  version: "1.3.0",
  author: "MiniHomeMusic",
  description: "让小爱音箱听懂你的话，用来打开、关闭、查询和调节 Home Assistant 里的灯光、空调、插座、窗帘等智能家居设备，支持设备组和按房间批量控制",
  help: {
    intro: "装好并填好 Home Assistant 地址和令牌后，就可以直接对小爱音箱说“打开客厅灯”“把主卧空调调到 26 度”“关闭餐厅所有的灯”，也可以把多个设备设成设备组后一句口令一起控制。",
    sections: [
      {
        title: "首次使用（4 步）",
        items: [
          "在 Home Assistant 网页左下角点击个人头像 → 个人资料 → 安全 → 长期访问令牌，创建一个令牌并复制。",
          "切到本页的“插件配置”标签页，在“连接配置”填入 Home Assistant 地址（例如 http://192.168.1.10:8123）和刚才复制的长期访问令牌，点击“保存插件配置”。",
          "保存后，在同一页的“设备列表”点击“刷新设备列表”，确认能看到家里的设备；需要的话可以给设备填写简短别名（例如“客厅灯”）并点击“保存别名”；也可以在“设备组”里勾选多个设备创建“客厅灯组”并点击“保存设备组”。",
          "返回“系统设置 → 语音插件”列表，在“测试语音指令”分组输入“打开客厅灯”测试；成功后就可以直接对小爱音箱说这句话。"
        ]
      },
      {
        title: "可以怎么用",
        items: [
          "开关和调节：打开客厅灯、关闭客厅灯、把客厅灯亮度调到 60%、把主卧空调调到 26 度。",
          "设备组：在“设备组”里把多个设备设成一个组（例如“客厅灯组”），之后说“打开客厅灯组”“关闭客厅灯组”“把客厅灯组亮度调到 50%”即可同时控制组内所有设备。",
          "按房间批量控制：关闭餐厅所有的灯、打开餐厅所有的灯、关闭所有灯、把餐厅的灯都关掉；也可以说“打开所有设备”控制家里全部可控设备。",
          "多个设备一起控制：关闭餐厅的大灯、灯带和射灯；用顿号、逗号、分号或“和 / 及 / 与 / 跟 / 以及 / 还有”分隔多个设备，第一项带“的”时后续项目会自动沿用房间前缀（如“餐厅的”）；亮度、温度和状态查询同样支持多个设备。",
          "情景模式：在“情景模式”里填写名称（例如“观影模式”）并按顺序添加多条指令步骤（例如：关闭客厅的所有窗帘、关闭客厅所有灯光、关闭餐厅所有灯光），保存后直接说“观影模式”或“切换到观影模式”即可按顺序执行；单个步骤失败不会中断后续步骤，执行结果和失败步骤数量会在语音和系统日志中说明。",
          "查询状态：查询客厅灯状态、客厅灯组状态、餐厅所有的灯状态、客厅温度多少、主卧空调怎么样了。",
          "查看设备：家里有哪些设备。",
          "更多说法见“语音指令”标签页；如果习惯别的说法，可以在“插件配置”里修改对应关键词。"
        ]
      },
      {
        title: "设备别名与设备组",
        items: [
          "Home Assistant 里的设备名称太长或不好读时，可以在“设备列表”里给它起一个简短别名，例如把 light.living_room 叫作“客厅灯”，之后直接说“打开客厅灯”即可。",
          "需要一次控制多个设备时，在“设备组”里填写组名并勾选设备，点击“保存设备组”；之后用组名发指令，组内所有设备会一起执行。",
          "别名和设备组都保存在插件配置的 aliases / groups 中；如果有两个同名设备，请用更具体的别名区分，例如“客厅主灯”“书房台灯”。",
          "需要把 Home Assistant、NEXHOME、米家等不同插件里的设备编成同一个设备组，或让情景模式跨插件执行时，可在“系统设置 → 语音插件”页面的「跨插件配置」分组中统一配置；共享配置优先于本插件内的同名设备组 / 情景模式。"
        ]
      },
      {
        title: "设备访问控制（白名单 / 黑名单）",
        items: [
          "在详情页的“访问控制”分组可选择不限制（默认，全部设备都允许）、白名单（只有选中的设备允许通过语音指令操作）或黑名单（选中的设备不允许通过语音指令操作）；白名单和黑名单二选一，可随时改回不限制。",
          "被限制的设备不会参与语音控制、调节、状态查询，也不会出现在“家里有哪些设备”的设备清单中；在“设备与别名”配置页仍会显示全部设备，方便重新勾选。"
        ]
      },
      {
        title: "遇到问题",
        items: [
          "语音没反应：插件在找不到设备或设备不可用时会静默忽略，不会播报错误；请先在“设备列表”点击“刷新设备列表”，再确认插件已启用、设备别名或设备组填写正确。",
          "提示认证失败：长期访问令牌可能已失效，请在 Home Assistant 重新创建一个令牌并保存插件配置。",
          "Home Assistant 里新增、改名或删除了设备：对小爱音箱说“刷新智能家居设备”，或在“设备列表”点击“刷新设备列表”。",
          "按房间批量控制没找到设备：确认设备名称或别名里包含房间名（例如“餐厅灯”“餐厅吊灯”），或把设备加入设备组后用组名控制；批量控制“灯”时会操作 light 实体以及名称 / 别名带“灯”的 switch 实体，并排除设置 / 模式类配置开关。",
          "控制部分设备没成功：找不到设备或设备不可用（unavailable / unknown）时会静默忽略，不报错也不计入失败；在线设备执行失败不会中断其余设备，语音只播报成功的设备名称和“存在X个设备没有开启/关闭”（亮度 / 温度同样只播报成功设备与失败数量），每个设备的成功结果、失败原因和汇总都可以在系统日志中查看；每次与 Home Assistant 的 HTTP 通信也会记录请求路径、请求内容、状态码、耗时和响应摘要，便于排查超时、认证或接口异常。",
          "无法连接 Home Assistant：确认当前的电脑或服务器能打开填写的地址和端口，地址需要以 http:// 或 https:// 开头。"
        ]
      },
      {
        title: "安全提示",
        items: [
          "长期访问令牌只保存在本机配置里，不会写入日志；请不要把包含真实令牌的脚本发给别人。",
          "语音插件脚本会在本机以当前用户权限运行，请只安装你信任的脚本。"
        ]
      }
    ]
  },
  timeout_ms: 20000,
  userVariables: [
    {
      key: "baseUrl",
      name: "Home Assistant 地址",
      hint: "例如 http://192.168.1.10:8123",
      type: "text",
      group: "连接配置"
    },
    {
      key: "token",
      name: "长期访问令牌",
      hint: "Home Assistant 个人资料 → 安全 → 长期访问令牌",
      type: "password",
      group: "连接配置"
    },
    {
      key: "onWords",
      name: "打开设备关键词",
      hint: "用逗号分隔，默认：打开,开启,启动,开",
      type: "text",
      group: "语音指令关键词"
    },
    {
      key: "offWords",
      name: "关闭设备关键词",
      hint: "用逗号分隔，默认：关闭,关掉,关上,停用,关",
      type: "text",
      group: "语音指令关键词"
    },
    {
      key: "setWords",
      name: "调节关键词",
      hint: "用于亮度/温度，默认：调到,调成,调节到,设置为,设为",
      type: "text",
      group: "语音指令关键词"
    },
    {
      key: "queryWords",
      name: "查询关键词",
      hint: "用逗号分隔，默认：查询,查看,看看,检查",
      type: "text",
      group: "语音指令关键词"
    },
    {
      key: "refreshCommands",
      name: "重新读取设备的口令",
      hint: "说这些口令时会重新向 Home Assistant 读取一次设备；用逗号分隔完整口令，例如：刷新智能家居,刷新HA设备",
      type: "text",
      group: "语音指令关键词"
    },
    {
      key: "deviceListCommands",
      name: "查询设备清单的口令",
      hint: "说这些口令时会播报家里有哪些可控设备；用逗号分隔完整口令，默认：家里有哪些设备,智能家居设备",
      type: "text",
      group: "语音指令关键词"
    }
  ],
  configActions: {
    list_devices(ctx) {
      return listDevicesForConfig(ctx);
    }
  },
  matchQuery(ctx, query) {
    return matchDynamicQuery(ctx, query);
  },
  commands: [
    {
      id: "refresh",
      description: "重新读取家里的设备清单：在 Home Assistant 里新增、删除或改名设备后说一次，之后语音就能识别新设备；平时不用执行",
      match: ["刷新智能家居", "刷新智能家居设备", "刷新HomeAssistant", "刷新HomeAssistant设备", "刷新HA设备"],
      examples: ["刷新智能家居设备", "刷新HA设备"],
      handler(ctx) {
        return refreshDevices(ctx);
      }
    },
    {
      id: "devices",
      description: "问它家里有哪些可控的智能设备（灯光、空调、插座、窗帘等）",
      match: ["家里有哪些设备", "智能家居设备", "智能家居设备列表", "查看智能家居设备", "查看家里设备"],
      examples: ["家里有哪些设备", "智能家居设备列表"],
      handler(ctx) {
        return listDevices(ctx);
      }
    },
    {
      id: "scene",
      description: "执行在插件配置中定义的情景模式，按顺序执行设定的多条语音指令（例如“观影模式”依次关闭窗帘、客厅灯光和餐厅灯光）",
      match: [
        /^(?:切换到|切换成|切换至|切换的|切换|切到|进入|启动|执行|运行|打开|开启)?(.+)$/
      ],
      examples: ["观影模式", "切换到观影模式"],
      handler(ctx, match) {
        const name = (ctx && ctx.arg) || (match && match[1]) || "";
        return runScene(ctx, name);
      }
    },
    {
      id: "set_temperature",
      description: "把空调调到指定温度",
      match: [
        /^(?:把)?(.+?)(?:的)?(?:温度)?(?:调到|调成|调节到|设置为|设为)([零〇一二两三四五六七八九十百\d.]+)\s*(?:度|℃)$/,
        /^(?:把)?(.+?)(?:的)?温度(?:调到|调成|设置为|设为)([零〇一二两三四五六七八九十百\d.]+)$/
      ],
      examples: ["把主卧空调调到26度", "主卧空调温度设为25.5"],
      handler(ctx, match) {
        return setTemperature(ctx, match[1], match[2]);
      }
    },
    {
      id: "set_brightness",
      description: "把灯光的亮度调亮或调暗",
      match: [
        /^(?:把)?(.+?)(?:的)?(?:亮度)?(?:调到|调成|调节到|设置为|设为)([零〇一二两三四五六七八九十百\d]+)\s*(?:%|％)$/,
        /^(?:把)?(.+?)(?:的)?(?:亮度)?(?:调到|调成|调节到|设置为|设为)?百分之([零〇一二两三四五六七八九十百\d]+)$/,
        /^(?:把)?(.+?)(?:的)?亮度(?:调到|调成|设置为|设为)?([零〇一二两三四五六七八九十百\d]+)\s*(?:%|％)?$/
      ],
      examples: ["把客厅灯亮度调到60%", "客厅灯亮度百分之四十五"],
      handler(ctx, match) {
        return setBrightness(ctx, match[1], match[2]);
      }
    },
    {
      id: "turn_on",
      description: "打开灯光、插座、空调、窗帘等设备；也说设备组或“餐厅所有的灯”“所有灯”批量打开",
      match: [
        /^(?:打开|开启|启动)(.+)$/,
        /^开(.+)$/,
        /^(?:把|将)?(.+?)(?:都|全部|全都|全)?(?:打开|开启|启动|开)$/
      ],
      examples: ["打开客厅灯", "打开客厅灯组", "打开餐厅所有的灯"],
      handler(ctx, match) {
        const entities = resolveEntities(ctx, match[1], false);
        return toggleEntities(ctx, entities, true);
      }
    },
    {
      id: "turn_off",
      description: "关闭灯光、插座、空调、窗帘等设备；也说设备组或“关闭餐厅所有的灯”“关闭所有灯”批量关闭",
      match: [
        /^(?:关闭|关掉|关上|停用)(.+)$/,
        /^关(.+)$/,
        /^(?:把|将)?(.+?)(?:都|全部|全都|全)?(?:关闭|关掉|关上|停用|关)$/
      ],
      examples: ["关闭客厅灯", "关闭客厅灯组", "关闭餐厅所有的灯"],
      handler(ctx, match) {
        const entities = resolveEntities(ctx, match[1], false);
        return toggleEntities(ctx, entities, false);
      }
    },
    {
      id: "query_state",
      description: "问它灯、空调等设备或设备组现在开着还是关着、温度/亮度是多少",
      match: [
        /^(?:查询|查看|看看|检查)(.+?)(?:的)?(?:状态|情况|怎么样了|状态怎么样)$/,
        /^(.+?)(?:的)?(?:状态|情况|怎么样了)$/,
        /^(?:查询|查看|看看|检查)(.+?(?:温度|湿度|亮度|电量))$/,
        /^(.+?)(?:是多少|多少|几度)$/
      ],
      examples: ["查询客厅灯状态", "查询客厅灯组状态", "客厅温度多少", "主卧空调怎么样了"],
      handler(ctx, match) {
        // 查询状态时强制读取最新实体状态，避免 30 秒缓存导致刚操作完看到旧状态。
        fetchStates(ctx, true);
        const entities = resolveEntities(ctx, match[1], true);
        const parts = [];
        for (let i = 0; i < entities.length; i++) {
          const entity = entities[i];
          if (isUnusableEntityState(entityStateText(entity))) {
            logControlSkip(ctx, "查询", entity, unusableStateReason(entity));
            continue;
          }
          parts.push(describeState(entity));
        }
        return parts.join("；");
      }
    }
  ]
};
