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
	"sync/atomic"
	"testing"

	"minihomemusic/internal/config"
	"minihomemusic/internal/model"
)

func TestResolveAIEndpoint(t *testing.T) {
	cases := []struct {
		raw  string
		want string
	}{
		{"https://api.openai.com/v1/chat/completions", "https://api.openai.com/v1/chat/completions"},
		{"https://api.openai.com/v1", "https://api.openai.com/v1/chat/completions"},
		{"https://api.openai.com/v1/", "https://api.openai.com/v1/chat/completions"},
		{"https://api.deepseek.com", "https://api.deepseek.com/chat/completions"},
		{"http://127.0.0.1:11434/v1", "http://127.0.0.1:11434/v1/chat/completions"},
	}
	for _, tc := range cases {
		got, err := resolveAIEndpoint(tc.raw)
		if err != nil || got != tc.want {
			t.Errorf("resolveAIEndpoint(%q) = %q, %v; want %q", tc.raw, got, err, tc.want)
		}
	}
	for _, bad := range []string{"", "ftp://x/v1", "not-a-url"} {
		if _, err := resolveAIEndpoint(bad); err == nil {
			t.Errorf("resolveAIEndpoint(%q) expected error", bad)
		}
	}
}

func TestParseAISelection(t *testing.T) {
	candidates := []model.Track{
		{Title: "晴天", Artist: "A"},
		{Title: "晴天", Artist: "周杰伦"},
	}
	cases := []struct {
		name    string
		content string
		index   int
		reason  string
		wantErr bool
	}{
		{name: "plain", content: `{"index": 2, "reason": "原唱匹配"}`, index: 1, reason: "原唱匹配"},
		{name: "fenced prose", content: "好的：\n```json\n{\"index\": \"1\", \"reason\": \"ok\"}\n```", index: 0, reason: "ok"},
		{name: "no match", content: `{"index": -1, "reason": "候选中没有原唱"}`, index: -1, reason: "候选中没有原唱"},
		{name: "title fallback", content: `{"title": "晴天", "reason": "title"}`, index: 0, reason: "title"},
		{name: "out of range", content: `{"index": 3}`, wantErr: true},
		{name: "zero invalid", content: `{"index": 0}`, wantErr: true},
		{name: "missing index", content: `{"reason": "nope"}`, wantErr: true},
		{name: "not json", content: "I think the second one", wantErr: true},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			index, reason, err := parseAISelection(tc.content, candidates)
			if tc.wantErr {
				if err == nil {
					t.Fatalf("expected error, got index=%d reason=%q", index, reason)
				}
				return
			}
			if err != nil || index != tc.index || reason != tc.reason {
				t.Fatalf("parseAISelection = (%d, %q, %v), want (%d, %q)", index, reason, err, tc.index, tc.reason)
			}
		})
	}
}

func TestSelectTrackWithAIOpenAIRequest(t *testing.T) {
	var called atomic.Int32
	llm := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		called.Add(1)
		if r.Method != http.MethodPost || r.URL.Path != "/v1/chat/completions" {
			t.Errorf("unexpected request %s %s", r.Method, r.URL.Path)
		}
		if r.Header.Get("Authorization") != "Bearer test-key" {
			t.Errorf("Authorization = %q", r.Header.Get("Authorization"))
		}
		if !strings.HasPrefix(r.Header.Get("User-Agent"), "MiniHomeMusic/") {
			t.Errorf("User-Agent = %q", r.Header.Get("User-Agent"))
		}
		if session := r.Header.Get("x-opencode-session"); session == "" || !strings.HasPrefix(session, "minihomemusic-") {
			t.Errorf("x-opencode-session = %q", session)
		}
		body, _ := io.ReadAll(r.Body)
		var req struct {
			Model    string `json:"model"`
			Stream   bool   `json:"stream"`
			Messages []struct {
				Role    string `json:"role"`
				Content string `json:"content"`
			} `json:"messages"`
		}
		if err := json.Unmarshal(body, &req); err != nil {
			t.Fatalf("request json: %v", err)
		}
		if req.Model != "test-model" || req.Stream {
			t.Errorf("request model/stream = %q/%v", req.Model, req.Stream)
		}
		if len(req.Messages) != 2 || !strings.Contains(req.Messages[1].Content, "晴天") ||
			!strings.Contains(req.Messages[1].Content, "周杰伦") || !strings.Contains(req.Messages[1].Content, "网易云") {
			t.Errorf("messages = %+v", req.Messages)
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = io.WriteString(w, "{\"choices\":[{\"message\":{\"role\":\"assistant\",\"content\":\"```json\\n{\\\"index\\\":2,\\\"reason\\\":\\\"歌手匹配\\\"}\\n```\"}}]}")
	}))
	defer llm.Close()
	server := &Server{}
	candidates := []model.Track{
		{Title: "晴天", Artist: "其他人", Provider: "网易云"},
		{Title: "晴天", Artist: "周杰伦", Provider: "网易云"},
	}
	idx, reason, err := server.selectTrackWithAI(context.Background(), config.Config{
		AIAPIURL: llm.URL + "/v1",
		AIAPIKey: "test-key",
		AIModel:  "test-model",
	}, "晴天", candidates)
	if err != nil || idx != 1 || reason != "歌手匹配" {
		t.Fatalf("selectTrackWithAI = (%d, %q, %v)", idx, reason, err)
	}
	if called.Load() != 1 {
		t.Fatalf("llm called %d times", called.Load())
	}
}

