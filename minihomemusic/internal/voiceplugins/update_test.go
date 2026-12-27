package voiceplugins

import (
	"context"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
)

func TestBuiltinPluginVersionsMatchEmbeddedMetadata(t *testing.T) {
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	for _, builtin := range builtinPlugins() {
		if builtin.Version == "" {
			t.Fatalf("builtin %s has empty extracted version", builtin.ID)
		}
		rt, err := compilePluginRuntime(builtin.ID, builtin.FileName, builtin.Script, logger, nil)
		if err != nil {
			t.Fatalf("compile builtin %s: %v", builtin.ID, err)
		}
		if rt.meta.Version != builtin.Version {
			t.Fatalf("builtin %s extracted version = %q, meta version = %q", builtin.ID, builtin.Version, rt.meta.Version)
		}
	}
}

func TestBuiltinPluginAutoAndManualUpgradePreservesState(t *testing.T) {
	dir := t.TempDir()
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	m, err := New(dir, "", logger)
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	latestBuiltin, _ := builtinByID(BuiltinMijiaID)
	if latestBuiltin.Version == "" {
		t.Fatal("missing bundled mijia version")
	}
	const oldScript = `module.exports = {
  name: "米家语音控制",
  version: "0.9.0",
  commands: [{ id: "old", match: "旧指令", handler() { return "old"; } }]
};`
	enabled := true
	if _, err := m.Save(BuiltinMijiaID, "mijia.js", oldScript, &enabled); err != nil {
		t.Fatalf("save old builtin: %v", err)
	}
	if _, err := m.SetVariables(BuiltinMijiaID, map[string]string{"aliases": `{"did":"客厅灯"}`}); err != nil {
		t.Fatalf("set variables: %v", err)
	}
	info, ok := m.Get(BuiltinMijiaID)
	if !ok || !info.Builtin || info.BuiltinVersion != latestBuiltin.Version ||
		info.Version != "0.9.0" || !info.UpdateAvailable || info.LatestVersion != latestBuiltin.Version {
		t.Fatalf("outdated builtin info = %+v", info)
	}

	upgraded := m.AutoUpgradeBuiltins()
	if len(upgraded) != 1 || upgraded[0].ID != BuiltinMijiaID || upgraded[0].Version != latestBuiltin.Version {
		t.Fatalf("AutoUpgradeBuiltins = %+v", upgraded)
	}
	info, _ = m.Get(BuiltinMijiaID)
	if !info.Enabled || info.Version != latestBuiltin.Version || info.UpdateAvailable ||
		info.VariableValues["aliases"] != `{"did":"客厅灯"}` || info.Script != latestBuiltin.Script {
		t.Fatalf("upgraded builtin info = %+v", info)
	}
	if again := m.AutoUpgradeBuiltins(); len(again) != 0 {
		t.Fatalf("second AutoUpgradeBuiltins = %+v", again)
	}

	// Simulate an older install again and verify manual upgrade.
	if _, err := m.Save(BuiltinMijiaID, "mijia.js", oldScript, &enabled); err != nil {
		t.Fatalf("save old builtin again: %v", err)
	}
	manual, err := m.Upgrade(context.Background(), BuiltinMijiaID)
	if err != nil || manual.Version != latestBuiltin.Version || !manual.Enabled ||
		manual.VariableValues["aliases"] != `{"did":"客厅灯"}` {
		t.Fatalf("manual builtin Upgrade = %+v, %v", manual, err)
	}
	if _, err := m.Upgrade(context.Background(), BuiltinMijiaID); !errors.Is(err, ErrNoUpdateAvailable) {
		t.Fatalf("second builtin Upgrade err = %v", err)
	}

	// Persisted state survives reload without duplicate seeding.
	reloaded, err := New(dir, "", logger)
	if err != nil {
		t.Fatalf("reload New: %v", err)
	}
	reloadedInfo, ok := reloaded.Get(BuiltinMijiaID)
	if !ok || reloadedInfo.Version != latestBuiltin.Version || !reloadedInfo.Enabled ||
		reloadedInfo.VariableValues["aliases"] != `{"did":"客厅灯"}` {
		t.Fatalf("reloaded builtin = %+v", reloadedInfo)
	}
	rawScript, err := os.ReadFile(reloaded.scriptPath(BuiltinMijiaID))
	if err != nil || string(rawScript) != latestBuiltin.Script {
		t.Fatalf("reloaded builtin script mismatch: %v", err)
	}
}

