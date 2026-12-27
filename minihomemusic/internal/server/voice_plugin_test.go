package server

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"minihomemusic/internal/model"
)

func TestVoicePluginSpeakerStopsNativeReplyAndSpeaksResult(t *testing.T) {
	env := newTestEnv(t)
	speaker := &serverFakeSpeaker{}
	env.srv.setSpeakerController(speaker)
	devices := &fakeDeviceService{configured: true, nativeVoicePlaying: true}
	env.srv.setDeviceService(devices)

	const script = `module.exports = {
  name: "设备控制",
  commands: [{ id: "open", match: "打开客厅灯", handler() { return "已打开客厅灯"; } }]
};`
	if _, err := env.srv.voicePlugins.Save("", "device-control.js", script, nil); err != nil {
		t.Fatalf("save voice plugin: %v", err)
	}

	device := model.Device{DID: "did-1", DeviceID: "dev-1", Name: "客厅音箱"}
	ctx := context.WithValue(context.Background(), voiceAuditContextKey{}, voiceAuditInfo{source: "speaker", nativeAnswer: "没有发现可操作的设备"})
	intent, result, err := env.srv.handleVoiceQuery(ctx, device, "打开客厅灯", env.store.Get())
	if err != nil || intent != "voice_plugin" || result != "已打开客厅灯" {
		t.Fatalf("handleVoiceQuery = %q / %q / %v", intent, result, err)
	}
	devices.mu.Lock()
	stopCalls := append([]nativeStopCall(nil), devices.stopNativeCalls...)
	ttsCalls := append([]string(nil), devices.ttsCalls...)
	devices.mu.Unlock()
	if len(stopCalls) == 0 || stopCalls[0].DID != "did-1" || !stopCalls[0].AllowMedia {
		t.Fatalf("native voice stop calls = %+v", stopCalls)
	}
	if call, ok := speaker.last("Stop"); ok {
		t.Fatalf("unexpected full speaker stop call = %+v", call)
	}
	if len(ttsCalls) != 1 || ttsCalls[0] != "did-1:已打开客厅灯" {
		t.Fatalf("tts calls = %+v", ttsCalls)
	}
}

func TestVoicePluginSpeakerStopsLateNativeReplyBeforeFeedback(t *testing.T) {
	env := newTestEnv(t)
	devices := &fakeDeviceService{configured: true}
	started := time.Now()
	devices.stopNativeFn = func(string, bool) (bool, error) {
		if time.Since(started) >= 60*time.Millisecond {
			return true, nil
		}
		return false, nil
	}
	env.srv.setDeviceService(devices)

	const script = `module.exports = {
  name: "设备控制",
  commands: [{ id: "open", match: "打开客厅灯", handler() { return "已打开客厅灯"; } }]
};`
	if _, err := env.srv.voicePlugins.Save("", "device-control.js", script, nil); err != nil {
		t.Fatalf("save voice plugin: %v", err)
	}

	device := model.Device{DID: "did-1", DeviceID: "dev-1", Name: "客厅音箱"}
	ctx := context.WithValue(context.Background(), voiceAuditContextKey{}, voiceAuditInfo{source: "speaker", nativeAnswer: "没有发现可操作的设备"})
	intent, result, err := env.srv.handleVoiceQuery(ctx, device, "打开客厅灯", env.store.Get())
	if err != nil || intent != "voice_plugin" || result != "已打开客厅灯" {
		t.Fatalf("handleVoiceQuery = %q / %q / %v", intent, result, err)
	}
	devices.mu.Lock()
	stopCalls := len(devices.stopNativeCalls)
	ttsCalls := append([]string(nil), devices.ttsCalls...)
	devices.mu.Unlock()
	if stopCalls < 2 {
		t.Fatalf("expected repeated native voice stop attempts, got %d", stopCalls)
	}
	if len(ttsCalls) != 1 || ttsCalls[0] != "did-1:已打开客厅灯" {
		t.Fatalf("tts calls = %+v", ttsCalls)
	}
}

