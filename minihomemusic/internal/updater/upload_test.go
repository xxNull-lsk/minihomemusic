package updater

import (
	"archive/tar"
	"bytes"
	"compress/gzip"
	"context"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
)

func TestManagerCheckExposesPlatformAsset(t *testing.T) {
	var srvURL string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_ = json.NewEncoder(w).Encode(map[string]any{
			"version": "1.2.0",
			"notes":   "new release",
			"assets": []map[string]any{
				{
					"name":   "minihomemusic-v1.2.0-linux-amd64",
					"url":    srvURL + "/raw",
					"size":   10,
					"sha256": strings.Repeat("a", 64),
				},
				{
					"name":   "minihomemusic-v1.2.0-linux-amd64.tar.gz",
					"url":    srvURL + "/pkg.tar.gz",
					"size":   20,
					"sha256": strings.Repeat("b", 64),
				},
				{
					"name": "minihomemusic-v1.2.0-windows-amd64.zip",
					"url":  srvURL + "/pkg.zip",
				},
			},
		})
	}))
	defer srv.Close()
	srvURL = srv.URL

	mgr := NewManager(Options{
		Client:         NewClient(srv.Client(), "MiniHomeMusic/test"),
		CurrentVersion: "1.0.0",
		Logger:         slog.New(slog.NewTextHandler(io.Discard, nil)),
		ExePath:        func() (string, error) { return filepath.Join(t.TempDir(), "minihomemusic"), nil },
		Restart:        func(string) error { return nil },
		GOOS:           "linux",
		GOARCH:         "amd64",
		RestartDelay:   -1,
	})

	result, err := mgr.Check(context.Background(), srv.URL+"/latest.json")
	if err != nil {
		t.Fatalf("Check: %v", err)
	}
	if result.Platform != "linux-amd64" {
		t.Fatalf("Platform = %q, want linux-amd64", result.Platform)
	}
	if result.Asset == nil {
		t.Fatal("Asset = nil, want selected linux-amd64 archive")
	}
	if result.Asset.Name != "minihomemusic-v1.2.0-linux-amd64.tar.gz" || result.Asset.URL != srv.URL+"/pkg.tar.gz" {
		t.Fatalf("Asset = %+v", result.Asset)
	}
	if result.Asset.Size != 20 || result.Asset.SHA256 != strings.Repeat("b", 64) {
		t.Fatalf("Asset metadata = %+v", result.Asset)
	}

	latestMgr := NewManager(Options{
		Client:         NewClient(srv.Client(), "MiniHomeMusic/test"),
		CurrentVersion: "1.2.0",
		Logger:         slog.New(slog.NewTextHandler(io.Discard, nil)),
		ExePath:        func() (string, error) { return filepath.Join(t.TempDir(), "minihomemusic"), nil },
		Restart:        func(string) error { return nil },
		GOOS:           "linux",
		GOARCH:         "amd64",
		RestartDelay:   -1,
	})
	latestResult, err := latestMgr.Check(context.Background(), srv.URL+"/latest.json")
	if err != nil {
		t.Fatalf("Check latest: %v", err)
	}
	if latestResult.UpdateAvailable {
		t.Fatalf("latest result unexpectedly reports update: %+v", latestResult)
	}
	if latestResult.Asset == nil || latestResult.Asset.URL != srv.URL+"/pkg.tar.gz" {
		t.Fatalf("latest result missing platform asset: %+v", latestResult)
	}
}

func writeUploadFile(t *testing.T, name string, data []byte) string {
	t.Helper()
	path := filepath.Join(t.TempDir(), name)
	if err := os.WriteFile(path, data, 0o600); err != nil {
		t.Fatal(err)
	}
	return path
}

