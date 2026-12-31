package server

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"minihomemusic/internal/config"
	"minihomemusic/internal/model"
)

type recommendOnlineFake struct {
	t         *testing.T
	mu        sync.Mutex
	results   map[string][]model.Track
	downloads []fakeDownloadCall
}

func (f *recommendOnlineFake) Search(_ context.Context, query string, limit int) ([]model.Track, error) {
	tracks, _, err := f.SearchPage(context.Background(), query, 0, limit)
	return tracks, err
}

func (f *recommendOnlineFake) SearchPage(_ context.Context, query string, offset, limit int) ([]model.Track, int, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	for key, tracks := range f.results {
		if strings.Contains(query, key) {
			total := len(tracks)
			if offset >= total {
				return []model.Track{}, total, nil
			}
			end := offset + limit
			if limit <= 0 || end > total {
				end = total
			}
			return append([]model.Track(nil), tracks[offset:end]...), total, nil
		}
	}
	return nil, 0, nil
}

func (f *recommendOnlineFake) Resolve(context.Context, string, string) (string, error) {
	return "", nil
}

func (f *recommendOnlineFake) Stream(w http.ResponseWriter, _ *http.Request, _, _ string) {
	http.Error(w, "not implemented", http.StatusNotImplemented)
}

func (f *recommendOnlineFake) DownloadTrack(_ context.Context, source, id, destDir, baseName string) (string, error) {
	f.mu.Lock()
	f.downloads = append(f.downloads, fakeDownloadCall{Source: source, ID: id, DestDir: destDir, BaseName: baseName})
	f.mu.Unlock()
	if err := os.MkdirAll(destDir, 0o755); err != nil {
		return "", err
	}
	target := filepath.Join(destDir, baseName+".wav")
	writeWAV(f.t, target, 8000, 800)
	return target, nil
}

func (f *recommendOnlineFake) downloadCalls() []fakeDownloadCall {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]fakeDownloadCall(nil), f.downloads...)
}

func TestParseAISongSuggestions(t *testing.T) {
	cases := []struct {
		name    string
		content string
		max     int
		want    int
		title   string
		artist  string
		wantErr bool
	}{
		{
			name:    "object songs with fenced prose",
			content: "好的：\n```json\n{\"songs\":[{\"title\":\"晴天\",\"artist\":\"周杰伦\",\"reason\":\"热门\"},{\"title\":\"七里香\",\"artist\":\"周杰伦\"}]}\n```",
			max:     8,
			want:    2,
			title:   "晴天",
			artist:  "周杰伦",
		},
		{
			name:    "plain array strings and limit",
			content: `["晴天 - 周杰伦", "七里香 - 周杰伦", "稻香 - 周杰伦"]`,
			max:     2,
			want:    2,
			title:   "晴天",
			artist:  "周杰伦",
		},
		{
			name:    "dedupe and messy title",
			content: `{"recommendations":[{"name":"《晴天》","singer":"周杰伦"},{"title":"晴天","artist":"周杰伦"},{"title":"","artist":"x"}]}`,
			max:     5,
			want:    1,
			title:   "晴天",
			artist:  "周杰伦",
		},
		{name: "empty songs", content: `{"songs":[]}`, wantErr: true},
		{name: "not json", content: `没有推荐`, wantErr: true},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			got, err := parseAISongSuggestions(tc.content, tc.max)
			if tc.wantErr {
				if err == nil {
					t.Fatalf("expected error, got %+v", got)
				}
				return
			}
			if err != nil || len(got) != tc.want {
				t.Fatalf("parseAISongSuggestions = %+v, %v; want %d", got, err, tc.want)
			}
			if got[0].Title != tc.title || got[0].Artist != tc.artist {
				t.Fatalf("first suggestion = %+v", got[0])
			}
		})
	}
}

