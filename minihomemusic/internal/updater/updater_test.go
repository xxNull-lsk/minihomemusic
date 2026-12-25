package updater

import (
	"archive/tar"
	"archive/zip"
	"bytes"
	"compress/gzip"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

func TestNormalizeVersionAndCompareVersions(t *testing.T) {
	if got := NormalizeVersion(" v1.0.31 "); got != "1.0.31" {
		t.Fatalf("NormalizeVersion = %q", got)
	}
	cases := []struct {
		a, b string
		want int
	}{
		{"1.0.31", "1.0.31", 0},
		{"v1.0.31", "1.0.31", 0},
		{"1.0.32", "1.0.31", 1},
		{"1.0.9", "1.0.10", -1},
		{"1.1", "1.0.99", 1},
		{"1.0.31-rc1", "1.0.31", -1},
		{"dev", "0.0.1", -1},
		{"1.0.0", "dev", 1},
		{"dev", "dev", 0},
	}
	for _, tc := range cases {
		got := CompareVersions(tc.a, tc.b)
		if (tc.want < 0 && got >= 0) || (tc.want > 0 && got <= 0) || (tc.want == 0 && got != 0) {
			t.Errorf("CompareVersions(%q, %q) = %d, want %d", tc.a, tc.b, got, tc.want)
		}
	}
}

func TestGitHubAPIEndpoint(t *testing.T) {
	cases := []struct {
		in   string
		want string
		ok   bool
	}{
		{
			"https://github.com/xxNull-lsk/minihomemusic/releases",
			"https://api.github.com/repos/xxNull-lsk/minihomemusic/releases/latest",
			true,
		},
		{
			"https://github.com/xxNull-lsk/minihomemusic/releases/",
			"https://api.github.com/repos/xxNull-lsk/minihomemusic/releases/latest",
			true,
		},
		{
			"https://github.com/xxNull-lsk/minihomemusic/releases/latest",
			"https://api.github.com/repos/xxNull-lsk/minihomemusic/releases/latest",
			true,
		},
		{
			"https://github.com/xxNull-lsk/minihomemusic/releases/tag/v1.0.31",
			"https://api.github.com/repos/xxNull-lsk/minihomemusic/releases/tags/v1.0.31",
			true,
		},
		{
			"https://api.github.com/repos/xxNull-lsk/minihomemusic/releases/latest",
			"https://api.github.com/repos/xxNull-lsk/minihomemusic/releases/latest",
			true,
		},
		{"https://updates.example.com/latest.json", "", false},
		{"https://github.com/xxNull-lsk/minihomemusic", "", false},
	}
	for _, tc := range cases {
		u, err := url.Parse(tc.in)
		if err != nil {
			t.Fatalf("parse %q: %v", tc.in, err)
		}
		got, ok := githubAPIEndpoint(u)
		if ok != tc.ok || got != tc.want {
			t.Errorf("githubAPIEndpoint(%q) = %q, %v; want %q, %v", tc.in, got, ok, tc.want, tc.ok)
		}
	}
}

func TestParseReleaseManifestSimpleAndGitHub(t *testing.T) {
	base, _ := url.Parse("https://updates.example.com/releases/latest.json")
	simple := []byte(`{
		"version":"v1.2.3",
		"notes":"修复若干问题",
		"page_url":"https://updates.example.com/releases/v1.2.3",
		"published_at":"2026-12-23T00:00:00Z",
		"assets":[
			{"name":"minihomemusic-v1.2.3-linux-amd64.tar.gz","url":"/downloads/minihomemusic-v1.2.3-linux-amd64.tar.gz","size":123,"sha256":"ABCDEF"},
			{"name":"minihomemusic-v1.2.3-linux-amd64","download_url":"https://cdn.example.com/minihomemusic-v1.2.3-linux-amd64"}
		]
	}`)
	release, err := parseReleaseManifest(simple, base)
	if err != nil {
		t.Fatalf("parse simple: %v", err)
	}
	if release.Version != "1.2.3" || release.Notes != "修复若干问题" || release.PageURL == "" {
		t.Fatalf("unexpected release: %+v", release)
	}
	if len(release.Assets) != 2 {
		t.Fatalf("assets = %+v", release.Assets)
	}
	if release.Assets[0].URL != "https://updates.example.com/downloads/minihomemusic-v1.2.3-linux-amd64.tar.gz" {
		t.Fatalf("relative asset URL = %q", release.Assets[0].URL)
	}
	if release.Assets[0].SHA256 != "abcdef" {
		t.Fatalf("sha256 = %q", release.Assets[0].SHA256)
	}

	githubAPI := []byte(`{
		"tag_name":"v1.0.31",
		"name":"v1.0.31",
		"body":"release notes",
		"html_url":"https://github.com/xxNull-lsk/minihomemusic/releases/tag/v1.0.31",
		"published_at":"2026-12-20T12:26:08Z",
		"assets":[
			{"name":"minihomemusic-v1.0.31-linux-amd64","browser_download_url":"https://github.com/xxNull-lsk/minihomemusic/releases/download/v1.0.31/minihomemusic-v1.0.31-linux-amd64","size":10,"digest":"sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}
		]
	}`)
	gh, err := parseReleaseManifest(githubAPI, nil)
	if err != nil {
		t.Fatalf("parse github: %v", err)
	}
	if gh.Version != "1.0.31" || gh.TagName != "v1.0.31" || gh.Notes != "release notes" {
		t.Fatalf("unexpected github release: %+v", gh)
	}
	if len(gh.Assets) != 1 || gh.Assets[0].SHA256 != strings.Repeat("a", 64) {
		t.Fatalf("github asset = %+v", gh.Assets)
	}

	if _, err := parseReleaseManifest([]byte(`{"notes":"missing version"}`), nil); err == nil {
		t.Fatal("expected missing version error")
	}
}

func TestParseReleaseIndexWithMultipleVersionsAndRelativeAssets(t *testing.T) {
	base, _ := url.Parse("https://updates.example.com/minihomemusic/updates.json")
	index := []byte(`{
		"name": "MiniHomeMusic",
		"latest_version": "1.2.0",
		"versions": [
			{
				"version": "1.2.0",
				"tag_name": "v1.2.0",
				"published_at": "2026-12-23T10:00:00Z",
				"notes": "### 本次更新\n- 新增 JSON 索引升级",
				"assets": [
					{"name": "minihomemusic-v1.2.0-linux-amd64.tar.gz", "size": 123, "sha256": "` + strings.Repeat("a", 64) + `"}
				]
			},
			{
				"version": "1.1.0",
				"tag_name": "v1.1.0",
				"notes": "旧版本更新说明",
				"files": [
					{"file": "minihomemusic-v1.1.0-linux-amd64.tar.gz"}
				]
			}
		]
	}`)
	release, err := parseReleaseManifest(index, base)
	if err != nil {
		t.Fatalf("parse index: %v", err)
	}
	if release.Version != "1.2.0" || release.TagName != "v1.2.0" {
		t.Fatalf("selected version = %+v", release)
	}
	if !strings.Contains(release.Notes, "新增 JSON 索引升级") {
		t.Fatalf("selected notes = %q", release.Notes)
	}
	if len(release.Assets) != 1 {
		t.Fatalf("assets = %+v", release.Assets)
	}
	if release.Assets[0].URL != "https://updates.example.com/minihomemusic/minihomemusic-v1.2.0-linux-amd64.tar.gz" {
		t.Fatalf("same-directory asset URL = %q", release.Assets[0].URL)
	}
	if release.Assets[0].SHA256 != strings.Repeat("a", 64) || release.Assets[0].Size != 123 {
		t.Fatalf("asset metadata = %+v", release.Assets[0])
	}

	// A top-level array of version entries is also accepted.
	arrayIndex := []byte(`[
		{"version":"1.0.10","notes":"older","assets":[{"name":"minihomemusic-v1.0.10-linux-amd64.tar.gz"}]},
		{"version":"1.0.9","notes":"oldest","assets":[{"name":"minihomemusic-v1.0.9-linux-amd64.tar.gz"}]}
	]`)
	release, err = parseReleaseManifest(arrayIndex, base)
	if err != nil {
		t.Fatalf("parse array index: %v", err)
	}
	if release.Version != "1.0.10" || release.Notes != "older" {
		t.Fatalf("array selected release = %+v", release)
	}
	if len(release.Assets) != 1 || release.Assets[0].URL != "https://updates.example.com/minihomemusic/minihomemusic-v1.0.10-linux-amd64.tar.gz" {
		t.Fatalf("array asset = %+v", release.Assets)
	}

	if _, err := parseReleaseManifest([]byte(`{"versions":[]}`), base); err == nil {
		t.Fatal("expected empty index error")
	}
	// An explicit top-level latest_version wins over a higher prerelease entry.
	preferredIndex := []byte(`{
		"latest_version": "1.2.0",
		"versions": [
			{"version":"1.3.0-rc1","notes":"rc","assets":[{"name":"minihomemusic-v1.3.0-rc1-linux-amd64.tar.gz"}]},
			{"version":"1.2.0","notes":"stable","assets":[{"name":"minihomemusic-v1.2.0-linux-amd64.tar.gz"}]}
		]
	}`)
	release, err = parseReleaseManifest(preferredIndex, base)
	if err != nil {
		t.Fatalf("parse preferred index: %v", err)
	}
	if release.Version != "1.2.0" || release.Notes != "stable" {
		t.Fatalf("preferred selected release = %+v", release)
	}
}

func TestFetchReleaseIndexFromHTTPServer(t *testing.T) {
	var srvURL string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/updates/updates.json" {
			http.NotFound(w, r)
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]any{
			"latest_version": "2.0.0",
			"versions": []map[string]any{{
				"version": "2.0.0",
				"notes":   "index notes",
				"assets": []map[string]any{{
					"name": "minihomemusic-v2.0.0-linux-amd64.tar.gz",
				}},
			}},
		})
	}))
	defer srv.Close()
	srvURL = srv.URL
	client := NewClient(srv.Client(), "MiniHomeMusic/test")
	result, err := client.Check(context.Background(), srvURL+"/updates/updates.json", "1.0.0")
	if err != nil {
		t.Fatalf("Check: %v", err)
	}
	if !result.UpdateAvailable || result.LatestVersion != "2.0.0" || result.Release.Notes != "index notes" {
		t.Fatalf("result = %+v", result)
	}
	if len(result.Release.Assets) != 1 {
		t.Fatalf("assets = %+v", result.Release.Assets)
	}
	wantURL := srvURL + "/updates/minihomemusic-v2.0.0-linux-amd64.tar.gz"
	if result.Release.Assets[0].URL != wantURL {
		t.Fatalf("asset URL = %q, want %q", result.Release.Assets[0].URL, wantURL)
	}
}