func TestManagerStartUploadReplacesExecutable(t *testing.T) {
	oldPayload := append([]byte{0x7f, 'E', 'L', 'F'}, []byte("old-binary")...)
	newPayload := append([]byte{0x7f, 'E', 'L', 'F'}, []byte("new-binary")...)
	archive := testTarGz(t, newPayload)
	sum := sha256Hex(archive)
	assetName := "minihomemusic-v1.2.0-linux-amd64.tar.gz"

	dir := t.TempDir()
	exePath := filepath.Join(dir, "minihomemusic")
	if err := os.WriteFile(exePath, oldPayload, 0o755); err != nil {
		t.Fatal(err)
	}
	configPath := filepath.Join(dir, "conf", "setting.json")
	if err := os.MkdirAll(filepath.Dir(configPath), 0o755); err != nil {
		t.Fatal(err)
	}
	configData := []byte("{\n  \"port\": 8090\n}\n")
	if err := os.WriteFile(configPath, configData, 0o600); err != nil {
		t.Fatal(err)
	}
	var (
		restartedMu sync.Mutex
		restarted   string
	)
	mgr := NewManager(Options{
		Client:         NewClient(nil, "MiniHomeMusic/test"),
		CurrentVersion: "1.0.0",
		Logger:         slog.New(slog.NewTextHandler(io.Discard, nil)),
		ExePath:        func() (string, error) { return exePath, nil },
		Restart: func(path string) error {
			restartedMu.Lock()
			restarted = path
			restartedMu.Unlock()
			return nil
		},
		ConfigPath:   configPath,
		GOOS:         "linux",
		GOARCH:       "amd64",
		RestartDelay: -1,
	})
	uploadPath := writeUploadFile(t, "upload-package", archive)
	if err := mgr.StartUpload(uploadPath, UploadInfo{
		FileName:       assetName,
		AssetName:      assetName,
		Version:        "v1.2.0",
		ExpectedSHA256: sum,
		ExpectedSize:   int64(len(archive)),
	}); err != nil {
		t.Fatalf("StartUpload: %v", err)
	}
	status := waitForTerminalStatus(t, mgr)
	if status.State != StateDone {
		t.Fatalf("status = %+v", status)
	}
	if status.LatestVersion != "1.2.0" || status.Percent != 100 {
		t.Fatalf("status progress = %+v", status)
	}
	restartedMu.Lock()
	gotRestart := restarted
	restartedMu.Unlock()
	if gotRestart != exePath {
		t.Fatalf("restart path = %q, want %q", gotRestart, exePath)
	}
	got, err := os.ReadFile(exePath)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(got, newPayload) {
		t.Fatalf("installed payload = %q", got)
	}
	backup, err := os.ReadFile(exePath + ".bak")
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(backup, oldPayload) {
		t.Fatalf("backup mismatch = %q", backup)
	}
	configBackup, err := os.ReadFile(configPath + ".bak")
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(configBackup, configData) {
		t.Fatalf("config backup mismatch = %q", configBackup)
	}
	record, err := ReadPendingUpgrade(exePath)
	if err != nil {
		t.Fatal(err)
	}
	if record.FromVersion != "1.0.0" || record.ToVersion != "1.2.0" {
		t.Fatalf("pending marker = %+v", record)
	}
}

func TestManagerStartUploadUsesCheckedMetadataWhenFieldsOmitted(t *testing.T) {
	oldPayload := append([]byte{0x7f, 'E', 'L', 'F'}, []byte("old-binary")...)
	newPayload := append([]byte{0x7f, 'E', 'L', 'F'}, []byte("new-binary")...)
	archive := testTarGz(t, newPayload)
	sumHex := sha256Hex(archive)
	assetName := "minihomemusic-v2.0.0-linux-amd64.tar.gz"

	var srvURL string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_ = json.NewEncoder(w).Encode(map[string]any{
			"version": "2.0.0",
			"assets": []map[string]any{{
				"name":   assetName,
				"url":    srvURL + "/pkg.tar.gz",
				"size":   len(archive),
				"sha256": sumHex,
			}},
		})
	}))
	defer srv.Close()
	srvURL = srv.URL

	exePath := filepath.Join(t.TempDir(), "minihomemusic")
	if err := os.WriteFile(exePath, oldPayload, 0o755); err != nil {
		t.Fatal(err)
	}
	restarted := false
	mgr := NewManager(Options{
		Client:         NewClient(srv.Client(), "MiniHomeMusic/test"),
		CurrentVersion: "1.0.0",
		Logger:         slog.New(slog.NewTextHandler(io.Discard, nil)),
		ExePath:        func() (string, error) { return exePath, nil },
		Restart: func(string) error {
			restarted = true
			return nil
		},
		GOOS:         "linux",
		GOARCH:       "amd64",
		RestartDelay: -1,
	})
	if _, err := mgr.Check(context.Background(), srv.URL+"/latest.json"); err != nil {
		t.Fatalf("Check: %v", err)
	}
	uploadPath := writeUploadFile(t, "renamed-download", archive)
	if err := mgr.StartUpload(uploadPath, UploadInfo{}); err != nil {
		t.Fatalf("StartUpload: %v", err)
	}
	status := waitForTerminalStatus(t, mgr)
	if status.State != StateDone {
		t.Fatalf("status = %+v", status)
	}
	if !restarted {
		t.Fatal("restart should run")
	}
	if status.LatestVersion != "2.0.0" {
		t.Fatalf("latest version = %q, want 2.0.0", status.LatestVersion)
	}
	got, err := os.ReadFile(exePath)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(got, newPayload) {
		t.Fatalf("installed payload mismatch")
	}
}