func TestRefreshSmartRecommendationsWithAI(t *testing.T) {
	var llmCalls int
	llm := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		llmCalls++
		body, _ := io.ReadAll(r.Body)
		var req struct {
			Model    string `json:"model"`
			Messages []struct {
				Role    string `json:"role"`
				Content string `json:"content"`
			} `json:"messages"`
		}
		if err := json.Unmarshal(body, &req); err != nil {
			t.Fatalf("llm request: %v", err)
		}
		if req.Model != "recommend-model" || len(req.Messages) != 2 ||
			!strings.Contains(req.Messages[1].Content, "周杰伦") ||
			!strings.Contains(req.Messages[1].Content, "轻音乐") ||
			!strings.Contains(req.Messages[1].Content, "2 首") {
			t.Errorf("llm request = %+v", req)
		}
		content := `{"songs":[{"title":"晴天","artist":"周杰伦","reason":"热门"},{"title":"七里香","artist":"周杰伦","reason":"经典"}]}`
		_ = json.NewEncoder(w).Encode(map[string]any{
			"choices": []map[string]any{{"message": map[string]any{"content": content}}},
		})
	}))
	defer llm.Close()

	fake := &recommendOnlineFake{
		t: t,
		results: map[string][]model.Track{
			"晴天":  {onlineCandidate("1", "晴天", "周杰伦")},
			"七里香": {onlineCandidate("2", "七里香", "周杰伦")},
		},
	}
	env := newTestEnv(t)
	env.srv.setOnline(fake)
	if _, err := env.store.Update(func(c *config.Config) error {
		c.AISelectEnabled = false
		c.AIRecommendEnabled = true
		c.AIAPIURL = llm.URL + "/v1"
		c.AIModel = "recommend-model"
		c.AIRecommendThemes = []config.AIRecommendTheme{{
			ID:           "theme-hot",
			Name:         "热门歌曲",
			Keywords:     "周杰伦, 轻音乐",
			Directory:    "智能推荐",
			ScheduleTime: "08:00",
			VoiceCommand: "刷新热门歌曲",
			Count:        2,
		}}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	result, err := env.srv.refreshSmartRecommendations(context.Background(), "test")
	if err != nil {
		t.Fatalf("refreshSmartRecommendations: %v", err)
	}
	if result.Directory != "智能推荐" || result.Total != 2 || result.Added != 2 || result.Skipped != 0 || result.Failed != 0 {
		t.Fatalf("result = %+v", result)
	}
	if !strings.Contains(result.Message, "新增 2 首") {
		t.Fatalf("message = %q", result.Message)
	}
	for _, name := range []string{"晴天-周杰伦.wav", "七里香-周杰伦.wav"} {
		if _, err := os.Stat(filepath.Join(env.musicDir, "智能推荐", name)); err != nil {
			t.Fatalf("expected recommendation file %s: %v", name, err)
		}
	}
	playlists := env.srv.getLibrary().Playlists()
	found := false
	for _, playlist := range playlists {
		if playlist.Name == "智能推荐" && playlist.Kind == "folder" && playlist.Count == 2 {
			found = true
		}
	}
	if !found {
		t.Fatalf("智能推荐 playlist missing: %+v", playlists)
	}
	if len(fake.downloadCalls()) != 2 {
		t.Fatalf("downloads = %+v", fake.downloadCalls())
	}

	// Second refresh through the HTTP API reuses cached files, so nothing is downloaded again.
	resp := env.request(http.MethodPost, "/api/recommend/refresh", nil)
	env.expectStatus(resp, http.StatusOK)
	apiResult := decodeBody[SmartRecommendResult](t, resp)
	if apiResult.Added != 0 || apiResult.Skipped != 2 || apiResult.Failed != 0 {
		t.Fatalf("second refresh result = %+v", apiResult)
	}
	if len(fake.downloadCalls()) != 2 {
		t.Fatalf("cached songs downloaded again: %+v", fake.downloadCalls())
	}
	if llmCalls != 2 {
		t.Fatalf("llm calls = %d, want 2", llmCalls)
	}
}

func TestRefreshSmartRecommendationsPartialFailureAndNoAI(t *testing.T) {
	t.Run("AI not configured", func(t *testing.T) {
		env := newTestEnv(t)
		if _, err := env.srv.refreshSmartRecommendations(context.Background(), "test"); err == nil ||
			!strings.Contains(err.Error(), "请先在系统设置中配置 AI") {
			t.Fatalf("err = %v", err)
		}
	})
	t.Run("partial failure reports message", func(t *testing.T) {
		llm := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			content := `{"songs":[{"title":"能找到","artist":"歌手"},{"title":"找不到","artist":"歌手"}]}`
			_ = json.NewEncoder(w).Encode(map[string]any{
				"choices": []map[string]any{{"message": map[string]any{"content": content}}},
			})
		}))
		defer llm.Close()
		fake := &recommendOnlineFake{t: t, results: map[string][]model.Track{
			"能找到": {onlineCandidate("1", "能找到", "歌手")},
		}}
		env := newTestEnv(t)
		env.srv.setOnline(fake)
		if _, err := env.store.Update(func(c *config.Config) error {
			c.AIAPIURL = llm.URL + "/v1"
			c.AIModel = "m"
			c.AIRecommendThemes = []config.AIRecommendTheme{{
				ID:           "hot",
				Name:         "热门歌曲",
				Directory:    "智能推荐",
				ScheduleTime: "08:00",
				VoiceCommand: "刷新热门歌曲",
				Count:        2,
			}}
			return nil
		}); err != nil {
			t.Fatal(err)
		}
		result, err := env.srv.refreshSmartRecommendations(context.Background(), "test")
		if err != nil {
			t.Fatalf("partial failure should not error: %v", err)
		}
		if result.Added != 1 || result.Failed != 1 || !strings.Contains(result.Message, "失败 1 首") {
			t.Fatalf("result = %+v", result)
		}
	})
}

