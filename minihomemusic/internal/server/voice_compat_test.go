package server

import (
	"context"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"minihomemusic/internal/config"
	"minihomemusic/internal/model"
	"minihomemusic/internal/player"
)

func TestVoicePlaySongPrefixVariants(t *testing.T) {
	fake := &fakeOnlineService{t: t}
	env, _, cfg := setupVoiceAutoEnv(t, fake)
	writeWAV(t, filepath.Join(env.musicDir, "本地", "卡农-Pachelbel.wav"), 8000, 800)
	env.scan()
	device := model.Device{DID: "did-1", DeviceID: "dev-1"}

	for _, tc := range []struct {
		query  string
		intent string
	}{
		{"播放歌曲 卡农", "play_song"},
		{"播放音乐 卡农", "play_song"},
		{"播放 卡农", "play_flexible"},
	} {
		intent, result, err := env.srv.handleVoiceQuery(context.Background(), device, tc.query, cfg)
		if err != nil {
			t.Fatalf("%q: %v", tc.query, err)
		}
		if intent != tc.intent || !strings.Contains(result, "播放本地歌曲") || !strings.Contains(result, "卡农") {
			t.Fatalf("%q intent/result = %q / %q", tc.query, intent, result)
		}
	}
	if calls := fake.searchCalls(); len(calls) != 0 {
		t.Fatalf("local matches unexpectedly searched online: %v", calls)
	}
}

func TestVoiceFlexiblePlayPrefersSongThenPlaylistThenOnline(t *testing.T) {
	fake := &fakeOnlineService{
		t:       t,
		results: []model.Track{onlineCandidate("2001", "起风了", "买辣椒也用券")},
	}
	env, _, cfg := setupVoiceAutoEnv(t, fake)
	writeWAV(t, filepath.Join(env.musicDir, "本地", "卡农-Pachelbel.wav"), 8000, 800)
	writeWAV(t, filepath.Join(env.musicDir, "卡农", "别的歌-别人.wav"), 8000, 800)
	writeWAV(t, filepath.Join(env.musicDir, "纯音乐", "月光-久石让.wav"), 8000, 800)
	env.scan()
	device := model.Device{DID: "did-1", DeviceID: "dev-1"}

	// Local song wins even when a playlist with the same name exists.
	intent, result, err := env.srv.handleVoiceQuery(context.Background(), device, "播放 卡农", cfg)
	if err != nil {
		t.Fatalf("play song fallback: %v", err)
	}
	if intent != "play_flexible" || !strings.Contains(result, "播放本地歌曲") || !strings.Contains(result, "卡农") {
		t.Fatalf("song fallback intent/result = %q / %q", intent, result)
	}
	if state := env.srv.player.State(); state.Track == nil || state.Track.Title != "卡农" {
		t.Fatalf("song fallback player state = %+v", state)
	}

	// No matching song: try a local playlist.
	intent, result, err = env.srv.handleVoiceQuery(context.Background(), device, "播放 纯音乐", cfg)
	if err != nil {
		t.Fatalf("play playlist fallback: %v", err)
	}
	if intent != "play_flexible" || !strings.Contains(result, "播放本地歌单") || !strings.Contains(result, "纯音乐") {
		t.Fatalf("playlist fallback intent/result = %q / %q", intent, result)
	}
	if state := env.srv.player.State(); state.Track == nil || state.Track.Title != "月光" {
		t.Fatalf("playlist fallback player state = %+v", state)
	}
	if calls := fake.searchCalls(); len(calls) != 0 {
		t.Fatalf("playlist fallback unexpectedly searched online: %v", calls)
	}

	// Neither local song nor playlist: search online, download and play.
	intent, result, err = env.srv.handleVoiceQuery(context.Background(), device, "播放 起风了", cfg)
	if err != nil {
		t.Fatalf("play online fallback: %v", err)
	}
	if intent != "play_flexible" || !strings.Contains(result, "自动搜索下载并播放") || !strings.Contains(result, "起风了") {
		t.Fatalf("online fallback intent/result = %q / %q", intent, result)
	}
	if calls := fake.searchCalls(); len(calls) != 1 || calls[0] != "起风了" {
		t.Fatalf("online fallback search calls = %v", calls)
	}
	if _, err := os.Stat(filepath.Join(env.musicDir, "自动下载", "起风了-买辣椒也用券.wav")); err != nil {
		t.Fatalf("downloaded fallback file missing: %v", err)
	}
}

