/**
 * flac.music.hi.cn MusicFree 下载插件
 *
 * 站点接口：POST https://flac.music.hi.cn/ajax.php?act=<action>
 * 常用链路：search -> getUrl -> 酷我/网易 CDN 直链；getLyric 获取 LRC。
 *
 * 音源说明：
 * - kuwo：站点直连酷我，通常返回 FLAC 无损、320K MP3、128K MP3 三档；
 * - myhkw：站点的包装源，只用于搜索备用；拿到 myhkw:kw:<id> 后会再查酷我
 *   详情并走酷我直链，避免把包装源的试听片段当成完整歌曲下载；
 * - quark：只返回网盘分享链接，不能直接播放/下载，本插件不使用。
 *
 * MiniHomeMusic 在播放和下载时都会以 standard 调用 getMediaSource，
 * 因此这里按 quality 变量自行选择音质，默认 best（无损优先）。
 */

const axios = require("axios");
const qs = require("qs");

const API_BASE = "https://flac.music.hi.cn/ajax.php";
const PLATFORM = "FLAC音乐下载";
const DEFAULT_PAGE_SIZE = 24;
const MAX_PAGE_SIZE = 50;
const SEARCH_CACHE_TTL = 5 * 60 * 1000;
const SEARCH_CACHE_LIMIT = 40;
const REQUEST_HEADERS = {
  "Content-Type": "application/x-www-form-urlencoded;charset=UTF-8",
  "Accept": "application/json, text/plain, */*",
  "Referer": "https://flac.music.hi.cn/",
};

const searchCache = new Map();

function trimText(value) {
  return String(value === undefined || value === null ? "" : value)
    .replace(/\s+/g, " ")
    .trim();
}

function toNumber(value) {
  const num = Number(value);
  return Number.isFinite(num) ? num : 0;
}