func TestVoiceRefreshSmartRecommendation(t *testing.T) {
	llm := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		content := `{"songs":[{"title":"晴天","artist":"周杰伦","reason":"热门"}]}`
		_ = json.NewEncoder(w).Encode(map[string]any{
			"choices": []map[string]any{{"message": map[string]any{"content": content}}},
		})
	}))
	defer llm.Close()
	fake := &recommendOnlineFake{t: t, results: map[string][]model.Track{
		"晴天": {onlineCandidate("1", "晴天", "周杰伦")},
	}}
	env := newTestEnv(t)
	env.srv.setOnline(fake)
	if _, err := env.store.Update(func(c *config.Config) error {
		c.AIAPIURL = llm.URL + "/v1"
		c.AIModel = "m"
		c.AIRecommendThemes = []config.AIRecommendTheme{{
			ID:           "hot",
			Name:         "热门歌曲",
			Directory:    "智能推荐",
			ScheduleTime: "08:00",
			VoiceCommand: "刷新热门歌曲",
			Count:        1,
		}}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	intent, result, err := env.srv.handleVoiceQuery(
		context.Background(),
		model.Device{DID: "did-1", DeviceID: "dev-1"},
		"小爱同学，刷新智能推荐歌单",
		env.store.Get(),
	)
	if err != nil {
		t.Fatalf("handleVoiceQuery: %v", err)
	}
	if intent != "refresh_recommend" || !strings.Contains(result, "智能推荐已刷新") || !strings.Contains(result, "新增 1 首") {
		t.Fatalf("intent/result = %q / %q", intent, result)
	}
	if _, err := os.Stat(filepath.Join(env.musicDir, "智能推荐", "晴天-周杰伦.wav")); err != nil {
		t.Fatalf("voice recommendation file missing: %v", err)
	}
}

func TestMultipleRecommendThemesAndVoiceCommands(t *testing.T) {
	var mu sync.Mutex
	var prompts []string
	llm := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		var req struct {
			Messages []struct {
				Role    string `json:"role"`
				Content string `json:"content"`
			} `json:"messages"`
		}
		_ = json.Unmarshal(body, &req)
		prompt := ""
		if len(req.Messages) > 1 {
			prompt = req.Messages[1].Content
		}
		mu.Lock()
		prompts = append(prompts, prompt)
		mu.Unlock()
		var content string
		switch {
		case strings.Contains(prompt, "轻音乐"):
			content = `{"songs":[{"title":"月光","artist":"久石让","reason":"放松"}]}`
		case strings.Contains(prompt, "钢琴曲"):
			content = `{"songs":[{"title":"致爱丽丝","artist":"贝多芬","reason":"经典"}]}`
		default:
			content = `{"songs":[{"title":"晴天","artist":"周杰伦","reason":"热门"}]}`
		}
		_ = json.NewEncoder(w).Encode(map[string]any{
			"choices": []map[string]any{{"message": map[string]any{"content": content}}},
		})
	}))
	defer llm.Close()
	fake := &recommendOnlineFake{t: t, results: map[string][]model.Track{
		"月光":   {onlineCandidate("1", "月光", "久石让")},
		"致爱丽丝": {onlineCandidate("2", "致爱丽丝", "贝多芬")},
	}}
	env := newTestEnv(t)
	env.srv.setOnline(fake)
	if _, err := env.store.Update(func(c *config.Config) error {
		c.AIAPIURL = llm.URL + "/v1"
		c.AIModel = "m"
		c.AIRecommendThemes = []config.AIRecommendTheme{
			{ID: "light", Name: "轻音乐", Keywords: "钢琴, 放松", Directory: "智能推荐/轻音乐", ScheduleTime: "08:00", VoiceCommand: "刷新轻音乐", Count: 1},
			{ID: "piano", Name: "钢琴曲", Keywords: "古典, 贝多芬", Directory: "智能推荐/钢琴曲", ScheduleTime: "20:30", VoiceCommand: "刷新钢琴曲", Count: 1},
		}
		return nil
	}); err != nil {
		t.Fatal(err)
	}

	// Refresh one theme by ID.
	lightResult, err := env.srv.refreshSmartRecommendationTheme(context.Background(), "light", "test")
	if err != nil {
		t.Fatalf("refresh light: %v", err)
	}
	if lightResult.ThemeID != "light" || lightResult.ThemeName != "轻音乐" || lightResult.Directory != "智能推荐/轻音乐" || lightResult.Added != 1 {
		t.Fatalf("light result = %+v", lightResult)
	}
	if _, err := os.Stat(filepath.Join(env.musicDir, "智能推荐", "轻音乐", "月光-久石让.wav")); err != nil {
		t.Fatalf("light file missing: %v", err)
	}
	if _, err := os.Stat(filepath.Join(env.musicDir, "智能推荐", "钢琴曲")); !os.IsNotExist(err) {
		t.Fatalf("piano directory should not exist yet: %v", err)
	}

	// Custom theme voice command with wake word and punctuation triggers only that theme.
	intent, result, err := env.srv.handleVoiceQuery(
		context.Background(),
		model.Device{DID: "did-1", DeviceID: "dev-1"},
		"小爱同学，刷新钢琴曲。",
		env.store.Get(),
	)
	if err != nil {
		t.Fatalf("voice refresh piano: %v", err)
	}
	if intent != "refresh_recommend" || !strings.Contains(result, "新增 1 首") {
		t.Fatalf("piano voice intent/result = %q / %q", intent, result)
	}
	if _, err := os.Stat(filepath.Join(env.musicDir, "智能推荐", "钢琴曲", "致爱丽丝-贝多芬.wav")); err != nil {
		t.Fatalf("piano file missing: %v", err)
	}

	// Generic voice command refreshes all themes and reuses cached files.
	_, result, err = env.srv.handleVoiceQuery(
		context.Background(),
		model.Device{DID: "did-1", DeviceID: "dev-1"},
		"刷新智能推荐歌单",
		env.store.Get(),
	)
	if err != nil {
		t.Fatalf("voice refresh all: %v", err)
	}
	if !strings.Contains(result, "轻音乐") || !strings.Contains(result, "钢琴曲") || !strings.Contains(result, "已缓存 1 首") {
		t.Fatalf("all refresh result = %q", result)
	}
	if len(fake.downloadCalls()) != 2 {
		t.Fatalf("unexpected extra downloads: %+v", fake.downloadCalls())
	}

	// Per-theme HTTP refresh returns the single theme result.
	apiResp := env.request(http.MethodPost, "/api/recommend/refresh", map[string]any{"theme_id": "light"})
	env.expectStatus(apiResp, http.StatusOK)
	apiResult := decodeBody[SmartRecommendResult](t, apiResp)
	if apiResult.ThemeID != "light" || apiResult.Skipped != 1 || apiResult.Added != 0 {
		t.Fatalf("per-theme API result = %+v", apiResult)
	}

	// AI prompt included the theme name, keywords and per-theme count.
	mu.Lock()
	allPrompts := append([]string(nil), prompts...)
	mu.Unlock()
	foundKeyword := false
	for _, prompt := range allPrompts {
		if strings.Contains(prompt, "轻音乐") && strings.Contains(prompt, "钢琴, 放松") && strings.Contains(prompt, "1 首") {
			foundKeyword = true
		}
	}
	if !foundKeyword {
		t.Fatalf("prompts did not contain theme settings: %+v", allPrompts)
	}
	if strings.Contains(strings.Join(allPrompts, "\n"), "20:30") {
		t.Fatalf("schedule time unexpectedly sent to model")
	}
	_ = result
}

