// NEXHOME 语音控制插件（MiniHomeMusic 语音插件示例）
//
// 直接通过局域网 HTTP 接口控制 NEXHOME 智能家居网关中的设备，不依赖 Home Assistant。
// 网关认证与设备属性协议参考 Home Assistant 的 nexhome 集成：
//   - 每个请求都需要 Time / Password / Appid / Version 请求头
//   - Password = md5(md5(sn) + md5(Time))
//   - 设备列表：GET /smarthome/devices
//   - 设备属性：POST /smarthome/devices/properties/realtime
//   - 设备控制：POST /smarthome/devices/{address}/control
//
// 使用步骤：
// 1. 在 NEXHOME 施工 APP 或 AIHome 中查看中控网关的局域网地址 / 端口和 IOTID（SN）。
// 2. 在「系统设置 → 语音插件」找到「NEXHOME 语音控制」，点击“详情 / 配置”进入
//    “插件配置”标签页，填写 NEXHOME 网关地址（例如 192.168.10.1:8085，默认端口 8085）
//    和 IOTID / SN 并保存；在“设备与别名”点击“刷新设备列表”加载设备，可按需填写别名、
//    创建设备组和情景模式，最后在列表页启用插件。
// 3. 在详情页的“测试语音指令”里输入“打开客厅灯”测试，无需小爱音箱。
//
// 支持的口令示例：
//   打开客厅灯 / 关闭客厅灯 / 开客厅灯 / 关客厅灯
//   把客厅灯亮度调到 60% / 客厅灯亮度百分之五十
//   把客厅灯色温调到 4000K / 把书房灯调成暖光
//   把主卧空调调到 26 度 / 主卧空调温度设为 25.5
//   把主卧空调调到制冷模式 / 主卧空调风速调到高速
//   打开客厅窗帘 / 关闭客厅窗帘 / 暂停客厅窗帘 / 把客厅窗帘打开到 50%
//   把客厅新风调到低速 / 打开排风扇
//   查询客厅灯状态 / 客厅温度多少 / 主卧空调怎么样了
//   家里有哪些设备 / 刷新 NEXHOME 设备
//
// 配置通过语音插件的 userVariables / ctx.config 保存；如果直接编辑本脚本，也可以修改
// 下方 DEFAULTS 作为没有填写配置项时的默认值。网关地址和 IOTID / SN 保存在服务端
// conf/voice_plugins/ 下（权限 0600），插件不会在日志中输出 SN、密码摘要或请求头。

const DEFAULTS = {
  // NEXHOME 网关地址，可省略 http:// 与默认端口 8085，例如 192.168.10.1:8085
  baseUrl: "",
  // 网关 IOTID / SN，用于计算每次请求的 Password 签名，建议在界面配置项中填写
  sn: "",
  // 设备别名由详情页面的“设备列表 / 保存别名”写入，格式 {"address": "别名"}，
  // 也兼容旧格式 {"别名": "address"} 或数组
  aliases: "",
  // 设备组由详情页面的“设备组 / 保存设备组”写入，格式 {"设备组名称": ["address1", "address2"]}
  groups: "",
  // 情景模式由详情页面的“情景模式 / 保存情景模式”写入，格式 {"情景名称": ["步骤口令1", "步骤口令2"]}
  scenes: "",
  // 设备访问控制：mode 为空表示不限制（默认允许所有设备），可选 "whitelist" 或 "blacklist"；
  // list 为 JSON 数组（也兼容逗号分隔），保存允许/禁止通过语音指令操作的设备标识（entity_id/地址）。
  deviceAccessMode: "",
  deviceAccessList: "",
  onWords: "打开,开启,启动,开",
  offWords: "关闭,关掉,关上,停用,关",
  setWords: "调到,调成,调节到,设置为,设为",
  queryWords: "查询,查看,看看,检查",
  refreshCommands: "刷新智能家居,刷新智能家居设备,刷新NEXHOME,刷新NEXHOME设备,刷新网关设备,刷新HA设备",
  deviceListCommands: "家里有哪些设备,智能家居设备,智能家居设备列表,查看智能家居设备,查看家里设备",
  cacheTtlMs: 30000,
  property_ttl_ms: 8000,
  login_ttl_ms: 300000,
  httpTimeoutMs: 10000
};

const FAN_MODES_FULL = {
  "0": "自动",
  "1": "低速",
  "2": "中速",
  "3": "高速",
  "4": "超静",
  "5": "超强",
  "6": "中低",
  "7": "中高"
};

const FAN_MODES_10 = {
  "0": "自动",
  "1": "低速",
  "2": "中速",
  "3": "高速"
};

const FAN_MODES_29 = {
  "1": "低速",
  "3": "高速"
};

const FAN_MODES_100 = {
  "0": "自动",
  "1": "低速",
  "3": "高速"
};

const FAN_MODES_101 = {
  "0": "自动",
  "1": "低速",
  "2": "中速",
  "3": "高速",
  "4": "超静",
  "5": "超强"
};

const FAN_MODES_107 = {
  "0": "自动",
  "1": "低速",
  "2": "中速",
  "3": "高速"
};

const CLIMATE_MODES_STD = {
  "0": "制冷",
  "1": "制热",
  "2": "除湿",
  "3": "送风",
  "4": "自动"
};

const CLIMATE_MODES_107 = {
  "0": "制冷",
  "1": "制热",
  "2": "除湿",
  "3": "送风",
  "4": "自动",
  "11": "地暖",
  "12": "制热+地暖"
};

const WIND_DIRECTIONS = {
  "10": "摆动",
  "11": "上",
  "12": "中",
  "13": "下"
};

function airSensor(name, identifiers) {
  return {
    name: name,
    kind: "sensor",
    controllable: false,
    identifiers: identifiers
  };
}

// 设备类型定义来自 NEXHOME 网关设备模型（与 Home Assistant nexhome 集成一致）。
const DEVICE_TYPES = {
  "1": {
    name: "灯",
    kind: "light",
    dimmable: false,
    colorTemp: false,
    controllable: true,
    identifiers: ["PowerSwitch"]
  },
  "2": {
    name: "调光灯",
    kind: "light",
    dimmable: true,
    colorTemp: false,
    controllable: true,
    identifiers: ["PowerSwitch", "Brightness"]
  },
  "51": {
    name: "色温灯",
    kind: "light",
    dimmable: true,
    colorTemp: true,
    controllable: true,
    identifiers: ["PowerSwitch", "Brightness", "ColorTem"]
  },
  "3": {
    name: "空调",
    kind: "climate",
    controllable: true,
    modes: CLIMATE_MODES_STD,
    fanModes: FAN_MODES_FULL,
    identifiers: ["PowerSwitch", "Windspeed", "WorkMode", "Temperature", "TemperatureSet"]
  },
  "73": {
    name: "空调（摆风）",
    kind: "climate",
    controllable: true,
    modes: CLIMATE_MODES_STD,
    fanModes: FAN_MODES_FULL,
    windDirection: true,
    identifiers: [
      "PowerSwitch",
      "Windspeed",
      "WorkMode",
      "Temperature",
      "TemperatureSet",
      "WindDirection"
    ]
  },
  "100": {
    name: "空调（两档风速）",
    kind: "climate",
    controllable: true,
    modes: CLIMATE_MODES_STD,
    fanModes: FAN_MODES_100,
    identifiers: ["PowerSwitch", "Windspeed", "WorkMode", "Temperature", "TemperatureSet"]
  },
  "101": {
    name: "空调（五档风速）",
    kind: "climate",
    controllable: true,
    modes: CLIMATE_MODES_STD,
    fanModes: FAN_MODES_101,
    identifiers: ["PowerSwitch", "Windspeed", "WorkMode", "Temperature", "TemperatureSet"]
  },
  "102": {
    name: "空调（七档风速）",
    kind: "climate",
    controllable: true,
    modes: CLIMATE_MODES_STD,
    fanModes: FAN_MODES_FULL,
    identifiers: ["PowerSwitch", "Windspeed", "WorkMode", "Temperature", "TemperatureSet"]
  },
  "107": {
    name: "空调（模式+地暖）",
    kind: "climate",
    controllable: true,
    modes: CLIMATE_MODES_107,
    fanModes: FAN_MODES_107,
    identifiers: ["PowerSwitch", "Windspeed", "WorkMode", "Temperature", "TemperatureSet"]
  },
  "11": {
    name: "地暖",
    kind: "climate",
    floorHeating: true,
    controllable: true,
    identifiers: ["PowerSwitch", "Temperature", "TemperatureSet"]
  },
  "35": {
    name: "地暖（开关+温度）",
    kind: "climate",
    floorHeating: true,
    controllable: true,
    identifiers: ["PowerSwitch", "Temperature", "TemperatureSet"]
  },
  "6": {
    name: "窗帘",
    kind: "cover",
    coverPosition: true,
    controllable: true,
    identifiers: ["Location"]
  },
  "108": {
    name: "窗帘（开关停）",
    kind: "cover",
    coverPosition: false,
    controllable: true,
    identifiers: ["Open", "Close"]
  },
  "30": {
    name: "窗帘（开关）",
    kind: "cover",
    coverPosition: false,
    controllable: true,
    identifiers: ["Open", "Close"]
  },
  "10": {
    name: "新风",
    kind: "fan",
    freshAir: true,
    controllable: true,
    fanModes: FAN_MODES_10,
    identifiers: ["PowerSwitch", "Windspeed"]
  },
  "29": {
    name: "新风（两档）",
    kind: "fan",
    freshAir: true,
    controllable: true,
    fanModes: FAN_MODES_29,
    identifiers: ["PowerSwitch", "Windspeed"]
  },
  "75": {
    name: "新风（仅开关）",
    kind: "fan",
    freshAir: true,
    controllable: true,
    identifiers: ["PowerSwitch"]
  },
  "133": {
    name: "排风扇",
    kind: "fan",
    controllable: true,
    fanModes: FAN_MODES_29,
    identifiers: ["PowerSwitch", "Windspeed"]
  },
  "132": {
    name: "雾化玻璃",
    kind: "switch",
    controllable: true,
    identifiers: ["PowerSwitch"]
  },
  "5": airSensor("温湿度传感器", ["Temperature", "Humidity"]),
  "8": airSensor("空气质量传感器", ["Humidity", "Temperature", "PM25", "HCHO", "CO2"]),
  "12": airSensor("空气检测仪", ["Humidity", "Temperature", "PM25", "HCHO", "CO2", "VOC"]),
  "13": airSensor("空气检测仪", ["CO2", "Humidity", "Temperature"]),
  "14": airSensor("空气检测仪", ["Humidity", "Temperature", "PM25", "CO2"]),
  "15": airSensor("空气检测仪", ["Humidity", "Temperature", "PM25"]),
  "16": airSensor("空气检测仪", ["Humidity", "Temperature", "HCHO", "CO2"]),
  "59": airSensor("空气检测仪", ["Humidity", "Temperature", "PM25", "HCHO", "CO2", "VOC"]),
  "60": airSensor("空气检测仪", ["Humidity", "Temperature", "PM25", "HCHO", "CO2", "PM10"]),
  "61": airSensor("空气检测仪", ["Humidity", "Temperature", "PM25", "CO2", "PM10"]),
  "62": airSensor("空气检测仪", ["Humidity", "Temperature", "PM25", "PM10"]),
  "110": airSensor("空气检测仪", ["Humidity", "Temperature", "PM25", "PM10", "CO2", "VOC"])
};

