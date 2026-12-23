package updater

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestRestorePendingUpgradeRestoresExecutableAndConfig(t *testing.T) {
	dir := t.TempDir()
	exePath := filepath.Join(dir, "minihomemusic")
	newPayload := append([]byte{0x7f, 'E', 'L', 'F'}, []byte("new-binary")...)
	oldPayload := append([]byte{0x7f, 'E', 'L', 'F'}, []byte("old-binary")...)
	if err := os.WriteFile(exePath, newPayload, 0o755); err != nil {
		t.Fatal(err)
	}
	backupPath := exePath + ".bak"
	if err := os.WriteFile(backupPath, oldPayload, 0o755); err != nil {
		t.Fatal(err)
	}
	configPath := filepath.Join(dir, "conf", "setting.json")
	configBackupPath := configPath + ".bak"
	if err := os.MkdirAll(filepath.Dir(configPath), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(configPath, []byte(`{"version":"new"}`), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(configBackupPath, []byte(`{"version":"old"}`), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := WritePendingUpgrade(PendingUpgrade{
		ExePath:          exePath,
		BackupPath:       backupPath,
		ConfigPath:       configPath,
		ConfigBackupPath: configBackupPath,
		FromVersion:      "1.0.0",
		ToVersion:        "1.1.0",
	}); err != nil {
		t.Fatalf("WritePendingUpgrade: %v", err)
	}
	restored, err := RestorePendingUpgrade(exePath)
	if err != nil {
		t.Fatalf("RestorePendingUpgrade: %v", err)
	}
	if !restored {
		t.Fatal("expected restored=true")
	}
	gotExe, err := os.ReadFile(exePath)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(gotExe, oldPayload) {
		t.Fatalf("executable not restored: %q", gotExe)
	}
	gotConfig, err := os.ReadFile(configPath)
	if err != nil {
		t.Fatal(err)
	}
	if string(gotConfig) != `{"version":"old"}` {
		t.Fatalf("config not restored: %q", gotConfig)
	}
	if _, err := os.Stat(PendingUpgradePath(exePath)); !os.IsNotExist(err) {
		t.Fatalf("pending marker still exists: %v", err)
	}
	if _, err := os.Stat(backupPath); err != nil {
		t.Fatalf("backup should be kept: %v", err)
	}
	// With the marker gone a second call is a no-op.
	restored, err = RestorePendingUpgrade(exePath)
	if err != nil || restored {
		t.Fatalf("second RestorePendingUpgrade = %v, %v", restored, err)
	}
}

func TestConfirmPendingUpgradeRemovesMarker(t *testing.T) {
	dir := t.TempDir()
	exePath := filepath.Join(dir, "minihomemusic")
	if err := WritePendingUpgrade(PendingUpgrade{ExePath: exePath, BackupPath: exePath + ".bak"}); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(PendingUpgradePath(exePath)); err != nil {
		t.Fatal(err)
	}
	if err := ConfirmPendingUpgrade(exePath); err != nil {
		t.Fatalf("ConfirmPendingUpgrade: %v", err)
	}
	if _, err := os.Stat(PendingUpgradePath(exePath)); !os.IsNotExist(err) {
		t.Fatalf("marker still exists: %v", err)
	}
	if err := ConfirmPendingUpgrade(exePath); err != nil {
		t.Fatalf("second ConfirmPendingUpgrade: %v", err)
	}
}

func TestManagerRollsBackOnRestartFailure(t *testing.T) {
	oldPayload := append([]byte{0x7f, 'E', 'L', 'F'}, []byte("old-binary")...)
	newPayload := append([]byte{0x7f, 'E', 'L', 'F'}, []byte("new-binary")...)
	archive := testTarGz(t, newPayload)
	sum := sha256Hex(archive)

	var srvURL string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/latest.json":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"version": "1.2.0",
				"assets": []map[string]any{{
					"name":   "minihomemusic-v1.2.0-linux-amd64.tar.gz",
					"url":    srvURL + "/pkg.tar.gz",
					"sha256": sum,
				}},
			})
		case "/pkg.tar.gz":
			_, _ = w.Write(archive)
		default:
			http.NotFound(w, r)
		}
	}))
	defer srv.Close()
	srvURL = srv.URL

	dir := t.TempDir()
	exePath := filepath.Join(dir, "minihomemusic")
	if err := os.WriteFile(exePath, oldPayload, 0o755); err != nil {
		t.Fatal(err)
	}
	restartCalls := 0
	mgr := NewManager(Options{
		Client:         NewClient(srv.Client(), "test"),
		CurrentVersion: "1.0.0",
		Logger:         slog.New(slog.NewTextHandler(io.Discard, nil)),
		ExePath:        func() (string, error) { return exePath, nil },
		Restart: func(string) error {
			restartCalls++
			if restartCalls == 1 {
				return errors.New("exec failed")
			}
			return nil
		},
		GOOS:         "linux",
		GOARCH:       "amd64",
		RestartDelay: -1,
	})
	if err := mgr.Start(srv.URL + "/latest.json"); err != nil {
		t.Fatalf("Start: %v", err)
	}
	status := waitForTerminalStatus(t, mgr)
	if status.State != StateError || !strings.Contains(status.Error, "已恢复旧版本") {
		t.Fatalf("status = %+v", status)
	}
	if restartCalls != 2 {
		t.Fatalf("restartCalls = %d, want 2", restartCalls)
	}
	got, err := os.ReadFile(exePath)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(got, oldPayload) {
		t.Fatalf("old executable was not restored: %q", got)
	}
	if _, err := os.Stat(PendingUpgradePath(exePath)); !os.IsNotExist(err) {
		t.Fatalf("pending marker should be removed after rollback: %v", err)
	}
}