func TestManagerStartUploadSniffsRenamedArchiveWithoutCheck(t *testing.T) {
	oldPayload := append([]byte{0x7f, 'E', 'L', 'F'}, []byte("old-binary")...)
	newPayload := append([]byte{0x7f, 'E', 'L', 'F'}, []byte("new-binary")...)
	archive := testTarGz(t, newPayload)

	exePath := filepath.Join(t.TempDir(), "minihomemusic")
	if err := os.WriteFile(exePath, oldPayload, 0o755); err != nil {
		t.Fatal(err)
	}
	restarted := false
	mgr := NewManager(Options{
		Client:         NewClient(nil, "MiniHomeMusic/test"),
		CurrentVersion: "1.0.0",
		Logger:         slog.New(slog.NewTextHandler(io.Discard, nil)),
		ExePath:        func() (string, error) { return exePath, nil },
		Restart: func(string) error {
			restarted = true
			return nil
		},
		GOOS:         "linux",
		GOARCH:       "amd64",
		RestartDelay: -1,
	})
	uploadPath := writeUploadFile(t, "package", archive)
	if err := mgr.StartUpload(uploadPath, UploadInfo{FileName: "download"}); err != nil {
		t.Fatalf("StartUpload: %v", err)
	}
	status := waitForTerminalStatus(t, mgr)
	if status.State != StateDone {
		t.Fatalf("status = %+v", status)
	}
	if !restarted {
		t.Fatal("restart should run")
	}
	got, err := os.ReadFile(exePath)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(got, newPayload) {
		t.Fatalf("installed payload mismatch")
	}
}