func TestAIRecommendThemeTimestamps(t *testing.T) {
	llm := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		content := `{"songs":[{"title":"晴天","artist":"周杰伦","reason":"热门"}]}`
		_ = json.NewEncoder(w).Encode(map[string]any{
			"choices": []map[string]any{{"message": map[string]any{"content": content}}},
		})
	}))
	defer llm.Close()
	fake := &recommendOnlineFake{t: t, results: map[string][]model.Track{
		"晴天": {onlineCandidate("1", "晴天", "周杰伦")},
	}}
	env := newTestEnv(t)
	env.srv.setOnline(fake)

	themePayload := func(extra map[string]any) map[string]any {
		payload := map[string]any{
			"id":               "hot",
			"name":             "热门歌曲",
			"directory":        "智能推荐/热门歌曲",
			"schedule_time":    "08:00",
			"schedule_mode":    "daily",
			"voice_command":    "刷新热门歌曲",
			"count":            1,
			"schedule_enabled": false,
		}
		for key, value := range extra {
			payload[key] = value
		}
		return payload
	}
	decodeThemes := func(resp apiResponse) []config.AIRecommendTheme {
		t.Helper()
		body := decodeBody[struct {
			Settings struct {
				AIRecommendThemes []config.AIRecommendTheme `json:"ai_recommend_themes"`
			} `json:"settings"`
		}](t, resp)
		return body.Settings.AIRecommendThemes
	}

	// Creating a theme records server-side creation time and ignores client
	// supplied timestamps.
	createResp := env.request(http.MethodPut, "/api/settings", map[string]any{
		"ai_api_url": llm.URL + "/v1",
		"ai_model":   "test-model",
		"ai_recommend_themes": []map[string]any{themePayload(map[string]any{
			"created_at":        "2000-01-01T00:00:00Z",
			"last_refreshed_at": "2000-01-01T00:00:00Z",
		})},
	})
	env.expectStatus(createResp, http.StatusOK)
	created := decodeThemes(createResp)[0]
	createdTime, err := time.Parse(time.RFC3339, created.CreatedAt)
	if err != nil || created.CreatedAt == "2000-01-01T00:00:00Z" {
		t.Fatalf("created_at = %q, err=%v", created.CreatedAt, err)
	}
	if created.LastRefreshedAt != "" {
		t.Fatalf("new theme last_refreshed_at = %q, want empty", created.LastRefreshedAt)
	}

	// Editing a theme keeps its creation time and cleared last-refresh time.
	editResp := env.request(http.MethodPut, "/api/settings", map[string]any{
		"ai_api_url": llm.URL + "/v1",
		"ai_model":   "test-model",
		"ai_recommend_themes": []map[string]any{themePayload(map[string]any{
			"keywords":          "周杰伦",
			"created_at":        "2001-01-01T00:00:00Z",
			"last_refreshed_at": "2001-01-01T00:00:00Z",
		})},
	})
	env.expectStatus(editResp, http.StatusOK)
	edited := decodeThemes(editResp)[0]
	if edited.CreatedAt != created.CreatedAt || edited.LastRefreshedAt != "" || edited.Keywords != "周杰伦" {
		t.Fatalf("edited theme timestamps = %+v, want created_at %q last_refreshed_at empty", edited, created.CreatedAt)
	}

	// A successful refresh records last_refreshed_at and exposes it via
	// /api/settings.
	refreshResp := env.request(http.MethodPost, "/api/recommend/refresh", map[string]any{"theme_id": "hot"})
	env.expectStatus(refreshResp, http.StatusOK)
	refreshed := env.store.Get().AIRecommendThemes[0]
	refreshedTime, err := time.Parse(time.RFC3339, refreshed.LastRefreshedAt)
	if err != nil || refreshedTime.Before(createdTime) {
		t.Fatalf("last_refreshed_at = %q (created %q): %v", refreshed.LastRefreshedAt, refreshed.CreatedAt, err)
	}
	settingsResp := env.request(http.MethodGet, "/api/settings", nil)
	env.expectStatus(settingsResp, http.StatusOK)
	fromSettings := decodeThemes(settingsResp)[0]
	if fromSettings.CreatedAt != created.CreatedAt || fromSettings.LastRefreshedAt != refreshed.LastRefreshedAt {
		t.Fatalf("settings theme timestamps = %+v, want created %q refreshed %q",
			fromSettings, created.CreatedAt, refreshed.LastRefreshedAt)
	}

	// A later edit preserves last_refreshed_at and creating a second theme
	// records a separate creation time with no refresh time.
	addResp := env.request(http.MethodPut, "/api/settings", map[string]any{
		"ai_api_url": llm.URL + "/v1",
		"ai_model":   "test-model",
		"ai_recommend_themes": []map[string]any{
			themePayload(map[string]any{
				"keywords":          "周杰伦",
				"last_refreshed_at": "2002-01-01T00:00:00Z",
			}),
			map[string]any{
				"id":               "light",
				"name":             "轻音乐",
				"directory":        "智能推荐/轻音乐",
				"schedule_time":    "09:00",
				"schedule_mode":    "daily",
				"voice_command":    "刷新轻音乐",
				"count":            2,
				"schedule_enabled": false,
			},
		},
	})
	env.expectStatus(addResp, http.StatusOK)
	themes := decodeThemes(addResp)
	if len(themes) != 2 {
		t.Fatalf("themes = %+v", themes)
	}
	if themes[0].CreatedAt != created.CreatedAt || themes[0].LastRefreshedAt != refreshed.LastRefreshedAt {
		t.Fatalf("existing theme timestamps changed after edit: %+v", themes[0])
	}
	if _, err := time.Parse(time.RFC3339, themes[1].CreatedAt); err != nil || themes[1].LastRefreshedAt != "" {
		t.Fatalf("new second theme timestamps = %+v, err=%v", themes[1], err)
	}
}

