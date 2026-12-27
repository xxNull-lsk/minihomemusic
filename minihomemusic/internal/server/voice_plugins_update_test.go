package server

import (
	"encoding/json"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"

	"minihomemusic/internal/config"
	"minihomemusic/internal/voiceplugins"
)

func TestVoicePluginUpdateSettingsAndAPI(t *testing.T) {
	env := newTestEnv(t)

	initial := env.request(http.MethodGet, "/api/settings", nil)
	env.expectStatus(initial, http.StatusOK)
	if !decodeBody[settingsResponse](t, initial).Settings.VoicePluginAutoUpgrade {
		t.Fatal("voice_plugin_auto_upgrade should default to true")
	}

	const oldScript = `module.exports = {
  name: "米家语音控制",
  version: "0.9.0",
  commands: [{ id: "old", match: "旧指令", handler() { return "old"; } }]
};`
	enabled := true
	if _, err := env.srv.voicePlugins.Save(voiceplugins.BuiltinMijiaID, "mijia.js", oldScript, &enabled); err != nil {
		t.Fatalf("save old builtin: %v", err)
	}
	if _, err := env.srv.voicePlugins.SetVariables(voiceplugins.BuiltinMijiaID, map[string]string{"aliases": `{"did":"灯"}`}); err != nil {
		t.Fatalf("set builtin variables: %v", err)
	}

	listResp := env.request(http.MethodGet, "/api/voice/plugins", nil)
	env.expectStatus(listResp, http.StatusOK)
	list := decodeBody[struct {
		Plugins []voiceplugins.PluginInfo `json:"plugins"`
	}](t, listResp)
	var mijia *voiceplugins.PluginInfo
	for i := range list.Plugins {
		if list.Plugins[i].ID == voiceplugins.BuiltinMijiaID {
			mijia = &list.Plugins[i]
		}
	}
	if mijia == nil || !mijia.Builtin || mijia.Version != "0.9.0" || !mijia.UpdateAvailable ||
		mijia.LatestVersion == "" || mijia.BuiltinVersion != mijia.LatestVersion {
		t.Fatalf("outdated builtin in list = %+v", mijia)
	}
	latestVersion := mijia.BuiltinVersion

	upgradeResp := env.request(http.MethodPost, "/api/voice/plugins/upgrade", map[string]any{"id": voiceplugins.BuiltinMijiaID})
	env.expectStatus(upgradeResp, http.StatusOK)
	upgraded := decodeBody[struct {
		Plugin voiceplugins.PluginInfo `json:"plugin"`
	}](t, upgradeResp).Plugin
	if upgraded.Version != latestVersion || upgraded.UpdateAvailable || !upgraded.Enabled ||
		upgraded.VariableValues["aliases"] != `{"did":"灯"}` {
		t.Fatalf("upgraded builtin = %+v", upgraded)
	}

	// With auto upgrade disabled, a newer built-in stays pending and exposes an
	// update flag instead of being rewritten silently.
	disableResp := env.request(http.MethodPut, "/api/settings", map[string]any{"voice_plugin_auto_upgrade": false})
	env.expectStatus(disableResp, http.StatusOK)
	if decodeBody[settingsResponse](t, disableResp).Settings.VoicePluginAutoUpgrade {
		t.Fatal("voice_plugin_auto_upgrade should be saved as false")
	}
	if _, err := env.srv.voicePlugins.Save(voiceplugins.BuiltinMijiaID, "mijia.js", oldScript, &enabled); err != nil {
		t.Fatalf("save old builtin again: %v", err)
	}
	pending := env.srv.voicePlugins.List()
	foundPending := false
	for _, plugin := range pending {
		if plugin.ID == voiceplugins.BuiltinMijiaID {
			foundPending = plugin.Version == "0.9.0" && plugin.UpdateAvailable
		}
	}
	if !foundPending {
		t.Fatalf("builtin should remain outdated while auto upgrade is off: %+v", pending)
	}

	// Re-enabling auto upgrade applies the pending update immediately.
	enableResp := env.request(http.MethodPut, "/api/settings", map[string]any{"voice_plugin_auto_upgrade": true})
	env.expectStatus(enableResp, http.StatusOK)
	info, ok := env.srv.voicePlugins.Get(voiceplugins.BuiltinMijiaID)
	if !ok || info.Version != latestVersion || info.UpdateAvailable || !info.Enabled {
		t.Fatalf("builtin after enabling auto upgrade = %+v", info)
	}
}

