package server

import (
	"context"
	"strings"
	"testing"

	"minihomemusic/internal/model"
)

func TestVoicePlaylistMissingSpeaksErrorOnSpeaker(t *testing.T) {
	env := newTestEnv(t)
	devices := &fakeDeviceService{configured: true, ttsInterruptsNative: true, pauseNativeSupported: true}
	env.srv.setDeviceService(devices)

	device := model.Device{DID: "did-1", DeviceID: "dev-1", Hardware: "OH2", Name: "客厅音箱"}
	ctx := context.WithValue(context.Background(), voiceAuditContextKey{}, voiceAuditInfo{
		source:       "speaker",
		nativeAnswer: "没有找到歌单：不存在的歌单，再试一次吧",
	})
	intent, result, err := env.srv.handleVoiceQuery(ctx, device, "播放歌单 不存在的歌单", env.store.Get())
	if err == nil || intent != "play_playlist" || result != "" {
		t.Fatalf("handleVoiceQuery = %q / %q / %v", intent, result, err)
	}
	devices.mu.Lock()
	ttsCalls := append([]string(nil), devices.ttsCalls...)
	pauseCalls := len(devices.pauseNativeCalls)
	devices.mu.Unlock()
	if pauseCalls == 0 {
		t.Fatal("expected native pause before error feedback")
	}
	if len(ttsCalls) != 1 || !strings.Contains(ttsCalls[0], "没有找到歌单") {
		t.Fatalf("tts calls = %+v, want playlist error feedback", ttsCalls)
	}
}