const SENSOR_LABELS = {
  Temperature: { label: "温度", unit: "度" },
  Humidity: { label: "湿度", unit: "%" },
  PM25: { label: "PM2.5", unit: "微克/立方米" },
  PM10: { label: "PM10", unit: "微克/立方米" },
  HCHO: { label: "甲醛", unit: "" },
  CO2: { label: "CO2", unit: "ppm" },
  LUX: { label: "光照", unit: "lux" },
  VOC: { label: "VOC", unit: "" }
};

// 按房间批量控制时识别的设备类别（“关闭餐厅所有的灯”“打开所有空调”等）。
const CATEGORY_RULES = [
  { word: "排风扇", match: function (d) { return d.kind === "fan" && !(d.meta && d.meta.freshAir); } },
  { word: "新风", match: function (d) { return d.kind === "fan" && Boolean(d.meta && d.meta.freshAir); } },
  { word: "风扇", match: function (d) { return d.kind === "fan"; } },
  { word: "灯光", match: function (d) { return d.kind === "light"; } },
  { word: "电灯", match: function (d) { return d.kind === "light"; } },
  { word: "照明", match: function (d) { return d.kind === "light"; } },
  { word: "灯饰", match: function (d) { return d.kind === "light"; } },
  { word: "灯", match: function (d) { return d.kind === "light"; } },
  { word: "空调", match: function (d) { return d.kind === "climate" && !(d.meta && d.meta.floorHeating); } },
  { word: "地暖", match: function (d) { return d.kind === "climate" && Boolean(d.meta && d.meta.floorHeating); } },
  { word: "温控", match: function (d) { return d.kind === "climate"; } },
  { word: "窗帘", match: function (d) { return d.kind === "cover"; } },
  { word: "门窗", match: function (d) { return d.kind === "cover"; } },
  { word: "插座", match: function (d) { return d.kind === "switch"; } },
  { word: "开关", match: function (d) { return d.kind === "switch"; } },
  { word: "雾化玻璃", match: function (d) { return d.kind === "switch"; } },
  { word: "智能设备", match: function (d) { return d.controllable; } },
  { word: "电器", match: function (d) { return d.controllable; } },
  { word: "设备", match: function (d) { return d.controllable; } }
];

CATEGORY_RULES.sort(function (a, b) {
  return b.word.length - a.word.length;
});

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
  key: "",
  devices: null
};

