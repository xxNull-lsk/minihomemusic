package config

import (
	"encoding/json"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
	"time"
)

func TestDefaultPath(t *testing.T) {
	t.Setenv("MINIHOMEMUSIC_CONFIG", "")
	t.Setenv("MIMUSIC_CONFIG", "")
	if got := DefaultPath(); got != filepath.Join("conf", "setting.json") {
		t.Fatalf("DefaultPath() = %q", got)
	}
	t.Setenv("MIMUSIC_CONFIG", "  /tmp/custom-setting.json  ")
	if got := DefaultPath(); got != "/tmp/custom-setting.json" {
		t.Fatalf("DefaultPath() with legacy env = %q", got)
	}
	t.Setenv("MINIHOMEMUSIC_CONFIG", "  /tmp/new-setting.json  ")
	if got := DefaultPath(); got != "/tmp/new-setting.json" {
		t.Fatalf("DefaultPath() with new env = %q", got)
	}
	t.Setenv("MINIHOMEMUSIC_CONFIG", "")
	if got := DefaultPath(); got != "/tmp/custom-setting.json" {
		t.Fatalf("DefaultPath() legacy fallback = %q", got)
	}
}

func TestLoadCreatesAndNormalisesDefault(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "nested", "conf", "setting.json")
	store, err := Load(path)
	if err != nil {
		t.Fatalf("Load: %v", err)
	}
	abs, _ := filepath.Abs(path)
	if store.Path() != abs {
		t.Fatalf("Path() = %q, want %q", store.Path(), abs)
	}
	if store.Dir() != filepath.Dir(abs) {
		t.Fatalf("Dir() = %q", store.Dir())
	}
	cfg := store.Get()
	if cfg.Bind != DefaultBind || cfg.Port != DefaultPort {
		t.Fatalf("unexpected listen defaults: %+v", cfg)
	}
	if cfg.MusicPath != "./music" || cfg.OnlineSource != "netease" {
		t.Fatalf("unexpected media defaults: %+v", cfg)
	}
	if cfg.PluginListURL != DefaultPluginListURL {
		t.Fatalf("PluginListURL = %q", cfg.PluginListURL)
	}
	if cfg.UpgradeURL != DefaultUpgradeURL {
		t.Fatalf("UpgradeURL = %q, want %q", cfg.UpgradeURL, DefaultUpgradeURL)
	}
	wantExcludes := []string{"tmp", "cache", "@eaDir", ".git"}
	if !reflect.DeepEqual([]string(cfg.ExcludeDirs), wantExcludes) {
		t.Fatalf("ExcludeDirs = %v, want %v", cfg.ExcludeDirs, wantExcludes)
	}
	if !strings.HasPrefix(store.MusicDir(), "/") && !filepath.IsAbs(store.MusicDir()) {
		t.Fatalf("MusicDir() not absolute: %q", store.MusicDir())
	}

	info, err := os.Stat(path)
	if err != nil {
		t.Fatalf("config file not created: %v", err)
	}
	if info.Mode().Perm() != 0o600 {
		t.Fatalf("config permissions = %o, want 600", info.Mode().Perm())
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatalf("read config: %v", err)
	}
	var persisted map[string]any
	if err := json.Unmarshal(raw, &persisted); err != nil {
		t.Fatalf("config file is not JSON: %v", err)
	}
	if persisted["port"].(float64) != DefaultPort {
		t.Fatalf("persisted port = %v", persisted["port"])
	}

	// Get returns an isolated snapshot.
	cfg.ExcludeDirs[0] = "mutated"
	if got := store.Get().ExcludeDirs[0]; got == "mutated" {
		t.Fatal("Get() exposed the internal ExcludeDirs slice")
	}
}

