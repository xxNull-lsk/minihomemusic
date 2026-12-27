package server

import (
	"archive/tar"
	"bytes"
	"compress/gzip"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"

	"minihomemusic/internal/updater"
)

func decodeUpdateCheck(t *testing.T, resp apiResponse) struct {
	CurrentVersion  string `json:"current_version"`
	LatestVersion   string `json:"latest_version"`
	UpdateAvailable bool   `json:"update_available"`
	Platform        string `json:"platform"`
	Asset           *struct {
		Name   string `json:"name"`
		URL    string `json:"url"`
		Size   int64  `json:"size"`
		SHA256 string `json:"sha256"`
	} `json:"asset"`
	Release struct {
		Version string `json:"version"`
		Notes   string `json:"notes"`
		Assets  []struct {
			Name string `json:"name"`
			URL  string `json:"url"`
		} `json:"assets"`
	} `json:"release"`
} {
	t.Helper()
	var body struct {
		CurrentVersion  string `json:"current_version"`
		LatestVersion   string `json:"latest_version"`
		UpdateAvailable bool   `json:"update_available"`
		Platform        string `json:"platform"`
		Asset           *struct {
			Name   string `json:"name"`
			URL    string `json:"url"`
			Size   int64  `json:"size"`
			SHA256 string `json:"sha256"`
		} `json:"asset"`
		Release struct {
			Version string `json:"version"`
			Notes   string `json:"notes"`
			Assets  []struct {
				Name string `json:"name"`
				URL  string `json:"url"`
			} `json:"assets"`
		} `json:"release"`
	}
	if err := json.Unmarshal(resp.Body, &body); err != nil {
		t.Fatalf("decode update check: %v; body=%s", err, resp.Body)
	}
	return body
}

func TestSettingsUpgradeURLAndUpdateCheck(t *testing.T) {
	env := newTestEnv(t)

	initial := env.request(http.MethodGet, "/api/settings", nil)
	if initial.Status != http.StatusOK {
		t.Fatalf("settings status = %d body=%s", initial.Status, initial.Body)
	}
	var initialEnvelope struct {
		Settings struct {
			UpgradeURL string `json:"upgrade_url"`
		} `json:"settings"`
	}
	if err := json.Unmarshal(initial.Body, &initialEnvelope); err != nil {
		t.Fatal(err)
	}
	if initialEnvelope.Settings.UpgradeURL == "" || !strings.Contains(initialEnvelope.Settings.UpgradeURL, "github.com/xxNull-lsk/minihomemusic/releases") {
		t.Fatalf("default upgrade_url = %q", initialEnvelope.Settings.UpgradeURL)
	}

	bad := env.request(http.MethodPut, "/api/settings", map[string]any{"upgrade_url": "updates.example.com/latest.json"})
	if bad.Status != http.StatusBadRequest {
		t.Fatalf("invalid upgrade_url status = %d body=%s", bad.Status, bad.Body)
	}

	var manifestURL string
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/latest.json" {
			http.NotFound(w, r)
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]any{
			"version": "99.0.0",
			"notes":   "测试版本",
			"assets": []map[string]any{{
				"name":   "minihomemusic-v99.0.0-linux-amd64.tar.gz",
				"url":    manifestURL + "/pkg.tar.gz",
				"sha256": strings.Repeat("a", 64),
			}},
		})
	}))
	defer upstream.Close()
	manifestURL = upstream.URL

	saved := env.request(http.MethodPut, "/api/settings", map[string]any{"upgrade_url": upstream.URL + "/latest.json"})
	if saved.Status != http.StatusOK {
		t.Fatalf("save upgrade_url status = %d body=%s", saved.Status, saved.Body)
	}
	var savedEnvelope struct {
		Settings struct {
			UpgradeURL string `json:"upgrade_url"`
		} `json:"settings"`
	}
	if err := json.Unmarshal(saved.Body, &savedEnvelope); err != nil {
		t.Fatal(err)
	}
	if savedEnvelope.Settings.UpgradeURL != upstream.URL+"/latest.json" {
		t.Fatalf("saved upgrade_url = %q", savedEnvelope.Settings.UpgradeURL)
	}

	env.srv.updateMgr = updater.NewManager(updater.Options{
		Client:         updater.NewClient(upstream.Client(), "MiniHomeMusic/test"),
		CurrentVersion: "test-version",
		Logger:         env.srv.logger,
		ExePath:        func() (string, error) { return filepath.Join(t.TempDir(), "minihomemusic"), nil },
		Restart:        func(string) error { return nil },
		ConfigPath:     env.cfgPath,
		GOOS:           "linux",
		GOARCH:         "amd64",
		RestartDelay:   -1,
	})

	check := env.request(http.MethodGet, "/api/system/update/check", nil)
	if check.Status != http.StatusOK {
		t.Fatalf("check status = %d body=%s", check.Status, check.Body)
	}
	result := decodeUpdateCheck(t, check)
	if !result.UpdateAvailable || result.LatestVersion != "99.0.0" || result.Release.Notes != "测试版本" {
		t.Fatalf("check result = %+v", result)
	}
	if len(result.Release.Assets) != 1 || result.Release.Assets[0].URL != manifestURL+"/pkg.tar.gz" {
		t.Fatalf("check assets = %+v", result.Release.Assets)
	}
	if result.Platform != "linux-amd64" || result.Asset == nil {
		t.Fatalf("platform/asset = %q / %+v", result.Platform, result.Asset)
	}
	if result.Asset.Name != "minihomemusic-v99.0.0-linux-amd64.tar.gz" || result.Asset.URL != manifestURL+"/pkg.tar.gz" {
		t.Fatalf("selected asset = %+v", result.Asset)
	}

	status := env.request(http.MethodGet, "/api/system/update/status", nil)
	if status.Status != http.StatusOK {
		t.Fatalf("status code = %d body=%s", status.Status, status.Body)
	}
	var statusBody struct {
		State          string `json:"state"`
		CurrentVersion string `json:"current_version"`
	}
	if err := json.Unmarshal(status.Body, &statusBody); err != nil {
		t.Fatal(err)
	}
	if statusBody.State != "idle" || statusBody.CurrentVersion != "test-version" {
		t.Fatalf("status body = %+v", statusBody)
	}

	// Clearing the field restores the default upgrade server.
	cleared := env.request(http.MethodPut, "/api/settings", map[string]any{"upgrade_url": ""})
	if cleared.Status != http.StatusOK {
		t.Fatalf("clear upgrade_url status = %d body=%s", cleared.Status, cleared.Body)
	}
	var clearedEnvelope struct {
		Settings struct {
			UpgradeURL string `json:"upgrade_url"`
		} `json:"settings"`
	}
	if err := json.Unmarshal(cleared.Body, &clearedEnvelope); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(clearedEnvelope.Settings.UpgradeURL, "github.com/xxNull-lsk/minihomemusic/releases") {
		t.Fatalf("cleared upgrade_url = %q", clearedEnvelope.Settings.UpgradeURL)
	}
}