func TestUserPluginUpdateCheckAndUpgrade(t *testing.T) {
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	m, err := New(t.TempDir(), "", logger)
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	var v2Script, directV2Script string
	var fixture *httptest.Server
	fixture = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/manifest.json":
			w.Header().Set("Content-Type", "application/json")
			_, _ = fmt.Fprintf(w, `{"version":"1.2.0","url":"/scripts/plugin-v2.js","file_name":"my-plugin-v2.js","notes":"更新说明"}`)
		case "/scripts/plugin-v2.js":
			_, _ = io.WriteString(w, v2Script)
		case "/direct.js":
			_, _ = io.WriteString(w, directV2Script)
		default:
			http.NotFound(w, r)
		}
	}))
	defer fixture.Close()

	checkURL := fixture.URL + "/manifest.json"
	directURL := fixture.URL + "/direct.js"
	v2Script = fmt.Sprintf(`module.exports = {
  name: "测试插件 v2",
  version: "1.2.0",
  updateCheckUrl: %q,
  commands: [{ id: "new", match: "新指令", handler() { return "new result"; } }]
};`, checkURL)
	directV2Script = fmt.Sprintf(`module.exports = {
  name: "直接脚本插件",
  version: "2.0.0",
  updateCheckUrl: %q,
  commands: [{ id: "direct", match: "直接指令", handler() { return "direct"; } }]
};`, directURL)

	disabled := false
	info, err := m.Save("", "my-plugin.js", fmt.Sprintf(`module.exports = {
  name: "测试插件",
  version: "1.0.0",
  updateCheckUrl: %q,
  commands: [{ id: "old", match: "旧指令", handler() { return "old result"; } }]
};`, checkURL), &disabled)
	if err != nil {
		t.Fatalf("Save: %v", err)
	}
	if info.UpdateCheckURL != checkURL || info.Builtin || info.UpdateAvailable {
		t.Fatalf("saved plugin info = %+v", info)
	}
	if rawIndex, err := os.ReadFile(m.indexPath); err != nil ||
		strings.Contains(string(rawIndex), "update_check_url") ||
		strings.Contains(string(rawIndex), "updateCheckUrl") {
		t.Fatalf("index should not persist update check URL: %s, %v", rawIndex, err)
	}
	if _, err := m.SetVariables(info.ID, map[string]string{"endpoint": "http://local"}); err != nil {
		t.Fatalf("SetVariables: %v", err)
	}

	check, err := m.CheckUpdate(context.Background(), info.ID)
	if err != nil {
		t.Fatalf("CheckUpdate: %v", err)
	}
	if !check.UpdateAvailable || check.CurrentVersion != "1.0.0" || check.LatestVersion != "1.2.0" ||
		check.Notes != "更新说明" {
		t.Fatalf("check result = %+v", check)
	}

	upgraded, err := m.Upgrade(context.Background(), info.ID)
	if err != nil {
		t.Fatalf("Upgrade: %v", err)
	}
	if upgraded.Version != "1.2.0" || upgraded.Name != "测试插件 v2" || upgraded.Enabled ||
		upgraded.FileName != "my-plugin-v2.js" || upgraded.UpdateCheckURL != checkURL ||
		upgraded.VariableValues["endpoint"] != "http://local" || upgraded.Script != v2Script ||
		!upgraded.InstalledAt.Equal(info.InstalledAt) {
		t.Fatalf("upgraded info = %+v", upgraded)
	}
	checkAgain, err := m.CheckUpdate(context.Background(), info.ID)
	if err != nil || checkAgain.UpdateAvailable || checkAgain.LatestVersion != "1.2.0" {
		t.Fatalf("CheckUpdate after upgrade = %+v, %v", checkAgain, err)
	}
	if _, err := m.Upgrade(context.Background(), info.ID); !errors.Is(err, ErrNoUpdateAvailable) {
		t.Fatalf("Upgrade after latest err = %v", err)
	}

	// Check URL pointing directly at a JS script is also supported.
	direct, err := m.Save("", "direct.js", fmt.Sprintf(`module.exports = {
  name: "直接脚本插件",
  version: "1.0.0",
  updateCheckUrl: %q,
  commands: [{ id: "direct", match: "直接指令", handler() { return "old"; } }]
};`, directURL), nil)
	if err != nil {
		t.Fatalf("Save direct: %v", err)
	}
	checkDirect, err := m.CheckUpdate(context.Background(), direct.ID)
	if err != nil || !checkDirect.UpdateAvailable || checkDirect.LatestVersion != "2.0.0" {
		t.Fatalf("direct CheckUpdate = %+v, %v", checkDirect, err)
	}
	upgradedDirect, err := m.Upgrade(context.Background(), direct.ID)
	if err != nil || upgradedDirect.Version != "2.0.0" || upgradedDirect.UpdateCheckURL != directURL {
		t.Fatalf("direct Upgrade = %+v, %v", upgradedDirect, err)
	}

	// updateCheckUrl is validated when the script is saved.
	if _, err := m.Save("", "bad.js", `module.exports = {
  name: "坏插件",
  version: "1.0.0",
  updateCheckUrl: "ftp://example.com/plugin.js",
  commands: [{ match: "x", handler() { return "x"; } }]
};`, nil); err == nil || !strings.Contains(err.Error(), "updateCheckUrl") {
		t.Fatalf("Save bad URL err = %v", err)
	}
	// Removing updateCheckUrl from the script disables update checks.
	cleared, err := m.Save(direct.ID, "", `module.exports = {
  name: "直接脚本插件",
  version: "2.1.0",
  commands: [{ id: "direct", match: "直接指令", handler() { return "direct"; } }]
};`, nil)
	if err != nil || cleared.UpdateCheckURL != "" {
		t.Fatalf("clear update URL = %+v, %v", cleared, err)
	}
	if _, err := m.CheckUpdate(context.Background(), direct.ID); !errors.Is(err, ErrUpdateCheckURLMissing) {
		t.Fatalf("CheckUpdate without URL err = %v", err)
	}
	if _, err := m.Upgrade(context.Background(), direct.ID); !errors.Is(err, ErrUpdateCheckURLMissing) {
		t.Fatalf("Upgrade without URL err = %v", err)
	}
}

