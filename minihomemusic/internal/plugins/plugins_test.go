package plugins

import (
	"context"
	"crypto/hmac"
	"crypto/md5"
	"crypto/sha1"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

func TestManagerLifecycleSearchResolveDownloadAndStream(t *testing.T) {
	var mu sync.Mutex
	audioRequests := 0
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.URL.Path == "/plugins/demo.js":
			w.Header().Set("Content-Type", "application/javascript")
			_, _ = io.WriteString(w, demoPluginSource)
		case r.URL.Path == "/plugins.json":
			w.Header().Set("Content-Type", "application/json")
			_, _ = fmt.Fprintf(w, `{"plugins":[{"name":"测试插件","url":"%s/plugins/demo.js","version":"1.2.3"}]}`, "http://"+r.Host)
		case r.URL.Path == "/search":
			if r.URL.Query().Get("q") != "卡农" {
				t.Errorf("unexpected search query %q", r.URL.RawQuery)
			}
			w.Header().Set("Content-Type", "text/html")
			_, _ = io.WriteString(w, `<ul><li class="song" data-id="1"><a class="title">A &amp;amp; B</a><span class="artist">Singer One</span></li><li class="song" data-id="2"><a class="title">Second</a><span class="artist">Singer Two</span></li></ul>`)
		case r.URL.Path == "/resolve":
			body, _ := io.ReadAll(r.Body)
			var payload map[string]any
			_ = json.Unmarshal(body, &payload)
			if payload["quality"] != "high" && payload["quality"] != "standard" {
				t.Errorf("resolve quality = %+v", payload)
			}
			if payload["extra"] != "x1" {
				t.Errorf("resolve payload = %+v", payload)
			}
			w.Header().Set("Content-Type", "application/json")
			_, _ = fmt.Fprintf(w, `{"url":"http://%s/audio/1?quality=%s"}`, r.Host, payload["quality"])
		case r.URL.Path == "/audio/1":
			mu.Lock()
			audioRequests++
			mu.Unlock()
			if r.Header.Get("Referer") != "https://ref.example/" || r.Header.Get("User-Agent") != "TestUA/1.0" {
				t.Errorf("audio headers = %v", r.Header)
			}
			payload := []byte("AUDIO-PAYLOAD-ONE")
			rangeHeader := r.Header.Get("Range")
			start, end, ok := parseTestRange(rangeHeader, len(payload))
			if ok {
				w.Header().Set("Content-Range", fmt.Sprintf("bytes %d-%d/%d", start, end, len(payload)))
				w.Header().Set("Content-Type", "audio/mpeg")
				w.WriteHeader(http.StatusPartialContent)
				_, _ = w.Write(payload[start : end+1])
				return
			}
			w.Header().Set("Content-Type", "audio/mpeg")
			_, _ = w.Write(payload)
		default:
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	mgr, err := New(t.TempDir(), "", slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	ctx := context.Background()
	pluginURL := server.URL + "/plugins/demo.js"
	info, err := mgr.Install(ctx, pluginURL)
	if err != nil {
		t.Fatalf("Install: %v", err)
	}
	if info.ID == "" || info.Name != "测试插件" || info.Platform != "测试插件" || info.Version != "1.2.3" ||
		info.Author != "Tester" || info.Description != "fixture plugin" || !info.Enabled {
		t.Fatalf("installed info = %+v", info)
	}
	if !containsString(info.Methods, "search") || !containsString(info.Methods, "getMediaSource") {
		t.Fatalf("methods = %v", info.Methods)
	}
	if len(info.Variables) != 1 || info.Variables[0].Key != "token" {
		t.Fatalf("variables = %+v", info.Variables)
	}
	// The script file is stored in the plugin directory and metadata persisted.
	if _, err := os.Stat(filepath.Join(mgr.Dir(), info.ID+".js")); err != nil {
		t.Fatalf("plugin file missing: %v", err)
	}
	if _, err := os.Stat(filepath.Join(mgr.Dir(), "plugins.json")); err != nil {
		t.Fatalf("plugins.json missing: %v", err)
	}

	// Set user variables used by env.getUserVariables().
	info, err = mgr.SetVariables(info.ID, map[string]string{"base": server.URL, "token": "abc"})
	if err != nil || info.VariableValues["base"] != server.URL {
		t.Fatalf("SetVariables = %+v, %v", info, err)
	}

	// Subscription list marks this plugin installed.
	store, err := mgr.FetchStore(ctx, server.URL+"/plugins.json")
	if err != nil || len(store) != 1 || !store[0].Installed || store[0].PluginID != info.ID {
		t.Fatalf("FetchStore = %+v, %v", store, err)
	}

	tracks, err := mgr.Search(ctx, info.ID, "卡农", 10)
	if err != nil {
		t.Fatalf("Search: %v", err)
	}
	if len(tracks) != 2 {
		t.Fatalf("tracks = %+v", tracks)
	}
	track := tracks[0]
	if track.ID != "plugin:"+info.ID+":1" || track.Type != "online" || track.Source != "plugin:"+info.ID ||
		track.PluginID != info.ID || track.RemoteID != "1" || track.Title != "A & B" || track.Artist != "Singer One" ||
		track.Album != "Album" || track.Duration != 12.5 || track.Cover != "https://img.example/1.jpg" ||
		track.Provider != "测试插件" || !strings.Contains(track.StreamURL, "/api/stream/plugin?plugin=") {
		t.Fatalf("track = %+v", track)
	}
	if track.PluginItem["extra"] != "x1" || track.PluginItem["id"] != "1" {
		t.Fatalf("plugin item = %+v", track.PluginItem)
	}

	source, err := mgr.Resolve(ctx, track, "high")
	if err != nil {
		t.Fatalf("Resolve: %v", err)
	}
	if source.URL != server.URL+"/audio/1?quality=high" || source.UserAgent != "TestUA/1.0" || source.Headers["Referer"] != "https://ref.example/" {
		t.Fatalf("media source = %+v", source)
	}

	// Download saves the complete audio even though the plugin also returned a Range header.
	downloadDir := t.TempDir()
	path, err := mgr.DownloadTrack(ctx, track, downloadDir, "A & B-Singer One")
	if err != nil {
		t.Fatalf("DownloadTrack: %v", err)
	}
	if filepath.Base(path) != "A & B-Singer One.mp3" {
		t.Fatalf("download path = %q", path)
	}
	data, err := os.ReadFile(path)
	if err != nil || string(data) != "AUDIO-PAYLOAD-ONE" {
		t.Fatalf("downloaded data = %q, %v", data, err)
	}

	// Stream forwards Range and returns partial content.
	req := httptest.NewRequest(http.MethodGet, "/api/stream/plugin", nil)
	req.Header.Set("Range", "bytes=0-4")
	rec := httptest.NewRecorder()
	mgr.Stream(rec, req, info.ID, "1")
	if rec.Code != http.StatusPartialContent || rec.Body.String() != "AUDIO" || rec.Header().Get("Content-Range") == "" {
		t.Fatalf("stream response = %d %q %v", rec.Code, rec.Body.String(), rec.Header())
	}

	// Disabled plugins cannot be searched or resolved.
	if _, err := mgr.SetEnabled(info.ID, false); err != nil {
		t.Fatalf("SetEnabled false: %v", err)
	}
	if _, err := mgr.Search(ctx, info.ID, "卡农", 5); err == nil || !strings.Contains(err.Error(), "已停用") {
		t.Fatalf("disabled Search error = %v", err)
	}
	if _, err := mgr.Resolve(ctx, track, "standard"); err == nil || !strings.Contains(err.Error(), "已停用") {
		t.Fatalf("disabled Resolve error = %v", err)
	}
	if _, err := mgr.SetEnabled(info.ID, true); err != nil {
		t.Fatalf("SetEnabled true: %v", err)
	}

	// Update re-downloads the same URL and preserves settings.
	updated, err := mgr.Update(ctx, info.ID)
	if err != nil || updated.ID != info.ID || !updated.Enabled || updated.VariableValues["base"] != server.URL {
		t.Fatalf("Update = %+v, %v", updated, err)
	}
	if err := mgr.Remove(info.ID); err != nil {
		t.Fatalf("Remove: %v", err)
	}
	if len(mgr.List()) != 0 {
		t.Fatalf("plugins after remove = %+v", mgr.List())
	}
	if _, err := os.Stat(filepath.Join(mgr.Dir(), info.ID+".js")); !os.IsNotExist(err) {
		t.Fatalf("plugin file still exists: %v", err)
	}
}

func parseTestRange(header string, size int) (int, int, bool) {
	if !strings.HasPrefix(header, "bytes=") {
		return 0, 0, false
	}
	parts := strings.SplitN(strings.TrimPrefix(header, "bytes="), "-", 2)
	if len(parts) != 2 {
		return 0, 0, false
	}
	start := 0
	if parts[0] != "" {
		_, _ = fmt.Sscanf(parts[0], "%d", &start)
	}
	end := size - 1
	if parts[1] != "" {
		_, _ = fmt.Sscanf(parts[1], "%d", &end)
	}
	if start < 0 || end >= size || start > end {
		return 0, 0, false
	}
	return start, end, true
}

func containsString(values []string, want string) bool {
	for _, value := range values {
		if value == want {
			return true
		}
	}
	return false
}

const demoPluginSource = `
const axios = require("axios");
const cheerio = require("cheerio");
const he = require("he");

module.exports = {
  platform: "测试插件",
  version: "1.2.3",
  author: "Tester",
  description: "fixture plugin",
  supportedSearchType: ["music"],
  userVariables: [{ key: "token", name: "Token" }],
  async search(query, page, type) {
    const base = env.getUserVariables().base || "";
    const res = await axios.get(base + "/search", { params: { q: query } });
    const $ = cheerio.load(res.data);
    const items = [];
    $("li.song").each(function(i, el) {
      items.push({
        id: $(el).attr("data-id"),
        title: he.decode($(el).find("a.title").text()),
        artist: $(el).find("span.artist").text(),
        album: "Album",
        artwork: "https://img.example/" + $(el).attr("data-id") + ".jpg",
        duration: 12.5,
        extra: "x" + $(el).attr("data-id")
      });
    });
    return { isEnd: false, data: items };
  },
  async getMediaSource(item, quality) {
    const base = env.getUserVariables().base || "";
    const res = await axios.post(base + "/resolve", { id: item.id, extra: item.extra, quality: quality });
    return {
      url: res.data.url,
      headers: { Referer: "https://ref.example/", Range: "bytes=0-", Host: "ignored.invalid" },
      userAgent: "TestUA/1.0"
    };
  }
};
`

func TestModuleShims(t *testing.T) {
	mgr, err := New(t.TempDir(), "", slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatal(err)
	}
	source := `
const CryptoJS = require("crypto-js");
const dayjs = require("dayjs");
const he = require("he");
const qs = require("qs");
const bigInt = require("big-integer");
module.exports = {
  platform: "shim-test",
  async search() {
    const key = CryptoJS.enc.Utf8.parse("1234567890123456");
    const iv = CryptoJS.enc.Utf8.parse("abcdefghijklmnop");
    const encrypted = CryptoJS.AES.encrypt("secret message", key, { iv: iv, mode: CryptoJS.mode.CBC, padding: CryptoJS.pad.Pkcs7 });
    const decrypted = CryptoJS.AES.decrypt(encrypted, key, { iv: iv, mode: CryptoJS.mode.CBC, padding: CryptoJS.pad.Pkcs7 }).toString(CryptoJS.enc.Utf8);
    const url = new URL("https://example.com/path?a=1");
    url.searchParams.append("b", "two words");
    return {
      data: [{
        id: "1",
        title: "ok",
        md5: CryptoJS.MD5("hello").toString(),
        hmacSha1: CryptoJS.HmacSHA1("msg", "secret").toString(CryptoJS.enc.Base64),
        hmacSha256: CryptoJS.HmacSHA256("msg", "secret").toString(),
        sha256: CryptoJS.SHA256("hello").toString(CryptoJS.enc.Hex),
        date: dayjs.unix(0).format("YYYY-MM-DD"),
        he: he.decode("&lt;b&gt;x&lt;/b&gt;"),
        qs: qs.stringify({ a: 1, b: [1, 2] }),
        parsed: qs.parse("a=1&b=2").b,
        url: url.toString(),
        big: bigInt("1000").add(234).multiply(2).toString(),
        buf: Buffer.from("abc").toString("base64"),
        btoa: btoa("xyz"),
        atob: atob("eHl6"),
        enc: encrypted.toString(),
        decrypted: decrypted
      }]
    };
  }
};
`
	runner, err := newRunner(mgr, "shim", source)
	if err != nil {
		t.Fatalf("newRunner: %v", err)
	}
	raw, err := runner.Call(context.Background(), "search")
	if err != nil {
		t.Fatalf("Call: %v", err)
	}
	result := raw.(map[string]any)
	data := result["data"].([]any)
	item := data[0].(map[string]any)

	md5Sum := md5.Sum([]byte("hello"))
	if item["md5"] != hex.EncodeToString(md5Sum[:]) {
		t.Fatalf("md5 = %v", item["md5"])
	}
	hmacSHA1 := hmac.New(sha1.New, []byte("secret"))
	_, _ = hmacSHA1.Write([]byte("msg"))
	if item["hmacSha1"] != base64.StdEncoding.EncodeToString(hmacSHA1.Sum(nil)) {
		t.Fatalf("hmacSha1 = %v", item["hmacSha1"])
	}
	hmacSHA256 := hmac.New(sha256.New, []byte("secret"))
	_, _ = hmacSHA256.Write([]byte("msg"))
	if item["hmacSha256"] != hex.EncodeToString(hmacSHA256.Sum(nil)) {
		t.Fatalf("hmacSha256 = %v", item["hmacSha256"])
	}
	sha256Sum := sha256.Sum256([]byte("hello"))
	if item["sha256"] != hex.EncodeToString(sha256Sum[:]) {
		t.Fatalf("sha256 = %v", item["sha256"])
	}
	if !strings.Contains(fmt.Sprint(item["date"]), "-") || len(fmt.Sprint(item["date"])) != 10 {
		t.Fatalf("dayjs date = %v", item["date"])
	}
	if item["he"] != "<b>x</b>" {
		t.Fatalf("he = %v", item["he"])
	}
	if item["parsed"] != "2" {
		t.Fatalf("qs parsed = %v", item["parsed"])
	}
	if item["qs"] != "a=1&b%5B0%5D=1&b%5B1%5D=2" {
		t.Fatalf("qs stringify = %v", item["qs"])
	}
	if item["url"] != "https://example.com/path?a=1&b=two+words" {
		t.Fatalf("URL = %v", item["url"])
	}
	if item["big"] != "2468" || item["buf"] != "YWJj" || item["btoa"] != "eHl6" || item["atob"] != "xyz" {
		t.Fatalf("misc shims = %+v", item)
	}
	if item["decrypted"] != "secret message" || item["enc"] == "" {
		t.Fatalf("AES = %v / %v", item["enc"], item["decrypted"])
	}
}

func TestInstallRejectsInvalidPlugins(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/html.js":
			w.Header().Set("Content-Type", "text/html")
			_, _ = io.WriteString(w, "<!doctype html><html></html>")
		case "/syntax.js":
			_, _ = io.WriteString(w, "function (")
		case "/noplatform.js":
			_, _ = io.WriteString(w, "module.exports = { search() { return {data: []}; } };")
		case "/badmodule.js":
			_, _ = io.WriteString(w, `require("not-a-module"); module.exports = { platform: "x" };`)
		default:
			http.NotFound(w, r)
		}
	}))
	defer server.Close()
	mgr, err := New(t.TempDir(), "", slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"html.js", "syntax.js", "noplatform.js", "badmodule.js"} {
		if _, err := mgr.Install(context.Background(), server.URL+"/"+name); err == nil {
			t.Errorf("Install(%s) expected error", name)
		}
	}
	if len(mgr.List()) != 0 {
		t.Fatalf("invalid plugins were saved: %+v", mgr.List())
	}
	if _, err := mgr.Install(context.Background(), "not-a-url"); err == nil {
		t.Fatal("expected URL validation error")
	}
	_ = time.Second
}

