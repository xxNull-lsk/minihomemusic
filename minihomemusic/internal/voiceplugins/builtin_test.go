package voiceplugins

import (
	"context"
	"io"
	"log/slog"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestBuiltinPluginsSeededDisabled(t *testing.T) {
	dir := t.TempDir()
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	m, err := New(dir, "", logger)
	if err != nil {
		t.Fatalf("New: %v", err)
	}

	info, ok := m.Get(BuiltinHomeAssistantID)
	if !ok {
		t.Fatalf("builtin plugin %q was not seeded", BuiltinHomeAssistantID)
	}
	if info.Enabled || info.Name != "Home Assistant 语音控制" || info.Version != "1.3.1" ||
		info.FileName != "home-assistant.js" || info.Error != "" ||
		len(info.Commands) != 8 || len(info.Variables) != 8 ||
		len(info.ConfigActions) != 1 || info.ConfigActions[0] != "list_devices" {
		t.Fatalf("builtin plugin info = %+v", info)
	}

	nexhome, ok := m.Get(BuiltinNexhomeID)
	if !ok {
		t.Fatalf("builtin plugin %q was not seeded", BuiltinNexhomeID)
	}
	if nexhome.Enabled || nexhome.Name != "NEXHOME 语音控制" || nexhome.Version != "1.1.1" ||
		nexhome.FileName != "nexhome.js" || nexhome.Error != "" ||
		len(nexhome.Commands) != 13 || len(nexhome.Variables) != 8 ||
		len(nexhome.ConfigActions) != 1 || nexhome.ConfigActions[0] != "list_devices" {
		t.Fatalf("builtin NEXHOME plugin info = %+v", nexhome)
	}

	mijia, ok := m.Get(BuiltinMijiaID)
	if !ok {
		t.Fatalf("builtin plugin %q was not seeded", BuiltinMijiaID)
	}
	if mijia.Enabled || mijia.Name != "米家语音控制" || mijia.Version != "1.1.1" ||
		mijia.FileName != "mijia.js" || mijia.Error != "" ||
		len(mijia.Commands) != 13 || len(mijia.Variables) != 6 ||
		len(mijia.ConfigActions) != 1 || mijia.ConfigActions[0] != "list_devices" {
		t.Fatalf("builtin Mijia plugin info = %+v", mijia)
	}

	for _, id := range []string{BuiltinHomeAssistantID, BuiltinNexhomeID, BuiltinMijiaID} {
		scriptPath := filepath.Join(dir, id+".js")
		if st, err := os.Stat(scriptPath); err != nil || st.Mode().Perm() != 0o600 {
			t.Fatalf("builtin script %s stat = %v, %v", id, st, err)
		}
	}
	indexRaw, err := os.ReadFile(filepath.Join(dir, "voice_plugins.json"))
	if err != nil {
		t.Fatalf("read index: %v", err)
	}
	for _, id := range []string{BuiltinHomeAssistantID, BuiltinNexhomeID, BuiltinMijiaID} {
		if !strings.Contains(string(indexRaw), id) {
			t.Fatalf("index missing %q: %s", id, indexRaw)
		}
	}
	if !strings.Contains(string(indexRaw), `"seeded_builtins"`) {
		t.Fatalf("index missing seeded_builtins: %s", indexRaw)
	}

	// Disabled built-in plugins do not participate in voice matching.
	if res, err := m.Run(context.Background(), "打开客厅灯", DeviceInfo{}, RunOptions{}); err != nil || res.Matched {
		t.Fatalf("disabled builtin matched = %+v, %v", res, err)
	}

	// Reloading does not duplicate or re-enable the seeded plugins.
	reloaded, err := New(dir, "", logger)
	if err != nil {
		t.Fatalf("reload New: %v", err)
	}
	list := reloaded.List()
	if len(list) != 3 || list[0].ID != BuiltinHomeAssistantID || list[0].Enabled ||
		list[1].ID != BuiltinNexhomeID || list[1].Enabled ||
		list[2].ID != BuiltinMijiaID || list[2].Enabled {
		t.Fatalf("reloaded list = %+v", list)
	}

	// Enabling the Home Assistant plugin without a token reports its configuration hint.
	if _, err := reloaded.Toggle(BuiltinHomeAssistantID, true); err != nil {
		t.Fatalf("Toggle HA: %v", err)
	}
	res, err := reloaded.Run(context.Background(), "打开客厅灯", DeviceInfo{}, RunOptions{})
	if err != nil {
		t.Fatalf("Run HA: %v", err)
	}
	if !res.Matched || res.PluginID != BuiltinHomeAssistantID || !strings.Contains(res.Error, "长期访问令牌") {
		t.Fatalf("enabled HA builtin result = %+v", res)
	}

	// Removing the Home Assistant plugin is permanent; the NEXHOME plugin remains.
	if err := reloaded.Remove(BuiltinHomeAssistantID); err != nil {
		t.Fatalf("Remove HA: %v", err)
	}
	if list := reloaded.List(); len(list) != 2 || list[0].ID != BuiltinNexhomeID || list[1].ID != BuiltinMijiaID {
		t.Fatalf("list after HA remove = %+v", list)
	}

	// Enabling the NEXHOME plugin without gateway address reports its configuration hint.
	if _, err := reloaded.Toggle(BuiltinNexhomeID, true); err != nil {
		t.Fatalf("Toggle NEXHOME: %v", err)
	}
	res, err = reloaded.Run(context.Background(), "打开客厅灯", DeviceInfo{}, RunOptions{})
	if err != nil {
		t.Fatalf("Run NEXHOME: %v", err)
	}
	if !res.Matched || res.PluginID != BuiltinNexhomeID || !strings.Contains(res.Error, "NEXHOME 网关地址") {
		t.Fatalf("enabled NEXHOME builtin result = %+v", res)
	}

	// Enabling the Mijia plugin without the Mi Home host bridge reports a hint.
	if _, err := reloaded.Toggle(BuiltinMijiaID, true); err != nil {
		t.Fatalf("Toggle Mijia: %v", err)
	}
	res, err = reloaded.Run(context.Background(), "打开客厅灯", DeviceInfo{}, RunOptions{OnlyPluginID: BuiltinMijiaID})
	if err != nil {
		t.Fatalf("Run Mijia: %v", err)
	}
	if !res.Matched || res.PluginID != BuiltinMijiaID || res.Error == "" {
		t.Fatalf("enabled Mijia builtin result = %+v", res)
	}

	if err := reloaded.Remove(BuiltinNexhomeID); err != nil {
		t.Fatalf("Remove NEXHOME: %v", err)
	}
	if err := reloaded.Remove(BuiltinMijiaID); err != nil {
		t.Fatalf("Remove Mijia: %v", err)
	}
	if len(reloaded.List()) != 0 {
		t.Fatalf("plugins still listed after remove: %+v", reloaded.List())
	}
	again, err := New(dir, "", logger)
	if err != nil {
		t.Fatalf("New after remove: %v", err)
	}
	if len(again.List()) != 0 {
		t.Fatalf("removed builtins were re-seeded: %+v", again.List())
	}
}
