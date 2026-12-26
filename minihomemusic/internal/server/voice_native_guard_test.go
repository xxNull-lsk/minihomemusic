package server

import (
	"context"
	"testing"
	"time"

	"minihomemusic/internal/model"
)

func TestVoicePluginSpeakerSendsStopsWhenStatusNeverReportsPlayback(t *testing.T) {
	oldWait, oldPoll := nativeReplyWaitWindow, nativeReplyPollInterval
	nativeReplyWaitWindow = 350 * time.Millisecond
	nativeReplyPollInterval = 80 * time.Millisecond
	t.Cleanup(func() {
		nativeReplyWaitWindow = oldWait
		nativeReplyPollInterval = oldPoll
	})

	env := newTestEnv(t)
	devices := &fakeDeviceService{configured: true}
	devices.stopNativeFn = func(string, bool) (bool, error) { return false, nil }
	env.srv.setDeviceService(devices)

	const script = `module.exports = {
  name: "设备控制",
  commands: [{ id: "off", match: "关闭餐厅射灯", handler() { return "已关闭餐厅射灯"; } }]
};`
	if _, err := env.srv.voicePlugins.Save("", "device-control.js", script, nil); err != nil {
		t.Fatalf("save voice plugin: %v", err)
	}

	device := model.Device{DID: "did-1", DeviceID: "dev-1", Name: "客厅音箱"}
	ctx := context.WithValue(context.Background(), voiceAuditContextKey{}, voiceAuditInfo{
		source:       "speaker",
		nativeAnswer: "没有发现可以操作的灯，先去米家绑定设备吧。",
	})
	intent, result, err := env.srv.handleVoiceQuery(ctx, device, "关闭餐厅射灯", env.store.Get())
	if err != nil || intent != "voice_plugin" || result != "已关闭餐厅射灯" {
		t.Fatalf("handleVoiceQuery = %q / %q / %v", intent, result, err)
	}
	devices.mu.Lock()
	stopCalls := len(devices.stopNativeCalls)
	ttsCalls := append([]string(nil), devices.ttsCalls...)
	devices.mu.Unlock()
	if stopCalls < 2 {
		t.Fatalf("expected repeated stop attempts even when status stays idle, got %d", stopCalls)
	}
	if len(ttsCalls) != 1 || ttsCalls[0] != "did-1:已关闭餐厅射灯" {
		t.Fatalf("tts calls = %+v", ttsCalls)
	}
}