func TestManagerSetOrderControlsPluginPriority(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var name string
		switch r.URL.Path {
		case "/a.js":
			name = "A"
		case "/b.js":
			name = "B"
		default:
			http.NotFound(w, r)
			return
		}
		_, _ = io.WriteString(w, fmt.Sprintf(`module.exports = {
  platform: %q,
  version: "1.0.0",
  async search(query, page, type) {
    return { isEnd: true, data: [{ id: %q, title: %q + " " + query, artist: "p" }] };
  },
  async getMediaSource(item) { return { url: "http://example.invalid/" + item.id }; }
};`, name, "id-"+name, name))
	}))
	defer server.Close()
	dir := t.TempDir()
	mgr, err := New(dir, "", slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatal(err)
	}
	ctx := context.Background()
	a, err := mgr.Install(ctx, server.URL+"/a.js")
	if err != nil {
		t.Fatal(err)
	}
	b, err := mgr.Install(ctx, server.URL+"/b.js")
	if err != nil {
		t.Fatal(err)
	}
	if list := mgr.List(); len(list) != 2 || list[0].ID != a.ID || list[1].ID != b.ID {
		t.Fatalf("initial order = %+v", list)
	}
	tracks, errs := mgr.SearchEnabled(ctx, "x", 10)
	if len(errs) != 0 || len(tracks) != 2 || tracks[0].Title != "A x" || tracks[1].Title != "B x" {
		t.Fatalf("initial search order = %+v errs=%+v", tracks, errs)
	}
	if _, err := mgr.SetOrder([]string{b.ID, a.ID}); err != nil {
		t.Fatalf("SetOrder: %v", err)
	}
	if list := mgr.List(); list[0].ID != b.ID || list[1].ID != a.ID {
		t.Fatalf("reordered list = %+v", list)
	}
	tracks, errs = mgr.SearchEnabled(ctx, "x", 10)
	if len(errs) != 0 || len(tracks) != 2 || tracks[0].Title != "B x" || tracks[1].Title != "A x" {
		t.Fatalf("reordered search = %+v errs=%+v", tracks, errs)
	}
	// Invalid order payloads leave the current order untouched.
	if _, err := mgr.SetOrder([]string{b.ID}); err == nil {
		t.Fatal("expected count mismatch error")
	}
	if _, err := mgr.SetOrder([]string{b.ID, b.ID}); err == nil {
		t.Fatal("expected duplicate error")
	}
	if _, err := mgr.SetOrder([]string{b.ID, "missing"}); err == nil {
		t.Fatal("expected missing plugin error")
	}
	if list := mgr.List(); list[0].ID != b.ID || list[1].ID != a.ID {
		t.Fatalf("order changed after invalid payloads = %+v", list)
	}
	// Priority order persists across restarts.
	reloaded, err := New(dir, "", slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatal(err)
	}
	if list := reloaded.List(); len(list) != 2 || list[0].ID != b.ID || list[1].ID != a.ID {
		t.Fatalf("reloaded order = %+v", list)
	}
}