func TestSelectTrackWithAIArrayContentAndErrors(t *testing.T) {
	llm := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Query().Get("fail") == "1" {
			http.Error(w, "bad key", http.StatusUnauthorized)
			return
		}
		// Some OpenAI-compatible servers return content parts.
		_, _ = io.WriteString(w, `{"choices":[{"message":{"content":[{"type":"text","text":"{\"index\": 1, \"reason\": \"ok\"}"}]}}]}`)
	}))
	defer llm.Close()
	server := &Server{}
	candidates := []model.Track{{Title: "Song", Artist: "Artist"}}
	idx, _, err := server.selectTrackWithAI(context.Background(), config.Config{
		AIAPIURL: llm.URL + "/v1/chat/completions",
		AIModel:  "m",
	}, "Song", candidates)
	if err != nil || idx != 0 {
		t.Fatalf("array content = (%d, %v)", idx, err)
	}
	_, _, err = server.selectTrackWithAI(context.Background(), config.Config{
		AIAPIURL: llm.URL + "/v1/chat/completions?fail=1",
		AIModel:  "m",
	}, "Song", candidates)
	if err == nil || !strings.Contains(err.Error(), "HTTP 401") {
		t.Fatalf("error = %v, want HTTP 401", err)
	}
}

func TestVoiceAutoDownloadUsesAISelection(t *testing.T) {
	llm := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		if !strings.Contains(string(body), "Wrong Artist") || !strings.Contains(string(body), "Right Artist") {
			t.Errorf("llm prompt missing candidates: %s", body)
		}
		_, _ = io.WriteString(w, `{"choices":[{"message":{"content":"{\"index\": 2, \"reason\": \"原唱\"}"}}]}`)
	}))
	defer llm.Close()
	fake := &fakeOnlineService{t: t, results: []model.Track{
		onlineCandidate("1", "晴天", "Wrong Artist"),
		onlineCandidate("2", "晴天", "Right Artist"),
	}}
	env, _, cfg := setupVoiceAutoEnv(t, fake)
	if _, err := env.store.Update(func(c *config.Config) error {
		c.AISelectEnabled = true
		c.AIAPIURL = llm.URL + "/v1"
		c.AIAPIKey = "key"
		c.AIModel = "test-model"
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	cfg = env.store.Get()
	intent, result, err := env.srv.handleVoiceQuery(context.Background(), model.Device{DID: "did-1", DeviceID: "dev-1"}, "播放本地歌曲 晴天", cfg)
	if err != nil {
		t.Fatalf("handleVoiceQuery: %v", err)
	}
	if intent != "play_song" || !strings.Contains(result, "Right Artist") {
		t.Fatalf("intent/result = %q / %q", intent, result)
	}
	downloads := fake.downloadCalls()
	if len(downloads) != 1 || downloads[0].BaseName != "晴天-Right Artist" {
		t.Fatalf("downloads = %+v", downloads)
	}
	if _, err := os.Stat(filepath.Join(env.musicDir, "自动下载", "晴天-Right Artist.wav")); err != nil {
		t.Fatalf("downloaded file missing: %v", err)
	}
}

func TestVoiceAutoDownloadAISelectionNoMatchAndFallback(t *testing.T) {
	t.Run("explicit no match skips download", func(t *testing.T) {
		llm := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			_, _ = fmt.Fprint(w, "{\"choices\":[{\"message\":{\"content\":\"{\\\"index\\\": -1, \\\"reason\\\": \\\"都不像\\\"}\"}}]}")
		}))
		defer llm.Close()
		fake := &fakeOnlineService{t: t, results: []model.Track{onlineCandidate("1", "晴天", "Other")}}
		env, _, cfg := setupVoiceAutoEnv(t, fake)
		if _, err := env.store.Update(func(c *config.Config) error {
			c.AISelectEnabled = true
			c.AIAPIURL = llm.URL + "/v1"
			c.AIModel = "m"
			return nil
		}); err != nil {
			t.Fatal(err)
		}
		_, _, err := env.srv.handleVoiceQuery(context.Background(), model.Device{DID: "did-1", DeviceID: "dev-1"}, "播放本地歌曲 晴天", env.store.Get())
		if err == nil || !strings.Contains(err.Error(), "AI 未在搜索结果中选出") {
			t.Fatalf("err = %v", err)
		}
		if calls := fake.downloadCalls(); len(calls) != 0 {
			t.Fatalf("unexpected downloads: %+v", calls)
		}
		_ = cfg
	})
	t.Run("llm failure falls back to heuristic", func(t *testing.T) {
		llm := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			http.Error(w, "unavailable", http.StatusServiceUnavailable)
		}))
		defer llm.Close()
		fake := &fakeOnlineService{t: t, results: []model.Track{onlineCandidate("1", "晴天", "First Artist")}}
		env, _, _ := setupVoiceAutoEnv(t, fake)
		if _, err := env.store.Update(func(c *config.Config) error {
			c.AISelectEnabled = true
			c.AIAPIURL = llm.URL + "/v1"
			c.AIModel = "m"
			return nil
		}); err != nil {
			t.Fatal(err)
		}
		_, result, err := env.srv.handleVoiceQuery(context.Background(), model.Device{DID: "did-1", DeviceID: "dev-1"}, "播放本地歌曲 晴天", env.store.Get())
		if err != nil || !strings.Contains(result, "First Artist") {
			t.Fatalf("fallback result = %q, err=%v", result, err)
		}
		if calls := fake.downloadCalls(); len(calls) != 1 {
			t.Fatalf("fallback downloads = %+v", calls)
		}
	})
}

