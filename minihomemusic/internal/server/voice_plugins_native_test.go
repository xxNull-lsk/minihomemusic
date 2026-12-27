package server

import (
	"bytes"
	"context"
	"encoding/json"
	"mime/multipart"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"minihomemusic/internal/model"
	"minihomemusic/internal/voiceplugins"
)

type nativeVoicePluginsResponse struct {
	Plugins []voiceplugins.PluginInfo `json:"plugins"`
}

type nativeVoicePluginSaveResponse struct {
	Plugin voiceplugins.PluginInfo `json:"plugin"`
}

func findVoicePlugin(list []voiceplugins.PluginInfo, id string) (voiceplugins.PluginInfo, bool) {
	for _, plugin := range list {
		if plugin.ID == id {
			return plugin, true
		}
	}
	return voiceplugins.PluginInfo{}, false
}

func TestNativeVoicePluginAPIAndVoiceExecution(t *testing.T) {
	env := newTestEnv(t)

	initial := env.request(http.MethodGet, "/api/voice/plugins", nil)
	env.expectStatus(initial, http.StatusOK)
	initialPlugins := decodeBody[nativeVoicePluginsResponse](t, initial).Plugins
	builtin, ok := findVoicePlugin(initialPlugins, voiceplugins.BuiltinHomeAssistantID)
	if len(initialPlugins) != 3 || !ok || builtin.Enabled || builtin.Name != "Home Assistant 语音控制" ||
		builtin.Error != "" || len(builtin.Commands) != 8 {
		t.Fatalf("initial voice plugins = %+v", initialPlugins)
	}
	nexhome, ok := findVoicePlugin(initialPlugins, voiceplugins.BuiltinNexhomeID)
	if !ok || nexhome.Enabled || nexhome.Name != "NEXHOME 语音控制" ||
		nexhome.Error != "" || len(nexhome.Commands) != 13 {
		t.Fatalf("initial NEXHOME voice plugin = %+v", nexhome)
	}
	mijia, ok := findVoicePlugin(initialPlugins, voiceplugins.BuiltinMijiaID)
	if !ok || mijia.Enabled || mijia.Name != "米家语音控制" ||
		mijia.Error != "" || len(mijia.Commands) != 13 {
		t.Fatalf("initial Mijia voice plugin = %+v", mijia)
	}

	script := `module.exports = {
  name: "API 语音插件",
  version: "1.0.0",
  author: "tester",
  description: "用于接口测试",
  commands: [
    { id: "hello", description: "问候", match: "扩展问候", handler(ctx) { return "hello-plugin:" + ctx.device.name; } },
    { id: "prefix", description: "前缀", prefix: "扩展前缀", handler(ctx) { return "arg=" + ctx.arg.trim(); } },
    { id: "builtin", match: "下一首", handler() { return "plugin-should-not-win"; } }
  ]
};`
	// Invalid script is rejected with a useful compile error.
	badSave := env.request(http.MethodPost, "/api/voice/plugins/save", map[string]any{
		"file_name": "broken.js",
		"script":    `module.exports = { name: "broken", commands: [{ match: "x" }] };`,
	})
	env.expectStatus(badSave, http.StatusBadRequest)
	if !strings.Contains(string(badSave.Body), "handler") {
		t.Fatalf("invalid save body = %s", badSave.Body)
	}

	saveResp := env.request(http.MethodPost, "/api/voice/plugins/save", map[string]any{
		"file_name": "api-demo.js",
		"script":    script,
	})
	env.expectStatus(saveResp, http.StatusOK)
	saved := decodeBody[nativeVoicePluginSaveResponse](t, saveResp).Plugin
	if !strings.HasPrefix(saved.ID, "vp-") || saved.Name != "API 语音插件" || saved.Version != "1.0.0" ||
		saved.Author != "tester" || saved.Description != "用于接口测试" || !saved.Enabled ||
		saved.FileName != "api-demo.js" || saved.Script != script || saved.Error != "" ||
		len(saved.Commands) != 3 || saved.Commands[0].ID != "hello" || saved.Commands[0].Match == "" {
		t.Fatalf("saved plugin = %+v", saved)
	}
	scriptFile := filepath.Join(env.dir, "conf", "voice_plugins", saved.ID+".js")
	if info, err := os.Stat(scriptFile); err != nil {
		t.Fatalf("voice plugin script file missing: %v", err)
	} else if info.Mode().Perm() != 0o600 {
		t.Fatalf("voice plugin script mode = %o, want 600", info.Mode().Perm())
	}
	if _, err := os.Stat(filepath.Join(env.dir, "conf", "voice_plugins", "voice_plugins.json")); err != nil {
		t.Fatalf("voice plugin index missing: %v", err)
	}

	list := env.request(http.MethodGet, "/api/voice/plugins", nil)
	env.expectStatus(list, http.StatusOK)
	listedPlugins := decodeBody[nativeVoicePluginsResponse](t, list).Plugins
	if _, ok := findVoicePlugin(listedPlugins, saved.ID); len(listedPlugins) != 4 || !ok {
		t.Fatalf("voice plugin list = %+v", listedPlugins)
	}

	// Test endpoint executes a matching plugin without a physical speaker.
	testResp := env.request(http.MethodPost, "/api/voice/plugins/test", map[string]any{"query": "小爱同学，扩展问候。"})
	env.expectStatus(testResp, http.StatusOK)
	tested := decodeBody[voiceplugins.ExecResult](t, testResp)
	if !tested.Matched || tested.PluginID != saved.ID || tested.PluginName != "API 语音插件" ||
		tested.CommandID != "hello" || tested.Result != "hello-plugin:语音插件测试" || tested.Error != "" {
		t.Fatalf("test exact result = %+v", tested)
	}
	testPrefix := env.request(http.MethodPost, "/api/voice/plugins/test", map[string]any{"query": "请帮我扩展前缀 北京 朝阳"})
	env.expectStatus(testPrefix, http.StatusOK)
	if got := decodeBody[voiceplugins.ExecResult](t, testPrefix); !got.Matched || got.Result != "arg=北京 朝阳" {
		t.Fatalf("test prefix result = %+v", got)
	}
	testUnmatched := env.request(http.MethodPost, "/api/voice/plugins/test", map[string]any{"query": "没有这个指令"})
	env.expectStatus(testUnmatched, http.StatusOK)
	if got := decodeBody[voiceplugins.ExecResult](t, testUnmatched); got.Matched || got.Hint == "" {
		t.Fatalf("test unmatched result = %+v", got)
	}
	env.expectStatus(env.request(http.MethodPost, "/api/voice/plugins/test", map[string]any{"query": "  "}), http.StatusBadRequest)
	env.expectStatus(env.request(http.MethodPost, "/api/voice/plugins/test", map[string]any{
		"query": "扩展问候", "id": "missing",
	}), http.StatusBadRequest)

	// Voice command handler integration: custom plugin runs, built-in command wins.
	device := model.Device{DID: "did-1", DeviceID: "dev-1", Name: "客厅音箱", Hardware: "OH2"}
	intent, result, err := env.srv.handleVoiceQuery(context.Background(), device, "小爱同学，扩展问候。", env.store.Get())
	if err != nil || intent != "voice_plugin" || result != "hello-plugin:客厅音箱" {
		t.Fatalf("handleVoiceQuery plugin = %q / %q / %v", intent, result, err)
	}
	intent, result, err = env.srv.handleVoiceQuery(context.Background(), device, "扩展前缀 上海", env.store.Get())
	if err != nil || intent != "voice_plugin" || result != "arg=上海" {
		t.Fatalf("handleVoiceQuery prefix = %q / %q / %v", intent, result, err)
	}
	intent, _, err = env.srv.handleVoiceQuery(context.Background(), device, "下一首", env.store.Get())
	if err != nil || intent != "next" {
		t.Fatalf("built-in command precedence = %q, %v", intent, err)
	}

	// Disabled plugins are skipped in voice execution but can still be tested by ID.
	toggleResp := env.request(http.MethodPost, "/api/voice/plugins/toggle", map[string]any{"id": saved.ID, "enabled": false})
	env.expectStatus(toggleResp, http.StatusOK)
	if got := decodeBody[nativeVoicePluginSaveResponse](t, toggleResp).Plugin; got.Enabled {
		t.Fatalf("plugin still enabled: %+v", got)
	}
	if intent, result, err := env.srv.handleVoiceQuery(context.Background(), device, "扩展问候", env.store.Get()); err != nil || intent != "" || result != "" {
		t.Fatalf("disabled plugin executed: %q / %q / %v", intent, result, err)
	}
	disabledTest := env.request(http.MethodPost, "/api/voice/plugins/test", map[string]any{"query": "扩展问候"})
	env.expectStatus(disabledTest, http.StatusOK)
	if got := decodeBody[voiceplugins.ExecResult](t, disabledTest); got.Matched || got.Hint == "" {
		t.Fatalf("disabled plugin tested without id = %+v", got)
	}
	explicitTest := env.request(http.MethodPost, "/api/voice/plugins/test", map[string]any{
		"query": "扩展问候", "id": saved.ID,
	})
	env.expectStatus(explicitTest, http.StatusOK)
	if got := decodeBody[voiceplugins.ExecResult](t, explicitTest); !got.Matched || got.Result != "hello-plugin:语音插件测试" {
		t.Fatalf("disabled plugin explicit test = %+v", got)
	}
	env.expectStatus(env.request(http.MethodPost, "/api/voice/plugins/toggle", map[string]any{
		"id": saved.ID, "enabled": true,
	}), http.StatusOK)

	// Update existing plugin via ID; compile error leaves previous script intact.
	updateResp := env.request(http.MethodPost, "/api/voice/plugins/save", map[string]any{
		"id":        saved.ID,
		"file_name": "api-demo-v2.js",
		"script":    `module.exports = { name: "API 语音插件 v2", commands: [{ id: "hello2", match: "新问候", handler() { return "v2"; } }] };`,
	})
	env.expectStatus(updateResp, http.StatusOK)
	updated := decodeBody[nativeVoicePluginSaveResponse](t, updateResp).Plugin
	if updated.ID != saved.ID || updated.Name != "API 语音插件 v2" || len(updated.Commands) != 1 ||
		updated.Commands[0].ID != "hello2" || !updated.InstalledAt.Equal(saved.InstalledAt) {
		t.Fatalf("updated plugin = %+v", updated)
	}
	env.expectStatus(env.request(http.MethodPost, "/api/voice/plugins/save", map[string]any{
		"id": saved.ID, "script": `module.exports = { name: "bad" };`,
	}), http.StatusBadRequest)
	if info, ok := env.srv.voicePlugins.Get(saved.ID); !ok || info.Name != "API 语音插件 v2" {
		t.Fatalf("plugin changed after rejected update: %+v, %v", info, ok)
	}

	// Upload endpoint installs a .js script.
	var uploadBody bytes.Buffer
	writer := multipart.NewWriter(&uploadBody)
	part, err := writer.CreateFormFile("file", "uploaded.js")
	if err != nil {
		t.Fatal(err)
	}
	_, _ = part.Write([]byte(`module.exports = { name: "上传语音插件", commands: { "上传口令": () => "uploaded" } };`))
	if err := writer.Close(); err != nil {
		t.Fatal(err)
	}
	uploadReq, err := http.NewRequest(http.MethodPost, env.ts.URL+"/api/voice/plugins/upload", &uploadBody)
	if err != nil {
		t.Fatal(err)
	}
	env.authorizeRequest(uploadReq)
	uploadReq.Header.Set("Content-Type", writer.FormDataContentType())
	uploadResp, err := env.ts.Client().Do(uploadReq)
	if err != nil {
		t.Fatal(err)
	}
	uploadRaw := new(bytes.Buffer)
	_, _ = uploadRaw.ReadFrom(uploadResp.Body)
	_ = uploadResp.Body.Close()
	if uploadResp.StatusCode != http.StatusOK {
		t.Fatalf("upload status = %d body=%s", uploadResp.StatusCode, uploadRaw)
	}
	var uploaded struct {
		Plugin voiceplugins.PluginInfo `json:"plugin"`
	}
	if err := json.Unmarshal(uploadRaw.Bytes(), &uploaded); err != nil {
		t.Fatal(err)
	}
	if uploaded.Plugin.Name != "上传语音插件" || uploaded.Plugin.FileName != "uploaded.js" || len(uploaded.Plugin.Commands) != 1 {
		t.Fatalf("uploaded plugin = %+v", uploaded.Plugin)
	}

	// Remove both plugins.
	removeResp := env.request(http.MethodPost, "/api/voice/plugins/remove", map[string]any{"id": saved.ID})
	env.expectStatus(removeResp, http.StatusOK)
	env.expectStatus(env.request(http.MethodPost, "/api/voice/plugins/remove", map[string]any{"id": uploaded.Plugin.ID}), http.StatusOK)
	env.expectStatus(env.request(http.MethodPost, "/api/voice/plugins/remove", map[string]any{"id": "missing"}), http.StatusNotFound)
	finalList := env.request(http.MethodGet, "/api/voice/plugins", nil)
	env.expectStatus(finalList, http.StatusOK)
	finalPlugins := decodeBody[nativeVoicePluginsResponse](t, finalList).Plugins
	if builtin, ok := findVoicePlugin(finalPlugins, voiceplugins.BuiltinHomeAssistantID); len(finalPlugins) != 3 || !ok || builtin.Enabled {
		t.Fatalf("final voice plugins = %+v", finalPlugins)
	}
	if nexhome, ok := findVoicePlugin(finalPlugins, voiceplugins.BuiltinNexhomeID); !ok || nexhome.Enabled {
		t.Fatalf("final NEXHOME voice plugin = %+v", finalPlugins)
	}
	if mijia, ok := findVoicePlugin(finalPlugins, voiceplugins.BuiltinMijiaID); !ok || mijia.Enabled {
		t.Fatalf("final Mijia voice plugin = %+v", finalPlugins)
	}
	if _, err := os.Stat(scriptFile); !os.IsNotExist(err) {
		t.Fatalf("removed script still exists: %v", err)
	}
}

