package server

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func decodeUpdateCheck(t *testing.T, resp apiResponse) struct {
	CurrentVersion  string `json:"current_version"`
	LatestVersion   string `json:"latest_version"`
	UpdateAvailable bool   `json:"update_available"`
	Release         struct {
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
		Release         struct {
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