func TestAISettingsAPIWriteOnlyKey(t *testing.T) {
	env := newTestEnv(t)
	bad := env.request(http.MethodPut, "/api/settings", map[string]any{"ai_select_enabled": true})
	env.expectStatus(bad, http.StatusBadRequest)
	if !strings.Contains(string(bad.Body), "AI 接口地址") {
		t.Fatalf("bad AI settings body = %q", bad.Body)
	}
	valid := env.request(http.MethodPut, "/api/settings", map[string]any{
		"ai_select_enabled": true,
		"ai_api_url":        "https://api.example.com/v1",
		"ai_api_key":        "sk-secret-value",
		"ai_model":          "demo-model",
	})
	env.expectStatus(valid, http.StatusOK)
	if strings.Contains(string(valid.Body), "sk-secret-value") {
		t.Fatalf("settings response leaked API key: %s", valid.Body)
	}
	body := decodeBody[struct {
		Settings struct {
			AISelectEnabled bool   `json:"ai_select_enabled"`
			AIAPIURL        string `json:"ai_api_url"`
			AIAPIKeySet     bool   `json:"ai_api_key_set"`
			AIModel         string `json:"ai_model"`
		} `json:"settings"`
	}](t, valid)
	if !body.Settings.AISelectEnabled || body.Settings.AIAPIURL != "https://api.example.com/v1" ||
		!body.Settings.AIAPIKeySet || body.Settings.AIModel != "demo-model" {
		t.Fatalf("AI settings response = %+v", body.Settings)
	}
	// Empty API key in a later patch leaves the stored key unchanged.
	env.expectStatus(env.request(http.MethodPut, "/api/settings", map[string]any{
		"ai_select_enabled": true,
		"ai_api_url":        "https://api.example.com/v1/chat/completions",
		"ai_api_key":        "",
		"ai_model":          "demo-model-2",
	}), http.StatusOK)
	got := env.store.Get()
	if got.AIAPIKey != "sk-secret-value" || got.AIModel != "demo-model-2" {
		t.Fatalf("stored AI config after empty key patch = %+v", got)
	}
}

