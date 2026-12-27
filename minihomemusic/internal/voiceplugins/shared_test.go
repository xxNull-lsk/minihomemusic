package voiceplugins

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func textSteps(commands ...string) []SharedSceneStep {
	steps := make([]SharedSceneStep, len(commands))
	for i, command := range commands {
		steps[i] = SharedSceneStep{Command: command}
	}
	return steps
}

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
			{
				Name:    " 回家模式 ",
				Aliases: []string{" 到家 ", "回家"},
				Steps:   textSteps(" 打开客厅灯 ", "把主卧空调调到 26 度", "打开客厅灯"),
				ExitSteps: []SharedSceneStep{{
					Command:   " 关闭客厅灯 ",
					Condition: &SharedSceneCondition{Type: "time_range", Start: "22:00", End: "7:00"},
				}},
			},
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
		len(saved.Scenes[0].Steps) != 2 || saved.Scenes[0].Steps[0].Command != "打开客厅灯" {
		t.Fatalf("saved scenes = %+v", saved.Scenes)
	}
	if len(saved.Scenes[0].ExitSteps) != 1 || saved.Scenes[0].ExitSteps[0].Command != "关闭客厅灯" ||
		saved.Scenes[0].ExitSteps[0].Condition == nil ||
		saved.Scenes[0].ExitSteps[0].Condition.Start != "22:00" ||
		saved.Scenes[0].ExitSteps[0].Condition.End != "07:00" {
		t.Fatalf("saved exit steps = %+v", saved.Scenes[0].ExitSteps)
	}
	if len(saved.Scenes[0].Aliases) != 2 || saved.Scenes[0].Aliases[0] != "到家" ||
		saved.Scenes[0].Aliases[1] != "回家" {
		t.Fatalf("saved aliases = %+v", saved.Scenes[0].Aliases)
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
		len(got.Scenes) != 1 || got.Scenes[0].Steps[1].Command != "把主卧空调调到 26 度" ||
		len(got.Scenes[0].ExitSteps) != 1 || got.Scenes[0].ExitSteps[0].Condition == nil ||
		got.Scenes[0].ExitSteps[0].Condition.End != "07:00" ||
		len(got.Scenes[0].Aliases) != 2 || got.Scenes[0].Aliases[1] != "回家" {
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
		{Scenes: []SharedScene{{Name: "回家", Steps: textSteps("打开灯", " ")}}},
		{Scenes: []SharedScene{{Name: "回家", Steps: []SharedSceneStep{{
			Command:   "打开灯",
			Condition: &SharedSceneCondition{Type: "time_range", Start: "25:00", End: "26:00"},
		}}}}},
		{Scenes: []SharedScene{{Name: "回家", Steps: []SharedSceneStep{{
			Command:   "打开灯",
			Condition: &SharedSceneCondition{Type: "time_range", Start: "08:00", End: "08:00"},
		}}}}},
		{Scenes: []SharedScene{{Name: "回家", Steps: []SharedSceneStep{{
			Command:   "打开灯",
			Condition: &SharedSceneCondition{Type: "unknown"},
		}}}}},
		{Scenes: []SharedScene{{
			Name:      "回家",
			Steps:     textSteps("打开灯"),
			ExitSteps: []SharedSceneStep{{Command: " "}},
		}}},
		{Scenes: []SharedScene{{
			Name:  "回家",
			Steps: textSteps("打开灯"),
			ExitSteps: []SharedSceneStep{{
				Command:   "关闭客厅灯",
				Condition: &SharedSceneCondition{Type: "time_range", Start: "08:00", End: "08:00"},
			}},
		}}},
		{Scenes: []SharedScene{{
			Name:    "回家",
			Aliases: []string{" "},
			Steps:   textSteps("打开灯"),
		}}},
		{Scenes: []SharedScene{{
			Name:    "回家",
			Aliases: []string{"回家"},
			Steps:   textSteps("打开灯"),
		}}},
		{Scenes: []SharedScene{{
			Name:    "回家",
			Aliases: []string{"到家", " 到家 "},
			Steps:   textSteps("打开灯"),
		}}},
		{Scenes: []SharedScene{
			{Name: "回家", Aliases: []string{"到家"}, Steps: textSteps("打开灯")},
			{Name: "到家", Steps: textSteps("打开灯")},
		}},
		{Scenes: []SharedScene{
			{Name: "回家", Aliases: []string{"到家"}, Steps: textSteps("打开灯")},
			{Name: "回家模式", Aliases: []string{"到家"}, Steps: textSteps("打开灯")},
		}},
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
			{Name: "联动模式", Steps: textSteps("甲动作", "乙动作")},
			{Name: "开灯模式", Steps: textSteps("甲动作", "打开联动灯组")},
			{Name: "部分失败模式", Steps: textSteps("甲动作", "不存在指令")},
			{Name: "全是失败", Steps: textSteps("不存在指令")},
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

func TestSharedConfigAcceptsLegacyStringStepsAndNormalizesConditions(t *testing.T) {
	dir := t.TempDir()
	legacy := `{
  "groups": [],
  "scenes": [
    {"name": "旧模式", "steps": ["甲动作", "乙动作"]}
  ]
}`
	if err := os.WriteFile(filepath.Join(dir, "shared.json"), []byte(legacy), 0o600); err != nil {
		t.Fatalf("write legacy shared.json: %v", err)
	}
	m, err := New(dir, "", nil)
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	got := m.SharedConfig()
	if len(got.Scenes) != 1 || len(got.Scenes[0].Steps) != 2 ||
		got.Scenes[0].Steps[0].Command != "甲动作" || got.Scenes[0].Steps[0].Condition != nil {
		t.Fatalf("legacy shared config = %+v", got)
	}

	saved, err := m.SetSharedConfig(SharedConfig{Scenes: []SharedScene{{
		Name: "新模式",
		Steps: []SharedSceneStep{
			{Command: " 甲动作 "},
			{
				Command:   "乙动作",
				Condition: &SharedSceneCondition{Type: "time_range", Start: "8:00", End: "18:00"},
			},
		},
	}}})
	if err != nil {
		t.Fatalf("SetSharedConfig: %v", err)
	}
	cond := saved.Scenes[0].Steps[1].Condition
	if saved.Scenes[0].Steps[0].Command != "甲动作" ||
		cond == nil || cond.Type != SharedSceneConditionTimeRange || cond.Start != "08:00" || cond.End != "18:00" {
		t.Fatalf("normalized conditional steps = %+v", saved.Scenes[0].Steps)
	}
	raw, err := os.ReadFile(filepath.Join(dir, "shared.json"))
	if err != nil {
		t.Fatalf("read shared.json: %v", err)
	}
	if !strings.Contains(string(raw), `"command": "乙动作"`) ||
		!strings.Contains(string(raw), `"type": "time_range"`) {
		t.Fatalf("persisted shared.json = %s", raw)
	}
	reloaded, err := New(dir, "", nil)
	if err != nil {
		t.Fatalf("reload New: %v", err)
	}
	got = reloaded.SharedConfig()
	if len(got.Scenes) != 1 || got.Scenes[0].Steps[1].Condition == nil ||
		got.Scenes[0].Steps[1].Condition.End != "18:00" {
		t.Fatalf("reloaded conditional config = %+v", got)
	}
}

func TestSharedSceneConditionTimeWindow(t *testing.T) {
	at := func(hour, minute int) time.Time {
		return time.Date(2026, 12, 27, hour, minute, 0, 0, time.Local)
	}
	day := &SharedSceneCondition{Type: SharedSceneConditionTimeRange, Start: "08:00", End: "12:00"}
	night := &SharedSceneCondition{Type: SharedSceneConditionTimeRange, Start: "22:00", End: "06:00"}
	cases := []struct {
		name string
		cond *SharedSceneCondition
		now  time.Time
		want bool
	}{
		{"nil", nil, at(3, 0), true},
		{"before", day, at(7, 59), false},
		{"start boundary", day, at(8, 0), true},
		{"inside", day, at(10, 30), true},
		{"end boundary", day, at(12, 0), true},
		{"after", day, at(12, 1), false},
		{"night before", night, at(21, 59), false},
		{"night start", night, at(22, 0), true},
		{"night midnight", night, at(0, 0), true},
		{"night end", night, at(6, 0), true},
		{"night after", night, at(6, 1), false},
		{"invalid", &SharedSceneCondition{Type: SharedSceneConditionTimeRange, Start: "bad", End: "10:00"}, at(9, 0), false},
	}
	for _, tc := range cases {
		if got := sharedSceneConditionMet(tc.cond, tc.now); got != tc.want {
			t.Fatalf("%s: got %v, want %v", tc.name, got, tc.want)
		}
	}
}

func TestSharedSceneStepConditionsExecution(t *testing.T) {
	m := newTestManager(t)
	if _, err := m.Save("cond-a", "cond-a.js", `module.exports = {
  name: "条件甲",
  commands: [
    { id: "a", match: "甲动作", handler() { return "甲完成"; } },
    { id: "b", match: "乙动作", handler() { return "乙完成"; } }
  ]
};`, nil); err != nil {
		t.Fatalf("save conditional plugin: %v", err)
	}
	dayCond := &SharedSceneCondition{Type: SharedSceneConditionTimeRange, Start: "08:00", End: "12:00"}
	nightCond := &SharedSceneCondition{Type: SharedSceneConditionTimeRange, Start: "22:00", End: "06:00"}
	if _, err := m.SetSharedConfig(SharedConfig{Scenes: []SharedScene{
		{Name: "混合模式", Steps: []SharedSceneStep{
			{Command: "甲动作"},
			{Command: "乙动作", Condition: dayCond},
		}},
		{Name: "仅条件模式", Steps: []SharedSceneStep{
			{Command: "乙动作", Condition: dayCond},
		}},
		{Name: "夜间模式", Steps: []SharedSceneStep{
			{Command: "乙动作", Condition: nightCond},
		}},
	}}); err != nil {
		t.Fatalf("SetSharedConfig conditions: %v", err)
	}

	originalNow := sharedSceneNow
	t.Cleanup(func() { sharedSceneNow = originalNow })
	at := func(hour, minute int) {
		sharedSceneNow = func() time.Time {
			return time.Date(2026, 12, 27, hour, minute, 0, 0, time.Local)
		}
	}
	device := DeviceInfo{DID: "did-1", Name: "测试音箱"}

	at(9, 0)
	res, err := m.Run(context.Background(), "混合模式", device, RunOptions{})
	if err != nil || !res.Matched ||
		res.Result != "已执行情景模式“混合模式”：甲完成；乙完成" {
		t.Fatalf("condition met result = %+v, %v", res, err)
	}

	at(20, 0)
	res, err = m.Run(context.Background(), "混合模式", device, RunOptions{})
	if err != nil || !res.Matched ||
		res.Result != "已执行情景模式“混合模式”：甲完成，有1个步骤因不满足前置条件未执行" {
		t.Fatalf("condition skipped step result = %+v, %v", res, err)
	}
	res, err = m.Run(context.Background(), "仅条件模式", device, RunOptions{})
	if err != nil || !res.Matched ||
		res.Result != "情景模式“仅条件模式”未执行，有1个步骤因不满足前置条件跳过" {
		t.Fatalf("all conditions skipped result = %+v, %v", res, err)
	}

	at(23, 30)
	res, err = m.Run(context.Background(), "夜间模式", device, RunOptions{})
	if err != nil || !res.Matched || res.Result != "已执行情景模式“夜间模式”：乙完成" {
		t.Fatalf("overnight condition result = %+v, %v", res, err)
	}
	at(5, 0)
	res, err = m.Run(context.Background(), "夜间模式", device, RunOptions{})
	if err != nil || !res.Matched || res.Result != "已执行情景模式“夜间模式”：乙完成" {
		t.Fatalf("overnight early morning result = %+v, %v", res, err)
	}
	at(12, 0)
	res, err = m.Run(context.Background(), "夜间模式", device, RunOptions{})
	if err != nil || !res.Matched ||
		res.Result != "情景模式“夜间模式”未执行，有1个步骤因不满足前置条件跳过" {
		t.Fatalf("overnight condition skipped result = %+v, %v", res, err)
	}
}

func TestSharedSceneAliases(t *testing.T) {
	m := newTestManager(t)
	if _, err := m.Save("alias-a", "alias-a.js", `module.exports = {
  name: "别名甲",
  commands: [
    { id: "a", match: "甲动作", handler() { return "甲完成"; } },
    { id: "b", match: "乙动作", handler() { return "乙完成"; } }
  ]
};`, nil); err != nil {
		t.Fatalf("save alias plugin: %v", err)
	}
	if _, err := m.SetSharedConfig(SharedConfig{Scenes: []SharedScene{{
		Name:      "观影模式",
		Aliases:   []string{"看电影", "影院"},
		Steps:     textSteps("甲动作"),
		ExitSteps: []SharedSceneStep{{Command: "乙动作"}},
	}}}); err != nil {
		t.Fatalf("SetSharedConfig aliases: %v", err)
	}
	device := DeviceInfo{DID: "did-1", Name: "测试音箱"}

	for _, query := range []string{"看电影", "影院模式", "切换到影院"} {
		res, err := m.Run(context.Background(), query, device, RunOptions{})
		if err != nil || !res.Matched || res.CommandID != "观影模式" ||
			res.Result != "已执行情景模式“观影模式”：甲完成" {
			t.Fatalf("alias trigger %q result = %+v, %v", query, res, err)
		}
	}
	res, err := m.Run(context.Background(), "退出看电影", device, RunOptions{})
	if err != nil || !res.Matched || res.CommandID != "观影模式" ||
		res.Result != "已退出情景模式“观影模式”：乙完成" {
		t.Fatalf("alias exit result = %+v, %v", res, err)
	}
}

func TestSharedSceneExitSteps(t *testing.T) {
	m := newTestManager(t)
	if _, err := m.Save("exit-a", "exit-a.js", `module.exports = {
  name: "退出甲",
  commands: [
    { id: "a", match: "甲动作", handler() { return "甲完成"; } },
    { id: "b", match: "乙动作", handler() { return "乙完成"; } },
    { id: "c", match: "丙动作", handler() { return "丙完成"; } }
  ]
};`, nil); err != nil {
		t.Fatalf("save exit plugin: %v", err)
	}
	if _, err := m.SetSharedConfig(SharedConfig{Scenes: []SharedScene{
		{
			Name:  "观影模式",
			Steps: textSteps("甲动作"),
			ExitSteps: []SharedSceneStep{
				{Command: "乙动作"},
				{Command: "丙动作"},
			},
		},
		{
			Name:  "无退出模式",
			Steps: textSteps("甲动作"),
		},
		{
			Name:  "条件退出模式",
			Steps: textSteps("甲动作"),
			ExitSteps: []SharedSceneStep{{
				Command:   "乙动作",
				Condition: &SharedSceneCondition{Type: SharedSceneConditionTimeRange, Start: "08:00", End: "12:00"},
			}},
		},
	}}); err != nil {
		t.Fatalf("SetSharedConfig exit steps: %v", err)
	}
	originalNow := sharedSceneNow
	t.Cleanup(func() { sharedSceneNow = originalNow })
	sharedSceneNow = func() time.Time { return time.Date(2026, 12, 27, 20, 0, 0, 0, time.Local) }
	device := DeviceInfo{DID: "did-1", Name: "测试音箱"}

	res, err := m.Run(context.Background(), "观影模式", device, RunOptions{})
	if err != nil || !res.Matched || res.Result != "已执行情景模式“观影模式”：甲完成" {
		t.Fatalf("scene entry result = %+v, %v", res, err)
	}

	res, err = m.Run(context.Background(), "退出观影模式", device, RunOptions{})
	if err != nil || !res.Matched || res.PluginID != SharedScenePluginID ||
		res.CommandID != "观影模式" || res.Result != "已退出情景模式“观影模式”：乙完成；丙完成" {
		t.Fatalf("exit scene result = %+v, %v", res, err)
	}
	res, err = m.Run(context.Background(), "关闭观影模式", device, RunOptions{})
	if err != nil || !res.Matched || res.Result != "已退出情景模式“观影模式”：乙完成；丙完成" {
		t.Fatalf("close-prefixed exit scene result = %+v, %v", res, err)
	}

	// Exit actions are optional: without them exiting performs no action.
	res, err = m.Run(context.Background(), "退出无退出模式", device, RunOptions{})
	if err != nil || !res.Matched || res.Result != "" {
		t.Fatalf("exit scene without actions result = %+v, %v", res, err)
	}

	res, err = m.Run(context.Background(), "退出条件退出模式", device, RunOptions{})
	if err != nil || !res.Matched ||
		res.Result != "情景模式“条件退出模式”未退出，有1个退出动作因不满足前置条件跳过" {
		t.Fatalf("exit scene skipped condition result = %+v, %v", res, err)
	}
	sharedSceneNow = func() time.Time { return time.Date(2026, 12, 27, 9, 0, 0, 0, time.Local) }
	res, err = m.Run(context.Background(), "退出条件退出模式", device, RunOptions{})
	if err != nil || !res.Matched || res.Result != "已退出情景模式“条件退出模式”：乙完成" {
		t.Fatalf("exit scene met condition result = %+v, %v", res, err)
	}

	// Explicit single-plugin test mode does not intercept exit phrases.
	res, err = m.Run(context.Background(), "退出观影模式", device, RunOptions{OnlyPluginID: "exit-a"})
	if err != nil || res.Matched {
		t.Fatalf("only plugin exit bypass = %+v, %v", res, err)
	}
}
