package server

import (
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"reflect"
	"runtime"
	"strings"
	"testing"
)

// allowTempMusicDirs keeps the /tmp blocklist in production but lets tests use
// t.TempDir() (normally under /tmp) as a music directory.
func allowTempMusicDirs(t *testing.T) {
	t.Helper()
	original := append([]string(nil), systemBlockedDirRoots...)
	if runtime.GOOS != "windows" {
		sample := filepath.Clean(t.TempDir())
		kept := make([]string, 0, len(original))
		for _, root := range original {
			cleanRoot := filepath.Clean(root)
			if sample == cleanRoot || strings.HasPrefix(sample, cleanRoot+string(filepath.Separator)) {
				continue
			}
			kept = append(kept, root)
		}
		systemBlockedDirRoots = kept
	}
	t.Cleanup(func() {
		systemBlockedDirRoots = original
	})
}

func TestSystemDirsAPI(t *testing.T) {
	env := newTestEnv(t)
	root := t.TempDir()
	for _, name := range []string{"zeta", "Alpha", "middle"} {
		if err := os.Mkdir(filepath.Join(root, name), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.WriteFile(filepath.Join(root, "song.mp3"), []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(filepath.Join(root, "Alpha"), filepath.Join(root, "link-dir")); err != nil {
		t.Fatal(err)
	}

	resp := env.request(http.MethodGet, "/api/system/dirs?path="+url.QueryEscape(root), nil)
	env.expectStatus(resp, http.StatusOK)
	body := decodeBody[struct {
		Path     string            `json:"path"`
		Parent   string            `json:"parent"`
		Root     string            `json:"root"`
		Writable bool              `json:"writable"`
		Dirs     []dirListingEntry `json:"dirs"`
	}](t, resp)
	if body.Path != root || body.Parent != filepath.Dir(root) || body.Root != "/" || !body.Writable {
		t.Fatalf("dir listing metadata = %+v", body)
	}
	names := make([]string, 0, len(body.Dirs))
	for _, dir := range body.Dirs {
		names = append(names, dir.Name)
		if dir.Path != filepath.Join(root, dir.Name) {
			t.Fatalf("dir path = %+v", dir)
		}
	}
	if !reflect.DeepEqual(names, []string{"Alpha", "middle", "zeta"}) {
		t.Fatalf("dir names = %v", names)
	}

	rootResp := env.request(http.MethodGet, "/api/system/dirs", nil)
	env.expectStatus(rootResp, http.StatusOK)
	rootBody := decodeBody[struct {
		Path   string `json:"path"`
		Parent string `json:"parent"`
		Root   string `json:"root"`
	}](t, rootResp)
	if rootBody.Path != "/" || rootBody.Root != "/" || rootBody.Parent != "" {
		t.Fatalf("filesystem root listing = %+v", rootBody)
	}

	env.expectStatus(env.request(http.MethodGet, "/api/system/dirs?path=relative/path", nil), http.StatusBadRequest)
	env.expectStatus(env.request(http.MethodGet, "/api/system/dirs?path="+url.QueryEscape(filepath.Join(root, "missing")), nil), http.StatusBadRequest)
	env.expectStatus(env.request(http.MethodGet, "/api/system/dirs?path="+url.QueryEscape(filepath.Join(root, "song.mp3")), nil), http.StatusBadRequest)
	if runtime.GOOS != "windows" {
		env.expectStatus(env.request(http.MethodGet, "/api/system/dirs?path="+url.QueryEscape("/etc"), nil), http.StatusBadRequest)
	}
}

func TestSettingsChangeMusicPathMigration(t *testing.T) {
	env := newTestEnv(t)
	env.scanFixtures()
	newDir := filepath.Join(env.dir, "migrated-music")

	resp := env.request(http.MethodPut, "/api/settings", map[string]any{
		"music_path":          newDir,
		"migrate_music_files": true,
	})
	env.expectStatus(resp, http.StatusOK)
	envelope := decodeBody[settingsEnvelope](t, resp)
	if envelope.Settings.MusicPath != newDir || envelope.System.MusicPath != newDir {
		t.Fatalf("updated music path = %+v / %+v", envelope.Settings, envelope.System)
	}
	if overview, err := os.Stat(filepath.Join(newDir, "Artist - Alpha.wav")); err != nil || overview.IsDir() {
		t.Fatalf("migrated root file missing: %v", err)
	}
	if _, err := os.Stat(filepath.Join(newDir, "Album", "03. Beta.wav")); err != nil {
		t.Fatalf("migrated nested file missing: %v", err)
	}
	if _, err := os.Stat(filepath.Join(env.musicDir, "Artist - Alpha.wav")); !os.IsNotExist(err) {
		t.Fatalf("old music file still exists: %v", err)
	}
	if lib := env.srv.getLibrary(); lib.MusicDir() != newDir {
		t.Fatalf("library music dir = %q, want %q", lib.MusicDir(), newDir)
	}
}

func TestSettingsChangeMusicPathWithoutMigrationKeepsFiles(t *testing.T) {
	env := newTestEnv(t)
	oldFile := filepath.Join(env.musicDir, "Artist - Keep.wav")
	writeWAV(t, oldFile, 8000, 800)
	env.scan()
	newDir := filepath.Join(env.dir, "fresh-music")

	resp := env.request(http.MethodPut, "/api/settings", map[string]any{"music_path": newDir})
	env.expectStatus(resp, http.StatusOK)
	if _, err := os.Stat(oldFile); err != nil {
		t.Fatalf("old file should remain without migration: %v", err)
	}
	if info, err := os.Stat(newDir); err != nil || !info.IsDir() {
		t.Fatalf("new music directory was not created: %v", err)
	}
	if _, err := os.Stat(filepath.Join(newDir, "Artist - Keep.wav")); !os.IsNotExist(err) {
		t.Fatalf("file unexpectedly migrated: %v", err)
	}

	// Reject migrating into a directory nested inside the current one.
	nested := filepath.Join(newDir, "nested")
	env.expectStatus(env.request(http.MethodPut, "/api/settings", map[string]any{
		"music_path":          nested,
		"migrate_music_files": true,
	}), http.StatusBadRequest)

	// Reject a music path that is occupied by a regular file.
	blocked := filepath.Join(env.dir, "not-a-dir")
	if err := os.WriteFile(blocked, []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	env.expectStatus(env.request(http.MethodPut, "/api/settings", map[string]any{
		"music_path": blocked,
	}), http.StatusBadRequest)
	if runtime.GOOS != "windows" {
		env.expectStatus(env.request(http.MethodPut, "/api/settings", map[string]any{
			"music_path": "/etc/minihomemusic-test",
		}), http.StatusBadRequest)
	}
}