func TestLoadLegacyImport(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "setting.json")
	legacy := `{
		"account": "  user@example.com  ",
		"password": "secret",
		"hostname": "http://192.168.1.10:8090///",
		"port": 0,
		"music_path": "  ",
		"mi_did": " did-primary , did-secondary ",
		"exclude_dirs": "tmp, cache ,tmp,, @eaDir\nfoo",
		"online_source": ""
	}`
	if err := os.WriteFile(path, []byte(legacy), 0o600); err != nil {
		t.Fatal(err)
	}
	store, err := Load(path)
	if err != nil {
		t.Fatalf("Load legacy: %v", err)
	}
	cfg := store.Get()
	if cfg.Account != "user@example.com" {
		t.Fatalf("Account = %q", cfg.Account)
	}
	if cfg.Password != "secret" {
		t.Fatalf("Password = %q", cfg.Password)
	}
	if cfg.Hostname != "http://192.168.1.10:8090" {
		t.Fatalf("Hostname = %q", cfg.Hostname)
	}
	if cfg.DeviceDID != "did-primary" {
		t.Fatalf("DeviceDID = %q, want did-primary", cfg.DeviceDID)
	}
	if cfg.Port != DefaultPort {
		t.Fatalf("Port = %d, want %d", cfg.Port, DefaultPort)
	}
	if cfg.MusicPath != "./music" {
		t.Fatalf("MusicPath = %q", cfg.MusicPath)
	}
	if cfg.OnlineSource != "netease" {
		t.Fatalf("OnlineSource = %q", cfg.OnlineSource)
	}
	wantExcludes := []string{"tmp", "cache", "@eaDir", "foo"}
	if !reflect.DeepEqual([]string(cfg.ExcludeDirs), wantExcludes) {
		t.Fatalf("ExcludeDirs = %v, want %v", cfg.ExcludeDirs, wantExcludes)
	}
	if cfg.LegacyMiDID != "" {
		t.Fatalf("LegacyMiDID should not be populated: %q", cfg.LegacyMiDID)
	}
	// Old configs are migrated on first load and the original file is kept as
	// setting.json.bak.
	backup, err := os.ReadFile(path + ".bak")
	if err != nil {
		t.Fatalf("read config backup: %v", err)
	}
	if string(backup) != legacy {
		t.Fatalf("config backup content mismatch")
	}
	migrated, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	var migratedFields map[string]any
	if err := json.Unmarshal(migrated, &migratedFields); err != nil {
		t.Fatalf("migrated config is not JSON: %v", err)
	}
	if migratedFields["upgrade_url"] != DefaultUpgradeURL {
		t.Fatalf("migrated upgrade_url = %v", migratedFields["upgrade_url"])
	}
	if migratedFields["device_did"] != "did-primary" {
		t.Fatalf("migrated device_did = %v", migratedFields["device_did"])
	}
	if _, exists := migratedFields["mi_did"]; exists {
		t.Fatalf("legacy mi_did was not removed after migration: %s", migrated)
	}
	info, err := os.Stat(path + ".bak")
	if err != nil {
		t.Fatal(err)
	}
	if info.Mode().Perm() != 0o600 {
		t.Fatalf("config backup permissions = %o, want 600", info.Mode().Perm())
	}
}

func TestLoadCurrentConfigDoesNotRewriteOrBackup(t *testing.T) {
	path := filepath.Join(t.TempDir(), "conf", "setting.json")
	if _, err := Load(path); err != nil {
		t.Fatalf("first Load: %v", err)
	}
	before, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := Load(path); err != nil {
		t.Fatalf("second Load: %v", err)
	}
	after, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if string(before) != string(after) {
		t.Fatalf("current config was rewritten on load")
	}
	if _, err := os.Stat(path + ".bak"); !os.IsNotExist(err) {
		t.Fatalf("current config unexpectedly created backup: %v", err)
	}
}

func TestLoadOldVersionWithoutUpgradeURLMigrates(t *testing.T) {
	path := filepath.Join(t.TempDir(), "setting.json")
	old := `{
		"port": 8091,
		"music_path": "/music",
		"playlist_start_mode": "first",
		"playlist_play_mode": "repeat_all",
		"web_username": "admin",
		"web_password_hash": "hash"
	}`
	if err := os.WriteFile(path, []byte(old), 0o600); err != nil {
		t.Fatal(err)
	}
	store, err := Load(path)
	if err != nil {
		t.Fatalf("Load old version: %v", err)
	}
	cfg := store.Get()
	if cfg.UpgradeURL != DefaultUpgradeURL || cfg.Port != 8091 || cfg.MusicPath != "/music" {
		t.Fatalf("unexpected migrated config: %+v", cfg)
	}
	if cfg.WebUsername != "admin" || cfg.WebPasswordHash != "hash" {
		t.Fatalf("web credentials were not preserved: %+v", cfg)
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	var fields map[string]any
	if err := json.Unmarshal(raw, &fields); err != nil {
		t.Fatal(err)
	}
	if fields["upgrade_url"] != DefaultUpgradeURL || fields["port"].(float64) != 8091 {
		t.Fatalf("migrated fields = %v", fields)
	}
	if _, err := os.Stat(path + ".bak"); err != nil {
		t.Fatalf("missing migration backup: %v", err)
	}
}

func TestLoadExplicitDeviceDIDWinsAndArrayExcludes(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "setting.json")
	raw := `{"device_did":"explicit","mi_did":"legacy","exclude_dirs":["a"," b ", "", "a"]}`
	if err := os.WriteFile(path, []byte(raw), 0o600); err != nil {
		t.Fatal(err)
	}
	store, err := Load(path)
	if err != nil {
		t.Fatalf("Load: %v", err)
	}
	cfg := store.Get()
	if cfg.DeviceDID != "explicit" {
		t.Fatalf("DeviceDID = %q, want explicit", cfg.DeviceDID)
	}
	if !reflect.DeepEqual([]string(cfg.ExcludeDirs), []string{"a", "b"}) {
		t.Fatalf("ExcludeDirs = %v", cfg.ExcludeDirs)
	}
}

func TestLoadInvalidJSON(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "setting.json")
	if err := os.WriteFile(path, []byte("{bad"), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := Load(path); err == nil {
		t.Fatal("expected error for invalid JSON")
	}
}