function normalizeURL(value) {
  const url = trimText(value);
  if (!url) return "";
  if (url.indexOf("//") === 0) return "https:" + url;
  return url.replace(/^http:\/\//i, "https://");
}

function normalizeMinfo(raw) {
  if (!Array.isArray(raw)) return [];
  const out = [];
  raw.forEach(function (entry) {
    if (!entry || typeof entry !== "object") return;
    const format = trimText(entry.format).toLowerCase();
    if (!format) return;
    out.push({
      level: trimText(entry.level),
      bitrate: trimText(entry.bitrate),
      format: format,
      size: trimText(entry.size),
    });
  });
  return out;
}

function readConfig() {
  let values = {};
  try {
    values = env.getUserVariables() || {};
  } catch (e) {
    values = {};
  }
  const source = trimText(values.source).toLowerCase();
  const quality = trimText(values.quality).toLowerCase();
  return {
    source: source === "kuwo" || source === "myhkw" ? source : "auto",
    quality: quality === "mp3" || quality === "low" ? quality : "best",
  };
}

function isExpiredEntry(entry) {
  return !entry || entry.expires <= Date.now();
}

function cacheGet(key) {
  const entry = searchCache.get(key);
  if (!entry) return null;
  if (isExpiredEntry(entry)) {
    searchCache.delete(key);
    return null;
  }
  return entry.data;
}

function cacheSet(key, data) {
  if (searchCache.size >= SEARCH_CACHE_LIMIT) {
    const firstKey = searchCache.keys().next().value;
    if (firstKey !== undefined) searchCache.delete(firstKey);
  }
  searchCache.set(key, { data: data, expires: Date.now() + SEARCH_CACHE_TTL });
}

async function apiPost(act, params) {
  const url = API_BASE + "?act=" + encodeURIComponent(act);
  const response = await axios.post(url, qs.stringify(params || {}), {
    headers: REQUEST_HEADERS,
    timeout: 15000,
  });
  let payload = response && response.data;
  if (typeof payload === "string") {
    try {
      payload = JSON.parse(payload);
    } catch (e) {
      throw new Error("站点接口返回了无法解析的内容");
    }
  }
  if (!payload || typeof payload !== "object") {
    throw new Error("站点接口返回内容为空");
  }
  if (payload.code !== 0) {
    const error = new Error(payload.msg || ("站点接口错误（code=" + payload.code + "）"));
    error.apiCode = payload.code;
    throw error;
  }
  return payload.data || {};
}

async function searchPost(params) {
  try {
    return await apiPost("search", params);
  } catch (error) {
    // 来源站接口偶发返回 code=-1（搜索失败/重试），短暂重试一次。
    if (error && error.apiCode === -1) {
      return await apiPost("search", params);
    }
    throw error;
  }
}

function mapTrack(raw, platform) {
  if (!raw || typeof raw !== "object") return null;
  const isWrapper = platform === "myhkw";
  const songid = isWrapper
    ? trimText(raw.media_id || raw.id)
    : trimText(raw.id);
  if (!songid) return null;
  const item = {
    id: songid,
    songid: songid,
    sourcePlatform: isWrapper ? "myhkw" : "kuwo",
    title: trimText(raw.name || raw.title),
    artist: trimText(raw.artist),
    album: trimText(raw.album_name || raw.album),
    artwork: normalizeURL(raw.pic_url || raw.artwork),
    duration: toNumber(raw.duration),
    minfo: normalizeMinfo(raw.minfo),
    apiTime: raw.time !== undefined && raw.time !== null ? raw.time : "",
    apiSign: trimText(raw.sign),
    platform: PLATFORM,
  };
  if (raw.album_id !== undefined && raw.album_id !== null && String(raw.album_id) !== "0") {
    item.albumId = String(raw.album_id);
  }
  if (raw.artist_id !== undefined && raw.artist_id !== null && String(raw.artist_id) !== "0") {
    item.artistId = String(raw.artist_id);
  }
  return item;
}

function mapTrackList(list, platform) {
  if (!Array.isArray(list)) return [];
  const seen = {};
  const items = [];
  for (let i = 0; i < list.length; i++) {
    const item = mapTrack(list[i], platform);
    if (!item || seen[item.id]) continue;
    seen[item.id] = true;
    items.push(item);
  }
  return items;
}

async function searchPlatform(platform, keyword, page, size) {
  if (platform === "myhkw") {
    const data = await searchPost({
      platform: "myhkw",
      type: "kw",
      keyword: keyword,
      page: page,
      size: size,
    });
    return { list: Array.isArray(data.list) ? data.list : [], total: null };
  }
  const data = await searchPost({
    platform: "kuwo",
    keyword: keyword,
    page: page,
    size: size,
  });
  return {
    list: Array.isArray(data.list) ? data.list : [],
    total: data.total !== undefined && data.total !== null ? Number(data.total) : null,
  };
}

function normalizePageSize(value) {
  const num = Math.floor(Number(value));
  if (!Number.isFinite(num) || num <= 0) return DEFAULT_PAGE_SIZE;
  if (num > MAX_PAGE_SIZE) return MAX_PAGE_SIZE;
  return num;
}

function buildPageResult(data, platform, page, size) {
  const items = mapTrackList(data.list, platform);
  const total = data.total;
  const hasKnownTotal = total !== null && Number.isFinite(total) && total > 0;
  // The site may return fewer items than `size` even when the upstream total
  // is much larger; only trust total when the site provides one.
  const isEnd = hasKnownTotal ? page * size >= total : items.length < size;
  return { isEnd: isEnd, data: items };
}

async function search(query, page, type, limit) {
  const keyword = trimText(query);
  const currentPage = Math.max(1, Number(page) || 1);
  const pageSize = normalizePageSize(limit);
  if (!keyword) return { isEnd: true, data: [] };
  if (type && type !== "music") return { isEnd: true, data: [] };

  const config = readConfig();
  const cacheKey =
    config.source + "|" + keyword + "|" + currentPage + "|" + pageSize;
  const cached = cacheGet(cacheKey);
  if (cached) return cached;

  let result;
  if (config.source === "myhkw") {
    result = buildPageResult(
      await searchPlatform("myhkw", keyword, currentPage, pageSize),
      "myhkw",
      currentPage,
      pageSize
    );
  } else {
    result = buildPageResult(
      await searchPlatform("kuwo", keyword, currentPage, pageSize),
      "kuwo",
      currentPage,
      pageSize
    );
    // 酷我偶尔会返回空列表；自动模式下无结果时回退到包装源搜索，
    // 取链阶段再把 myhkw:kw:<id> 转成酷我直连信息，避免下载试听片段。
    if (config.source === "auto" && result.data.length === 0) {
      try {
        const fallback = buildPageResult(
          await searchPlatform("myhkw", keyword, currentPage, pageSize),
          "myhkw",
          currentPage,
          pageSize
        );
        if (fallback.data.length > 0) result = fallback;
      } catch (e) {
        // 备用源失败时保留原始空结果，不掩盖主源行为。
      }
    }
  }
  cacheSet(cacheKey, result);
  return result;
}

function optionKey(option) {
  return trimText(option.format).toLowerCase() + ":" + trimText(option.bitrate);
}

function optionRankForBest(option) {
  const format = trimText(option.format).toLowerCase();
  const bitrate = toNumber(option.bitrate);
  if (format === "flac") return 3000000 + bitrate;
  if (format === "mp3" || format === "aac" || format === "m4a") return 2000000 + bitrate;
  return 1000000 + bitrate;
}

function optionRankForMP3(option) {
  const format = trimText(option.format).toLowerCase();
  const bitrate = toNumber(option.bitrate);
  if (format === "mp3" || format === "aac" || format === "m4a") return 3000000 + bitrate;
  if (format === "flac") return 1000000 + bitrate;
  return 2000000 + bitrate;
}

function optionRankForLow(option) {
  const format = trimText(option.format).toLowerCase();
  const bitrate = toNumber(option.bitrate);
  if (format === "mp3" || format === "aac" || format === "m4a") {
    if (bitrate > 0 && bitrate <= 128) return 3000000 - bitrate;
    return 2000000 - bitrate;
  }
  if (format === "flac") return 1000000;
  return 1500000;
}

function buildOptions(minfo, quality, platform) {
  let list = normalizeMinfo(minfo);
  if (platform === "myhkw") {
    if (list.length === 0) list = [{ format: "mp3", bitrate: "320", size: "", level: "" }];
    list = list.map(function (entry) {
      return {
        level: entry.level,
        format: "mp3",
        bitrate: entry.bitrate || "320",
        size: entry.size,
      };
    });
  }
  if (list.length === 0) {
    if (quality === "low") {
      list = [{ format: "mp3", bitrate: "128" }, { format: "mp3", bitrate: "320" }];
    } else if (quality === "mp3") {
      list = [{ format: "mp3", bitrate: "320" }, { format: "mp3", bitrate: "128" }];
    } else {
      list = [{ format: "flac", bitrate: "2000" }, { format: "mp3", bitrate: "320" }];
    }
  }
  const ranker =
    quality === "mp3"
      ? optionRankForMP3
      : quality === "low"
        ? optionRankForLow
        : optionRankForBest;
  const sorted = list.slice().sort(function (a, b) {
    return ranker(b) - ranker(a);
  });
  const seen = {};
  const options = [];
  for (let i = 0; i < sorted.length && options.length < 3; i++) {
    const option = {
      format: trimText(sorted[i].format).toLowerCase() || "mp3",
      bitrate: trimText(sorted[i].bitrate),
    };
    const key = optionKey(option);
    if (seen[key]) continue;
    seen[key] = true;
    options.push(option);
  }
  return options;
}

function parseSongID(value) {
  const text = trimText(value);
  const idx = text.lastIndexOf(":");
  return idx >= 0 ? text.slice(idx + 1) : text;
}

function itemSource(item) {
  const id = trimText(item && (item.songid || item.media_id || item.id));
  let platform = trimText(item && item.sourcePlatform).toLowerCase();
  if (!platform) {
    platform = id.indexOf("myhkw:") === 0 ? "myhkw" : "kuwo";
  }
  let songid = trimText(item && (item.songid || item.media_id)) || id;
  if (platform === "kuwo") songid = parseSongID(songid);
  return { platform: platform, songid: songid };
}

function hasCredentials(item, source) {
  const minfo = normalizeMinfo(item && item.minfo);
  const time = item && item.apiTime !== undefined && item.apiTime !== null ? item.apiTime : item && item.time;
  const sign = trimText(item && (item.apiSign || item.sign));
  if (source.platform === "myhkw") {
    return Boolean(time) && Boolean(sign);
  }
  return minfo.length > 0 && Boolean(time) && Boolean(sign);
}

async function lookupKuwoSong(songid) {
  if (!/^\d+$/.test(String(songid || ""))) return null;
  const data = await apiPost("song", {
    platform: "kuwo",
    id: songid,
    page: 1,
    size: 1,
  });
  const list = Array.isArray(data.list) ? data.list : [];
  for (let i = 0; i < list.length; i++) {
    if (String(list[i].id) === String(songid)) return mapTrack(list[i], "kuwo");
  }
  return null;
}

async function hydrateItem(item) {
  const source = itemSource(item);
  if (!source.songid) throw new Error("歌曲缺少 ID，无法解析下载地址");

  if (source.platform === "myhkw") {
    // 包装源 direct 播放链接通常是试听片段；只借用它的搜索命中结果，
    // 用其中的酷我 song id 重新查酷我详情，拿到完整时长的无损/MP3 直链。
    const kuwoID = parseSongID(source.songid);
    const direct = await lookupKuwoSong(kuwoID);
    if (!direct) {
      throw new Error("该歌曲没有可用的酷我直连信息，请更换搜索结果");
    }
    const merged = Object.assign({}, item, direct, { id: item.id || direct.id });
    return {
      item: merged,
      source: { platform: "kuwo", songid: direct.songid || kuwoID },
    };
  }

  if (hasCredentials(item, source)) {
    return {
      item: item,
      source: source,
    };
  }
  const fresh = await lookupKuwoSong(source.songid);
  if (!fresh) throw new Error("歌曲凭证已失效，请重新搜索");
  const merged = Object.assign({}, item, fresh, { id: item.id || fresh.id });
  return { item: merged, source: source };
}

async function callGetUrl(item, option, source) {
  const params = {
    platform: source.platform,
    songid: source.songid,
    format: option.format || "mp3",
    bitrate: option.bitrate || "",
    time: item.apiTime,
    sign: item.apiSign || "",
  };
  const data = await apiPost("getUrl", params);
  if (!data || !trimText(data.url)) throw new Error("站点未返回播放地址");
  if (source.platform === "kuwo" && data.songid !== undefined && data.songid !== null) {
    if (parseSongID(data.songid) !== parseSongID(source.songid)) {
      const mismatch = new Error("站点返回的歌曲与请求不一致");
      mismatch.retryable = true;
      throw mismatch;
    }
  }
  return data;
}

async function resolveOption(item, source, option) {
  let current = item;
  let refreshed = false;
  for (let attempt = 0; attempt < 2; attempt++) {
    try {
      const data = await callGetUrl(current, option, source);
      return data;
    } catch (error) {
      const canRefresh =
        !refreshed && (error.apiCode === -2 || error.retryable === true);
      if (!canRefresh) throw error;
      refreshed = true;
      const fresh = await lookupKuwoSong(source.songid);
      if (!fresh) throw error;
      current = Object.assign({}, current, fresh);
    }
  }
  throw new Error("站点取链失败");
}

async function getMediaSource(item, quality) {
  if (!item || typeof item !== "object") throw new Error("无效的歌曲信息");
  const config = readConfig();
  const hydrated = await hydrateItem(item);
  let current = hydrated.item;
  const source = hydrated.source;
  const options = buildOptions(current.minfo, config.quality, source.platform);
  let lastError = null;
  for (let i = 0; i < options.length; i++) {
    try {
      const data = await resolveOption(current, source, options[i]);
      const format = trimText(data.format).toLowerCase() || options[i].format;
      const bitrate =
        data.bitrate !== undefined && data.bitrate !== null
          ? trimText(data.bitrate)
          : options[i].bitrate;
      return {
        url: data.url,
        quality: bitrate ? format + "-" + bitrate : format,
      };
    } catch (error) {
      lastError = error;
    }
  }
  throw lastError || new Error("站点取链失败");
}

async function getLyric(item) {
  if (!item || typeof item !== "object") throw new Error("无效的歌曲信息");
  const hydrated = await hydrateItem(item);
  let current = hydrated.item;
  const source = hydrated.source;
  let refreshed = false;
  for (let attempt = 0; attempt < 2; attempt++) {
    try {
      const data = await apiPost("getLyric", {
        platform: source.platform,
        songid: source.songid,
        time: current.apiTime,
        sign: current.apiSign || "",
      });
      const lyric = typeof data === "string" ? data : data && (data.rawLrc || data.lrc || data.lyric);
      if (!trimText(lyric)) return { rawLrc: "" };
      return { rawLrc: String(lyric) };
    } catch (error) {
      if (refreshed || error.apiCode !== -2) throw error;
      refreshed = true;
      const fresh = await lookupKuwoSong(source.songid);
      if (!fresh) throw error;
      current = Object.assign({}, current, fresh);
    }
  }
  return { rawLrc: "" };
}

async function getMusicInfo(item) {
  if (!item || typeof item !== "object") return item || {};
  try {
    const hydrated = await hydrateItem(item);
    return Object.assign({}, item, hydrated.item);
  } catch (e) {
    return item;
  }
}

module.exports = {
  platform: PLATFORM,
  version: "1.0.0",
  author: "MiniHomeMusic",
  description: "flac.music.hi.cn 无损音乐下载插件（酷我 FLAC / MP3，支持歌词）",
  supportedSearchType: ["music"],
  cacheControl: "no-cache",
  userVariables: [
    {
      key: "source",
      name: "音源",
      hint: "auto（默认，酷我无损优先，无结果时用包装源补搜并转酷我直链）/ kuwo / myhkw",
      type: "text",
    },
    {
      key: "quality",
      name: "音质偏好",
      hint: "best（默认，无损优先）/ mp3（320K 优先）/ low（128K 优先）",
      type: "text",
    },
  ],
  search: search,
  getMediaSource: getMediaSource,
  getMusicInfo: getMusicInfo,
  getLyric: getLyric,
};
