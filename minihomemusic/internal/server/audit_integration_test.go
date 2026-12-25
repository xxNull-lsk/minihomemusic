package server

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"

	"minihomemusic/internal/auditlog"
	"minihomemusic/internal/config"
	"minihomemusic/internal/model"
	"minihomemusic/internal/speaker"
)

func fetchAudit(t *testing.T, env *testEnv, query string) auditlog.Result {
	t.Helper()
	path := "/api/logs/audit"
	if query != "" {
		path += "?" + query
	}
	resp := env.request(http.MethodGet, path, nil)
	env.expectStatus(resp, http.StatusOK)
	return decodeBody[auditlog.Result](t, resp)
}

func findAudit(entries []auditlog.Entry, match func(auditlog.Entry) bool) (auditlog.Entry, bool) {
	for _, entry := range entries {
		if match(entry) {
			return entry, true
		}
	}
	return auditlog.Entry{}, false
}

func TestAuditIntegrationAuthLoginEvents(t *testing.T) {
	env := newTestEnv(t)

	failed := env.doRequest(http.MethodPost, "/api/auth/login", map[string]any{
		"username": "admin", "password": "wrong-password",
	}, requestOptions{noAuth: true, noCSRF: true})
	env.expectStatus(failed, http.StatusUnauthorized)

	ok := env.doRequest(http.MethodPost, "/api/auth/login", map[string]any{
		"username": "admin", "password": "test-password-123",
	}, requestOptions{noAuth: true, noCSRF: true})
	env.expectStatus(ok, http.StatusOK)

	result := fetchAudit(t, env, "type=auth&limit=50")
	if result.Total < 2 {
		t.Fatalf("auth audit total = %d, entries = %+v", result.Total, result.Entries)
	}
	failure, found := findAudit(result.Entries, func(e auditlog.Entry) bool {
		return e.Action == "login" && e.Status == auditlog.StatusFailure && strings.Contains(e.Message, "登录失败")
	})
	if !found {
		t.Fatalf("login failure entry missing: %+v", result.Entries)
	}
	if failure.Actor != "admin" || failure.IP == "" || failure.Meta["username"] != "admin" {
		t.Fatalf("login failure entry = %+v", failure)
	}
	if strings.Contains(fmt.Sprint(failure.Meta), "wrong-password") {
		t.Fatalf("login failure leaked password: %+v", failure)
	}
	success, found := findAudit(result.Entries, func(e auditlog.Entry) bool {
		return e.Action == "login" && e.Status == auditlog.StatusSuccess && strings.Contains(e.Message, "登录成功：admin")
	})
	if !found {
		t.Fatalf("login success entry missing: %+v", result.Entries)
	}
	if success.Actor != "admin" || success.IP == "" {
		t.Fatalf("login success entry = %+v", success)
	}

	failures := fetchAudit(t, env, "type=auth&status=failure")
	if failures.Total != 1 || failures.Entries[0].Action != "login" {
		t.Fatalf("login failure status filter = %+v", failures)
	}
}