func TestVoicePluginUserUpdateCheckAndUpgradeAPI(t *testing.T) {
	env := newTestEnv(t)
	var pluginV2Script string
	var fixture *httptest.Server
	fixture = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/latest.json":
			w.Header().Set("Content-Type", "application/json")
			_, _ = fmt.Fprint(w, `{"version":"1.2.0","url":"/plugin.js","file_name":"user-plugin-v2.js","notes":"修复问题"}`)
		case "/plugin.js":
			_, _ = io.WriteString(w, pluginV2Script)
		default:
			http.NotFound(w, r)
		}
	}))
	defer fixture.Close()

	checkURL := fixture.URL + "/latest.json"
	pluginV2Script = fmt.Sprintf(`module.exports = {
  name: "用户插件 v2",
  version: "1.2.0",
  update_check_url: %q,
  commands: [{ id: "hello", match: "你好", handler() { return "你好 v2"; } }]
};`, checkURL)
	v1Script := fmt.Sprintf(`module.exports = {
  name: "用户插件",
  version: "1.0.0",
  update_check_url: %q,
  commands: [{ id: "hello", match: "你好", handler() { return "你好"; } }]
};`, checkURL)
	saveResp := env.request(http.MethodPost, "/api/voice/plugins/save", map[string]any{
		"file_name": "user-plugin.js",
		"script":    v1Script,
	})
	env.expectStatus(saveResp, http.StatusOK)
	saved := decodeBody[struct {
		Plugin voiceplugins.PluginInfo `json:"plugin"`
	}](t, saveResp).Plugin
	if saved.ID == "" || saved.UpdateCheckURL != checkURL || saved.Builtin {
		t.Fatalf("saved user plugin = %+v", saved)
	}

	checkResp := env.request(http.MethodPost, "/api/voice/plugins/check-update", map[string]any{"id": saved.ID})
	env.expectStatus(checkResp, http.StatusOK)
	check := decodeBody[voiceplugins.UpdateCheckResult](t, checkResp)
	if !check.UpdateAvailable || check.CurrentVersion != "1.0.0" || check.LatestVersion != "1.2.0" ||
		check.Notes != "修复问题" {
		t.Fatalf("check-update result = %+v", check)
	}

	upgradeResp := env.request(http.MethodPost, "/api/voice/plugins/upgrade", map[string]any{"id": saved.ID})
	env.expectStatus(upgradeResp, http.StatusOK)
	upgraded := decodeBody[struct {
		Plugin voiceplugins.PluginInfo `json:"plugin"`
	}](t, upgradeResp).Plugin
	if upgraded.Version != "1.2.0" || upgraded.Name != "用户插件 v2" || upgraded.FileName != "user-plugin-v2.js" ||
		upgraded.UpdateCheckURL != checkURL || !upgraded.Enabled {
		t.Fatalf("upgraded user plugin = %+v", upgraded)
	}

	checkAgainResp := env.request(http.MethodPost, "/api/voice/plugins/check-update", map[string]any{"id": saved.ID})
	env.expectStatus(checkAgainResp, http.StatusOK)
	if decodeBody[voiceplugins.UpdateCheckResult](t, checkAgainResp).UpdateAvailable {
		t.Fatal("updated plugin should report no newer version")
	}

	noURL := env.request(http.MethodPost, "/api/voice/plugins/check-update", map[string]any{"id": saved.ID + "-missing"})
	env.expectStatus(noURL, http.StatusNotFound)

	// An external update_check_url in the save payload is ignored; only the
	// script-declared field controls update checks.
	plainResp := env.request(http.MethodPost, "/api/voice/plugins/save", map[string]any{
		"file_name":        "plain.js",
		"script":           `module.exports = { name: "普通插件", version: "1.0.0", commands: [{ id: "x", match: "指令", handler() { return "x"; } }] };`,
		"update_check_url": checkURL,
	})
	env.expectStatus(plainResp, http.StatusOK)
	plain := decodeBody[struct {
		Plugin voiceplugins.PluginInfo `json:"plugin"`
	}](t, plainResp).Plugin
	if plain.UpdateCheckURL != "" {
		t.Fatalf("external update_check_url should be ignored: %+v", plain)
	}
	missingURLCheck := env.request(http.MethodPost, "/api/voice/plugins/check-update", map[string]any{"id": plain.ID})
	env.expectStatus(missingURLCheck, http.StatusBadRequest)
	if !strings.Contains(string(missingURLCheck.Body), "update_check_url") {
		t.Fatalf("missing URL check body = %s", missingURLCheck.Body)
	}
	invalidURL := env.request(http.MethodPost, "/api/voice/plugins/save", map[string]any{
		"id":        plain.ID,
		"file_name": "plain.js",
		"script":    `module.exports = { name: "普通插件", version: "1.0.0", update_check_url: "ftp://example.com/plugin.js", commands: [{ id: "x", match: "指令", handler() { return "x"; } }] };`,
	})
	env.expectStatus(invalidURL, http.StatusBadRequest)
	if !strings.Contains(string(invalidURL.Body), "update_check_url") {
		t.Fatalf("invalid URL body = %s", invalidURL.Body)
	}
}