func TestCSVListJSON(t *testing.T) {
	cases := []struct {
		in   string
		want []string
	}{
		{`["a","b"]`, []string{"a", "b"}},
		{`"a, b,,c\n d"`, []string{"a", "b", "c", "d"}},
		{`null`, nil},
		{`""`, []string{}},
	}
	for _, tc := range cases {
		var got CSVList
		if err := json.Unmarshal([]byte(tc.in), &got); err != nil {
			t.Fatalf("Unmarshal(%s): %v", tc.in, err)
		}
		if !reflect.DeepEqual([]string(got), tc.want) {
			t.Fatalf("Unmarshal(%s) = %v, want %v", tc.in, got, tc.want)
		}
	}
	var nilList CSVList
	data, err := json.Marshal(nilList)
	if err != nil || string(data) != "[]" {
		t.Fatalf("nil CSVList Marshal = %s, %v", data, err)
	}
	listData, err := json.Marshal(CSVList{"x", "y"})
	if err != nil || string(listData) != `["x","y"]` {
		t.Fatalf("CSVList Marshal = %s, %v", listData, err)
	}
	var bad CSVList
	if err := json.Unmarshal([]byte(`123`), &bad); err == nil {
		t.Fatal("expected error unmarshalling number into CSVList")
	}
}

func TestUpdatePersistsValidatesAndRollsBack(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "conf", "setting.json")
	store, err := Load(path)
	if err != nil {
		t.Fatalf("Load: %v", err)
	}
	updated, err := store.Update(func(c *Config) error {
		c.Account = "  alice  "
		c.Password = "pw"
		c.Bind = "127.0.0.1"
		c.Port = 9001
		c.MusicPath = filepath.Join(dir, "music")
		c.Hostname = "https://music.example.com/"
		c.Proxy = "http://127.0.0.1:7890"
		c.UpgradeURL = "  https://updates.example.com/latest.json  "
		c.ExcludeDirs = CSVList{" tmp ", "tmp", "private"}
		c.OnlineSource = "netease"
		return nil
	})
	if err != nil {
		t.Fatalf("Update: %v", err)
	}
	if updated.Account != "alice" || updated.Port != 9001 || updated.Hostname != "https://music.example.com" ||
		updated.UpgradeURL != "https://updates.example.com/latest.json" {
		t.Fatalf("unexpected normalized update: %+v", updated)
	}
	if !reflect.DeepEqual([]string(updated.ExcludeDirs), []string{"tmp", "private"}) {
		t.Fatalf("ExcludeDirs = %v", updated.ExcludeDirs)
	}

	reloaded, err := Load(path)
	if err != nil {
		t.Fatalf("reload: %v", err)
	}
	got := reloaded.Get()
	if got.Account != "alice" || got.Password != "pw" || got.Bind != "127.0.0.1" ||
		got.Port != 9001 || got.MusicPath != filepath.Join(dir, "music") ||
		got.Hostname != "https://music.example.com" || got.Proxy != "http://127.0.0.1:7890" ||
		got.UpgradeURL != "https://updates.example.com/latest.json" {
		t.Fatalf("reloaded config mismatch: %+v", got)
	}

	// A mutation error leaves state and file untouched.
	before := store.Get()
	_, err = store.Update(func(c *Config) error {
		c.Port = 1234
		return os.ErrInvalid
	})
	if err == nil {
		t.Fatal("expected mutation error")
	}
	if !reflect.DeepEqual(store.Get(), before) {
		t.Fatalf("state changed after failed mutation: %+v", store.Get())
	}

	// Validation failure also leaves state untouched.
	_, err = store.Update(func(c *Config) error {
		c.Hostname = "music.local"
		return nil
	})
	if err == nil {
		t.Fatal("expected validation error for hostname without scheme")
	}
	if store.Get().Hostname != "https://music.example.com" {
		t.Fatalf("hostname changed after failed validation: %q", store.Get().Hostname)
	}
	_, err = store.Update(func(c *Config) error {
		c.Proxy = "localhost:7890"
		return nil
	})
	if err == nil {
		t.Fatal("expected validation error for proxy without scheme")
	}
	if store.Get().Proxy != "http://127.0.0.1:7890" {
		t.Fatalf("proxy changed after failed validation: %q", store.Get().Proxy)
	}
	_, err = store.Update(func(c *Config) error {
		c.UpgradeURL = "updates.example.com/latest.json"
		return nil
	})
	if err == nil {
		t.Fatal("expected validation error for upgrade URL without scheme")
	}
	if store.Get().UpgradeURL != "https://updates.example.com/latest.json" {
		t.Fatalf("upgrade URL changed after failed validation: %q", store.Get().UpgradeURL)
	}
	// Clearing the custom URL falls back to the default upgrade server.
	cleared, err := store.Update(func(c *Config) error {
		c.UpgradeURL = "   "
		return nil
	})
	if err != nil {
		t.Fatalf("clear upgrade URL: %v", err)
	}
	if cleared.UpgradeURL != DefaultUpgradeURL {
		t.Fatalf("cleared UpgradeURL = %q, want default", cleared.UpgradeURL)
	}
}