func TestAuditIntegrationSettingsAndBindingEvents(t *testing.T) {
	env := newTestEnv(t)
	resp := env.request(http.MethodPut, "/api/settings", map[string]any{
		"hostname":     "http://192.168.1.50:8090",
		"fade_enabled": false,
		"account":      "xiaomi-user",
		"password":     "SuperSecretPw!",
		"ai_api_key":   "SecretAIKey",
		"proxy":        "http://proxyuser:ProxySecret@127.0.0.1:8888",
	})
	env.expectStatus(resp, http.StatusOK)

	result := fetchAudit(t, env, "type=settings&limit=200")
	if result.Total < 5 {
		t.Fatalf("settings audit total = %d, entries = %+v", result.Total, result.Entries)
	}
	hostnameEntry, found := findAudit(result.Entries, func(e auditlog.Entry) bool {
		return e.Action == "settings_update" && e.Meta["field"] == "主机地址"
	})
	if !found {
		t.Fatalf("hostname change missing: %+v", result.Entries)
	}
	if hostnameEntry.Meta["new"] != "http://192.168.1.50:8090" || hostnameEntry.Meta["old"] != "（空）" {
		t.Fatalf("hostname entry meta = %+v", hostnameEntry.Meta)
	}
	fadeEntry, found := findAudit(result.Entries, func(e auditlog.Entry) bool {
		return e.Action == "settings_update" && e.Meta["field"] == "播放淡入淡出"
	})
	if !found || fadeEntry.Meta["new"] != "关闭" {
		t.Fatalf("fade entry = %+v (found=%v)", fadeEntry, found)
	}
	passwordEntry, found := findAudit(result.Entries, func(e auditlog.Entry) bool {
		return e.Action == "settings_update" && e.Meta["field"] == "小米账号密码"
	})
	if !found || !strings.Contains(passwordEntry.Message, "内容已隐藏") {
		t.Fatalf("password entry = %+v (found=%v)", passwordEntry, found)
	}
	aiKeyEntry, found := findAudit(result.Entries, func(e auditlog.Entry) bool {
		return e.Action == "settings_update" && e.Meta["field"] == "AI API Key"
	})
	if !found || !strings.Contains(aiKeyEntry.Message, "内容已隐藏") {
		t.Fatalf("ai key entry = %+v (found=%v)", aiKeyEntry, found)
	}
	bindEntry, found := findAudit(result.Entries, func(e auditlog.Entry) bool {
		return e.Action == "xiaomi_bind" && e.Status == auditlog.StatusSuccess
	})
	if !found || bindEntry.Meta["account"] != "xiaomi-user" || bindEntry.Meta["password_changed"] != true {
		t.Fatalf("xiaomi bind entry = %+v (found=%v)", bindEntry, found)
	}
	proxyEntry, found := findAudit(result.Entries, func(e auditlog.Entry) bool {
		return e.Action == "settings_update" && e.Meta["field"] == "代理地址"
	})
	if !found || !strings.Contains(fmt.Sprint(proxyEntry.Meta["new"]), "127.0.0.1:8888") ||
		strings.Contains(fmt.Sprint(proxyEntry), "proxyuser") ||
		strings.Contains(fmt.Sprint(proxyEntry), "ProxySecret") {
		t.Fatalf("proxy entry = %+v (found=%v)", proxyEntry, found)
	}

	serialized, err := json.Marshal(result)
	if err != nil {
		t.Fatal(err)
	}
	for _, secret := range []string{"SuperSecretPw!", "SecretAIKey", "ProxySecret"} {
		if strings.Contains(string(serialized), secret) {
			t.Fatalf("audit payload leaked secret %q: %s", secret, serialized)
		}
	}

	exportResp := env.request(http.MethodGet, "/api/logs/audit/export?format=csv&type=settings&q=主机地址", nil)
	env.expectStatus(exportResp, http.StatusOK)
	csvBody := string(exportResp.Body)
	if !strings.Contains(csvBody, "主机地址") || !strings.Contains(csvBody, "192.168.1.50") {
		t.Fatalf("exported CSV missing hostname entry: %s", csvBody)
	}
	for _, secret := range []string{"SuperSecretPw!", "SecretAIKey", "ProxySecret"} {
		if strings.Contains(csvBody, secret) {
			t.Fatalf("exported CSV leaked secret %q", secret)
		}
	}
}

