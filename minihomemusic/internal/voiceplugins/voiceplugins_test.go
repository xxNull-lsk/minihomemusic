package voiceplugins

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"runtime"
	"strings"
	"testing"
	"time"
)

func newTestManager(t *testing.T) *Manager {
	t.Helper()
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	m, err := New(t.TempDir(), "", logger)
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	return m
}

func TestManagerCRUDPersistenceAndValidation(t *testing.T) {
	dir := t.TempDir()
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	m, err := New(dir, "", logger)
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	script := `module.exports = {
  name: "测试语音插件",
  version: "1.2.3",
  author: "tester",
  description: "测试描述",
  help: {
    intro: "帮助简介",
    sections: [
      { title: "使用步骤", items: ["第一步", "第二步"] },
      { title: "常见问题", items: "单条说明" }
    ]
  },
  commands: [
    { id: "hello", description: "打招呼", match: "打个招呼", handler(ctx) { return "hello " + ctx.query; } }
  ]
};`
	info, err := m.Save("", "demo.js", script, nil)
	if err != nil {
		t.Fatalf("Save create: %v", err)
	}
	if !strings.HasPrefix(info.ID, "vp-") || info.Name != "测试语音插件" || info.Version != "1.2.3" ||
		info.Author != "tester" || info.Description != "测试描述" || !info.Enabled ||
		info.FileName != "demo.js" || info.Script != script || info.Error != "" ||
		info.InstalledAt.IsZero() || info.UpdatedAt.IsZero() {
		t.Fatalf("created info = %+v", info)
	}
	if len(info.Commands) != 1 || info.Commands[0].ID != "hello" || info.Commands[0].Description != "打招呼" ||
		!strings.Contains(info.Commands[0].Match, "打个招呼") {
		t.Fatalf("commands = %+v", info.Commands)
	}
	if info.Help == nil || info.Help.Intro != "帮助简介" || len(info.Help.Sections) != 2 ||
		len(info.Help.Sections[0].Items) != 2 || info.Help.Sections[1].Items[0] != "单条说明" {
		t.Fatalf("help = %+v", info.Help)
	}
	scriptPath := m.scriptPath(info.ID)
	if st, err := os.Stat(scriptPath); err != nil || st.Mode().Perm() != 0o600 {
		t.Fatalf("script file stat = %v, %v", st, err)
	}
	if st, err := os.Stat(m.indexPath); err != nil || st.Mode().Perm() != 0o600 {
		t.Fatalf("index file stat = %v, %v", st, err)
	}
	// Script content is written verbatim.
	rawScript, _ := os.ReadFile(scriptPath)
	if string(rawScript) != script {
		t.Fatalf("script file = %q", rawScript)
	}

	// Update by ID: preserve creation time, honor enabled flag.
	disabled := false
	updatedScript := `module.exports = {
  name: "更新后的插件",
  commands: { "新指令": () => "ok" }
};`
	updated, err := m.Save(info.ID, "renamed.js", updatedScript, &disabled)
	if err != nil {
		t.Fatalf("Save update: %v", err)
	}
	if updated.ID != info.ID || updated.Name != "更新后的插件" || updated.Enabled ||
		!updated.InstalledAt.Equal(info.InstalledAt) || updated.UpdatedAt.Before(info.UpdatedAt) ||
		updated.FileName != "renamed.js" || len(updated.Commands) != 1 || updated.Commands[0].ID != "cmd-1" {
		t.Fatalf("updated info = %+v", updated)
	}

	// Reload from disk and verify metadata/state survive.
	reloaded, err := New(dir, "", logger)
	if err != nil {
		t.Fatalf("reload New: %v", err)
	}
	list := reloaded.List()
	var reloadedInfo *PluginInfo
	for i := range list {
		if list[i].ID == info.ID {
			reloadedInfo = &list[i]
		}
	}
	if len(list) != 4 || reloadedInfo == nil || reloadedInfo.Name != "更新后的插件" ||
		reloadedInfo.Enabled || reloadedInfo.Script != updatedScript || !reloadedInfo.InstalledAt.Equal(info.InstalledAt) {
		t.Fatalf("reloaded list = %+v", list)
	}
	toggled, err := reloaded.Toggle(info.ID, true)
	if err != nil || !toggled.Enabled {
		t.Fatalf("Toggle = %+v, %v", toggled, err)
	}
	if _, err := reloaded.Toggle("missing", true); err != ErrPluginNotFound {
		t.Fatalf("Toggle missing err = %v", err)
	}
	if err := reloaded.Remove(info.ID); err != nil {
		t.Fatalf("Remove: %v", err)
	}
	for _, plugin := range reloaded.List() {
		if plugin.ID == info.ID {
			t.Fatal("plugin still listed after remove")
		}
	}
	if _, err := os.Stat(scriptPath); !os.IsNotExist(err) {
		t.Fatalf("script file still exists after remove: %v", err)
	}
	if err := reloaded.Remove(info.ID); err != ErrPluginNotFound {
		t.Fatalf("Remove missing err = %v", err)
	}

	// Validation failures are rejected before writing.
	invalidCases := []struct {
		name   string
		id     string
		script string
		want   string
	}{
		{"empty", "", "   ", "不能为空"},
		{"syntax error", "", "module.exports = {", "解析语音插件脚本失败"},
		{"missing commands", "", `module.exports = { name: "x" }`, "未定义任何语音指令"},
		{"missing handler", "", `module.exports = { commands: [{ match: "x" }] }`, "handler"},
		{"missing matcher", "", `module.exports = { commands: [{ description: "x", handler() {} }] }`, "缺少 match 或 prefix"},
		{"bad match type", "", `module.exports = { commands: [{ match: 123, handler() {} }] }`, "match"},
		{"bad regex", "", `module.exports = { commands: [{ match: /(/, handler() {} }] }`, "解析语音插件脚本失败"},
		{"invalid id", "../evil", `module.exports = { match: "x", handler() {} }`, "ID 无效"},
		{"require unsupported", "", `const x = require("fs"); module.exports = { match: "x", handler() {} }`, "require"},
		{"oversized", "", strings.Repeat(" ", MaxScriptBytes+1), "过大"},
	}
	for _, tc := range invalidCases {
		t.Run(tc.name, func(t *testing.T) {
			if _, err := m.Save(tc.id, "bad.js", tc.script, nil); err == nil || !strings.Contains(err.Error(), tc.want) {
				t.Fatalf("Save error = %v, want contains %q", err, tc.want)
			}
		})
	}
}