func TestVoicePlayWithoutSongNameRandomlyPlaysAll(t *testing.T) {
	env, _, cfg := setupVoiceAutoEnv(t, &fakeOnlineService{t: t})
	writeWAV(t, filepath.Join(env.musicDir, "本地", "卡农-Pachelbel.wav"), 8000, 800)
	writeWAV(t, filepath.Join(env.musicDir, "本地", "晴天-周杰伦.wav"), 8000, 800)
	env.scan()
	device := model.Device{DID: "did-1", DeviceID: "dev-1"}

	for _, tc := range []struct {
		phrase string
		intent string
	}{
		{"播放音乐", "play_song"},
		{"播放歌曲", "play_song"},
		{"播放", "play_flexible"},
	} {
		intent, result, err := env.srv.handleVoiceQuery(context.Background(), device, tc.phrase, cfg)
		if err != nil {
			t.Fatalf("%q: %v", tc.phrase, err)
		}
		if intent != tc.intent || !strings.Contains(result, "随机播放全部歌曲（2 首）") {
			t.Fatalf("%q intent/result = %q / %q", tc.phrase, intent, result)
		}
		state := env.srv.player.State()
		if !state.Playing || state.Track == nil || len(state.Queue) != 2 || state.Mode != player.ModeShuffle {
			t.Fatalf("%q player state = %+v", tc.phrase, state)
		}
	}
}

func TestVoiceArtistPlaybackResolution(t *testing.T) {
	device := model.Device{DID: "did-1", DeviceID: "dev-1"}

	t.Run("playlist name first", func(t *testing.T) {
		env, _, cfg := setupVoiceAutoEnv(t, &fakeOnlineService{t: t})
		writeWAV(t, filepath.Join(env.musicDir, "周杰伦", "晴天-周杰伦.wav"), 8000, 800)
		writeWAV(t, filepath.Join(env.musicDir, "其他", "七里香-周杰伦.wav"), 8000, 800)
		env.scan()
		intent, result, err := env.srv.handleVoiceQuery(context.Background(), device, "播放周杰伦的歌", cfg)
		if err != nil {
			t.Fatalf("playlist match: %v", err)
		}
		if intent != "play_artist" || !strings.Contains(result, "播放歌单") || !strings.Contains(result, "周杰伦") {
			t.Fatalf("playlist match intent/result = %q / %q", intent, result)
		}
		if state := env.srv.player.State(); state.Track == nil || state.Track.Title != "晴天" {
			t.Fatalf("playlist match player state = %+v", state)
		}
	})

	t.Run("local artist fallback", func(t *testing.T) {
		fake := &fakeOnlineService{t: t}
		env, _, cfg := setupVoiceAutoEnv(t, fake)
		writeWAV(t, filepath.Join(env.musicDir, "其他", "七里香-周杰伦.wav"), 8000, 800)
		writeWAV(t, filepath.Join(env.musicDir, "其他", "稻香-周杰伦.wav"), 8000, 800)
		env.scan()
		intent, result, err := env.srv.handleVoiceQuery(context.Background(), device, "播放周杰伦的歌", cfg)
		if err != nil {
			t.Fatalf("artist fallback: %v", err)
		}
		if intent != "play_artist" || !strings.Contains(result, "播放 周杰伦 的歌曲（2 首）") {
			t.Fatalf("artist fallback intent/result = %q / %q", intent, result)
		}
		state := env.srv.player.State()
		if state.Track == nil || (state.Track.Title != "七里香" && state.Track.Title != "稻香") || len(state.Queue) != 2 {
			t.Fatalf("artist fallback player state = %+v", state)
		}
		if calls := fake.searchCalls(); len(calls) != 0 {
			t.Fatalf("artist fallback unexpectedly searched online: %v", calls)
		}
	})

	t.Run("online fallback", func(t *testing.T) {
		fake := &fakeOnlineService{
			t:       t,
			results: []model.Track{onlineCandidate("3001", "晴天", "周杰伦")},
		}
		env, _, cfg := setupVoiceAutoEnv(t, fake)
		writeWAV(t, filepath.Join(env.musicDir, "其他", "别的歌-别人.wav"), 8000, 800)
		env.scan()
		intent, result, err := env.srv.handleVoiceQuery(context.Background(), device, "播放周杰伦的歌", cfg)
		if err != nil {
			t.Fatalf("online artist fallback: %v", err)
		}
		if intent != "play_artist" || !strings.Contains(result, "自动搜索下载并播放") || !strings.Contains(result, "晴天") {
			t.Fatalf("online artist fallback intent/result = %q / %q", intent, result)
		}
		if calls := fake.searchCalls(); len(calls) != 1 || calls[0] != "周杰伦" {
			t.Fatalf("online artist fallback search calls = %v", calls)
		}
	})
}