func TestAuditIntegrationPlaybackEvents(t *testing.T) {
	env := newTestEnv(t)
	alpha, _ := env.scanFixtures()

	playResp := env.request(http.MethodPost, "/api/player/play", map[string]any{
		"track": alpha, "target": "browser",
	})
	env.expectStatus(playResp, http.StatusOK)
	env.expectStatus(env.request(http.MethodPost, "/api/player/pause", nil), http.StatusOK)
	env.expectStatus(env.request(http.MethodPost, "/api/player/stop", nil), http.StatusOK)

	result := fetchAudit(t, env, "type=playback&limit=100")
	if result.Total < 3 {
		t.Fatalf("playback audit total = %d, entries = %+v", result.Total, result.Entries)
	}
	playEntry, found := findAudit(result.Entries, func(e auditlog.Entry) bool {
		return e.Action == "play" && e.Status == auditlog.StatusSuccess
	})
	if !found {
		t.Fatalf("play entry missing: %+v", result.Entries)
	}
	if !strings.Contains(playEntry.Message, alpha.Title) || playEntry.Meta["title"] != alpha.Title || playEntry.Meta["artist"] != alpha.Artist {
		t.Fatalf("play entry = %+v", playEntry)
	}
	if playEntry.Meta["target"] != "browser" {
		t.Fatalf("play target meta = %+v", playEntry.Meta)
	}
	if playEntry.Meta["trigger"] != "manual" || playEntry.Actor != "admin" || playEntry.IP == "" {
		t.Fatalf("play trigger/actor meta = %+v", playEntry)
	}
	if _, hasStream := playEntry.Meta["stream_url"]; hasStream {
		t.Fatalf("play entry should not contain stream_url: %+v", playEntry.Meta)
	}
	for _, action := range []struct{ name, verb string }{
		{"pause", "暂停播放"},
		{"stop", "停止播放"},
	} {
		entry, ok := findAudit(result.Entries, func(e auditlog.Entry) bool {
			return e.Action == action.name && e.Status == auditlog.StatusSuccess
		})
		if !ok || !strings.Contains(entry.Message, action.verb) || !strings.Contains(entry.Message, alpha.Title) {
			t.Fatalf("%s entry = %+v (found=%v)", action.name, entry, ok)
		}
	}

	filtered := fetchAudit(t, env, "type=playback&q="+alpha.Title+"&limit=100")
	if filtered.Total < 3 {
		t.Fatalf("playback keyword filter total = %d, entries = %+v", filtered.Total, filtered.Entries)
	}
}

func TestAuditIntegrationVoiceCommandEvents(t *testing.T) {
	env := newTestEnv(t)
	device := model.Device{DID: "did-1", DeviceID: "dev-1", Hardware: "OH2", Name: "测试音箱", Online: true}
	env.srv.setDeviceService(&fakeDeviceService{
		configured: true,
		devices:    []model.Device{device},
	})

	unmatched := env.request(http.MethodPost, "/api/voice/command", map[string]any{
		"did": "did-1", "query": "今天天气怎么样",
	})
	env.expectStatus(unmatched, http.StatusOK)
	if matched := decodeBody[struct {
		Matched bool `json:"matched"`
	}](t, unmatched).Matched; matched {
		t.Fatal("unexpected match for small talk")
	}

	failed := env.request(http.MethodPost, "/api/voice/command", map[string]any{
		"did": "did-1", "query": "播放歌单 不存在的歌单",
	})
	env.expectStatus(failed, http.StatusBadRequest)

	succeeded := env.request(http.MethodPost, "/api/voice/command", map[string]any{
		"did": "did-1", "query": "下一首",
	})
	env.expectStatus(succeeded, http.StatusOK)
	if matched := decodeBody[struct {
		Matched bool `json:"matched"`
	}](t, succeeded).Matched; !matched {
		t.Fatal("next command was not matched")
	}

	result := fetchAudit(t, env, "type=voice&limit=100")
	if result.Total < 3 {
		t.Fatalf("voice audit total = %d, entries = %+v", result.Total, result.Entries)
	}
	success, found := findAudit(result.Entries, func(e auditlog.Entry) bool {
		return e.Status == auditlog.StatusSuccess && e.Meta["intent"] == "next"
	})
	if !found || !strings.Contains(success.Message, "下一首") || success.Meta["source"] != "web_api" || success.Actor != "admin" || success.IP == "" {
		t.Fatalf("voice success entry = %+v (found=%v)", success, found)
	}
	failure, found := findAudit(result.Entries, func(e auditlog.Entry) bool {
		return e.Status == auditlog.StatusFailure && e.Meta["intent"] == "play_playlist"
	})
	if !found || !strings.Contains(failure.Message, "语音指令执行失败") || !strings.Contains(fmt.Sprint(failure.Meta["error"]), "没有找到歌单") {
		t.Fatalf("voice failure entry = %+v (found=%v)", failure, found)
	}
	unmatchedEntry, found := findAudit(result.Entries, func(e auditlog.Entry) bool {
		return e.Status == auditlog.StatusUnmatched && strings.Contains(e.Message, "今天天气怎么样")
	})
	if !found || unmatchedEntry.Meta["query"] != "今天天气怎么样" || unmatchedEntry.Meta["device_did"] != "did-1" {
		t.Fatalf("voice unmatched entry = %+v (found=%v)", unmatchedEntry, found)
	}

	filtered := fetchAudit(t, env, "type=voice&q=不存在的歌单")
	if filtered.Total != 1 || filtered.Entries[0].Status != auditlog.StatusFailure {
		t.Fatalf("voice keyword filter = %+v", filtered)
	}
}