func TestOverrideDoesNotPersist(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "setting.json")
	store, err := Load(path)
	if err != nil {
		t.Fatalf("Load: %v", err)
	}
	before, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	store.Override(func(c *Config) {
		c.Bind = "127.0.0.1"
		c.Port = 8123
		c.MusicPath = filepath.Join(dir, "other")
	})
	cfg := store.Get()
	if cfg.Bind != "127.0.0.1" || cfg.Port != 8123 || cfg.MusicPath != filepath.Join(dir, "other") {
		t.Fatalf("override not applied: %+v", cfg)
	}
	after, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if string(before) != string(after) {
		t.Fatal("Override unexpectedly wrote the config file")
	}

	// Invalid values are normalised during Override.
	store.Override(func(c *Config) {
		c.Port = 70000
		c.Bind = " "
		c.Hostname = ""
	})
	cfg = store.Get()
	if cfg.Port != DefaultPort || cfg.Bind != DefaultBind {
		t.Fatalf("override normalisation failed: %+v", cfg)
	}
}

func TestValidate(t *testing.T) {
	if err := validate(Config{Port: 0}); err == nil {
		t.Fatal("expected port error")
	}
	if err := validate(Config{Port: 8080}); err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if err := validate(Config{Port: 8080, Hostname: "ftp://x"}); err == nil {
		t.Fatal("expected hostname scheme error")
	}
	if err := validate(Config{Port: 8080, Proxy: "127.0.0.1:7890"}); err == nil {
		t.Fatal("expected proxy format error")
	}
}

func TestParsePort(t *testing.T) {
	cases := []struct {
		in      string
		want    int
		wantErr bool
	}{
		{"", 0, false},
		{"   ", 0, false},
		{" 8090 ", 8090, false},
		{"1", 1, false},
		{"65535", 65535, false},
		{"0", 0, true},
		{"65536", 0, true},
		{"-1", 0, true},
		{"abc", 0, true},
	}
	for _, tc := range cases {
		got, err := ParsePort(tc.in)
		if tc.wantErr {
			if err == nil {
				t.Errorf("ParsePort(%q) expected error", tc.in)
			}
			continue
		}
		if err != nil || got != tc.want {
			t.Errorf("ParsePort(%q) = %d, %v; want %d, nil", tc.in, got, err, tc.want)
		}
	}
}

func TestAISelectConfigDefaultsAndValidation(t *testing.T) {
	store, err := Load(filepath.Join(t.TempDir(), "conf", "setting.json"))
	if err != nil {
		t.Fatal(err)
	}
	cfg := store.Get()
	if cfg.AISelectEnabled || cfg.AIAPIURL != "" || cfg.AIAPIKey != "" || cfg.AIModel != "" {
		t.Fatalf("unexpected AI defaults: %+v", cfg)
	}
	if _, err := store.Update(func(c *Config) error {
		c.AISelectEnabled = true
		return nil
	}); err == nil || !strings.Contains(err.Error(), "AI 接口地址") {
		t.Fatalf("missing URL error = %v", err)
	}
	if _, err := store.Update(func(c *Config) error {
		c.AISelectEnabled = true
		c.AIAPIURL = "ftp://bad"
		return nil
	}); err == nil || !strings.Contains(err.Error(), "AI 接口地址") {
		t.Fatalf("bad URL error = %v", err)
	}
	if _, err := store.Update(func(c *Config) error {
		c.AISelectEnabled = true
		c.AIAPIURL = "https://api.example.com/v1"
		return nil
	}); err == nil || !strings.Contains(err.Error(), "模型名称") {
		t.Fatalf("missing model error = %v", err)
	}
	updated, err := store.Update(func(c *Config) error {
		c.AISelectEnabled = true
		c.AIAPIURL = "https://api.example.com/v1/chat/completions"
		c.AIAPIKey = "secret-key"
		c.AIModel = "demo-model"
		return nil
	})
	if err != nil {
		t.Fatalf("valid AI update: %v", err)
	}
	if !updated.AISelectEnabled || updated.AIAPIURL != "https://api.example.com/v1/chat/completions" ||
		updated.AIAPIKey != "secret-key" || updated.AIModel != "demo-model" {
		t.Fatalf("updated AI config = %+v", updated)
	}
}

