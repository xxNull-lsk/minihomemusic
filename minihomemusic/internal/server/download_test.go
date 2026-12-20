package server

import (
	"context"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"minihomemusic/internal/model"
)

func TestDownloadEndpointBuiltIn(t *testing.T) {
	env := newTestEnv(t)
	fake := &fakeOnlineService{t: t}
	env.srv.setOnline(fake)
	track := model.Track{
		ID:        "online:netease:123",
		Type:      "online",
		Source:    "netease",
		RemoteID:  "123",
		Title:     "晴天",
		Artist:    "周杰伦",
		Album:     "叶惠美",
		Duration:  269,
		StreamURL: "/api/stream/online?source=netease&id=123",
	}

	// Default directory is 在线搜歌 under the music directory.
	resp := env.request(http.MethodPost, "/api/download", map[string]any{"track": track})
	env.expectStatus(resp, http.StatusOK)
	body := decodeBody[struct {
		OK           bool        `json:"ok"`
		Directory    string      `json:"directory"`
		Filename     string      `json:"filename"`
		RelativePath string      `json:"relative_path"`
		Track        model.Track `json:"track"`
	}](t, resp)
	if !body.OK || body.Directory != "在线搜歌" || body.Filename != "晴天-周杰伦.wav" ||
		body.RelativePath != "在线搜歌/晴天-周杰伦.wav" || body.Track.ID == "" {
		t.Fatalf("download response = %+v", body)
	}
	downloads := fake.downloadCalls()
	if len(downloads) != 1 {
		t.Fatalf("fake download calls = %+v", downloads)
	}
	wantDir := filepath.Join(env.musicDir, "在线搜歌")
	if downloads[0].ID != "123" || downloads[0].DestDir != wantDir || downloads[0].BaseName != "晴天-周杰伦" {
		t.Fatalf("download call = %+v", downloads[0])
	}
	if _, err := os.Stat(filepath.Join(wantDir, "晴天-周杰伦.wav")); err != nil {
		t.Fatalf("downloaded file missing: %v", err)
	}
	tracks := env.tracks("")
	if tracks.Total != 1 || len(tracks.Tracks) != 1 || tracks.Tracks[0].PlaylistName != "在线搜歌" ||
		tracks.Tracks[0].Title != "晴天" || tracks.Tracks[0].Artist != "周杰伦" {
		t.Fatalf("library after download = %+v", tracks)
	}

	// Custom nested directory under music dir.
	custom := model.Track{
		ID:        "online:netease:456",
		Type:      "online",
		Source:    "netease",
		RemoteID:  "456",
		Title:     "七里香",
		Artist:    "周杰伦",
		StreamURL: "/api/stream/online?source=netease&id=456",
	}
	customResp := env.request(http.MethodPost, "/api/download", map[string]any{"track": custom, "dir": "自定义/子目录"})
	env.expectStatus(customResp, http.StatusOK)
	customBody := decodeBody[struct {
		Directory string `json:"directory"`
		Filename  string `json:"filename"`
	}](t, customResp)
	if customBody.Directory != "自定义/子目录" || customBody.Filename != "七里香-周杰伦.wav" {
		t.Fatalf("custom download response = %+v", customBody)
	}
	if _, err := os.Stat(filepath.Join(env.musicDir, "自定义", "子目录", "七里香-周杰伦.wav")); err != nil {
		t.Fatalf("custom downloaded file missing: %v", err)
	}
	if tracks := env.tracks(""); tracks.Total != 2 {
		t.Fatalf("library after custom download = %+v", tracks)
	}

	// Validation errors.
	cases := []struct {
		name string
		body map[string]any
		want string
	}{
		{
			name: "missing track",
			body: map[string]any{},
			want: "缺少要下载的歌曲",
		},
		{
			name: "local track",
			body: map[string]any{"track": map[string]any{"id": "local:abc", "type": "local", "title": "本地"}},
			want: "无需下载",
		},
		{
			name: "unsupported source",
			body: map[string]any{"track": map[string]any{"id": "online:qq:1", "type": "online", "source": "qq", "remote_id": "1"}},
			want: "不支持的在线音源",
		},
		{
			name: "path traversal",
			body: map[string]any{"track": track, "dir": "../outside"},
			want: "不能越出音乐目录",
		},
		{
			name: "absolute outside",
			body: map[string]any{"track": track, "dir": "/tmp/outside-mimusic-download"},
			want: "不能越出音乐目录",
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			resp := env.request(http.MethodPost, "/api/download", tc.body)
			env.expectStatus(resp, http.StatusBadRequest)
			if !strings.Contains(string(resp.Body), tc.want) {
				t.Fatalf("body = %q, want contains %q", resp.Body, tc.want)
			}
		})
	}
}