func TestAuditIntegrationPluginEvents(t *testing.T) {
	fixture := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/demo.js" {
			http.NotFound(w, r)
			return
		}
		w.Header().Set("Content-Type", "application/javascript")
		_, _ = io.WriteString(w, `module.exports = {
  platform: "审计测试音源",
  version: "1.0.0",
  author: "tester",
  description: "用于插件测试",
  supportedSearchType: ["music"],
  async search(query, page, type) { return { isEnd: true, data: [] }; },
  async getMediaSource(item, quality) { return { url: "http://example.invalid/audio.mp3" }; }
};`)
	}))
	defer fixture.Close()

	env := newTestEnv(t)
	installResp := env.request(http.MethodPost, "/api/plugins/install", map[string]any{"url": fixture.URL + "/demo.js"})
	env.expectStatus(installResp, http.StatusOK)
	plugin := decodeBody[struct {
		Plugin PluginInfoDTO `json:"plugin"`
	}](t, installResp).Plugin
	if plugin.ID == "" {
		t.Fatal("installed plugin has empty id")
	}
	env.expectStatus(env.request(http.MethodPost, "/api/plugins/toggle", map[string]any{
		"id": plugin.ID, "enabled": false,
	}), http.StatusOK)
	env.expectStatus(env.request(http.MethodPost, "/api/plugins/remove", map[string]any{
		"id": plugin.ID,
	}), http.StatusOK)
	env.expectStatus(env.request(http.MethodPost, "/api/plugins/toggle", map[string]any{
		"id": "missing-plugin", "enabled": true,
	}), http.StatusBadRequest)

	script := `module.exports = {
  name: "审计语音插件",
  version: "2.0.0",
  author: "tester",
  description: "用于审计测试",
  commands: [
    { id: "hello", description: "测试", match: "审计测试", handler() { return "ok"; } }
  ]
};`
	saveResp := env.request(http.MethodPost, "/api/voice/plugins/save", map[string]any{
		"file_name": "audit-demo.js",
		"script":    script,
	})
	env.expectStatus(saveResp, http.StatusOK)
	voicePlugin := decodeBody[struct {
		Plugin struct {
			ID string `json:"id"`
		} `json:"plugin"`
	}](t, saveResp).Plugin
	if voicePlugin.ID == "" {
		t.Fatal("saved voice plugin has empty id")
	}
	env.expectStatus(env.request(http.MethodPost, "/api/voice/plugins/toggle", map[string]any{
		"id": voicePlugin.ID, "enabled": false,
	}), http.StatusOK)
	env.expectStatus(env.request(http.MethodPost, "/api/voice/plugins/remove", map[string]any{
		"id": voicePlugin.ID,
	}), http.StatusOK)

	result := fetchAudit(t, env, "type=plugin&limit=200")
	if result.Total < 7 {
		t.Fatalf("plugin audit total = %d, entries = %+v", result.Total, result.Entries)
	}
	checks := []struct {
		action string
		status string
		want   string
	}{
		{"install", auditlog.StatusSuccess, "审计测试音源"},
		{"toggle", auditlog.StatusSuccess, "停用 MusicFree 插件"},
		{"remove", auditlog.StatusSuccess, "移除 MusicFree 插件"},
		{"toggle", auditlog.StatusFailure, "启用/停用 MusicFree 插件失败"},
		{"voice_save", auditlog.StatusSuccess, "保存语音插件：审计语音插件"},
		{"voice_toggle", auditlog.StatusSuccess, "停用语音插件：审计语音插件"},
		{"voice_remove", auditlog.StatusSuccess, "移除语音插件"},
	}
	for _, check := range checks {
		entry, found := findAudit(result.Entries, func(e auditlog.Entry) bool {
			return e.Action == check.action && e.Status == check.status && strings.Contains(e.Message, check.want)
		})
		if !found {
			t.Fatalf("plugin audit entry missing action=%s status=%s want=%q; entries=%+v",
				check.action, check.status, check.want, result.Entries)
		}
		if entry.Actor != "admin" || entry.IP == "" {
			t.Fatalf("plugin audit entry missing actor/ip: %+v", entry)
		}
	}
	installEntry, found := findAudit(result.Entries, func(e auditlog.Entry) bool {
		return e.Action == "install" && e.Status == auditlog.StatusSuccess && e.Meta["plugin_id"] == plugin.ID
	})
	if !found {
		t.Fatalf("install entry missing: %+v", result.Entries)
	}
	if installEntry.Meta["name"] != "审计测试音源" ||
		installEntry.Meta["platform"] != "审计测试音源" ||
		installEntry.Meta["version"] != "1.0.0" ||
		installEntry.Meta["author"] != "tester" ||
		installEntry.Meta["description"] != "用于插件测试" ||
		installEntry.Meta["url"] != fixture.URL+"/demo.js" ||
		installEntry.Meta["enabled"] != true ||
		!strings.Contains(fmt.Sprint(installEntry.Meta["methods"]), "search") ||
		!strings.Contains(fmt.Sprint(installEntry.Meta["methods"]), "getMediaSource") ||
		!strings.Contains(installEntry.Message, "v1.0.0") {
		t.Fatalf("install entry details = %+v", installEntry)
	}

	voiceRemove, found := findAudit(result.Entries, func(e auditlog.Entry) bool {
		return e.Action == "voice_remove" && e.Status == auditlog.StatusSuccess && e.Meta["plugin_id"] == voicePlugin.ID
	})
	if !found {
		t.Fatalf("voice_remove entry missing details: %+v", result.Entries)
	}
	voiceSave, found := findAudit(result.Entries, func(e auditlog.Entry) bool {
		return e.Action == "voice_save" && e.Status == auditlog.StatusSuccess && e.Meta["plugin_id"] == voicePlugin.ID
	})
	if !found {
		t.Fatalf("voice_save entry missing: %+v", result.Entries)
	}
	if voiceSave.Meta["name"] != "审计语音插件" ||
		voiceSave.Meta["version"] != "2.0.0" ||
		voiceSave.Meta["author"] != "tester" ||
		voiceSave.Meta["description"] != "用于审计测试" ||
		voiceSave.Meta["file_name"] != "audit-demo.js" ||
		voiceSave.Meta["enabled"] != true ||
		fmt.Sprint(voiceSave.Meta["commands"]) != "1" ||
		!strings.Contains(fmt.Sprint(voiceSave.Meta["command_ids"]), "hello") {
		t.Fatalf("voice_save entry details = %+v", voiceSave)
	}

	if voiceRemove.Meta["name"] != "审计语音插件" ||
		voiceRemove.Meta["version"] != "2.0.0" ||
		voiceRemove.Meta["author"] != "tester" ||
		voiceRemove.Meta["description"] != "用于审计测试" ||
		voiceRemove.Meta["file_name"] != "audit-demo.js" ||
		voiceRemove.Meta["enabled"] != false ||
		fmt.Sprint(voiceRemove.Meta["commands"]) != "1" ||
		!strings.Contains(voiceRemove.Message, "审计语音插件") ||
		!strings.Contains(voiceRemove.Message, voicePlugin.ID) {
		t.Fatalf("voice_remove entry details = %+v", voiceRemove)
	}

	jsonResp := env.request(http.MethodGet, "/api/logs/audit/export?format=json&type=plugin", nil)
	env.expectStatus(jsonResp, http.StatusOK)
	if !strings.Contains(jsonResp.Header.Get("Content-Disposition"), "attachment") {
		t.Fatalf("export content-disposition = %q", jsonResp.Header.Get("Content-Disposition"))
	}
	var exported []auditlog.Entry
	if err := json.Unmarshal(jsonResp.Body, &exported); err != nil {
		t.Fatalf("decode JSON export: %v", err)
	}
	if len(exported) < 7 {
		t.Fatalf("exported plugin entries = %d", len(exported))
	}
	for _, entry := range exported {
		if entry.Type != auditlog.TypePlugin {
			t.Fatalf("export included non-plugin entry: %+v", entry)
		}
	}
}