func TestParseClockTimesAndRecommendValidation(t *testing.T) {
	times, err := ParseClockTimes("8:00, 20:05，08:00 23:59")
	if err != nil {
		t.Fatalf("ParseClockTimes: %v", err)
	}
	want := []string{"08:00", "20:05", "23:59"}
	if !reflect.DeepEqual(times, want) {
		t.Fatalf("times = %v, want %v", times, want)
	}
	empty, err := ParseClockTimes("   ")
	if err != nil || !reflect.DeepEqual(empty, []string{"08:00"}) {
		t.Fatalf("empty ParseClockTimes = %v, %v", empty, err)
	}
	for _, bad := range []string{"24:00", "08:60", "08", "abc"} {
		if _, err := ParseClockTimes(bad); err == nil {
			t.Errorf("ParseClockTimes(%q) expected error", bad)
		}
	}
	store, err := Load(filepath.Join(t.TempDir(), "conf", "setting.json"))
	if err != nil {
		t.Fatal(err)
	}
	cfg := store.Get()
	if len(cfg.AIRecommendThemes) != 1 || cfg.AIRecommendThemes[0].ScheduleEnabled ||
		cfg.AIRecommendThemes[0].VoiceCommand != "刷新本地热门歌曲" ||
		cfg.AIRecommendThemes[0].MaxSongs != DefaultAIRecommendMaxSongs {
		t.Fatalf("unexpected recommend defaults: %+v", cfg.AIRecommendThemes)
	}
	if _, err := store.Update(func(c *Config) error {
		c.AIRecommendThemes = []AIRecommendTheme{{
			ID: "a", Name: "轻音乐", Directory: "轻音乐", ScheduleTime: "08:00",
			VoiceCommand: "刷新轻音乐", Count: 8, ScheduleEnabled: true,
		}}
		return nil
	}); err == nil || !strings.Contains(err.Error(), "AI 接口地址") {
		t.Fatalf("missing URL error = %v", err)
	}
	if _, err := store.Update(func(c *Config) error {
		c.AIAPIURL = "https://api.example.com/v1"
		c.AIModel = "model"
		c.AIRecommendThemes = []AIRecommendTheme{{
			ID: "a", Name: "轻音乐", Directory: "轻音乐", ScheduleTime: "25:99",
			VoiceCommand: "刷新轻音乐", Count: 8, ScheduleEnabled: true,
		}}
		return nil
	}); err == nil || !strings.Contains(err.Error(), "定时时间格式错误") {
		t.Fatalf("bad time error = %v", err)
	}
	updated, err := store.Update(func(c *Config) error {
		c.AIAPIURL = "https://api.example.com/v1"
		c.AIModel = "model"
		c.AIRecommendThemes = []AIRecommendTheme{{
			ID: "a", Name: "轻音乐", Keywords: " 钢琴, 放松 ", Directory: "轻音乐",
			ScheduleTime: "08:00,20:30", VoiceCommand: "刷新轻音乐", Count: 12, MaxSongs: 120, ScheduleEnabled: true,
		}}
		return nil
	})
	if err != nil {
		t.Fatalf("valid recommend update: %v", err)
	}
	got := updated.AIRecommendThemes[0]
	if !got.ScheduleEnabled || got.ScheduleTime != "08:00,20:30" || got.Keywords != "钢琴, 放松" || got.Count != 12 || got.MaxSongs != 120 {
		t.Fatalf("updated recommend theme = %+v", got)
	}
}

