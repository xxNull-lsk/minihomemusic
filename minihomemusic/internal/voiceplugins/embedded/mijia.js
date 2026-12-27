// 米家语音控制插件（MiniHomeMusic 内置语音插件）
//
// 直接通过小米米家云（MIoT）控制米家灯光、开关/插座、空调、取暖器、热水器、
// 窗帘、风扇、空气净化器、加湿器、扫地机器人等设备，自动复用 MiniHomeMusic
// 已登录的小米账号，插件本身不保存小米账号密码或令牌。
//
// 宿主上下文 ctx.mihome 提供同步方法：
//   ctx.mihome.devices()                         读取米家设备列表
//   ctx.mihome.spec(model)                       读取机型 MIoT Spec
//   ctx.mihome.get(did, [{siid, piid}])          读取设备属性
//   ctx.mihome.set(did, [{siid, piid, value}])   写入设备属性
//   ctx.mihome.action(did, siid, aiid, args?)    执行设备动作
//
// 设备能力不是按型号写死的，而是根据每台设备的 MIoT Spec 自动推断：
//   灯光（开关 / 亮度 / 色温）、开关插座、空调 / 温控 / 取暖器 / 热水器、
//   窗帘、风扇 / 吊扇 / 新风 / 空气净化器 / 加湿器 / 除湿机 / 浴霸、
//   扫地机器人，以及温湿度 / PM2.5 / CO2 等传感器。
//
// 支持的口令示例：
//   打开客厅灯 / 关闭客厅灯 / 开客厅灯 / 关客厅灯
//   把客厅灯亮度调到 60% / 客厅灯亮度百分之五十
//   把客厅灯色温调到 4000K / 把书房灯调成暖光
//   把主卧空调调到 26 度 / 主卧空调温度设为 25.5
//   把主卧空调调到制冷模式 / 主卧空调风速调到高速
//   打开客厅窗帘 / 关闭客厅窗帘 / 暂停客厅窗帘 / 把客厅窗帘打开到 50%
//   把客厅新风调到低速 / 打开扫地机器人
//   查询客厅灯状态 / 客厅温度多少 / 主卧空调怎么样了
//   家里有哪些设备 / 刷新米家设备
//
// 配置通过语音插件的 userVariables / ctx.config 保存；别名、设备组、情景模式由
// 详情页“设备与别名 / 设备组 / 情景模式”写入 aliases / groups / scenes 配置项。

const DEFAULTS = {
  // 设备别名由详情页面的“设备列表 / 保存别名”写入，格式 {"did": "别名"}，
  // 也兼容旧格式 {"别名": "did"} 或数组
  aliases: "",
  // 设备组由详情页面的“设备组 / 保存设备组”写入，格式 {"设备组名称": ["did1", "did2"]}
  groups: "",
  // 情景模式由详情页面的“情景模式 / 保存情景模式”写入，格式 {"情景名称": ["步骤口令1", "步骤口令2"]}
  scenes: "",
  // 设备访问控制：mode 为空表示不限制（默认允许所有设备），可选 "whitelist" 或 "blacklist"；
  // list 为 JSON 数组（也兼容逗号分隔），保存允许/禁止通过语音指令操作的设备 did。
  deviceAccessMode: "",
  deviceAccessList: "",
  onWords: "打开,开启,启动,开",
  offWords: "关闭,关掉,关上,停用,关",
  setWords: "调到,调成,调节到,设置为,设为",
  queryWords: "查询,查看,看看,检查",
  refreshCommands: "刷新智能家居,刷新智能家居设备,刷新米家,刷新米家设备,刷新MIoT设备",
  deviceListCommands: "家里有哪些设备,智能家居设备,智能家居设备列表,查看智能家居设备,查看家里设备",
  cache_ttl_ms: 30000
};

// MIoT 属性类型 -> 传感器中文名称与单位。
const SENSOR_PROP_TYPES = {
  "temperature": { label: "温度", unit: "度" },
  "relative-humidity": { label: "湿度", unit: "%" },
  "pm2.5-density": { label: "PM2.5", unit: "微克/立方米" },
  "pm10-density": { label: "PM10", unit: "微克/立方米" },
  "co2-density": { label: "CO2", unit: "ppm" },
  "tvoc-density": { label: "TVOC", unit: "毫克/立方米" },
  "hcho-density": { label: "甲醛", unit: "毫克/立方米" },
  "illumination": { label: "光照", unit: "lux" },
  "battery-level": { label: "电量", unit: "%" },
  "filter-life-level": { label: "滤芯剩余", unit: "%" },
  "filter-used-time": { label: "滤芯已用", unit: "小时" },
  "water-level": { label: "水量", unit: "%" },
  "tds-in": { label: "进水TDS", unit: "ppm" },
  "tds-out": { label: "出水TDS", unit: "ppm" },
  "occupancy-status": { label: "人体感应", unit: "" },
  "motion-state": { label: "人体感应", unit: "" },
  "contact-state": { label: "门窗感应", unit: "" },
  "co-density": { label: "一氧化碳", unit: "ppm" },
  "smoke-density": { label: "烟雾", unit: "" }
};

// 按房间批量控制时识别的设备类别（“关闭餐厅所有的灯”“打开所有空调”等）。
const CATEGORY_DOMAINS = {
  "灯光": ["light"],
  "电灯": ["light"],
  "照明": ["light"],
  "灯饰": ["light"],
  "灯": ["light"],
  "空调": ["climate"],
  "温控": ["climate"],
  "热水器": ["water_heater"],
  "取暖器": ["heater"],
  "电暖器": ["heater"],
  "地暖": ["climate"],
  "窗帘": ["cover"],
  "门窗": ["cover"],
  "插座": ["switch"],
  "开关": ["switch"],
  "电扇": ["fan"],
  "风扇": ["fan"],
  "吊扇": ["ceiling_fan"],
  "新风": ["air_fresh"],
  "空气净化器": ["purifier"],
  "净化器": ["purifier"],
  "除湿机": ["dehumidifier"],
  "浴霸": ["bath_heater"],
  "加湿器": ["humidifier"],
  "扫地机器人": ["vacuum"],
  "扫地机": ["vacuum"],
  "智能设备": ["__controllable__"],
  "电器": ["__controllable__"],
  "设备": ["__controllable__"]
};