func TestAuditIntegrationStartupAndShutdownEvents(t *testing.T) {
	env := newTestEnv(t)
	env.srv.RecordSystemEvent("startup", auditlog.StatusSuccess,
		"MiniHomeMusic 已启动（vtest-version，监听 127.0.0.1:8090）",
		map[string]any{
			"version":     "test-version",
			"addr":        "127.0.0.1:8090",
			"web":         "http://localhost:8090",
			"config_path": env.cfgPath,
			"music_path":  env.musicDir,
		})
	env.srv.RecordSystemEvent("shutdown", auditlog.StatusInfo, "MiniHomeMusic 已停止",
		map[string]any{"version": "test-version"})

	result := fetchAudit(t, env, "type=system&q=启动")
	if result.Total != 1 {
		t.Fatalf("startup audit result = %+v", result)
	}
	startup := result.Entries[0]
	if startup.Action != "startup" || startup.Status != auditlog.StatusSuccess ||
		!strings.Contains(startup.Message, "已启动") ||
		startup.Meta["version"] != "test-version" ||
		startup.Meta["addr"] != "127.0.0.1:8090" ||
		startup.Meta["web"] != "http://localhost:8090" {
		t.Fatalf("startup audit entry = %+v", startup)
	}
	shutdown := fetchAudit(t, env, "type=system&q=已停止")
	if shutdown.Total != 1 || shutdown.Entries[0].Action != "shutdown" || shutdown.Entries[0].Status != auditlog.StatusInfo {
		t.Fatalf("shutdown audit result = %+v", shutdown)
	}
}