func TestAIRecommendThemeMigrationAndValidation(t *testing.T) {
	dir := t.TempDir()
	legacyPath := filepath.Join(dir, "legacy.json")
	if err := os.WriteFile(legacyPath, []byte(`{"ai_recommend_enabled":true,"ai_recommend_time":"09:30","ai_recommend_keywords":"旧偏好","ai_recommend_count":5}`), 0o600); err != nil {
		t.Fatal(err)
	}
	legacyStore, err := Load(legacyPath)
	if err != nil {
		t.Fatalf("Load legacy: %v", err)
	}
	themes := legacyStore.Get().AIRecommendThemes
	if len(themes) != 1 {
		t.Fatalf("migrated themes = %+v", themes)
	}
	if themes[0].Name != "热门歌曲" || themes[0].Keywords != "旧偏好" || themes[0].ScheduleTime != "09:30" ||
		themes[0].Count != 5 || themes[0].MaxSongs != DefaultAIRecommendMaxSongs ||
		themes[0].Directory != "热门歌曲" || themes[0].VoiceCommand != "刷新本地热门歌曲" ||
		!themes[0].ScheduleEnabled {
		t.Fatalf("migrated legacy theme = %+v", themes[0])
	}
	emptyPath := filepath.Join(dir, "empty.json")
	if err := os.WriteFile(emptyPath, []byte(`{"ai_recommend_themes":[]}`), 0o600); err != nil {
		t.Fatal(err)
	}
	emptyStore, err := Load(emptyPath)
	if err != nil {
		t.Fatal(err)
	}
	if len(emptyStore.Get().AIRecommendThemes) != 0 {
		t.Fatalf("explicit empty themes changed: %+v", emptyStore.Get().AIRecommendThemes)
	}

	store, err := Load(filepath.Join(dir, "setting.json"))
	if err != nil {
		t.Fatal(err)
	}
	updated, err := store.Update(func(c *Config) error {
		c.AIRecommendThemes = []AIRecommendTheme{{Name: "钢琴曲"}}
		return nil
	})
	if err != nil {
		t.Fatalf("normalise theme defaults: %v", err)
	}
	theme := updated.AIRecommendThemes[0]
	if theme.ID == "" || theme.Directory != "钢琴曲" || theme.VoiceCommand != "刷新本地钢琴曲" ||
		theme.ScheduleTime != "08:00" || theme.Count != 8 || theme.MaxSongs != DefaultAIRecommendMaxSongs {
		t.Fatalf("normalised theme = %+v", theme)
	}
	if _, err := store.Update(func(c *Config) error {
		c.AIRecommendThemes = []AIRecommendTheme{
			{Name: "A", Directory: "智能推荐/A", ScheduleTime: "08:00", VoiceCommand: "刷新A", Count: 3},
			{Name: "A", Directory: "智能推荐/B", ScheduleTime: "08:00", VoiceCommand: "刷新B", Count: 3},
		}
		return nil
	}); err == nil || !strings.Contains(err.Error(), "主题名称不能重复") {
		t.Fatalf("duplicate name error = %v", err)
	}
	if _, err := store.Update(func(c *Config) error {
		c.AIRecommendThemes = []AIRecommendTheme{
			{Name: "A", Directory: "智能推荐/同一个", ScheduleTime: "08:00", VoiceCommand: "刷新A", Count: 3},
			{Name: "B", Directory: "智能推荐/同一个", ScheduleTime: "08:00", VoiceCommand: "刷新B", Count: 3},
		}
		return nil
	}); err == nil || !strings.Contains(err.Error(), "下载目录不能重复") {
		t.Fatalf("duplicate dir error = %v", err)
	}
	if _, err := store.Update(func(c *Config) error {
		c.AIRecommendThemes = []AIRecommendTheme{
			{Name: "A", Directory: "智能推荐/A", ScheduleTime: "08:00", VoiceCommand: "刷新歌单", Count: 3},
			{Name: "B", Directory: "智能推荐/B", ScheduleTime: "08:00", VoiceCommand: "刷新歌单", Count: 3},
		}
		return nil
	}); err == nil || !strings.Contains(err.Error(), "语音唤醒命令不能重复") {
		t.Fatalf("duplicate voice error = %v", err)
	}
	if _, err := store.Update(func(c *Config) error {
		c.AIRecommendThemes = []AIRecommendTheme{
			{Name: "A", Directory: "../outside", ScheduleTime: "08:00", VoiceCommand: "刷新A", Count: 3},
		}
		return nil
	}); err == nil || !strings.Contains(err.Error(), "不能越出音乐目录") {
		t.Fatalf("traversal dir error = %v", err)
	}
	valid, err := store.Update(func(c *Config) error {
		c.AIAPIURL = "https://api.example.com/v1"
		c.AIModel = "m"
		c.AIRecommendThemes = []AIRecommendTheme{
			{ID: "light", Name: "轻音乐", Keywords: "钢琴, 放松", Directory: "智能推荐/轻音乐", ScheduleTime: "08:00,20:00", VoiceCommand: "刷新轻音乐", Count: 6, ScheduleEnabled: true},
			{ID: "piano", Name: "钢琴曲", Keywords: "古典", Directory: "智能推荐/钢琴曲", ScheduleTime: "09:30", VoiceCommand: "刷新钢琴曲", Count: 4, ScheduleEnabled: false},
		}
		return nil
	})
	if err != nil || len(valid.AIRecommendThemes) != 2 || !valid.AIRecommendThemes[0].ScheduleEnabled || valid.AIRecommendThemes[1].ScheduleEnabled {
		t.Fatalf("valid themes update = %+v, %v", valid.AIRecommendThemes, err)
	}
}