func TestRunMatchingResultsAndAsync(t *testing.T) {
	m := newTestManager(t)
	script := `module.exports = {
  name: "匹配测试",
  timeoutMs: 2000,
  commands: [
    { id: "exact", match: "打开客厅灯", handler(ctx) { return "exact:" + ctx.query + ":" + ctx.device.did + ":" + ctx.plugin.name; } },
    { id: "regex", match: /^计算 (\d+) 加 (\d+)$/, handler(ctx, match) { return String(Number(match[1]) + Number(match[2])); } },
    { id: "prefix", prefix: "查询天气", handler(ctx) { return "arg=" + ctx.arg.trim() + ",raw=" + ctx.rawQuery; } },
    { id: "array", match: ["数组一", "数组二"], handler() { return { message: "对象消息" }; } },
    { id: "number", match: "返回数字", handler() { return 42; } },
    { id: "empty", match: "返回空", handler() {} },
    { id: "async", match: "异步问候", async handler() { await Promise.resolve(); return "async-ok"; } }
  ]
};`
	info, err := m.Save("", "match.js", script, nil)
	if err != nil {
		t.Fatalf("Save: %v", err)
	}
	device := DeviceInfo{DID: "did-1", DeviceID: "dev-1", Name: "客厅音箱", Hardware: "OH2"}
	cases := []struct {
		query string
		want  string
	}{
		{"小爱同学，打开客厅灯。", "exact:打开客厅灯:did-1:匹配测试"},
		{"计算 12 加 30", "42"},
		{"请帮我查询天气 北京 朝阳", "arg=北京 朝阳,raw=请帮我查询天气 北京 朝阳"},
		{"数组二", "对象消息"},
		{"返回数字", "42"},
		{"返回空", "语音插件「匹配测试」已执行"},
		{"异步问候", "async-ok"},
	}
	for _, tc := range cases {
		res, err := m.Run(context.Background(), tc.query, device, RunOptions{})
		if err != nil {
			t.Fatalf("Run(%q): %v", tc.query, err)
		}
		if !res.Matched || res.PluginID != info.ID || res.PluginName != "匹配测试" || res.Result != tc.want || res.Error != "" {
			t.Fatalf("Run(%q) = %+v, want result %q", tc.query, res, tc.want)
		}
	}
	if res, err := m.Run(context.Background(), "未知指令", device, RunOptions{}); err != nil || res.Matched {
		t.Fatalf("unmatched = %+v, %v", res, err)
	}
	if res, err := m.Run(context.Background(), "  ", device, RunOptions{}); err != nil || res.Matched {
		t.Fatalf("empty query = %+v, %v", res, err)
	}

	// Disabled plugins are skipped unless tested explicitly by ID.
	if _, err := m.Toggle(info.ID, false); err != nil {
		t.Fatal(err)
	}
	if res, _ := m.Run(context.Background(), "打开客厅灯", device, RunOptions{}); res.Matched {
		t.Fatalf("disabled plugin matched: %+v", res)
	}
	if res, err := m.Run(context.Background(), "打开客厅灯", device, RunOptions{OnlyPluginID: info.ID}); err != nil || res.Matched {
		t.Fatalf("disabled plugin without IncludeDisabled: %+v, %v", res, err)
	}
	res, err := m.Run(context.Background(), "打开客厅灯", device, RunOptions{OnlyPluginID: info.ID, IncludeDisabled: true})
	if err != nil || !res.Matched || res.Result != "exact:打开客厅灯:did-1:匹配测试" {
		t.Fatalf("disabled plugin explicit test = %+v, %v", res, err)
	}
	if _, err := m.Run(context.Background(), "x", device, RunOptions{OnlyPluginID: "missing"}); err != ErrPluginNotFound {
		t.Fatalf("missing only plugin err = %v", err)
	}
}

