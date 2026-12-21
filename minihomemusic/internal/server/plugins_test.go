package server

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"

	"minihomemusic/internal/model"
)

func TestMusicFreePluginAPIAndSearchIntegration(t *testing.T) {
	fixture := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		base := "http://" + r.Host
		switch r.URL.Path {
		case "/demo.js":
			w.Header().Set("Content-Type", "application/javascript")
			_, _ = io.WriteString(w, fmt.Sprintf(`module.exports = {
  platform: "测试音源",
  version: "1.0.0",
  author: "Tester",
  userVariables: [{ key: "foo", name: "Foo" }],
  supportedSearchType: ["music"],
  async search(query, page, type) {
    return { isEnd: true, data: [{
      id: "p1",
      title: "插件歌曲 " + query,
      artist: "插件歌手",
      album: "插件专辑",
      artwork: "https://img.example/p1.jpg",
      duration: 42,
      custom: "keepme"
    }] };
  },
  async getMediaSource(item, quality) {
    return { url: %q + "/audio/" + item.id + "?custom=" + (item.custom || ""), headers: { Referer: "https://plugin.example/" } };
  }
};`, base))
		case "/plugins.json":
			w.Header().Set("Content-Type", "application/json")
			_, _ = fmt.Fprintf(w, `{"plugins":[{"name":"测试音源","url":"%s/demo.js","version":"1.0.0"}]}`, base)
		case "/audio/p1":
			if r.URL.Query().Get("custom") != "keepme" {
				t.Errorf("audio query = %q", r.URL.RawQuery)
			}
			if r.Header.Get("Referer") != "https://plugin.example/" {
				t.Errorf("audio referer = %q", r.Header.Get("Referer"))
			}
			w.Header().Set("Content-Type", "audio/mpeg")
			_, _ = io.WriteString(w, "PLUGIN-AUDIO-DATA")
		default:
			http.NotFound(w, r)
		}
	}))
	defer fixture.Close()

	env := newTestEnv(t)
	fake := &fakeOnlineService{t: t, results: []model.Track{{
		ID:        "online:netease:9",
		Type:      "online",
		Source:    "netease",
		RemoteID:  "9",
		Title:     "网易云歌曲",
		Artist:    "内置歌手",
		Album:     "内置专辑",
		Duration:  10,
		StreamURL: "/api/stream/online?source=netease&id=9",
	}}}
	env.srv.setOnline(fake)

	initial := env.request(http.MethodGet, "/api/plugins", nil)
	env.expectStatus(initial, http.StatusOK)
	var initialBody struct {
		Plugins []PluginInfoDTO `json:"plugins"`
		ListURL string          `json:"list_url"`
	}
	if err := json.Unmarshal(initial.Body, &initialBody); err != nil {
		t.Fatal(err)
	}
	if len(initialBody.Plugins) != 0 || initialBody.ListURL == "" {
		t.Fatalf("initial plugins payload = %s", initial.Body)
	}

	// Store list marks installed plugins by URL.
	storeResp := env.request(http.MethodGet, "/api/plugins/store?url="+url.QueryEscape(fixture.URL+"/plugins.json"), nil)
	env.expectStatus(storeResp, http.StatusOK)
	storeBody := decodeBody[struct {
		URL     string `json:"url"`
		Plugins []struct {
			Name      string `json:"name"`
			URL       string `json:"url"`
			Installed bool   `json:"installed"`
		} `json:"plugins"`
	}](t, storeResp)
	if len(storeBody.Plugins) != 1 || storeBody.Plugins[0].Name != "测试音源" || storeBody.Plugins[0].Installed {
		t.Fatalf("store payload = %+v", storeBody)
	}

	// Install from a direct script URL.
	installResp := env.request(http.MethodPost, "/api/plugins/install", map[string]any{"url": fixture.URL + "/demo.js"})
	env.expectStatus(installResp, http.StatusOK)
	installed := decodeBody[struct {
		Plugin PluginInfoDTO `json:"plugin"`
	}](t, installResp).Plugin
	if installed.ID == "" || installed.Name != "测试音源" || !installed.Enabled || installed.Platform != "测试音源" {
		t.Fatalf("installed plugin = %+v", installed)
	}
	pluginID := installed.ID

	// Enabling, variables, store installed state and update.
	toggleResp := env.request(http.MethodPost, "/api/plugins/toggle", map[string]any{"id": pluginID, "enabled": false})
	env.expectStatus(toggleResp, http.StatusOK)
	if decodeBody[struct {
		Plugin PluginInfoDTO `json:"plugin"`
	}](t, toggleResp).Plugin.Enabled {
		t.Fatal("plugin still enabled after toggle")
	}
	disabledSearch := env.request(http.MethodGet, "/api/search?q=晴天&source="+url.QueryEscape("plugin:"+pluginID), nil)
	if disabledSearch.Status != http.StatusBadGateway || !strings.Contains(string(disabledSearch.Body), "已停用") {
		t.Fatalf("disabled plugin search = %d %s", disabledSearch.Status, disabledSearch.Body)
	}
	env.expectStatus(env.request(http.MethodPost, "/api/plugins/toggle", map[string]any{"id": pluginID, "enabled": true}), http.StatusOK)

	varsResp := env.request(http.MethodPost, "/api/plugins/variables", map[string]any{
		"id":        pluginID,
		"variables": map[string]string{"foo": "bar"},
	})
	env.expectStatus(varsResp, http.StatusOK)
	if got := decodeBody[struct {
		Plugin PluginInfoDTO `json:"plugin"`
	}](t, varsResp).Plugin.VariableValues["foo"]; got != "bar" {
		t.Fatalf("plugin variable = %q", got)
	}

	storeResp2 := env.request(http.MethodGet, "/api/plugins/store?url="+url.QueryEscape(fixture.URL+"/plugins.json"), nil)
	env.expectStatus(storeResp2, http.StatusOK)
	storeBody2 := decodeBody[struct {
		Plugins []struct {
			Installed bool   `json:"installed"`
			PluginID  string `json:"plugin_id"`
		} `json:"plugins"`
	}](t, storeResp2)
	if len(storeBody2.Plugins) != 1 || !storeBody2.Plugins[0].Installed || storeBody2.Plugins[0].PluginID != pluginID {
		t.Fatalf("store installed state = %+v", storeBody2)
	}

	env.expectStatus(env.request(http.MethodPost, "/api/plugins/update", map[string]any{"id": pluginID}), http.StatusOK)

	// Search all sources interleaves built-in and plugin results.
	searchResp := env.request(http.MethodGet, "/api/search?q="+url.QueryEscape("晴天")+"&source=all&limit=10", nil)
	env.expectStatus(searchResp, http.StatusOK)
	searchBody := decodeBody[struct {
		Results  []model.Track `json:"results"`
		Warnings []string      `json:"warnings"`
	}](t, searchResp)
	if len(searchBody.Results) != 2 || len(searchBody.Warnings) != 0 {
		t.Fatalf("search body = %+v", searchBody)
	}
	if searchBody.Results[0].Provider != "网易云" || searchBody.Results[1].Provider != "测试音源" {
		t.Fatalf("search providers = %+v / %+v", searchBody.Results[0], searchBody.Results[1])
	}
	pluginTrack := searchBody.Results[1]
	if pluginTrack.PluginID != pluginID || pluginTrack.RemoteID != "p1" || pluginTrack.Title != "插件歌曲 晴天" ||
		pluginTrack.PluginItem["custom"] != "keepme" || !strings.Contains(pluginTrack.StreamURL, "/api/stream/plugin?plugin=") {
		t.Fatalf("plugin track = %+v", pluginTrack)
	}

	// Favourites preserve the full plugin item for later playback.
	favResp := env.request(http.MethodPost, "/api/favorites", map[string]any{"track": pluginTrack, "favorite": true})
	env.expectStatus(favResp, http.StatusOK)
	favs := decodeBody[struct {
		Favorites []model.Track `json:"favorites"`
	}](t, favResp).Favorites
	if len(favs) != 1 || favs[0].PluginID != pluginID || favs[0].PluginItem["custom"] != "keepme" {
		t.Fatalf("plugin favourite = %+v", favs)
	}

	// Preflight resolution and browser playback work with plugin tracks.
	playResp := env.request(http.MethodPost, "/api/player/play", map[string]any{
		"track":  pluginTrack,
		"queue":  []model.Track{pluginTrack},
		"index":  0,
		"target": "browser",
	})
	env.expectStatus(playResp, http.StatusOK)
	state := decodeBody[playerStateDTO](t, playResp)
	if !state.Playing || state.Track == nil || state.Track.PluginID != pluginID || state.Track.Title != "插件歌曲 晴天" {
		t.Fatalf("plugin player state = %+v", state)
	}

	// The local plugin stream proxy resolves getMediaSource and forwards headers.
	streamResp := env.request(http.MethodGet, pluginTrack.StreamURL, nil)
	env.expectStatus(streamResp, http.StatusOK)
	if string(streamResp.Body) != "PLUGIN-AUDIO-DATA" {
		t.Fatalf("plugin stream body = %q", streamResp.Body)
	}

	// Invalid plugin URLs and missing plugins are rejected cleanly.
	badInstall := env.request(http.MethodPost, "/api/plugins/install", map[string]any{"url": fixture.URL + "/missing.js"})
	if badInstall.Status == http.StatusOK {
		t.Fatalf("bad install unexpectedly succeeded: %s", badInstall.Body)
	}
	removed := env.request(http.MethodPost, "/api/plugins/remove", map[string]any{"id": pluginID})
	env.expectStatus(removed, http.StatusOK)
	final := env.request(http.MethodGet, "/api/plugins", nil)
	env.expectStatus(final, http.StatusOK)
	if got := decodeBody[struct {
		Plugins []PluginInfoDTO `json:"plugins"`
	}](t, final); len(got.Plugins) != 0 {
		t.Fatalf("plugins after removal = %+v", got.Plugins)
	}
}