func TestRestoreDeletedBuiltinPlugins(t *testing.T) {
	dir := t.TempDir()
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	m, err := New(dir, "", logger)
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	for _, id := range []string{BuiltinHomeAssistantID, BuiltinNexhomeID, BuiltinMijiaID} {
		if err := m.Remove(id); err != nil {
			t.Fatalf("Remove %s: %v", id, err)
		}
	}
	missing := m.MissingBuiltins()
	if len(missing) != 3 || missing[0].ID != BuiltinHomeAssistantID ||
		missing[1].ID != BuiltinNexhomeID || missing[2].ID != BuiltinMijiaID ||
		missing[0].Name == "" || missing[0].Version == "" || missing[0].Description == "" {
		t.Fatalf("MissingBuiltins = %+v", missing)
	}

	// Restore one builtin and verify it starts disabled with bundled script.
	restored, err := m.RestoreBuiltin(BuiltinNexhomeID)
	if err != nil {
		t.Fatalf("RestoreBuiltin: %v", err)
	}
	if restored.ID != BuiltinNexhomeID || restored.Enabled || !restored.Builtin ||
		restored.Version != "1.1.1" || restored.Error != "" {
		t.Fatalf("restored builtin = %+v", restored)
	}
	if _, err := os.Stat(m.scriptPath(BuiltinNexhomeID)); err != nil {
		t.Fatalf("restored script file: %v", err)
	}
	// Restoring an already installed builtin is idempotent.
	again, err := m.RestoreBuiltin(BuiltinNexhomeID)
	if err != nil || again.ID != BuiltinNexhomeID || again.Enabled {
		t.Fatalf("idempotent RestoreBuiltin = %+v, %v", again, err)
	}
	if _, err := m.RestoreBuiltin("not-builtin"); !errors.Is(err, ErrNotBuiltinPlugin) {
		t.Fatalf("RestoreBuiltin non-builtin err = %v", err)
	}

	// Restoring remaining builtins preserves bundled catalog order.
	restoredAll := m.RestoreMissingBuiltins()
	if len(restoredAll) != 2 {
		t.Fatalf("RestoreMissingBuiltins = %+v", restoredAll)
	}
	list := m.List()
	if len(list) != 3 || list[0].ID != BuiltinHomeAssistantID ||
		list[1].ID != BuiltinNexhomeID || list[2].ID != BuiltinMijiaID {
		t.Fatalf("list after restoring all = %+v", list)
	}
	if len(m.MissingBuiltins()) != 0 {
		t.Fatalf("missing builtins after restore = %+v", m.MissingBuiltins())
	}

	// Restored plugins persist across reload without duplicate seeding.
	reloaded, err := New(dir, "", logger)
	if err != nil {
		t.Fatalf("reload New: %v", err)
	}
	if list := reloaded.List(); len(list) != 3 || list[0].Enabled || list[1].Enabled || list[2].Enabled {
		t.Fatalf("reloaded after restore = %+v", list)
	}
}
