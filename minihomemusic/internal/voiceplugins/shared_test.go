package voiceplugins

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestSharedConfigPersistenceAndValidation(t *testing.T) {
	dir := t.TempDir()
	m, err := New(dir, "", nil)
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	cfg := SharedConfig{
		Groups: []SharedGroup{
			{
				Name: " 全屋灯组 ",
				Devices: []SharedDevice{
					{PluginID: "ha", PluginName: "HA", EntityID: "light.a", Name: "客厅灯", Target: "客厅灯", Domain: "灯光"},
					{PluginID: "ha", EntityID: "light.a", Name: "重复"},
					{PluginID: "mijia", EntityID: "did-1", Name: "书房灯", Target: "书房主灯"},
				},
			},
		},
		Scenes: []SharedScene{
			{Name: " 回家模式 ", Steps: []string{" 打开客厅灯 ", "把主卧空调调到 26 度", "打开客厅灯"}},
		},
	}
	saved, err := m.SetSharedConfig(cfg)
	if err != nil {
		t.Fatalf("SetSharedConfig: %v", err)
	}
	if len(saved.Groups) != 1 || saved.Groups[0].Name != "全屋灯组" || len(saved.Groups[0].Devices) != 2 {
		t.Fatalf("saved groups = %+v", saved.Groups)
	}
	if len(saved.Scenes) != 1 || saved.Scenes[0].Name != "回家模式" ||
		len(saved.Scenes[0].Steps) != 2 || saved.Scenes[0].Steps[0] != "打开客厅灯" {
		t.Fatalf("saved scenes = %+v", saved.Scenes)
	}
	if st, err := os.Stat(filepath.Join(dir, "shared.json")); err != nil || st.Mode().Perm() != 0o600 {
		t.Fatalf("shared file stat = %v, %v", st, err)
	}
	reloaded, err := New(dir, "", nil)
	if err != nil {
		t.Fatalf("reload New: %v", err)
	}
	got := reloaded.SharedConfig()
	if len(got.Groups) != 1 || got.Groups[0].Devices[1].Target != "书房主灯" ||
		len(got.Scenes) != 1 || got.Scenes[0].Steps[1] != "把主卧空调调到 26 度" {
		t.Fatalf("reloaded shared = %+v", got)
	}

	invalid := []SharedConfig{
		{Groups: []SharedGroup{{Name: " ", Devices: []SharedDevice{{PluginID: "a", EntityID: "b"}}}}},
		{Groups: []SharedGroup{{Name: "灯组", Devices: nil}}},
		{Groups: []SharedGroup{
			{Name: "灯组", Devices: []SharedDevice{{PluginID: "a", EntityID: "b"}}},
			{Name: "灯组", Devices: []SharedDevice{{PluginID: "a", EntityID: "c"}}},
		}},
		{Groups: []SharedGroup{{Name: "灯组", Devices: []SharedDevice{{PluginID: "", EntityID: "b"}}}}},
		{Scenes: []SharedScene{{Name: "回家", Steps: nil}}},
		{Scenes: []SharedScene{{Name: "回家", Steps: []string{"打开灯", " "}}}},
	}
	for i, cfg := range invalid {
		if _, err := m.SetSharedConfig(cfg); err == nil {
			t.Fatalf("invalid config %d accepted: %+v", i, cfg)
		}
	}
}