type PluginInfoDTO struct {
	ID             string            `json:"id"`
	Name           string            `json:"name"`
	Platform       string            `json:"platform"`
	Version        string            `json:"version"`
	Author         string            `json:"author"`
	Description    string            `json:"description"`
	URL            string            `json:"url"`
	UploadName     string            `json:"upload_name"`
	Enabled        bool              `json:"enabled"`
	Methods        []string          `json:"methods"`
	Variables      []any             `json:"variables"`
	VariableValues map[string]string `json:"variable_values"`
	Error          string            `json:"error"`
}

type playerStateDTO struct {
	Playing bool         `json:"playing"`
	Track   *model.Track `json:"track"`
}

func TestPluginReorderAPI(t *testing.T) {
	fixture := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var name string
		switch r.URL.Path {
		case "/one.js":
			name = "One"
		case "/two.js":
			name = "Two"
		default:
			http.NotFound(w, r)
			return
		}
		_, _ = io.WriteString(w, fmt.Sprintf(`module.exports = {
  platform: %q,
  version: "1.0.0",
  async search() { return { isEnd: true, data: [] }; },
  async getMediaSource() { return null; }
};`, name))
	}))
	defer fixture.Close()
	env := newTestEnv(t)
	var ids []string
	for _, path := range []string{"/one.js", "/two.js"} {
		resp := env.request(http.MethodPost, "/api/plugins/install", map[string]any{"url": fixture.URL + path})
		env.expectStatus(resp, http.StatusOK)
		ids = append(ids, decodeBody[struct {
			Plugin PluginInfoDTO `json:"plugin"`
		}](t, resp).Plugin.ID)
	}
	reorder := env.request(http.MethodPost, "/api/plugins/reorder", map[string]any{"ids": []string{ids[1], ids[0]}})
	env.expectStatus(reorder, http.StatusOK)
	body := decodeBody[struct {
		Plugins []PluginInfoDTO `json:"plugins"`
	}](t, reorder)
	if len(body.Plugins) != 2 || body.Plugins[0].ID != ids[1] || body.Plugins[1].ID != ids[0] {
		t.Fatalf("reordered plugins = %+v", body.Plugins)
	}
	list := env.request(http.MethodGet, "/api/plugins", nil)
	env.expectStatus(list, http.StatusOK)
	listBody := decodeBody[struct {
		Plugins []PluginInfoDTO `json:"plugins"`
	}](t, list)
	if len(listBody.Plugins) != 2 || listBody.Plugins[0].Name != "Two" || listBody.Plugins[1].Name != "One" {
		t.Fatalf("plugin list after reorder = %+v", listBody.Plugins)
	}
	bad := env.request(http.MethodPost, "/api/plugins/reorder", map[string]any{"ids": []string{ids[0]}})
	env.expectStatus(bad, http.StatusBadRequest)
	if !strings.Contains(string(bad.Body), "数量不一致") {
		t.Fatalf("bad reorder body = %q", bad.Body)
	}
}

