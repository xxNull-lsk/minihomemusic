package server

import (
	"context"
	"net/http"
	"strings"
	"testing"

	"minihomemusic/internal/model"
	"minihomemusic/internal/voiceplugins"
)

func TestVoicePluginSharedConfigAPIAndExecution(t *testing.T) {
	env := newTestEnv(t)

	initial := env.request(http.MethodGet, "/api/voice/plugins/shared", nil)
	env.expectStatus(initial, http.StatusOK)
	if got := decodeBody[voiceplugins.SharedConfig](t, initial); len(got.Groups) != 0 || len(got.Scenes) != 0 {
		t.Fatalf("initial shared config = %+v", got)
	}

	pluginA, err := env.srv.voicePlugins.Save("shared-a", "shared-a.js", `module.exports = {
  name: "共享甲",
  commands: [
    { id: "open", match: /^打开(.+)$/, handler(ctx, m) { return "甲:" + m[1]; } },
    { id: "a", match: "甲命令", handler() { return "甲命令完成"; } }
  ]
};`, nil)
	if err != nil {
		t.Fatalf("save plugin A: %v", err)
	}
	pluginB, err := env.srv.voicePlugins.Save("shared-b", "shared-b.js", `module.exports = {
  name: "共享乙",
  commands: [
    { id: "open", match: /^打开(.+)$/, handler(ctx, m) { return "乙:" + m[1]; } },
    { id: "b", match: "乙命令", handler() { return "乙命令完成"; } }
  ]
};`, nil)
	if err != nil {
		t.Fatalf("save plugin B: %v", err)
	}

	payload := voiceplugins.SharedConfig{
		Groups: []voiceplugins.SharedGroup{
			{
				Name: "跨插件灯组",
				Devices: []voiceplugins.SharedDevice{
					{PluginID: pluginA.ID, PluginName: "共享甲", EntityID: "a-1", Name: "甲灯", Target: "甲灯"},
					{PluginID: pluginB.ID, PluginName: "共享乙", EntityID: "b-1", Name: "乙灯", Target: "乙灯"},
				},
			},
		},
		Scenes: []voiceplugins.SharedScene{
			{Name: "跨插件模式", Aliases: []string{"影院模式"}, Steps: []voiceplugins.SharedSceneStep{
				{Command: "甲命令"},
				{Command: "乙命令"},
			}, ExitSteps: []voiceplugins.SharedSceneStep{
				{Command: "乙命令"},
			}},
		},
	}
	saveResp := env.request(http.MethodPost, "/api/voice/plugins/shared/save", payload)
	env.expectStatus(saveResp, http.StatusOK)
	saved := decodeBody[voiceplugins.SharedConfig](t, saveResp)
	if len(saved.Groups) != 1 || saved.Groups[0].Name != "跨插件灯组" || len(saved.Groups[0].Devices) != 2 {
		t.Fatalf("saved shared groups = %+v", saved.Groups)
	}
	if len(saved.Scenes) != 1 || saved.Scenes[0].Name != "跨插件模式" || len(saved.Scenes[0].Steps) != 2 {
		t.Fatalf("saved shared config = %+v", saved)
	}
	if len(saved.Scenes[0].ExitSteps) != 1 || saved.Scenes[0].ExitSteps[0].Command != "乙命令" {
		t.Fatalf("saved shared scene exit steps = %+v", saved.Scenes[0].ExitSteps)
	}
	if len(saved.Scenes[0].Aliases) != 1 || saved.Scenes[0].Aliases[0] != "影院模式" {
		t.Fatalf("saved shared scene aliases = %+v", saved.Scenes[0].Aliases)
	}
	listResp := env.request(http.MethodGet, "/api/voice/plugins/shared", nil)
	env.expectStatus(listResp, http.StatusOK)
	fetched := decodeBody[voiceplugins.SharedConfig](t, listResp)
	if len(fetched.Groups) != 1 || len(fetched.Scenes) != 1 {
		t.Fatalf("fetched shared config = %+v", fetched)
	}

	invalidResp := env.request(http.MethodPost, "/api/voice/plugins/shared/save", voiceplugins.SharedConfig{
		Groups: []voiceplugins.SharedGroup{{Name: "空组"}},
	})
	env.expectStatus(invalidResp, http.StatusBadRequest)
	if !strings.Contains(string(invalidResp.Body), "没有选择设备") {
		t.Fatalf("invalid shared save body = %s", invalidResp.Body)
	}

	device := model.Device{DID: "did-1", DeviceID: "dev-1", Name: "客厅音箱"}
	intent, result, err := env.srv.handleVoiceQuery(context.Background(), device, "打开跨插件灯组", env.store.Get())
	if err != nil || intent != "voice_plugin" || result != "甲:甲灯，乙:乙灯" {
		t.Fatalf("handleVoiceQuery group = %q / %q / %v", intent, result, err)
	}
	intent, result, err = env.srv.handleVoiceQuery(context.Background(), device, "跨插件模式", env.store.Get())
	if err != nil || intent != "voice_plugin" || result != "已执行情景模式“跨插件模式”：甲命令完成；乙命令完成" {
		t.Fatalf("handleVoiceQuery scene = %q / %q / %v", intent, result, err)
	}
	intent, result, err = env.srv.handleVoiceQuery(context.Background(), device, "影院模式", env.store.Get())
	if err != nil || intent != "voice_plugin" || result != "已执行情景模式“跨插件模式”：甲命令完成；乙命令完成" {
		t.Fatalf("handleVoiceQuery scene alias = %q / %q / %v", intent, result, err)
	}
	intent, result, err = env.srv.handleVoiceQuery(context.Background(), device, "退出跨插件模式", env.store.Get())
	if err != nil || intent != "voice_plugin" || result != "已退出情景模式“跨插件模式”：乙命令完成" {
		t.Fatalf("handleVoiceQuery exit scene = %q / %q / %v", intent, result, err)
	}
}