func TestRunObjectMapTopLevelAndOrder(t *testing.T) {
	m := newTestManager(t)
	mapPlugin, err := m.Save("map-plugin", "map.js", `module.exports = {
  name: "对象映射",
  commands: {
    "开灯": function() { return "light-on"; },
    "关灯": { description: "关闭", handler() { return "light-off"; } }
  }
};`, nil)
	if err != nil {
		t.Fatalf("save map plugin: %v", err)
	}
	if len(mapPlugin.Commands) != 2 || mapPlugin.Commands[0].ID == "" || mapPlugin.Commands[1].Description != "关闭" {
		t.Fatalf("map commands = %+v", mapPlugin.Commands)
	}
	single, err := m.Save("single-plugin", "single.js", `module.exports = {
  name: "单指令",
  match: "ping",
  handler() { return "pong"; }
};`, nil)
	if err != nil {
		t.Fatalf("save single plugin: %v", err)
	}
	if single.Name != "单指令" || len(single.Commands) != 1 {
		t.Fatalf("single plugin = %+v", single)
	}
	for _, tc := range []struct{ query, want string }{
		{"开灯", "light-on"},
		{"关灯", "light-off"},
		{"ping", "pong"},
	} {
		res, err := m.Run(context.Background(), tc.query, DeviceInfo{}, RunOptions{})
		if err != nil || !res.Matched || res.Result != tc.want {
			t.Fatalf("Run(%q) = %+v, %v", tc.query, res, err)
		}
	}

	// Plugin installation order decides which plugin wins.
	first, err := m.Save("first-plugin", "first.js", `module.exports = { name: "first", match: "共同口令", handler() { return "first"; } };`, nil)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := m.Save("second-plugin", "second.js", `module.exports = { name: "second", match: "共同口令", handler() { return "second"; } };`, nil); err != nil {
		t.Fatal(err)
	}
	res, err := m.Run(context.Background(), "共同口令", DeviceInfo{}, RunOptions{})
	if err != nil || res.Result != "first" || res.PluginID != first.ID {
		t.Fatalf("order result = %+v, %v", res, err)
	}
	if _, err := m.Toggle(first.ID, false); err != nil {
		t.Fatal(err)
	}
	res, _ = m.Run(context.Background(), "共同口令", DeviceInfo{}, RunOptions{})
	if res.Result != "second" {
		t.Fatalf("fallback order result = %+v", res)
	}
}