func TestRefreshSmartRecommendationsRespectsMaxSongs(t *testing.T) {
	setup := func(t *testing.T, maxSongs, existing int) (*testEnv, *recommendOnlineFake, *int, *httptest.Server) {
		t.Helper()
		llmCalls := 0
		llm := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			llmCalls++
			content := `{"songs":[{"title":"新歌一","artist":"歌手"},{"title":"新歌二","artist":"歌手"}]}`
			_ = json.NewEncoder(w).Encode(map[string]any{
				"choices": []map[string]any{{"message": map[string]any{"content": content}}},
			})
		}))
		t.Cleanup(llm.Close)
		fake := &recommendOnlineFake{t: t, results: map[string][]model.Track{
			"新歌一": {onlineCandidate("101", "新歌一", "歌手")},
			"新歌二": {onlineCandidate("102", "新歌二", "歌手")},
		}}
		env := newTestEnv(t)
		env.srv.setOnline(fake)
		dir := filepath.Join(env.musicDir, "智能推荐")
		if err := os.MkdirAll(dir, 0o755); err != nil {
			t.Fatal(err)
		}
		for i := 0; i < existing; i++ {
			writeWAV(t, filepath.Join(dir, fmt.Sprintf("旧歌%d-歌手.wav", i+1)), 8000, 800)
		}
		if err := env.srv.getLibrary().Scan(context.Background()); err != nil {
			t.Fatalf("scan existing files: %v", err)
		}
		if _, err := env.store.Update(func(c *config.Config) error {
			c.AIAPIURL = llm.URL + "/v1"
			c.AIModel = "m"
			c.AIRecommendThemes = []config.AIRecommendTheme{{
				ID:           "hot",
				Name:         "热门歌曲",
				Directory:    "智能推荐",
				ScheduleTime: "08:00",
				VoiceCommand: "刷新热门歌曲",
				Count:        3,
				MaxSongs:     maxSongs,
			}}
			return nil
		}); err != nil {
			t.Fatal(err)
		}
		return env, fake, &llmCalls, llm
	}

	t.Run("reached max skips AI and new songs", func(t *testing.T) {
		env, fake, llmCalls, _ := setup(t, 2, 2)
		result, err := env.srv.refreshSmartRecommendationTheme(context.Background(), "hot", "test")
		if err != nil {
			t.Fatalf("refresh: %v", err)
		}
		if result.Total != 0 || result.Added != 0 || result.Skipped != 0 || result.Failed != 0 {
			t.Fatalf("result = %+v", result)
		}
		if !strings.Contains(result.Message, "最大歌曲数量（2 首）") || !strings.Contains(result.Message, "不再推荐新歌") {
			t.Fatalf("message = %q", result.Message)
		}
		if *llmCalls != 0 {
			t.Fatalf("llm calls = %d, want 0", *llmCalls)
		}
		if len(fake.downloadCalls()) != 0 {
			t.Fatalf("downloads = %+v", fake.downloadCalls())
		}

		resp := env.request(http.MethodPost, "/api/recommend/refresh", map[string]any{"theme_id": "hot"})
		env.expectStatus(resp, http.StatusOK)
		apiResult := decodeBody[SmartRecommendResult](t, resp)
		if !strings.Contains(apiResult.Message, "不再推荐新歌") {
			t.Fatalf("api message = %q", apiResult.Message)
		}
	})

	t.Run("caps additions to remaining slots", func(t *testing.T) {
		env, fake, llmCalls, _ := setup(t, 3, 2)
		result, err := env.srv.refreshSmartRecommendationTheme(context.Background(), "hot", "test")
		if err != nil {
			t.Fatalf("refresh: %v", err)
		}
		if *llmCalls != 1 || result.Total != 2 || result.Added != 1 || result.Skipped != 0 || result.Failed != 0 {
			t.Fatalf("result = %+v, llm calls = %d", result, *llmCalls)
		}
		if !strings.Contains(result.Message, "最大歌曲数量（3 首）") {
			t.Fatalf("message = %q", result.Message)
		}
		if len(fake.downloadCalls()) != 1 {
			t.Fatalf("downloads = %+v", fake.downloadCalls())
		}
		entries, err := os.ReadDir(filepath.Join(env.musicDir, "智能推荐"))
		if err != nil {
			t.Fatal(err)
		}
		if len(entries) != 3 {
			t.Fatalf("playlist has %d files, want 3", len(entries))
		}
	})
}
