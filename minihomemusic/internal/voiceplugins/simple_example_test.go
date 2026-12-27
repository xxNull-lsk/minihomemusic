package voiceplugins

import (
	"context"
	"io"
	"log/slog"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestSimpleExamplePlugin(t *testing.T) {
	scriptBytes, err := os.ReadFile(filepath.Join("..", "..", "examples", "voice-plugins", "simple-example.js"))
	if err != nil {
		t.Fatalf("read simple example plugin: %v", err)
	}
	m, err := New(t.TempDir(), "", slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	info, err := m.Save("simple-example", "simple-example.js", string(scriptBytes), nil)
	if err != nil {
		t.Fatalf("Save simple example plugin: %v", err)
	}
	if info.Name != "示例语音插件" || info.Version != "1.0.0" || len(info.Commands) != 3 || len(info.Variables) != 1 {
		t.Fatalf("simple example plugin info = %+v", info)
	}
	if info.Help == nil || len(info.Help.Sections) != 1 {
		t.Fatalf("simple example help = %+v", info.Help)
	}
	run := func(query string) ExecResult {
		t.Helper()
		res, err := m.Run(context.Background(), query, DeviceInfo{DID: "did-1", Name: "测试音箱"}, RunOptions{})
		if err != nil {
			t.Fatalf("Run(%q): %v", query, err)
		}
		if !res.Matched || res.PluginID != info.ID {
			t.Fatalf("Run(%q) not matched: %+v", query, res)
		}
		if res.Error != "" {
			t.Fatalf("Run(%q) error: %+v", query, res)
		}
		return res
	}
	if res := run("你好小助手"); res.Result != "你好，我是示例语音插件，当前来自：测试音箱" {
		t.Fatalf("default greeting result = %+v", res)
	}
	if _, err := m.SetVariables(info.ID, map[string]string{"greeting": "早上好"}); err != nil {
		t.Fatalf("SetVariables: %v", err)
	}
	if res := run("打个招呼"); res.Result != "早上好，我是示例语音插件，当前来自：测试音箱" {
		t.Fatalf("configured greeting result = %+v", res)
	}
	if res := run("示例前缀 你好"); res.Result != "收到参数：你好" {
		t.Fatalf("prefix result = %+v", res)
	}
	if res := run("计算3+5"); res.Result != "计算结果是 8" {
		t.Fatalf("regex result = %+v", res)
	}
	unmatched, err := m.Run(context.Background(), "没有这条指令", DeviceInfo{DID: "did-1", Name: "测试音箱"}, RunOptions{})
	if err != nil || unmatched.Matched {
		t.Fatalf("unmatched result = %+v, %v", unmatched, err)
	}
	if !strings.Contains(info.Commands[0].Match, "你好小助手") {
		t.Fatalf("command match labels = %+v", info.Commands[0])
	}
}