func TestThemeScheduleModesValidationAndMatching(t *testing.T) {
	store, err := Load(filepath.Join(t.TempDir(), "conf", "setting.json"))
	if err != nil {
		t.Fatal(err)
	}
	defaultTheme := store.Get().AIRecommendThemes[0]
	if defaultTheme.ScheduleMode != "daily" || defaultTheme.ScheduleWeekdays == nil || len(defaultTheme.ScheduleWeekdays) != 0 {
		t.Fatalf("default schedule fields = %+v", defaultTheme)
	}

	validWeekdays, err := store.Update(func(c *Config) error {
		c.AIRecommendThemes = []AIRecommendTheme{{
			ID: "week", Name: "轻音乐", Directory: "轻音乐", ScheduleTime: "08:00",
			ScheduleMode: "weekdays", ScheduleWeekdays: []int{5, 1, 3, 3},
			VoiceCommand: "刷新轻音乐", Count: 8, ScheduleEnabled: false,
		}}
		return nil
	})
	if err != nil {
		t.Fatalf("valid weekdays update: %v", err)
	}
	gotWeek := validWeekdays.AIRecommendThemes[0]
	if gotWeek.ScheduleMode != "weekdays" || !reflect.DeepEqual(gotWeek.ScheduleWeekdays, []int{1, 3, 5}) {
		t.Fatalf("normalised weekdays theme = %+v", gotWeek)
	}

	validInterval, err := store.Update(func(c *Config) error {
		c.AIRecommendThemes = []AIRecommendTheme{{
			ID: "every2", Name: "英文歌曲", Directory: "英文歌曲", ScheduleTime: "09:30",
			ScheduleMode: "interval", ScheduleIntervalDays: 2, ScheduleStartDate: "2026-12-20",
			VoiceCommand: "刷新英文歌曲", Count: 8, ScheduleEnabled: false,
		}}
		return nil
	})
	if err != nil {
		t.Fatalf("valid interval update: %v", err)
	}
	gotInterval := validInterval.AIRecommendThemes[0]
	if gotInterval.ScheduleMode != "interval" || gotInterval.ScheduleIntervalDays != 2 || gotInterval.ScheduleStartDate != "2026-12-20" {
		t.Fatalf("interval theme = %+v", gotInterval)
	}

	cases := []struct {
		name  string
		theme AIRecommendTheme
		want  string
	}{
		{"unknown mode", AIRecommendTheme{Name: "A", Directory: "A", ScheduleMode: "monthly", VoiceCommand: "刷新A", Count: 1}, "不支持的定时模式"},
		{"weekdays empty", AIRecommendTheme{Name: "A", Directory: "A", ScheduleMode: "weekdays", VoiceCommand: "刷新A", Count: 1}, "至少选择一个定时星期"},
		{"weekday range", AIRecommendTheme{Name: "A", Directory: "A", ScheduleMode: "weekdays", ScheduleWeekdays: []int{0}, VoiceCommand: "刷新A", Count: 1}, "定时星期无效"},
		{"interval zero", AIRecommendTheme{Name: "A", Directory: "A", ScheduleMode: "interval", ScheduleIntervalDays: 0, VoiceCommand: "刷新A", Count: 1}, "定时间隔天数"},
		{"interval too large", AIRecommendTheme{Name: "A", Directory: "A", ScheduleMode: "interval", ScheduleIntervalDays: 366, VoiceCommand: "刷新A", Count: 1}, "定时间隔天数"},
		{"start date invalid", AIRecommendTheme{Name: "A", Directory: "A", ScheduleMode: "interval", ScheduleIntervalDays: 2, ScheduleStartDate: "2026/12/20", VoiceCommand: "刷新A", Count: 1}, "定时开始日期"},
		{"max songs too large", AIRecommendTheme{Name: "A", Directory: "A", ScheduleMode: "daily", VoiceCommand: "刷新A", Count: 1, MaxSongs: MaxAIRecommendMaxSongsLimit + 1}, "最大歌曲数量"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			_, err := store.Update(func(c *Config) error {
				c.AIRecommendThemes = []AIRecommendTheme{tc.theme}
				return nil
			})
			if err == nil || !strings.Contains(err.Error(), tc.want) {
				t.Fatalf("error = %v, want contains %q", err, tc.want)
			}
		})
	}

	daily := AIRecommendTheme{ScheduleMode: "daily"}
	if !ScheduleDayMatches(daily, time.Date(2026, 12, 20, 8, 0, 0, 0, time.UTC)) {
		t.Fatal("daily schedule should match every day")
	}
	weekdays := AIRecommendTheme{ScheduleMode: "weekdays", ScheduleWeekdays: []int{1, 3, 5}}
	for _, tc := range []struct {
		day  int
		want bool
	}{
		{21, true},  // Monday
		{22, false}, // Tuesday
		{23, true},  // Wednesday
		{24, false}, // Thursday
		{25, true},  // Friday
		{26, false}, // Saturday
		{20, false}, // Sunday
	} {
		now := time.Date(2026, 12, tc.day, 8, 0, 0, 0, time.UTC)
		if got := ScheduleDayMatches(weekdays, now); got != tc.want {
			t.Errorf("weekdays on 2026-12-%d = %v, want %v", tc.day, got, tc.want)
		}
	}
	interval := AIRecommendTheme{ScheduleMode: "interval", ScheduleIntervalDays: 2, ScheduleStartDate: "2026-12-20"}
	for _, tc := range []struct {
		day  int
		want bool
	}{
		{18, false}, // before start
		{19, false},
		{20, true},
		{21, false},
		{22, true},
		{24, true},
	} {
		now := time.Date(2026, 12, tc.day, 9, 30, 0, 0, time.UTC)
		if got := ScheduleDayMatches(interval, now); got != tc.want {
			t.Errorf("interval on 2026-12-%d = %v, want %v", tc.day, got, tc.want)
		}
	}
	anchored := AIRecommendTheme{ScheduleMode: "interval", ScheduleIntervalDays: 3}
	if ScheduleDayMatches(anchored, time.Date(1970, 1, 2, 8, 0, 0, 0, time.UTC)) ||
		!ScheduleDayMatches(anchored, time.Date(1970, 1, 4, 8, 0, 0, 0, time.UTC)) {
		t.Fatal("interval without start date should anchor at 1970-01-01")
	}
}