const CATEGORY_SPECIAL = {
  "water_heater": function (d) {
    return d.kind === "climate" && String(d.deviceType || "").indexOf("water-heater") >= 0;
  },
  "heater": function (d) {
    const dt = String(d.deviceType || "");
    return d.kind === "climate" && dt.indexOf("heater") >= 0 && dt.indexOf("water-heater") < 0;
  },
  "ceiling_fan": function (d) {
    return d.kind === "fan" && String(d.deviceType || "").indexOf("ceiling-fan") >= 0;
  },
  "air_fresh": function (d) {
    return d.kind === "fan" && String(d.deviceType || "").indexOf("air-fresh") >= 0;
  },
  "purifier": function (d) {
    return d.kind === "fan" && String(d.deviceType || "").indexOf("purifier") >= 0;
  },
  "dehumidifier": function (d) {
    return d.kind === "fan" && String(d.deviceType || "").indexOf("dehumidifier") >= 0;
  },
  "bath_heater": function (d) {
    return d.kind === "fan" && String(d.deviceType || "").indexOf("bath-heater") >= 0;
  }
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

// 中文 / 英文枚举值同义词：左边是用户可能说的词，右边是设备 Spec 里常见的英文描述。
const ENUM_SYNONYMS = [
  ["制冷", ["cool", "cooling", "cool-mode", "制冷"]],
  ["制热", ["heat", "heating", "hot", "制热", "加热"]],
  ["除湿", ["dry", "drying", "dehumidify", "dehumidification", "除湿", "抽湿"]],
  ["抽湿", ["dry", "drying", "dehumidify", "除湿", "抽湿"]],
  ["送风", ["fan", "fan-only", "wind", "blow", "送风", "吹风"]],
  ["吹风", ["fan", "fan-only", "wind", "送风", "吹风"]],
  ["换气", ["ventilate", "ventilation", "vent", "exhaust", "换气"]],
  ["暖风", ["heat", "heating", "warm", "暖风"]],
  ["自动", ["auto", "automatic", "smart", "自动"]],
  ["地暖", ["floor", "floor-heating", "ground", "地暖"]],
  ["睡眠", ["sleep", "sleeping", "night", "silent", "quiet", "睡眠"]],
  ["待机", ["idle", "standby", "待机"]],
  ["静音", ["silent", "quiet", "mute", "静音", "超静"]],
  ["超静", ["silent", "quiet", "mute", "静音", "超静"]],
  ["低", ["low", "minimum", "min", "低", "低速", "低档", "最小"]],
  ["低速", ["low", "lowest", "slow", "低", "低速", "低档"]],
  ["低档", ["low", "lowest", "低", "低速", "低档"]],
  ["最小", ["min", "minimum", "lowest", "低", "最小"]],
  ["中", ["medium", "mid", "middle", "med", "中", "中速", "中档"]],
  ["中速", ["medium", "mid", "middle", "med", "中", "中速", "中档"]],
  ["中档", ["medium", "mid", "中", "中速", "中档"]],
  ["中低", ["medium-low", "mid-low", "low-medium", "中低"]],
  ["中高", ["medium-high", "mid-high", "high-medium", "中高"]],
  ["高", ["high", "maximum", "max", "高", "高速", "高档", "最大"]],
  ["高速", ["high", "highest", "fast", "高", "高速", "高档"]],
  ["高档", ["high", "highest", "高", "高速", "高档"]],
  ["最大", ["max", "maximum", "highest", "高", "最大"]],
  ["强力", ["strong", "turbo", "powerful", "boost", "high", "强力", "强劲", "超强"]],
  ["强劲", ["strong", "turbo", "powerful", "boost", "强力", "强劲", "超强"]],
  ["超强", ["turbo", "strong", "powerful", "boost", "强力", "强劲", "超强"]],
  ["标准", ["standard", "normal", "标准"]],
  ["自然风", ["natural", "nature", "自然", "自然风"]],
  ["自然", ["natural", "nature", "自然", "自然风"]],
  ["节能", ["eco", "energy-saving", "energy", "节能"]],
  ["舒适", ["comfort", "comfortable", "舒适"]],
  ["暖光", ["warm", "暖光", "暖白", "暖色"]],
  ["暖白", ["warm", "暖光", "暖白", "暖色"]],
  ["暖色", ["warm", "暖光", "暖白", "暖色"]],
  ["中性光", ["neutral", "natural", "中性光", "正白", "自然光"]],
  ["正白", ["neutral", "daylight", "中性光", "正白", "自然光"]],
  ["自然光", ["natural", "neutral", "daylight", "中性光", "正白", "自然光"]],
  ["冷光", ["cool", "冷光", "冷白", "冷色"]],
  ["冷白", ["cool", "daylight", "冷光", "冷白", "冷色"]],
  ["冷色", ["cool", "冷光", "冷白", "冷色"]],
  ["1档", ["level1", "level-1", "gear1", "gear-1", "speed1", "low", "1档", "一档"]],
  ["一档", ["level1", "level-1", "gear1", "low", "1档", "一档"]],
  ["一", ["level1", "low", "一档"]],
  ["2档", ["level2", "level-2", "gear2", "speed2", "medium", "2档", "二档"]],
  ["二档", ["level2", "level-2", "gear2", "medium", "2档", "二档"]],
  ["二", ["level2", "medium", "二档"]],
  ["3档", ["level3", "level-3", "gear3", "speed3", "high", "3档", "三档"]],
  ["三档", ["level3", "level-3", "gear3", "high", "3档", "三档"]],
  ["三", ["level3", "high", "三档"]],
  ["4档", ["level4", "gear4", "speed4", "high", "4档", "四档"]],
  ["四档", ["level4", "gear4", "high", "4档", "四档"]],
  ["5档", ["level5", "gear5", "high", "5档", "五档"]],
  ["五档", ["level5", "gear5", "high", "5档", "五档"]]
];

// MIoT 属性和动作错误码（兼容云接口错误中的数字码）。
const MIOT_ERROR_MESSAGES = {
  "001": "设备不存在",
  "002": "服务不存在",
  "003": "属性不存在",
  "005": "动作不存在",
  "011": "设备离线",
  "013": "属性不可读",
  "023": "属性不可写",
  "036": "设备操作超时",
  "043": "属性值错误",
  "100": "设备当前状态不能操作",
  "101": "红外设备不支持",
  "901": "小米账号登录已失效，请重新登录小米账号",
  "902": "小米账号登录已失效，请重新登录小米账号",
  "903": "小米账号登录已失效，请重新登录小米账号",
  "905": "设备未绑定",
  "999": "功能未上线",
  "-4001": "小米账号未登录或登录已失效，请重新登录小米账号",
  "-4002": "请求参数错误",
  "-4003": "小米账号信息异常，请重新登录小米账号",
  "-4004": "请求过于频繁，请稍后再试"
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

let deviceCache = {
  at: 0,
  devices: null
};

let specCache = {};

function ensureMihome(ctx) {
  if (!ctx || !ctx.mihome || typeof ctx.mihome.devices !== "function") {
    throw new Error("请先在 MiniHomeMusic 登录小米账号并升级到支持米家控制的版本");
  }
  return ctx.mihome;
}

function errorText(err) {
  if (err && err.message) {
    return String(err.message);
  }
  return String(err);
}

function hasCJK(text) {
  return /[\u4e00-\u9fff]/.test(String(text === undefined || text === null ? "" : text));
}

function codeKey(code) {
  const n = Number(code);
  if (!isFinite(n)) {
    return String(code);
  }
  if (n < 0) {
    return String(Math.round(n));
  }
  const s = String(Math.round(n));
  return s.length >= 3 ? s : ("000" + s).slice(-3);
}

function miotCodeMessage(code) {
  if (code === undefined || code === null || code === "") {
    return "";
  }
  const n = Number(code);
  if (!isFinite(n)) {
    return "";
  }
  const key = codeKey(n);
  if (Object.prototype.hasOwnProperty.call(MIOT_ERROR_MESSAGES, key)) {
    return MIOT_ERROR_MESSAGES[key];
  }
  return "错误码 " + String(code);
}

function miotErrorText(err) {
  if (err === undefined || err === null) {
    return "未知错误";
  }
  let msg = err && err.message !== undefined && err.message !== null ? String(err.message) : String(err);
  msg = msg.replace(/\s+/g, " ").trim() || "未知错误";
  if (msg.length > 300) {
    msg = msg.slice(0, 300) + "...(截断)";
  }
  const tokens = msg.match(/-?\d+/g);
  if (tokens) {
    for (let i = 0; i < tokens.length; i++) {
      const token = tokens[i];
      if (token.length > 5) {
        continue;
      }
      const key = codeKey(token);
      let hint = "";
      if (Object.prototype.hasOwnProperty.call(MIOT_ERROR_MESSAGES, key)) {
        hint = MIOT_ERROR_MESSAGES[key];
      } else if (Number(token) > 0) {
        const negKey = "-" + String(Math.round(Number(token)));
        if (Object.prototype.hasOwnProperty.call(MIOT_ERROR_MESSAGES, negKey)) {
          hint = MIOT_ERROR_MESSAGES[negKey];
        }
      }
      if (hint) {
        if (msg.indexOf(hint) >= 0) {
          return msg;
        }
        return hint + "（" + msg + "）";
      }
    }
  }
  return msg;
}

function logComm(ctx, message) {
  if (!ctx || typeof ctx.log !== "function") {
    return;
  }
  let text = "米家通信：" + message;
  if (text.length > 1900) {
    text = text.slice(0, 1900) + "...(截断)";
  }
  ctx.log(text);
}

function formatPayload(payload) {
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

function formatValueBrief(value) {
  if (value === undefined || value === null) {
    return "";
  }
  if (typeof value === "boolean") {
    return value ? "true" : "false";
  }
  let s = String(value);
  if (s.length > 40) {
    s = s.slice(0, 40) + "...";
  }
  return s;
}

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
      throw new Error("设备别名配置必须是 JSON 对象，例如 {\"客厅灯\":\"设备did\"}");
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
      throw new Error("设备组配置必须是 JSON 对象，例如 {\"客厅灯组\":[\"didA\",\"didB\"]}");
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
      throw new Error("情景模式配置必须是 JSON 对象，例如 {\"观影模式\":[\"关闭客厅所有的灯\"]}");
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

// ---------------------------------------------------------------------------
// MIoT Spec 解析与能力推断
// ---------------------------------------------------------------------------

function urnKey(type) {
  const s = String(type === undefined || type === null ? "" : type);
  const parts = s.split(":");
  if (parts.length >= 4) {
    return parts[3];
  }
  return s;
}

function normalizeProperty(raw, siid) {
  if (!raw || typeof raw !== "object") {
    return null;
  }
  const rawIid = raw.iid !== undefined ? raw.iid : raw.piid;
  const piid = Number(rawIid);
  if (!isFinite(piid)) {
    return null;
  }
  const access = [];
  if (Array.isArray(raw.access)) {
    for (let i = 0; i < raw.access.length; i++) {
      access.push(String(raw.access[i]).toLowerCase());
    }
  } else if (typeof raw.access === "string") {
    const parts = raw.access.split(/[,，\s]+/);
    for (let i = 0; i < parts.length; i++) {
      if (parts[i]) {
        access.push(parts[i].toLowerCase());
      }
    }
  }
  const rawRange = raw["value-range"] !== undefined ? raw["value-range"] : raw.valueRange;
  let valueRange = null;
  if (Array.isArray(rawRange) && rawRange.length >= 2) {
    const min = Number(rawRange[0]);
    const max = Number(rawRange[1]);
    const step = rawRange.length >= 3 ? Number(rawRange[2]) : 0;
    if (isFinite(min) && isFinite(max)) {
      valueRange = {
        min: min,
        max: max,
        step: isFinite(step) && step > 0 ? step : 0
      };
    }
  } else if (rawRange && typeof rawRange === "object") {
    const min = Number(rawRange.min !== undefined ? rawRange.min : rawRange["min"]);
    const max = Number(rawRange.max !== undefined ? rawRange.max : rawRange["max"]);
    const step = Number(rawRange.step !== undefined ? rawRange.step : rawRange["step"]);
    if (isFinite(min) && isFinite(max)) {
      valueRange = {
        min: min,
        max: max,
        step: isFinite(step) && step > 0 ? step : 0
      };
    }
  }
  const rawList = raw["value-list"] !== undefined ? raw["value-list"] : raw.valueList;
  let valueList = null;
  if (Array.isArray(rawList) && rawList.length > 0) {
    valueList = [];
    for (let i = 0; i < rawList.length; i++) {
      const item = rawList[i];
      if (!item || typeof item !== "object") {
        continue;
      }
      valueList.push({
        value: item.value,
        description: String(item.description === undefined || item.description === null ? "" : item.description),
        comment: String(item.comment === undefined || item.comment === null ? "" : item.comment)
      });
    }
    if (valueList.length === 0) {
      valueList = null;
    }
  }
  const readable = access.length === 0
    ? true
    : (access.indexOf("read") >= 0 || access.indexOf("notify") >= 0);
  const writable = access.indexOf("write") >= 0;
  return {
    siid: siid,
    piid: piid,
    type: urnKey(raw.type),
    urn: String(raw.type === undefined || raw.type === null ? "" : raw.type),
    description: String(raw.description === undefined || raw.description === null ? "" : raw.description),
    format: String(raw.format === undefined || raw.format === null ? "" : raw.format),
    unit: String(raw.unit === undefined || raw.unit === null ? "" : raw.unit),
    access: access,
    readable: readable,
    writable: writable,
    valueRange: valueRange,
    valueList: valueList
  };
}

function normalizeAction(raw, siid) {
  if (!raw || typeof raw !== "object") {
    return null;
  }
  const rawIid = raw.iid !== undefined ? raw.iid : raw.aiid;
  const aiid = Number(rawIid);
  if (!isFinite(aiid)) {
    return null;
  }
  let inputs = [];
  if (Array.isArray(raw["in"])) {
    inputs = raw["in"];
  } else if (Array.isArray(raw.in)) {
    inputs = raw.in;
  }
  return {
    siid: siid,
    aiid: aiid,
    type: urnKey(raw.type),
    urn: String(raw.type === undefined || raw.type === null ? "" : raw.type),
    description: String(raw.description === undefined || raw.description === null ? "" : raw.description),
    inputs: inputs
  };
}

function normalizeService(raw) {
  if (!raw || typeof raw !== "object") {
    return null;
  }
  const rawIid = raw.iid !== undefined ? raw.iid : raw.siid;
  const siid = Number(rawIid);
  if (!isFinite(siid)) {
    return null;
  }
  const service = {
    siid: siid,
    type: urnKey(raw.type),
    urn: String(raw.type === undefined || raw.type === null ? "" : raw.type),
    description: String(raw.description === undefined || raw.description === null ? "" : raw.description),
    properties: [],
    actions: []
  };
  if (Array.isArray(raw.properties)) {
    for (let i = 0; i < raw.properties.length; i++) {
      const prop = normalizeProperty(raw.properties[i], siid);
      if (prop) {
        service.properties.push(prop);
      }
    }
  }
  if (Array.isArray(raw.actions)) {
    for (let i = 0; i < raw.actions.length; i++) {
      const action = normalizeAction(raw.actions[i], siid);
      if (action) {
        service.actions.push(action);
      }
    }
  }
  return service;
}

function normalizeSpec(raw) {
  if (typeof raw === "string") {
    try {
      raw = JSON.parse(raw);
    } catch (_) {
      raw = null;
    }
  }
  if (!raw || typeof raw !== "object") {
    return null;
  }
  const services = [];
  if (Array.isArray(raw.services)) {
    for (let i = 0; i < raw.services.length; i++) {
      const service = normalizeService(raw.services[i]);
      if (service) {
        services.push(service);
      }
    }
  }
  return {
    type: String(raw.type === undefined || raw.type === null ? "" : raw.type),
    deviceType: urnKey(raw.type).toLowerCase(),
    description: String(raw.description === undefined || raw.description === null ? "" : raw.description),
    services: services
  };
}

function getSpec(ctx, mihome, model, force) {
  if (!model) {
    return null;
  }
  if (!force && Object.prototype.hasOwnProperty.call(specCache, model)) {
    return specCache[model];
  }
  let rawSpec;
  try {
    rawSpec = mihome.spec(model);
  } catch (err) {
    const msg = miotErrorText(err);
    logComm(ctx, "读取型号 " + model + " 的 MIoT 规格失败：" + msg);
    specCache[model] = null;
    return null;
  }
  const spec = normalizeSpec(rawSpec);
  if (!spec || spec.services.length === 0) {
    logComm(ctx, "型号 " + model + " 的 MIoT 规格为空或格式无效");
    specCache[model] = null;
    return null;
  }
  specCache[model] = spec;
  logComm(
    ctx,
    "读取型号 " + model + " 的 MIoT 规格成功，设备类型=" +
    (spec.deviceType || "未知") + "，服务数=" + spec.services.length
  );
  return spec;
}

function makeRef(service, prop) {
  return {
    siid: service.siid,
    piid: prop.piid,
    prop: prop,
    service: service
  };
}

function findPropRef(services, types, opts) {
  opts = opts || {};
  const wantWrite = opts.write === true;
  const wantRead = opts.read === true;
  let best = null;
  let bestScore = -1;
  for (let si = 0; si < services.length; si++) {
    const service = services[si];
    const serviceType = String(service.type || "").toLowerCase();
    for (let pi = 0; pi < service.properties.length; pi++) {
      const prop = service.properties[pi];
      const typeIdx = types.indexOf(prop.type);
      if (typeIdx < 0) {
        continue;
      }
      if (wantWrite && !prop.writable) {
        continue;
      }
      if (wantRead && !prop.readable) {
        continue;
      }
      let score = (types.length - typeIdx) * 30;
      if (opts.deviceType && serviceType === opts.deviceType) {
        score += 80;
      }
      if (opts.services) {
        const idx = opts.services.indexOf(serviceType);
        if (idx >= 0) {
          score += 120 - idx * 5;
        }
      }
      score += Math.max(0, 20 - si);
      if (score > bestScore) {
        bestScore = score;
        best = makeRef(service, prop);
      }
    }
  }
  return best;
}

function findActionRef(services, types, servicePref) {
  let best = null;
  let bestScore = -1;
  for (let si = 0; si < services.length; si++) {
    const service = services[si];
    const serviceType = String(service.type || "").toLowerCase();
    for (let ai = 0; ai < service.actions.length; ai++) {
      const action = service.actions[ai];
      const typeIdx = types.indexOf(String(action.type || "").toLowerCase());
      if (typeIdx < 0) {
        continue;
      }
      let score = (types.length - typeIdx) * 30 + Math.max(0, 20 - si);
      if (servicePref) {
        const pIdx = servicePref.indexOf(serviceType);
        if (pIdx >= 0) {
          score += 120 - pIdx * 5;
        }
      }
      if (score > bestScore) {
        bestScore = score;
        best = {
          siid: service.siid,
          aiid: action.aiid,
          type: action.type,
          description: action.description,
          service: serviceType,
          action: action
        };
      }
    }
  }
  return best;
}

function hasSvcType(services, type) {
  for (let i = 0; i < services.length; i++) {
    if (services[i].type === type) {
      return true;
    }
  }
  return false;
}

function shouldSkipDeviceType(deviceType) {
  const dt = String(deviceType || "").toLowerCase();
  if (!dt) {
    return false;
  }
  if (dt.indexOf("speaker") >= 0) {
    return true;
  }
  if (dt.indexOf("camera") >= 0) {
    return true;
  }
  if (dt.indexOf("router") >= 0) {
    return true;
  }
  if (dt.indexOf("watch") >= 0) {
    return true;
  }
  if (dt.indexOf("television") >= 0) {
    return true;
  }
  if (dt === "tv" || dt.indexOf("tv-") === 0 || dt.indexOf("-tv") >= 0) {
    return true;
  }
  return false;
}

function detectDeviceKind(deviceType, svcTypes) {
  const dt = String(deviceType || "").toLowerCase();
  if (
    dt.indexOf("vacuum") >= 0 ||
    dt.indexOf("sweeper") >= 0 ||
    dt.indexOf("robot-cleaner") >= 0 ||
    hasSvcType(svcTypes, "vacuum")
  ) {
    return "vacuum";
  }
  if (
    dt.indexOf("curtain") >= 0 ||
    dt.indexOf("window-opener") >= 0 ||
    dt.indexOf("cover") >= 0 ||
    hasSvcType(svcTypes, "curtain") ||
    hasSvcType(svcTypes, "window-opener")
  ) {
    return "cover";
  }
  if (dt.indexOf("bath-heater") >= 0) {
    return "fan";
  }
  if (
    dt.indexOf("water-heater") >= 0 ||
    dt.indexOf("heater") >= 0 ||
    dt.indexOf("air-conditioner") >= 0 ||
    dt.indexOf("thermostat") >= 0 ||
    dt.indexOf("floor-heating") >= 0 ||
    hasSvcType(svcTypes, "air-conditioner") ||
    hasSvcType(svcTypes, "thermostat") ||
    hasSvcType(svcTypes, "heater") ||
    hasSvcType(svcTypes, "water-heater") ||
    hasSvcType(svcTypes, "floor-heating")
  ) {
    return "climate";
  }
  if (dt.indexOf("dehumidifier") >= 0 || hasSvcType(svcTypes, "dehumidifier")) {
    return "fan";
  }
  if (dt.indexOf("humidifier") >= 0 || hasSvcType(svcTypes, "humidifier")) {
    return "humidifier";
  }
  if (
    dt.indexOf("light") >= 0 ||
    dt.indexOf("dimmer") >= 0 ||
    hasSvcType(svcTypes, "light")
  ) {
    return "light";
  }
  if (
    dt.indexOf("air-purifier") >= 0 ||
    dt.indexOf("purifier") >= 0 ||
    dt.indexOf("air-fresh") >= 0 ||
    dt.indexOf("ceiling-fan") >= 0 ||
    dt.indexOf("fan") >= 0 ||
    hasSvcType(svcTypes, "air-purifier") ||
    hasSvcType(svcTypes, "air-fresh") ||
    hasSvcType(svcTypes, "fan-control") ||
    hasSvcType(svcTypes, "fan")
  ) {
    return "fan";
  }
  if (
    dt.indexOf("outlet") >= 0 ||
    dt.indexOf("switch") >= 0 ||
    dt.indexOf("plug") >= 0 ||
    dt.indexOf("power-strip") >= 0 ||
    hasSvcType(svcTypes, "switch") ||
    hasSvcType(svcTypes, "outlet") ||
    hasSvcType(svcTypes, "power-strip")
  ) {
    return "switch";
  }
  return "";
}

function deviceTypeLabel(deviceType, kind) {
  const dt = String(deviceType || "").toLowerCase();
  if (dt.indexOf("water-heater") >= 0) {
    return "热水器";
  }
  if (dt.indexOf("bath-heater") >= 0) {
    return "浴霸";
  }
  if (dt.indexOf("heater") >= 0) {
    return "取暖器";
  }
  if (dt.indexOf("air-conditioner") >= 0) {
    return "空调";
  }
  if (dt.indexOf("thermostat") >= 0 || dt.indexOf("floor-heating") >= 0) {
    return "温控";
  }
  if (dt.indexOf("curtain") >= 0 || dt.indexOf("window-opener") >= 0) {
    return "窗帘";
  }
  if (dt.indexOf("air-purifier") >= 0 || dt.indexOf("purifier") >= 0) {
    return "空气净化器";
  }
  if (dt.indexOf("air-fresh") >= 0) {
    return "新风";
  }
  if (dt.indexOf("dehumidifier") >= 0) {
    return "除湿机";
  }
  if (dt.indexOf("humidifier") >= 0) {
    return "加湿器";
  }
  if (dt.indexOf("ceiling-fan") >= 0) {
    return "吊扇";
  }
  if (dt.indexOf("fan") >= 0) {
    return "风扇";
  }
  if (dt.indexOf("outlet") >= 0 || dt.indexOf("plug") >= 0 || dt.indexOf("power-strip") >= 0) {
    return "插座";
  }
  if (dt.indexOf("switch") >= 0) {
    return "开关";
  }
  if (dt.indexOf("light") >= 0 || dt.indexOf("dimmer") >= 0) {
    return "灯光";
  }
  if (dt.indexOf("vacuum") >= 0 || dt.indexOf("sweeper") >= 0 || dt.indexOf("robot") >= 0) {
    return "扫地机器人";
  }
  if (dt.indexOf("sensor") >= 0 || dt.indexOf("monitor") >= 0 || dt.indexOf("detector") >= 0) {
    return "传感器";
  }
  if (kind === "light") {
    return "灯光";
  }
  if (kind === "switch") {
    return "开关";
  }
  if (kind === "climate") {
    return "空调";
  }
  if (kind === "cover") {
    return "窗帘";
  }
  if (kind === "fan") {
    return "风扇";
  }
  if (kind === "humidifier") {
    return "加湿器";
  }
  if (kind === "vacuum") {
    return "扫地机器人";
  }
  if (kind === "sensor") {
    return "传感器";
  }
  return "设备";
}

function collectSensors(services) {
  const out = [];
  const seen = {};
  const typeCounts = {};
  for (let si = 0; si < services.length; si++) {
    const service = services[si];
    for (let pi = 0; pi < service.properties.length; pi++) {
      const prop = service.properties[pi];
      const def = SENSOR_PROP_TYPES[prop.type];
      if (!def || !prop.readable) {
        continue;
      }
      const key = service.siid + ":" + prop.piid;
      if (seen[key]) {
        continue;
      }
      seen[key] = true;
      const ref = makeRef(service, prop);
      ref.sensorLabel = def.label;
      ref.sensorUnit = def.unit;
      out.push(ref);
      typeCounts[prop.type] = (typeCounts[prop.type] || 0) + 1;
    }
  }
  for (let i = 0; i < out.length; i++) {
    const ref = out[i];
    const type = ref.prop.type;
    if (typeCounts[type] > 1 && ref.prop.description) {
      ref.sensorLabel = (SENSOR_PROP_TYPES[type] ? SENSOR_PROP_TYPES[type].label : type) +
        "（" + ref.prop.description + "）";
    }
  }
  return out;
}

function emptyCaps() {
  return {
    onOff: null,
    onAction: null,
    offAction: null,
    brightness: null,
    colorTemp: null,
    mode: null,
    targetTemp: null,
    fanLevel: null,
    targetHumidity: null,
    currentTemp: null,
    currentHumidity: null,
    sensors: [],
    cover: null,
    vacuum: null
  };
}

function valueListEntryText(entry) {
  return String(entry && entry.description ? entry.description : "") + " " +
    String(entry && entry.comment ? entry.comment : "");
}

function findValueListMatch(prop, re) {
  if (!prop || !prop.valueList) {
    return null;
  }
  for (let i = 0; i < prop.valueList.length; i++) {
    const entry = prop.valueList[i];
    if (re.test(valueListEntryText(entry))) {
      return entry.value;
    }
  }
  return null;
}

function numberMinMaxFromList(prop) {
  let min = null;
  let max = null;
  if (!prop || !prop.valueList) {
    return { min: min, max: max };
  }
  for (let i = 0; i < prop.valueList.length; i++) {
    const num = Number(prop.valueList[i].value);
    if (!isFinite(num)) {
      continue;
    }
    if (min === null || num < min) {
      min = num;
    }
    if (max === null || num > max) {
      max = num;
    }
  }
  return { min: min, max: max };
}

function onValueFor(prop) {
  const fmt = String(prop && prop.format ? prop.format : "").toLowerCase();
  if (fmt === "bool") {
    return true;
  }
  if (prop && prop.valueList) {
    const found = findValueListMatch(prop, /(?:^|[^a-z])on(?:$|[^a-z])|true|enable|开启|打开/i);
    if (found !== null && found !== undefined) {
      return found;
    }
    const mm = numberMinMaxFromList(prop);
    if (mm.max !== null) {
      return mm.max;
    }
  }
  if (prop && prop.valueRange) {
    return prop.valueRange.max;
  }
  return 1;
}

function offValueFor(prop) {
  const fmt = String(prop && prop.format ? prop.format : "").toLowerCase();
  if (fmt === "bool") {
    return false;
  }
  if (prop && prop.valueList) {
    const found = findValueListMatch(prop, /(?:^|[^a-z])off(?:$|[^a-z])|false|disable|关闭|关/i);
    if (found !== null && found !== undefined) {
      return found;
    }
    const mm = numberMinMaxFromList(prop);
    if (mm.min !== null) {
      return mm.min;
    }
  }
  if (prop && prop.valueRange) {
    return prop.valueRange.min;
  }
  return 0;
}

function buildCapabilities(deviceType, services, spec) {
  const dt = String(deviceType || "").toLowerCase();
  const svcTypes = [];
  for (let i = 0; i < services.length; i++) {
    svcTypes.push(String(services[i].type || "").toLowerCase());
  }
  const caps = emptyCaps();
  let kind = detectDeviceKind(dt, svcTypes);

  const onRef = findPropRef(services, ["on", "power", "on-off"], { write: true, deviceType: dt });
  if (onRef) {
    caps.onOff = {
      ref: onRef,
      onValue: onValueFor(onRef.prop),
      offValue: offValueFor(onRef.prop)
    };
  }
  const onAction = findActionRef(services, ["turn-on", "turnon"], null);
  const offAction = findActionRef(services, ["turn-off", "turnoff"], null);
  if (onAction) {
    caps.onAction = onAction;
  }
  if (offAction) {
    caps.offAction = offAction;
  }

  if (kind === "light") {
    caps.brightness = findPropRef(services, ["brightness"], {
      write: true,
      deviceType: dt,
      services: ["light", "brightness"]
    });
    caps.colorTemp = findPropRef(services, ["color-temperature", "color-temp"], {
      write: true,
      deviceType: dt,
      services: ["light", "color-temperature", "color-temp"]
    });
  }

  if (kind === "climate" || kind === "fan" || kind === "humidifier") {
    caps.mode = findPropRef(services, ["mode"], {
      write: true,
      deviceType: dt,
      services: [
        "air-conditioner", "thermostat", "heater", "water-heater",
        "fan", "humidifier", "air-purifier", "air-fresh",
        "dehumidifier", "bath-heater", "ceiling-fan"
      ]
    });
    caps.targetTemp = findPropRef(services, ["target-temperature", "target-temp"], {
      write: true,
      deviceType: dt
    });
    caps.fanLevel = findPropRef(
      services,
      ["fan-level", "fan-speed-control", "fan-speed-level", "fan-speed"],
      {
        write: true,
        deviceType: dt,
        services: [
          "fan-control", "fan", "air-purifier", "air-fresh",
          "humidifier", "dehumidifier", "bath-heater",
          "air-conditioner", "heater"
        ]
      }
    );
    // 部分机型的 fan-level 只有 Auto/Level1 两个枚举值，但另有带范围的
    // fan-speed-control 属性；风速口令优先使用能表达多档转速的范围属性。
    if (caps.fanLevel && caps.fanLevel.prop.valueList && caps.fanLevel.prop.valueList.length <= 2) {
      const altFan = findPropRef(services, ["fan-speed-control", "fan-speed"], {
        write: true,
        deviceType: dt,
        services: ["fan-speed-control", "fan"]
      });
      if (altFan && altFan.prop.valueRange && (!altFan.prop.valueList || altFan.prop.valueList.length === 0)) {
        caps.fanLevel = altFan;
      }
    }
    caps.targetHumidity = findPropRef(services, ["target-humidity"], {
      write: true,
      deviceType: dt,
      services: ["humidifier", "dehumidifier", "environment"]
    });
    caps.currentTemp = findPropRef(services, ["temperature"], {
      read: true,
      deviceType: dt,
      services: ["environment", "temperature"]
    });
    caps.currentHumidity = findPropRef(services, ["relative-humidity"], {
      read: true,
      deviceType: dt,
      services: ["environment", "humidity"]
    });
  }

  let cover = null;
  if (kind === "cover") {
    const motorRef = findPropRef(services, ["motor-control"], { write: true, deviceType: dt });
    const targetPos = findPropRef(services, ["target-position"], { write: true, deviceType: dt });
    const currentPos = findPropRef(services, ["current-position"], { read: true, deviceType: dt });
    const statusRef = findPropRef(services, ["status"], {
      read: true,
      deviceType: dt,
      services: ["curtain", "window-opener"]
    });
    let openValue = null;
    let closeValue = null;
    let pauseValue = null;
    if (motorRef && motorRef.prop.valueList) {
      openValue = findValueListMatch(motorRef.prop, /(?:^|[^a-z])open(?:ing)?(?:$|[^a-z])|打开|开启|升起/i);
      closeValue = findValueListMatch(motorRef.prop, /(?:^|[^a-z])clos(?:e|ing|ed)?(?:$|[^a-z])|关闭|合上|放下/i);
      pauseValue = findValueListMatch(motorRef.prop, /(?:^|[^a-z])(?:pause|stop)\w*(?:$|[^a-z])|暂停|停止/i);
    }
    cover = {
      motorControl: motorRef,
      openValue: openValue,
      closeValue: closeValue,
      pauseValue: pauseValue,
      targetPosition: targetPos,
      currentPosition: currentPos,
      status: statusRef
    };
  }

  let vacuum = null;
  if (kind === "vacuum") {
    const startSweep = findActionRef(
      services,
      ["start-sweep", "start-only-sweep", "start-sweeping", "start"],
      ["vacuum"]
    );
    const stopSweep = findActionRef(
      services,
      ["stop-sweeping", "stop-sweep", "stop"],
      ["vacuum"]
    );
    const pauseSweep = findActionRef(
      services,
      ["pause-sweeping", "pause-sweep", "pause"],
      ["vacuum"]
    );
    const continueSweep = findActionRef(
      services,
      ["continue-sweeping", "continue-sweep", "continue", "resume"],
      ["vacuum"]
    );
    const charge = findActionRef(
      services,
      ["start-charge", "start-only-charge", "start-charging", "charge"],
      ["battery", "vacuum"]
    );
    vacuum = {
      startSweep: startSweep,
      stopSweep: stopSweep,
      pauseSweep: pauseSweep,
      continueSweep: continueSweep,
      charge: charge,
      status: findPropRef(services, ["status"], {
        read: true,
        deviceType: dt,
        services: ["vacuum"]
      }),
      battery: findPropRef(services, ["battery-level"], {
        read: true,
        deviceType: dt,
        services: ["battery"]
      })
    };
  }

  caps.sensors = collectSensors(services);
  caps.cover = cover;
  caps.vacuum = vacuum;

  let controllable = false;
  if (kind === "cover") {
    controllable = Boolean(
      cover && (
        (cover.motorControl && (cover.openValue !== null || cover.closeValue !== null)) ||
        cover.targetPosition ||
        caps.onOff ||
        caps.onAction ||
        caps.offAction
      )
    );
  } else if (kind === "vacuum") {
    controllable = Boolean(vacuum && (vacuum.startSweep || vacuum.stopSweep));
  } else if (kind === "light" || kind === "switch" || kind === "climate" || kind === "fan" || kind === "humidifier") {
    controllable = Boolean(
      caps.onOff ||
      caps.onAction ||
      caps.offAction ||
      caps.mode ||
      caps.targetTemp ||
      caps.fanLevel ||
      caps.targetHumidity ||
      (kind === "light" && (caps.brightness || caps.colorTemp))
    );
  }

  if (!kind) {
    if (caps.onOff || caps.onAction || caps.offAction) {
      kind = "switch";
      controllable = true;
    } else if (caps.sensors.length > 0) {
      kind = "sensor";
      controllable = false;
    } else {
      return null;
    }
  }

  const hasQuery = Boolean(
    caps.onOff ||
    caps.onAction ||
    caps.offAction ||
    caps.brightness ||
    caps.colorTemp ||
    caps.mode ||
    caps.targetTemp ||
    caps.fanLevel ||
    caps.targetHumidity ||
    caps.currentTemp ||
    caps.currentHumidity ||
    caps.sensors.length > 0 ||
    (cover && (cover.motorControl || cover.targetPosition || cover.currentPosition || cover.status)) ||
    (vacuum && (vacuum.status || vacuum.battery || vacuum.startSweep || vacuum.stopSweep))
  );
  if (!hasQuery) {
    return null;
  }
  if (kind === "sensor" && caps.sensors.length === 0) {
    return null;
  }

  return {
    kind: kind,
    caps: caps,
    controllable: controllable,
    queryable: hasQuery,
    description: spec && spec.description ? spec.description : ""
  };
}

function buildDevice(raw, did, name, model, roomName, homeName, spec) {
  const deviceType = String(spec.deviceType || "").toLowerCase();
  if (shouldSkipDeviceType(deviceType)) {
    return null;
  }
  const info = buildCapabilities(deviceType, spec.services, spec);
  if (!info) {
    return null;
  }
  return {
    entity_id: did,
    did: did,
    name: name,
    model: model,
    room_name: roomName,
    home_name: homeName,
    online: raw.online === undefined || raw.online === null ? true : Boolean(raw.online),
    local_ip: String(raw.local_ip === undefined || raw.local_ip === null ? "" : raw.local_ip),
    mac: String(raw.mac === undefined || raw.mac === null ? "" : raw.mac),
    spec_type: spec.type,
    deviceType: deviceType,
    supported: true,
    kind: info.kind,
    domain: deviceTypeLabel(deviceType, info.kind),
    controllable: info.controllable,
    queryable: info.queryable,
    caps: info.caps,
    spec_description: info.description
  };
}

function fetchDevices(ctx, force) {
  const mihome = ensureMihome(ctx);
  const now = Date.now();
  const ttl = Number(DEFAULTS.cache_ttl_ms);
  if (
    !force &&
    deviceCache.devices &&
    now - deviceCache.at < (isFinite(ttl) ? ttl : 30000)
  ) {
    return deviceCache.devices;
  }
  if (force) {
    specCache = {};
  }
  let rawList;
  try {
    rawList = mihome.devices();
  } catch (err) {
    const msg = miotErrorText(err);
    logComm(ctx, "获取米家设备列表失败：" + msg);
    throw new Error("获取米家设备列表失败：" + msg);
  }
  if (!Array.isArray(rawList)) {
    rawList = [];
  }
  logComm(ctx, "获取米家设备列表成功，原始设备数=" + rawList.length);

  const devices = [];
  const failedModels = {};
  for (let i = 0; i < rawList.length; i++) {
    const raw = rawList[i];
    if (!raw || typeof raw !== "object") {
      continue;
    }
    const did = String(raw.did === undefined || raw.did === null ? "" : raw.did).trim();
    if (!did) {
      continue;
    }
    const model = String(raw.model === undefined || raw.model === null ? "" : raw.model).trim();
    const name = String(raw.name === undefined || raw.name === null ? "" : raw.name).trim() || did;
    const roomName = String(raw.room_name === undefined || raw.room_name === null ? "" : raw.room_name).trim();
    const homeName = String(raw.home_name === undefined || raw.home_name === null ? "" : raw.home_name).trim();
    const spec = getSpec(ctx, mihome, model, force);
    if (!spec) {
      if (!failedModels[model]) {
        failedModels[model] = true;
        logComm(ctx, "型号 " + (model || "(空)") + " 未获取到 MIoT 规格，设备“" + name + "”已标记为暂不支持并跳过");
      }
      continue;
    }
    const device = buildDevice(raw, did, name, model, roomName, homeName, spec);
    if (device) {
      devices.push(device);
    }
  }
  deviceCache = { at: now, devices: devices };
  let controllable = 0;
  let queryable = 0;
  let unsupported = 0;
  for (let i = 0; i < devices.length; i++) {
    if (!devices[i].supported) {
      unsupported++;
      continue;
    }
    if (devices[i].controllable) {
      controllable++;
    }
    if (devices[i].queryable) {
      queryable++;
    }
  }
  logComm(
    ctx,
    "解析米家设备成功，设备总数=" + devices.length +
    "，可控=" + controllable +
    "，可查询=" + queryable +
    "，暂不支持=" + unsupported
  );
  return devices;
}

// ---------------------------------------------------------------------------
// 设备属性读写与动作
// ---------------------------------------------------------------------------

function resultIsError(item) {
  if (!item || typeof item !== "object") {
    return false;
  }
  const code = item.code;
  if (code === undefined || code === null || code === "") {
    return false;
  }
  const num = Number(code);
  if (!isFinite(num)) {
    return String(code).trim() !== "0";
  }
  return num !== 0;
}

function mihomeSet(ctx, device, entries) {
  const mihome = ensureMihome(ctx);
  if (!entries || entries.length === 0) {
    return;
  }
  const payload = [];
  const labelByRef = {};
  const descParts = [];
  for (let i = 0; i < entries.length; i++) {
    const entry = entries[i];
    const ref = entry.ref;
    const key = ref.siid + ":" + ref.piid;
    payload.push({ siid: ref.siid, piid: ref.piid, value: entry.value });
    const label = entry.label || ref.prop.type;
    labelByRef[key] = label;
    descParts.push(label + "=" + formatValueBrief(entry.value));
  }
  logComm(
    ctx,
    "设置 " + device.name + "(" + device.did + ") " +
    descParts.join(" ") + " 请求=" + formatPayload(payload)
  );
  const started = Date.now();
  let results;
  try {
    results = mihome.set(device.did, payload);
  } catch (err) {
    const msg = miotErrorText(err);
    logComm(
      ctx,
      "设置失败 " + device.name + "(" + device.did + ") 错误=" + msg +
      " 耗时=" + (Date.now() - started) + "ms"
    );
    throw new Error(msg);
  }
  const elapsed = Date.now() - started;
  const errorParts = [];
  if (Array.isArray(results)) {
    for (let i = 0; i < results.length; i++) {
      const item = results[i];
      if (!resultIsError(item)) {
        continue;
      }
      const key = item.siid + ":" + item.piid;
      const label = labelByRef[key] || ("siid " + item.siid + " piid " + item.piid);
      errorParts.push(label + "：" + (miotCodeMessage(item.code) || ("错误码 " + String(item.code))));
    }
  }
  if (errorParts.length > 0) {
    logComm(
      ctx,
      "设置失败 " + device.name + "(" + device.did + ") " + errorParts.join("；") +
      " 耗时=" + elapsed + "ms 返回=" + formatPayload(results)
    );
    throw new Error(errorParts.join("；"));
  }
  logComm(
    ctx,
    "设置成功 " + device.name + "(" + device.did + ") " +
    descParts.join(" ") + " 耗时=" + elapsed + "ms"
  );
}

function mihomeGet(ctx, device, refs) {
  const mihome = ensureMihome(ctx);
  const values = {};
  if (!refs || refs.length === 0) {
    return values;
  }
  const payload = [];
  const seen = {};
  for (let i = 0; i < refs.length; i++) {
    const ref = refs[i];
    const key = ref.siid + ":" + ref.piid;
    if (seen[key]) {
      continue;
    }
    seen[key] = true;
    payload.push({ siid: ref.siid, piid: ref.piid });
  }
  if (payload.length === 0) {
    return values;
  }
  logComm(ctx, "读取 " + device.name + "(" + device.did + ") 属性数=" + payload.length);
  const started = Date.now();
  let results;
  try {
    results = mihome.get(device.did, payload);
  } catch (err) {
    const msg = miotErrorText(err);
    logComm(
      ctx,
      "读取失败 " + device.name + "(" + device.did + ") 错误=" + msg +
      " 耗时=" + (Date.now() - started) + "ms"
    );
    throw new Error(msg);
  }
  const elapsed = Date.now() - started;
  let okCount = 0;
  const failParts = [];
  if (Array.isArray(results)) {
    for (let i = 0; i < results.length; i++) {
      const item = results[i];
      if (!item || typeof item !== "object") {
        continue;
      }
      const key = item.siid + ":" + item.piid;
      if (resultIsError(item)) {
        failParts.push(key + "：" + (miotCodeMessage(item.code) || ("错误码 " + String(item.code))));
        continue;
      }
      values[key] = item.value;
      okCount++;
    }
  }
  if (failParts.length > 0) {
    values.__errors = failParts.join("；");
  }
  logComm(
    ctx,
    "读取" + (failParts.length > 0 ? "部分失败" : "成功") + " " +
    device.name + "(" + device.did + ") 成功属性=" + okCount +
    (failParts.length > 0 ? " 失败=" + failParts.join("；") : "") +
    " 耗时=" + elapsed + "ms"
  );
  return values;
}

function invokeAction(ctx, device, actionRef, args, label) {
  const mihome = ensureMihome(ctx);
  const actionName = label || actionRef.type;
  logComm(
    ctx,
    "执行动作 " + device.name + "(" + device.did + ") " + actionName +
    " siid=" + actionRef.siid + " aiid=" + actionRef.aiid
  );
  const started = Date.now();
  try {
    if (args !== undefined && args !== null) {
      mihome.action(device.did, actionRef.siid, actionRef.aiid, args);
    } else {
      mihome.action(device.did, actionRef.siid, actionRef.aiid);
    }
  } catch (err) {
    const msg = miotErrorText(err);
    logComm(
      ctx,
      "动作失败 " + device.name + "(" + device.did + ") " + actionName +
      " 错误=" + msg + " 耗时=" + (Date.now() - started) + "ms"
    );
    throw new Error(msg);
  }
  logComm(
    ctx,
    "动作成功 " + device.name + "(" + device.did + ") " + actionName +
    " 耗时=" + (Date.now() - started) + "ms"
  );
}

// ---------------------------------------------------------------------------
// 日志与结果格式
// ---------------------------------------------------------------------------

function deviceLogLabel(device) {
  return device.name + "（" + (device.domain || device.did || "设备") + "）";
}

function logControlDevice(ctx, action, device, ok, detail) {
  if (!ctx || typeof ctx.log !== "function") {
    return;
  }
  const label = deviceLogLabel(device);
  if (ok) {
    ctx.log("控制成功：" + action + " " + label + (detail ? "（" + detail + "）" : ""));
  } else {
    ctx.log("控制失败：" + action + " " + label + (detail ? "：" + detail : ""));
  }
}

function logControlSkip(ctx, action, device, detail) {
  if (!ctx || typeof ctx.log !== "function") {
    return;
  }
  ctx.log("跳过离线或未找到设备：" + action + " " + deviceLogLabel(device) + (detail ? "：" + detail : ""));
}

function deviceIsOffline(device) {
  return Boolean(device && device.online === false);
}

function miotErrorIsOfflineOrMissing(err) {
  if (err === undefined || err === null) {
    return false;
  }
  const raw = err && err.message !== undefined && err.message !== null ? String(err.message) : String(err);
  if (/设备离线|设备不存在|设备未绑定/.test(raw)) {
    return true;
  }
  const codeMatch = /code\s*=\s*(-?\d+)/i.exec(raw);
  if (!codeMatch) {
    return false;
  }
  const code = Number(codeMatch[1]);
  return code === 1 || code === 11 || code === 905;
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

// ---------------------------------------------------------------------------
// 通用文本、数字与枚举工具
// ---------------------------------------------------------------------------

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
  if (/^-?\d+(?:\.\d+)?$/.test(raw)) {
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
    } else if (ch === "千") {
      if (current === 0) {
        current = 1;
      }
      total += current * 1000;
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

function formatNumberValue(value) {
  if (value === undefined || value === null || String(value).trim() === "") {
    return "";
  }
  const num = Number(value);
  if (!isFinite(num)) {
    return String(value).trim();
  }
  const rounded = Math.round(num * 100) / 100;
  return String(rounded);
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

function propRange(prop, fallbackMin, fallbackMax) {
  if (prop && prop.valueRange) {
    return {
      min: prop.valueRange.min,
      max: prop.valueRange.max,
      step: prop.valueRange.step || 0
    };
  }
  if (fallbackMin !== undefined && fallbackMax !== undefined) {
    return { min: fallbackMin, max: fallbackMax, step: 0 };
  }
  return null;
}

function clampNumber(value, min, max) {
  return Math.max(min, Math.min(max, value));
}

function roundToStep(value, range) {
  let v = Number(value);
  if (!isFinite(v)) {
    return value;
  }
  if (range) {
    v = clampNumber(v, range.min, range.max);
    if (range.step && range.step > 0) {
      const steps = Math.round((v - range.min) / range.step);
      v = range.min + steps * range.step;
      v = clampNumber(v, range.min, range.max);
    }
  }
  v = Math.round(v * 1000) / 1000;
  if (Math.abs(v - Math.round(v)) < 1e-9) {
    v = Math.round(v);
  }
  return v;
}

function scalePercent(prop, percent, defaultMin, defaultMax) {
  const p = clampNumber(Number(percent), 0, 100);
  const range = propRange(prop, defaultMin, defaultMax) || { min: 0, max: 100, step: 0 };
  if (range.max === 100 && (range.min === 0 || range.min === 1)) {
    return roundToStep(clampNumber(Math.round(p), range.min, 100), range);
  }
  const raw = range.min + ((range.max - range.min) * p) / 100;
  return roundToStep(raw, range);
}

function valueToPercent(prop, value) {
  const num = Number(value);
  if (!isFinite(num)) {
    return String(value);
  }
  const range = propRange(prop, 0, 100);
  if (!range) {
    return formatNumberValue(num);
  }
  if (range.min === 0 && range.max === 100) {
    return formatNumberValue(num);
  }
  if (range.max === 100 && range.min === 1) {
    return formatNumberValue(num);
  }
  if (range.max === range.min) {
    return "0";
  }
  return formatNumberValue(((num - range.min) * 100) / (range.max - range.min));
}

function entryDisplayLabel(entry) {
  if (!entry) {
    return "";
  }
  const d = String(entry.description === undefined || entry.description === null ? "" : entry.description).trim();
  const c = String(entry.comment === undefined || entry.comment === null ? "" : entry.comment).trim();
  if (hasCJK(c)) {
    return c;
  }
  if (hasCJK(d)) {
    return d;
  }
  return d || c || String(entry.value);
}

function valueEntryFor(prop, value) {
  if (!prop || !prop.valueList) {
    return null;
  }
  for (let i = 0; i < prop.valueList.length; i++) {
    const entry = prop.valueList[i];
    if (String(entry.value) === String(value)) {
      return entry;
    }
    if (
      value !== undefined && value !== null && value !== "" &&
      isFinite(Number(value)) && isFinite(Number(entry.value)) &&
      Number(entry.value) === Number(value)
    ) {
      return entry;
    }
  }
  return null;
}

function localizeEnumLabel(propType, rawText) {
  const raw = String(rawText === undefined || rawText === null ? "" : rawText).trim();
  if (!raw || hasCJK(raw)) {
    return raw;
  }
  const pt = String(propType || "").toLowerCase();
  const l = raw.toLowerCase().replace(/[_\-]+/g, " ").replace(/\s+/g, " ");
  if (pt === "color-temperature" || pt === "color-temp") {
    if (l.indexOf("warm") >= 0) {
      return "暖光";
    }
    if (l.indexOf("cool") >= 0 || l.indexOf("cold") >= 0) {
      return "冷光";
    }
    if (
      l.indexOf("neutral") >= 0 ||
      l.indexOf("natural") >= 0 ||
      l.indexOf("daylight") >= 0 ||
      l.indexOf("white") >= 0
    ) {
      return "中性光";
    }
    return raw;
  }
  if (/back home|return|recharg|charging/.test(l)) {
    return "回充中";
  }
  if (/full/.test(l)) {
    return "已充满";
  }
  if (/clean|sweep/.test(l)) {
    return "清扫中";
  }
  if (/pause/.test(l)) {
    return "已暂停";
  }
  if (/stop/.test(l)) {
    return "已停止";
  }
  if (/sleep/.test(l)) {
    return "睡眠";
  }
  if (/idle|standby/.test(l)) {
    return "空闲";
  }
  if (/error|fault/.test(l)) {
    return "故障";
  }
  if (l === "opening") {
    return "正在打开";
  }
  if (l === "closing") {
    return "正在关闭";
  }
  if (l === "open" || l === "opened") {
    return "打开";
  }
  if (l === "close" || l === "closed") {
    return "关闭";
  }
  if (/^(auto|automatic|smart)$/.test(l)) {
    return "自动";
  }
  if (/^(silent|quiet|mute)$/.test(l)) {
    return "静音";
  }
  if (/^(strong|turbo|powerful|boost)$/.test(l)) {
    return "强力";
  }
  if (/^(cool|cooling)$/.test(l)) {
    return "制冷";
  }
  if (/^(heat|heating|hot)$/.test(l)) {
    return "制热";
  }
  if (/^(dry|drying|dehumidify|dehumidification)$/.test(l)) {
    return "除湿";
  }
  if (/^(fan|fan only|wind|blow)$/.test(l)) {
    return "送风";
  }
  if (/^(ventilate|ventilation|vent|exhaust)$/.test(l)) {
    return "换气";
  }
  if (l === "warm") {
    return "暖风";
  }
  if (/^(natural|nature)$/.test(l)) {
    return "自然风";
  }
  if (/^(standard|normal)$/.test(l)) {
    return "标准";
  }
  if (/^(eco|energy saving|energy)$/.test(l)) {
    return "节能";
  }
  if (/^(comfort|comfortable)$/.test(l)) {
    return "舒适";
  }
  if (/^(medium low|mid low|low medium|low mid)$/.test(l)) {
    return "中低";
  }
  if (/^(medium high|mid high|high medium|high mid)$/.test(l)) {
    return "中高";
  }
  if (/^(low|lowest|low speed|slow|level ?1|gear ?1)$/.test(l)) {
    return "低速";
  }
  if (/^(medium|mid|middle|med|medium speed|level ?2|gear ?2)$/.test(l)) {
    return "中速";
  }
  if (/^(high|highest|high speed|fast|level ?3|gear ?3)$/.test(l)) {
    return "高速";
  }
  if (/^(on|true|enable|enabled)$/.test(l)) {
    return "开启";
  }
  if (/^(off|false|disable|disabled)$/.test(l)) {
    return "关闭";
  }
  return raw;
}

function enumValueText(prop, value) {
  const entry = valueEntryFor(prop, value);
  if (entry) {
    const label = localizeEnumLabel(prop ? prop.type : "", entryDisplayLabel(entry));
    if (label) {
      return label;
    }
  }
  const num = formatNumberValue(value);
  return num !== "" ? num : String(value);
}

function normalizeEnumText(value) {
  let t = String(value === undefined || value === null ? "" : value).trim().toLowerCase();
  t = t.replace(/^[把将]/, "");
  t = t.replace(/^(?:一下)/, "");
  t = t.replace(/(?:模式|风速|风量|档位)$/g, "");
  t = t.replace(/^(?:调到|调成|调节到|调节至|切换到|切换成|切换至|设置为|设为|开到)$/, "");
  return t.trim();
}

function escapeRegExp(value) {
  return String(value).replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

function containsKeyword(text, keyword) {
  if (!text || !keyword) {
    return false;
  }
  const src = String(text).toLowerCase();
  const kw = String(keyword).toLowerCase();
  if (/^[a-z0-9-]+$/.test(kw)) {
    const re = new RegExp("(^|[^a-z0-9])" + escapeRegExp(kw) + "($|[^a-z0-9])");
    return re.test(src);
  }
  return src.indexOf(kw) >= 0;
}

function enumKeywordsFor(input) {
  const out = [];
  const seen = {};
  const push = function (word) {
    const w = String(word === undefined || word === null ? "" : word).trim().toLowerCase();
    if (!w || seen[w]) {
      return;
    }
    seen[w] = true;
    out.push(w);
  };
  const base = String(input === undefined || input === null ? "" : input).trim().toLowerCase();
  if (!base) {
    return out;
  }
  push(base);
  for (let i = 0; i < ENUM_SYNONYMS.length; i++) {
    const key = ENUM_SYNONYMS[i][0];
    const syns = ENUM_SYNONYMS[i][1];
    if (base.indexOf(key) >= 0) {
      push(key);
      for (let j = 0; j < syns.length; j++) {
        push(syns[j]);
      }
    }
  }
  return out;
}

function findEnumEntry(prop, rawLabel) {
  if (!prop || !prop.valueList || prop.valueList.length === 0) {
    return null;
  }
  const input = normalizeEnumText(rawLabel);
  if (!input) {
    return null;
  }
  const inputNoSpace = input.replace(/\s+/g, "");
  const keywords = enumKeywordsFor(input);
  let best = null;
  let bestScore = 0;
  for (let i = 0; i < prop.valueList.length; i++) {
    const entry = prop.valueList[i];
    const desc = String(entry.description === undefined || entry.description === null ? "" : entry.description).trim().toLowerCase();
    const comment = String(entry.comment === undefined || entry.comment === null ? "" : entry.comment).trim().toLowerCase();
    const label = entryDisplayLabel(entry).toLowerCase();
    const textAll = (desc + " " + comment + " " + label).toLowerCase();
    const textNoSpace = textAll.replace(/\s+/g, "");
    let score = 0;
    if (desc === input || comment === input || label === input) {
      score = 200;
    } else if (textNoSpace === inputNoSpace) {
      score = 180;
    } else if (input.length >= 2 && (desc.indexOf(input) >= 0 || comment.indexOf(input) >= 0 || label.indexOf(input) >= 0)) {
      score = 150;
    } else if (desc.length >= 2 && input.indexOf(desc) >= 0) {
      score = 120;
    }
    let kwHits = 0;
    for (let k = 0; k < keywords.length; k++) {
      const kw = keywords[k];
      if (
        containsKeyword(desc, kw) ||
        containsKeyword(comment, kw) ||
        containsKeyword(label, kw) ||
        containsKeyword(textNoSpace, kw.replace(/\s+/g, ""))
      ) {
        kwHits++;
        if (desc === kw || comment === kw || label === kw) {
          score += 10;
        }
      }
    }
    if (kwHits > 0) {
      score += kwHits * 25;
    }
    if (score > bestScore) {
      bestScore = score;
      best = entry;
    }
  }
  return bestScore > 0 ? best : null;
}

function preferredDisplayLabel(entry, fallback, propType) {
  const label = localizeEnumLabel(propType, entryDisplayLabel(entry));
  if (hasCJK(label)) {
    return label;
  }
  if (hasCJK(fallback)) {
    return String(fallback).trim();
  }
  return label || String(fallback || "").trim();
}

// ---------------------------------------------------------------------------
// 设备查找、别名、设备组、房间批量与多设备解析
// ---------------------------------------------------------------------------

function deviceNameCandidates(device) {
  const names = [normalizeName(device.name)];
  if (device.room_name && device.name) {
    names.push(normalizeName(device.room_name + device.name));
  }
  if (device.did) {
    names.push(normalizeName(device.did));
  }
  return names;
}

function scoreDevice(query, device) {
  const q = normalizeName(query);
  if (!q) {
    return 0;
  }
  let best = 0;
  const names = deviceNameCandidates(device);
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

function aliasTargetList(ctx, devices, cleanName) {
  const q = normalizeName(cleanName);
  const aliases = configuredAliases(ctx);
  const entityIDs = {};
  for (let i = 0; i < devices.length; i++) {
    entityIDs[devices[i].entity_id] = true;
  }
  const keys = Object.keys(aliases);
  // 新格式：{ did/entity_id: "别名" }（多个设备可使用同一别名，别名值也可以是数组）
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
  // 兼容旧格式：{ "别名": "did" 或 ["did1", "did2"] }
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

function resolveAliasEntities(devices, targets) {
  const resolved = [];
  const seen = {};
  for (let i = 0; i < targets.length; i++) {
    const target = String(targets[i] || "").trim();
    if (!target) {
      continue;
    }
    let found = null;
    for (let j = 0; j < devices.length; j++) {
      if (devices[j].entity_id === target || (devices[j].did && devices[j].did === target)) {
        found = devices[j];
        break;
      }
    }
    if (!found) {
      for (let j = 0; j < devices.length; j++) {
        if (
          normalizeName(devices[j].name) === normalizeName(target) ||
          normalizeName(devices[j].did) === normalizeName(target)
        ) {
          found = devices[j];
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

function aliasNamesByEntity(ctx, devices) {
  const aliases = configuredAliases(ctx);
  const stateIDs = {};
  for (let i = 0; i < devices.length; i++) {
    stateIDs[devices[i].entity_id] = true;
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

function resolveGroupMembers(ctx, devices, targets, visitedGroups) {
  visitedGroups = visitedGroups || {};
  const deviceByID = {};
  for (let i = 0; i < devices.length; i++) {
    deviceByID[devices[i].entity_id] = devices[i];
  }
  const resolved = [];
  const seen = {};
  const addDevice = function (device) {
    if (!device || seen[device.entity_id]) {
      return false;
    }
    seen[device.entity_id] = true;
    resolved.push(device);
    return true;
  };

  for (let i = 0; i < targets.length; i++) {
    const ref = String(targets[i] === undefined || targets[i] === null ? "" : targets[i]).trim();
    if (!ref) {
      continue;
    }
    if (deviceByID[ref]) {
      addDevice(deviceByID[ref]);
      continue;
    }
    const nestedTargets = groupTargetsFor(ctx, ref);
    if (nestedTargets) {
      const groupKey = normalizeName(ref);
      if (!visitedGroups[groupKey]) {
        visitedGroups[groupKey] = true;
        const nested = resolveGroupMembers(ctx, devices, nestedTargets, visitedGroups);
        for (let j = 0; j < nested.length; j++) {
          addDevice(nested[j]);
        }
      }
      continue;
    }
    const aliasTargets = aliasTargetList(ctx, devices, ref);
    if (aliasTargets) {
      const viaAlias = resolveAliasEntities(devices, aliasTargets);
      if (viaAlias.length > 0) {
        for (let j = 0; j < viaAlias.length; j++) {
          addDevice(viaAlias[j]);
        }
        continue;
      }
    }
    const norm = normalizeName(ref);
    if (!norm) {
      continue;
    }
    let matched = false;
    for (let j = 0; j < devices.length; j++) {
      const device = devices[j];
      if (
        normalizeName(device.name) === norm ||
        normalizeName(device.did) === norm
      ) {
        addDevice(device);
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

function candidateLabels(device, aliasMap) {
  const labels = [device.name];
  if (device.room_name) {
    labels.push(device.room_name);
    if (device.name) {
      labels.push(device.room_name + device.name);
    }
  }
  if (device.did) {
    labels.push(device.did);
  }
  const aliases = aliasMap && aliasMap[device.entity_id] ? aliasMap[device.entity_id] : [];
  for (let i = 0; i < aliases.length; i++) {
    labels.push(aliases[i]);
  }
  return labels;
}

function deviceMatchesAggregateDomain(device, intent) {
  if (!device.supported) {
    return false;
  }
  if (!intent.category) {
    return Boolean(device.controllable);
  }
  const domains = intent.domains || [];
  for (let i = 0; i < domains.length; i++) {
    const domain = domains[i];
    if (domain === "__controllable__") {
      if (device.controllable) {
        return true;
      }
      continue;
    }
    if (Object.prototype.hasOwnProperty.call(CATEGORY_SPECIAL, domain)) {
      if (CATEGORY_SPECIAL[domain](device)) {
        return true;
      }
      continue;
    }
    if (device.kind === domain) {
      return true;
    }
  }
  return false;
}

function resolveAggregateDevices(devices, intent, aliasMap) {
  const matched = [];
  for (let i = 0; i < devices.length; i++) {
    const device = devices[i];
    if (!deviceMatchesAggregateDomain(device, intent)) {
      continue;
    }
    if (intent.roomNorm) {
      const labels = candidateLabels(device, aliasMap);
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
    matched.push(device);
  }
  return matched;
}

function resolveAggregateDevicesWithGroups(ctx, devices, intent, aliasMap) {
  const matched = resolveAggregateDevices(devices, intent, aliasMap);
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
  const members = resolveGroupMembers(ctx, devices, roomGroupTargets, {});
  for (let i = 0; i < members.length; i++) {
    const member = members[i];
    if (seen[member.entity_id]) {
      continue;
    }
    if (deviceMatchesAggregateDomain(member, intent)) {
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
  return "没有找到可控的米家设备";
}

function rankDevices(devices, cleanName, includeAllDomains) {
  const matches = [];
  for (let i = 0; i < devices.length; i++) {
    const device = devices[i];
    if (!device.supported) {
      continue;
    }
    if (!includeAllDomains && !device.controllable) {
      continue;
    }
    if (includeAllDomains && !device.controllable && !device.queryable) {
      continue;
    }
    const score = scoreDevice(cleanName, device);
    if (score > 0) {
      matches.push({ device: device, score: score });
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

function resolveMultiDevices(ctx, rawName, includeAllDomains) {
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
        const device = list[j];
        if (!seen[device.entity_id]) {
          seen[device.entity_id] = true;
          resolved.push(device);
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
  const multi = resolveMultiDevices(ctx, rawName, includeAllDomains);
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
  let devices = filterAccessibleList(ctx, fetchDevices(ctx, false));

  // 1. 设备组优先：把组内所有设备一起返回。
  const groupTargets = groupTargetsFor(ctx, name);
  if (groupTargets) {
    let resolved = resolveGroupMembers(ctx, devices, groupTargets, {});
    if (resolved.length === 0) {
      devices = filterAccessibleList(ctx, fetchDevices(ctx, true));
      resolved = resolveGroupMembers(ctx, devices, groupTargets, {});
    }
    if (resolved.length === 0) {
      logMissingTarget(ctx, "设备组“" + name + "”中没有找到可用设备");
      return resolved;
    }
    return resolved;
  }

  const aliasTargets = aliasTargetList(ctx, devices, name);
  if (aliasTargets) {
    let resolved = resolveAliasEntities(devices, aliasTargets);
    if (resolved.length === 0) {
      devices = filterAccessibleList(ctx, fetchDevices(ctx, true));
      resolved = resolveAliasEntities(devices, aliasTargets);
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
    aliasMap = aliasNamesByEntity(ctx, devices);
    let aggregated = resolveAggregateDevicesWithGroups(ctx, devices, intent, aliasMap);
    if (aggregated.length === 0) {
      devices = filterAccessibleList(ctx, fetchDevices(ctx, true));
      aliasMap = aliasNamesByEntity(ctx, devices);
      aggregated = resolveAggregateDevicesWithGroups(ctx, devices, intent, aliasMap);
    }
    if (aggregated.length === 0) {
      logMissingTarget(ctx, aggregateMissingMessage(intent));
      return aggregated;
    }
    return aggregated;
  }

  let matches = rankDevices(devices, name, includeAllDomains);
  if (matches.length === 0) {
    // 设备可能是刚添加到米家的，强制刷新一次缓存再查找。
    devices = filterAccessibleList(ctx, fetchDevices(ctx, true));
    matches = rankDevices(devices, name, includeAllDomains);
    if (matches.length === 0 && intent && (intent.category || intent.roomNorm)) {
      aliasMap = aliasNamesByEntity(ctx, devices);
      const aggregated = resolveAggregateDevicesWithGroups(ctx, devices, intent, aliasMap);
      if (aggregated.length > 0) {
        return aggregated;
      }
    }
    if (matches.length === 0) {
      logMissingTarget(ctx, "没有找到名为“" + name + "”的米家设备");
      return [];
    }
  }
  const topScore = matches[0].score;
  const top = [];
  for (let i = 0; i < matches.length; i++) {
    if (matches[i].score === topScore) {
      top.push(matches[i].device);
    }
  }
  // “餐厅灯”“客厅灯”没有精确同名设备时，按房间 + 类别批量匹配。
  if (topScore < 1000 && intent && (intent.category || intent.roomNorm)) {
    aliasMap = aliasNamesByEntity(ctx, devices);
    const aggregated = resolveAggregateDevicesWithGroups(ctx, devices, intent, aliasMap);
    if (aggregated.length > 0) {
      return aggregated;
    }
  }
  if (top.length > 1) {
    const labels = [];
    for (let i = 0; i < top.length && i < 4; i++) {
      labels.push(top[i].name + "（" + top[i].domain + "）");
    }
    const suffix = top.length > 4 ? " 等" : "";
    throw new Error("“" + name + "”匹配到多个设备：" + labels.join("、") + suffix + "，请说得更具体");
  }
  return [matches[0].device];
}

// ---------------------------------------------------------------------------
// 状态展示
// ---------------------------------------------------------------------------

function getRefValue(values, ref) {
  if (!ref) {
    return undefined;
  }
  return values[ref.siid + ":" + ref.piid];
}

function refKey(ref) {
  return ref ? ref.siid + ":" + ref.piid : "";
}

function isOnValue(onOff, value) {
  if (value === true || value === 1) {
    return true;
  }
  if (value === false || value === 0) {
    return false;
  }
  const s = String(value === undefined || value === null ? "" : value).trim().toLowerCase();
  if (s === "true" || s === "1" || s === "on" || s === "open" || s === "开启" || s === "打开") {
    return true;
  }
  if (s === "false" || s === "0" || s === "off" || s === "close" || s === "关闭") {
    return false;
  }
  if (onOff) {
    if (onOff.onValue !== undefined && String(onOff.onValue) === s) {
      return true;
    }
    if (onOff.offValue !== undefined && String(onOff.offValue) === s) {
      return false;
    }
  }
  return false;
}

function powerStateText(onOff, value) {
  if (value === undefined || value === null || String(value).trim() === "") {
    return "未知";
  }
  return isOnValue(onOff, value) ? "开启" : "关闭";
}

function coverStatusText(prop, value) {
  const entry = valueEntryFor(prop, value);
  const label = entry ? localizeEnumLabel(prop ? prop.type : "", entryDisplayLabel(entry)) : "";
  const text = label || String(value);
  const l = text.toLowerCase();
  if (/opening|正在打开/.test(l)) {
    return "正在打开";
  }
  if (/closing|正在关闭/.test(l)) {
    return "正在关闭";
  }
  if (/pause|stop|暂停|停止/.test(l)) {
    return "已停止";
  }
  if (/open|打开|开启/.test(l)) {
    return "打开";
  }
  if (/clos|关闭|合上/.test(l)) {
    return "关闭";
  }
  return label || formatNumberValue(value);
}

function vacuumStatusText(prop, value) {
  const entry = valueEntryFor(prop, value);
  const label = entry ? localizeEnumLabel(prop ? prop.type : "", entryDisplayLabel(entry)) : "";
  const text = label || String(value);
  const l = text.toLowerCase();
  if (/charg|回充/.test(l)) {
    return "回充中";
  }
  if (/full|充满/.test(l)) {
    return "已充满";
  }
  if (/clean|sweep|清扫/.test(l)) {
    return "清扫中";
  }
  if (/pause|暂停/.test(l)) {
    return "已暂停";
  }
  if (/idle|standby|空闲|待机/.test(l)) {
    return "空闲";
  }
  if (/error|fault|故障/.test(l)) {
    return "故障";
  }
  return label || formatNumberValue(value);
}

function formatColorTemp(prop, value) {
  const entry = valueEntryFor(prop, value);
  if (entry) {
    const label = localizeEnumLabel(prop ? prop.type : "color-temperature", entryDisplayLabel(entry));
    if (label) {
      return label;
    }
  }
  return formatNumberValue(value) + "K";
}

function sensorValueText(ref, value) {
  const prop = ref.prop;
  const type = prop.type;
  if (type === "occupancy-status" || type === "motion-state") {
    const s = String(value === undefined || value === null ? "" : value).trim().toLowerCase();
    const on = value === true || s === "true" || s === "1" || s === "on" || s === "有人";
    return on ? "有人" : "无人";
  }
  if (type === "contact-state") {
    const s = String(value === undefined || value === null ? "" : value).trim().toLowerCase();
    const on = value === true || s === "true" || s === "1" || s === "on";
    return on ? "检测到" : "未检测到";
  }
  if (String(prop.format || "").toLowerCase() === "bool") {
    const s = String(value === undefined || value === null ? "" : value).trim().toLowerCase();
    const on = value === true || s === "true" || s === "1";
    return on ? "是" : "否";
  }
  if (prop.valueList && prop.valueList.length > 0) {
    return enumValueText(prop, value);
  }
  const num = formatNumberValue(value);
  const text = num !== "" ? num : String(value);
  return text + (ref.sensorUnit ? ref.sensorUnit : "");
}

function sensorReadings(device, values, shownKeys) {
  const readings = [];
  const sensors = device.caps && device.caps.sensors ? device.caps.sensors : [];
  for (let i = 0; i < sensors.length; i++) {
    const ref = sensors[i];
    const key = refKey(ref);
    if (shownKeys && shownKeys[key]) {
      continue;
    }
    const value = values[key];
    if (value === undefined || value === null || String(value).trim() === "") {
      continue;
    }
    const label = ref.sensorLabel || (SENSOR_PROP_TYPES[ref.prop.type] ? SENSOR_PROP_TYPES[ref.prop.type].label : ref.prop.type);
    const text = sensorValueText(ref, value);
    if (ref.prop.type === "occupancy-status" || ref.prop.type === "motion-state") {
      readings.push(label + text);
    } else if (ref.prop.type === "contact-state") {
      readings.push(label + text);
    } else {
      readings.push(label + text);
    }
  }
  return readings;
}

function collectQueryRefs(device) {
  const refs = [];
  const seen = {};
  const add = function (ref) {
    if (!ref) {
      return;
    }
    const key = refKey(ref);
    if (seen[key]) {
      return;
    }
    seen[key] = true;
    refs.push(ref);
  };
  const caps = device.caps;
  if (device.kind === "cover") {
    if (caps.cover) {
      add(caps.cover.status);
      add(caps.cover.currentPosition);
      add(caps.cover.targetPosition);
      if (caps.cover.motorControl && caps.cover.motorControl.prop.readable) {
        add(caps.cover.motorControl);
      }
    }
    add(caps.onOff ? caps.onOff.ref : null);
  } else if (device.kind === "vacuum") {
    if (caps.vacuum) {
      add(caps.vacuum.status);
      add(caps.vacuum.battery);
    }
    add(caps.onOff ? caps.onOff.ref : null);
  } else {
    if (caps.onOff) {
      add(caps.onOff.ref);
    }
    add(caps.brightness);
    add(caps.colorTemp);
    add(caps.mode);
    add(caps.targetTemp);
    add(caps.fanLevel);
    add(caps.targetHumidity);
    add(caps.currentTemp);
    add(caps.currentHumidity);
  }
  const sensors = caps.sensors || [];
  for (let i = 0; i < sensors.length; i++) {
    add(sensors[i]);
  }
  return refs;
}

function describeDeviceState(device, values) {
  const caps = device.caps;
  const label = device.name;
  const shownKeys = {};
  const markShown = function (ref) {
    if (ref) {
      shownKeys[refKey(ref)] = true;
    }
  };

  if (device.kind === "sensor") {
    const readings = sensorReadings(device, values, shownKeys);
    if (readings.length === 0) {
      return label + "当前暂无读数";
    }
    return label + "当前：" + readings.join("，");
  }

  let parts = [];

  if (device.kind === "cover") {
    const cover = caps.cover || {};
    if (cover.status) {
      const sv = getRefValue(values, cover.status);
      if (sv !== undefined && sv !== null && String(sv).trim() !== "") {
        const statusText = coverStatusText(cover.status.prop, sv);
        if (statusText) {
          parts.push(statusText);
        }
        markShown(cover.status);
      }
    }
    if (cover.currentPosition) {
      const cv = getRefValue(values, cover.currentPosition);
      if (cv !== undefined && cv !== null && String(cv).trim() !== "") {
        parts.push("位置" + valueToPercent(cover.currentPosition.prop, cv) + "%");
        markShown(cover.currentPosition);
      }
    }
    if (cover.motorControl && parts.length === 0) {
      const mv = getRefValue(values, cover.motorControl);
      if (mv !== undefined && mv !== null && String(mv).trim() !== "") {
        parts.push("状态" + enumValueText(cover.motorControl.prop, mv));
        markShown(cover.motorControl);
      }
    }
    if (parts.length === 0 && caps.onOff) {
      const ov = getRefValue(values, caps.onOff.ref);
      if (ov !== undefined && ov !== null && String(ov).trim() !== "") {
        parts.push(powerStateText(caps.onOff, ov));
        markShown(caps.onOff.ref);
      }
    }
    if (parts.length === 0 && cover.targetPosition) {
      const tv = getRefValue(values, cover.targetPosition);
      if (tv !== undefined && tv !== null && String(tv).trim() !== "") {
        parts.push("目标位置" + valueToPercent(cover.targetPosition.prop, tv) + "%");
        markShown(cover.targetPosition);
      }
    }
    const extraCover = sensorReadings(device, values, shownKeys);
    if (extraCover.length > 0) {
      parts = parts.concat(extraCover);
    }
    if (parts.length === 0) {
      return label + "当前状态未知";
    }
    return label + "当前状态：" + parts.join("，");
  }

  if (device.kind === "vacuum") {
    const vac = caps.vacuum || {};
    if (vac.status) {
      const sv = getRefValue(values, vac.status);
      if (sv !== undefined && sv !== null && String(sv).trim() !== "") {
        const statusText = vacuumStatusText(vac.status.prop, sv);
        if (statusText) {
          parts.push(statusText);
        }
        markShown(vac.status);
      }
    }
    if (vac.battery) {
      const bv = getRefValue(values, vac.battery);
      if (bv !== undefined && bv !== null && String(bv).trim() !== "") {
        parts.push("电量" + formatNumberValue(bv) + "%");
        markShown(vac.battery);
      }
    }
    const extraVac = sensorReadings(device, values, shownKeys);
    if (extraVac.length > 0) {
      parts = parts.concat(extraVac);
    }
    if (parts.length === 0) {
      return label + "当前状态未知";
    }
    return label + "当前状态：" + parts.join("，");
  }

  let powerKnown = false;
  let powerOn = false;
  if (caps.onOff) {
    const onv = getRefValue(values, caps.onOff.ref);
    if (onv !== undefined && onv !== null && String(onv).trim() !== "") {
      powerKnown = true;
      powerOn = isOnValue(caps.onOff, onv);
      parts.push(powerStateText(caps.onOff, onv));
      markShown(caps.onOff.ref);
    }
  }
  const active = !powerKnown || powerOn;
  if (active) {
    if (caps.brightness) {
      const bv = getRefValue(values, caps.brightness);
      if (bv !== undefined && bv !== null && String(bv).trim() !== "") {
        parts.push("亮度" + valueToPercent(caps.brightness.prop, bv) + "%");
        markShown(caps.brightness);
      }
    }
    if (caps.colorTemp) {
      const cv = getRefValue(values, caps.colorTemp);
      if (cv !== undefined && cv !== null && String(cv).trim() !== "") {
        parts.push("色温" + formatColorTemp(caps.colorTemp.prop, cv));
        markShown(caps.colorTemp);
      }
    }
    if (caps.mode) {
      const mv = getRefValue(values, caps.mode);
      if (mv !== undefined && mv !== null && String(mv).trim() !== "") {
        parts.push("模式" + enumValueText(caps.mode.prop, mv));
        markShown(caps.mode);
      }
    }
    if (caps.fanLevel) {
      const fv = getRefValue(values, caps.fanLevel);
      if (fv !== undefined && fv !== null && String(fv).trim() !== "") {
        parts.push("风速" + enumValueText(caps.fanLevel.prop, fv));
        markShown(caps.fanLevel);
      }
    }
  }
  if (caps.currentTemp) {
    const tv = getRefValue(values, caps.currentTemp);
    if (tv !== undefined && tv !== null && String(tv).trim() !== "") {
      parts.push("当前温度" + formatNumberValue(tv) + "度");
      markShown(caps.currentTemp);
    }
  }
  if (caps.targetTemp) {
    const tt = getRefValue(values, caps.targetTemp);
    if (tt !== undefined && tt !== null && String(tt).trim() !== "") {
      parts.push("目标温度" + formatNumberValue(tt) + "度");
      markShown(caps.targetTemp);
    }
  }
  if (caps.currentHumidity) {
    const ch = getRefValue(values, caps.currentHumidity);
    if (ch !== undefined && ch !== null && String(ch).trim() !== "") {
      parts.push("当前湿度" + formatNumberValue(ch) + "%");
      markShown(caps.currentHumidity);
    }
  }
  if (caps.targetHumidity) {
    const th = getRefValue(values, caps.targetHumidity);
    if (th !== undefined && th !== null && String(th).trim() !== "") {
      parts.push("目标湿度" + formatNumberValue(th) + "%");
      markShown(caps.targetHumidity);
    }
  }
  const extraSensors = sensorReadings(device, values, shownKeys);
  if (extraSensors.length > 0) {
    parts = parts.concat(extraSensors);
  }
  if (parts.length === 0) {
    return label + "当前状态未知";
  }
  return label + "当前状态：" + parts.join("，");
}

// ---------------------------------------------------------------------------
// 控制逻辑
// ---------------------------------------------------------------------------

function powerOnEntry(device) {
  if (device.caps.onOff) {
    return {
      ref: device.caps.onOff.ref,
      value: device.caps.onOff.onValue,
      label: "开关"
    };
  }
  return null;
}

function performCoverToggle(ctx, device, on) {
  const cover = device.caps.cover;
  if (cover && cover.motorControl) {
    const v = on ? cover.openValue : cover.closeValue;
    if (v !== null && v !== undefined) {
      mihomeSet(ctx, device, [{
        ref: cover.motorControl,
        value: v,
        label: "电机控制"
      }]);
      return "电机控制=" + (on ? "打开" : "关闭");
    }
  }
  if (cover && cover.targetPosition) {
    const v = scalePercent(cover.targetPosition.prop, on ? 100 : 0, 0, 100);
    mihomeSet(ctx, device, [{
      ref: cover.targetPosition,
      value: v,
      label: "目标位置"
    }]);
    return "目标位置=" + (on ? "100%" : "0%");
  }
  if (device.caps.onOff) {
    mihomeSet(ctx, device, [{
      ref: device.caps.onOff.ref,
      value: on ? device.caps.onOff.onValue : device.caps.onOff.offValue,
      label: "开关"
    }]);
    return "开关=" + (on ? "开" : "关");
  }
  const act = on ? device.caps.onAction : device.caps.offAction;
  if (act) {
    invokeAction(ctx, device, act, null, on ? "打开窗帘" : "关闭窗帘");
    return "动作 " + act.type;
  }
  throw new Error("该窗帘不支持开关控制");
}

function performToggle(ctx, device, on) {
  if (device.kind === "cover") {
    return performCoverToggle(ctx, device, on);
  }
  if (device.kind === "vacuum") {
    const vac = device.caps.vacuum;
    const actionRef = on ? (vac ? vac.startSweep : null) : (vac ? vac.stopSweep : null);
    if (!actionRef) {
      throw new Error(on ? "该扫地机器人不支持启动清扫" : "该扫地机器人不支持停止清扫");
    }
    invokeAction(ctx, device, actionRef, null, on ? "开始清扫" : "停止清扫");
    return "动作 " + actionRef.type;
  }
  if (device.caps.onOff) {
    mihomeSet(ctx, device, [{
      ref: device.caps.onOff.ref,
      value: on ? device.caps.onOff.onValue : device.caps.onOff.offValue,
      label: "开关"
    }]);
    return "开关=" + (on ? "开" : "关");
  }
  const act = on ? device.caps.onAction : device.caps.offAction;
  if (act) {
    invokeAction(ctx, device, act, null, on ? "开启" : "关闭");
    return "动作 " + act.type;
  }
  // 浴霸等没有独立开关属性的设备：用模式切换模拟开关。
  if (device.caps.mode) {
    const modeProp = device.caps.mode.prop;
    const found = findValueListMatch(
      modeProp,
      on ? /(?:^|[^a-z])(?:heat|warm)(?:ing)?(?:$|[^a-z])|制热|暖风/i
        : /(?:^|[^a-z])(?:idle|standby)(?:$|[^a-z])|待机|空闲|关闭/i
    );
    if (found !== null && found !== undefined) {
      mihomeSet(ctx, device, [{
        ref: device.caps.mode,
        value: found,
        label: "模式"
      }]);
      return "模式=" + formatValueBrief(found);
    }
  }
  throw new Error("该设备不支持开关控制");
}

function toggleDevices(ctx, devices, on) {
  const action = on ? "开启" : "关闭";
  const successParts = [];
  let failures = devices.__failedTargets || 0;
  for (let i = 0; i < devices.length; i++) {
    const device = devices[i];
    if (deviceIsOffline(device)) {
      logControlSkip(ctx, action, device, "设备离线");
      continue;
    }
    if (!device.supported) {
      logControlDevice(ctx, action, device, false, "该设备型号暂不支持米家控制");
      failures++;
      continue;
    }
    if (!device.controllable) {
      logControlDevice(ctx, action, device, false, "不是可控设备");
      failures++;
      continue;
    }
    try {
      const detail = performToggle(ctx, device, on);
      logControlDevice(ctx, action, device, true, detail);
      if (device.kind === "vacuum") {
        successParts.push((on ? "已启动" : "已停止") + device.name);
      } else {
        successParts.push((on ? "已打开" : "已关闭") + device.name);
      }
    } catch (err) {
      if (miotErrorIsOfflineOrMissing(err)) {
        logControlSkip(ctx, action, device, miotErrorText(err));
        continue;
      }
      logControlDevice(ctx, action, device, false, miotErrorText(err));
      failures++;
    }
  }
  logControlSummary(ctx, action, successParts.length, failures);
  return formatControlResult(successParts, failures, action);
}

function parseColorTempRequest(rawValue) {
  const text = String(rawValue === undefined || rawValue === null ? "" : rawValue).trim();
  if (!text) {
    return null;
  }
  if (/暖光|暖白|暖色/.test(text)) {
    return { mode: "warm", label: "暖光" };
  }
  if (/中性光|正白|自然光/.test(text)) {
    return { mode: "neutral", label: "中性光" };
  }
  if (/冷光|冷白|冷色/.test(text)) {
    return { mode: "cool", label: "冷光" };
  }
  const num = parseNumber(text.replace(/[kK开尔文\s]/g, ""));
  if (!isFinite(num)) {
    return null;
  }
  return {
    mode: "kelvin",
    kelvin: num,
    label: formatNumberValue(Math.round(num)) + "K"
  };
}

function colorTempValueFor(ref, request) {
  const prop = ref.prop;
  if (request.mode === "kelvin") {
    if (prop.valueList && prop.valueList.length > 0) {
      let bestEntry = null;
      let bestDiff = Infinity;
      for (let i = 0; i < prop.valueList.length; i++) {
        const entry = prop.valueList[i];
        const num = Number(entry.value);
        if (!isFinite(num)) {
          continue;
        }
        const diff = Math.abs(num - request.kelvin);
        if (diff < bestDiff) {
          bestDiff = diff;
          bestEntry = entry;
        }
      }
      if (bestEntry) {
        return {
          value: bestEntry.value,
          display: formatNumberValue(bestEntry.value) + "K"
        };
      }
      return {
        value: prop.valueList[0].value,
        display: request.label
      };
    }
    const range = propRange(prop, 2000, 6500);
    const value = roundToStep(clampNumber(request.kelvin, range.min, range.max), range);
    return {
      value: value,
      display: formatNumberValue(value) + "K"
    };
  }
  if (prop.valueList && prop.valueList.length > 0) {
    const entry = findEnumEntry(prop, request.label);
    if (entry) {
      return { value: entry.value, display: request.label };
    }
    let re;
    if (request.mode === "warm") {
      re = /warm/i;
    } else if (request.mode === "cool") {
      re = /cool|cold/i;
    } else {
      re = /neutral|natural|white/i;
    }
    const matched = findValueListMatch(prop, re);
    if (matched !== null && matched !== undefined) {
      return { value: matched, display: request.label };
    }
    let index = 0;
    if (request.mode === "neutral") {
      index = Math.floor((prop.valueList.length - 1) / 2);
    } else if (request.mode === "cool") {
      index = prop.valueList.length - 1;
    }
    return { value: prop.valueList[index].value, display: request.label };
  }
  const range = propRange(prop, 2000, 6500);
  let value;
  if (request.mode === "warm") {
    value = range.min;
  } else if (request.mode === "cool") {
    value = range.max;
  } else {
    value = range.min + (range.max - range.min) * 0.4;
  }
  value = roundToStep(value, range);
  return { value: value, display: request.label };
}

function setColorTemp(ctx, rawName, rawValue) {
  const request = parseColorTempRequest(rawValue);
  if (!request) {
    throw new Error("色温数值无效：" + rawValue);
  }
  const devices = resolveEntities(ctx, rawName, false);
  const action = "设置色温至" + request.label;
  const successParts = [];
  let failures = devices.__failedTargets || 0;
  for (let i = 0; i < devices.length; i++) {
    const device = devices[i];
    if (deviceIsOffline(device)) {
      logControlSkip(ctx, action, device, "设备离线");
      continue;
    }
    if (!device.supported || !device.caps.colorTemp) {
      logControlDevice(ctx, action, device, false, "不是色温灯，不能调节色温");
      failures++;
      continue;
    }
    const resolved = colorTempValueFor(device.caps.colorTemp, request);
    const entries = [];
    const onEntry = powerOnEntry(device);
    if (onEntry) {
      entries.push(onEntry);
    }
    entries.push({
      ref: device.caps.colorTemp,
      value: resolved.value,
      label: "色温"
    });
    try {
      mihomeSet(ctx, device, entries);
    } catch (err) {
      if (miotErrorIsOfflineOrMissing(err)) {
        logControlSkip(ctx, action, device, miotErrorText(err));
        continue;
      }
      logControlDevice(ctx, action, device, false, miotErrorText(err));
      failures++;
      continue;
    }
    logControlDevice(ctx, action, device, true, "色温=" + formatValueBrief(resolved.value));
    successParts.push("已将" + device.name + "色温调至" + resolved.display);
  }
  logControlSummary(ctx, action, successParts.length, failures);
  return formatControlResult(successParts, failures, "调节成功");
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
  const devices = resolveEntities(ctx, rawName, false);
  // 对窗帘设备，兼容“把客厅窗帘调到 50%”这类口令。
  let allCovers = devices.length > 0;
  for (let i = 0; i < devices.length; i++) {
    if (devices[i].kind !== "cover") {
      allCovers = false;
      break;
    }
  }
  if (allCovers) {
    return setCoverPosition(ctx, rawName, rawValue);
  }
  const action = percent === 0 ? "关闭" : "调节亮度至" + percent + "%";
  const successParts = [];
  let failures = devices.__failedTargets || 0;
  for (let i = 0; i < devices.length; i++) {
    const device = devices[i];
    if (deviceIsOffline(device)) {
      logControlSkip(ctx, action, device, "设备离线");
      continue;
    }
    if (!device.supported || !device.caps.brightness) {
      logControlDevice(ctx, action, device, false, "不是调光灯，不能调节亮度");
      failures++;
      continue;
    }
    const entries = [];
    if (percent === 0) {
      if (device.caps.onOff) {
        entries.push({
          ref: device.caps.onOff.ref,
          value: device.caps.onOff.offValue,
          label: "开关"
        });
      } else {
        entries.push({
          ref: device.caps.brightness,
          value: scalePercent(device.caps.brightness.prop, 0, 0, 100),
          label: "亮度"
        });
      }
    } else {
      const onEntry = powerOnEntry(device);
      if (onEntry) {
        entries.push(onEntry);
      }
      entries.push({
        ref: device.caps.brightness,
        value: scalePercent(device.caps.brightness.prop, percent, 0, 100),
        label: "亮度"
      });
    }
    try {
      mihomeSet(ctx, device, entries);
    } catch (err) {
      if (miotErrorIsOfflineOrMissing(err)) {
        logControlSkip(ctx, action, device, miotErrorText(err));
        continue;
      }
      logControlDevice(ctx, action, device, false, miotErrorText(err));
      failures++;
      continue;
    }
    if (percent === 0) {
      logControlDevice(ctx, action, device, true, "关闭");
      successParts.push("已关闭" + device.name);
    } else {
      logControlDevice(ctx, action, device, true, "亮度=" + percent + "%");
      successParts.push("已将" + device.name + "亮度调至" + percent + "%");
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
  const devices = resolveEntities(ctx, rawName, false);
  const action = "设置温度至" + formatNumberValue(value) + "度";
  const successParts = [];
  let failures = devices.__failedTargets || 0;
  for (let i = 0; i < devices.length; i++) {
    const device = devices[i];
    if (deviceIsOffline(device)) {
      logControlSkip(ctx, action, device, "设备离线");
      continue;
    }
    if (!device.supported || !device.caps.targetTemp) {
      logControlDevice(ctx, action, device, false, "该设备不支持温度调节");
      failures++;
      continue;
    }
    const range = propRange(device.caps.targetTemp.prop);
    const target = roundToStep(value, range);
    try {
      mihomeSet(ctx, device, [{
        ref: device.caps.targetTemp,
        value: target,
        label: "目标温度"
      }]);
    } catch (err) {
      if (miotErrorIsOfflineOrMissing(err)) {
        logControlSkip(ctx, action, device, miotErrorText(err));
        continue;
      }
      logControlDevice(ctx, action, device, false, miotErrorText(err));
      failures++;
      continue;
    }
    logControlDevice(ctx, action, device, true, "目标温度=" + formatNumberValue(target));
    successParts.push("已将" + device.name + "温度调至" + formatNumberValue(target) + "度");
  }
  logControlSummary(ctx, action, successParts.length, failures);
  return formatControlResult(successParts, failures, "调节成功");
}

function normalizeClimateModeLabel(raw) {
  let s = String(raw === undefined || raw === null ? "" : raw).trim();
  s = s.replace(/模式$/, "");
  if (s === "制热加地暖" || s === "制热和地暖" || s === "制热+地暖" || s === "制热地暖") {
    return "制热+地暖";
  }
  if (s === "抽湿") {
    return "除湿";
  }
  if (s === "吹风") {
    return "送风";
  }
  return s;
}

function setClimateMode(ctx, rawName, rawValue) {
  const modeLabel = normalizeClimateModeLabel(rawValue);
  const devices = resolveEntities(ctx, rawName, false);
  const action = "切换到" + modeLabel + "模式";
  const successParts = [];
  let failures = devices.__failedTargets || 0;
  for (let i = 0; i < devices.length; i++) {
    const device = devices[i];
    if (deviceIsOffline(device)) {
      logControlSkip(ctx, action, device, "设备离线");
      continue;
    }
    if (!device.supported || !device.caps.mode) {
      logControlDevice(ctx, action, device, false, "该设备不支持模式切换");
      failures++;
      continue;
    }
    const entry = findEnumEntry(device.caps.mode.prop, rawValue);
    if (!entry) {
      logControlDevice(ctx, action, device, false, "不支持模式“" + modeLabel + "”");
      failures++;
      continue;
    }
    const entries = [];
    const onEntry = powerOnEntry(device);
    if (onEntry) {
      entries.push(onEntry);
    }
    entries.push({
      ref: device.caps.mode,
      value: entry.value,
      label: "模式"
    });
    try {
      mihomeSet(ctx, device, entries);
    } catch (err) {
      if (miotErrorIsOfflineOrMissing(err)) {
        logControlSkip(ctx, action, device, miotErrorText(err));
        continue;
      }
      logControlDevice(ctx, action, device, false, miotErrorText(err));
      failures++;
      continue;
    }
    const displayLabel = preferredDisplayLabel(entry, modeLabel, device.caps.mode.prop.type).replace(/模式$/, "");
    logControlDevice(ctx, action, device, true, "模式=" + formatValueBrief(entry.value));
    successParts.push("已将" + device.name + "切换到" + displayLabel + "模式");
  }
  logControlSummary(ctx, action, successParts.length, failures);
  return formatControlResult(successParts, failures, "切换成功");
}

function normalizeFanSpeedLabel(raw) {
  let s = String(raw === undefined || raw === null ? "" : raw).trim();
  s = s.replace(/^(?:调到|调成|切换到|切换成|设置为|设为)/, "");
  return s.trim();
}

function numericFanLevel(prop, rawLabel) {
  const range = propRange(prop, 1, 100);
  const norm = normalizeEnumText(rawLabel);
  if (!norm) {
    return null;
  }
  if (/自动|auto|automatic|smart/i.test(norm)) {
    return roundToStep(range.min, range);
  }
  if (/超静|静音|睡眠|silent|quiet|mute|sleep/i.test(norm)) {
    return roundToStep(range.min, range);
  }
  if (/中低|mid-low|medium-low|low-medium/i.test(norm)) {
    return roundToStep(range.min + (range.max - range.min) * 0.25, range);
  }
  if (/中高|mid-high|medium-high|high-medium/i.test(norm)) {
    return roundToStep(range.min + (range.max - range.min) * 0.75, range);
  }
  if (/中速|中档|medium|mid|middle|med|^中$|2档|二档/i.test(norm)) {
    return roundToStep(range.min + (range.max - range.min) * 0.5, range);
  }
  if (/低速|低档|最小|low|lowest|slow|min|minimum|^低$|1档|一档/i.test(norm)) {
    return roundToStep(range.min, range);
  }
  if (/高速|高档|最大|high|highest|fast|max|maximum|^高$|3档|三档|4档|四档|5档|五档|强力|强劲|超强|turbo|strong|powerful/i.test(norm)) {
    return roundToStep(range.max, range);
  }
  if (/^\d+(?:\.\d+)?$/.test(norm)) {
    return roundToStep(Number(norm), range);
  }
  return null;
}

function fanLevelFallbackEntry(prop, rawLabel) {
  const norm = normalizeEnumText(rawLabel);
  if (!norm) {
    return null;
  }
  const ordered = [];
  const autoEntries = [];
  for (let i = 0; i < prop.valueList.length; i++) {
    const entry = prop.valueList[i];
    const text = (
      String(entry.description === undefined || entry.description === null ? "" : entry.description) + " " +
      String(entry.comment === undefined || entry.comment === null ? "" : entry.comment)
    ).toLowerCase();
    if (/(?:^|[^a-z])auto(?:$|[^a-z])|自动/.test(text)) {
      autoEntries.push(entry);
      continue;
    }
    if (/(?:^|[^a-z])off(?:$|[^a-z])|关闭|停机/.test(text)) {
      continue;
    }
    ordered.push({
      entry: entry,
      num: Number(entry.value),
      idx: i
    });
  }
  ordered.sort(function (a, b) {
    const an = isFinite(a.num) ? a.num : a.idx;
    const bn = isFinite(b.num) ? b.num : b.idx;
    return an - bn;
  });
  const pool = ordered.length > 0
    ? ordered.map(function (item) { return item.entry; })
    : prop.valueList;
  if (/自动|auto|automatic|smart/i.test(norm)) {
    return autoEntries.length > 0 ? autoEntries[0] : pool[0];
  }
  if (/静音|超静|安静|睡眠|silent|quiet|mute|sleep/i.test(norm)) {
    return pool[0];
  }
  if (/中低|mid-low|medium-low|low-medium/i.test(norm)) {
    return pool[Math.min(pool.length - 1, Math.floor((pool.length - 1) * 0.3))];
  }
  if (/中高|mid-high|medium-high|high-medium/i.test(norm)) {
    return pool[Math.min(pool.length - 1, Math.ceil((pool.length - 1) * 0.7))];
  }
  if (/中速|中档|medium|mid|middle|med|^中$|2档|二档/i.test(norm)) {
    return pool[Math.floor((pool.length - 1) / 2)];
  }
  if (/低速|低档|最小|low|lowest|slow|min|minimum|^低$|1档|一档/i.test(norm)) {
    return pool[0];
  }
  if (/高速|高档|最大|high|highest|fast|max|maximum|^高$|3档|三档|4档|四档|5档|五档|强力|强劲|超强|turbo|strong|powerful/i.test(norm)) {
    return pool[pool.length - 1];
  }
  const dm = /^([1-9])(?:档|挡)$/.exec(norm);
  if (dm) {
    const idx = Math.min(pool.length - 1, Math.max(0, Number(dm[1]) - 1));
    return pool[idx];
  }
  return null;
}

function fanLevelValueFor(ref, rawLabel) {
  const prop = ref.prop;
  const fallbackLabel = normalizeEnumText(rawLabel) || String(rawLabel === undefined || rawLabel === null ? "" : rawLabel).trim();
  if (prop.valueList && prop.valueList.length > 0) {
    let entry = findEnumEntry(prop, rawLabel);
    if (!entry && /静音|超静|安静|睡眠/.test(String(rawLabel === undefined || rawLabel === null ? "" : rawLabel))) {
      entry = findEnumEntry(prop, "低速");
    }
    if (!entry) {
      entry = fanLevelFallbackEntry(prop, rawLabel);
    }
    if (!entry) {
      return null;
    }
    return {
      value: entry.value,
      label: preferredDisplayLabel(entry, fallbackLabel, prop.type)
    };
  }
  const value = numericFanLevel(prop, rawLabel);
  if (value === null) {
    return null;
  }
  return { value: value, label: fallbackLabel };
}

function setFanSpeed(ctx, rawName, rawValue) {
  const speedLabel = normalizeFanSpeedLabel(rawValue);
  const devices = resolveEntities(ctx, rawName, false);
  const action = "设置风速至" + speedLabel;
  const successParts = [];
  let failures = devices.__failedTargets || 0;
  for (let i = 0; i < devices.length; i++) {
    const device = devices[i];
    if (deviceIsOffline(device)) {
      logControlSkip(ctx, action, device, "设备离线");
      continue;
    }
    if (!device.supported || !device.caps.fanLevel) {
      logControlDevice(ctx, action, device, false, "该设备不支持风速调节");
      failures++;
      continue;
    }
    const resolved = fanLevelValueFor(device.caps.fanLevel, rawValue);
    if (!resolved) {
      logControlDevice(ctx, action, device, false, "不支持风速“" + speedLabel + "”");
      failures++;
      continue;
    }
    const entries = [];
    const onEntry = powerOnEntry(device);
    if (onEntry) {
      entries.push(onEntry);
    }
    entries.push({
      ref: device.caps.fanLevel,
      value: resolved.value,
      label: "风速"
    });
    try {
      mihomeSet(ctx, device, entries);
    } catch (err) {
      if (miotErrorIsOfflineOrMissing(err)) {
        logControlSkip(ctx, action, device, miotErrorText(err));
        continue;
      }
      logControlDevice(ctx, action, device, false, miotErrorText(err));
      failures++;
      continue;
    }
    logControlDevice(ctx, action, device, true, "风速=" + formatValueBrief(resolved.value));
    successParts.push("已将" + device.name + "风速调至" + (resolved.label || speedLabel));
  }
  logControlSummary(ctx, action, successParts.length, failures);
  return formatControlResult(successParts, failures, "调节成功");
}

function setCoverPosition(ctx, rawName, rawValue) {
  const value = parseNumber(rawValue);
  if (!isFinite(value)) {
    throw new Error("窗帘位置数值无效：" + rawValue);
  }
  const percent = Math.round(value);
  if (percent < 0 || percent > 100) {
    throw new Error("窗帘位置百分比应在 0 到 100 之间");
  }
  const devices = resolveEntities(ctx, rawName, false);
  const action = "设置窗帘位置至" + percent + "%";
  const successParts = [];
  let failures = devices.__failedTargets || 0;
  for (let i = 0; i < devices.length; i++) {
    const device = devices[i];
    if (deviceIsOffline(device)) {
      logControlSkip(ctx, action, device, "设备离线");
      continue;
    }
    if (!device.supported || device.kind !== "cover") {
      logControlDevice(ctx, action, device, false, "不是窗帘设备，不能调节位置");
      failures++;
      continue;
    }
    const cover = device.caps.cover;
    if (!cover || !cover.targetPosition) {
      logControlDevice(ctx, action, device, false, "该窗帘不支持位置调节");
      failures++;
      continue;
    }
    const target = scalePercent(cover.targetPosition.prop, percent, 0, 100);
    try {
      mihomeSet(ctx, device, [{
        ref: cover.targetPosition,
        value: target,
        label: "目标位置"
      }]);
    } catch (err) {
      if (miotErrorIsOfflineOrMissing(err)) {
        logControlSkip(ctx, action, device, miotErrorText(err));
        continue;
      }
      logControlDevice(ctx, action, device, false, miotErrorText(err));
      failures++;
      continue;
    }
    logControlDevice(ctx, action, device, true, "目标位置=" + percent + "%");
    successParts.push("已将" + device.name + "位置调至" + percent + "%");
  }
  logControlSummary(ctx, action, successParts.length, failures);
  return formatControlResult(successParts, failures, "调节成功");
}

function stopCover(ctx, rawName) {
  const devices = resolveEntities(ctx, rawName, false);
  const action = "停止窗帘";
  const successParts = [];
  let failures = devices.__failedTargets || 0;
  for (let i = 0; i < devices.length; i++) {
    const device = devices[i];
    if (deviceIsOffline(device)) {
      logControlSkip(ctx, action, device, "设备离线");
      continue;
    }
    if (!device.supported || device.kind !== "cover") {
      logControlDevice(ctx, action, device, false, "不是窗帘设备，不能暂停");
      failures++;
      continue;
    }
    const cover = device.caps.cover;
    if (
      !cover ||
      !cover.motorControl ||
      cover.pauseValue === null ||
      cover.pauseValue === undefined
    ) {
      logControlDevice(ctx, action, device, false, "该窗帘不支持暂停");
      failures++;
      continue;
    }
    try {
      mihomeSet(ctx, device, [{
        ref: cover.motorControl,
        value: cover.pauseValue,
        label: "电机控制"
      }]);
    } catch (err) {
      if (miotErrorIsOfflineOrMissing(err)) {
        logControlSkip(ctx, action, device, miotErrorText(err));
        continue;
      }
      logControlDevice(ctx, action, device, false, miotErrorText(err));
      failures++;
      continue;
    }
    logControlDevice(ctx, action, device, true, "电机控制=暂停");
    successParts.push("已停止" + device.name);
  }
  logControlSummary(ctx, action, successParts.length, failures);
  return formatControlResult(successParts, failures, "停止");
}

function queryDeviceStates(ctx, rawName) {
  const devices = resolveEntities(ctx, rawName, true);
  const parts = [];
  for (let i = 0; i < devices.length; i++) {
    const device = devices[i];
    if (deviceIsOffline(device)) {
      logControlSkip(ctx, "查询", device, "设备离线");
      continue;
    }
    if (!device.supported) {
      parts.push(device.name + "暂不支持查询");
      continue;
    }
    const refs = collectQueryRefs(device);
    if (refs.length === 0) {
      parts.push(device.name + "暂无可查询的状态");
      continue;
    }
    let values;
    try {
      values = mihomeGet(ctx, device, refs);
    } catch (err) {
      if (miotErrorIsOfflineOrMissing(err)) {
        logControlSkip(ctx, "查询", device, miotErrorText(err));
        continue;
      }
      parts.push(device.name + "状态读取失败：" + miotErrorText(err));
      continue;
    }
    const keys = Object.keys(values);
    if (keys.length === 1 && keys[0] === "__errors") {
      if (miotErrorIsOfflineOrMissing(values.__errors)) {
        logControlSkip(ctx, "查询", device, String(values.__errors));
        continue;
      }
      parts.push(device.name + "状态读取失败：" + values.__errors);
      continue;
    }
    parts.push(describeDeviceState(device, values));
  }
  return parts.join("；");
}

// ---------------------------------------------------------------------------
// 设备清单与刷新
// ---------------------------------------------------------------------------

function listDevices(ctx) {
  const devices = filterAccessibleList(ctx, fetchDevices(ctx, false));
  const names = [];
  let controllable = 0;
  for (let i = 0; i < devices.length; i++) {
    if (!devices[i].controllable) {
      continue;
    }
    controllable++;
    if (names.length < 12) {
      names.push(devices[i].name);
    }
  }
  if (controllable === 0) {
    return "没有找到可控的米家设备";
  }
  const suffix = controllable > names.length ? " 等" : "";
  return "共找到 " + controllable + " 个可控设备：" + names.join("、") + suffix;
}

function refreshDevices(ctx) {
  const devices = fetchDevices(ctx, true);
  let controllable = 0;
  let unsupported = 0;
  for (let i = 0; i < devices.length; i++) {
    if (!devices[i].supported) {
      unsupported++;
      continue;
    }
    if (devices[i].controllable) {
      controllable++;
    }
  }
  let msg = "已刷新米家设备，共 " + devices.length + " 个设备，其中 " + controllable + " 个可控设备";
  if (unsupported > 0) {
    msg += "，" + unsupported + " 个暂不支持";
  }
  return msg;
}

function listDevicesForConfig(ctx) {
  const devices = fetchDevices(ctx, true);
  const list = [];
  for (let i = 0; i < devices.length; i++) {
    const device = devices[i];
    list.push({
      entity_id: device.entity_id,
      name: device.name,
      domain: device.domain,
      state: device.online ? "在线" : "离线",
      controllable: Boolean(device.controllable),
      model: device.model
    });
  }
  list.sort(function (a, b) {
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
  return list;
}

// ---------------------------------------------------------------------------
// 口令匹配、情景模式与动态指令
// ---------------------------------------------------------------------------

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
    case "set_color_temp":
      return setColorTemp(ctx, parts[1], parts[2]);
    case "set_fan_speed":
      return setFanSpeed(ctx, parts[1], parts[2]);
    case "set_climate_mode":
      return setClimateMode(ctx, parts[1], parts[2]);
    case "set_cover_position":
      return setCoverPosition(ctx, parts[1], parts[2]);
    case "stop_cover":
      return stopCover(ctx, parts[1]);
    case "set_temperature":
      return setTemperature(ctx, parts[1], parts[2]);
    case "set_brightness":
      return setBrightness(ctx, parts[1], parts[2]);
    case "turn_on": {
      const devices = resolveEntities(ctx, matched.arg, false);
      return toggleDevices(ctx, devices, true);
    }
    case "turn_off": {
      const devices = resolveEntities(ctx, matched.arg, false);
      return toggleDevices(ctx, devices, false);
    }
    case "query_state":
      return queryDeviceStates(ctx, matched.arg);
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

  // 色温：把客厅灯色温调到4000K / 把书房灯调成暖光 / 把客厅灯调到4000K
  let m = /^(?:把|将)?(.+?)(?:的)?色温(?:调到|调成|调节到|设置为|设为)?([零〇一二两三四五六七八九十百千\d.]+)\s*(?:k|K|开尔文)?$/.exec(q);
  if (m && m[1].trim()) {
    return { id: "set_color_temp", arg: m[1].trim(), match: [q, m[1].trim(), m[2]] };
  }
  m = /^(?:把|将)?(.+?)(?:的)?(?:色温)?(?:调到|调成|设置为|设为)(暖光|暖白|暖色|中性光|正白|自然光|冷光|冷白|冷色)$/.exec(q);
  if (m && m[1].trim()) {
    return { id: "set_color_temp", arg: m[1].trim(), match: [q, m[1].trim(), m[2]] };
  }
  m = /^(?:把|将)?(.+?)(?:的)?(?:调到|调成|设置为|设为)([零〇一二两三四五六七八九十百千\d.]+)\s*(?:k|K|开尔文)$/.exec(q);
  if (m && m[1].trim()) {
    return { id: "set_color_temp", arg: m[1].trim(), match: [q, m[1].trim(), m[2]] };
  }

  // 风速：把主卧空调风速调到高速 / 把客厅新风调到低速 / 把净化器开到自动
  m = /^(?:把|将)?(.+?)(?:的)?(?:风速|风量|档位)(?:调到|调成|调节到|设置为|设为|开到|切换到)?(自动|低速|中速|高速|超静|超强|中低|中高|低档|中档|高档|最小|最大|[1-9一二三四五六七八九]档)$/.exec(q);
  if (m && m[1].trim()) {
    return { id: "set_fan_speed", arg: m[1].trim(), match: [q, m[1].trim(), m[2]] };
  }
  m = /^(?:把|将)?(.+?(?:新风|排风扇|风扇|吊扇|净化器|空调|加湿器|除湿机|浴霸))(?:的)?(?:调到|调成|切换到|设为)(自动|低速|中速|高速|超静|超强|中低|中高|低档|中档|高档|最小|最大)$/.exec(q);
  if (m && m[1].trim()) {
    return { id: "set_fan_speed", arg: m[1].trim(), match: [q, m[1].trim(), m[2]] };
  }

  // 模式：把主卧空调调到制冷模式 / 打开主卧空调制热模式 / 把加湿器调到睡眠模式
  m = /^(?:把|将)?(.+?)(?:的)?(?:模式)?(?:调到|调成|切换到|切换成|设置为|设为)(制冷|制热|除湿|抽湿|送风|吹风|换气|暖风|自动|地暖|制热加地暖|制热和地暖|制热\+地暖|睡眠|静音|强力|强劲|超强|标准|自然风|自然|节能|舒适)(?:模式)?$/.exec(q);
  if (m && m[1].trim()) {
    return { id: "set_climate_mode", arg: m[1].trim(), match: [q, m[1].trim(), m[2]] };
  }
  m = /^(?:打开|开启)(.+?)(制冷|制热|除湿|抽湿|送风|吹风|自动|制热加地暖|制热和地暖|制热\+地暖|地暖)(?:模式)$/.exec(q);
  if (m && m[1].trim()) {
    return { id: "set_climate_mode", arg: m[1].trim(), match: [q, m[1].trim(), m[2]] };
  }

  // 窗帘位置：把客厅窗帘打开到50% / 客厅窗帘位置调到50%
  m = /^(?:把|将)?(.+?(?:窗帘|帘|窗户|窗))(?:(?:的)?(?:位置|开合度|开度))?(?:调到|调成|设置为|设为|打开到|开到)([零〇一二两三四五六七八九十百\d.]+)\s*(?:%|％)?$/.exec(q);
  if (m && m[1].trim()) {
    return { id: "set_cover_position", arg: m[1].trim(), match: [q, m[1].trim(), m[2]] };
  }
  m = /^(?:把|将)?(.+?)(?:的)?(?:位置|开合度|开度)(?:调到|调成|设置为|设为)?([零〇一二两三四五六七八九十百\d.]+)\s*(?:%|％)?$/.exec(q);
  if (m && m[1].trim()) {
    return { id: "set_cover_position", arg: m[1].trim(), match: [q, m[1].trim(), m[2]] };
  }

  // 停止窗帘：暂停客厅窗帘 / 客厅窗帘暂停
  m = /^(?:停止|暂停|停下)(.+?(?:窗帘|帘|窗户|窗))$/.exec(q);
  if (m && m[1].trim()) {
    return { id: "stop_cover", arg: m[1].trim(), match: [q, m[1].trim()] };
  }
  m = /^(.+?(?:窗帘|帘|窗户|窗))(?:暂停|停止|停下)$/.exec(q);
  if (m && m[1].trim()) {
    return { id: "stop_cover", arg: m[1].trim(), match: [q, m[1].trim()] };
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
  m = new RegExp(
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
  m = /^(.+?)(?:的)?(?:状态怎么样|怎么样了|状态|情况)$/.exec(q);
  if (m) {
    return { id: "query_state", arg: m[1], match: [q, m[1]] };
  }
  m = new RegExp("^(?:" + queryPattern + ")(.+?(?:温度|湿度|温湿度|亮度|色温|电量|风速|模式|位置|开合度|PM2\\.5|PM25|CO2|甲醛|VOC|空气质量|滤芯|水量|TDS))$").exec(q);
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
  name: "米家语音控制",
  version: "1.1.0",
  author: "MiniHomeMusic",
  description: "直接通过小米米家云（MIoT）控制米家灯光、开关/插座、空调、取暖器、热水器、窗帘、风扇、空气净化器、加湿器、扫地机器人等，支持别名、设备组、情景模式、按房间批量控制和状态查询，自动复用 MiniHomeMusic 已登录的小米账号",
  help: {
    intro: "MiniHomeMusic 已登录小米账号后，本插件就能直接通过米家云控制家里的米家设备。可以说“打开客厅灯”“把主卧空调调到 26 度”“关闭餐厅所有的灯”，也可以配置设备组和情景模式，一句口令同时控制多个设备。",
    sections: [
      {
        title: "首次使用（4 步）",
        items: [
          "先确认 MiniHomeMusic 已经登录小米账号（完成引导页的小米账号登录）。本插件直接复用已登录的小米账号连接米家云，插件配置里不需要也不保存小米账号密码。",
          "进入「系统设置 → 语音插件」找到「米家语音控制」，打开“详情 / 配置”页面；需要的话可以在“语音指令关键词”里修改打开 / 关闭 / 调节 / 查询等口令关键词。",
          "在同一页面的“设备与别名”点击“刷新设备列表”，插件会自动读取米家设备列表和每台设备的 MIoT 能力；需要的话给设备填写简短别名并点击“保存别名”，也可以在“设备组”里勾选多个设备创建设备组并点击“保存设备组”。",
          "返回“系统设置 → 语音插件”列表启用插件，在“测试语音指令”分组输入“打开客厅灯”测试；成功后就可以直接对小爱音箱说这句话。"
        ]
      },
      {
        title: "设备与别名",
        items: [
          "支持的设备包括米家灯光、开关 / 插座、空调、温控 / 取暖器 / 热水器、窗帘、风扇 / 吊扇 / 新风 / 空气净化器 / 加湿器 / 除湿机 / 浴霸、扫地机器人，以及温湿度 / PM2.5 / CO2 等传感器；具体支持哪些控制项由每台设备的 MIoT 规格自动识别。",
          "米家设备名称太长或不好读时，可以在“设备与别名”里给它起一个简短别名（保存在 aliases 配置项），之后直接说“打开客厅主灯”即可。",
          "需要一次控制多个设备时，在“设备组”里填写组名并勾选设备，点击“保存设备组”（保存在 groups 配置项）；之后用组名发指令，组内所有设备会一起执行。",
          "米家新增、改名或删除设备后，对小爱音箱说“刷新米家设备”，或在“设备与别名”点击“刷新设备列表”。",
          "需要把米家、Home Assistant、NEXHOME 等不同插件里的设备编成同一个设备组，或让情景模式跨插件执行时，可在“系统设置 → 语音插件”页面的「跨插件配置」分组中统一配置；共享配置优先于本插件内的同名设备组 / 情景模式。",
          "部分设备型号读取不到 MIoT 规格时会跳过并写入日志，不会影响其他设备；小爱音箱、摄像头、路由器、电视等设备不参与本插件控制。"
        ]
      },
      {
        title: "可以怎么用",
        items: [
          "开关设备：打开客厅灯、关闭客厅灯、打开插座、关闭空调、打开客厅窗帘、关闭客厅窗帘、打开扫地机器人、关闭扫地机器人。",
          "灯光：把客厅灯亮度调到 60%、客厅灯亮度百分之五十、把客厅灯色温调到 4000K、把书房灯调成暖光。",
          "空调、取暖器和热水器：把主卧空调调到 26 度、主卧空调温度设为 25.5、把主卧空调调到制冷模式、打开主卧空调制热模式、把主卧空调风速调到高速。",
          "窗帘：打开客厅窗帘、关闭客厅窗帘、暂停客厅窗帘、把客厅窗帘打开到 50%、客厅窗帘位置调到 50%。",
          "风扇、新风、净化器、加湿器：打开客厅新风、把客厅新风调到低速、把净化器开到自动、把加湿器调到睡眠模式。",
          "设备组：在“设备组”里把多个设备设成一个组（例如“客厅灯组”），之后说“打开客厅灯组”“关闭客厅灯组”“把客厅灯组亮度调到 50%”即可同时控制组内所有设备。",
          "按房间批量控制：关闭餐厅所有的灯、打开餐厅所有的灯、关闭所有灯、把餐厅的灯都关掉；也可以说“打开所有设备”控制家里全部可控设备。",
          "多个设备一起控制：关闭餐厅的大灯、灯带和射灯；用顿号、逗号、分号或“和 / 及 / 与 / 跟 / 以及 / 还有”分隔多个设备，第一项带“的”时后续项目会自动沿用房间前缀（如“餐厅的”）；亮度、温度、窗帘位置和状态查询同样支持多个设备。",
          "情景模式：在“情景模式”里填写名称（例如“观影模式”）并按顺序添加多条指令步骤（例如：关闭客厅的所有窗帘、关闭客厅所有灯光、关闭餐厅所有灯光），保存后直接说“观影模式”或“切换到观影模式”即可按顺序执行；单个步骤失败不会中断后续步骤。",
          "查询状态：查询客厅灯状态、客厅灯组状态、客厅温度多少、客厅温湿度怎么样了、主卧空调怎么样了、扫地机器人电量多少。",
          "查看设备：家里有哪些设备；更多说法见“语音指令”标签页。"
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
          "提示需要先登录小米账号：请回到系统设置重新登录小米账号，并确认 MiniHomeMusic 版本已支持米家控制。",
          "语音没反应：插件在找不到设备或设备离线时会静默忽略，不会播报错误；请先在“设备与别名”点击“刷新设备列表”，再确认插件已启用、设备名称或别名填写正确；米家设备后台改名后说“刷新米家设备”。",
          "设备显示离线或操作失败：离线设备会被静默忽略；在线设备执行失败时才会在语音和日志中提示，请确认设备在米家 APP 中在线且可以正常控制，提示中的“设备操作超时”“设备当前状态不能操作”等会直接说明失败原因。",
          "提示小米账号授权失效（错误码 901 / 902 / 903 / -4001）：请重新登录 MiniHomeMusic 的小米账号后再试。",
          "按房间批量控制没找到设备：确认设备名称、别名或米家房间名称里包含房间名（例如“餐厅灯”“餐厅吸顶灯”），或把设备加入设备组后用组名控制；也可以创建一个与房间同名的设备组。",
          "控制部分设备没成功：找不到设备或设备离线时会静默忽略，不报错也不计入失败；在线设备执行失败不会中断其余设备，语音只播报成功的设备名称和“存在X个设备没有开启/关闭”，每个设备的成功结果、失败原因和汇总都可以在系统日志中查看。每次与米家云的读写也会记录设备名称、属性数量、耗时和错误码，但不记录小米账号令牌。",
          "有些设备不支持某个功能：例如不支持位置调节的窗帘不能“打开到 50%”，只有开关功能的灯不能调亮度或色温，语音和系统日志会提示该设备不支持。"
        ]
      },
      {
        title: "安全提示",
        items: [
          "本插件复用 MiniHomeMusic 已登录的小米账号，不会在插件配置里保存小米账号密码、令牌或 Cookie；日志也不会输出任何小米账号令牌。",
          "语音插件脚本会在本机以当前用户权限运行，请只安装你信任的脚本。",
          "小米米家设备控制需要服务器能正常访问小米云端；如果网络异常，请先检查服务器网络和小米账号登录状态。"
        ]
      }
    ]
  },
  timeout_ms: 60000,
  userVariables: [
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
      hint: "用于亮度/温度等，默认：调到,调成,调节到,设置为,设为",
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
      hint: "说这些口令时会重新读取米家设备列表和 MIoT 规格；用逗号分隔完整口令，默认：刷新智能家居,刷新智能家居设备,刷新米家,刷新米家设备,刷新MIoT设备",
      type: "text",
      group: "语音指令关键词"
    },
    {
      key: "deviceListCommands",
      name: "查询设备清单的口令",
      hint: "说这些口令时会播报家里有哪些可控设备；用逗号分隔完整口令，默认：家里有哪些设备,智能家居设备,智能家居设备列表,查看智能家居设备,查看家里设备",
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
      description: "重新读取米家设备列表和每台设备的 MIoT 规格：在米家新增、删除或改名设备后说一次，之后语音就能识别新设备；平时不用执行",
      match: ["刷新智能家居", "刷新智能家居设备", "刷新米家", "刷新米家设备", "刷新MIoT设备"],
      examples: ["刷新米家设备", "刷新智能家居设备", "刷新MIoT设备"],
      handler(ctx) {
        return refreshDevices(ctx);
      }
    },
    {
      id: "devices",
      description: "问它家里有哪些可控的米家设备（灯光、空调、插座、窗帘、风扇、扫地机器人等）",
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
      id: "set_color_temp",
      description: "把色温灯的色温调到指定开尔文值，或说暖光 / 中性光 / 冷光",
      match: [
        /^(?:把|将)?(.+?)(?:的)?色温(?:调到|调成|调节到|设置为|设为)?([零〇一二两三四五六七八九十百千\d.]+)\s*(?:k|K|开尔文)?$/,
        /^(?:把|将)?(.+?)(?:的)?(?:色温)?(?:调到|调成|设置为|设为)(暖光|暖白|暖色|中性光|正白|自然光|冷光|冷白|冷色)$/,
        /^(?:把|将)?(.+?)(?:的)?(?:调到|调成|设置为|设为)([零〇一二两三四五六七八九十百千\d.]+)\s*(?:k|K|开尔文)$/
      ],
      examples: ["把客厅灯色温调到4000K", "把书房灯调成暖光"],
      handler(ctx, match) {
        return setColorTemp(ctx, match[1], match[2]);
      }
    },
    {
      id: "set_fan_speed",
      description: "调节空调、新风、风扇、净化器、加湿器等设备的风速（自动 / 低速 / 中速 / 高速 / 超静 / 超强等）",
      match: [
        /^(?:把|将)?(.+?)(?:的)?(?:风速|风量|档位)(?:调到|调成|调节到|设置为|设为|开到|切换到)?(自动|低速|中速|高速|超静|超强|中低|中高|低档|中档|高档|最小|最大|[1-9一二三四五六七八九]档)$/,
        /^(?:把|将)?(.+?(?:新风|排风扇|风扇|吊扇|净化器|空调|加湿器|除湿机|浴霸))(?:的)?(?:调到|调成|切换到|设为)(自动|低速|中速|高速|超静|超强|中低|中高|低档|中档|高档|最小|最大)$/
      ],
      examples: ["把主卧空调风速调到高速", "把客厅新风调到低速"],
      handler(ctx, match) {
        return setFanSpeed(ctx, match[1], match[2]);
      }
    },
    {
      id: "set_climate_mode",
      description: "切换空调、取暖器、热水器、加湿器、净化器等设备的工作模式（制冷 / 制热 / 除湿 / 送风 / 自动 / 睡眠等）",
      match: [
        /^(?:把|将)?(.+?)(?:的)?(?:模式)?(?:调到|调成|切换到|切换成|设置为|设为)(制冷|制热|除湿|抽湿|送风|吹风|换气|暖风|自动|地暖|制热加地暖|制热和地暖|制热\+地暖|睡眠|静音|强力|强劲|超强|标准|自然风|自然|节能|舒适)(?:模式)?$/,
        /^(?:打开|开启)(.+?)(制冷|制热|除湿|抽湿|送风|吹风|自动|制热加地暖|制热和地暖|制热\+地暖|地暖)(?:模式)$/
      ],
      examples: ["把主卧空调调到制冷模式", "打开主卧空调制热模式"],
      handler(ctx, match) {
        return setClimateMode(ctx, match[1], match[2]);
      }
    },
    {
      id: "set_cover_position",
      description: "把支持定位的窗帘或电动窗户打开到指定百分比位置",
      match: [
        /^(?:把|将)?(.+?(?:窗帘|帘|窗户|窗))(?:(?:的)?(?:位置|开合度|开度))?(?:调到|调成|设置为|设为|打开到|开到)([零〇一二两三四五六七八九十百\d.]+)\s*(?:%|％)?$/,
        /^(?:把|将)?(.+?)(?:的)?(?:位置|开合度|开度)(?:调到|调成|设置为|设为)?([零〇一二两三四五六七八九十百\d.]+)\s*(?:%|％)?$/
      ],
      examples: ["把客厅窗帘打开到50%", "客厅窗帘位置调到50%"],
      handler(ctx, match) {
        return setCoverPosition(ctx, match[1], match[2]);
      }
    },
    {
      id: "stop_cover",
      description: "暂停正在开合中的窗帘或电动窗户",
      match: [
        /^(?:停止|暂停|停下)(.+?(?:窗帘|帘|窗户|窗))$/,
        /^(.+?(?:窗帘|帘|窗户|窗))(?:暂停|停止|停下)$/
      ],
      examples: ["暂停客厅窗帘", "客厅窗帘暂停"],
      handler(ctx, match) {
        return stopCover(ctx, match[1]);
      }
    },
    {
      id: "set_temperature",
      description: "把空调、取暖器或热水器调到指定温度",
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
      description: "把调光灯的亮度调到指定百分比",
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
      description: "打开灯光、开关、插座、空调、取暖器、窗帘、风扇、扫地机器人等设备；也说设备组或“餐厅所有的灯”“所有灯”批量打开",
      match: [
        /^(?:打开|开启|启动)(.+)$/,
        /^开(.+)$/,
        /^(?:把|将)?(.+?)(?:都|全部|全都|全)?(?:打开|开启|启动|开)$/
      ],
      examples: ["打开客厅灯", "打开客厅灯组", "打开餐厅所有的灯"],
      handler(ctx, match) {
        const devices = resolveEntities(ctx, match[1], false);
        return toggleDevices(ctx, devices, true);
      }
    },
    {
      id: "turn_off",
      description: "关闭灯光、开关、插座、空调、取暖器、窗帘、风扇、扫地机器人等设备；也说设备组或“关闭餐厅所有的灯”“关闭所有灯”批量关闭",
      match: [
        /^(?:关闭|关掉|关上|停用)(.+)$/,
        /^关(.+)$/,
        /^(?:把|将)?(.+?)(?:都|全部|全都|全)?(?:关闭|关掉|关上|停用|关)$/
      ],
      examples: ["关闭客厅灯", "关闭客厅灯组", "关闭餐厅所有的灯"],
      handler(ctx, match) {
        const devices = resolveEntities(ctx, match[1], false);
        return toggleDevices(ctx, devices, false);
      }
    },
    {
      id: "query_state",
      description: "问它灯、空调、窗帘、扫地机器人或传感器现在开着还是关着、温度/亮度/湿度/电量是多少",
      match: [
        /^(?:查询|查看|看看|检查)(.+?)(?:的)?(?:状态|情况|怎么样了|状态怎么样)$/,
        /^(.+?)(?:的)?(?:状态怎么样|怎么样了|状态|情况)$/,
        /^(?:查询|查看|看看|检查)(.+?(?:温度|湿度|温湿度|亮度|色温|电量|风速|模式|位置|开合度|PM2\.5|PM25|CO2|甲醛|VOC|空气质量|滤芯|水量|TDS))$/,
        /^(.+?)(?:是多少|多少|几度)$/
      ],
      examples: ["查询客厅灯状态", "客厅温度多少", "主卧空调怎么样了"],
      handler(ctx, match) {
        return queryDeviceStates(ctx, match[1]);
      }
    }
  ]
};