func TestVoicePluginAutoUpgradeOnStartup(t *testing.T) {
	allowTempMusicDirs(t)
	dir := t.TempDir()
	cfgPath := filepath.Join(dir, "conf", "setting.json")
	store, err := config.Load(cfgPath)
	if err != nil {
		t.Fatalf("config.Load: %v", err)
	}
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))

	first, err := New(store, "test", logger)
	if err != nil {
		t.Fatalf("New first: %v", err)
	}
	const oldScript = `module.exports = {
  name: "米家语音控制",
  version: "0.9.0",
  commands: [{ id: "old", match: "旧指令", handler() { return "old"; } }]
};`
	enabled := true
	if _, err := first.voicePlugins.Save(voiceplugins.BuiltinMijiaID, "mijia.js", oldScript, &enabled); err != nil {
		t.Fatalf("save old builtin: %v", err)
	}
	if _, err := first.voicePlugins.SetVariables(voiceplugins.BuiltinMijiaID, map[string]string{"aliases": `{"did":"灯"}`}); err != nil {
		t.Fatalf("set variables: %v", err)
	}
	latestVersion := voiceplugins.PluginInfo{}
	if info, ok := first.voicePlugins.Get(voiceplugins.BuiltinMijiaID); ok {
		latestVersion = info
	}

	// Default setting is auto upgrade enabled: a fresh server start upgrades it.
	second, err := New(store, "test", logger)
	if err != nil {
		t.Fatalf("New second: %v", err)
	}
	info, ok := second.voicePlugins.Get(voiceplugins.BuiltinMijiaID)
	if !ok || info.Version != latestVersion.BuiltinVersion || info.UpdateAvailable || !info.Enabled ||
		info.VariableValues["aliases"] != `{"did":"灯"}` {
		t.Fatalf("startup auto-upgraded builtin = %+v", info)
	}

	// With auto upgrade disabled, startup leaves the older installed version.
	if _, err := store.Update(func(c *config.Config) error {
		c.VoicePluginAutoUpgrade = false
		return nil
	}); err != nil {
		t.Fatalf("disable auto upgrade: %v", err)
	}
	if _, err := second.voicePlugins.Save(voiceplugins.BuiltinMijiaID, "mijia.js", oldScript, &enabled); err != nil {
		t.Fatalf("save old builtin again: %v", err)
	}
	third, err := New(store, "test", logger)
	if err != nil {
		t.Fatalf("New third: %v", err)
	}
	info, ok = third.voicePlugins.Get(voiceplugins.BuiltinMijiaID)
	if !ok || info.Version != "0.9.0" || !info.UpdateAvailable {
		t.Fatalf("startup without auto upgrade = %+v", info)
	}
	// Verify config JSON still records the new field explicitly.
	raw, err := json.Marshal(store.Get())
	if err != nil || !strings.Contains(string(raw), `"voice_plugin_auto_upgrade":false`) {
		t.Fatalf("config JSON = %s, %v", raw, err)
	}
}