func TestFetchReleaseFromServer(t *testing.T) {
	var gotPath, gotUA string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotPath = r.URL.Path
		gotUA = r.Header.Get("User-Agent")
		_, _ = io.WriteString(w, `{
			"version":"2.0.0",
			"assets":[
				{"name":"minihomemusic-v2.0.0-linux-amd64.tar.gz","url":"https://example.com/minihomemusic-v2.0.0-linux-amd64.tar.gz"}
			]
		}`)
	}))
	defer srv.Close()
	client := NewClient(srv.Client(), "MiniHomeMusic/test")
	result, err := client.Check(context.Background(), srv.URL+"/latest.json", "1.0.0")
	if err != nil {
		t.Fatalf("Check: %v", err)
	}
	if gotPath != "/latest.json" || gotUA != "MiniHomeMusic/test" {
		t.Fatalf("request path=%q ua=%q", gotPath, gotUA)
	}
	if !result.UpdateAvailable || result.LatestVersion != "2.0.0" || result.CurrentVersion != "1.0.0" {
		t.Fatalf("unexpected result: %+v", result)
	}

	if err := ValidateSourceURL("ftp://example.com/latest.json"); err == nil {
		t.Fatal("expected invalid scheme error")
	}
}

func TestCheckIncludesCurrentVersionNotesFromIndex(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_ = json.NewEncoder(w).Encode(map[string]any{
			"latest_version": "2.0.0",
			"versions": []map[string]any{
				{
					"version": "2.0.0",
					"notes":   "latest notes",
					"assets":  []map[string]any{{"name": "minihomemusic-v2.0.0-linux-amd64.tar.gz"}},
				},
				{
					"version": "1.0.0",
					"notes":   "current version notes",
					"assets":  []map[string]any{{"name": "minihomemusic-v1.0.0-linux-amd64.tar.gz"}},
				},
			},
		})
	}))
	defer srv.Close()
	client := NewClient(srv.Client(), "MiniHomeMusic/test")
	result, err := client.Check(context.Background(), srv.URL+"/updates.json", "1.0.0")
	if err != nil {
		t.Fatalf("Check: %v", err)
	}
	if !result.UpdateAvailable || result.LatestVersion != "2.0.0" {
		t.Fatalf("result = %+v", result)
	}
	if result.CurrentNotes != "current version notes" {
		t.Fatalf("current notes = %q", result.CurrentNotes)
	}
	if result.CurrentRelease == nil || result.CurrentRelease.Version != "1.0.0" || result.CurrentRelease.Notes != "current version notes" {
		t.Fatalf("current release = %+v", result.CurrentRelease)
	}
	if result.Release.Notes != "latest notes" {
		t.Fatalf("latest release notes = %q", result.Release.Notes)
	}

	// When already on the latest version the same index notes are still filled.
	result, err = client.Check(context.Background(), srv.URL+"/updates.json", "2.0.0")
	if err != nil {
		t.Fatalf("Check latest: %v", err)
	}
	if result.UpdateAvailable || result.CurrentNotes != "latest notes" {
		t.Fatalf("latest check result = %+v", result)
	}

	// GitHub-style single release also exposes notes for a matching current version.
	single := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_ = json.NewEncoder(w).Encode(map[string]any{
			"tag_name": "v3.0.0",
			"body":     "single notes",
			"assets":   []map[string]any{{"name": "minihomemusic-v3.0.0-linux-amd64.tar.gz", "browser_download_url": "https://example.com/a"}},
		})
	}))
	defer single.Close()
	result, err = client.Check(context.Background(), single.URL+"/latest.json", "3.0.0")
	if err != nil {
		t.Fatalf("Check single: %v", err)
	}
	if result.CurrentNotes != "single notes" || result.CurrentRelease == nil || result.CurrentRelease.Version != "3.0.0" {
		t.Fatalf("single current notes = %+v", result)
	}
}