func TestManagerStartUploadRejectsInvalidPackages(t *testing.T) {
	oldPayload := append([]byte{0x7f, 'E', 'L', 'F'}, []byte("old-binary")...)
	newPayload := append([]byte{0x7f, 'E', 'L', 'F'}, []byte("new-binary")...)
	archive := testTarGz(t, newPayload)

	newManager := func(t *testing.T, exePath string, restarted *bool) *Manager {
		t.Helper()
		return NewManager(Options{
			Client:         NewClient(nil, "MiniHomeMusic/test"),
			CurrentVersion: "1.0.0",
			Logger:         slog.New(slog.NewTextHandler(io.Discard, nil)),
			ExePath:        func() (string, error) { return exePath, nil },
			Restart: func(string) error {
				*restarted = true
				return nil
			},
			GOOS:         "linux",
			GOARCH:       "amd64",
			RestartDelay: -1,
		})
	}

	t.Run("checksum mismatch", func(t *testing.T) {
		exePath := filepath.Join(t.TempDir(), "minihomemusic")
		if err := os.WriteFile(exePath, oldPayload, 0o755); err != nil {
			t.Fatal(err)
		}
		restarted := false
		mgr := newManager(t, exePath, &restarted)
		uploadPath := writeUploadFile(t, "pkg.tar.gz", archive)
		if err := mgr.StartUpload(uploadPath, UploadInfo{
			FileName:       "minihomemusic-v1.2.0-linux-amd64.tar.gz",
			AssetName:      "minihomemusic-v1.2.0-linux-amd64.tar.gz",
			ExpectedSHA256: strings.Repeat("0", 64),
		}); err != nil {
			t.Fatalf("StartUpload: %v", err)
		}
		status := waitForTerminalStatus(t, mgr)
		if status.State != StateError || !strings.Contains(status.Error, "校验失败") {
			t.Fatalf("status = %+v", status)
		}
		if restarted {
			t.Fatal("restart should not run after checksum mismatch")
		}
		got, _ := os.ReadFile(exePath)
		if !bytes.Equal(got, oldPayload) {
			t.Fatalf("executable modified: %q", got)
		}
	})

	t.Run("size mismatch", func(t *testing.T) {
		exePath := filepath.Join(t.TempDir(), "minihomemusic")
		if err := os.WriteFile(exePath, oldPayload, 0o755); err != nil {
			t.Fatal(err)
		}
		restarted := false
		mgr := newManager(t, exePath, &restarted)
		uploadPath := writeUploadFile(t, "pkg.tar.gz", archive)
		if err := mgr.StartUpload(uploadPath, UploadInfo{
			FileName:     "minihomemusic-v1.2.0-linux-amd64.tar.gz",
			ExpectedSize: int64(len(archive) + 1),
		}); err != nil {
			t.Fatalf("StartUpload: %v", err)
		}
		status := waitForTerminalStatus(t, mgr)
		if status.State != StateError || !strings.Contains(status.Error, "大小校验失败") {
			t.Fatalf("status = %+v", status)
		}
		if restarted {
			t.Fatal("restart should not run after size mismatch")
		}
	})

	t.Run("wrong platform", func(t *testing.T) {
		exePath := filepath.Join(t.TempDir(), "minihomemusic")
		if err := os.WriteFile(exePath, oldPayload, 0o755); err != nil {
			t.Fatal(err)
		}
		restarted := false
		mgr := newManager(t, exePath, &restarted)
		uploadPath := writeUploadFile(t, "pkg.zip", archive)
		if err := mgr.StartUpload(uploadPath, UploadInfo{
			FileName: "minihomemusic-v1.2.0-windows-amd64.zip",
		}); err != nil {
			t.Fatalf("StartUpload: %v", err)
		}
		status := waitForTerminalStatus(t, mgr)
		if status.State != StateError || !strings.Contains(status.Error, "不匹配") {
			t.Fatalf("status = %+v", status)
		}
		if restarted {
			t.Fatal("restart should not run for another platform")
		}
	})

	t.Run("not an executable", func(t *testing.T) {
		exePath := filepath.Join(t.TempDir(), "minihomemusic")
		if err := os.WriteFile(exePath, oldPayload, 0o755); err != nil {
			t.Fatal(err)
		}
		restarted := false
		mgr := newManager(t, exePath, &restarted)
		badArchive := testTarGzWithName(t, "minihomemusic", []byte("<html>not a binary</html>"))
		uploadPath := writeUploadFile(t, "pkg.tar.gz", badArchive)
		if err := mgr.StartUpload(uploadPath, UploadInfo{
			FileName:       "minihomemusic-v1.2.0-linux-amd64.tar.gz",
			ExpectedSHA256: sha256Hex(badArchive),
		}); err != nil {
			t.Fatalf("StartUpload: %v", err)
		}
		status := waitForTerminalStatus(t, mgr)
		if status.State != StateError || !strings.Contains(status.Error, "有效的 Linux 可执行程序") {
			t.Fatalf("status = %+v", status)
		}
		if restarted {
			t.Fatal("restart should not run for an invalid executable")
		}
	})
}

func testTarGzWithName(t *testing.T, name string, payload []byte) []byte {
	t.Helper()
	var buf bytes.Buffer
	gz := gzip.NewWriter(&buf)
	tw := tar.NewWriter(gz)
	if err := tw.WriteHeader(&tar.Header{Name: "minihomemusic/" + name, Mode: 0o755, Size: int64(len(payload)), Typeflag: tar.TypeReg}); err != nil {
		t.Fatal(err)
	}
	if _, err := tw.Write(payload); err != nil {
		t.Fatal(err)
	}
	if err := tw.Close(); err != nil {
		t.Fatal(err)
	}
	if err := gz.Close(); err != nil {
		t.Fatal(err)
	}
	return buf.Bytes()
}