func TestVoiceAutoDownloadUsesMusicFreePlugin(t *testing.T) {
	wavPath := filepath.Join(t.TempDir(), "fixture.wav")
	writeWAV(t, wavPath, 8000, 1600)
	wavBytes, err := os.ReadFile(wavPath)
	if err != nil {
		t.Fatal(err)
	}
	fixture := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		base := "http://" + r.Host
		switch r.URL.Path {
		case "/plugin.js":
			_, _ = io.WriteString(w, fmt.Sprintf(`module.exports = {
  platform: "测试下载源",
  version: "1.0.0",
  async search(query, page, type) {
    return { isEnd: true, data: [{ id: "song1", title: "小星星", artist: "儿歌多多", album: "儿歌", duration: 30, extra: "keep" }] };
  },
  async getMediaSource(item, quality) {
    return { url: %q + "/audio/" + item.id + "?extra=" + (item.extra || "") };
  }
};`, base))
		case "/audio/song1":
			if r.URL.Query().Get("extra") != "keep" {
				t.Errorf("audio query = %q", r.URL.RawQuery)
			}
			w.Header().Set("Content-Type", "audio/wav")
			_, _ = w.Write(wavBytes)
		default:
			http.NotFound(w, r)
		}
	}))
	defer fixture.Close()

	fake := &fakeOnlineService{t: t, searchErr: errors.New("builtin unavailable")}
	env, speaker, cfg := setupVoiceAutoEnv(t, fake)
	if _, err := env.srv.plugins.Install(context.Background(), fixture.URL+"/plugin.js"); err != nil {
		t.Fatalf("install plugin: %v", err)
	}
	device := model.Device{DID: "did-1", DeviceID: "dev-1", Name: "speaker", Hardware: "OH2", Online: true}
	intent, result, err := env.srv.handleVoiceQuery(context.Background(), device, "播放本地歌曲 小星星", cfg)
	if err != nil {
		t.Fatalf("handleVoiceQuery: %v", err)
	}
	if intent != "play_song" || !strings.Contains(result, "自动搜索下载并播放") || !strings.Contains(result, "小星星") {
		t.Fatalf("intent/result = %q / %q", intent, result)
	}
	downloaded := filepath.Join(env.musicDir, "自动下载", "小星星-儿歌多多.wav")
	if info, err := os.Stat(downloaded); err != nil || info.Size() == 0 {
		t.Fatalf("downloaded file missing: %v", err)
	}
	state := env.srv.player.State()
	if !state.Playing || state.Target != "speaker" || state.Track == nil || state.Track.PlaylistName != "自动下载" {
		t.Fatalf("player state = %+v", state)
	}
	if call, ok := speaker.last("PlayURL"); !ok || call.DID != "did-1" {
		t.Fatalf("PlayURL call = %+v, %v", call, ok)
	} else {
		assertSpeakerStreamURL(t, env.srv, call.URL, cfg.Hostname, state.Track.StreamURL)
	}
}

func TestVoicePluginFailureFallsBackToNextPlugin(t *testing.T) {
	env := newTestEnv(t)
	devices := &fakeDeviceService{configured: true}
	env.srv.setDeviceService(devices)

	const failingScript = `module.exports = {
  name: "失败插件",
  commands: [{ id: "open", match: "打开客厅灯", handler() { throw new Error("第一个插件失败"); } }]
};`
	if _, err := env.srv.voicePlugins.Save("", "failing.js", failingScript, nil); err != nil {
		t.Fatalf("save failing voice plugin: %v", err)
	}
	const fallbackScript = `module.exports = {
  name: "后备插件",
  commands: [{ id: "open", match: "打开客厅灯", handler() { return "已由后备插件打开"; } }]
};`
	if _, err := env.srv.voicePlugins.Save("", "fallback.js", fallbackScript, nil); err != nil {
		t.Fatalf("save fallback voice plugin: %v", err)
	}

	device := model.Device{DID: "did-1", DeviceID: "dev-1", Name: "客厅音箱"}
	ctx := context.WithValue(context.Background(), voiceAuditContextKey{}, voiceAuditInfo{source: "speaker", nativeAnswer: "没有发现可操作的设备"})
	intent, result, err := env.srv.handleVoiceQuery(ctx, device, "打开客厅灯", env.store.Get())
	if err != nil || intent != "voice_plugin" || result != "已由后备插件打开" {
		t.Fatalf("handleVoiceQuery = %q / %q / %v", intent, result, err)
	}
	devices.mu.Lock()
	ttsCalls := append([]string(nil), devices.ttsCalls...)
	devices.mu.Unlock()
	if len(ttsCalls) != 1 || ttsCalls[0] != "did-1:已由后备插件打开" {
		t.Fatalf("tts calls = %+v", ttsCalls)
	}
}