func TestUpdateCheckReportsUpstreamFailure(t *testing.T) {
	env := newTestEnv(t)
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Error(w, "boom", http.StatusInternalServerError)
	}))
	defer upstream.Close()
	if resp := env.request(http.MethodPut, "/api/settings", map[string]any{"upgrade_url": upstream.URL}); resp.Status != http.StatusOK {
		t.Fatalf("save upgrade_url status = %d body=%s", resp.Status, resp.Body)
	}
	check := env.request(http.MethodGet, "/api/system/update/check", nil)
	if check.Status != http.StatusBadGateway {
		t.Fatalf("check status = %d body=%s", check.Status, check.Body)
	}
	if !strings.Contains(string(check.Body), "检查更新失败") {
		t.Fatalf("check body = %s", check.Body)
	}
}

func serverTestTarGz(t *testing.T, payload []byte) []byte {
	t.Helper()
	var buf bytes.Buffer
	gz := gzip.NewWriter(&buf)
	tw := tar.NewWriter(gz)
	if err := tw.WriteHeader(&tar.Header{
		Name:     "minihomemusic/minihomemusic",
		Mode:     0o755,
		Size:     int64(len(payload)),
		Typeflag: tar.TypeReg,
	}); err != nil {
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

func (e *testEnv) updateUploadRequest(fields map[string]string, fileName string, fileData []byte) apiResponse {
	e.t.Helper()
	var body bytes.Buffer
	writer := multipart.NewWriter(&body)
	for key, value := range fields {
		if err := writer.WriteField(key, value); err != nil {
			e.t.Fatal(err)
		}
	}
	if fileData != nil {
		part, err := writer.CreateFormFile("file", fileName)
		if err != nil {
			e.t.Fatal(err)
		}
		if _, err := part.Write(fileData); err != nil {
			e.t.Fatal(err)
		}
	}
	if err := writer.Close(); err != nil {
		e.t.Fatal(err)
	}
	req, err := http.NewRequest(http.MethodPost, e.ts.URL+"/api/system/update/upload", &body)
	if err != nil {
		e.t.Fatal(err)
	}
	req.Header.Set("Content-Type", writer.FormDataContentType())
	e.authorizeRequest(req)
	resp, err := e.ts.Client().Do(req)
	if err != nil {
		e.t.Fatal(err)
	}
	defer resp.Body.Close()
	data, err := readAllResponse(resp)
	if err != nil {
		e.t.Fatal(err)
	}
	return apiResponse{Status: resp.StatusCode, Header: resp.Header, Body: data}
}

func readAllResponse(resp *http.Response) ([]byte, error) {
	var buf bytes.Buffer
	_, err := buf.ReadFrom(resp.Body)
	return buf.Bytes(), err
}

func TestUpdateUploadEndpointInstallsPackage(t *testing.T) {
	env := newTestEnv(t)
	oldPayload := append([]byte{0x7f, 'E', 'L', 'F'}, []byte("old-binary")...)
	newPayload := append([]byte{0x7f, 'E', 'L', 'F'}, []byte("new-binary")...)
	archive := serverTestTarGz(t, newPayload)
	sum := sha256.Sum256(archive)
	sumHex := hex.EncodeToString(sum[:])
	assetName := "minihomemusic-v1.2.0-linux-amd64.tar.gz"

	dir := t.TempDir()
	exePath := filepath.Join(dir, "minihomemusic")
	if err := os.WriteFile(exePath, oldPayload, 0o755); err != nil {
		t.Fatal(err)
	}
	restartedCh := make(chan string, 1)
	mgr := updater.NewManager(updater.Options{
		Client:         updater.NewClient(nil, "MiniHomeMusic/test"),
		CurrentVersion: "test-version",
		Logger:         env.srv.logger,
		ExePath:        func() (string, error) { return exePath, nil },
		Restart: func(path string) error {
			restartedCh <- path
			return nil
		},
		ConfigPath:   env.cfgPath,
		GOOS:         "linux",
		GOARCH:       "amd64",
		RestartDelay: -1,
	})
	mgr.SetEventHook(env.srv.recordUpdateEvent)
	env.srv.updateMgr = mgr

	resp := env.updateUploadRequest(map[string]string{
		"asset_name": assetName,
		"version":    "1.2.0",
		"sha256":     sumHex,
		"size":       strconv.Itoa(len(archive)),
	}, assetName, archive)
	if resp.Status != http.StatusAccepted {
		t.Fatalf("upload status = %d body=%s", resp.Status, resp.Body)
	}
	var accepted struct {
		State          string `json:"state"`
		CurrentVersion string `json:"current_version"`
	}
	if err := json.Unmarshal(resp.Body, &accepted); err != nil {
		t.Fatalf("decode accepted: %v body=%s", err, resp.Body)
	}
	if accepted.CurrentVersion != "test-version" || accepted.State == "error" || accepted.State == "idle" {
		t.Fatalf("accepted status = %+v", accepted)
	}

	deadline := time.Now().Add(5 * time.Second)
	var status updater.Status
	for time.Now().Before(deadline) {
		status = mgr.Status()
		if status.State == updater.StateDone || status.State == updater.StateError {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	if status.State != updater.StateDone {
		t.Fatalf("final status = %+v", status)
	}
	if status.LatestVersion != "1.2.0" {
		t.Fatalf("latest version = %q", status.LatestVersion)
	}
	select {
	case got := <-restartedCh:
		if got != exePath {
			t.Fatalf("restart path = %q, want %q", got, exePath)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("restart was not requested")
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
		t.Fatalf("backup payload = %q", backup)
	}
	record, err := updater.ReadPendingUpgrade(exePath)
	if err != nil {
		t.Fatalf("read pending marker: %v", err)
	}
	if record.FromVersion != "test-version" || record.ToVersion != "1.2.0" {
		t.Fatalf("pending marker = %+v", record)
	}
}

func TestUpdateUploadEndpointValidation(t *testing.T) {
	env := newTestEnv(t)
	env.srv.updateMgr = updater.NewManager(updater.Options{
		Client:         updater.NewClient(nil, "MiniHomeMusic/test"),
		CurrentVersion: "test-version",
		Logger:         env.srv.logger,
		ExePath:        func() (string, error) { return filepath.Join(t.TempDir(), "minihomemusic"), nil },
		Restart:        func(string) error { return nil },
		GOOS:           "linux",
		GOARCH:         "amd64",
		RestartDelay:   -1,
	})

	missing := env.updateUploadRequest(map[string]string{}, "", nil)
	if missing.Status != http.StatusBadRequest || !strings.Contains(string(missing.Body), "请选择要上传的升级包文件") {
		t.Fatalf("missing file status=%d body=%s", missing.Status, missing.Body)
	}

	empty := env.updateUploadRequest(map[string]string{}, "empty.bin", []byte{})
	if empty.Status != http.StatusBadRequest || !strings.Contains(string(empty.Body), "升级包文件为空") {
		t.Fatalf("empty file status=%d body=%s", empty.Status, empty.Body)
	}

	badSize := env.updateUploadRequest(map[string]string{"size": "abc"}, "pkg.tar.gz", []byte("data"))
	if badSize.Status != http.StatusBadRequest || !strings.Contains(string(badSize.Body), "大小参数无效") {
		t.Fatalf("bad size status=%d body=%s", badSize.Status, badSize.Body)
	}

	badSHA := env.updateUploadRequest(map[string]string{"sha256": "not-a-checksum"}, "pkg.tar.gz", []byte("data"))
	if badSHA.Status != http.StatusBadRequest || !strings.Contains(string(badSHA.Body), "校验值无效") {
		t.Fatalf("bad sha status=%d body=%s", badSHA.Status, badSHA.Body)
	}
}
