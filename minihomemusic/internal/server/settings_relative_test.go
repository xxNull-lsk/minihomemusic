package server

import (
	"net/http"
	"os"
	"path/filepath"
	"testing"
)

func TestSettingsRelativeMusicMigration(t *testing.T) {
	cwd := t.TempDir()
	t.Chdir(cwd)
	env := newTestEnv(t)
	env.scanFixtures()
	if err := env.store.SetMusicBase(env.dir); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(env.dir, "occupied"), nil, 0o600); err != nil {
		t.Fatal(err)
	}
	env.expectStatus(env.request(http.MethodPut, "/api/settings", map[string]any{
		"music_path": "occupied",
	}), http.StatusBadRequest)
	resp := env.request(http.MethodPut, "/api/settings", map[string]any{
		"music_path": "./next", "migrate_music_files": true,
	})
	env.expectStatus(resp, http.StatusOK)
	got := decodeBody[settingsEnvelope](t, resp)
	want := filepath.Join(env.dir, "next")
	if got.Settings.MusicPath != want || got.System.MusicPath != want || env.srv.getLibrary().MusicDir() != want {
		t.Fatalf("settings=%q system=%q library=%q", got.Settings.MusicPath, got.System.MusicPath, env.srv.getLibrary().MusicDir())
	}
	if _, err := os.Stat(filepath.Join(want, "Artist - Alpha.wav")); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(cwd, "next")); !os.IsNotExist(err) {
		t.Fatalf("unexpected target under cwd: %v", err)
	}
}
