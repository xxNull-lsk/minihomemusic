package server

import (
	"context"
	"testing"

	"minihomemusic/internal/config"
	"minihomemusic/internal/model"
)

func TestVoicePlaySpeakerSuppressesNativeReplyBeforePlaying(t *testing.T) {
	env := newTestEnv(t)
	alpha, _ := env.scanFixtures()
	if _, err := env.store.Update(func(c *config.Config) error {
		c.Hostname = "http://speaker.local:8090"
		c.DeviceDID = "did-1"
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	speakerFake := &serverFakeSpeaker{}
	env.srv.setSpeakerController(speakerFake)
	devices := &fakeDeviceService{configured: true, nativeVoicePlaying: true, pauseNativeSupported: true}
	env.srv.setDeviceService(devices)
	t.Cleanup(func() { env.srv.player.ClearQueue(context.Background()) })

	device := model.Device{DID: "did-1", DeviceID: "dev-1", Hardware: "OH2", Name: "测试音箱", Online: true}
	ctx := context.WithValue(context.Background(), voiceAuditContextKey{}, voiceAuditInfo{
		source:       "speaker",
		nativeAnswer: "没有找到可以播放的歌曲",
	})
	intent, _, err := env.srv.handleVoiceQuery(ctx, device, "播放歌曲 "+alpha.Title, env.store.Get())
	if err != nil || intent != "play_song" {
		t.Fatalf("handleVoiceQuery = %q, %v", intent, err)
	}
	devices.mu.Lock()
	stopCalls := append([]nativeStopCall(nil), devices.stopNativeCalls...)
	pauseCalls := len(devices.pauseNativeCalls)
	devices.mu.Unlock()
	if pauseCalls == 0 {
		t.Fatal("expected native pause before speaker voice playback")
	}
	if len(stopCalls) != 0 {
		t.Fatalf("expected pause-supported playback to skip MiNA suppression, got %+v", stopCalls)
	}
	if _, ok := speakerFake.last("PlayURL"); !ok {
		t.Fatal("expected PlayURL after suppressing native reply")
	}
}