func TestPluginUploadAPI(t *testing.T) {
	env := newTestEnv(t)
	pluginSource := `
module.exports = {
  platform: "上传接口测试",
  version: "1.0.0",
  async search(query) { return { isEnd: true, data: [{ id: "up1", title: "上传接口 " + query, artist: "Tester" }] }; },
  async getMediaSource() { return null; }
};`
	var body bytes.Buffer
	writer := multipart.NewWriter(&body)
	part, err := writer.CreateFormFile("file", "upload-test.js")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := part.Write([]byte(pluginSource)); err != nil {
		t.Fatal(err)
	}
	if err := writer.Close(); err != nil {
		t.Fatal(err)
	}
	req, err := http.NewRequest(http.MethodPost, env.ts.URL+"/api/plugins/upload", &body)
	if err != nil {
		t.Fatal(err)
	}
	env.authorizeRequest(req)
	req.Header.Set("Content-Type", writer.FormDataContentType())
	resp, err := env.ts.Client().Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	raw, err := io.ReadAll(resp.Body)
	if err != nil {
		t.Fatal(err)
	}
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("upload status = %d body=%s", resp.StatusCode, raw)
	}
	uploaded := decodeBody[struct {
		Plugin PluginInfoDTO `json:"plugin"`
	}](t, apiResponse{Status: resp.StatusCode, Header: resp.Header, Body: raw}).Plugin
	if uploaded.ID == "" || uploaded.Name != "上传接口测试" || uploaded.URL != "" || !uploaded.Enabled {
		t.Fatalf("uploaded plugin = %+v", uploaded)
	}
	list := env.request(http.MethodGet, "/api/plugins", nil)
	env.expectStatus(list, http.StatusOK)
	if got := decodeBody[struct {
		Plugins []PluginInfoDTO `json:"plugins"`
	}](t, list); len(got.Plugins) != 1 || got.Plugins[0].ID != uploaded.ID {
		t.Fatalf("plugin list after upload = %+v", got.Plugins)
	}
	// Uploading a non-JS file is rejected.
	var badBody bytes.Buffer
	badWriter := multipart.NewWriter(&badBody)
	badPart, _ := badWriter.CreateFormFile("file", "notes.txt")
	_, _ = badPart.Write([]byte("hello"))
	_ = badWriter.Close()
	badReq, _ := http.NewRequest(http.MethodPost, env.ts.URL+"/api/plugins/upload", &badBody)
	env.authorizeRequest(badReq)
	badReq.Header.Set("Content-Type", badWriter.FormDataContentType())
	badResp, err := env.ts.Client().Do(badReq)
	if err != nil {
		t.Fatal(err)
	}
	defer badResp.Body.Close()
	if badResp.StatusCode != http.StatusBadRequest {
		t.Fatalf("invalid upload status = %d", badResp.StatusCode)
	}
}
