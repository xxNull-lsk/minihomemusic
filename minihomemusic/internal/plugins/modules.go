package plugins

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/hmac"
	"crypto/md5"
	"crypto/rand"
	"crypto/sha1"
	"crypto/sha256"
	"crypto/sha512"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"html"
	"strings"

	"github.com/dop251/goja"
)

func registerHexDecode(value string) ([]byte, error) {
	value = strings.TrimSpace(value)
	if value == "" {
		return nil, nil
	}
	if len(value)%2 != 0 {
		return nil, errors.New("无效的十六进制字符串")
	}
	return hex.DecodeString(value)
}

func (r *Runner) registerModuleHelpers() {
	vm := r.vm
	vm.Set("__mf_heDecode", func(call goja.FunctionCall) goja.Value {
		return vm.ToValue(html.UnescapeString(call.Argument(0).String()))
	})
	vm.Set("__mf_heEncode", func(call goja.FunctionCall) goja.Value {
		return vm.ToValue(html.EscapeString(call.Argument(0).String()))
	})
	vm.Set("__mf_utf8ToHex", func(call goja.FunctionCall) goja.Value {
		return vm.ToValue(hex.EncodeToString([]byte(call.Argument(0).String())))
	})
	vm.Set("__mf_hexToUtf8", func(call goja.FunctionCall) goja.Value {
		data, err := registerHexDecode(call.Argument(0).String())
		if err != nil {
			panic(vm.NewGoError(err))
		}
		return vm.ToValue(string(data))
	})
	vm.Set("__mf_btoa", func(call goja.FunctionCall) goja.Value {
		return vm.ToValue(base64.StdEncoding.EncodeToString([]byte(call.Argument(0).String())))
	})
	vm.Set("__mf_atob", func(call goja.FunctionCall) goja.Value {
		data, err := base64.StdEncoding.DecodeString(strings.TrimSpace(call.Argument(0).String()))
		if err != nil {
			panic(vm.NewGoError(err))
		}
		return vm.ToValue(string(data))
	})
	vm.Set("__mf_b64FromHex", func(call goja.FunctionCall) goja.Value {
		data, err := registerHexDecode(call.Argument(0).String())
		if err != nil {
			panic(vm.NewGoError(err))
		}
		return vm.ToValue(base64.StdEncoding.EncodeToString(data))
	})
	vm.Set("__mf_hexFromB64", func(call goja.FunctionCall) goja.Value {
		data, err := base64.StdEncoding.DecodeString(strings.TrimSpace(call.Argument(0).String()))
		if err != nil {
			panic(vm.NewGoError(err))
		}
		return vm.ToValue(hex.EncodeToString(data))
	})
	vm.Set("__mf_hash", func(call goja.FunctionCall) goja.Value {
		alg := strings.ToLower(strings.TrimSpace(call.Argument(0).String()))
		data, err := registerHexDecode(call.Argument(1).String())
		if err != nil {
			panic(vm.NewGoError(err))
		}
		key, err := registerHexDecode(call.Argument(2).String())
		if err != nil {
			panic(vm.NewGoError(err))
		}
		var sum []byte
		switch alg {
		case "md5":
			s := md5.Sum(data)
			sum = s[:]
		case "sha1":
			s := sha1.Sum(data)
			sum = s[:]
		case "sha256":
			s := sha256.Sum256(data)
			sum = s[:]
		case "sha512":
			s := sha512.Sum512(data)
			sum = s[:]
		case "hmac-md5":
			h := hmac.New(md5.New, key)
			_, _ = h.Write(data)
			sum = h.Sum(nil)
		case "hmac-sha1":
			h := hmac.New(sha1.New, key)
			_, _ = h.Write(data)
			sum = h.Sum(nil)
		case "hmac-sha256":
			h := hmac.New(sha256.New, key)
			_, _ = h.Write(data)
			sum = h.Sum(nil)
		case "hmac-sha512":
			h := hmac.New(sha512.New, key)
			_, _ = h.Write(data)
			sum = h.Sum(nil)
		default:
			panic(vm.NewGoError(fmt.Errorf("不支持的哈希算法: %s", alg)))
		}
		return vm.ToValue(hex.EncodeToString(sum))
	})
	vm.Set("__mf_aes", func(call goja.FunctionCall) goja.Value {
		mode := strings.ToUpper(strings.TrimSpace(call.Argument(0).String()))
		encrypt := call.Argument(1).ToBoolean()
		key, err := registerHexDecode(call.Argument(2).String())
		if err != nil {
			panic(vm.NewGoError(err))
		}
		iv, err := registerHexDecode(call.Argument(3).String())
		if err != nil {
			panic(vm.NewGoError(err))
		}
		data, err := registerHexDecode(call.Argument(4).String())
		if err != nil {
			panic(vm.NewGoError(err))
		}
		pad := call.Argument(5).ToBoolean()
		result, err := aesTransform(mode, encrypt, key, iv, data, pad)
		if err != nil {
			panic(vm.NewGoError(err))
		}
		return vm.ToValue(hex.EncodeToString(result))
	})
	vm.Set("__mf_randomHex", func(call goja.FunctionCall) goja.Value {
		n := int(numberValue(call.Argument(0).Export()))
		if n <= 0 {
			n = 16
		}
		if n > 256 {
			n = 256
		}
		buf := make([]byte, n)
		if _, err := rand.Read(buf); err != nil {
			panic(vm.NewGoError(err))
		}
		return vm.ToValue(hex.EncodeToString(buf))
	})
}