func TestSharedGroupControlsDevicesAcrossPlugins(t *testing.T) {
	m := newTestManager(t)
	pluginA, err := m.Save("plugin-a", "a.js", `module.exports = {
  name: "甲插件",
  commands: [
    { id: "open", match: /^打开(.+)$/, handler(ctx, m) {
      if (m[1] === "坏设备") { throw new Error("甲设备执行失败"); }
      if (m[1] === "沉默设备") { return ""; }
      return "甲:" + m[1];
    } },
    { id: "brightness", match: /^把(.+)亮度调到(\d+)%$/, handler(ctx, m) {
      return "甲亮度:" + m[1] + ":" + m[2];
    } }
  ]
};`, nil)
	if err != nil {
		t.Fatalf("save plugin A: %v", err)
	}
	pluginB, err := m.Save("plugin-b", "b.js", `module.exports = {
  name: "乙插件",
  commands: [
    { id: "open", match: /^打开(.+)$/, handler(ctx, m) {
      if (m[1] === "坏设备") { throw new Error("乙设备执行失败"); }
      return "乙:" + m[1];
    } },
    { id: "brightness", match: /^把(.+)亮度调到(\d+)%$/, handler(ctx, m) {
      return "乙亮度:" + m[1] + ":" + m[2];
    } }
  ]
};`, nil)
	if err != nil {
		t.Fatalf("save plugin B: %v", err)
	}
	if _, err := m.SetSharedConfig(SharedConfig{
		Groups: []SharedGroup{
			{
				Name: "全屋灯组",
				Devices: []SharedDevice{
					{PluginID: pluginA.ID, EntityID: "a-1", Name: "甲灯", Target: "甲灯"},
					{PluginID: pluginB.ID, EntityID: "b-1", Name: "乙灯", Target: "乙灯"},
				},
			},
			{
				Name: "混合灯组",
				Devices: []SharedDevice{
					{PluginID: pluginA.ID, EntityID: "a-2", Name: "坏设备", Target: "坏设备"},
					{PluginID: pluginB.ID, EntityID: "b-2", Name: "乙灯", Target: "乙灯"},
				},
			},
			{
				Name: "故障灯组",
				Devices: []SharedDevice{
					{PluginID: pluginA.ID, EntityID: "a-2", Name: "坏设备", Target: "坏设备"},
				},
			},
			{
				Name: "跳过设备组",
				Devices: []SharedDevice{
					{PluginID: pluginA.ID, EntityID: "a-3", Name: "沉默设备", Target: "沉默设备"},
					{PluginID: pluginB.ID, EntityID: "b-3", Name: "乙灯", Target: "乙灯"},
				},
			},
			{
				Name: "甲灯",
				Devices: []SharedDevice{
					{PluginID: pluginB.ID, EntityID: "b-4", Name: "乙灯", Target: "乙灯"},
				},
			},
		},
	}); err != nil {
		t.Fatalf("SetSharedConfig: %v", err)
	}
	device := DeviceInfo{DID: "did-1", Name: "测试音箱"}

	onMatched := 0
	res, err := m.Run(context.Background(), "打开全屋灯组", device, RunOptions{OnMatched: func() { onMatched++ }})
	if err != nil {
		t.Fatalf("Run group: %v", err)
	}
	if !res.Matched || res.PluginID != SharedGroupPluginID || res.CommandID != "全屋灯组" ||
		res.Result != "甲:甲灯，乙:乙灯" || res.Error != "" {
		t.Fatalf("shared group result = %+v", res)
	}
	if onMatched != 1 {
		t.Fatalf("group OnMatched = %d, want 1", onMatched)
	}

	res, err = m.Run(context.Background(), "把全屋灯组亮度调到50%", device, RunOptions{})
	if err != nil || !res.Matched || res.Result != "甲亮度:甲灯:50，乙亮度:乙灯:50" {
		t.Fatalf("shared group brightness result = %+v, %v", res, err)
	}

	res, err = m.Run(context.Background(), "打开跳过设备组", device, RunOptions{})
	if err != nil || !res.Matched || res.Result != "乙:乙灯" {
		t.Fatalf("shared group silent member result = %+v, %v", res, err)
	}

	// A group name inside a longer device name must not steal the command.
	res, err = m.Run(context.Background(), "打开甲灯带", device, RunOptions{})
	if err != nil || !res.Matched || res.Result != "甲:甲灯带" {
		t.Fatalf("longer device name result = %+v, %v", res, err)
	}
	res, err = m.Run(context.Background(), "打开甲灯", device, RunOptions{})
	if err != nil || !res.Matched || res.PluginID != SharedGroupPluginID || res.Result != "乙:乙灯" {
		t.Fatalf("short group target result = %+v, %v", res, err)
	}

	res, err = m.Run(context.Background(), "打开混合灯组", device, RunOptions{})
	if err != nil || !res.Matched || res.Result != "乙:乙灯，存在1个设备执行失败" || res.Error != "" {
		t.Fatalf("shared group partial failure result = %+v, %v", res, err)
	}

	res, err = m.Run(context.Background(), "打开故障灯组", device, RunOptions{})
	if err != nil || !res.Matched || res.Error == "" || !strings.Contains(res.Error, "甲设备执行失败") {
		t.Fatalf("shared group failure result = %+v, %v", res, err)
	}

	// Explicit single-plugin test mode does not intercept shared groups.
	res, err = m.Run(context.Background(), "打开全屋灯组", device, RunOptions{OnlyPluginID: pluginA.ID})
	if err != nil || !res.Matched || res.Result != "甲:全屋灯组" {
		t.Fatalf("only plugin group bypass = %+v, %v", res, err)
	}
}