func TestOnboardingDismissPersistsPromptSeen(t *testing.T) {
	env := newTestEnv(t)
	bootstrap := decodeBody[struct {
		BindingPromptSeen bool `json:"binding_prompt_seen"`
	}](t, env.request(http.MethodGet, "/api/bootstrap", nil))
	if bootstrap.BindingPromptSeen {
		t.Fatal("binding_prompt_seen should start false")
	}

	unauthorized := env.doRequest(http.MethodPost, "/api/onboarding/dismiss", nil, requestOptions{noAuth: true, noCSRF: true})
	env.expectStatus(unauthorized, http.StatusUnauthorized)

	dismiss := env.request(http.MethodPost, "/api/onboarding/dismiss", nil)
	env.expectStatus(dismiss, http.StatusOK)
	payload := decodeBody[struct {
		OK                bool `json:"ok"`
		BindingPromptSeen bool `json:"binding_prompt_seen"`
	}](t, dismiss)
	if !payload.OK || !payload.BindingPromptSeen {
		t.Fatalf("dismiss payload = %+v", payload)
	}

	bootstrap = decodeBody[struct {
		BindingPromptSeen bool `json:"binding_prompt_seen"`
	}](t, env.request(http.MethodGet, "/api/bootstrap", nil))
	if !bootstrap.BindingPromptSeen {
		t.Fatal("binding_prompt_seen should be true after dismiss")
	}
	if !env.store.Get().BindingPromptSeen {
		t.Fatal("store should persist BindingPromptSeen")
	}
	reloaded, err := config.Load(env.cfgPath)
	if err != nil {
		t.Fatalf("reload config: %v", err)
	}
	if !reloaded.Get().BindingPromptSeen {
		t.Fatal("binding_prompt_seen was not persisted to setting.json")
	}
	entries := fetchAudit(t, env, "type=system&q=绑定")
	if entries.Total != 1 || entries.Entries[0].Action != "onboarding_dismiss" {
		t.Fatalf("onboarding dismiss audit = %+v", entries)
	}
}