func TestManagerAbortsUpgradeOnInvalidConfig(t *testing.T) {
	oldPayload := append([]byte{0x7f, 'E', 'L', 'F'}, []byte("old-binary")...)
	newPayload := append([]byte{0x7f, 'E', 'L', 'F'}, []byte("new-binary")...)
	archive := testTarGz(t, newPayload)
	sum := sha256Hex(archive)
	var srvURL string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/latest.json":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"version": "1.2.0",
				"assets": []map[string]any{{
					"name":   "minihomemusic-v1.2.0-linux-amd64.tar.gz",
					"url":    srvURL + "/pkg.tar.gz",
					"sha256": sum,
				}},
			})
		case "/pkg.tar.gz":
			_, _ = w.Write(archive)
		default:
			http.NotFound(w, r)
		}
	}))
	defer srv.Close()
	srvURL = srv.URL

	dir := t.TempDir()
	exePath := filepath.Join(dir, "minihomemusic")
	if err := os.WriteFile(exePath, oldPayload, 0o755); err != nil {
		t.Fatal(err)
	}
	configPath := filepath.Join(dir, "conf", "setting.json")
	if err := os.MkdirAll(filepath.Dir(configPath), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(configPath, []byte("{bad json"), 0o600); err != nil {
		t.Fatal(err)
	}
	restarted := false
	mgr := NewManager(Options{
		Client:         NewClient(srv.Client(), "test"),
		CurrentVersion: "1.0.0",
		Logger:         slog.New(slog.NewTextHandler(io.Discard, nil)),
		ExePath:        func() (string, error) { return exePath, nil },
		Restart: func(string) error {
			restarted = true
			return nil
		},
		ConfigPath:   configPath,
		GOOS:         "linux",
		GOARCH:       "amd64",
		RestartDelay: -1,
	})
	if err := mgr.Start(srv.URL + "/latest.json"); err != nil {
		t.Fatalf("Start: %v", err)
	}
	status := waitForTerminalStatus(t, mgr)
	if status.State != StateError || !strings.Contains(status.Error, "有效的 JSON") {
		t.Fatalf("status = %+v", status)
	}
	if restarted {
		t.Fatal("restart should not run when config is invalid")
	}
	got, err := os.ReadFile(exePath)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(got, oldPayload) {
		t.Fatalf("executable changed despite invalid config")
	}
	if _, err := os.Stat(PendingUpgradePath(exePath)); !os.IsNotExist(err) {
		t.Fatalf("pending marker should not exist: %v", err)
	}
}

func sha256Hex(data []byte) string {
	sum := sha256.Sum256(data)
	return hex.EncodeToString(sum[:])
}