func TestDownloadDirsEndpoint(t *testing.T) {
	env := newTestEnv(t)
	// Even before the directory exists, the default is available first.
	resp := env.request(http.MethodGet, "/api/download/dirs", nil)
	env.expectStatus(resp, http.StatusOK)
	body := decodeBody[struct {
		Dirs       []string `json:"dirs"`
		DefaultDir string   `json:"default_dir"`
	}](t, resp)
	if body.DefaultDir != "在线搜歌" || len(body.Dirs) != 1 || body.Dirs[0] != "在线搜歌" {
		t.Fatalf("initial dirs = %+v", body)
	}
	// Existing directories are listed (including nested ones); hidden/excluded
	// directories are skipped.
	for _, dir := range []string{"在线搜歌", "华语", "自定义/子目录", "tmp", ".hidden"} {
		if err := os.MkdirAll(filepath.Join(env.musicDir, dir), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	resp = env.request(http.MethodGet, "/api/download/dirs", nil)
	env.expectStatus(resp, http.StatusOK)
	body = decodeBody[struct {
		Dirs       []string `json:"dirs"`
		DefaultDir string   `json:"default_dir"`
	}](t, resp)
	want := []string{"在线搜歌", "华语", "自定义", "自定义/子目录"}
	if len(body.Dirs) != len(want) {
		t.Fatalf("dirs = %+v, want %+v", body.Dirs, want)
	}
	for i := range want {
		if body.Dirs[i] != want[i] {
			t.Fatalf("dirs = %+v, want %+v", body.Dirs, want)
		}
	}
}

func TestDownloadEndpointPluginTrack(t *testing.T) {
	wavPath := filepath.Join(t.TempDir(), "fixture.wav")
	writeWAV(t, wavPath, 8000, 800)
	wavBytes, err := os.ReadFile(wavPath)
	if err != nil {
		t.Fatal(err)
	}
	fixture := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		base := "http://" + r.Host
		switch r.URL.Path {
		case "/plugin.js":
			_, _ = io.WriteString(w, fmt.Sprintf(`module.exports = {
  platform: "测试下载插件",
  version: "1.0.0",
  async search(query) {
    return { isEnd: true, data: [{ id: "s1", title: "插件歌曲", artist: "插件歌手", custom: "keep" }] };
  },
  async getMediaSource(item) {
    return { url: %q + "/audio/" + item.id + "?custom=" + (item.custom || ""), headers: { "X-Plugin": "yes" } };
  }
};`, base))
		case "/audio/s1":
			if r.URL.Query().Get("custom") != "keep" || r.Header.Get("X-Plugin") != "yes" {
				t.Errorf("plugin audio request query=%q header=%q", r.URL.RawQuery, r.Header.Get("X-Plugin"))
			}
			w.Header().Set("Content-Type", "audio/wav")
			_, _ = w.Write(wavBytes)
		default:
			http.NotFound(w, r)
		}
	}))
	defer fixture.Close()

	env := newTestEnv(t)
	info, err := env.srv.plugins.Install(context.Background(), fixture.URL+"/plugin.js")
	if err != nil {
		t.Fatalf("install plugin: %v", err)
	}
	tracks, err := env.srv.plugins.Search(context.Background(), info.ID, "测试", 5)
	if err != nil || len(tracks) != 1 {
		t.Fatalf("plugin search = %+v, %v", tracks, err)
	}
	resp := env.request(http.MethodPost, "/api/download", map[string]any{
		"track": tracks[0],
		"dir":   "插件目录",
	})
	env.expectStatus(resp, http.StatusOK)
	body := decodeBody[struct {
		Directory string `json:"directory"`
		Filename  string `json:"filename"`
	}](t, resp)
	if body.Directory != "插件目录" || body.Filename != "插件歌曲-插件歌手.wav" {
		t.Fatalf("plugin download response = %+v", body)
	}
	if _, err := os.Stat(filepath.Join(env.musicDir, "插件目录", "插件歌曲-插件歌手.wav")); err != nil {
		t.Fatalf("plugin downloaded file missing: %v", err)
	}
	if tracks := env.tracks(""); tracks.Total != 1 || tracks.Tracks[0].PlaylistName != "插件目录" {
		t.Fatalf("library after plugin download = %+v", tracks)
	}
}