func TestPlaylistPlaybackSettingsDefaultsAndValidation(t *testing.T) {
	store, err := Load(filepath.Join(t.TempDir(), "conf", "setting.json"))
	if err != nil {
		t.Fatal(err)
	}
	cfg := store.Get()
	if cfg.PlaylistStartMode != "random" || cfg.PlaylistPlayMode != "shuffle" {
		t.Fatalf("playlist playback defaults = start %q mode %q", cfg.PlaylistStartMode, cfg.PlaylistPlayMode)
	}
	updated, err := store.Update(func(c *Config) error {
		c.PlaylistStartMode = " FIRST "
		c.PlaylistPlayMode = "repeat_all"
		return nil
	})
	if err != nil {
		t.Fatalf("update playlist playback settings: %v", err)
	}
	if updated.PlaylistStartMode != "first" || updated.PlaylistPlayMode != "repeat_all" {
		t.Fatalf("normalised playlist playback settings = start %q mode %q", updated.PlaylistStartMode, updated.PlaylistPlayMode)
	}
	if _, err := store.Update(func(c *Config) error {
		c.PlaylistStartMode = "middle"
		return nil
	}); err == nil || !strings.Contains(err.Error(), "播放歌单起始方式无效") {
		t.Fatalf("invalid start mode error = %v", err)
	}
	if _, err := store.Update(func(c *Config) error {
		c.PlaylistPlayMode = "sequence"
		return nil
	}); err == nil || !strings.Contains(err.Error(), "播放歌单播放方式无效") {
		t.Fatalf("invalid play mode error = %v", err)
	}
}

func TestAIRecommendThemeTimestampsMigration(t *testing.T) {
	path := filepath.Join(t.TempDir(), "conf", "setting.json")
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	legacy := `{
  "ai_api_url": "https://api.example.com/v1",
  "ai_model": "model",
  "ai_recommend_themes": [
    {
      "id": "old-theme",
      "name": "旧主题",
      "directory": "旧主题",
      "schedule_time": "08:00",
      "schedule_mode": "daily",
      "voice_command": "刷新旧主题",
      "count": 2,
      "schedule_enabled": false
    }
  ]
}`
	if err := os.WriteFile(path, []byte(legacy), 0o600); err != nil {
		t.Fatal(err)
	}
	store, err := Load(path)
	if err != nil {
		t.Fatalf("Load legacy themes: %v", err)
	}
	theme := store.Get().AIRecommendThemes[0]
	if theme.MaxSongs != DefaultAIRecommendMaxSongs {
		t.Fatalf("legacy theme max_songs = %d, want %d", theme.MaxSongs, DefaultAIRecommendMaxSongs)
	}
	if _, err := time.Parse(time.RFC3339, theme.CreatedAt); err != nil {
		t.Fatalf("legacy theme created_at = %q: %v", theme.CreatedAt, err)
	}
	if theme.LastRefreshedAt != "" {
		t.Fatalf("legacy theme last_refreshed_at = %q, want empty", theme.LastRefreshedAt)
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(raw), `"created_at": "`+theme.CreatedAt+`"`) {
		t.Fatalf("migrated created_at was not persisted:\n%s", raw)
	}
	reloaded, err := Load(path)
	if err != nil {
		t.Fatalf("reload themes: %v", err)
	}
	if got := reloaded.Get().AIRecommendThemes[0].CreatedAt; got != theme.CreatedAt {
		t.Fatalf("created_at changed across reload: got %q want %q", got, theme.CreatedAt)
	}
}

func TestLoadPreservesUnknownFieldsAcrossMigrationAndUpdates(t *testing.T) {
	path := filepath.Join(t.TempDir(), "conf", "setting.json")
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	legacy := `{
		"port": 8092,
		"mi_did": "old-did",
		"future_feature": {"enabled": true, "level": 3},
		"custom_list": ["a", "b"]
	}`
	if err := os.WriteFile(path, []byte(legacy), 0o600); err != nil {
		t.Fatal(err)
	}
	store, err := Load(path)
	if err != nil {
		t.Fatalf("Load: %v", err)
	}
	if store.Get().DeviceDID != "old-did" || store.Get().UpgradeURL != DefaultUpgradeURL {
		t.Fatalf("migration failed: %+v", store.Get())
	}
	readFields := func() map[string]any {
		t.Helper()
		raw, err := os.ReadFile(path)
		if err != nil {
			t.Fatal(err)
		}
		var fields map[string]any
		if err := json.Unmarshal(raw, &fields); err != nil {
			t.Fatalf("config is not JSON: %v\n%s", err, raw)
		}
		return fields
	}
	fields := readFields()
	future, ok := fields["future_feature"].(map[string]any)
	if !ok || future["enabled"] != true || future["level"].(float64) != 3 {
		t.Fatalf("future_feature not preserved: %#v", fields["future_feature"])
	}
	if _, ok := fields["custom_list"].([]any); !ok {
		t.Fatalf("custom_list not preserved: %#v", fields["custom_list"])
	}
	if _, exists := fields["mi_did"]; exists {
		t.Fatalf("mi_did should be migrated away")
	}

	if _, err := store.Update(func(c *Config) error {
		c.Port = 8093
		return nil
	}); err != nil {
		t.Fatalf("Update: %v", err)
	}
	fields = readFields()
	if fields["port"].(float64) != 8093 {
		t.Fatalf("port update not saved: %v", fields["port"])
	}
	if _, ok := fields["future_feature"]; !ok {
		t.Fatalf("future_feature lost after Update")
	}
	// Another load must not trigger migration or rewrite the preserved fields.
	before, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := Load(path); err != nil {
		t.Fatalf("reload: %v", err)
	}
	after, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if string(before) != string(after) {
		t.Fatalf("config rewritten on reload:\n%s\n---\n%s", before, after)
	}
}