func TestRunExecHTTPLogAndErrors(t *testing.T) {
	var lastLog string
	var logBuf strings.Builder
	logger := slog.New(slog.NewTextHandler(&logBuf, nil))
	m, err := New(t.TempDir(), "", logger)
	if err != nil {
		t.Fatal(err)
	}
	httpSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/echo":
			body, _ := io.ReadAll(r.Body)
			w.Header().Set("Content-Type", "application/json")
			_ = json.NewEncoder(w).Encode(map[string]any{
				"method":      r.Method,
				"q":           r.URL.Query().Get("q"),
				"header":      r.Header.Get("X-Test"),
				"body":        string(body),
				"contentType": r.Header.Get("Content-Type"),
			})
		case "/status":
			w.WriteHeader(http.StatusTeapot)
			_, _ = io.WriteString(w, "teapot")
		default:
			http.NotFound(w, r)
		}
	}))
	defer httpSrv.Close()

	script := fmt.Sprintf(`module.exports = {
  name: "工具测试",
  timeoutMs: 4000,
  commands: [
    { id: "exec", match: "执行命令", handler(ctx) {
      const res = ctx.exec("sh", ["-c", "printf 'out:'\"$FOO\""], {env: {FOO: "bar"}});
      return res.exitCode + ":" + res.stdout;
    }},
    { id: "shell", match: "执行外壳", handler(ctx) {
      const res = ctx.execShell("printf shell-$((1+1))");
      return res.stdout;
    }},
    { id: "exit", match: "非零退出", handler(ctx) {
      const res = ctx.exec("sh", ["-c", "echo oops >&2; exit 3"]);
      return res.exitCode + ":" + res.stderr.trim();
    }},
    { id: "get", match: "查询接口", handler(ctx) {
      const r = ctx.http.get(%q + "/echo?q=1", {headers: {"X-Test": "yes"}});
      const data = JSON.parse(r.body);
      return r.status + ":" + r.ok + ":" + data.q + ":" + data.header;
    }},
    { id: "post", match: "提交接口", handler(ctx) {
      const r = ctx.http.post(%q + "/echo", {hello: "world"});
      const data = JSON.parse(r.body);
      return r.status + ":" + data.method + ":" + data.body + ":" + data.contentType;
    }},
    { id: "status", match: "接口状态", handler(ctx) {
      const r = ctx.http.request({url: %q + "/status", method: "GET", timeoutMs: 2000, maxBytes: 4096});
      return r.status + ":" + r.ok + ":" + r.body + ":" + typeof r.headers;
    }},
    { id: "log", match: "记录日志", handler(ctx) {
      ctx.log("hello", {a: 1});
      console.log("console-line");
      return "logged";
    }},
    { id: "throw", match: "抛出错误", handler() { throw new Error("boom"); } }
  ]
};`, httpSrv.URL, httpSrv.URL, httpSrv.URL)
	if _, err := m.Save("tools", "tools.js", script, nil); err != nil {
		t.Fatalf("Save: %v", err)
	}
	device := DeviceInfo{DID: "did-1", Name: "测试音箱"}
	run := func(query string) ExecResult {
		t.Helper()
		res, err := m.Run(context.Background(), query, device, RunOptions{})
		if err != nil {
			t.Fatalf("Run(%q): %v", query, err)
		}
		return res
	}
	if runtime.GOOS != "windows" {
		if res := run("执行命令"); res.Error != "" || res.Result != "0:out:bar" {
			t.Fatalf("exec result = %+v", res)
		}
		if res := run("执行外壳"); res.Error != "" || res.Result != "shell-2" {
			t.Fatalf("shell result = %+v", res)
		}
		if res := run("非零退出"); res.Error != "" || res.Result != "3:oops" {
			t.Fatalf("nonzero exit result = %+v", res)
		}
	}
	if res := run("查询接口"); res.Error != "" || res.Result != "200:true:1:yes" {
		t.Fatalf("http get result = %+v", res)
	}
	if res := run("提交接口"); res.Error != "" || res.Result != `200:POST:{"hello":"world"}:application/json` {
		t.Fatalf("http post result = %+v", res)
	}
	if res := run("接口状态"); res.Error != "" || res.Result != "418:false:teapot:object" {
		t.Fatalf("http status result = %+v", res)
	}
	if res := run("记录日志"); res.Error != "" || res.Result != "logged" {
		t.Fatalf("log result = %+v", res)
	}
	lastLog = logBuf.String()
	if !strings.Contains(lastLog, "hello") || !strings.Contains(lastLog, "console-line") || !strings.Contains(lastLog, "tools") {
		t.Fatalf("log output = %q", lastLog)
	}
	res := run("抛出错误")
	if !res.Matched || res.Result != "" || !strings.Contains(res.Error, "语音插件「工具测试」执行失败") || !strings.Contains(res.Error, "boom") {
		t.Fatalf("throw result = %+v", res)
	}
}

