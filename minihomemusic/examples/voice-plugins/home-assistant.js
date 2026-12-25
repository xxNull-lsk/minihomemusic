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

function haRequest(ctx, method, path, payload) {
  const cfg = ensureConfigured(ctx);
  const opts = {
    url: cfg.base + path,
    method: method,
    headers: {
      "Authorization": "Bearer " + cfg.token,
      "Accept": "application/json"
    },
    timeout_ms: DEFAULTS.http_timeout_ms || 10000
  };
  if (payload !== undefined && payload !== null) {
    opts.json = payload;
  }
  let res;
  try {
    res = ctx.http.request(opts);
  } catch (err) {
    const message = err && err.message ? err.message : String(err);
    throw new Error("无法连接 Home Assistant：" + message);
  }
  if (res.status === 401 || res.status === 403) {
    throw new Error("Home Assistant 认证失败，请检查长期访问令牌");
  }
  if (!res.ok) {
    let detail = "";
    try {
      const data = JSON.parse(res.body);
      if (data && (data.message || data.error)) {
        detail = String(data.message || data.error);
      }
    } catch (_) {
      // 忽略非 JSON 错误响应体
    }
    throw new Error("Home Assistant 请求失败（HTTP " + res.status + "）" + (detail ? "：" + detail : ""));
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

function resolveEntities(ctx, rawName, includeAllDomains) {
  const name = cleanArg(rawName);
  if (!name) {
    throw new Error("没有指定设备名称");
  }
  let states = fetchStates(ctx, false);

  const aliasTargets = aliasTargetList(ctx, states, name);
  if (aliasTargets) {
    let resolved = resolveAliasEntities(states, aliasTargets);
    if (resolved.length === 0) {
      states = fetchStates(ctx, true);
      resolved = resolveAliasEntities(states, aliasTargets);
    }
    if (resolved.length === 0) {
      throw new Error("别名“" + name + "”指向的设备不存在");
    }
    return resolved;
  }

  let matches = rankEntities(states, name, includeAllDomains);
  if (matches.length === 0) {
    // 设备可能是刚添加到 Home Assistant 的，强制刷新一次缓存再查找。
    states = fetchStates(ctx, true);
    matches = rankEntities(states, name, includeAllDomains);
  }
  if (matches.length === 0) {
    throw new Error("没有找到名为“" + name + "”的设备");
  }
  const topScore = matches[0].score;
  const top = [];
  for (let i = 0; i < matches.length; i++) {
    if (matches[i].score === topScore) {
      top.push(matches[i].entity);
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

function ensureAvailable(entities) {
  for (let i = 0; i < entities.length; i++) {
    const entity = entities[i];
    if (entity.state === "unavailable") {
      throw new Error(
        "设备“" + entity.name + "”（" + entity.entity_id + "）在 Home Assistant 中当前不可用（unavailable），" +
        "请检查设备电源、米家 / Home Assistant 集成连接后重试"
      );
    }
  }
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

function toggleEntities(ctx, entities, on) {
  ensureAvailable(entities);
  const groups = {};
  const order = [];
  for (let i = 0; i < entities.length; i++) {
    const entity = entities[i];
    const service = serviceForToggle(entity, on);
    const key = entity.domain + "/" + service;
    if (!groups[key]) {
      groups[key] = { domain: entity.domain, service: service, ids: [], names: [] };
      order.push(key);
    }
    groups[key].ids.push(entity.entity_id);
    groups[key].names.push(entity.name);
  }

  for (let i = 0; i < order.length; i++) {
    const group = groups[order[i]];
    callService(ctx, group.domain, group.service, {
      entity_id: group.ids.length === 1 ? group.ids[0] : group.ids
    });
  }

  const parts = [];
  for (let i = 0; i < entities.length; i++) {
    const entity = entities[i];
    let verb = on ? "已打开" : "已关闭";
    if (entity.domain === "lock") {
      verb = on ? "已开锁" : "已上锁";
    } else if (entity.domain === "button") {
      verb = "已按下";
    } else if (entity.domain === "scene") {
      verb = "已执行";
    }
    parts.push(verb + entity.name);
  }
  return parts.join("，");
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
  ensureAvailable(entities);
  const messages = [];
  for (let i = 0; i < entities.length; i++) {
    const entity = entities[i];
    if (entity.domain !== "light") {
      throw new Error("“" + entity.name + "”不是灯光设备，不能调节亮度");
    }
    if (percent === 0) {
      callService(ctx, "light", "turn_off", { entity_id: entity.entity_id });
      messages.push("已关闭" + entity.name);
    } else {
      callService(ctx, "light", "turn_on", {
        entity_id: entity.entity_id,
        brightness_pct: percent
      });
      messages.push("已将" + entity.name + "亮度调至" + percent + "%");
    }
  }
  return messages.join("，");
}

function setTemperature(ctx, rawName, rawValue) {
  const value = parseNumber(rawValue);
  if (!isFinite(value)) {
    throw new Error("温度数值无效：" + rawValue);
  }
  const entities = resolveEntities(ctx, rawName, false);
  ensureAvailable(entities);
  const messages = [];
  for (let i = 0; i < entities.length; i++) {
    const entity = entities[i];
    if (entity.domain !== "climate" && entity.domain !== "water_heater") {
      throw new Error("“" + entity.name + "”不是空调或温控设备，不能设置温度");
    }
    callService(ctx, entity.domain, "set_temperature", {
      entity_id: entity.entity_id,
      temperature: value
    });
    messages.push("已将" + entity.name + "温度调至" + value + "度");
  }
  return messages.join("，");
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
  const states = fetchStates(ctx, false);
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
  version: "1.0.0",
  author: "MiniHomeMusic",
  description: "让小爱音箱听懂你的话，用来打开、关闭、查询和调节 Home Assistant 里的灯光、空调、插座、窗帘等智能家居设备",
  help: {
    intro: "装好并填好 Home Assistant 地址和令牌后，就可以直接对小爱音箱说“打开客厅灯”“把主卧空调调到 26 度”来控制家里的智能设备。",
    sections: [
      {
        title: "首次使用（4 步）",
        items: [
          "在 Home Assistant 网页左下角点击个人头像 → 个人资料 → 安全 → 长期访问令牌，创建一个令牌并复制。",
          "切到本页的“插件配置”标签页，在“连接配置”填入 Home Assistant 地址（例如 http://192.168.1.10:8123）和刚才复制的长期访问令牌，点击“保存插件配置”。",
          "保存后，在同一页的“设备列表”点击“刷新设备列表”，确认能看到家里的设备；需要的话可以给设备填写简短别名（例如“客厅灯”）并点击“保存别名”。",
          "返回“系统设置 → 语音插件”列表，在页面下方的“测试语音指令”输入“打开客厅灯”测试；成功后就可以直接对小爱音箱说这句话。"
        ]
      },
      {
        title: "可以怎么用",
        items: [
          "开关和调节：打开客厅灯、关闭客厅灯、把客厅灯亮度调到 60%、把主卧空调调到 26 度。",
          "查询状态：查询客厅灯状态、客厅温度多少、主卧空调怎么样了。",
          "查看设备：家里有哪些设备。",
          "更多说法见“语音指令”标签页；如果习惯别的说法，可以在“插件配置”里修改对应关键词。"
        ]
      },
      {
        title: "设备别名",
        items: [
          "Home Assistant 里的设备名称太长或不好读时，可以在“设备列表”里给它起一个简短别名，例如把 light.living_room 叫作“客厅灯”，之后直接说“打开客厅灯”即可。",
          "别名和 Home Assistant 里的设备一一对应保存；如果有两个同名设备，请用更具体的别名区分，例如“客厅主灯”“书房台灯”。"
        ]
      },
      {
        title: "遇到问题",
        items: [
          "语音没反应或提示找不到设备：先在“设备列表”点击“刷新设备列表”，再确认插件已启用、设备别名填写正确。",
          "提示认证失败：长期访问令牌可能已失效，请在 Home Assistant 重新创建一个令牌并保存插件配置。",
          "Home Assistant 里新增、改名或删除了设备：对小爱音箱说“刷新智能家居设备”，或在“设备列表”点击“刷新设备列表”。",
          "无法连接 Home Assistant：确认当前的电脑或服务器能打开填写的地址和端口，地址需要以 http:// 或 https:// 开头。",
          "提示设备当前不可用（unavailable）：设备在 Home Assistant 中已离线，Home Assistant 收到指令也不会执行操作或写日志；请检查设备电源、米家 / Home Assistant 集成连接后重试。"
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
      description: "打开灯光、插座、空调、窗帘等设备",
      match: [/^(?:打开|开启|启动)(.+)$/, /^开(.+)$/],
      examples: ["打开客厅灯", "开启咖啡机"],
      handler(ctx, match) {
        const entities = resolveEntities(ctx, match[1], false);
        return toggleEntities(ctx, entities, true);
      }
    },
    {
      id: "turn_off",
      description: "关闭灯光、插座、空调、窗帘等设备",
      match: [/^(?:关闭|关掉|关上|停用)(.+)$/, /^关(.+)$/],
      examples: ["关闭客厅灯", "关掉客厅窗帘"],
      handler(ctx, match) {
        const entities = resolveEntities(ctx, match[1], false);
        return toggleEntities(ctx, entities, false);
      }
    },
    {
      id: "query_state",
      description: "问它灯、空调等设备现在开着还是关着、温度/亮度是多少",
      match: [
        /^(?:查询|查看|看看|检查)(.+?)(?:的)?(?:状态|情况|怎么样了|状态怎么样)$/,
        /^(.+?)(?:的)?(?:状态|情况|怎么样了)$/,
        /^(?:查询|查看|看看|检查)(.+?(?:温度|湿度|亮度|电量))$/,
        /^(.+?)(?:是多少|多少|几度)$/
      ],
      examples: ["查询客厅灯状态", "客厅温度多少", "主卧空调怎么样了"],
      handler(ctx, match) {
        // 查询状态时强制读取最新实体状态，避免 30 秒缓存导致刚操作完看到旧状态。
        fetchStates(ctx, true);
        const entities = resolveEntities(ctx, match[1], true);
        const parts = [];
        for (let i = 0; i < entities.length; i++) {
          parts.push(describeState(entities[i]));
        }
        return parts.join("；");
      }
    }
  ]
};