func aesTransform(mode string, encrypt bool, key, iv, data []byte, usePadding bool) ([]byte, error) {
	switch len(key) {
	case 16, 24, 32:
	default:
		return nil, fmt.Errorf("AES 密钥长度无效: %d 字节", len(key))
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	var ivBytes []byte
	if mode == "CBC" {
		ivBytes = make([]byte, aes.BlockSize)
		copy(ivBytes, iv)
	}
	padded := data
	if encrypt {
		if usePadding {
			padded = pkcs7Pad(data, aes.BlockSize)
		}
		if len(padded)%aes.BlockSize != 0 {
			return nil, errors.New("AES 明文长度不是块大小整数倍")
		}
		out := make([]byte, len(padded))
		var stream cipher.BlockMode
		if mode == "ECB" {
			for i := 0; i < len(padded); i += aes.BlockSize {
				block.Encrypt(out[i:i+aes.BlockSize], padded[i:i+aes.BlockSize])
			}
			return out, nil
		}
		stream = cipher.NewCBCEncrypter(block, ivBytes)
		stream.CryptBlocks(out, padded)
		return out, nil
	}
	if len(data) == 0 || len(data)%aes.BlockSize != 0 {
		return nil, errors.New("AES 密文长度无效")
	}
	out := make([]byte, len(data))
	if mode == "ECB" {
		for i := 0; i < len(data); i += aes.BlockSize {
			block.Decrypt(out[i:i+aes.BlockSize], data[i:i+aes.BlockSize])
		}
	} else {
		stream := cipher.NewCBCDecrypter(block, ivBytes)
		stream.CryptBlocks(out, data)
	}
	if usePadding {
		unpadded, err := pkcs7Unpad(out, aes.BlockSize)
		if err != nil {
			return nil, err
		}
		out = unpadded
	}
	return out, nil
}

func pkcs7Pad(data []byte, blockSize int) []byte {
	padding := blockSize - len(data)%blockSize
	out := make([]byte, len(data)+padding)
	copy(out, data)
	for i := len(data); i < len(out); i++ {
		out[i] = byte(padding)
	}
	return out
}

func pkcs7Unpad(data []byte, blockSize int) ([]byte, error) {
	if len(data) == 0 || len(data)%blockSize != 0 {
		return nil, errors.New("AES 填充无效")
	}
	padding := int(data[len(data)-1])
	if padding <= 0 || padding > blockSize || padding > len(data) {
		return nil, errors.New("AES 填充无效")
	}
	for i := len(data) - padding; i < len(data); i++ {
		if int(data[i]) != padding {
			return nil, errors.New("AES 填充无效")
		}
	}
	return data[:len(data)-padding], nil
}

const modulesPrelude = `
var __mf_env = {
  getUserVariables: function() {
    try { return JSON.parse(__mf_getUserVariables()); } catch (e) { return {}; }
  },
  appVersion: __mf_appVersion,
  os: "android",
  lang: "zh-CN",
  capabilities: { structuredLyric: true }
};
Object.defineProperty(__mf_env, "userVariables", {
  enumerable: true,
  get: function() { return __mf_env.getUserVariables(); }
});
var __mf_process = { platform: "linux", version: __mf_appVersion, env: __mf_env };
var __mf_console = {
  log: function() { __mf_log("debug", Array.prototype.slice.call(arguments)); },
  info: function() { __mf_log("debug", Array.prototype.slice.call(arguments)); },
  debug: function() { __mf_log("debug", Array.prototype.slice.call(arguments)); },
  warn: function() { __mf_log("warn", Array.prototype.slice.call(arguments)); },
  error: function() { __mf_log("error", Array.prototype.slice.call(arguments)); }
};

function __mf_btoa_global(s) { return __mf_btoa(String(s)); }
function __mf_atob_global(s) { return __mf_atob(String(s)); }
var btoa = __mf_btoa_global;
var atob = __mf_atob_global;

function __mf_URLSearchParams(init) {
  this._list = [];
  if (init) {
    if (typeof init === "string") {
      var s = init.charAt(0) === "?" ? init.slice(1) : init;
      if (s) s.split("&").forEach(function(part) {
        if (!part) return;
        var idx = part.indexOf("=");
        var k = idx >= 0 ? part.slice(0, idx) : part;
        var v = idx >= 0 ? part.slice(idx + 1) : "";
        this._list.push([decodeURIComponent(k.replace(/\+/g, " ")), decodeURIComponent(v.replace(/\+/g, " "))]);
      }, this);
    } else if (typeof init === "object") {
      var self = this;
      if (Array.isArray(init)) {
        init.forEach(function(pair) { if (pair && pair.length >= 2) self._list.push([String(pair[0]), String(pair[1])]); });
      } else {
        Object.keys(init).forEach(function(k) { self._list.push([String(k), String(init[k])]); });
      }
    }
  }
}
__mf_URLSearchParams.prototype.append = function(k, v) { this._list.push([String(k), String(v)]); };
__mf_URLSearchParams.prototype.set = function(k, v) {
  k = String(k); var found = false;
  this._list = this._list.filter(function(pair) { if (pair[0] === k && !found) { found = true; return true; } return pair[0] !== k; });
  if (found) this._list.forEach(function(pair) { if (pair[0] === k) pair[1] = String(v); }); else this._list.push([k, String(v)]);
};
__mf_URLSearchParams.prototype.get = function(k) {
  k = String(k); for (var i = 0; i < this._list.length; i++) if (this._list[i][0] === k) return this._list[i][1]; return null;
};
__mf_URLSearchParams.prototype.getAll = function(k) { k = String(k); return this._list.filter(function(pair) { return pair[0] === k; }).map(function(pair) { return pair[1]; }); };
__mf_URLSearchParams.prototype.has = function(k) { return this.get(String(k)) !== null; };
__mf_URLSearchParams.prototype.delete = function(k) { k = String(k); this._list = this._list.filter(function(pair) { return pair[0] !== k; }); };
__mf_URLSearchParams.prototype.toString = function() {
  return this._list.map(function(pair) { return encodeURIComponent(pair[0]).replace(/%20/g, "+") + "=" + encodeURIComponent(pair[1]).replace(/%20/g, "+"); }).join("&");
};

function __mf_URL(input, base) {
  if (!(this instanceof __mf_URL)) return new __mf_URL(input, base);
  input = String(input);
  var raw = input;
  if (base && !/^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//.test(input)) {
    try {
      var b = new __mf_URL(base);
      if (input.charAt(0) === "/") raw = b.protocol + "//" + b.host + input;
      else raw = b.protocol + "//" + b.host + b.pathname.replace(/[^\/]*$/, "") + input;
    } catch (e) {}
  }
  var m = /^([a-zA-Z][a-zA-Z0-9+.-]*:)\/\/([^\/?#]*)([^?#]*)(\?[^#]*)?(#.*)?$/.exec(raw);
  if (!m) throw new TypeError("Invalid URL: " + input);
  this.protocol = m[1].toLowerCase();
  this.host = m[2] || "";
  var at = this.host.lastIndexOf("@");
  if (at >= 0) { this.username = this.host.slice(0, at); this.host = this.host.slice(at + 1); } else { this.username = ""; }
  var hostname = this.host;
  var hp = hostname.lastIndexOf(":");
  if (hp >= 0 && hostname.charAt(0) !== "[") { this.port = hostname.slice(hp + 1); hostname = hostname.slice(0, hp); } else { this.port = ""; }
  this.hostname = hostname;
  this.pathname = m[3] || "/";
  this.hash = m[5] || "";
  this.searchParams = new __mf_URLSearchParams(m[4] || "");
}
Object.defineProperty(__mf_URL.prototype, "search", {
  enumerable: true,
  get: function() { var q = this.searchParams.toString(); return q ? "?" + q : ""; },
  set: function(v) { this.searchParams = new __mf_URLSearchParams(String(v)); }
});
Object.defineProperty(__mf_URL.prototype, "origin", {
  enumerable: true,
  get: function() { return this.protocol + "//" + this.host; }
});
Object.defineProperty(__mf_URL.prototype, "href", {
  enumerable: true,
  get: function() { return this.toString(); }
});
__mf_URL.prototype.toString = function() {
  var auth = this.username ? this.username + "@" : "";
  return this.protocol + "//" + auth + this.host + this.pathname + this.search + this.hash;
};
var URL = __mf_URL;
var URLSearchParams = __mf_URLSearchParams;

var __mf_qs = {
  stringify: function(obj) {
    var parts = [];
    function enc(v) { return encodeURIComponent(v).replace(/%20/g, "+"); }
    function add(prefix, value) {
      if (value === undefined || value === null) return;
      if (Array.isArray(value)) {
        value.forEach(function(item, i) { add(prefix + "[" + i + "]", item); });
      } else if (typeof value === "object") {
        Object.keys(value).forEach(function(k) { add(prefix ? prefix + "[" + k + "]" : k, value[k]); });
      } else {
        parts.push(enc(prefix) + "=" + enc(String(value)));
      }
    }
    if (obj && typeof obj === "object") Object.keys(obj).forEach(function(k) { add(k, obj[k]); });
    return parts.join("&");
  },
  parse: function(text) {
    var out = {};
    if (!text) return out;
    String(text).replace(/^\?/, "").split("&").forEach(function(part) {
      if (!part) return;
      var idx = part.indexOf("=");
      var k = decodeURIComponent((idx >= 0 ? part.slice(0, idx) : part).replace(/\+/g, " "));
      var v = decodeURIComponent((idx >= 0 ? part.slice(idx + 1) : "").replace(/\+/g, " "));
      if (out[k] === undefined) out[k] = v;
      else if (Array.isArray(out[k])) out[k].push(v);
      else out[k] = [out[k], v];
    });
    return out;
  }
};

var __mf_dayjs = (function() {
  function pad2(n) { n = String(n); return n.length < 2 ? "0" + n : n; }
  function pad3(n) { n = String(n); while (n.length < 3) n = "0" + n; return n; }
  function toDate(input) {
    if (input === undefined || input === null) return new Date();
    if (input instanceof Date) return new Date(input.getTime());
    if (typeof input === "number") return new Date(input);
    if (typeof input === "string") {
      var m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(input);
      if (m) return new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3]));
      return new Date(input);
    }
    return new Date(input);
  }
  function wrap(d) {
    var obj = {};
    obj._d = d;
    obj.format = function(fmt) {
      if (fmt === undefined) return obj.toISOString();
      var d = obj._d;
      var map = {
        "YYYY": d.getFullYear(), "YY": String(d.getFullYear()).slice(-2),
        "MM": pad2(d.getMonth() + 1), "M": d.getMonth() + 1,
        "DD": pad2(d.getDate()), "D": d.getDate(),
        "HH": pad2(d.getHours()), "H": d.getHours(),
        "mm": pad2(d.getMinutes()), "m": d.getMinutes(),
        "ss": pad2(d.getSeconds()), "s": d.getSeconds(),
        "SSS": pad3(d.getMilliseconds()),
        "A": d.getHours() < 12 ? "AM" : "PM"
      };
      return String(fmt).replace(/YYYY|YY|MM|M|DD|D|HH|H|mm|m|ss|s|SSS|A/g, function(tok) { return String(map[tok]); });
    };
    obj.unix = function() { return Math.floor(obj._d.getTime() / 1000); };
    obj.valueOf = function() { return obj._d.getTime(); };
    obj.toISOString = function() { return obj._d.toISOString(); };
    obj.toDate = function() { return new Date(obj._d.getTime()); };
    obj.isValid = function() { return !isNaN(obj._d.getTime()); };
    obj.clone = function() { return wrap(new Date(obj._d.getTime())); };
    obj.year = function() { return arguments.length ? wrap(setUnit(obj._d, arguments[0] - obj._d.getFullYear(), "year")) : obj._d.getFullYear(); };
    obj.month = function() { return arguments.length ? wrap(setUnit(obj._d, arguments[0] - obj._d.getMonth(), "month")) : obj._d.getMonth(); };
    obj.date = function() { return arguments.length ? wrap(setUnit(obj._d, arguments[0] - obj._d.getDate(), "day")) : obj._d.getDate(); };
    obj.hour = function() { return obj._d.getHours(); };
    obj.minute = function() { return obj._d.getMinutes(); };
    obj.second = function() { return obj._d.getSeconds(); };
    obj.add = function(n, unit) { return wrap(addUnit(obj._d, Number(n), unit || "millisecond")); };
    obj.subtract = function(n, unit) { return wrap(addUnit(obj._d, -Number(n), unit || "millisecond")); };
    obj.startOf = function(unit) { return wrap(startOf(obj._d, unit || "day")); };
    obj.endOf = function(unit) { return wrap(endOf(obj._d, unit || "day")); };
    obj.diff = function(other, unit) {
      var ms = obj._d.getTime() - toDate(other).getTime();
      var u = unit || "millisecond";
      if (u === "second" || u === "seconds") return Math.floor(ms / 1000);
      if (u === "minute" || u === "minutes") return Math.floor(ms / 60000);
      if (u === "hour" || u === "hours") return Math.floor(ms / 3600000);
      if (u === "day" || u === "days") return Math.floor(ms / 86400000);
      return ms;
    };
    obj.isBefore = function(other) { return obj._d.getTime() < toDate(other).getTime(); };
    obj.isAfter = function(other) { return obj._d.getTime() > toDate(other).getTime(); };
    return obj;
  }
  function setUnit(d, n, unit) {
    var x = new Date(d.getTime());
    if (unit === "year" || unit === "years") x.setFullYear(x.getFullYear() + n);
    else if (unit === "month" || unit === "months") x.setMonth(x.getMonth() + n);
    else if (unit === "day" || unit === "days") x.setDate(x.getDate() + n);
    return x;
  }
  function addUnit(d, n, unit) {
    var x = new Date(d.getTime());
    if (unit === "millisecond" || unit === "milliseconds" || unit === "ms") x.setTime(x.getTime() + n);
    else if (unit === "second" || unit === "seconds" || unit === "s") x.setSeconds(x.getSeconds() + n);
    else if (unit === "minute" || unit === "minutes" || unit === "m") x.setMinutes(x.getMinutes() + n);
    else if (unit === "hour" || unit === "hours" || unit === "h") x.setHours(x.getHours() + n);
    else if (unit === "day" || unit === "days" || unit === "d") x.setDate(x.getDate() + n);
    else if (unit === "week" || unit === "weeks" || unit === "w") x.setDate(x.getDate() + n * 7);
    else if (unit === "month" || unit === "months" || unit === "M") x.setMonth(x.getMonth() + n);
    else if (unit === "year" || unit === "years" || unit === "y") x.setFullYear(x.getFullYear() + n);
    return x;
  }
  function startOf(d, unit) {
    var x = new Date(d.getTime());
    if (unit === "year" || unit === "years") { x.setMonth(0, 1); x.setHours(0, 0, 0, 0); }
    else if (unit === "month" || unit === "months") { x.setDate(1); x.setHours(0, 0, 0, 0); }
    else if (unit === "week" || unit === "weeks") { x.setDate(x.getDate() - x.getDay()); x.setHours(0, 0, 0, 0); }
    else if (unit === "day" || unit === "days") { x.setHours(0, 0, 0, 0); }
    else if (unit === "hour" || unit === "hours") { x.setMinutes(0, 0, 0); }
    else if (unit === "minute" || unit === "minutes") { x.setSeconds(0, 0); }
    else if (unit === "second" || unit === "seconds") { x.setMilliseconds(0); }
    return x;
  }
  function endOf(d, unit) {
    var x = startOf(d, unit);
    if (unit === "year" || unit === "years") return new Date(x.getFullYear() + 1, 0, 1, 0, 0, 0, -1);
    if (unit === "month" || unit === "months") return new Date(x.getFullYear(), x.getMonth() + 1, 1, 0, 0, 0, -1);
    if (unit === "week" || unit === "weeks") return new Date(x.getTime() + 7 * 86400000 - 1);
    if (unit === "day" || unit === "days") return new Date(x.getTime() + 86400000 - 1);
    if (unit === "hour" || unit === "hours") return new Date(x.getTime() + 3600000 - 1);
    if (unit === "minute" || unit === "minutes") return new Date(x.getTime() + 60000 - 1);
    if (unit === "second" || unit === "seconds") return new Date(x.getTime() + 1000 - 1);
    return x;
  }
  function dayjs(input) { return wrap(toDate(input)); }
  dayjs.unix = function(sec) { return wrap(new Date(Number(sec) * 1000)); };
  dayjs.extend = function() {};
  dayjs.locale = function() {};
  dayjs.isDayjs = function(v) { return !!(v && v._d instanceof Date); };
  return dayjs;
})();

var __mf_CryptoJS = (function() {
  function WA(hex) {
    this.__hex = String(hex || "").toLowerCase();
    this.__isWA = true;
    this.sigBytes = Math.floor(this.__hex.length / 2);
  }
  WA.prototype.toString = function(encoder) {
    if (encoder === CryptoJS.enc.Utf8) return __mf_hexToUtf8(this.__hex);
    if (encoder === CryptoJS.enc.Base64) return __mf_b64FromHex(this.__hex);
    if (encoder === CryptoJS.enc.Hex || !encoder) return this.__hex;
    return this.__hex;
  };
  WA.prototype.concat = function(other) {
    var o = __mf_toWA(other);
    this.__hex += o.__hex;
    this.sigBytes = Math.floor(this.__hex.length / 2);
    return this;
  };
  WA.prototype.clone = function() { return new WA(this.__hex); };
  function __mf_toWA(v) {
    if (v && v.__isWA) return v;
    if (typeof v === "string") return new WA(__mf_utf8ToHex(v));
    if (Array.isArray(v)) {
      var h = "";
      v.forEach(function(n) { h += (Number(n) >>> 0).toString(16).padStart(8, "0"); });
      return new WA(h);
    }
    return new WA(__mf_utf8ToHex(String(v)));
  }
  var enc = {
    Hex: { stringify: function(wa) { return wa.__hex; }, parse: function(s) { return new WA(String(s)); } },
    Base64: { stringify: function(wa) { return __mf_b64FromHex(wa.__hex); }, parse: function(s) { return new WA(__mf_hexFromB64(String(s))); } },
    Utf8: { stringify: function(wa) { return __mf_hexToUtf8(wa.__hex); }, parse: function(s) { return new WA(__mf_utf8ToHex(String(s))); } }
  };
  var CryptoJS = {
    enc: enc,
    lib: {
      WordArray: {
        create: function(v) { return __mf_toWA(v); },
        random: function(n) { return new WA(__mf_randomHex(n || 16)); }
      }
    },
    pad: { Pkcs7: { __mode: "Pkcs7" }, NoPadding: { __mode: "NoPadding" } },
    mode: { CBC: { __mode: "CBC" }, ECB: { __mode: "ECB" } }
  };
  function hashFn(alg) {
    return function(msg) { return new WA(__mf_hash(alg, __mf_toWA(msg).__hex, "")); };
  }
  function hmacFn(alg) {
    return function(msg, key) { return new WA(__mf_hash(alg, __mf_toWA(msg).__hex, __mf_toWA(key).__hex)); };
  }
  CryptoJS.MD5 = hashFn("md5");
  CryptoJS.SHA1 = hashFn("sha1");
  CryptoJS.SHA256 = hashFn("sha256");
  CryptoJS.SHA512 = hashFn("sha512");
  CryptoJS.HmacMD5 = hmacFn("hmac-md5");
  CryptoJS.HmacSHA1 = hmacFn("hmac-sha1");
  CryptoJS.HmacSHA256 = hmacFn("hmac-sha256");
  CryptoJS.HmacSHA512 = hmacFn("hmac-sha512");
  function cipherParams(hex) {
    var cp = { ciphertext: new WA(hex) };
    cp.toString = function(encoder) { return cp.ciphertext.toString(encoder || CryptoJS.enc.Base64); };
    return cp;
  }
  CryptoJS.AES = {
    encrypt: function(message, key, cfg) {
      cfg = cfg || {};
      var keyWA = __mf_toWA(key);
      var msgWA = __mf_toWA(message);
      var ivHex = cfg.iv ? __mf_toWA(cfg.iv).__hex : "";
      var mode = cfg.mode === CryptoJS.mode.ECB ? "ECB" : "CBC";
      var pad = !(cfg.padding === CryptoJS.pad.NoPadding);
      var outHex = __mf_aes(mode, true, keyWA.__hex, ivHex, msgWA.__hex, pad);
      return cipherParams(outHex);
    },
    decrypt: function(cipher, key, cfg) {
      cfg = cfg || {};
      var keyWA = __mf_toWA(key);
      var ctHex;
      if (cipher && cipher.ciphertext && cipher.ciphertext.__isWA) ctHex = cipher.ciphertext.__hex;
      else if (cipher && cipher.__isWA) ctHex = cipher.__hex;
      else if (typeof cipher === "string") {
        var trimmed = cipher.trim();
        ctHex = /^[0-9a-fA-F]+$/.test(trimmed) ? trimmed.toLowerCase() : __mf_hexFromB64(trimmed);
      } else ctHex = __mf_toWA(cipher).__hex;
      var ivHex = cfg.iv ? __mf_toWA(cfg.iv).__hex : "";
      var mode = cfg.mode === CryptoJS.mode.ECB ? "ECB" : "CBC";
      var pad = !(cfg.padding === CryptoJS.pad.NoPadding);
      return new WA(__mf_aes(mode, false, keyWA.__hex, ivHex, ctHex, pad));
    }
  };
  return CryptoJS;
})();
var CryptoJS = __mf_CryptoJS;

var __mf_he = {
  decode: function(s) { return __mf_heDecode(String(s)); },
  encode: function(s) { return __mf_heEncode(String(s)); },
  escape: function(s) { return __mf_heEncode(String(s)); },
  unescape: function(s) { return __mf_heDecode(String(s)); }
};

var __mf_cheerio = (function() {
  function makeSelection(docRoot, ids) {
    var sel = {};
    sel.__isSelection = true;
    sel.__doc = docRoot;
    sel.__ids = ids.slice();
    for (var i = 0; i < ids.length; i++) sel[i] = ids[i];
    sel.length = ids.length;
    function uniq(list) { var seen = {}; var out = []; list.forEach(function(id) { if (!seen[id]) { seen[id] = true; out.push(id); } }); return out; }
    sel.toArray = function() { return ids.slice(); };
    sel.get = function(i) { if (i === undefined) return ids.slice(); i = i < 0 ? ids.length + i : i; return ids[i]; };
    sel.eq = function(i) { i = i < 0 ? ids.length + i : i; return makeSelection(docRoot, i >= 0 && i < ids.length ? [ids[i]] : []); };
    sel.first = function() { return sel.eq(0); };
    sel.last = function() { return sel.eq(ids.length - 1); };
    sel.find = function(selector) {
      var out = [];
      ids.forEach(function(id) { __mf_html_select(id, String(selector), false).forEach(function(nid) { out.push(nid); }); });
      return makeSelection(docRoot, uniq(out));
    };
    sel.filter = function(selector) {
      if (typeof selector === "function") {
        var out = [];
        for (var i = 0; i < ids.length; i++) if (selector.call(ids[i], i, ids[i])) out.push(ids[i]);
        return makeSelection(docRoot, out);
      }
      return makeSelection(docRoot, ids.filter(function(id) { return __mf_html_matches(id, String(selector)); }));
    };
    sel.not = function(selector) { return makeSelection(docRoot, ids.filter(function(id) { return !__mf_html_matches(id, String(selector)); })); };
    sel.is = function(selector) { for (var i = 0; i < ids.length; i++) if (__mf_html_matches(ids[i], String(selector))) return true; return false; };
    sel.has = function(selector) { for (var i = 0; i < ids.length; i++) if (__mf_html_select(ids[i], String(selector), false).length > 0) return true; return false; };
    sel.text = function() { var out = ""; ids.forEach(function(id) { out += __mf_html_text(id); }); return out; };
    sel.html = function() { return ids.length ? __mf_html_inner(ids[0]) : null; };
    sel.attr = function(name, value) {
      if (arguments.length > 1) { ids.forEach(function(id) { __mf_html_set_attr(id, String(name), String(value)); }); return sel; }
      if (!ids.length) return undefined;
      return __mf_html_attr(ids[0], String(name));
    };
    sel.removeAttr = function(name) { ids.forEach(function(id) { __mf_html_set_attr(id, String(name), null); }); return sel; };
    sel.prop = function(name) {
      if (!ids.length) return undefined;
      if (name === "tagName") return __mf_html_tag(ids[0]);
      if (name === "outerHTML") return __mf_html_outer(ids[0]);
      return __mf_html_attr(ids[0], String(name));
    };
    sel.val = function() { if (!ids.length) return undefined; var v = __mf_html_attr(ids[0], "value"); return v === undefined ? "" : v; };
    sel.children = function(selector) {
      var out = [];
      ids.forEach(function(id) { __mf_html_children(id).forEach(function(cid) { if (!selector || __mf_html_matches(cid, String(selector))) out.push(cid); }); });
      return makeSelection(docRoot, uniq(out));
    };
    sel.parent = function(selector) {
      var out = [];
      ids.forEach(function(id) { var p = __mf_html_parent(id); if (p > 0 && (!selector || __mf_html_matches(p, String(selector)))) out.push(p); });
      return makeSelection(docRoot, uniq(out));
    };
    sel.parents = function(selector) {
      var out = [];
      ids.forEach(function(id) { var p = __mf_html_parent(id); while (p > 0) { if (!selector || __mf_html_matches(p, String(selector))) out.push(p); p = __mf_html_parent(p); } });
      return makeSelection(docRoot, uniq(out));
    };
    sel.closest = function(selector) {
      var out = [];
      ids.forEach(function(id) { var c = __mf_html_closest(id, String(selector)); if (c > 0) out.push(c); });
      return makeSelection(docRoot, uniq(out));
    };
    sel.next = function(selector) {
      var out = [];
      ids.forEach(function(id) { var n = __mf_html_next(id); if (n > 0 && (!selector || __mf_html_matches(n, String(selector)))) out.push(n); });
      return makeSelection(docRoot, uniq(out));
    };
    sel.prev = function(selector) {
      var out = [];
      ids.forEach(function(id) { var p = __mf_html_prev(id); if (p > 0 && (!selector || __mf_html_matches(p, String(selector)))) out.push(p); });
      return makeSelection(docRoot, uniq(out));
    };
    sel.siblings = function(selector) {
      var out = [];
      ids.forEach(function(id) {
        var parent = __mf_html_parent(id);
        if (parent <= 0) return;
        __mf_html_children(parent).forEach(function(cid) { if (cid !== id && (!selector || __mf_html_matches(cid, String(selector)))) out.push(cid); });
      });
      return makeSelection(docRoot, uniq(out));
    };
    sel.hasClass = function(cls) { if (!ids.length) return false; var c = __mf_html_attr(ids[0], "class") || ""; return (" " + c + " ").indexOf(" " + cls + " ") >= 0; };
    sel.each = function(fn) { for (var i = 0; i < ids.length; i++) { if (fn.call(ids[i], i, ids[i]) === false) break; } return sel; };
    sel.map = function(fn) {
      var arr = [];
      for (var i = 0; i < ids.length; i++) { var v = fn.call(ids[i], i, ids[i]); if (v !== null && v !== undefined) arr.push(v); }
      arr.get = function() { return arr.slice(); };
      return arr;
    };
    sel.slice = function(start, end) { return makeSelection(docRoot, ids.slice(start, end)); };
    sel.clone = function() { return makeSelection(docRoot, ids); };
    return sel;
  }
  var cheerio = {};
  cheerio.load = function(input) {
    var docRoot = __mf_html_parse(input === undefined || input === null ? "" : String(input));
    function $(arg, context) {
      if (arg === undefined || arg === null || arg === "") return makeSelection(docRoot, []);
      if (typeof arg === "number") return makeSelection(docRoot, arg > 0 ? [arg] : []);
      if (typeof arg === "string") {
        var text = arg.trim();
        if (text.charAt(0) === "<") {
          var tmpRoot = __mf_html_parse(text);
          return makeSelection(tmpRoot, __mf_html_children(tmpRoot));
        }
        return makeSelection(docRoot, __mf_html_select(docRoot, text, true));
      }
      if (arg && arg.__isSelection) return makeSelection(docRoot, arg.__ids);
      if (Array.isArray(arg)) {
        var ids = [];
        arg.forEach(function(item) { if (typeof item === "number") ids.push(item); else if (item && item.__isSelection) ids = ids.concat(item.__ids); });
        return makeSelection(docRoot, ids);
      }
      return makeSelection(docRoot, []);
    }
    $.root = function() { return makeSelection(docRoot, [docRoot]); };
    $.html = function(selector) { return (selector ? $(selector) : makeSelection(docRoot, [docRoot])).html(); };
    $.text = function(selector) { return (selector ? $(selector) : makeSelection(docRoot, [docRoot])).text(); };
    $.load = cheerio.load;
    return $;
  };
  return cheerio;
})();
var cheerio = __mf_cheerio;

var __mf_webdav = (function() {
  function joinURL(base, path) {
    if (/^https?:\/\//i.test(path)) return path;
    return String(base || "").replace(/\/+$/, "") + "/" + String(path || "").replace(/^\/+/, "");
  }
  function parseEntries(xml, basePath) {
    var items = [];
    var responses = String(xml || "").match(/<(?:[a-zA-Z0-9_-]+:)?response\b[\s\S]*?<\/(?:[a-zA-Z0-9_-]+:)?response>/gi) || [];
    responses.forEach(function(block) {
      var hrefMatch = /<(?:[a-zA-Z0-9_-]+:)?href\b[^>]*>([\s\S]*?)<\/(?:[a-zA-Z0-9_-]+:)?href>/i.exec(block);
      if (!hrefMatch) return;
      var href = hrefMatch[1].trim();
      try { href = decodeURIComponent(href); } catch (e) {}
      var base = String(basePath || "/").replace(/\/+$/, "");
      if (base && href.replace(/\/+$/, "") === base) return;
      var isDir = /<(?:[a-zA-Z0-9_-]+:)?collection\b/i.test(block);
      var type = isDir ? "directory" : "file";
      var clean = href.replace(/\/+$/, "");
      var parts = clean.split("/");
      var basename = parts[parts.length - 1] || "";
      var lenMatch = /<(?:[a-zA-Z0-9_-]+:)?getcontentlength\b[^>]*>([^<]*)</i.exec(block);
      var typeMatch = /<(?:[a-zA-Z0-9_-]+:)?getcontenttype\b[^>]*>([^<]*)</i.exec(block);
      var mime = typeMatch ? typeMatch[1].trim() : (isDir ? "directory" : "");
      items.push({
        filename: href,
        basename: basename,
        lastmod: "",
        size: lenMatch ? Number(lenMatch[1]) : 0,
        type: type,
        etag: null,
        mime: mime
      });
    });
    return items;
  }
  function createClient(url, opts) {
    opts = opts || {};
    var authHeader = "";
    if (opts.username !== undefined || opts.password !== undefined) {
      authHeader = "Basic " + __mf_btoa(String(opts.username || "") + ":" + String(opts.password || ""));
    }
    var client = {
      getDirectoryContents: function(path) {
        var headers = { Depth: "1", "Content-Type": "application/xml; charset=utf-8", Accept: "application/xml, text/xml, */*" };
        if (authHeader) headers.Authorization = authHeader;
        var body = "<?xml version=\"1.0\" encoding=\"utf-8\"?><d:propfind xmlns:d=\"DAV:\"><d:prop><d:resourcetype/><d:getcontentlength/><d:getcontenttype/></d:prop></d:propfind>";
        return __mf_axios.request({ method: "PROPFIND", url: joinURL(url, path), headers: headers, data: body, timeout: 20000 }).then(function(res) {
          return parseEntries(res.data, path);
        });
      },
      getFileDownloadLink: function(path) { return joinURL(url, path); },
      getFileContents: function(path, options) {
        var headers = {};
        if (authHeader) headers.Authorization = authHeader;
        return __mf_axios.request({ method: "GET", url: joinURL(url, path), headers: headers, responseType: "text", timeout: 30000 }).then(function(res) { return res.data; });
      },
      stat: function(path) {
        return client.getDirectoryContents(String(path).replace(/\/[^\/]*$/, "") || "/");
      }
    };
    return client;
  }
  return { createClient: createClient, AuthType: { Password: "password", Token: "token" } };
})();
var webdav = __mf_webdav;

function __mf_bigInteger(value) {
  var n = Number(value || 0);
  var obj = {
    value: n,
    add: function(x) { return __mf_bigInteger(n + Number(x && x.value !== undefined ? x.value : x)); },
    subtract: function(x) { return __mf_bigInteger(n - Number(x && x.value !== undefined ? x.value : x)); },
    multiply: function(x) { return __mf_bigInteger(n * Number(x && x.value !== undefined ? x.value : x)); },
    divide: function(x) { return __mf_bigInteger(Math.trunc(n / Number(x && x.value !== undefined ? x.value : x))); },
    mod: function(x) { return __mf_bigInteger(n % Number(x && x.value !== undefined ? x.value : x)); },
    pow: function(x) { return __mf_bigInteger(Math.pow(n, Number(x && x.value !== undefined ? x.value : x))); },
    compare: function(x) { var m = Number(x && x.value !== undefined ? x.value : x); return n > m ? 1 : n < m ? -1 : 0; },
    equals: function(x) { return obj.compare(x) === 0; },
    toJSNumber: function() { return n; },
    toString: function(radix) { return n.toString(radix || 10); },
    valueOf: function() { return n; }
  };
  return obj;
}
var bigInt = __mf_bigInteger;

function __mf_merge(base, extra) {
  var out = {};
  function copy(dst, src) {
    if (!src) return;
    Object.keys(src).forEach(function(k) {
      var v = src[k];
      if (v && typeof v === "object" && !Array.isArray(v) && !(v instanceof Date)) {
        if (!dst[k] || typeof dst[k] !== "object" || Array.isArray(dst[k])) dst[k] = {};
        copy(dst[k], v);
      } else if (v !== undefined) {
        dst[k] = v;
      }
    });
  }
  copy(out, base);
  copy(out, extra);
  return out;
}
function __mf_extractHeaders(h) {
  var out = {};
  if (!h || typeof h !== "object") return out;
  ["common", "get", "post", "put", "delete", "patch", "head"].forEach(function(k) {
    if (h[k] && typeof h[k] === "object") Object.keys(h[k]).forEach(function(name) { out[name] = h[k][name]; });
  });
  Object.keys(h).forEach(function(k) {
    if (["common", "get", "post", "put", "delete", "patch", "head"].indexOf(k) >= 0) return;
    out[k] = h[k];
  });
  return out;
}
function __mf_createAxios(defaults) {
  var baseDefaults = { headers: { common: {}, get: {}, post: {}, put: {}, delete: {}, patch: {}, head: {} }, timeout: 15000 };
  __mf_merge(baseDefaults, defaults || {});
  var requestInterceptors = [];
  var responseInterceptors = [];
  var instance;
  function request(config) {
    if (typeof config === "string") config = { url: config };
    config = config || {};
    var merged = __mf_merge(baseDefaults, config);
    merged.headers = __mf_merge(__mf_extractHeaders(baseDefaults.headers), __mf_extractHeaders(config.headers));
    var p = Promise.resolve(merged);
    requestInterceptors.forEach(function(fn) {
      p = p.then(function(c) { return Promise.resolve(fn(c)).then(function(r) { return r || c; }); });
    });
    p = p.then(function(c) {
      var url = String(c.url || "");
      if (!url) throw new Error("axios: missing url");
      if (c.baseURL && !/^https?:\/\//i.test(url)) url = String(c.baseURL).replace(/\/+$/, "") + "/" + url.replace(/^\/+/, "");
      if (c.params !== undefined && c.params !== null) {
        var query = typeof c.params === "string" ? c.params : __mf_qs.stringify(c.params);
        if (query) url += (url.indexOf("?") >= 0 ? "&" : "?") + query;
      }
      var headers = {};
      Object.keys(c.headers || {}).forEach(function(k) {
        var v = c.headers[k];
        if (v !== undefined && v !== null) headers[k] = String(v);
      });
      var contentType = "";
      Object.keys(headers).forEach(function(k) { if (k.toLowerCase() === "content-type") contentType = headers[k].toLowerCase(); });
      var data = c.data;
      if (data !== undefined && data !== null && typeof data !== "string") {
        if (contentType.indexOf("application/x-www-form-urlencoded") >= 0) {
          data = __mf_qs.stringify(data);
        } else if (typeof URLSearchParams !== "undefined" && data instanceof URLSearchParams) {
          data = data.toString();
          if (!contentType) headers["Content-Type"] = "application/x-www-form-urlencoded;charset=utf-8";
        } else if (typeof data === "object") {
          data = JSON.stringify(data);
          if (!contentType) headers["Content-Type"] = "application/json;charset=utf-8";
        }
      }
      var payload = {
        url: url,
        method: String(c.method || "GET").toUpperCase(),
        headers: headers,
        data: data === undefined || data === null ? "" : String(data),
        timeoutMs: Number(c.timeout || 15000)
      };
      return new Promise(function(resolve, reject) {
        try {
          var raw = JSON.parse(__mf_http(JSON.stringify(payload)));
          resolve({ raw: raw, cfg: c });
        } catch (e) {
          reject(e);
        }
      });
    });
    p = p.then(function(result) {
      var raw = result.raw;
      var cfg = result.cfg;
      var data = raw.data;
      var ct = "";
      Object.keys(raw.headers || {}).forEach(function(k) { if (k.toLowerCase() === "content-type") ct = String(raw.headers[k]).toLowerCase(); });
      var rt = String(cfg.responseType || "").toLowerCase();
      if (rt !== "text" && rt !== "arraybuffer" && typeof data === "string") {
        if (ct.indexOf("json") >= 0 || (data && (data.charAt(0) === "{" || data.charAt(0) === "["))) {
          try { data = JSON.parse(data); } catch (e) {}
        }
      }
      var response = { data: data, status: raw.status, statusText: raw.statusText || "", headers: raw.headers || {}, config: cfg, request: {} };
      var ok = typeof cfg.validateStatus === "function" ? cfg.validateStatus(raw.status) : (raw.status >= 200 && raw.status < 300);
      if (!ok) {
        var err = new Error("Request failed with status code " + raw.status);
        err.isAxiosError = true;
        err.config = cfg;
        err.response = response;
        err.status = raw.status;
        throw err;
      }
      return response;
    });
    responseInterceptors.forEach(function(entry) {
      p = p.then(
        function(response) { return entry.onFulfilled ? entry.onFulfilled(response) : response; },
        function(error) { return entry.onRejected ? entry.onRejected(error) : Promise.reject(error); }
      );
    });
    return p;
  }
  instance = function(config) { return request(config); };
  instance.request = request;
  instance.get = function(url, config) { config = config || {}; config.url = url; config.method = "GET"; return request(config); };
  instance.delete = function(url, config) { config = config || {}; config.url = url; config.method = "DELETE"; return request(config); };
  instance.head = function(url, config) { config = config || {}; config.url = url; config.method = "HEAD"; return request(config); };
  instance.post = function(url, data, config) { config = config || {}; config.url = url; config.method = "POST"; config.data = data; return request(config); };
  instance.put = function(url, data, config) { config = config || {}; config.url = url; config.method = "PUT"; config.data = data; return request(config); };
  instance.patch = function(url, data, config) { config = config || {}; config.url = url; config.method = "PATCH"; config.data = data; return request(config); };
  instance.defaults = baseDefaults;
  instance.interceptors = {
    request: { use: function(fn) { if (typeof fn === "function") requestInterceptors.push(fn); return 0; } },
    response: { use: function(ok, fail) { responseInterceptors.push({ onFulfilled: ok, onRejected: fail }); return 0; } }
  };
  instance.create = function(config) { return __mf_createAxios(__mf_merge(instance.defaults, config || {})); };
  instance.default = instance;
  instance.isAxiosError = function(v) { return !!(v && v.isAxiosError); };
  instance.AxiosError = Error;
  return instance;
}
var __mf_axios = __mf_createAxios({});

function __mf_fetch(url, options) {
  options = options || {};
  var headers = options.headers || {};
  var data = options.body;
  if (data && typeof data !== "string") {
    try { data = JSON.stringify(data); if (!headers["Content-Type"] && !headers["content-type"]) headers["Content-Type"] = "application/json"; } catch (e) { data = String(data); }
  }
  return __mf_axios.request({ url: url, method: options.method || "GET", headers: headers, data: data, timeout: 20000 }).then(function(res) {
    return {
      ok: res.status >= 200 && res.status < 300,
      status: res.status,
      headers: res.headers,
      text: function() { return Promise.resolve(typeof res.data === "string" ? res.data : JSON.stringify(res.data)); },
      json: function() { return Promise.resolve(typeof res.data === "string" ? JSON.parse(res.data) : res.data); }
    };
  });
}
var fetch = __mf_fetch;

function __mf_Buffer_from(data, enc) {
  var hex;
  if (data && data.__isBuffer) hex = data.__hex;
  else if (typeof data === "string") {
    enc = (enc || "utf8").toLowerCase();
    if (enc === "base64") hex = __mf_hexFromB64(data);
    else if (enc === "hex") hex = data.toLowerCase();
    else hex = __mf_utf8ToHex(data);
  } else hex = "";
  return {
    __isBuffer: true, __hex: hex, length: Math.floor(hex.length / 2),
    toString: function(outEnc) {
      outEnc = (outEnc || "utf8").toLowerCase();
      if (outEnc === "base64") return __mf_b64FromHex(hex);
      if (outEnc === "hex") return hex;
      return __mf_hexToUtf8(hex);
    }
  };
}
var Buffer = {
  from: function(data, enc) { return __mf_Buffer_from(data, enc); },
  isBuffer: function(v) { return !!(v && v.__isBuffer); },
  alloc: function(n) { var h = ""; for (var i = 0; i < n; i++) h += "00"; return { __isBuffer: true, __hex: h, length: n, toString: function() { return __mf_hexToUtf8(h); } }; },
  concat: function(list) {
    var h = ""; list.forEach(function(item) { h += item.__hex || ""; });
    return { __isBuffer: true, __hex: h, length: Math.floor(h.length / 2), toString: function(enc) { return __mf_Buffer_from({ __isBuffer: true, __hex: h }, "hex").toString(enc); } };
  }
};

var __mf_cookieShim = { get: function() { return Promise.resolve({}); }, set: function() { return Promise.resolve(); }, flush: function() { return Promise.resolve(); } };
function __mf_setTimeout(fn, ms) {
  if (typeof fn === "function") {
    try { __mf_sleepMs(ms || 0); } catch (e) {}
    fn();
  }
  return 0;
}
function __mf_setInterval() { return 0; }
function __mf_clearTimer() {}
var setTimeout = __mf_setTimeout;
var clearTimeout = __mf_clearTimer;
var setInterval = __mf_setInterval;
var clearInterval = __mf_clearTimer;

var __mf_require = function(name) {
  var mod;
  switch (name) {
    case "axios": mod = __mf_axios; break;
    case "cheerio": mod = __mf_cheerio; break;
    case "crypto-js": mod = __mf_CryptoJS; break;
    case "dayjs": mod = __mf_dayjs; break;
    case "he": mod = __mf_he; break;
    case "qs": mod = __mf_qs; break;
    case "big-integer": mod = __mf_bigInteger; break;
    case "webdav": mod = __mf_webdav; break;
    case "@react-native-cookies/cookies": mod = __mf_cookieShim; break;
    default: throw new Error("不支持的模块: " + name);
  }
  if (mod && (typeof mod === "object" || typeof mod === "function") && mod.default === undefined) {
    try { mod.default = mod; } catch (e) {}
  }
  return mod;
};
`