func TestAITestEndpoint(t *testing.T) {
	llm := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/v1/chat/completions" {
			http.NotFound(w, r)
			return
		}
		if r.Header.Get("Authorization") != "Bearer test-key" {
			http.Error(w, `{"error":{"message":"invalid api key"}}`, http.StatusUnauthorized)
			return
		}
		body, _ := io.ReadAll(r.Body)
		var req struct {
			Model    string `json:"model"`
			Messages []struct {
				Role    string `json:"role"`
				Content string `json:"content"`
			} `json:"messages"`
		}
		_ = json.Unmarshal(body, &req)
		if req.Model != "test-model" || len(req.Messages) != 2 || !strings.Contains(req.Messages[1].Content, "OK") {
			t.Errorf("test request = %+v", req)
		}
		_, _ = io.WriteString(w, `{"choices":[{"message":{"role":"assistant","content":"OK"}}]}`)
	}))
	defer llm.Close()
	env := newTestEnv(t)

	// Missing URL / model validation.
	env.expectStatus(env.request(http.MethodPost, "/api/ai/test", map[string]any{}), http.StatusBadRequest)
	env.expectStatus(env.request(http.MethodPost, "/api/ai/test", map[string]any{
		"ai_api_url": "ftp://bad",
		"ai_model":   "m",
	}), http.StatusBadRequest)

	// Unsaved form values can be tested directly without persisting them.
	resp := env.request(http.MethodPost, "/api/ai/test", map[string]any{
		"ai_api_url": llm.URL + "/v1",
		"ai_api_key": "test-key",
		"ai_model":   "test-model",
	})
	env.expectStatus(resp, http.StatusOK)
	if strings.Contains(string(resp.Body), "test-key") {
		t.Fatalf("test response leaked API key: %s", resp.Body)
	}
	body := decodeBody[struct {
		OK        bool   `json:"ok"`
		Message   string `json:"message"`
		Model     string `json:"model"`
		Reply     string `json:"reply"`
		LatencyMs int64  `json:"latency_ms"`
	}](t, resp)
	if !body.OK || body.Model != "test-model" || body.Reply != "OK" || body.Message == "" || body.LatencyMs < 0 {
		t.Fatalf("AI test response = %+v", body)
	}
	if saved := env.store.Get(); saved.AIAPIURL != "" || saved.AIAPIKey != "" {
		t.Fatalf("AI test unexpectedly persisted unsaved values: %+v", saved)
	}

	// Saved configuration can be tested with an empty key (reuses stored key).
	if _, err := env.store.Update(func(c *config.Config) error {
		c.AIAPIURL = llm.URL + "/v1"
		c.AIAPIKey = "test-key"
		c.AIModel = "test-model"
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	env.expectStatus(env.request(http.MethodPost, "/api/ai/test", nil), http.StatusOK)

	// Upstream auth failure surfaces a useful error without leaking the key.
	failResp := env.request(http.MethodPost, "/api/ai/test", map[string]any{
		"ai_api_url": llm.URL + "/v1",
		"ai_api_key": "bad-key-secret",
		"ai_model":   "test-model",
	})
	env.expectStatus(failResp, http.StatusBadGateway)
	if !strings.Contains(string(failResp.Body), "AI 配置检测失败") || strings.Contains(string(failResp.Body), "bad-key-secret") {
		t.Fatalf("failed AI test body = %q", failResp.Body)
	}
}

func TestAIRecommendSettingsAPI(t *testing.T) {
	env := newTestEnv(t)
	env.expectStatus(env.request(http.MethodPut, "/api/settings", map[string]any{
		"ai_recommend_themes": []map[string]any{{
			"id": "theme-light", "name": "轻音乐", "directory": "智能推荐/轻音乐",
			"schedule_time": "08:00", "voice_command": "刷新轻音乐", "count": 3,
			"schedule_enabled": true,
		}},
	}), http.StatusBadRequest)
	themes := []map[string]any{
		{
			"id":                     "theme-light",
			"name":                   "轻音乐",
			"keywords":               "钢琴, 放松",
			"directory":              "智能推荐/轻音乐",
			"schedule_time":          "08:00,20:30",
			"schedule_mode":          "weekdays",
			"schedule_weekdays":      []int{5, 1, 3, 3},
			"schedule_interval_days": 2,
			"schedule_start_date":    "2026-12-20",
			"voice_command":          "刷新轻音乐",
			"count":                  12,
			"max_songs":              120,
			"schedule_enabled":       true,
		},
	}
	resp := env.request(http.MethodPut, "/api/settings", map[string]any{
		"ai_api_url":          "https://api.example.com/v1",
		"ai_model":            "demo-model",
		"ai_recommend_themes": themes,
	})
	env.expectStatus(resp, http.StatusOK)
	body := decodeBody[struct {
		Settings struct {
			AIRecommendThemes []config.AIRecommendTheme `json:"ai_recommend_themes"`
		} `json:"settings"`
	}](t, resp)
	if len(body.Settings.AIRecommendThemes) != 1 {
		t.Fatalf("recommend settings = %+v", body.Settings)
	}
	got := body.Settings.AIRecommendThemes[0]
	if got.ID != "theme-light" || got.Name != "轻音乐" || got.Keywords != "钢琴, 放松" ||
		got.Directory != "智能推荐/轻音乐" || got.ScheduleTime != "08:00,20:30" ||
		got.ScheduleMode != "weekdays" || len(got.ScheduleWeekdays) != 3 ||
		got.ScheduleWeekdays[0] != 1 || got.ScheduleWeekdays[1] != 3 || got.ScheduleWeekdays[2] != 5 ||
		got.VoiceCommand != "刷新轻音乐" || got.Count != 12 || got.MaxSongs != 120 || !got.ScheduleEnabled {
		t.Fatalf("theme = %+v", got)
	}
	// Duplicate directories, duplicate voice commands and bad schedules are rejected.
	env.expectStatus(env.request(http.MethodPut, "/api/settings", map[string]any{
		"ai_api_url": "https://api.example.com/v1",
		"ai_model":   "demo-model",
		"ai_recommend_themes": []map[string]any{
			{"id": "a", "name": "A", "directory": "智能推荐/同一", "schedule_time": "08:00", "voice_command": "刷新A", "count": 3, "schedule_enabled": false},
			{"id": "b", "name": "B", "directory": "智能推荐/同一", "schedule_time": "09:00", "voice_command": "刷新B", "count": 3, "schedule_enabled": false},
		},
	}), http.StatusBadRequest)
	env.expectStatus(env.request(http.MethodPut, "/api/settings", map[string]any{
		"ai_api_url": "https://api.example.com/v1",
		"ai_model":   "demo-model",
		"ai_recommend_themes": []map[string]any{
			{"id": "a", "name": "A", "directory": "智能推荐/A", "schedule_time": "25:99", "voice_command": "刷新A", "count": 3, "schedule_enabled": false},
		},
	}), http.StatusBadRequest)
	env.expectStatus(env.request(http.MethodPut, "/api/settings", map[string]any{
		"ai_api_url": "https://api.example.com/v1",
		"ai_model":   "demo-model",
		"ai_recommend_themes": []map[string]any{
			{"id": "a", "name": "A", "directory": "智能推荐/A", "schedule_time": "08:00", "schedule_mode": "weekdays", "schedule_weekdays": []int{}, "voice_command": "刷新A", "count": 3, "schedule_enabled": false},
		},
	}), http.StatusBadRequest)
	env.expectStatus(env.request(http.MethodPut, "/api/settings", map[string]any{
		"ai_api_url": "https://api.example.com/v1",
		"ai_model":   "demo-model",
		"ai_recommend_themes": []map[string]any{
			{"id": "a", "name": "A", "directory": "智能推荐/A", "schedule_time": "08:00", "schedule_mode": "interval", "schedule_interval_days": 0, "voice_command": "刷新A", "count": 3, "schedule_enabled": false},
		},
	}), http.StatusBadRequest)
	env.expectStatus(env.request(http.MethodPut, "/api/settings", map[string]any{
		"ai_api_url": "https://api.example.com/v1",
		"ai_model":   "demo-model",
		"ai_recommend_themes": []map[string]any{
			{"id": "a", "name": "A", "directory": "智能推荐/A", "schedule_time": "08:00", "voice_command": "刷新A", "count": 3, "max_songs": 10000, "schedule_enabled": false},
		},
	}), http.StatusBadRequest)

	intervalResp := env.request(http.MethodPut, "/api/settings", map[string]any{
		"ai_api_url": "https://api.example.com/v1",
		"ai_model":   "demo-model",
		"ai_recommend_themes": []map[string]any{{
			"id":                     "a",
			"name":                   "英文歌曲",
			"directory":              "英文歌曲",
			"schedule_time":          "09:30",
			"schedule_mode":          "interval",
			"schedule_interval_days": 4,
			"schedule_start_date":    "2027-01-01",
			"voice_command":          "刷新英文歌曲",
			"count":                  3,
			"schedule_enabled":       false,
		}},
	})
	env.expectStatus(intervalResp, http.StatusOK)
	intervalBody := decodeBody[struct {
		Settings struct {
			AIRecommendThemes []config.AIRecommendTheme `json:"ai_recommend_themes"`
		} `json:"settings"`
	}](t, intervalResp)
	intervalTheme := intervalBody.Settings.AIRecommendThemes[0]
	if intervalTheme.ScheduleMode != "interval" || intervalTheme.ScheduleIntervalDays != 4 ||
		intervalTheme.ScheduleStartDate != "2027-01-01" ||
		intervalTheme.MaxSongs != config.DefaultAIRecommendMaxSongs {
		t.Fatalf("interval theme = %+v", intervalTheme)
	}
}