func TestSelectAssetPrefersArchiveAndMatchesArchExactly(t *testing.T) {
	assets := []Asset{
		{Name: "minihomemusic-v1.0.31-linux-amd64", URL: "https://example.com/raw"},
		{Name: "minihomemusic-v1.0.31-linux-amd64.tar.gz", URL: "https://example.com/archive"},
		{Name: "minihomemusic-v1.0.31-linux-arm64.tar.gz", URL: "https://example.com/arm64"},
		{Name: "SHA256SUMS", URL: "https://example.com/sums"},
	}
	got, err := SelectAsset(assets, "linux", "amd64")
	if err != nil {
		t.Fatalf("SelectAsset: %v", err)
	}
	if got.Name != "minihomemusic-v1.0.31-linux-amd64.tar.gz" {
		t.Fatalf("selected = %q", got.Name)
	}

	got, err = SelectAsset(assets, "linux", "arm")
	if err == nil {
		t.Fatalf("linux/arm unexpectedly selected %q", got.Name)
	}

	windowsAssets := []Asset{
		{Name: "minihomemusic-v1.0.31-windows-amd64.exe", URL: "https://example.com/raw.exe"},
		{Name: "minihomemusic-v1.0.31-windows-amd64.zip", URL: "https://example.com/archive.zip"},
	}
	got, err = SelectAsset(windowsAssets, "windows", "amd64")
	if err != nil {
		t.Fatalf("SelectAsset windows: %v", err)
	}
	if !strings.HasSuffix(got.Name, ".zip") {
		t.Fatalf("windows selected = %q", got.Name)
	}
	if _, err := SelectAsset(assets, "plan9", "amd64"); err == nil {
		t.Fatal("expected unsupported platform error")
	}
}