func TestNativeVoicePluginVariablesAPI(t *testing.T) {
	env := newTestEnv(t)
	script := `module.exports = {
  name: "配置测试插件",
  userVariables: [
    { key: "greeting", name: "问候语", hint: "测试提示", type: "text" },
    { key: "token", name: "令牌", type: "password" }
  ],
  configActions: {
    list_devices(ctx) { return [{ entity_id: "light.demo", name: ctx.config.greeting, controllable: true }]; }
  },
  commands: [
    { id: "read", match: "读取配置", handler(ctx) { return ctx.config.greeting + ":" + ctx.config.token + ":" + ctx.variables.token; } }
  ]
};`
	saveResp := env.request(http.MethodPost, "/api/voice/plugins/save", map[string]any{
		"file_name": "config.js",
		"script":    script,
	})
	env.expectStatus(saveResp, http.StatusOK)
	saved := decodeBody[nativeVoicePluginSaveResponse](t, saveResp).Plugin
	if len(saved.Variables) != 2 || saved.Variables[0].Key != "greeting" || saved.Variables[0].Name != "问候语" ||
		saved.Variables[0].Hint != "测试提示" || saved.Variables[1].Key != "token" || saved.Variables[1].Type != "password" {
		t.Fatalf("voice plugin variables = %+v", saved.Variables)
	}
	if len(saved.VariableValues) != 0 {
		t.Fatalf("initial variable values = %+v", saved.VariableValues)
	}
	if len(saved.ConfigActions) != 1 || saved.ConfigActions[0] != "list_devices" {
		t.Fatalf("voice plugin config actions = %+v", saved.ConfigActions)
	}

	varsResp := env.request(http.MethodPost, "/api/voice/plugins/variables", map[string]any{
		"id": saved.ID,
		"variables": map[string]string{
			"greeting": "你好",
			"token":    "secret-token",
		},
	})
	env.expectStatus(varsResp, http.StatusOK)
	updated := decodeBody[nativeVoicePluginSaveResponse](t, varsResp).Plugin
	if updated.VariableValues["greeting"] != "你好" || updated.VariableValues["token"] != "secret-token" {
		t.Fatalf("updated variable values = %+v", updated.VariableValues)
	}

	// Saving the script again keeps previously configured values.
	updateScriptResp := env.request(http.MethodPost, "/api/voice/plugins/save", map[string]any{
		"id":     saved.ID,
		"script": script,
	})
	env.expectStatus(updateScriptResp, http.StatusOK)
	if got := decodeBody[nativeVoicePluginSaveResponse](t, updateScriptResp).Plugin; got.VariableValues["token"] != "secret-token" {
		t.Fatalf("variable values after script save = %+v", got.VariableValues)
	}

	testResp := env.request(http.MethodPost, "/api/voice/plugins/test", map[string]any{"query": "读取配置"})
	env.expectStatus(testResp, http.StatusOK)
	if got := decodeBody[voiceplugins.ExecResult](t, testResp); !got.Matched || got.Error != "" || got.Result != "你好:secret-token:secret-token" {
		t.Fatalf("configured plugin test result = %+v", got)
	}

	actionResp := env.request(http.MethodPost, "/api/voice/plugins/action", map[string]any{
		"id": saved.ID, "action": "list_devices",
	})
	env.expectStatus(actionResp, http.StatusOK)
	actionBody := decodeBody[struct {
		Result []map[string]any `json:"result"`
	}](t, actionResp)
	if len(actionBody.Result) != 1 || actionBody.Result[0]["entity_id"] != "light.demo" || actionBody.Result[0]["name"] != "你好" {
		t.Fatalf("action result = %+v", actionBody.Result)
	}
	env.expectStatus(env.request(http.MethodPost, "/api/voice/plugins/action", map[string]any{
		"id": saved.ID, "action": "missing",
	}), http.StatusBadRequest)
	env.expectStatus(env.request(http.MethodPost, "/api/voice/plugins/action", map[string]any{
		"id": "missing", "action": "list_devices",
	}), http.StatusNotFound)

	env.expectStatus(env.request(http.MethodPost, "/api/voice/plugins/variables", map[string]any{
		"id": "missing", "variables": map[string]string{"a": "b"},
	}), http.StatusNotFound)
	env.expectStatus(env.request(http.MethodPost, "/api/voice/plugins/variables", map[string]any{
		"id": saved.ID, "variables": "bad",
	}), http.StatusBadRequest)

	// Configured values are persisted to the index file and returned by the list API.
	listResp := env.request(http.MethodGet, "/api/voice/plugins", nil)
	env.expectStatus(listResp, http.StatusOK)
	listed := decodeBody[nativeVoicePluginsResponse](t, listResp)
	if plugin, ok := findVoicePlugin(listed.Plugins, saved.ID); len(listed.Plugins) != 4 || !ok || plugin.VariableValues["greeting"] != "你好" {
		t.Fatalf("listed plugins = %+v", listed.Plugins)
	}
}