let propertyCache = {};
let loginCache = {
  key: "",
  at: 0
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
      throw new Error("设备别名配置必须是 JSON 对象，例如 {\"客厅灯\":\"设备地址\"}");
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
      throw new Error("设备组配置必须是 JSON 对象，例如 {\"客厅灯组\":[\"地址A\",\"地址B\"]}");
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
      throw new Error("情景模式配置必须是 JSON 对象，例如 {\"观影模式\":[\"关闭客厅的所有窗帘\"]}");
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

function normalizeGatewayBase(raw) {
  let s = String(raw === undefined || raw === null ? "" : raw).trim();
  if (!s) {
    return "";
  }
  s = s.replace(/\/+$/, "");
  if (!/^https?:\/\//i.test(s)) {
    s = "http://" + s;
  }
  const schemeEnd = s.indexOf("://");
  const scheme = s.slice(0, schemeEnd + 3);
  const rest = s.slice(schemeEnd + 3);
  if (!rest) {
    return "";
  }
  const slash = rest.indexOf("/");
  let hostPart = slash >= 0 ? rest.slice(0, slash) : rest;
  const pathPart = slash >= 0 ? rest.slice(slash) : "";
  if (!hostPart) {
    return "";
  }
  let hasPort = false;
  if (hostPart.charAt(0) === "[") {
    hasPort = hostPart.indexOf("]:") >= 0;
  } else {
    hasPort = hostPart.indexOf(":") >= 0;
  }
  if (!hasPort) {
    hostPart += ":8085";
  }
  const base = scheme + hostPart + pathPart;
  if (!/^https?:\/\/[^/\s]+/i.test(base)) {
    return "";
  }
  return base;
}

function ensureConfigured(ctx) {
  let rawBase = configString(ctx, "baseUrl", "");
  if (!rawBase) {
    rawBase = configString(ctx, "gateway", "");
  }
  if (!rawBase) {
    rawBase = configString(ctx, "ip_address", "");
  }
  let sn = configString(ctx, "sn", "");
  if (!sn) {
    sn = configString(ctx, "iotid", "");
  }
  const base = normalizeGatewayBase(rawBase);
  if (!base) {
    throw new Error("请在语音插件配置中填写 NEXHOME 网关地址（baseUrl，例如 192.168.10.1:8085）");
  }
  if (!sn) {
    throw new Error("请在语音插件配置中填写 NEXHOME 网关 IOTID / SN（sn）");
  }
  return { base: base, sn: sn, key: base + "|" + sn };
}

function cacheKey(cfg) {
  return cfg.base + "|" + cfg.sn;
}

function errorText(err) {
  if (err && err.message) {
    return String(err.message);
  }
  return String(err);
}

function logComm(ctx, message) {
  if (!ctx || typeof ctx.log !== "function") {
    return;
  }
  let text = "NEXHOME通信：" + message;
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

function formatResponseBody(body) {
  const raw = String(body === undefined || body === null ? "" : body);
  let text = raw.replace(/\s+/g, " ").trim();
  if (text.length > 600) {
    text = text.slice(0, 600) + "...(截断，总长度" + raw.length + ")";
  }
  return text;
}

function utf8Bytes(text) {
  const s = String(text === undefined || text === null ? "" : text);
  const out = [];
  for (let i = 0; i < s.length; i++) {
    let code = s.charCodeAt(i);
    if (code < 0x80) {
      out.push(code);
    } else if (code < 0x800) {
      out.push(0xc0 | (code >> 6));
      out.push(0x80 | (code & 63));
    } else if (code >= 0xd800 && code <= 0xdbff && i + 1 < s.length) {
      const next = s.charCodeAt(i + 1);
      if (next >= 0xdc00 && next <= 0xdfff) {
        i++;
        const cp = 0x10000 + ((code - 0xd800) << 10) + (next - 0xdc00);
        out.push(0xf0 | (cp >> 18));
        out.push(0x80 | ((cp >> 12) & 63));
        out.push(0x80 | ((cp >> 6) & 63));
        out.push(0x80 | (cp & 63));
      } else {
        out.push(0xe0 | (code >> 12));
        out.push(0x80 | ((code >> 6) & 63));
        out.push(0x80 | (code & 63));
      }
    } else {
      out.push(0xe0 | (code >> 12));
      out.push(0x80 | ((code >> 6) & 63));
      out.push(0x80 | (code & 63));
    }
  }
  return out;
}

const MD5_SHIFTS = [
  [7, 12, 17, 22],
  [5, 9, 14, 20],
  [4, 11, 16, 23],
  [6, 10, 15, 21]
];

let md5Constants = null;

function md5K() {
  if (md5Constants) {
    return md5Constants;
  }
  const k = [];
  for (let i = 0; i < 64; i++) {
    k.push(Math.floor(Math.abs(Math.sin(i + 1)) * 4294967296) >>> 0);
  }
  md5Constants = k;
  return k;
}

function md5RotateLeft(value, bits) {
  return ((value << bits) | (value >>> (32 - bits))) >>> 0;
}

function md5WordToHexLE(word) {
  let out = "";
  const value = word >>> 0;
  for (let i = 0; i < 4; i++) {
    const byte = (value >>> (i * 8)) & 255;
    const hex = byte.toString(16);
    out += hex.length < 2 ? "0" + hex : hex;
  }
  return out;
}

function md5Hex(text) {
  const msg = utf8Bytes(text);
  const len = msg.length;
  const bitLen = len * 8;
  const totalLen = (((len + 8) >> 6) + 1) << 6;
  const words = [];
  for (let i = 0; i < totalLen; i++) {
    words.push(0);
  }
  for (let i = 0; i < len; i++) {
    words[i] = msg[i];
  }
  words[len] = 0x80;
  const lowBits = bitLen % 4294967296;
  const highBits = Math.floor(bitLen / 4294967296);
  const lenOffset = totalLen - 8;
  for (let i = 0; i < 4; i++) {
    words[lenOffset + i] = (lowBits >>> (i * 8)) & 255;
    words[lenOffset + 4 + i] = (highBits >>> (i * 8)) & 255;
  }

  const K = md5K();
  let a0 = 0x67452301;
  let b0 = 0xefcdab89;
  let c0 = 0x98badcfe;
  let d0 = 0x10325476;

  for (let chunk = 0; chunk < totalLen; chunk += 64) {
    const M = [];
    for (let i = 0; i < 16; i++) {
      const base = chunk + i * 4;
      M.push(
        (words[base] |
          (words[base + 1] << 8) |
          (words[base + 2] << 16) |
          (words[base + 3] << 24)) >>>
          0
      );
    }
    let A = a0;
    let B = b0;
    let C = c0;
    let D = d0;
    for (let i = 0; i < 64; i++) {
      let F;
      let g;
      if (i < 16) {
        F = (B & C) | (~B & D);
        g = i;
      } else if (i < 32) {
        F = (D & B) | (~D & C);
        g = (5 * i + 1) % 16;
      } else if (i < 48) {
        F = B ^ C ^ D;
        g = (3 * i + 5) % 16;
      } else {
        F = C ^ (B | ~D);
        g = (7 * i) % 16;
      }
      const combined = (A + (F >>> 0) + K[i] + M[g]) >>> 0;
      const shift = MD5_SHIFTS[Math.floor(i / 16)][i % 4];
      const rotated = md5RotateLeft(combined, shift);
      const nextB = (B + rotated) >>> 0;
      A = D;
      D = C;
      C = B;
      B = nextB;
    }
    a0 = (a0 + A) >>> 0;
    b0 = (b0 + B) >>> 0;
    c0 = (c0 + C) >>> 0;
    d0 = (d0 + D) >>> 0;
  }
  return (
    md5WordToHexLE(a0) +
    md5WordToHexLE(b0) +
    md5WordToHexLE(c0) +
    md5WordToHexLE(d0)
  ).toLowerCase();
}

function nexhomeAuthHeaders(cfg) {
  const now = String(Date.now());
  const timeMd5 = md5Hex(now);
  const snMd5 = md5Hex(cfg.sn);
  const password = md5Hex(snMd5.toLowerCase() + timeMd5.toLowerCase());
  return {
    Time: now,
    Password: password.toLowerCase(),
    Appid: "10000106",
    Version: "v1"
  };
}

function gatewayRaw(ctx, cfg, method, path, payload, retried) {
  const timeoutMS = Number(DEFAULTS.httpTimeoutMs);
  const headers = nexhomeAuthHeaders(cfg);
  headers.Accept = "application/json";
  const opts = {
    url: cfg.base + path,
    method: method,
    headers: headers,
    timeoutMs: isFinite(timeoutMS) ? timeoutMS : 10000
  };
  if (payload !== undefined && payload !== null) {
    opts.json = payload;
  }
  const payloadText = formatPayload(payload);
  // 不记录网关地址、SN、签名或请求头，只记录方法和路径。
  const requestDesc =
    method + " " + path +
    (payloadText ? " 请求=" + payloadText : "") +
    " 超时=" + opts.timeoutMs + "ms";
  const startedAt = Date.now();
  let res;
  try {
    res = ctx.http.request(opts);
  } catch (err) {
    const message = errorText(err);
    logComm(ctx, "失败 " + requestDesc + " 耗时=" + (Date.now() - startedAt) + "ms 错误=" + message);
    // 仅重读设备清单，避免重发可能已经生效的控制指令。
    if (!retried && method === "GET" && path === "/smarthome/devices" && /connection reset by peer/i.test(message)) {
      logComm(ctx, "连接被重置，重试读取设备清单一次");
      return gatewayRaw(ctx, cfg, method, path, payload, true);
    }
    throw new Error("无法连接 NEXHOME 网关：" + message);
  }
  const elapsed = Date.now() - startedAt;
  const bodyRaw = res.body === undefined || res.body === null ? "" : String(res.body);
  let detail =
    (res.ok ? "成功 " : "失败 ") + requestDesc +
    " HTTP=" + res.status +
    " 耗时=" + elapsed + "ms" +
    " 响应长度=" + bodyRaw.length;
  if (!res.ok) {
    const bodyText = formatResponseBody(bodyRaw);
    if (bodyText) {
      detail += " 响应=" + bodyText;
    }
  }
  logComm(ctx, detail);
  return res;
}

function parseGatewayJSON(res, contextName) {
  const raw = res && res.body !== undefined && res.body !== null ? String(res.body) : "";
  if (!raw.trim()) {
    throw new Error(contextName + "响应为空");
  }
  try {
    return JSON.parse(raw);
  } catch (_) {
    throw new Error("解析 NEXHOME " + contextName + "响应失败");
  }
}

function ensureLogin(ctx, cfg, force) {
  const key = cacheKey(cfg);
  if (!force && loginCache.key === key && Date.now() - loginCache.at < DEFAULTS.login_ttl_ms) {
    return;
  }
  const res = gatewayRaw(ctx, cfg, "POST", "/smarthome/login", { ip: "127.0.0.1" });
  if (res.status === 401 || res.status === 403) {
    throw new Error("NEXHOME 网关认证失败，请检查 IOTID / SN 是否正确");
  }
  if (!res.ok) {
    throw new Error("NEXHOME 网关登录失败（HTTP " + res.status + "）");
  }
  loginCache = { key: key, at: Date.now() };
}

function gatewayRequest(ctx, method, path, payload) {
  const cfg = ensureConfigured(ctx);
  ensureLogin(ctx, cfg, false);
  let res = gatewayRaw(ctx, cfg, method, path, payload);
  if ((res.status === 401 || res.status === 403) && path !== "/smarthome/login") {
    ensureLogin(ctx, cfg, true);
    res = gatewayRaw(ctx, cfg, method, path, payload);
  }
  if (res.status === 401 || res.status === 403) {
    throw new Error("NEXHOME 网关认证失败，请检查 IOTID / SN 是否正确");
  }
  if (!res.ok) {
    let detailText = "";
    try {
      const data = JSON.parse(String(res.body === undefined || res.body === null ? "" : res.body));
      if (data && (data.message || data.msg || data.error)) {
        detailText = String(data.message || data.msg || data.error);
      }
    } catch (_) {
      // 忽略非 JSON 错误响应体
    }
    throw new Error("NEXHOME 请求失败（HTTP " + res.status + "）" + (detailText ? "：" + detailText : ""));
  }
  return res;
}

function normalizeDevice(raw) {
  if (!raw || typeof raw !== "object") {
    return null;
  }
  let rawAddress = raw.address;
  if (rawAddress === undefined || rawAddress === null || String(rawAddress).trim() === "") {
    rawAddress = raw.deviceAddress !== undefined ? raw.deviceAddress : "";
  }
  const address = String(rawAddress === undefined || rawAddress === null ? "" : rawAddress).trim();
  let rawId = raw.id;
  if (rawId === undefined || rawId === null) {
    rawId = raw.device_id !== undefined ? raw.device_id : raw.deviceId;
  }
  const deviceId = String(rawId === undefined || rawId === null ? "" : rawId).trim();
  const entityId = address || deviceId;
  if (!entityId) {
    return null;
  }
  let rawType = raw.type;
  if (rawType === undefined || rawType === null) {
    rawType = raw.device_type_id !== undefined ? raw.device_type_id : raw.deviceType;
  }
  let type = String(rawType === undefined || rawType === null ? "" : rawType).trim();
  if (/^\d+$/.test(type)) {
    type = String(parseInt(type, 10));
  }
  const meta = Object.prototype.hasOwnProperty.call(DEVICE_TYPES, type) ? DEVICE_TYPES[type] : null;
  let rawName = raw.name;
  if (rawName === undefined || rawName === null || String(rawName).trim() === "") {
    rawName = raw.device_name !== undefined ? raw.device_name : entityId;
  }
  const name = String(rawName === undefined || rawName === null ? entityId : rawName).trim() || entityId;
  return {
    entity_id: entityId,
    address: address,
    device_id: deviceId || entityId,
    name: name,
    type: type,
    type_name: meta ? meta.name : (type ? "设备类型 " + type : "智能设备"),
    kind: meta ? meta.kind : "unknown",
    controllable: Boolean(meta && meta.controllable && address),
    identifiers: meta ? meta.identifiers.slice() : [],
    meta: meta
  };
}

function fetchDevices(ctx, force) {
  const cfg = ensureConfigured(ctx);
  const key = cacheKey(cfg);
  const now = Date.now();
  const ttl = Number(DEFAULTS.cacheTtlMs);
  if (
    !force &&
    deviceCache.devices &&
    deviceCache.key === key &&
    now - deviceCache.at < (isFinite(ttl) ? ttl : 30000)
  ) {
    return deviceCache.devices;
  }
  const res = gatewayRequest(ctx, "GET", "/smarthome/devices", null);
  const data = parseGatewayJSON(res, "设备列表");
  let elements = null;
  if (data) {
    if (data.result && Array.isArray(data.result.elements)) {
      elements = data.result.elements;
    } else if (data.result && Array.isArray(data.result.devices)) {
      elements = data.result.devices;
    } else if (Array.isArray(data.elements)) {
      elements = data.elements;
    } else if (Array.isArray(data.result)) {
      elements = data.result;
    } else if (Array.isArray(data)) {
      elements = data;
    }
  }
  if (!elements) {
    throw new Error("NEXHOME 设备列表格式无效");
  }
  const devices = [];
  for (let i = 0; i < elements.length; i++) {
    const device = normalizeDevice(elements[i]);
    if (device) {
      devices.push(device);
    }
  }
  deviceCache = { at: now, key: key, devices: devices };
  logComm(ctx, "解析设备列表成功，设备数=" + devices.length);
  return devices;
}

function copyStringMapValues(source) {
  const out = {};
  if (source) {
    const keys = Object.keys(source);
    for (let i = 0; i < keys.length; i++) {
      out[keys[i]] = source[keys[i]];
    }
  }
  return out;
}

function cachedProperties(cfg, device) {
  const key = cacheKey(cfg) + "|" + (device.address || device.entity_id);
  const entry = propertyCache[key];
  if (!entry) {
    return null;
  }
  return entry;
}

function updatePropertyCache(cfg, device, identifier, value) {
  const key = cacheKey(cfg) + "|" + (device.address || device.entity_id);
  let entry = propertyCache[key];
  if (!entry) {
    entry = { at: Date.now(), values: {} };
  }
  entry.values[identifier] = value;
  entry.at = Date.now();
  propertyCache[key] = entry;
}

function collectPropertyNode(node, out, depth, identifiers) {
  if (node === undefined || node === null || depth > 6) {
    return;
  }
  if (Array.isArray(node)) {
    for (let i = 0; i < node.length; i++) {
      collectPropertyNode(node[i], out, depth + 1, identifiers);
    }
    return;
  }
  if (typeof node !== "object") {
    return;
  }
  if (node.identifier !== undefined && node.identifier !== null) {
    const value = node.value !== undefined ? node.value : node.val;
    out.push({
      address: node.address !== undefined && node.address !== null ? String(node.address).trim() : "",
      identifier: String(node.identifier),
      value: value
    });
    return;
  }
  if (node.deviceProperty !== undefined) {
    collectPropertyNode(node.deviceProperty, out, depth + 1, identifiers);
    return;
  }
  if (node.properties !== undefined) {
    collectPropertyNode(node.properties, out, depth + 1, identifiers);
    return;
  }
  if (node.elements !== undefined) {
    collectPropertyNode(node.elements, out, depth + 1, identifiers);
    return;
  }
  for (let i = 0; i < identifiers.length; i++) {
    const id = identifiers[i];
    if (Object.prototype.hasOwnProperty.call(node, id) && typeof node[id] !== "object") {
      out.push({
        address: node.address !== undefined && node.address !== null ? String(node.address).trim() : "",
        identifier: id,
        value: node[id]
      });
    }
  }
}

function extractPropertyEntries(data, identifiers) {
  const out = [];
  if (!data) {
    return out;
  }
  if (data.result !== undefined) {
    collectPropertyNode(data.result, out, 0, identifiers);
  }
  if (out.length === 0) {
    collectPropertyNode(data, out, 0, identifiers);
  }
  return out;
}

function fetchProperties(ctx, device, requestedIdentifiers, force) {
  const identifiers = requestedIdentifiers && requestedIdentifiers.length
    ? requestedIdentifiers.slice()
    : device.identifiers.slice();
  if (identifiers.length === 0 || !device.address) {
    return {};
  }
  const cfg = ensureConfigured(ctx);
  const entry = cachedProperties(cfg, device);
  const now = Date.now();
  const ttl = Number(DEFAULTS.property_ttl_ms);
  if (!force && entry && now - entry.at < (isFinite(ttl) ? ttl : 8000)) {
    let complete = true;
    for (let i = 0; i < identifiers.length; i++) {
      if (!Object.prototype.hasOwnProperty.call(entry.values, identifiers[i])) {
        complete = false;
        break;
      }
    }
    if (complete) {
      return entry.values;
    }
  }
  const params = [];
  for (let i = 0; i < identifiers.length; i++) {
    params.push({ address: device.address, identifier: identifiers[i] });
  }
  const res = gatewayRequest(
    ctx,
    "POST",
    "/smarthome/devices/properties/realtime",
    { properties: params }
  );
  const data = parseGatewayJSON(res, "设备状态");
  const entries = extractPropertyEntries(data, identifiers);
  const values = entry ? copyStringMapValues(entry.values) : {};
  for (let i = 0; i < entries.length; i++) {
    const item = entries[i];
    if (item.address && item.address !== device.address) {
      continue;
    }
    values[item.identifier] = item.value;
  }
  propertyCache[cacheKey(cfg) + "|" + device.address] = { at: now, values: values };
  return values;
}

function controlProperty(ctx, device, identifier, value) {
  if (!device || !device.address) {
    throw new Error("设备缺少控制地址");
  }
  const cfg = ensureConfigured(ctx);
  const path = "/smarthome/devices/" + encodeURIComponent(device.address) + "/control";
  gatewayRequest(ctx, "POST", path, { identifier: identifier, value: value });
  updatePropertyCache(cfg, device, identifier, value);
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

function deviceNameCandidates(device) {
  const names = [normalizeName(device.name)];
  if (device.address) {
    names.push(normalizeName(device.address));
  }
  if (device.device_id) {
    names.push(normalizeName(device.device_id));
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
  // 新格式：{ entity_id/address: "别名" }（多个设备可使用同一别名，别名值也可以是数组）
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
  // 兼容旧格式：{ "别名": "entity_id/address" 或 ["地址1", "地址2"] }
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
      if (devices[j].entity_id === target || (devices[j].address && devices[j].address === target)) {
        found = devices[j];
        break;
      }
    }
    if (!found) {
      for (let j = 0; j < devices.length; j++) {
        if (
          normalizeName(devices[j].name) === normalizeName(target) ||
          normalizeName(devices[j].device_id) === normalizeName(target)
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
        normalizeName(device.device_id) === norm ||
        normalizeName(device.address) === norm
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
  let category = "";
  let rule = null;
  for (let i = 0; i < CATEGORY_RULES.length; i++) {
    const word = CATEGORY_RULES[i].word;
    if (s.length >= word.length && s.slice(s.length - word.length) === word) {
      category = word;
      rule = CATEGORY_RULES[i];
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
    rule: rule,
    hasQuantity: hasQuantity
  };
}

function candidateLabels(device, aliasMap) {
  const labels = [device.name];
  if (device.device_id) {
    labels.push(device.device_id);
  }
  const aliases = aliasMap && aliasMap[device.entity_id] ? aliasMap[device.entity_id] : [];
  for (let i = 0; i < aliases.length; i++) {
    labels.push(aliases[i]);
  }
  return labels;
}

function deviceMatchesAggregate(device, intent) {
  if (!device.controllable) {
    return false;
  }
  if (!intent.rule) {
    return true;
  }
  try {
    return Boolean(intent.rule.match(device));
  } catch (_) {
    return false;
  }
}

function resolveAggregateDevices(devices, intent, aliasMap) {
  const matched = [];
  for (let i = 0; i < devices.length; i++) {
    const device = devices[i];
    if (!deviceMatchesAggregate(device, intent)) {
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
    if (deviceMatchesAggregate(member, intent)) {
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
  return "没有找到可控的 NEXHOME 设备";
}

function rankDevices(devices, cleanName, includeAllDomains) {
  const matches = [];
  for (let i = 0; i < devices.length; i++) {
    const device = devices[i];
    if (!includeAllDomains && !device.controllable) {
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
    // 设备可能是刚添加到网关的，强制刷新一次缓存再查找。
    devices = filterAccessibleList(ctx, fetchDevices(ctx, true));
    matches = rankDevices(devices, name, includeAllDomains);
    if (matches.length === 0 && intent && (intent.category || intent.roomNorm)) {
      aliasMap = aliasNamesByEntity(ctx, devices);
      const aggregated = resolveAggregateDevicesWithGroups(ctx, devices, intent, aliasMap);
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
      labels.push(top[i].name + "（" + top[i].entity_id + "）");
    }
    const suffix = top.length > 4 ? " 等" : "";
    throw new Error("“" + name + "”匹配到多个设备：" + labels.join("、") + suffix + "，请说得更具体");
  }
  return [matches[0].device];
}

function isOnValue(value) {
  if (value === true || value === 1) {
    return true;
  }
  const s = String(value === undefined || value === null ? "" : value).trim().toLowerCase();
  return s === "1" || s === "true" || s === "on" || s === "open";
}

function powerStateText(value) {
  if (value === undefined || value === null || String(value).trim() === "") {
    return "未知";
  }
  return isOnValue(value) ? "开启" : "关闭";
}

function fanSpeedText(meta, value) {
  if (value === undefined || value === null || String(value).trim() === "") {
    return "";
  }
  const key = String(value).trim();
  if (meta && meta.fanModes && meta.fanModes[key]) {
    return meta.fanModes[key];
  }
  if (FAN_MODES_FULL[key]) {
    return FAN_MODES_FULL[key];
  }
  return key;
}

function climateModeText(meta, value) {
  if (value === undefined || value === null || String(value).trim() === "") {
    return "";
  }
  const key = String(value).trim();
  if (meta && meta.modes && meta.modes[key]) {
    return meta.modes[key];
  }
  if (CLIMATE_MODES_STD[key]) {
    return CLIMATE_MODES_STD[key];
  }
  return key;
}

function windDirectionText(value) {
  if (value === undefined || value === null || String(value).trim() === "") {
    return "";
  }
  const key = String(value).trim();
  return WIND_DIRECTIONS[key] || key;
}

function formatSensorReading(identifier, value) {
  if (value === undefined || value === null || String(value).trim() === "") {
    return "";
  }
  const info = SENSOR_LABELS[identifier] || { label: identifier, unit: "" };
  const num = formatNumberValue(value);
  const text = num !== "" ? num : String(value).trim();
  return info.label + text + (info.unit ? info.unit : "");
}

function coverStateText(device, values) {
  const meta = device.meta || {};
  if (meta.coverPosition || Object.prototype.hasOwnProperty.call(values, "Location")) {
    const locRaw = values.Location;
    if (locRaw !== undefined && locRaw !== null && String(locRaw).trim() !== "") {
      const loc = Number(locRaw);
      if (isFinite(loc)) {
        if (loc <= 0) {
          return "关闭";
        }
        if (loc >= 100) {
          return "打开";
        }
        return "位置" + formatNumberValue(loc) + "%";
      }
    }
  }
  if (Object.prototype.hasOwnProperty.call(values, "Open") || Object.prototype.hasOwnProperty.call(values, "Close")) {
    if (isOnValue(values.Open)) {
      return "打开";
    }
    if (Object.prototype.hasOwnProperty.call(values, "Close") || Object.prototype.hasOwnProperty.call(values, "Open")) {
      return "关闭";
    }
  }
  return "未知";
}

function describeDeviceState(device, values) {
  const meta = device.meta || {};
  const label = device.name;
  if (device.kind === "light") {
    let text = label + "当前状态：" + powerStateText(values.PowerSwitch);
    if (isOnValue(values.PowerSwitch)) {
      const brightness = formatNumberValue(values.Brightness);
      if (meta.dimmable && brightness !== "") {
        text += "，亮度" + brightness + "%";
      }
      if (meta.colorTemp) {
        const colorTem = formatNumberValue(values.ColorTem);
        if (colorTem !== "") {
          text += "，色温" + colorTem + "K";
        }
      }
    }
    return text;
  }
  if (device.kind === "switch") {
    return label + "当前状态：" + powerStateText(values.PowerSwitch);
  }
  if (device.kind === "climate") {
    let text = label + "当前状态：" + powerStateText(values.PowerSwitch);
    if (isOnValue(values.PowerSwitch)) {
      const mode = climateModeText(meta, values.WorkMode);
      const fan = fanSpeedText(meta, values.Windspeed);
      const current = formatNumberValue(values.Temperature);
      const target = formatNumberValue(values.TemperatureSet);
      if (mode) {
        text += "，模式" + mode;
      }
      if (fan) {
        text += "，风速" + fan;
      }
      if (current !== "") {
        text += "，当前温度" + current + "度";
      }
      if (target !== "") {
        text += "，目标温度" + target + "度";
      }
      if (meta.windDirection) {
        const dir = windDirectionText(values.WindDirection);
        if (dir) {
          text += "，风向" + dir;
        }
      }
    } else if (isOnValue(values.PowerSwitch) === false) {
      // 关闭时仍显示目标温度，便于用户下一次调节。
      const target = formatNumberValue(values.TemperatureSet);
      if (target !== "") {
        text += "，目标温度" + target + "度";
      }
    }
    return text;
  }
  if (device.kind === "fan") {
    let text = label + "当前状态：" + powerStateText(values.PowerSwitch);
    if (isOnValue(values.PowerSwitch)) {
      const fan = fanSpeedText(meta, values.Windspeed);
      if (fan) {
        text += "，风速" + fan;
      }
    }
    return text;
  }
  if (device.kind === "cover") {
    return label + "当前状态：" + coverStateText(device, values);
  }
  if (device.kind === "sensor") {
    const readings = [];
    for (let i = 0; i < device.identifiers.length; i++) {
      const id = device.identifiers[i];
      const reading = formatSensorReading(id, values[id]);
      if (reading) {
        readings.push(reading);
      }
    }
    if (readings.length === 0) {
      return label + "当前暂无读数";
    }
    return label + "当前：" + readings.join("，");
  }
  return label + "当前状态未知（暂不支持该设备类型" + (device.type ? "：" + device.type : "") + "）";
}

function entityLogLabel(device) {
  return device.name + "（" + (device.type_name || device.entity_id) + "）";
}

function logControlDevice(ctx, action, device, ok, detail) {
  if (!ctx || typeof ctx.log !== "function") {
    return;
  }
  const label = entityLogLabel(device);
  if (ok) {
    ctx.log("控制成功：" + action + " " + label + (detail ? "（" + detail + "）" : ""));
  } else {
    ctx.log("控制失败：" + action + " " + label + (detail ? "：" + detail : ""));
  }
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

function ensurePoweredOn(ctx, device) {
  // 始终先发送开启：设备可能刚被实体面板关闭，避免本地短缓存误判而跳过开启。
  controlProperty(ctx, device, "PowerSwitch", "1");
}

function toggleDevices(ctx, devices, on) {
  const action = on ? "开启" : "关闭";
  const successParts = [];
  let failures = devices.__failedTargets || 0;
  for (let i = 0; i < devices.length; i++) {
    const device = devices[i];
    if (!device.controllable) {
      logControlDevice(ctx, action, device, false, "不是可控设备");
      failures++;
      continue;
    }
    try {
      if (device.kind === "cover") {
        controlProperty(ctx, device, on ? "Open" : "Close", 1);
      } else {
        controlProperty(ctx, device, "PowerSwitch", on ? "1" : "0");
      }
    } catch (err) {
      logControlDevice(ctx, action, device, false, errorText(err));
      failures++;
      continue;
    }
    logControlDevice(ctx, action, device, true, device.kind === "cover" ? "服务 " + (on ? "Open" : "Close") : "服务 PowerSwitch");
    successParts.push((on ? "已打开" : "已关闭") + device.name);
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
  const devices = resolveEntities(ctx, rawName, false);
  // 对支持位置调节的窗帘，兼容“把客厅窗帘调到 50%”这类口令。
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
    const meta = device.meta || {};
    if (device.kind !== "light" || !meta.dimmable) {
      logControlDevice(ctx, action, device, false, "不是调光灯，不能调节亮度");
      failures++;
      continue;
    }
    try {
      if (percent === 0) {
        controlProperty(ctx, device, "PowerSwitch", "0");
      } else {
        ensurePoweredOn(ctx, device);
        controlProperty(ctx, device, "Brightness", percent);
      }
    } catch (err) {
      logControlDevice(ctx, action, device, false, errorText(err));
      failures++;
      continue;
    }
    if (percent === 0) {
      logControlDevice(ctx, action, device, true, "服务 PowerSwitch");
      successParts.push("已关闭" + device.name);
    } else {
      logControlDevice(ctx, action, device, true, "Brightness=" + percent);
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
  const action = "设置温度至" + value + "度";
  const successParts = [];
  let failures = devices.__failedTargets || 0;
  for (let i = 0; i < devices.length; i++) {
    const device = devices[i];
    if (device.kind !== "climate" || device.identifiers.indexOf("TemperatureSet") < 0) {
      logControlDevice(ctx, action, device, false, "不是空调或地暖设备，不能设置温度");
      failures++;
      continue;
    }
    try {
      controlProperty(ctx, device, "TemperatureSet", value);
    } catch (err) {
      logControlDevice(ctx, action, device, false, errorText(err));
      failures++;
      continue;
    }
    logControlDevice(ctx, action, device, true, "TemperatureSet=" + value);
    successParts.push("已将" + device.name + "温度调至" + formatNumberValue(value) + "度");
  }
  logControlSummary(ctx, action, successParts.length, failures);
  return formatControlResult(successParts, failures, "调节成功");
}

function normalizeFanSpeedLabel(raw) {
  let s = String(raw === undefined || raw === null ? "" : raw).trim();
  s = s.replace(/^调到|^调成|^设置为|^设为/, "");
  if (s === "低档" || s === "1档" || s === "一档") {
    return "低速";
  }
  if (s === "中档" || s === "2档" || s === "二档") {
    return "中速";
  }
  if (s === "高档" || s === "3档" || s === "三档") {
    return "高速";
  }
  return s;
}

function lookupMapKeyByLabel(map, label) {
  if (!map) {
    return "";
  }
  const keys = Object.keys(map);
  for (let i = 0; i < keys.length; i++) {
    if (map[keys[i]] === label) {
      return keys[i];
    }
  }
  return "";
}

function setFanSpeed(ctx, rawName, rawValue) {
  const speedLabel = normalizeFanSpeedLabel(rawValue);
  const devices = resolveEntities(ctx, rawName, false);
  const action = "设置风速至" + speedLabel;
  const successParts = [];
  let failures = devices.__failedTargets || 0;
  for (let i = 0; i < devices.length; i++) {
    const device = devices[i];
    const meta = device.meta || {};
    if ((device.kind !== "fan" && device.kind !== "climate") || !meta.fanModes) {
      logControlDevice(ctx, action, device, false, "该设备不支持风速调节");
      failures++;
      continue;
    }
    const code = lookupMapKeyByLabel(meta.fanModes, speedLabel);
    if (!code) {
      logControlDevice(ctx, action, device, false, "不支持风速“" + speedLabel + "”");
      failures++;
      continue;
    }
    try {
      ensurePoweredOn(ctx, device);
      controlProperty(ctx, device, "Windspeed", code);
    } catch (err) {
      logControlDevice(ctx, action, device, false, errorText(err));
      failures++;
      continue;
    }
    logControlDevice(ctx, action, device, true, "Windspeed=" + code);
    successParts.push("已将" + device.name + "风速调至" + speedLabel);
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
    const meta = device.meta || {};
    if (device.kind !== "climate" || !meta.modes) {
      logControlDevice(ctx, action, device, false, "该设备不支持模式切换");
      failures++;
      continue;
    }
    const code = lookupMapKeyByLabel(meta.modes, modeLabel);
    if (!code) {
      logControlDevice(ctx, action, device, false, "不支持模式“" + modeLabel + "”");
      failures++;
      continue;
    }
    try {
      ensurePoweredOn(ctx, device);
      controlProperty(ctx, device, "WorkMode", code);
    } catch (err) {
      logControlDevice(ctx, action, device, false, errorText(err));
      failures++;
      continue;
    }
    logControlDevice(ctx, action, device, true, "WorkMode=" + code);
    successParts.push("已将" + device.name + "切换到" + modeLabel + "模式");
  }
  logControlSummary(ctx, action, successParts.length, failures);
  return formatControlResult(successParts, failures, "切换成功");
}

function normalizeColorTempValue(rawValue) {
  const text = String(rawValue === undefined || rawValue === null ? "" : rawValue).trim();
  if (text === "暖光" || text === "暖白" || text === "暖色") {
    return 2700;
  }
  if (text === "中性光" || text === "正白" || text === "自然光") {
    return 4000;
  }
  if (text === "冷光" || text === "冷白" || text === "冷色") {
    return 6000;
  }
  const num = parseNumber(text.replace(/[kK开尔文\s]/g, ""));
  if (!isFinite(num)) {
    return NaN;
  }
  return Math.round(num);
}

function setColorTemp(ctx, rawName, rawValue) {
  const kelvin = normalizeColorTempValue(rawValue);
  if (!isFinite(kelvin)) {
    throw new Error("色温数值无效：" + rawValue);
  }
  if (kelvin < 2000 || kelvin > 6500) {
    throw new Error("色温应在 2000K 到 6500K 之间");
  }
  const devices = resolveEntities(ctx, rawName, false);
  const action = "设置色温至" + kelvin + "K";
  const successParts = [];
  let failures = devices.__failedTargets || 0;
  for (let i = 0; i < devices.length; i++) {
    const device = devices[i];
    const meta = device.meta || {};
    if (device.kind !== "light" || !meta.colorTemp) {
      logControlDevice(ctx, action, device, false, "不是色温灯，不能调节色温");
      failures++;
      continue;
    }
    try {
      ensurePoweredOn(ctx, device);
      controlProperty(ctx, device, "ColorTem", kelvin);
    } catch (err) {
      logControlDevice(ctx, action, device, false, errorText(err));
      failures++;
      continue;
    }
    logControlDevice(ctx, action, device, true, "ColorTem=" + kelvin);
    successParts.push("已将" + device.name + "色温调至" + kelvin + "K");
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
    const meta = device.meta || {};
    if (device.kind !== "cover") {
      logControlDevice(ctx, action, device, false, "不是窗帘设备，不能调节位置");
      failures++;
      continue;
    }
    if (!meta.coverPosition) {
      logControlDevice(ctx, action, device, false, "该窗帘不支持位置调节");
      failures++;
      continue;
    }
    try {
      controlProperty(ctx, device, "Location", percent);
    } catch (err) {
      logControlDevice(ctx, action, device, false, errorText(err));
      failures++;
      continue;
    }
    logControlDevice(ctx, action, device, true, "Location=" + percent);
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
    if (device.kind !== "cover") {
      logControlDevice(ctx, action, device, false, "不是窗帘设备，不能暂停");
      failures++;
      continue;
    }
    try {
      controlProperty(ctx, device, "Stop", 1);
    } catch (err) {
      logControlDevice(ctx, action, device, false, errorText(err));
      failures++;
      continue;
    }
    logControlDevice(ctx, action, device, true, "Stop=1");
    successParts.push("已停止" + device.name);
  }
  logControlSummary(ctx, action, successParts.length, failures);
  return formatControlResult(successParts, failures, "停止");
}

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
    return "没有找到可控的 NEXHOME 设备";
  }
  const suffix = controllable > names.length ? " 等" : "";
  return "共找到 " + controllable + " 个可控设备：" + names.join("、") + suffix;
}

function refreshDevices(ctx) {
  const devices = fetchDevices(ctx, true);
  propertyCache = {};
  let controllable = 0;
  for (let i = 0; i < devices.length; i++) {
    if (devices[i].controllable) {
      controllable++;
    }
  }
  return "已刷新 NEXHOME 设备，共 " + devices.length + " 个设备，其中 " + controllable + " 个可控设备";
}

function listDevicesForConfig(ctx) {
  const devices = fetchDevices(ctx, true);
  const list = [];
  for (let i = 0; i < devices.length; i++) {
    const device = devices[i];
    list.push({
      entity_id: device.entity_id,
      address: device.address,
      name: device.name,
      domain: device.type_name,
      state: "",
      controllable: device.controllable,
      device_type: device.type,
      kind: device.kind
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

function queryDeviceStates(ctx, rawName) {
  const devices = resolveEntities(ctx, rawName, true);
  const parts = [];
  for (let i = 0; i < devices.length; i++) {
    const device = devices[i];
    const values = fetchProperties(ctx, device, device.identifiers, true);
    parts.push(describeDeviceState(device, values));
  }
  return parts.join("；");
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

  // 色温：把客厅灯色温调到4000K / 把书房灯调成暖光
  let m = /^(?:把|将)?(.+?)(?:的)?色温(?:调到|调成|调节到|设置为|设为)?([零〇一二两三四五六七八九十百千\d.]+)\s*(?:k|K|开尔文)?$/.exec(q);
  if (m && m[1].trim()) {
    return { id: "set_color_temp", arg: m[1].trim(), match: [q, m[1].trim(), m[2]] };
  }
  m = /^(?:把|将)?(.+?)(?:的)?(?:调到|调成|设置为|设为)(暖光|暖白|暖色|中性光|正白|自然光|冷光|冷白|冷色)$/.exec(q);
  if (m && m[1].trim()) {
    return { id: "set_color_temp", arg: m[1].trim(), match: [q, m[1].trim(), m[2]] };
  }

  // 风速：把主卧空调风速调到高速 / 把客厅新风调到低速
  m = /^(?:把|将)?(.+?)(?:的)?(?:风速|风量|档位)(?:调到|调成|调节到|设置为|设为|开到|切换到)?(自动|低速|中速|高速|超静|超强|中低|中高|低档|中档|高档|[1-7一二三四五六七]档)$/.exec(q);
  if (m && m[1].trim()) {
    return { id: "set_fan_speed", arg: m[1].trim(), match: [q, m[1].trim(), m[2]] };
  }
  m = /^(?:把|将)?(.+?(?:新风|排风扇|风扇))(?:的)?(?:调到|调成|切换到|设为)(自动|低速|中速|高速|超静|超强|中低|中高|低档|中档|高档)$/.exec(q);
  if (m && m[1].trim()) {
    return { id: "set_fan_speed", arg: m[1].trim(), match: [q, m[1].trim(), m[2]] };
  }

  // 空调模式：把主卧空调调到制冷模式 / 打开主卧空调制热模式
  m = /^(?:把|将)?(.+?)(?:的)?(?:模式)?(?:调到|调成|切换到|切换成|设置为|设为)(制冷|制热|除湿|送风|自动|地暖|制热加地暖|制热和地暖|制热\+地暖)(?:模式)?$/.exec(q);
  if (m && m[1].trim()) {
    return { id: "set_climate_mode", arg: m[1].trim(), match: [q, m[1].trim(), m[2]] };
  }
  m = /^(?:打开|开启)(.+?)(制冷|制热|除湿|送风|制热加地暖|制热和地暖|制热\+地暖|地暖)模式$/.exec(q);
  if (m && m[1].trim()) {
    return { id: "set_climate_mode", arg: m[1].trim(), match: [q, m[1].trim(), m[2]] };
  }

  // 窗帘位置：把客厅窗帘打开到50% / 客厅窗帘位置调到50% / 客厅窗帘位置50%
  m = /^(?:把|将)?(.+?(?:窗帘|帘))(?:(?:的)?(?:位置|开合度|开度))?(?:调到|调成|设置为|设为|打开到|开到)([零〇一二两三四五六七八九十百\d.]+)\s*(?:%|％)?$/.exec(q);
  if (m && m[1].trim()) {
    return { id: "set_cover_position", arg: m[1].trim(), match: [q, m[1].trim(), m[2]] };
  }
  m = /^(?:把|将)?(.+?)(?:的)?(?:位置|开合度|开度)(?:调到|调成|设置为|设为)?([零〇一二两三四五六七八九十百\d.]+)\s*(?:%|％)?$/.exec(q);
  if (m && m[1].trim()) {
    return { id: "set_cover_position", arg: m[1].trim(), match: [q, m[1].trim(), m[2]] };
  }

  // 停止窗帘：暂停客厅窗帘 / 客厅窗帘暂停
  m = /^(?:停止|暂停|停下)(.+?(?:窗帘|帘))$/.exec(q);
  if (m && m[1].trim()) {
    return { id: "stop_cover", arg: m[1].trim(), match: [q, m[1].trim()] };
  }
  m = /^(.+?(?:窗帘|帘))(?:暂停|停止|停下)$/.exec(q);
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
  m = new RegExp("^(?:" + queryPattern + ")(.+?(?:温度|湿度|温湿度|亮度|色温|电量|风速|位置|开合度|PM2\\.5|PM25|CO2|甲醛|VOC))$").exec(q);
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
  name: "NEXHOME 语音控制",
  version: "1.1.2",
  author: "MiniHomeMusic",
  description: "直接通过局域网控制 NEXHOME 网关里的灯光、空调、地暖、窗帘、新风、传感器等设备，支持设备别名、设备组、情景模式和按房间批量控制",
  help: {
    intro: "填好 NEXHOME 网关地址和 IOTID（SN）后，就可以直接对小爱音箱说“打开客厅灯”“把主卧空调调到 26 度”“关闭客厅窗帘”，也可以通过设备组、房间批量口令和情景模式一次控制多个设备。",
    sections: [
      {
        title: "首次使用（4 步）",
        items: [
          "在 NEXHOME 施工 APP 或 AIHome 中查看中控网关的局域网 IP / 端口（默认 8085）和 IOTID（SN）。",
          "切到本页的“插件配置”标签页，在“连接配置”填入“NEXHOME 网关地址”（例如 192.168.10.1:8085，可省略 http://）和“IOTID / SN”，点击“保存插件配置”。",
          "保存后，在同一页的“设备与别名”点击“刷新设备列表”，确认能看到家里的设备；需要的话给设备填写简短别名并点击“保存别名”，也可以在“设备组”里勾选多个设备创建“客厅灯组”并点击“保存设备组”。",
          "返回“系统设置 → 语音插件”列表，在“测试语音指令”分组输入“打开客厅灯”测试；成功后就可以直接对小爱音箱说这句话。"
        ]
      },
      {
        title: "可以怎么用",
        items: [
          "开关和调节：打开客厅灯、关闭客厅灯、把客厅灯亮度调到 60%、把客厅灯色温调到 4000K、把主卧空调调到 26 度。",
          "空调和地暖：把主卧空调调到制冷模式、把主卧空调风速调到高速、打开卫生间地暖、把地暖温度设为 24 度。",
          "窗帘：打开客厅窗帘、关闭客厅窗帘、暂停客厅窗帘、把客厅窗帘打开到 50%。",
          "新风和排风扇：打开客厅新风、关闭排风扇、把客厅新风调到低速。",
          "设备组：在“设备组”里把多个设备设成一个组（例如“客厅灯组”），之后说“打开客厅灯组”“关闭客厅灯组”“把客厅灯组亮度调到 50%”即可同时控制组内所有设备。",
          "按房间批量控制：关闭餐厅所有的灯、打开餐厅所有的灯、关闭所有灯、把餐厅的灯都关掉；也可以说“打开所有设备”控制家里全部可控设备。",
          "多个设备一起控制：关闭餐厅的大灯、灯带和射灯；用顿号、逗号、分号或“和 / 及 / 与 / 跟 / 以及 / 还有”分隔多个设备，第一项带“的”时后续项目会自动沿用房间前缀（如“餐厅的”）；亮度、温度、窗帘位置和状态查询同样支持多个设备。",
          "情景模式：在“情景模式”里填写名称（例如“观影模式”）并按顺序添加多条语音指令步骤（例如：关闭客厅的所有窗帘、关闭客厅所有灯光、关闭餐厅所有灯光），保存后直接说“观影模式”或“切换到观影模式”即可按顺序执行。",
          "查询状态：查询客厅灯状态、客厅灯组状态、客厅温度多少、客厅温湿度怎么样了、主卧空调怎么样了。",
          "查看设备：家里有哪些设备。"
        ]
      },
      {
        title: "设备别名与设备组",
        items: [
          "网关里的设备名称太长或不好读时，可以在“设备与别名”里给它起一个简短别名（保存在 aliases 配置项），之后直接说“打开客厅主灯”即可。",
          "需要一次控制多个设备时，在“设备组”里填写组名并勾选设备，点击“保存设备组”（保存在 groups 配置项）；之后用组名发指令，组内所有设备会一起执行。",
          "网关新添加、改名或删除设备后，说“刷新 NEXHOME 设备”或在“设备与别名”点击“刷新设备列表”。",
          "需要把 NEXHOME、Home Assistant、米家等不同插件里的设备编成同一个设备组，或让情景模式跨插件执行时，可在“系统设置 → 语音插件”页面的「跨插件配置」分组中统一配置；共享配置优先于本插件内的同名设备组 / 情景模式。"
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
          "无法连接 NEXHOME 网关：确认本机与网关在同一个局域网，地址和端口填写正确（默认端口 8085），网关没有启用访问限制。",
          "提示认证失败：IOTID / SN 填错或包含多余空格，请从施工 APP 或 AIHome 重新确认后保存插件配置。",
          "没有找到设备：插件在找不到设备时会静默忽略，不会播报错误；请先在“设备与别名”刷新设备列表，新加入网关的设备需要网关先同步完成。部分网关型号（如 Z100-A）无法查看负载 ID 时，可能需要联系施工方确认 IOTID。",
          "有些设备显示暂不支持：插件按 Home Assistant NEXHOME 集成已支持的网关设备类型处理灯光、空调、地暖、窗帘、新风、传感器等；遇到新型号会显示为不可控设备，不影响其他设备使用。",
          "控制部分设备没成功：找不到设备时静默忽略；设备存在但执行失败不会中断其余设备，语音只播报成功设备，失败数量写入结果和系统日志，每个设备的成功结果、失败原因和汇总都可以在系统日志中查看。每次与 NEXHOME 网关的 HTTP 通信也会记录方法、路径、请求说明、状态码、耗时和响应长度，便于排查超时或认证问题。"
        ]
      },
      {
        title: "安全提示",
        items: [
          "IOTID / SN 用于计算每次请求的签名密码，只保存在本机插件配置中，不会写入日志；请不要把包含真实配置或脚本的内容发给别人。",
          "语音插件脚本会在本机以当前用户权限运行，请只安装你信任的脚本。"
        ]
      }
    ]
  },
  timeoutMs: 60000,
  userVariables: [
    {
      key: "baseUrl",
      name: "NEXHOME 网关地址",
      hint: "例如 192.168.10.1:8085（默认端口 8085，可省略 http://）",
      type: "text",
      group: "连接配置"
    },
    {
      key: "sn",
      name: "IOTID / SN",
      hint: "网关序列号 IOTID，可在 NEXHOME 施工 APP 或 AIHome 中查看",
      type: "text",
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
      hint: "用于亮度/温度/色温/位置，默认：调到,调成,调节到,设置为,设为",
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
      hint: "说这些口令时会重新向 NEXHOME 网关读取一次设备；用逗号分隔完整口令，例如：刷新智能家居,刷新NEXHOME设备",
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
      description: "重新读取网关里的设备清单：在 NEXHOME 网关里新增、删除或改名设备后说一次，之后语音就能识别新设备；平时不用执行",
      match: ["刷新智能家居", "刷新智能家居设备", "刷新NEXHOME", "刷新NEXHOME设备", "刷新网关设备", "刷新HA设备"],
      examples: ["刷新NEXHOME设备", "刷新智能家居设备"],
      handler(ctx) {
        return refreshDevices(ctx);
      }
    },
    {
      id: "devices",
      description: "问它家里有哪些可控的 NEXHOME 设备（灯光、空调、地暖、窗帘、新风、排风扇等）",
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
        /^(?:把|将)?(.+?)(?:的)?(?:调到|调成|设置为|设为)(暖光|暖白|暖色|中性光|正白|自然光|冷光|冷白|冷色)$/
      ],
      examples: ["把客厅灯色温调到4000K", "把书房灯调成暖光"],
      handler(ctx, match) {
        return setColorTemp(ctx, match[1], match[2]);
      }
    },
    {
      id: "set_fan_speed",
      description: "调节空调、新风或排风扇的风速（自动 / 低速 / 中速 / 高速 / 超静 / 超强等）",
      match: [
        /^(?:把|将)?(.+?)(?:的)?(?:风速|风量|档位)(?:调到|调成|调节到|设置为|设为|开到|切换到)?(自动|低速|中速|高速|超静|超强|中低|中高|低档|中档|高档|[1-7一二三四五六七]档)$/,
        /^(?:把|将)?(.+?(?:新风|排风扇|风扇))(?:的)?(?:调到|调成|切换到|设为)(自动|低速|中速|高速|超静|超强|中低|中高|低档|中档|高档)$/
      ],
      examples: ["把主卧空调风速调到高速", "把客厅新风调到低速"],
      handler(ctx, match) {
        return setFanSpeed(ctx, match[1], match[2]);
      }
    },
    {
      id: "set_climate_mode",
      description: "切换空调或地暖的工作模式（制冷 / 制热 / 除湿 / 送风 / 自动 / 地暖）",
      match: [
        /^(?:把|将)?(.+?)(?:的)?(?:模式)?(?:调到|调成|切换到|切换成|设置为|设为)(制冷|制热|除湿|送风|自动|地暖|制热加地暖|制热和地暖|制热\+地暖)(?:模式)?$/,
        /^(?:打开|开启)(.+?)(制冷|制热|除湿|送风|制热加地暖|制热和地暖|制热\+地暖|地暖)模式$/
      ],
      examples: ["把主卧空调调到制冷模式", "打开主卧空调制热模式"],
      handler(ctx, match) {
        return setClimateMode(ctx, match[1], match[2]);
      }
    },
    {
      id: "set_cover_position",
      description: "把支持定位的窗帘打开到指定百分比位置",
      match: [
        /^(?:把|将)?(.+?(?:窗帘|帘))(?:(?:的)?(?:位置|开合度|开度))?(?:调到|调成|设置为|设为|打开到|开到)([零〇一二两三四五六七八九十百\d.]+)\s*(?:%|％)?$/,
        /^(?:把|将)?(.+?)(?:的)?(?:位置|开合度|开度)(?:调到|调成|设置为|设为)?([零〇一二两三四五六七八九十百\d.]+)\s*(?:%|％)?$/
      ],
      examples: ["把客厅窗帘打开到50%", "客厅窗帘位置调到50%"],
      handler(ctx, match) {
        return setCoverPosition(ctx, match[1], match[2]);
      }
    },
    {
      id: "stop_cover",
      description: "暂停正在开合中的窗帘",
      match: [
        /^(?:停止|暂停|停下)(.+?(?:窗帘|帘))$/,
        /^(.+?(?:窗帘|帘))(?:暂停|停止|停下)$/
      ],
      examples: ["暂停客厅窗帘", "客厅窗帘暂停"],
      handler(ctx, match) {
        return stopCover(ctx, match[1]);
      }
    },
    {
      id: "set_temperature",
      description: "把空调或地暖调到指定温度",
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
      description: "把调光灯或色温灯的亮度调到指定百分比",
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
      description: "打开灯光、开关、空调、地暖、窗帘、新风或排风扇等设备；也说设备组或“餐厅所有的灯”“所有灯”批量打开",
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
      description: "关闭灯光、开关、空调、地暖、窗帘、新风或排风扇等设备；也说设备组或“关闭餐厅所有的灯”“关闭所有灯”批量关闭",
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
      description: "问它灯、空调、地暖、窗帘、新风或传感器现在开着还是关着、温度/亮度/湿度是多少",
      match: [
        /^(?:查询|查看|看看|检查)(.+?)(?:的)?(?:状态|情况|怎么样了|状态怎么样)$/,
        /^(.+?)(?:的)?(?:状态怎么样|怎么样了|状态|情况)$/,
        /^(?:查询|查看|看看|检查)(.+?(?:温度|湿度|温湿度|亮度|色温|电量|风速|位置|开合度|PM2\.5|PM25|CO2|甲醛|VOC))$/,
        /^(.+?)(?:是多少|多少|几度)$/
      ],
      examples: ["查询客厅灯状态", "客厅温度多少", "主卧空调怎么样了"],
      handler(ctx, match) {
        return queryDeviceStates(ctx, match[1]);
      }
    }
  ]
};
