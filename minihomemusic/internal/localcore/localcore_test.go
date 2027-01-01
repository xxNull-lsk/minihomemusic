package localcore

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"path/filepath"
	"strings"
	"testing"
)

func postJSON(t *testing.T, url string, body any, cookie string) (*http.Response, map[string]any) {
	t.Helper()
	payload, err := json.Marshal(body)
	if err != nil {
		t.Fatal(err)
	}
	req, err := http.NewRequest(http.MethodPost, url, bytes.NewReader(payload))
	if err != nil {
		t.Fatal(err)
	}
	req.Header.Set("Content-Type", "application/json")
	if cookie != "" {
		req.Header.Set("Cookie", cookie)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(resp.Body)
	var decoded map[string]any
	_ = json.Unmarshal(raw, &decoded)
	return resp, decoded
}

func getJSON(t *testing.T, url, cookie string) (*http.Response, map[string]any) {
	t.Helper()
	req, err := http.NewRequest(http.MethodGet, url, nil)
	if err != nil {
		t.Fatal(err)
	}
	if cookie != "" {
		req.Header.Set("Cookie", cookie)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(resp.Body)
	var decoded map[string]any
	_ = json.Unmarshal(raw, &decoded)
	return resp, decoded
}

func TestManagerStartLocalCore(t *testing.T) {
	dir := t.TempDir()
	opts := Options{
		ConfigPath:    filepath.Join(dir, "conf", "setting.json"),
		DataDir:       dir,
		ListenHost:    "127.0.0.1",
		ListenPort:    0,
		Version:       "test-version",
		LocalUsername: "admin",
		LocalPassword: "password12345",
	}
	var m Manager
	port, err := m.Start(opts)
	if err != nil {
		t.Fatalf("start: %v", err)
	}
	if port <= 0 {
		t.Fatalf("port = %d", port)
	}
	defer func() { _ = m.Stop() }()

	base := fmt.Sprintf("http://127.0.0.1:%d", port)
	resp, health := getJSON(t, base+"/api/health", "")
	if resp.StatusCode != http.StatusOK || health["status"] != "ok" {
		t.Fatalf("health = %d %v", resp.StatusCode, health)
	}

	resp, status := getJSON(t, base+"/api/auth/status", "")
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("auth status = %d", resp.StatusCode)
	}
	if status["configured"] != true || status["authenticated"] != false || status["lan"] != true {
		t.Fatalf("unexpected auth status: %v", status)
	}

	loginResp, login := postJSON(t, base+"/api/auth/login", map[string]any{
		"username": "admin",
		"password": "password12345",
	}, "")
	if loginResp.StatusCode != http.StatusOK {
		t.Fatalf("login = %d %v", loginResp.StatusCode, login)
	}
	setCookie := loginResp.Header.Get("Set-Cookie")
	if !strings.Contains(setCookie, "mhm_session=") {
		t.Fatalf("missing session cookie: %q", setCookie)
	}
	cookie := strings.Split(setCookie, ";")[0]

	resp, boot := getJSON(t, base+"/api/bootstrap", cookie)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("bootstrap = %d %v", resp.StatusCode, boot)
	}
	if boot["local_mode"] != true {
		t.Fatalf("expected local_mode true: %v", boot["local_mode"])
	}
	system, _ := boot["system"].(map[string]any)
	if system["update_supported"] != false {
		t.Fatalf("expected update_supported false: %v", system["update_supported"])
	}
	if got := system["music_path"]; got != filepath.Join(dir, "music") {
		t.Fatalf("music_path = %v, want %v", got, filepath.Join(dir, "music"))
	}
	if got := system["bind"]; got != "127.0.0.1" {
		t.Fatalf("bind = %v", got)
	}

	resp, _ = getJSON(t, base+"/api/system/update/check", cookie)
	if resp.StatusCode != http.StatusConflict {
		t.Fatalf("update check status = %d, want 409", resp.StatusCode)
	}

	if logs := m.Logs(); !strings.Contains(logs, "MiniHomeMusic") && logs == "" {
		t.Fatalf("expected retained logs")
	}

	if err := m.Stop(); err != nil {
		t.Fatalf("stop: %v", err)
	}
	if m.Port() != 0 {
		t.Fatalf("port after stop = %d", m.Port())
	}

	// Restarting with different credentials must keep the already configured
	// account instead of overwriting it.
	opts.LocalPassword = "differentPassword99"
	opts.ListenHost = "0.0.0.0"
	port2, err := m.Start(opts)
	if err != nil {
		t.Fatalf("restart: %v", err)
	}
	defer func() { _ = m.Stop() }()
	base2 := fmt.Sprintf("http://127.0.0.1:%d", port2)
	loginResp, login = postJSON(t, base2+"/api/auth/login", map[string]any{
		"username": "admin",
		"password": "password12345",
	}, "")
	if loginResp.StatusCode != http.StatusOK {
		t.Fatalf("restart login with original password = %d %v", loginResp.StatusCode, login)
	}
	setCookie = loginResp.Header.Get("Set-Cookie")
	cookie = strings.Split(setCookie, ";")[0]
	resp, boot = getJSON(t, base2+"/api/bootstrap", cookie)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("bootstrap2 = %d %v", resp.StatusCode, boot)
	}
	system, _ = boot["system"].(map[string]any)
	if got := system["bind"]; got != "0.0.0.0" {
		t.Fatalf("restart bind = %v, want 0.0.0.0", got)
	}
}