func TestNativeVoicePluginExecutionErrors(t *testing.T) {
	env := newTestEnv(t)
	saveResp := env.request(http.MethodPost, "/api/voice/plugins/save", map[string]any{
		"script": `module.exports = { name: "错误插件", commands: [{ match: "扩展报错", handler() { throw new Error("boom"); } }] };`,
	})
	env.expectStatus(saveResp, http.StatusOK)
	saved := decodeBody[nativeVoicePluginSaveResponse](t, saveResp).Plugin

	testResp := env.request(http.MethodPost, "/api/voice/plugins/test", map[string]any{"query": "扩展报错"})
	env.expectStatus(testResp, http.StatusOK)
	tested := decodeBody[voiceplugins.ExecResult](t, testResp)
	if !tested.Matched || tested.Result != "" || !strings.Contains(tested.Error, "执行失败") || !strings.Contains(tested.Error, "boom") {
		t.Fatalf("error test result = %+v", tested)
	}
	intent, result, err := env.srv.handleVoiceQuery(context.Background(), model.Device{DID: "did-1"}, "扩展报错", env.store.Get())
	if err == nil || intent != "voice_plugin" || result != "" || !strings.Contains(err.Error(), "boom") {
		t.Fatalf("handleVoiceQuery error = %q / %q / %v", intent, result, err)
	}
	if _, ok := env.srv.voicePlugins.Get(saved.ID); !ok {
		t.Fatal("error plugin missing")
	}
}