func TestSharedSceneAcrossPluginsAndSharedGroups(t *testing.T) {
	m := newTestManager(t)
	pluginA, err := m.Save("scene-a", "scene-a.js", `module.exports = {
  name: "情景甲",
  commands: [
    { id: "a", match: "甲动作", handler() { return "甲动作完成"; } },
    { id: "open", match: /^打开(.+)$/, handler(ctx, m) { return "甲:" + m[1]; } }
  ]
};`, nil)
	if err != nil {
		t.Fatalf("save scene plugin A: %v", err)
	}
	if _, err := m.Save("scene-b", "scene-b.js", `module.exports = {
  name: "情景乙",
  commands: [
    { id: "b", match: "乙动作", handler() { return "乙动作完成"; } },
    { id: "open", match: /^打开(.+)$/, handler(ctx, m) { return "乙:" + m[1]; } }
  ]
};`, nil); err != nil {
		t.Fatalf("save scene plugin B: %v", err)
	}
	if _, err := m.SetSharedConfig(SharedConfig{
		Groups: []SharedGroup{
			{
				Name: "联动灯组",
				Devices: []SharedDevice{
					{PluginID: pluginA.ID, EntityID: "a-1", Name: "甲灯", Target: "甲灯"},
					{PluginID: "scene-b", EntityID: "b-1", Name: "乙灯", Target: "乙灯"},
				},
			},
		},
		Scenes: []SharedScene{
			{Name: "联动模式", Steps: []string{"甲动作", "乙动作"}},
			{Name: "开灯模式", Steps: []string{"甲动作", "打开联动灯组"}},
			{Name: "部分失败模式", Steps: []string{"甲动作", "不存在指令"}},
			{Name: "全是失败", Steps: []string{"不存在指令"}},
		},
	}); err != nil {
		t.Fatalf("SetSharedConfig: %v", err)
	}
	device := DeviceInfo{DID: "did-1", Name: "测试音箱"}

	res, err := m.Run(context.Background(), "联动模式", device, RunOptions{})
	if err != nil || !res.Matched || res.PluginID != SharedScenePluginID ||
		res.Result != "已执行情景模式“联动模式”：甲动作完成；乙动作完成" || res.Error != "" {
		t.Fatalf("shared scene result = %+v, %v", res, err)
	}
	res, err = m.Run(context.Background(), "切换到联动模式", device, RunOptions{})
	if err != nil || !res.Matched || !strings.Contains(res.Result, "甲动作完成") || !strings.Contains(res.Result, "乙动作完成") {
		t.Fatalf("prefixed shared scene result = %+v, %v", res, err)
	}

	res, err = m.Run(context.Background(), "开灯模式", device, RunOptions{})
	if err != nil || !res.Matched ||
		res.Result != "已执行情景模式“开灯模式”：甲动作完成；甲:甲灯，乙:乙灯" {
		t.Fatalf("shared scene group step result = %+v, %v", res, err)
	}

	res, err = m.Run(context.Background(), "部分失败模式", device, RunOptions{})
	if err != nil || !res.Matched ||
		res.Result != "已执行情景模式“部分失败模式”：甲动作完成，存在1个步骤没有执行成功" {
		t.Fatalf("shared scene partial failure result = %+v, %v", res, err)
	}

	res, err = m.Run(context.Background(), "全是失败", device, RunOptions{})
	if err != nil || !res.Matched ||
		res.Result != "情景模式“全是失败”执行失败，存在1个步骤没有执行成功" || res.Error != "" {
		t.Fatalf("shared scene failure result = %+v, %v", res, err)
	}

	// Explicit single-plugin test mode does not intercept shared scenes.
	res, err = m.Run(context.Background(), "联动模式", device, RunOptions{OnlyPluginID: pluginA.ID})
	if err != nil || res.Matched {
		t.Fatalf("only plugin scene bypass = %+v, %v", res, err)
	}
}