func TestRunTimeout(t *testing.T) {
	m := newTestManager(t)
	script := `module.exports = {
  name: "超时测试",
  timeoutMs: 100,
  commands: [{ match: "卡住", handler() { while (true) {} } }]
};`
	if _, err := m.Save("", "timeout.js", script, nil); err != nil {
		t.Fatalf("Save: %v", err)
	}
	start := time.Now()
	res, err := m.Run(context.Background(), "卡住", DeviceInfo{}, RunOptions{})
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if !res.Matched || res.Error == "" || !strings.Contains(res.Error, "超时或已取消") {
		t.Fatalf("timeout result = %+v", res)
	}
	if elapsed := time.Since(start); elapsed > 3*time.Second {
		t.Fatalf("timeout took too long: %v", elapsed)
	}
	// The runtime remains usable after an interrupted execution.
	if _, err := m.Toggle("missing", true); err != ErrPluginNotFound {
		t.Fatalf("unexpected error: %v", err)
	}
}

func TestRunContinuesToOtherPluginsAfterFailure(t *testing.T) {
	m := newTestManager(t)
	failing, err := m.Save("failing-plugin", "failing.js", `module.exports = {
  name: "失败插件",
  commands: [
    { id: "fail", match: "测试回退", handler() { throw new Error("第一个插件失败"); } },
    { id: "onlyfail", match: "只有失败", handler() { throw new Error("只有这个失败"); } },
    { id: "empty", match: "空结果回退", handler() { return ""; } },
    { id: "silent", match: "全部静默", handler() { return ""; } }
  ]
};`, nil)
	if err != nil {
		t.Fatalf("save failing plugin: %v", err)
	}
	dynamicFail, err := m.Save("dynamic-fail-plugin", "dynamic-fail.js", `module.exports = {
  name: "动态失败插件",
  matchQuery(ctx, query) {
    if (query === "动态回退") { throw new Error("动态匹配失败"); }
    if (query === "未知指令回退") { return { id: "missing-command" }; }
    return null;
  },
  commands: [{ id: "placeholder", match: "占位指令", handler() { return "placeholder"; } }]
};`, nil)
	if err != nil {
		t.Fatalf("save dynamic failing plugin: %v", err)
	}
	success, err := m.Save("success-plugin", "success.js", `module.exports = {
  name: "成功插件",
  commands: [
    { id: "fallback", match: "测试回退", handler() { return "第二个插件成功"; } },
    { id: "dynamic", match: "动态回退", handler() { return "动态回退成功"; } },
    { id: "unknown", match: "未知指令回退", handler() { return "未知指令成功"; } },
    { id: "afterempty", match: "空结果回退", handler() { return "空结果后插件成功"; } }
  ]
};`, nil)
	if err != nil {
		t.Fatalf("save success plugin: %v", err)
	}
	device := DeviceInfo{DID: "did-1", Name: "测试音箱"}

	for _, tc := range []struct {
		query string
		want  string
	}{
		{"测试回退", "第二个插件成功"},
		{"动态回退", "动态回退成功"},
		{"未知指令回退", "未知指令成功"},
		{"空结果回退", "空结果后插件成功"},
	} {
		onMatchedCalls := 0
		res, err := m.Run(context.Background(), tc.query, device, RunOptions{
			OnMatched: func() { onMatchedCalls++ },
		})
		if err != nil {
			t.Fatalf("Run(%q): %v", tc.query, err)
		}
		if !res.Matched || res.PluginID != success.ID || res.PluginName != "成功插件" ||
			res.Result != tc.want || res.Error != "" {
			t.Fatalf("Run(%q) = %+v, want fallback success %q", tc.query, res, tc.want)
		}
		if onMatchedCalls != 1 {
			t.Fatalf("Run(%q) OnMatched calls = %d, want 1", tc.query, onMatchedCalls)
		}
	}

	// If every matching plugin stays silent, the first silent match is returned
	// without an error.
	res, err := m.Run(context.Background(), "全部静默", device, RunOptions{})
	if err != nil {
		t.Fatalf("Run(silent): %v", err)
	}
	if !res.Matched || res.PluginID != failing.ID || res.CommandID != "silent" || res.Result != "" || res.Error != "" {
		t.Fatalf("silent result = %+v", res)
	}

	// When every matching plugin fails, the first failure is reported.
	res, err = m.Run(context.Background(), "只有失败", device, RunOptions{})
	if err != nil {
		t.Fatalf("Run(only failure): %v", err)
	}
	if !res.Matched || res.PluginID != failing.ID || res.CommandID != "onlyfail" ||
		res.Result != "" || !strings.Contains(res.Error, "只有这个失败") {
		t.Fatalf("all failures result = %+v", res)
	}

	// Explicit single-plugin tests still see that plugin's error.
	res, err = m.Run(context.Background(), "测试回退", device, RunOptions{OnlyPluginID: failing.ID})
	if err != nil {
		t.Fatalf("Run(only failing): %v", err)
	}
	if !res.Matched || res.PluginID != failing.ID || !strings.Contains(res.Error, "第一个插件失败") {
		t.Fatalf("only failing plugin result = %+v", res)
	}
	res, err = m.Run(context.Background(), "动态回退", device, RunOptions{OnlyPluginID: dynamicFail.ID})
	if err != nil {
		t.Fatalf("Run(only dynamic failing): %v", err)
	}
	if !res.Matched || res.PluginID != dynamicFail.ID || !strings.Contains(res.Error, "动态匹配失败") {
		t.Fatalf("only dynamic failing plugin result = %+v", res)
	}
}