func TestExtractExecutableFromTarAndZip(t *testing.T) {
	dir := t.TempDir()
	payload := append([]byte{0x7f, 'E', 'L', 'F'}, []byte("new-binary-payload")...)

	tarPath := filepath.Join(dir, "pkg.tar.gz")
	f, err := os.Create(tarPath)
	if err != nil {
		t.Fatal(err)
	}
	gz := gzip.NewWriter(f)
	tw := tar.NewWriter(gz)
	if err := tw.WriteHeader(&tar.Header{Name: "minihomemusic/README.md", Mode: 0o644, Size: 2, Typeflag: tar.TypeReg}); err != nil {
		t.Fatal(err)
	}
	if _, err := tw.Write([]byte("hi")); err != nil {
		t.Fatal(err)
	}
	if err := tw.WriteHeader(&tar.Header{Name: "minihomemusic/minihomemusic", Mode: 0o755, Size: int64(len(payload)), Typeflag: tar.TypeReg}); err != nil {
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
	if err := f.Close(); err != nil {
		t.Fatal(err)
	}

	tarOut := filepath.Join(dir, "out-tar")
	if err := ExtractExecutable(tarPath, "minihomemusic-v1.2.0-linux-amd64.tar.gz", tarOut, "linux"); err != nil {
		t.Fatalf("extract tar: %v", err)
	}
	got, err := os.ReadFile(tarOut)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(got, payload) {
		t.Fatalf("tar payload mismatch: %q", got)
	}
	if err := VerifyExecutable(tarOut, "linux"); err != nil {
		t.Fatalf("VerifyExecutable tar: %v", err)
	}

	zipPath := filepath.Join(dir, "pkg.zip")
	zf, err := os.Create(zipPath)
	if err != nil {
		t.Fatal(err)
	}
	zw := zip.NewWriter(zf)
	entry, err := zw.Create("minihomemusic/minihomemusic.exe")
	if err != nil {
		t.Fatal(err)
	}
	winPayload := append([]byte{'M', 'Z'}, []byte("pe-payload")...)
	if _, err := entry.Write(winPayload); err != nil {
		t.Fatal(err)
	}
	if err := zw.Close(); err != nil {
		t.Fatal(err)
	}
	if err := zf.Close(); err != nil {
		t.Fatal(err)
	}
	zipOut := filepath.Join(dir, "out-zip")
	if err := ExtractExecutable(zipPath, "minihomemusic-v1.2.0-windows-amd64.zip", zipOut, "windows"); err != nil {
		t.Fatalf("extract zip: %v", err)
	}
	if err := VerifyExecutable(zipOut, "windows"); err != nil {
		t.Fatalf("VerifyExecutable zip: %v", err)
	}

	rawPath := filepath.Join(dir, "raw")
	if err := os.WriteFile(rawPath, payload, 0o600); err != nil {
		t.Fatal(err)
	}
	rawOut := filepath.Join(dir, "out-raw")
	if err := ExtractExecutable(rawPath, "minihomemusic-v1.2.0-linux-amd64", rawOut, "linux"); err != nil {
		t.Fatalf("extract raw: %v", err)
	}

	if err := VerifyExecutable(zipOut, "linux"); err == nil {
		t.Fatal("expected linux magic check to reject PE binary")
	}
}

func TestParseChecksums(t *testing.T) {
	sumA := strings.Repeat("a", 64)
	sumB := strings.Repeat("b", 64)
	text := "# comment\n" + sumA + "  minihomemusic-v1-linux-amd64.tar.gz\n" + strings.ToUpper(sumB) + " *./minihomemusic-v1-windows-amd64.zip\nbad line\n"
	got := parseChecksums(text)
	if got["minihomemusic-v1-linux-amd64.tar.gz"] != sumA {
		t.Fatalf("checksum A = %q", got["minihomemusic-v1-linux-amd64.tar.gz"])
	}
	if got["minihomemusic-v1-windows-amd64.zip"] != sumB {
		t.Fatalf("checksum B = %q", got["minihomemusic-v1-windows-amd64.zip"])
	}
	if len(got) != 2 {
		t.Fatalf("checksums = %v", got)
	}
	if err := ValidateSHA256(sumA); err != nil {
		t.Fatalf("ValidateSHA256: %v", err)
	}
	if err := ValidateSHA256("xyz"); err == nil {
		t.Fatal("expected invalid checksum error")
	}
}

func testTarGz(t *testing.T, payload []byte) []byte {
	t.Helper()
	var buf bytes.Buffer
	gz := gzip.NewWriter(&buf)
	tw := tar.NewWriter(gz)
	if err := tw.WriteHeader(&tar.Header{Name: "minihomemusic/minihomemusic", Mode: 0o755, Size: int64(len(payload)), Typeflag: tar.TypeReg}); err != nil {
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

func TestManagerApplyReplacesExecutableAndRestarts(t *testing.T) {
	oldPayload := append([]byte{0x7f, 'E', 'L', 'F'}, []byte("old-binary")...)
	newPayload := append([]byte{0x7f, 'E', 'L', 'F'}, []byte("new-binary")...)
	archive := testTarGz(t, newPayload)
	sum := sha256.Sum256(archive)
	sumHex := hex.EncodeToString(sum[:])

	var srvURL string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/latest.json":
			manifest := map[string]any{
				"version": "1.2.0",
				"notes":   "new release",
				"assets": []map[string]any{
					{
						"name":   "minihomemusic-v1.2.0-linux-amd64.tar.gz",
						"url":    srvURL + "/pkg.tar.gz",
						"size":   len(archive),
						"sha256": sumHex,
					},
				},
			}
			_ = json.NewEncoder(w).Encode(manifest)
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
	configData := []byte("{\n  \"port\": 8090\n}\n")
	if err := os.WriteFile(configPath, configData, 0o600); err != nil {
		t.Fatal(err)
	}
	var restartedMu sync.Mutex
	var restartedPath string
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	mgr := NewManager(Options{
		Client:         NewClient(srv.Client(), "MiniHomeMusic/test"),
		CurrentVersion: "1.0.0",
		Logger:         logger,
		ExePath:        func() (string, error) { return exePath, nil },
		Restart: func(path string) error {
			restartedMu.Lock()
			restartedPath = path
			restartedMu.Unlock()
			return nil
		},
		ConfigPath:   configPath,
		GOOS:         "linux",
		GOARCH:       "amd64",
		RestartDelay: -1,
	})

	check, err := mgr.Check(context.Background(), srv.URL+"/latest.json")
	if err != nil {
		t.Fatalf("Check: %v", err)
	}
	if !check.UpdateAvailable || check.LatestVersion != "1.2.0" {
		t.Fatalf("check = %+v", check)
	}

	if err := mgr.Start(srv.URL + "/latest.json"); err != nil {
		t.Fatalf("Start: %v", err)
	}
	status := waitForTerminalStatus(t, mgr)
	if status.State != StateDone {
		t.Fatalf("status = %+v", status)
	}
	if status.LatestVersion != "1.2.0" || status.Percent != 100 {
		t.Fatalf("status progress = %+v", status)
	}
	restartedMu.Lock()
	gotRestart := restartedPath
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
	info, err := os.Stat(exePath)
	if err != nil {
		t.Fatal(err)
	}
	if info.Mode().Perm()&0o111 == 0 {
		t.Fatalf("installed executable lost exec bits: %o", info.Mode().Perm())
	}
	backup, err := os.ReadFile(exePath + ".bak")
	if err != nil {
		t.Fatalf("read executable backup: %v", err)
	}
	if !bytes.Equal(backup, oldPayload) {
		t.Fatalf("executable backup mismatch: %q", backup)
	}
	configBackup, err := os.ReadFile(configPath + ".bak")
	if err != nil {
		t.Fatalf("read config backup: %v", err)
	}
	if !bytes.Equal(configBackup, configData) {
		t.Fatalf("config backup mismatch: %q", configBackup)
	}
	record, err := ReadPendingUpgrade(exePath)
	if err != nil {
		t.Fatalf("read pending upgrade marker: %v", err)
	}
	if record.FromVersion != "1.0.0" || record.ToVersion != "1.2.0" || record.BackupPath != exePath+".bak" {
		t.Fatalf("pending upgrade marker = %+v", record)
	}
}

func TestManagerApplyRejectsChecksumMismatch(t *testing.T) {
	oldPayload := append([]byte{0x7f, 'E', 'L', 'F'}, []byte("old-binary")...)
	newPayload := append([]byte{0x7f, 'E', 'L', 'F'}, []byte("new-binary")...)
	archive := testTarGz(t, newPayload)
	badSum := strings.Repeat("0", 64)

	var srvURL string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/latest.json":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"version": "1.2.0",
				"assets": []map[string]any{{
					"name":   "minihomemusic-v1.2.0-linux-amd64.tar.gz",
					"url":    srvURL + "/pkg.tar.gz",
					"sha256": badSum,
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
	restarted := false
	var logBuf bytes.Buffer
	mgr := NewManager(Options{
		Client:         NewClient(srv.Client(), "MiniHomeMusic/test"),
		CurrentVersion: "1.0.0",
		Logger:         slog.New(slog.NewTextHandler(&logBuf, nil)),
		ExePath:        func() (string, error) { return exePath, nil },
		Restart: func(string) error {
			restarted = true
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
	if status.State != StateError || !strings.Contains(status.Error, "校验失败") {
		t.Fatalf("status = %+v", status)
	}
	if restarted {
		t.Fatal("restart should not run after checksum failure")
	}
	logs := logBuf.String()
	for _, want := range []string{
		"开始升级任务",
		"开始下载升级包",
		"升级包下载完成",
		"升级包 SHA-256 校验失败",
		"升级失败",
		"校验升级包",
		"minihomemusic-v1.2.0-linux-amd64.tar.gz",
		badSum,
		"actual_sha256",
	} {
		if !strings.Contains(logs, want) {
			t.Errorf("upgrade logs missing %q:\n%s", want, logs)
		}
	}
	got, err := os.ReadFile(exePath)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(got, oldPayload) {
		t.Fatalf("executable was modified: %q", got)
	}
}

func TestManagerRetriesTruncatedOrCorruptedDownloadAndLogs(t *testing.T) {
	oldPayload := append([]byte{0x7f, 'E', 'L', 'F'}, []byte("old-binary")...)
	newPayload := append([]byte{0x7f, 'E', 'L', 'F'}, []byte("new-binary")...)
	archive := testTarGz(t, newPayload)
	sum := sha256.Sum256(archive)
	sumHex := hex.EncodeToString(sum[:])
	assetName := "minihomemusic-v1.2.0-linux-amd64.tar.gz"

	var (
		mu       sync.Mutex
		attempts int
		srvURL   string
	)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/latest.json":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"version": "1.2.0",
				"assets": []map[string]any{{
					"name":   assetName,
					"url":    srvURL + "/pkg.tar.gz?token=supersecret",
					"size":   len(archive),
					"sha256": sumHex,
				}},
			})
		case "/pkg.tar.gz":
			if r.Header.Get("Accept-Encoding") != "identity" {
				t.Errorf("Accept-Encoding = %q, want identity", r.Header.Get("Accept-Encoding"))
			}
			mu.Lock()
			attempts++
			current := attempts
			mu.Unlock()
			switch current {
			case 1:
				_, _ = w.Write(archive[:len(archive)/2])
			case 2:
				_, _ = w.Write(bytes.Repeat([]byte{'X'}, len(archive)))
			default:
				_, _ = w.Write(archive)
			}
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
	restarted := false
	var logBuf bytes.Buffer
	mgr := NewManager(Options{
		Client:         NewClient(srv.Client(), "MiniHomeMusic/test"),
		CurrentVersion: "1.0.0",
		Logger:         slog.New(slog.NewTextHandler(&logBuf, nil)),
		ExePath:        func() (string, error) { return exePath, nil },
		Restart: func(string) error {
			restarted = true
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
	if status.State != StateDone {
		t.Fatalf("status = %+v", status)
	}
	if !restarted {
		t.Fatal("expected restart after successful retry")
	}
	mu.Lock()
	gotAttempts := attempts
	mu.Unlock()
	if gotAttempts != 3 {
		t.Fatalf("download attempts = %d, want 3", gotAttempts)
	}
	got, err := os.ReadFile(exePath)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(got, newPayload) {
		t.Fatalf("installed payload mismatch")
	}
	logs := logBuf.String()
	for _, want := range []string{
		"开始下载升级包",
		"升级包大小校验失败",
		"升级包 SHA-256 校验失败",
		"准备重新下载升级包",
		"升级包完整性校验通过",
		"升级完成，重启请求已发送",
		"expected_sha256=" + sumHex,
	} {
		if !strings.Contains(logs, want) {
			t.Errorf("upgrade retry logs missing %q:\n%s", want, logs)
		}
	}
	if strings.Contains(logs, "supersecret") {
		t.Fatalf("signed URL query leaked into logs:\n%s", logs)
	}
}

func TestManagerRejectsBusyAndLatestVersion(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_ = json.NewEncoder(w).Encode(map[string]any{"version": "1.0.0"})
	}))
	defer srv.Close()
	mgr := NewManager(Options{
		Client:         NewClient(srv.Client(), "test"),
		CurrentVersion: "1.0.0",
		Logger:         slog.New(slog.NewTextHandler(io.Discard, nil)),
		ExePath:        func() (string, error) { return filepath.Join(t.TempDir(), "minihomemusic"), nil },
		Restart:        func(string) error { return nil },
		GOOS:           "linux",
		GOARCH:         "amd64",
		RestartDelay:   -1,
	})
	if err := mgr.Start(srv.URL + "/latest.json"); err != nil {
		t.Fatalf("Start: %v", err)
	}
	status := waitForTerminalStatus(t, mgr)
	if status.State != StateError || !strings.Contains(status.Error, "已是最新版本") {
		t.Fatalf("status = %+v", status)
	}
	if err := mgr.Start("ftp://bad.example.com/latest.json"); err == nil {
		t.Fatal("expected invalid source URL error")
	}
}

func waitForTerminalStatus(t *testing.T, mgr *Manager) Status {
	t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		status := mgr.Status()
		switch status.State {
		case StateDone, StateError:
			return status
		}
		time.Sleep(20 * time.Millisecond)
	}
	t.Fatalf("timed out waiting for terminal status: %+v", mgr.Status())
	return Status{}
}

func TestManagerUsesSHA256SUMSWhenAssetDigestMissing(t *testing.T) {
	newPayload := append([]byte{0x7f, 'E', 'L', 'F'}, []byte("new-binary")...)
	archive := testTarGz(t, newPayload)
	sum := sha256.Sum256(archive)
	sumHex := hex.EncodeToString(sum[:])
	assetName := "minihomemusic-v1.2.0-linux-amd64.tar.gz"

	var srvURL string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/latest.json":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"version": "1.2.0",
				"assets": []map[string]any{
					{"name": assetName, "url": srvURL + "/pkg.tar.gz"},
					{"name": "SHA256SUMS", "url": srvURL + "/SHA256SUMS"},
				},
			})
		case "/SHA256SUMS":
			_, _ = io.WriteString(w, sumHex+"  "+assetName+"\n")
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
	if err := os.WriteFile(exePath, append([]byte{0x7f, 'E', 'L', 'F'}, []byte("old")...), 0o755); err != nil {
		t.Fatal(err)
	}
	mgr := NewManager(Options{
		Client:         NewClient(srv.Client(), "test"),
		CurrentVersion: "1.0.0",
		Logger:         slog.New(slog.NewTextHandler(io.Discard, nil)),
		ExePath:        func() (string, error) { return exePath, nil },
		Restart:        func(string) error { return nil },
		GOOS:           "linux",
		GOARCH:         "amd64",
		RestartDelay:   -1,
	})
	if err := mgr.Start(srv.URL + "/latest.json"); err != nil {
		t.Fatalf("Start: %v", err)
	}
	status := waitForTerminalStatus(t, mgr)
	if status.State != StateDone {
		t.Fatalf("status = %+v", status)
	}
	got, err := os.ReadFile(exePath)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(got, newPayload) {
		t.Fatalf("installed payload mismatch")
	}
}

func TestDownloadRequestsOctetStreamForReleaseAssetAPI(t *testing.T) {
	payload := []byte("binary-archive-payload")
	var sawAccept, sawEncoding string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		sawAccept = r.Header.Get("Accept")
		sawEncoding = r.Header.Get("Accept-Encoding")
		// Mimic GitHub's release asset API: JSON metadata unless the client
		// explicitly asks for the raw binary.
		if sawAccept != "application/octet-stream" {
			w.Header().Set("Content-Type", "application/json; charset=utf-8")
			_, _ = w.Write([]byte(`{"id":1,"name":"minihomemusic-v1.2.0-linux-amd64.tar.gz"}`))
			return
		}
		_, _ = w.Write(payload)
	}))
	defer srv.Close()

	client := NewClient(srv.Client(), "MiniHomeMusic/test")
	dest := filepath.Join(t.TempDir(), "pkg.tar.gz")
	info, err := client.DownloadWithInfo(context.Background(), Asset{
		Name: "minihomemusic-v1.2.0-linux-amd64.tar.gz",
		URL:  srv.URL + "/repos/example/minihomemusic/releases/assets/1",
		Size: int64(len(payload)),
	}, dest, nil)
	if err != nil {
		t.Fatalf("DownloadWithInfo: %v", err)
	}
	if sawAccept != "application/octet-stream" {
		t.Fatalf("Accept = %q, want application/octet-stream", sawAccept)
	}
	if sawEncoding != "identity" {
		t.Fatalf("Accept-Encoding = %q, want identity", sawEncoding)
	}
	if info.Size != int64(len(payload)) {
		t.Fatalf("downloaded size = %d, want %d", info.Size, len(payload))
	}
	got, err := os.ReadFile(dest)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(got, payload) {
		t.Fatalf("downloaded payload = %q", got)
	}
}