func TestVoicePluginRestoreBuiltinAPI(t *testing.T) {
	env := newTestEnv(t)
	if err := env.srv.voicePlugins.Remove(voiceplugins.BuiltinHomeAssistantID); err != nil {
		t.Fatalf("remove HA builtin: %v", err)
	}
	if err := env.srv.voicePlugins.Remove(voiceplugins.BuiltinMijiaID); err != nil {
		t.Fatalf("remove Mijia builtin: %v", err)
	}

	listResp := env.request(http.MethodGet, "/api/voice/plugins", nil)
	env.expectStatus(listResp, http.StatusOK)
	list := decodeBody[struct {
		Plugins         []voiceplugins.PluginInfo        `json:"plugins"`
		MissingBuiltins []voiceplugins.BuiltinPluginInfo `json:"missing_builtins"`
	}](t, listResp)
	if len(list.Plugins) != 1 || len(list.MissingBuiltins) != 2 ||
		list.MissingBuiltins[0].ID != voiceplugins.BuiltinHomeAssistantID ||
		list.MissingBuiltins[1].ID != voiceplugins.BuiltinMijiaID {
		t.Fatalf("list after removals = %+v", list)
	}

	restoreOne := env.request(http.MethodPost, "/api/voice/plugins/restore-builtin", map[string]any{
		"id": voiceplugins.BuiltinMijiaID,
	})
	env.expectStatus(restoreOne, http.StatusOK)
	restored := decodeBody[struct {
		Plugin voiceplugins.PluginInfo `json:"plugin"`
	}](t, restoreOne).Plugin
	if restored.ID != voiceplugins.BuiltinMijiaID || !restored.Builtin || restored.Enabled ||
		restored.Version == "" {
		t.Fatalf("restored builtin = %+v", restored)
	}

	restoreAll := env.request(http.MethodPost, "/api/voice/plugins/restore-builtin", map[string]any{})
	env.expectStatus(restoreAll, http.StatusOK)
	restoredAll := decodeBody[struct {
		Plugins []voiceplugins.PluginInfo `json:"plugins"`
	}](t, restoreAll)
	if len(restoredAll.Plugins) != 1 || restoredAll.Plugins[0].ID != voiceplugins.BuiltinHomeAssistantID {
		t.Fatalf("restore all plugins = %+v", restoredAll)
	}

	listAgain := env.request(http.MethodGet, "/api/voice/plugins", nil)
	env.expectStatus(listAgain, http.StatusOK)
	after := decodeBody[struct {
		Plugins         []voiceplugins.PluginInfo        `json:"plugins"`
		MissingBuiltins []voiceplugins.BuiltinPluginInfo `json:"missing_builtins"`
	}](t, listAgain)
	if len(after.MissingBuiltins) != 0 || len(after.Plugins) != 3 ||
		after.Plugins[0].ID != voiceplugins.BuiltinHomeAssistantID ||
		after.Plugins[1].ID != voiceplugins.BuiltinNexhomeID ||
		after.Plugins[2].ID != voiceplugins.BuiltinMijiaID {
		t.Fatalf("list after restoring all = %+v", after)
	}

	invalid := env.request(http.MethodPost, "/api/voice/plugins/restore-builtin", map[string]any{"id": "vp-user"})
	env.expectStatus(invalid, http.StatusBadRequest)
	if !strings.Contains(string(invalid.Body), "不是内置语音插件") {
		t.Fatalf("invalid restore body = %s", invalid.Body)
	}
}