func TestInstallUploadedPluginAndReuploadUpdates(t *testing.T) {
	mgr, err := New(t.TempDir(), "", slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatal(err)
	}
	sourceV1 := `
module.exports = {
  platform: "上传测试",
  version: "1.0.0",
  author: "Tester",
  async search(query) { return { isEnd: true, data: [{ id: "u1", title: "上传歌曲 " + query, artist: "上传歌手" }] }; },
  async getMediaSource(item) { return { url: "http://example.invalid/" + item.id }; }
};`
	info, err := mgr.InstallUpload("my-plugin.js", []byte(sourceV1))
	if err != nil {
		t.Fatalf("InstallUpload: %v", err)
	}
	if info.ID == "" || info.Name != "上传测试" || info.Platform != "上传测试" || info.Version != "1.0.0" ||
		info.URL != "" || info.UploadName != "my-plugin.js" || !info.Enabled || !containsString(info.Methods, "search") {
		t.Fatalf("uploaded info = %+v", info)
	}
	if _, err := os.Stat(filepath.Join(mgr.Dir(), info.ID+".js")); err != nil {
		t.Fatalf("uploaded script missing: %v", err)
	}
	tracks, err := mgr.Search(context.Background(), info.ID, "测试", 5)
	if err != nil || len(tracks) != 1 || tracks[0].Title != "上传歌曲 测试" || tracks[0].Provider != "上传测试" {
		t.Fatalf("uploaded plugin search = %+v, %v", tracks, err)
	}
	// Disable, then re-upload the same filename: same plugin is updated and stays disabled.
	if _, err := mgr.SetEnabled(info.ID, false); err != nil {
		t.Fatal(err)
	}
	sourceV2 := strings.Replace(sourceV1, `"1.0.0"`, `"2.0.0"`, 1)
	info2, err := mgr.InstallUpload("my-plugin.js", []byte(sourceV2))
	if err != nil {
		t.Fatalf("re-upload: %v", err)
	}
	if info2.ID != info.ID || info2.Version != "2.0.0" || info2.Enabled || info2.UploadName != "my-plugin.js" {
		t.Fatalf("updated upload info = %+v", info2)
	}
	if list := mgr.List(); len(list) != 1 {
		t.Fatalf("upload created duplicate plugin: %+v", list)
	}
	if _, err := mgr.Update(context.Background(), info.ID); err == nil || !strings.Contains(err.Error(), "重新上传") {
		t.Fatalf("Update uploaded plugin error = %v", err)
	}
	// Invalid uploads are rejected.
	if _, err := mgr.InstallUpload("bad.txt", []byte(sourceV1)); err == nil {
		t.Fatal("expected extension validation error")
	}
	if _, err := mgr.InstallUpload("bad.js", []byte("<html></html>")); err == nil {
		t.Fatal("expected html validation error")
	}
	if _, err := mgr.InstallUpload("bad.js", []byte("function (")); err == nil {
		t.Fatal("expected syntax validation error")
	}
	if _, err := mgr.InstallUpload("empty.js", nil); err == nil {
		t.Fatal("expected empty file validation error")
	}
	if err := mgr.Remove(info.ID); err != nil {
		t.Fatal(err)
	}
	if len(mgr.List()) != 0 {
		t.Fatalf("plugins after remove = %+v", mgr.List())
	}
}