func TestVoicePlaylistUsesConfiguredStartAndMode(t *testing.T) {
	env, _, _ := setupVoiceAutoEnv(t, &fakeOnlineService{t: t})
	writeWAV(t, filepath.Join(env.musicDir, "纯音乐", "A-Alpha.wav"), 8000, 800)
	writeWAV(t, filepath.Join(env.musicDir, "纯音乐", "B-Beta.wav"), 8000, 800)
	writeWAV(t, filepath.Join(env.musicDir, "纯音乐", "C-Gamma.wav"), 8000, 800)
	env.scan()
	device := model.Device{DID: "did-1", DeviceID: "dev-1"}

	if _, err := env.store.Update(func(c *config.Config) error {
		c.PlaylistStartMode = "first"
		c.PlaylistPlayMode = "repeat_all"
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	cfg := env.store.Get()
	intent, result, err := env.srv.handleVoiceQuery(context.Background(), device, "播放歌单 纯音乐", cfg)
	if err != nil {
		t.Fatalf("first/repeat_all playlist playback: %v", err)
	}
	if intent != "play_playlist" || !strings.Contains(result, "纯音乐") {
		t.Fatalf("playlist intent/result = %q / %q", intent, result)
	}
	state := env.srv.player.State()
	if state.Mode != player.ModeRepeatAll || !state.Playing || state.Track == nil || state.Track.Title != "A" || state.Index != 0 {
		t.Fatalf("first/repeat_all playlist state = %+v", state)
	}

	if _, err := env.store.Update(func(c *config.Config) error {
		c.PlaylistStartMode = "random"
		c.PlaylistPlayMode = "shuffle"
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	cfg = env.store.Get()
	intent, result, err = env.srv.handleVoiceQuery(context.Background(), device, "播放 纯音乐", cfg)
	if err != nil {
		t.Fatalf("random/shuffle playlist playback: %v", err)
	}
	if intent != "play_flexible" || !strings.Contains(result, "纯音乐") {
		t.Fatalf("playlist fallback intent/result = %q / %q", intent, result)
	}
	state = env.srv.player.State()
	if state.Mode != player.ModeShuffle || !state.Playing || state.Track == nil || len(state.Queue) != 3 || state.Index < 0 || state.Index >= 3 {
		t.Fatalf("random/shuffle playlist state = %+v", state)
	}
}

func TestPlaylistPlaybackSettingsAPI(t *testing.T) {
	env := newTestEnv(t)
	resp := env.request(http.MethodPut, "/api/settings", map[string]any{
		"playlist_start_mode": "first",
		"playlist_play_mode":  "repeat_all",
	})
	env.expectStatus(resp, http.StatusOK)
	body := decodeBody[settingsEnvelope](t, resp)
	if body.Settings.PlaylistStartMode != "first" || body.Settings.PlaylistPlayMode != "repeat_all" {
		t.Fatalf("playlist settings = %+v", body.Settings)
	}
	env.expectStatus(env.request(http.MethodPut, "/api/settings", map[string]any{
		"playlist_start_mode": "middle",
	}), http.StatusBadRequest)
	env.expectStatus(env.request(http.MethodPut, "/api/settings", map[string]any{
		"playlist_play_mode": "sequence",
	}), http.StatusBadRequest)
}