func TestLegacyConfigSkipsBindingPrompt(t *testing.T) {
	dir := t.TempDir()
	path := dir + "/setting.json"
	if err := os.WriteFile(path, []byte(`{"web_username":"admin","web_password_hash":"hash","music_path":"`+dir+`/music"}`), 0o600); err != nil {
		t.Fatal(err)
	}
	store, err := config.Load(path)
	if err != nil {
		t.Fatalf("config.Load: %v", err)
	}
	if !store.Get().BindingPromptSeen {
		t.Fatal("legacy config should mark BindingPromptSeen to avoid re-prompting after upgrade")
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(raw), `"binding_prompt_seen": true`) {
		t.Fatalf("migrated config missing binding_prompt_seen: %s", raw)
	}
}

func TestAuditIntegrationQRAndDeviceEvents(t *testing.T) {
	env := newTestEnv(t)
	fake := &fakeDeviceService{
		configured: true,
		devices: []model.Device{{
			DID: "did-1", DeviceID: "dev-1", Hardware: "OH2", Name: "测试音箱", Online: true,
		}},
		qrStatus: speaker.QRStatus{Status: "authenticated", Message: "扫码成功"},
	}
	env.srv.setDeviceService(fake)

	qrResp := env.request(http.MethodGet, "/api/xiaomi/qr/status?id=qr-1", nil)
	env.expectStatus(qrResp, http.StatusOK)
	// Repeated polling must not duplicate the terminal QR audit entry.
	qrResp = env.request(http.MethodGet, "/api/xiaomi/qr/status?id=qr-1", nil)
	env.expectStatus(qrResp, http.StatusOK)

	refresh := env.request(http.MethodPost, "/api/devices/refresh", nil)
	env.expectStatus(refresh, http.StatusOK)

	result := fetchAudit(t, env, "type=settings&limit=100")
	qrEntries := 0
	for _, entry := range result.Entries {
		if entry.Action == "xiaomi_qr_login" {
			qrEntries++
			if entry.Status != auditlog.StatusSuccess || !strings.Contains(entry.Message, "扫码登录成功") {
				t.Fatalf("qr login entry = %+v", entry)
			}
		}
	}
	if qrEntries != 1 {
		t.Fatalf("qr login audit entries = %d, want 1; entries = %+v", qrEntries, result.Entries)
	}
	refreshEntry, found := findAudit(result.Entries, func(e auditlog.Entry) bool {
		return e.Action == "device_refresh" && e.Status == auditlog.StatusSuccess
	})
	if !found || !strings.Contains(refreshEntry.Message, "发现 1 台") {
		t.Fatalf("device refresh entry = %+v (found=%v)", refreshEntry, found)
	}
}
