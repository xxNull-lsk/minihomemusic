package server

import (
	"context"
	"testing"

	"minihomemusic/internal/model"
)

func TestVoicePluginSpeakerSkipsSuppressionWhenTTSInterruptsNativeReply(t *testing.T) {
	env := newTestEnv(t)
	devices := &fakeDeviceService{configured: true, ttsInterruptsNative: true, pauseNativeSupported: true}
	env.srv.setDeviceService(devices)

	const script = `module.exports = {
  name: "设备控制",
  commands: [{ id: "off", match: "关闭餐厅射灯", handler() { return "已关闭餐厅射灯"; } }]
};`
	if _, err := env.srv.voicePlugins.Save("", "device-control.js", script, nil); err != nil {
		t.Fatalf("save voice plugin: %v", err)
	}

	device := model.Device{DID: "did-1", DeviceID: "dev-1", Hardware: "OH2", Name: "客厅音箱"}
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
	pauseCalls := len(devices.pauseNativeCalls)
	ttsCalls := append([]string(nil), devices.ttsCalls...)
	devices.mu.Unlock()
	if stopCalls != 0 {
		t.Fatalf("expected no native suppression calls, got %d", stopCalls)
	}
	if pauseCalls == 0 {
		t.Fatal("expected native pause calls before speaking TTS")
	}
	if len(ttsCalls) != 1 || ttsCalls[0] != "did-1:已关闭餐厅射灯" {
		t.Fatalf("tts calls = %+v", ttsCalls)
	}
}
