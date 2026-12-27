package voiceplugins

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
)

type homeAssistantCall struct {
	Domain  string
	Service string
	Body    map[string]any
}

func TestHomeAssistantExamplePlugin(t *testing.T) {
	scriptBytes, err := os.ReadFile(filepath.Join("embedded", "home-assistant.js"))
	if err != nil {
		t.Fatalf("read example plugin: %v", err)
	}

	const token = "test-ha-token-123"
	var mu sync.Mutex
	var calls []homeAssistantCall
	stateRequests := 0

	fixture := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer "+token {
			w.WriteHeader(http.StatusUnauthorized)
			_, _ = io.WriteString(w, `{"message":"Unauthorized"}`)
			return
		}
		switch {
		case r.Method == http.MethodGet && r.URL.Path == "/api/states":
			mu.Lock()
			stateRequests++
			mu.Unlock()
			w.Header().Set("Content-Type", "application/json")
			_ = json.NewEncoder(w).Encode([]map[string]any{
				{
					"entity_id":  "light.living_room",
					"state":      "off",
					"attributes": map[string]any{"friendly_name": "客厅灯", "brightness": 0},
				},
				{
					"entity_id":  "climate.bedroom_ac",
					"state":      "cool",
					"attributes": map[string]any{"friendly_name": "主卧空调", "current_temperature": 27, "temperature": 26},
				},
				{
					"entity_id":  "switch.coffee_machine",
					"state":      "off",
					"attributes": map[string]any{"friendly_name": "咖啡机"},
				},
				{
					"entity_id":  "lock.front_door",
					"state":      "locked",
					"attributes": map[string]any{"friendly_name": "门锁"},
				},
				{
					"entity_id":  "cover.living_curtain",
					"state":      "closed",
					"attributes": map[string]any{"friendly_name": "客厅窗帘"},
				},
				{
					"entity_id":  "sensor.living_temp",
					"state":      "24.5",
					"attributes": map[string]any{"friendly_name": "客厅温度", "unit_of_measurement": "°C"},
				},
			})
		case r.Method == http.MethodPost && strings.HasPrefix(r.URL.Path, "/api/services/"):
			parts := strings.Split(strings.TrimPrefix(r.URL.Path, "/api/services/"), "/")
			if len(parts) != 2 {
				http.NotFound(w, r)
				return
			}
			body := map[string]any{}
			if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
				t.Errorf("decode service body: %v", err)
			}
			mu.Lock()
			calls = append(calls, homeAssistantCall{Domain: parts[0], Service: parts[1], Body: body})
			mu.Unlock()
			w.Header().Set("Content-Type", "application/json")
			_, _ = io.WriteString(w, `[]`)
		default:
			http.NotFound(w, r)
		}
	}))
	defer fixture.Close()

	script := string(scriptBytes)
	dir := t.TempDir()
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	m, err := New(dir, "", logger)
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	info, err := m.Save("ha-test", "home-assistant.js", script, nil)
	if err != nil {
		t.Fatalf("Save example plugin: %v", err)
	}
	if info.Name != "Home Assistant 语音控制" || len(info.Commands) != 8 {
		t.Fatalf("plugin info = %+v", info)
	}
	if len(info.Variables) != 8 || info.Variables[0].Key != "baseUrl" || info.Variables[0].Group != "连接配置" ||
		info.Variables[1].Key != "token" || info.Variables[1].Type != "password" ||
		info.Variables[2].Key != "onWords" || info.Variables[2].Group != "语音指令关键词" ||
		info.Variables[7].Key != "deviceListCommands" {
		t.Fatalf("plugin variables = %+v", info.Variables)
	}
	if len(info.ConfigActions) != 1 || info.ConfigActions[0] != "list_devices" {
		t.Fatalf("plugin config actions = %+v", info.ConfigActions)
	}
	if info.Help == nil || info.Help.Intro == "" || len(info.Help.Sections) != 6 ||
		info.Help.Sections[0].Title != "首次使用（4 步）" || len(info.Help.Sections[0].Items) != 4 {
		t.Fatalf("plugin help = %+v", info.Help)
	}
	if len(info.Commands) != 8 || len(info.Commands[0].Examples) != 2 || info.Commands[0].Examples[0] != "刷新智能家居设备" {
		t.Fatalf("plugin command examples = %+v", info.Commands)
	}
	if res := runWithManager(t, m, "打开客厅灯"); res.Error == "" || !strings.Contains(res.Error, "长期访问令牌") {
		t.Fatalf("unconfigured plugin result = %+v", res)
	}

	saved, err := m.SetVariables(info.ID, map[string]string{
		"baseUrl": fixture.URL,
		"token":   token,
		"aliases": `{"light.living_room": "客厅大灯", "全部灯": ["light.living_room", "switch.coffee_machine"]}`,
	})
	if err != nil {
		t.Fatalf("SetVariables: %v", err)
	}
	if saved.VariableValues["baseUrl"] != fixture.URL || saved.VariableValues["token"] != token {
		t.Fatalf("saved variable values = %+v", saved.VariableValues)
	}
	if _, err := m.SetVariables("missing", map[string]string{"a": "b"}); err != ErrPluginNotFound {
		t.Fatalf("SetVariables missing err = %v", err)
	}

	// Config action exposes the device list for the plugin detail UI.
	rawDevices, err := m.RunConfigAction(context.Background(), info.ID, "list_devices", nil)
	if err != nil {
		t.Fatalf("RunConfigAction list_devices: %v", err)
	}
	devices, ok := rawDevices.([]any)
	if !ok || len(devices) != 6 {
		t.Fatalf("list_devices result = %#v", rawDevices)
	}
	foundLight, foundSensor := false, false
	for _, item := range devices {
		device, ok := item.(map[string]any)
		if !ok {
			t.Fatalf("device entry = %#v", item)
		}
		switch device["entity_id"] {
		case "light.living_room":
			foundLight = device["name"] == "客厅灯" && device["domain"] == "light" && device["controllable"] == true
		case "sensor.living_temp":
			foundSensor = device["name"] == "客厅温度" && device["controllable"] == false
		}
	}
	if !foundLight || !foundSensor {
		t.Fatalf("list_devices entries missing light/sensor: %#v", devices)
	}
	if _, err := m.RunConfigAction(context.Background(), "missing", "list_devices", nil); err != ErrPluginNotFound {
		t.Fatalf("RunConfigAction missing plugin err = %v", err)
	}
	if _, err := m.RunConfigAction(context.Background(), info.ID, "missing_action", nil); err != ErrConfigActionNotFound {
		t.Fatalf("RunConfigAction missing action err = %v", err)
	}

	// Configuration values survive a manager reload from disk.
	reloaded, err := New(dir, "", logger)
	if err != nil {
		t.Fatalf("reload manager: %v", err)
	}
	reloadedInfo, ok := reloaded.Get(info.ID)
	if !ok || reloadedInfo.VariableValues["token"] != token || len(reloadedInfo.Variables) != 8 {
		t.Fatalf("reloaded plugin = %+v, %v", reloadedInfo, ok)
	}
	m = reloaded

	run := func(query string) ExecResult {
		t.Helper()
		res, err := m.Run(context.Background(), query, DeviceInfo{DID: "did-1", Name: "测试音箱"}, RunOptions{})
		if err != nil {
			t.Fatalf("Run(%q): %v", query, err)
		}
		if !res.Matched || res.PluginID != info.ID {
			t.Fatalf("Run(%q) not matched: %+v", query, res)
		}
		return res
	}
	lastCall := func() homeAssistantCall {
		t.Helper()
		mu.Lock()
		defer mu.Unlock()
		if len(calls) == 0 {
			t.Fatal("expected Home Assistant service call")
		}
		return calls[len(calls)-1]
	}
	callCount := func() int {
		mu.Lock()
		defer mu.Unlock()
		return len(calls)
	}

	// Turn on / off.
	if res := run("打开客厅灯"); res.Error != "" || res.Result != "已打开客厅灯" {
		t.Fatalf("turn on result = %+v", res)
	}
	if call := lastCall(); call.Domain != "light" || call.Service != "turn_on" || call.Body["entity_id"] != "light.living_room" {
		t.Fatalf("turn on call = %+v", call)
	}
	if res := run("关闭客厅灯"); res.Error != "" || res.Result != "已关闭客厅灯" {
		t.Fatalf("turn off result = %+v", res)
	}
	if call := lastCall(); call.Domain != "light" || call.Service != "turn_off" || call.Body["entity_id"] != "light.living_room" {
		t.Fatalf("turn off call = %+v", call)
	}

	// Brightness: digits + percent and Chinese percent phrase.
	if res := run("把客厅灯亮度调到60%"); res.Error != "" || res.Result != "已将客厅灯亮度调至60%" {
		t.Fatalf("brightness result = %+v", res)
	}
	if call := lastCall(); call.Domain != "light" || call.Service != "turn_on" ||
		call.Body["entity_id"] != "light.living_room" || call.Body["brightness_pct"] != float64(60) {
		t.Fatalf("brightness call = %+v", call)
	}
	if res := run("客厅灯亮度百分之四十五"); res.Error != "" || res.Result != "已将客厅灯亮度调至45%" {
		t.Fatalf("chinese brightness result = %+v", res)
	}
	if call := lastCall(); call.Body["brightness_pct"] != float64(45) {
		t.Fatalf("chinese brightness call = %+v", call)
	}

	// Temperature.
	if res := run("把主卧空调调到26度"); res.Error != "" || res.Result != "已将主卧空调温度调至26度" {
		t.Fatalf("temperature result = %+v", res)
	}
	if call := lastCall(); call.Domain != "climate" || call.Service != "set_temperature" ||
		call.Body["entity_id"] != "climate.bedroom_ac" || call.Body["temperature"] != float64(26) {
		t.Fatalf("temperature call = %+v", call)
	}
	if res := run("主卧空调温度设为二十五"); res.Error != "" || res.Result != "已将主卧空调温度调至25度" {
		t.Fatalf("chinese temperature result = %+v", res)
	}
	if res := run("主卧空调温度设为25.5"); res.Error != "" || res.Result != "已将主卧空调温度调至25.5度" {
		t.Fatalf("decimal temperature result = %+v", res)
	}
	if call := lastCall(); call.Body["temperature"] != 25.5 {
		t.Fatalf("decimal temperature call = %+v", call)
	}

	// State query (light, sensor, climate).
	if res := run("查询客厅灯状态"); res.Error != "" || !strings.Contains(res.Result, "客厅灯当前状态：关闭") {
		t.Fatalf("query light result = %+v", res)
	}
	if res := run("客厅温度多少"); res.Error != "" || res.Result != "客厅温度当前为 24.5 °C" {
		t.Fatalf("query sensor result = %+v", res)
	}
	if res := run("主卧空调怎么样了"); res.Error != "" ||
		!strings.Contains(res.Result, "主卧空调当前状态") || !strings.Contains(res.Result, "当前温度27度") {
		t.Fatalf("query climate result = %+v", res)
	}

	// Lock and cover map to domain-specific services.
	if res := run("打开门锁"); res.Error != "" || res.Result != "已开锁门锁" {
		t.Fatalf("unlock result = %+v", res)
	}
	if call := lastCall(); call.Domain != "lock" || call.Service != "unlock" || call.Body["entity_id"] != "lock.front_door" {
		t.Fatalf("unlock call = %+v", call)
	}
	if res := run("关闭客厅窗帘"); res.Error != "" {
		t.Fatalf("close cover result = %+v", res)
	}
	if call := lastCall(); call.Domain != "cover" || call.Service != "close_cover" {
		t.Fatalf("close cover call = %+v", call)
	}

	// Canonical entity_id -> alias and legacy alias -> entity list are both supported.
	if res := run("打开客厅大灯"); res.Error != "" || res.Result != "已打开客厅灯" {
		t.Fatalf("canonical alias result = %+v", res)
	}
	if call := lastCall(); call.Domain != "light" || call.Service != "turn_on" || call.Body["entity_id"] != "light.living_room" {
		t.Fatalf("canonical alias call = %+v", call)
	}
	before := callCount()
	if res := run("打开全部灯"); res.Error != "" || res.Result != "已打开客厅灯，已打开咖啡机" {
		t.Fatalf("legacy alias result = %+v", res)
	}
	if got := callCount() - before; got != 2 {
		t.Fatalf("alias service calls = %d, want 2", got)
	}
	if call := lastCall(); call.Domain != "switch" || call.Service != "turn_on" {
		t.Fatalf("alias second call = %+v", call)
	}

	// Device list and refresh.
	if res := run("家里有哪些设备"); res.Error != "" ||
		!strings.Contains(res.Result, "共找到 5 个可控设备") || !strings.Contains(res.Result, "客厅灯") ||
		strings.Contains(res.Result, "客厅温度") {
		t.Fatalf("device list result = %+v", res)
	}
	mu.Lock()
	beforeStateRequests := stateRequests
	mu.Unlock()
	if res := run("刷新智能家居设备"); res.Error != "" || !strings.Contains(res.Result, "共 6 个实体，其中 5 个可控设备") {
		t.Fatalf("refresh result = %+v", res)
	}
	mu.Lock()
	afterStateRequests := stateRequests
	mu.Unlock()
	if afterStateRequests != beforeStateRequests+1 {
		t.Fatalf("refresh state requests = %d, want %d", afterStateRequests, beforeStateRequests+1)
	}

	// Missing devices are ignored silently instead of reporting an error.
	if res := run("打开不存在的设备"); res.Error != "" || res.Result != "" {
		t.Fatalf("missing device result = %+v", res)
	}

	// Voice command keywords are configurable; configured values replace defaults.
	if _, err := m.SetVariables(info.ID, map[string]string{
		"baseUrl":            fixture.URL,
		"token":              token,
		"aliases":            `{"light.living_room": "客厅大灯"}`,
		"onWords":            "点亮,启动一下",
		"offWords":           "熄灭",
		"setWords":           "调为",
		"queryWords":         "看看",
		"refreshCommands":    "同步家居",
		"deviceListCommands": "列出家居设备",
	}); err != nil {
		t.Fatalf("set custom keywords: %v", err)
	}
	if res := run("点亮客厅大灯"); res.Error != "" || res.Result != "已打开客厅灯" {
		t.Fatalf("custom on word result = %+v", res)
	}
	if call := lastCall(); call.Domain != "light" || call.Service != "turn_on" || call.Body["entity_id"] != "light.living_room" {
		t.Fatalf("custom on word call = %+v", call)
	}
	if res := run("熄灭客厅大灯"); res.Error != "" || res.Result != "已关闭客厅灯" {
		t.Fatalf("custom off word result = %+v", res)
	}
	if unmatched, err := m.Run(context.Background(), "打开客厅大灯", DeviceInfo{DID: "did-1", Name: "测试音箱"}, RunOptions{}); err != nil || unmatched.Matched {
		t.Fatalf("removed default on word still matched: %+v, %v", unmatched, err)
	}
	if res := run("把客厅灯亮度调为70%"); res.Error != "" || res.Result != "已将客厅灯亮度调至70%" {
		t.Fatalf("custom set word result = %+v", res)
	}
	if res := run("看看客厅大灯状态"); res.Error != "" || !strings.Contains(res.Result, "客厅灯当前状态") {
		t.Fatalf("custom query word result = %+v", res)
	}
	if res := run("列出家居设备"); res.Error != "" || !strings.Contains(res.Result, "共找到 5 个可控设备") {
		t.Fatalf("custom device list command result = %+v", res)
	}
	if res := run("同步家居"); res.Error != "" || !strings.Contains(res.Result, "已刷新 Home Assistant 设备") {
		t.Fatalf("custom refresh command result = %+v", res)
	}

	if _, err := m.SetVariables(info.ID, map[string]string{
		"baseUrl": fixture.URL,
		"token":   "wrong-token",
	}); err != nil {
		t.Fatalf("set wrong token: %v", err)
	}
	if res := run("刷新智能家居设备"); res.Error == "" || !strings.Contains(res.Error, "认证失败") {
		t.Fatalf("auth failure result = %+v", res)
	}
}

func TestHomeAssistantExamplePluginUnavailableEntity(t *testing.T) {
	scriptBytes, err := os.ReadFile(filepath.Join("embedded", "home-assistant.js"))
	if err != nil {
		t.Fatalf("read example plugin: %v", err)
	}

	const token = "test-ha-token-123"
	var mu sync.Mutex
	var calls []homeAssistantCall
	fixture := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer "+token {
			w.WriteHeader(http.StatusUnauthorized)
			_, _ = io.WriteString(w, `{"message":"Unauthorized"}`)
			return
		}
		switch {
		case r.Method == http.MethodGet && r.URL.Path == "/api/states":
			w.Header().Set("Content-Type", "application/json")
			_ = json.NewEncoder(w).Encode([]map[string]any{
				{"entity_id": "light.offline_lamp", "state": "unavailable", "attributes": map[string]any{"friendly_name": "离线灯"}},
				{"entity_id": "light.dining_main", "state": "on", "attributes": map[string]any{"friendly_name": "餐厅主灯"}},
				{"entity_id": "light.dining_broken", "state": "off", "attributes": map[string]any{"friendly_name": "餐厅故障灯"}},
				{"entity_id": "light.dining_strip", "state": "off", "attributes": map[string]any{"friendly_name": "餐厅灯带"}},
				{"entity_id": "light.dining_offline", "state": "unavailable", "attributes": map[string]any{"friendly_name": "餐厅离线灯"}},
				{"entity_id": "switch.dining_plug", "state": "off", "attributes": map[string]any{"friendly_name": "餐厅插座"}},
			})
		case r.Method == http.MethodPost && strings.HasPrefix(r.URL.Path, "/api/services/"):
			parts := strings.Split(strings.TrimPrefix(r.URL.Path, "/api/services/"), "/")
			if len(parts) != 2 {
				http.NotFound(w, r)
				return
			}
			body := map[string]any{}
			if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
				t.Errorf("decode service body: %v", err)
			}
			mu.Lock()
			calls = append(calls, homeAssistantCall{Domain: parts[0], Service: parts[1], Body: body})
			mu.Unlock()
			if body["entity_id"] == "light.dining_broken" {
				w.WriteHeader(http.StatusInternalServerError)
				_, _ = io.WriteString(w, `{"message":"simulated device failure"}`)
				return
			}
			w.Header().Set("Content-Type", "application/json")
			_, _ = io.WriteString(w, `[]`)
		default:
			http.NotFound(w, r)
		}
	}))
	defer fixture.Close()

	var logBuf bytes.Buffer
	logger := slog.New(slog.NewTextHandler(&logBuf, nil))
	m, err := New(t.TempDir(), "", logger)
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	info, err := m.Save("ha-offline", "home-assistant.js", string(scriptBytes), nil)
	if err != nil {
		t.Fatalf("Save plugin: %v", err)
	}
	if _, err := m.SetVariables(info.ID, map[string]string{
		"baseUrl": fixture.URL,
		"token":   token,
		"groups":  `{"餐厅灯组": ["light.dining_main", "light.dining_offline"], "坏灯组": ["light.dining_offline"]}`,
	}); err != nil {
		t.Fatalf("SetVariables: %v", err)
	}
	resetCalls := func() {
		mu.Lock()
		calls = nil
		mu.Unlock()
	}
	takeCalls := func() []homeAssistantCall {
		mu.Lock()
		defer mu.Unlock()
		return append([]homeAssistantCall(nil), calls...)
	}

	// Queries and controls silently skip unavailable (offline) devices.
	query := runWithManager(t, m, "查询离线灯状态")
	if query.Error != "" || query.Result != "" {
		t.Fatalf("query unavailable result = %+v", query)
	}

	for _, command := range []string{"打开离线灯", "关闭离线灯", "把离线灯亮度调到50%"} {
		logBuf.Reset()
		res := runWithManager(t, m, command)
		if res.Error != "" || res.Result != "" {
			t.Fatalf("%q should be silent, got %+v", command, res)
		}
		if logs := logBuf.String(); !strings.Contains(logs, "跳过不可用设备") || !strings.Contains(logs, "light.offline_lamp") {
			t.Fatalf("%q skip log = %q", command, logs)
		}
	}
	if got := takeCalls(); len(got) != 0 {
		t.Fatalf("single unavailable target service calls = %d, want 0", len(got))
	}

	// Communication with Home Assistant is logged with request/response details.
	resetCalls()
	logBuf.Reset()
	if refreshRes := runWithManager(t, m, "刷新智能家居设备"); refreshRes.Error != "" {
		t.Fatalf("refresh result = %+v", refreshRes)
	}
	if logs := logBuf.String(); !strings.Contains(logs, "HA通信：成功 GET /api/states") ||
		!strings.Contains(logs, "HTTP=200") || !strings.Contains(logs, "解析 /api/states 成功，实体数=6") {
		t.Fatalf("GET states communication log = %q", logs)
	}

	// Batch commands silently skip offline entities, continue after an online
	// execution failure, and report only online failures plus successful names.
	resetCalls()
	logBuf.Reset()
	res := runWithManager(t, m, "关闭餐厅的所有灯")
	if res.Error != "" || res.Result != "已关闭餐厅主灯，已关闭餐厅灯带，存在1个设备没有关闭" {
		t.Fatalf("aggregate with failures result = %+v", res)
	}
	got := takeCalls()
	if len(got) != 3 {
		t.Fatalf("aggregate with failures calls = %+v, want 3", got)
	}
	wantOrderedIDs := []string{"light.dining_main", "light.dining_broken", "light.dining_strip"}
	for i, call := range got {
		if call.Domain != "light" || call.Service != "turn_off" || call.Body["entity_id"] != wantOrderedIDs[i] {
			t.Fatalf("aggregate call %d = %+v, want turn_off %s", i, call, wantOrderedIDs[i])
		}
	}
	logs := logBuf.String()
	for _, want := range []string{
		"HA通信：失败 POST /api/services/light/turn_off",
		`请求={\"entity_id\":\"light.dining_broken\"}`,
		"超时=10000ms",
		"HTTP=500",
		"simulated device failure",
		"控制成功：关闭 餐厅主灯（light.dining_main）",
		"控制失败：关闭 餐厅故障灯（light.dining_broken）",
		"跳过不可用设备：关闭 餐厅离线灯（light.dining_offline）",
		"当前状态不可用（unavailable）",
		"控制汇总：关闭，成功 2 个，失败 1 个",
	} {
		if !strings.Contains(logs, want) {
			t.Fatalf("aggregate failure log missing %q: %q", want, logs)
		}
	}

	resetCalls()
	logBuf.Reset()
	res = runWithManager(t, m, "打开餐厅灯组")
	if res.Error != "" || res.Result != "已打开餐厅主灯" {
		t.Fatalf("group with unavailable result = %+v", res)
	}
	got = takeCalls()
	if len(got) != 1 || got[0].Domain != "light" || got[0].Service != "turn_on" ||
		got[0].Body["entity_id"] != "light.dining_main" {
		t.Fatalf("group with unavailable calls = %+v", got)
	}
	if logs := logBuf.String(); !strings.Contains(logs, "跳过不可用设备") || !strings.Contains(logs, "餐厅离线灯") ||
		!strings.Contains(logs, "控制成功") || !strings.Contains(logs, "餐厅主灯") ||
		!strings.Contains(logs, "控制汇总：开启，成功 1 个，失败 0 个") {
		t.Fatalf("group failure log = %q", logs)
	}

	// If every matched target is offline, the command is silently ignored.
	resetCalls()
	logBuf.Reset()
	res = runWithManager(t, m, "打开坏灯组")
	if res.Error != "" || res.Result != "" {
		t.Fatalf("all-unavailable group result = %+v", res)
	}
	if got := takeCalls(); len(got) != 0 {
		t.Fatalf("all-unavailable group service calls = %d, want 0", len(got))
	}
	if logs := logBuf.String(); !strings.Contains(logs, "跳过不可用设备") || !strings.Contains(logs, "light.dining_offline") ||
		!strings.Contains(logs, "控制汇总：开启，成功 0 个，失败 0 个") {
		t.Fatalf("all-unavailable group log = %q", logs)
	}
}

func TestHomeAssistantExamplePluginAggregateLightsFilterInvalidEntities(t *testing.T) {
	scriptBytes, err := os.ReadFile(filepath.Join("embedded", "home-assistant.js"))
	if err != nil {
		t.Fatalf("read example plugin: %v", err)
	}

	const token = "test-ha-token-789"
	var mu sync.Mutex
	var calls []homeAssistantCall
	fixture := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer "+token {
			w.WriteHeader(http.StatusUnauthorized)
			_, _ = io.WriteString(w, `{"message":"Unauthorized"}`)
			return
		}
		switch {
		case r.Method == http.MethodGet && r.URL.Path == "/api/states":
			w.Header().Set("Content-Type", "application/json")
			_ = json.NewEncoder(w).Encode([]map[string]any{
				{"entity_id": "light.dining_strip", "state": "off", "attributes": map[string]any{"friendly_name": "餐厅灯带"}},
				{"entity_id": "light.dining_main", "state": "off", "attributes": map[string]any{"friendly_name": "餐厅大灯"}},
				{"entity_id": "light.dining_spot", "state": "off", "attributes": map[string]any{"friendly_name": "餐厅射灯"}},
				{"entity_id": "switch.dining_lamp_switch", "state": "off", "attributes": map[string]any{"friendly_name": "餐厅灯开关"}},
				{"entity_id": "light.dining_master", "state": "unknown", "attributes": map[string]any{"friendly_name": "餐厅  灯"}},
				{"entity_id": "light.dining_ambient", "state": "unavailable", "attributes": map[string]any{"friendly_name": "餐厅  氛围灯"}},
				{"entity_id": "light.dining_setting", "state": "off", "attributes": map[string]any{"friendly_name": "餐厅  灯 设置 默认灯光"}},
				{"entity_id": "switch.dining_dynamic", "state": "off", "attributes": map[string]any{"friendly_name": "餐厅  灯 凌动开关"}},
				{"entity_id": "switch.dining_sleep", "state": "off", "attributes": map[string]any{"friendly_name": "餐厅  灯 助眠模式"}},
				{"entity_id": "switch.dining_wake", "state": "off", "attributes": map[string]any{"friendly_name": "餐厅  灯 唤醒模式"}},
				{"entity_id": "switch.dining_night", "state": "off", "attributes": map[string]any{"friendly_name": "餐厅  灯 夜灯开关"}},
				{"entity_id": "switch.dining_default", "state": "off", "attributes": map[string]any{"friendly_name": "餐厅 * 设置 默认灯光"}},
				{"entity_id": "switch.dining_delay", "state": "off", "attributes": map[string]any{"friendly_name": "餐厅 * 设置 夜灯延时关闭开关"}},
			})
		case r.Method == http.MethodPost && strings.HasPrefix(r.URL.Path, "/api/services/"):
			parts := strings.Split(strings.TrimPrefix(r.URL.Path, "/api/services/"), "/")
			if len(parts) != 2 {
				http.NotFound(w, r)
				return
			}
			body := map[string]any{}
			if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
				t.Errorf("decode service body: %v", err)
			}
			mu.Lock()
			calls = append(calls, homeAssistantCall{Domain: parts[0], Service: parts[1], Body: body})
			mu.Unlock()
			w.Header().Set("Content-Type", "application/json")
			_, _ = io.WriteString(w, `[]`)
		default:
			http.NotFound(w, r)
		}
	}))
	defer fixture.Close()

	var logBuf bytes.Buffer
	logger := slog.New(slog.NewTextHandler(&logBuf, nil))
	m, err := New(t.TempDir(), "", logger)
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	info, err := m.Save("ha-filter", "home-assistant.js", string(scriptBytes), nil)
	if err != nil {
		t.Fatalf("Save plugin: %v", err)
	}
	if _, err := m.SetVariables(info.ID, map[string]string{
		"baseUrl": fixture.URL,
		"token":   token,
	}); err != nil {
		t.Fatalf("SetVariables: %v", err)
	}
	resetCalls := func() {
		mu.Lock()
		calls = nil
		mu.Unlock()
	}
	takeCalls := func() []homeAssistantCall {
		mu.Lock()
		defer mu.Unlock()
		return append([]homeAssistantCall(nil), calls...)
	}

	realDiningLights := map[string]bool{
		"light.dining_strip":        true,
		"light.dining_main":         true,
		"light.dining_spot":         true,
		"switch.dining_lamp_switch": true,
	}
	wantResult := "已关闭餐厅灯带，已关闭餐厅大灯，已关闭餐厅射灯，已关闭餐厅灯开关"

	// Light-domain lights plus switches whose name contains 灯 are controlled;
	// configuration/mode entities and offline entities are excluded.
	resetCalls()
	logBuf.Reset()
	res := runWithManager(t, m, "关闭餐厅的所有灯")
	if res.Error != "" || res.Result != wantResult {
		t.Fatalf("filtered room lights result = %+v, want %q", res, wantResult)
	}
	got := takeCalls()
	if len(got) != 4 {
		t.Fatalf("filtered room lights calls = %+v, want 4", got)
	}
	seenIDs := map[string]bool{}
	for _, call := range got {
		ids := callEntityIDs(call.Body)
		if len(ids) != 1 || !realDiningLights[ids[0]] {
			t.Fatalf("filtered room lights call = %+v", call)
		}
		if call.Domain == "light" && call.Service != "turn_off" {
			t.Fatalf("filtered room lights call = %+v", call)
		}
		if call.Domain == "switch" && call.Service != "turn_off" {
			t.Fatalf("filtered room lights call = %+v", call)
		}
		seenIDs[ids[0]] = true
	}
	for id := range realDiningLights {
		if !seenIDs[id] {
			t.Fatalf("filtered room lights missing call for %s: %+v", id, got)
		}
	}
	logs := logBuf.String()
	for _, want := range []string{
		"控制成功：关闭 餐厅灯带（light.dining_strip）",
		"控制成功：关闭 餐厅灯开关（switch.dining_lamp_switch）",
		"跳过不可用设备：关闭 餐厅  灯（light.dining_master）",
		"当前状态不可用（unknown）",
		"跳过不可用设备：关闭 餐厅  氛围灯（light.dining_ambient）",
		"当前状态不可用（unavailable）",
		"控制汇总：关闭，成功 4 个，失败 0 个",
	} {
		if !strings.Contains(logs, want) {
			t.Fatalf("filtered failure log missing %q: %q", want, logs)
		}
	}
	for _, unwanted := range []string{"凌动开关", "助眠模式", "唤醒模式", "夜灯开关", "默认灯光", "light.dining_setting"} {
		if strings.Contains(logs, "控制成功") && strings.Contains(logs, unwanted) {
			t.Fatalf("auxiliary entity %q should not be controlled: %q", unwanted, logs)
		}
	}

	// Whole-home lights apply the same filtering.
	resetCalls()
	logBuf.Reset()
	res = runWithManager(t, m, "关闭所有灯")
	if res.Error != "" || res.Result != wantResult {
		t.Fatalf("filtered all lights result = %+v", res)
	}
	got = takeCalls()
	if len(got) != 4 {
		t.Fatalf("filtered all lights calls = %+v", got)
	}

	// Brightness controls the 3 actual lights and reports the remaining failures.
	resetCalls()
	logBuf.Reset()
	res = runWithManager(t, m, "把餐厅所有灯亮度调到50%")
	if res.Error != "" ||
		res.Result != "已将餐厅灯带亮度调至50%，已将餐厅大灯亮度调至50%，已将餐厅射灯亮度调至50%，存在1个设备没有调节成功" {
		t.Fatalf("filtered brightness result = %+v", res)
	}
	got = takeCalls()
	if len(got) != 3 {
		t.Fatalf("filtered brightness calls = %+v", got)
	}
	for _, call := range got {
		if call.Domain != "light" || call.Service != "turn_on" || call.Body["brightness_pct"] != float64(50) {
			t.Fatalf("filtered brightness call = %+v", call)
		}
	}

	// Auxiliary entities can still be controlled when explicitly named.
	resetCalls()
	res = runWithManager(t, m, "关闭餐厅  灯 凌动开关")
	if res.Error != "" || res.Result != "已关闭餐厅  灯 凌动开关" {
		t.Fatalf("explicit auxiliary switch result = %+v", res)
	}
	got = takeCalls()
	if len(got) != 1 || got[0].Domain != "switch" || got[0].Service != "turn_off" ||
		got[0].Body["entity_id"] != "switch.dining_dynamic" {
		t.Fatalf("explicit auxiliary switch calls = %+v", got)
	}
}

func callEntityIDs(body map[string]any) []string {
	switch value := body["entity_id"].(type) {
	case string:
		return []string{value}
	case []any:
		out := make([]string, 0, len(value))
		for _, item := range value {
			if id, ok := item.(string); ok {
				out = append(out, id)
			}
		}
		return out
	default:
		return nil
	}
}

func sortedIDsSet(ids []string) map[string]bool {
	out := make(map[string]bool, len(ids))
	for _, id := range ids {
		out[id] = true
	}
	return out
}

func TestHomeAssistantExamplePluginMultiDeviceCommand(t *testing.T) {
	scriptBytes, err := os.ReadFile(filepath.Join("embedded", "home-assistant.js"))
	if err != nil {
		t.Fatalf("read example plugin: %v", err)
	}

	const token = "test-ha-token-multi"
	var mu sync.Mutex
	var calls []homeAssistantCall
	fixture := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer "+token {
			w.WriteHeader(http.StatusUnauthorized)
			_, _ = io.WriteString(w, `{"message":"Unauthorized"}`)
			return
		}
		switch {
		case r.Method == http.MethodGet && r.URL.Path == "/api/states":
			w.Header().Set("Content-Type", "application/json")
			_ = json.NewEncoder(w).Encode([]map[string]any{
				{"entity_id": "light.dining_main", "state": "off", "attributes": map[string]any{"friendly_name": "餐厅大灯"}},
				{"entity_id": "light.dining_strip", "state": "off", "attributes": map[string]any{"friendly_name": "餐厅灯带"}},
				{"entity_id": "light.dining_spot", "state": "off", "attributes": map[string]any{"friendly_name": "餐厅射灯"}},
				{"entity_id": "light.living_room", "state": "off", "attributes": map[string]any{"friendly_name": "客厅灯"}},
				{"entity_id": "switch.dining_plug", "state": "off", "attributes": map[string]any{"friendly_name": "餐厅插座"}},
			})
		case r.Method == http.MethodPost && strings.HasPrefix(r.URL.Path, "/api/services/"):
			parts := strings.Split(strings.TrimPrefix(r.URL.Path, "/api/services/"), "/")
			if len(parts) != 2 {
				http.NotFound(w, r)
				return
			}
			body := map[string]any{}
			if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
				t.Errorf("decode service body: %v", err)
			}
			mu.Lock()
			calls = append(calls, homeAssistantCall{Domain: parts[0], Service: parts[1], Body: body})
			mu.Unlock()
			w.Header().Set("Content-Type", "application/json")
			_, _ = io.WriteString(w, `[]`)
		default:
			http.NotFound(w, r)
		}
	}))
	defer fixture.Close()

	var logBuf bytes.Buffer
	logger := slog.New(slog.NewTextHandler(&logBuf, nil))
	m, err := New(t.TempDir(), "", logger)
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	info, err := m.Save("ha-multi", "home-assistant.js", string(scriptBytes), nil)
	if err != nil {
		t.Fatalf("Save plugin: %v", err)
	}
	if _, err := m.SetVariables(info.ID, map[string]string{
		"baseUrl": fixture.URL,
		"token":   token,
	}); err != nil {
		t.Fatalf("SetVariables: %v", err)
	}
	resetCalls := func() {
		mu.Lock()
		calls = nil
		mu.Unlock()
	}
	takeCalls := func() []homeAssistantCall {
		mu.Lock()
		defer mu.Unlock()
		return append([]homeAssistantCall(nil), calls...)
	}
	diningIDs := []string{"light.dining_main", "light.dining_strip", "light.dining_spot"}

	// Shared room prefix applies to subsequent bare items in the list.
	resetCalls()
	res := runWithManager(t, m, "关闭餐厅的大灯、灯带和射灯")
	if res.Error != "" || res.Result != "已关闭餐厅大灯，已关闭餐厅灯带，已关闭餐厅射灯" {
		t.Fatalf("multi turn off result = %+v", res)
	}
	got := takeCalls()
	if len(got) != 3 {
		t.Fatalf("multi turn off calls = %+v", got)
	}
	for i, call := range got {
		if call.Domain != "light" || call.Service != "turn_off" || call.Body["entity_id"] != diningIDs[i] {
			t.Fatalf("multi turn off call %d = %+v", i, call)
		}
	}

	resetCalls()
	res = runWithManager(t, m, "打开餐厅的大灯、灯带和射灯")
	if res.Error != "" || res.Result != "已打开餐厅大灯，已打开餐厅灯带，已打开餐厅射灯" {
		t.Fatalf("multi turn on result = %+v", res)
	}
	got = takeCalls()
	if len(got) != 3 {
		t.Fatalf("multi turn on calls = %+v", got)
	}
	for i, call := range got {
		if call.Domain != "light" || call.Service != "turn_on" || call.Body["entity_id"] != diningIDs[i] {
			t.Fatalf("multi turn on call %d = %+v", i, call)
		}
	}

	resetCalls()
	res = runWithManager(t, m, "把餐厅的大灯、灯带和射灯都关掉")
	if res.Error != "" || res.Result != "已关闭餐厅大灯，已关闭餐厅灯带，已关闭餐厅射灯" {
		t.Fatalf("multi suffix off result = %+v", res)
	}
	if got = takeCalls(); len(got) != 3 {
		t.Fatalf("multi suffix off calls = %+v", got)
	}

	resetCalls()
	res = runWithManager(t, m, "把餐厅的大灯、灯带和射灯亮度调到50%")
	if res.Error != "" ||
		res.Result != "已将餐厅大灯亮度调至50%，已将餐厅灯带亮度调至50%，已将餐厅射灯亮度调至50%" {
		t.Fatalf("multi brightness result = %+v", res)
	}
	got = takeCalls()
	if len(got) != 3 {
		t.Fatalf("multi brightness calls = %+v", got)
	}
	for i, call := range got {
		if call.Domain != "light" || call.Service != "turn_on" ||
			call.Body["entity_id"] != diningIDs[i] || call.Body["brightness_pct"] != float64(50) {
			t.Fatalf("multi brightness call %d = %+v", i, call)
		}
	}

	resetCalls()
	res = runWithManager(t, m, "查询餐厅的大灯、灯带和射灯状态")
	if res.Error != "" || !strings.Contains(res.Result, "餐厅大灯当前状态：关闭") ||
		!strings.Contains(res.Result, "餐厅灯带当前状态：关闭") ||
		!strings.Contains(res.Result, "餐厅射灯当前状态：关闭") {
		t.Fatalf("multi query result = %+v", res)
	}
	if got = takeCalls(); len(got) != 0 {
		t.Fatalf("multi query calls = %+v", got)
	}

	// Explicit full names from different rooms work without a shared prefix.
	resetCalls()
	res = runWithManager(t, m, "关闭客厅灯和餐厅大灯")
	if res.Error != "" || res.Result != "已关闭客厅灯，已关闭餐厅大灯" {
		t.Fatalf("multi explicit names result = %+v", res)
	}
	got = takeCalls()
	if len(got) != 2 || got[0].Body["entity_id"] != "light.living_room" ||
		got[1].Body["entity_id"] != "light.dining_main" {
		t.Fatalf("multi explicit names calls = %+v", got)
	}

	// A target item that cannot be matched is ignored silently while the other
	// items still execute.
	resetCalls()
	logBuf.Reset()
	res = runWithManager(t, m, "关闭餐厅的大灯、灯带和不存在灯")
	if res.Error != "" || res.Result != "已关闭餐厅大灯，已关闭餐厅灯带" {
		t.Fatalf("multi partial match result = %+v", res)
	}
	if got = takeCalls(); len(got) != 2 {
		t.Fatalf("multi partial match calls = %+v", got)
	}
	if logs := logBuf.String(); !strings.Contains(logs, "未找到设备，已忽略") || !strings.Contains(logs, "不存在灯") {
		t.Fatalf("multi partial match log = %q", logs)
	}
}

func TestHomeAssistantExamplePluginSceneModes(t *testing.T) {
	scriptBytes, err := os.ReadFile(filepath.Join("embedded", "home-assistant.js"))
	if err != nil {
		t.Fatalf("read example plugin: %v", err)
	}

	const token = "test-ha-token-scene"
	var mu sync.Mutex
	var calls []homeAssistantCall
	fixture := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer "+token {
			w.WriteHeader(http.StatusUnauthorized)
			_, _ = io.WriteString(w, `{"message":"Unauthorized"}`)
			return
		}
		switch {
		case r.Method == http.MethodGet && r.URL.Path == "/api/states":
			w.Header().Set("Content-Type", "application/json")
			_ = json.NewEncoder(w).Encode([]map[string]any{
				{"entity_id": "cover.living_curtain", "state": "open", "attributes": map[string]any{"friendly_name": "客厅窗帘"}},
				{"entity_id": "light.living_main", "state": "on", "attributes": map[string]any{"friendly_name": "客厅主灯"}},
				{"entity_id": "light.living_strip", "state": "on", "attributes": map[string]any{"friendly_name": "客厅灯带"}},
				{"entity_id": "light.dining_main", "state": "on", "attributes": map[string]any{"friendly_name": "餐厅主灯"}},
				{"entity_id": "light.dining_strip", "state": "on", "attributes": map[string]any{"friendly_name": "餐厅灯带"}},
			})
		case r.Method == http.MethodPost && strings.HasPrefix(r.URL.Path, "/api/services/"):
			parts := strings.Split(strings.TrimPrefix(r.URL.Path, "/api/services/"), "/")
			if len(parts) != 2 {
				http.NotFound(w, r)
				return
			}
			body := map[string]any{}
			if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
				t.Errorf("decode service body: %v", err)
			}
			mu.Lock()
			calls = append(calls, homeAssistantCall{Domain: parts[0], Service: parts[1], Body: body})
			mu.Unlock()
			w.Header().Set("Content-Type", "application/json")
			_, _ = io.WriteString(w, `[]`)
		default:
			http.NotFound(w, r)
		}
	}))
	defer fixture.Close()

	var logBuf bytes.Buffer
	logger := slog.New(slog.NewTextHandler(&logBuf, nil))
	m, err := New(t.TempDir(), "", logger)
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	info, err := m.Save("ha-scene", "home-assistant.js", string(scriptBytes), nil)
	if err != nil {
		t.Fatalf("Save plugin: %v", err)
	}
	if _, err := m.SetVariables(info.ID, map[string]string{
		"baseUrl": fixture.URL,
		"token":   token,
		"scenes": `{
			"观影模式": ["关闭客厅的所有窗帘", "关闭客厅所有灯光", "关闭餐厅所有灯光"],
			"回家模式": ["打开客厅的所有灯光", "把餐厅主灯亮度调到30%"],
			"错误步骤模式": ["关闭客厅的所有窗帘", "不存在的自定义指令", "关闭餐厅的灯光"]
		}`,
	}); err != nil {
		t.Fatalf("SetVariables: %v", err)
	}
	resetCalls := func() {
		mu.Lock()
		calls = nil
		mu.Unlock()
	}
	takeCalls := func() []homeAssistantCall {
		mu.Lock()
		defer mu.Unlock()
		return append([]homeAssistantCall(nil), calls...)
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
		return res
	}

	wantMovieResult := "已执行情景模式“观影模式”：已关闭客厅窗帘；已关闭客厅主灯，已关闭客厅灯带；已关闭餐厅主灯，已关闭餐厅灯带"
	wantMovieCalls := []struct {
		domain, service, entity string
	}{
		{"cover", "close_cover", "cover.living_curtain"},
		{"light", "turn_off", "light.living_main"},
		{"light", "turn_off", "light.living_strip"},
		{"light", "turn_off", "light.dining_main"},
		{"light", "turn_off", "light.dining_strip"},
	}
	checkMovieCalls := func(t *testing.T, got []homeAssistantCall) {
		t.Helper()
		if len(got) != len(wantMovieCalls) {
			t.Fatalf("scene movie calls = %+v, want %d", got, len(wantMovieCalls))
		}
		for i, want := range wantMovieCalls {
			if got[i].Domain != want.domain || got[i].Service != want.service ||
				got[i].Body["entity_id"] != want.entity {
				t.Fatalf("scene movie call %d = %+v, want %+v", i, got[i], want)
			}
		}
	}

	// Trigger forms: exact name, 切换到, 切换的, and 打开 + scene name.
	for _, trigger := range []string{"观影模式", "切换到观影模式", "切换的观影模式", "打开观影模式"} {
		resetCalls()
		logBuf.Reset()
		res := run(trigger)
		if res.Error != "" || res.CommandID != "scene" || res.Result != wantMovieResult {
			t.Fatalf("scene trigger %q result = %+v, want %q", trigger, res, wantMovieResult)
		}
		checkMovieCalls(t, takeCalls())
		logs := logBuf.String()
		for _, want := range []string{
			"情景模式开始：观影模式（共3步）",
			"情景模式步骤 1/3：关闭客厅的所有窗帘 → 已关闭客厅窗帘",
			"情景模式步骤 2/3：关闭客厅所有灯光 → 已关闭客厅主灯，已关闭客厅灯带",
			"情景模式步骤 3/3：关闭餐厅所有灯光 → 已关闭餐厅主灯，已关闭餐厅灯带",
			"情景模式完成：观影模式，成功步骤 3 个，失败步骤 0 个",
		} {
			if !strings.Contains(logs, want) {
				t.Fatalf("scene log missing %q: %q", want, logs)
			}
		}
	}

	// Scene steps support brightness commands.
	resetCalls()
	res := run("切换到回家模式")
	if res.Error != "" ||
		res.Result != "已执行情景模式“回家模式”：已打开客厅主灯，已打开客厅灯带；已将餐厅主灯亮度调至30%" {
		t.Fatalf("scene home result = %+v", res)
	}
	got := takeCalls()
	if len(got) != 3 ||
		got[0].Domain != "light" || got[0].Service != "turn_on" || got[0].Body["entity_id"] != "light.living_main" ||
		got[1].Domain != "light" || got[1].Service != "turn_on" || got[1].Body["entity_id"] != "light.living_strip" ||
		got[2].Domain != "light" || got[2].Service != "turn_on" || got[2].Body["entity_id"] != "light.dining_main" ||
		got[2].Body["brightness_pct"] != float64(30) {
		t.Fatalf("scene home calls = %+v", got)
	}

	// A failed step is logged, does not stop following steps, and is included in
	// the failure step count.
	resetCalls()
	logBuf.Reset()
	res = run("错误步骤模式")
	if res.Error != "" ||
		res.Result != "已执行情景模式“错误步骤模式”：已关闭客厅窗帘；已关闭餐厅主灯，已关闭餐厅灯带，存在1个步骤没有执行成功" {
		t.Fatalf("scene failed step result = %+v", res)
	}
	got = takeCalls()
	if len(got) != 3 || got[0].Domain != "cover" || got[2].Body["entity_id"] != "light.dining_strip" {
		t.Fatalf("scene failed step calls = %+v", got)
	}
	logs := logBuf.String()
	for _, want := range []string{
		"情景模式步骤 2/3 失败：不存在的自定义指令：没有匹配到可执行的语音指令",
		"情景模式完成：错误步骤模式，成功步骤 2 个，失败步骤 1 个",
	} {
		if !strings.Contains(logs, want) {
			t.Fatalf("scene failure log missing %q: %q", want, logs)
		}
	}

	// Normal device commands still work when scenes are configured.
	resetCalls()
	res = run("打开客厅主灯")
	if res.Error != "" || res.Result != "已打开客厅主灯" {
		t.Fatalf("normal command with scenes result = %+v", res)
	}
	got = takeCalls()
	if len(got) != 1 || got[0].Domain != "light" || got[0].Service != "turn_on" ||
		got[0].Body["entity_id"] != "light.living_main" {
		t.Fatalf("normal command with scenes calls = %+v", got)
	}

	// Invalid scenes config is reported clearly.
	if _, err := m.SetVariables(info.ID, map[string]string{
		"baseUrl": fixture.URL,
		"token":   token,
		"scenes":  `{bad`,
	}); err != nil {
		t.Fatalf("SetVariables invalid scenes: %v", err)
	}
	res = run("观影模式")
	if res.Error == "" || !strings.Contains(res.Error, "情景模式配置不是有效 JSON") {
		t.Fatalf("invalid scenes result = %+v", res)
	}
}

func TestHomeAssistantExamplePluginGroupsAndAggregateCommands(t *testing.T) {
	scriptBytes, err := os.ReadFile(filepath.Join("embedded", "home-assistant.js"))
	if err != nil {
		t.Fatalf("read example plugin: %v", err)
	}

	const token = "test-ha-token-456"
	var mu sync.Mutex
	var calls []homeAssistantCall
	fixture := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer "+token {
			w.WriteHeader(http.StatusUnauthorized)
			_, _ = io.WriteString(w, `{"message":"Unauthorized"}`)
			return
		}
		switch {
		case r.Method == http.MethodGet && r.URL.Path == "/api/states":
			w.Header().Set("Content-Type", "application/json")
			_ = json.NewEncoder(w).Encode([]map[string]any{
				{"entity_id": "light.dining_main", "state": "on", "attributes": map[string]any{"friendly_name": "餐厅主灯", "brightness": 255}},
				{"entity_id": "light.dining_strip", "state": "off", "attributes": map[string]any{"friendly_name": "餐厅灯带"}},
				{"entity_id": "switch.dining_wall_lamp", "state": "off", "attributes": map[string]any{"friendly_name": "餐厅壁灯"}},
				{"entity_id": "light.pendant", "state": "off", "attributes": map[string]any{"friendly_name": "小吊灯"}},
				{"entity_id": "switch.dining_plug", "state": "off", "attributes": map[string]any{"friendly_name": "餐厅插座"}},
				{"entity_id": "light.living_room", "state": "off", "attributes": map[string]any{"friendly_name": "客厅灯"}},
				{"entity_id": "light.bedroom", "state": "off", "attributes": map[string]any{"friendly_name": "卧室灯"}},
				{"entity_id": "switch.coffee_machine", "state": "off", "attributes": map[string]any{"friendly_name": "咖啡机"}},
				{"entity_id": "climate.living_ac", "state": "cool", "attributes": map[string]any{"friendly_name": "客厅空调"}},
			})
		case r.Method == http.MethodPost && strings.HasPrefix(r.URL.Path, "/api/services/"):
			parts := strings.Split(strings.TrimPrefix(r.URL.Path, "/api/services/"), "/")
			if len(parts) != 2 {
				http.NotFound(w, r)
				return
			}
			body := map[string]any{}
			if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
				t.Errorf("decode service body: %v", err)
			}
			mu.Lock()
			calls = append(calls, homeAssistantCall{Domain: parts[0], Service: parts[1], Body: body})
			mu.Unlock()
			w.Header().Set("Content-Type", "application/json")
			_, _ = io.WriteString(w, `[]`)
		default:
			http.NotFound(w, r)
		}
	}))
	defer fixture.Close()

	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	m, err := New(t.TempDir(), "", logger)
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	info, err := m.Save("ha-groups", "home-assistant.js", string(scriptBytes), nil)
	if err != nil {
		t.Fatalf("Save plugin: %v", err)
	}
	if _, err := m.SetVariables(info.ID, map[string]string{
		"baseUrl": fixture.URL,
		"token":   token,
		"aliases": `{"light.living_room": "客厅大灯"}`,
		"groups":  `{"餐厅灯组": ["light.dining_main", "light.dining_strip"], "客厅灯组": ["客厅大灯", "switch.coffee_machine"], "全屋组": ["餐厅灯组", "客厅灯"], "餐厅": ["light.pendant", "light.dining_main", "switch.dining_plug"]}`,
	}); err != nil {
		t.Fatalf("SetVariables: %v", err)
	}

	resetCalls := func() {
		mu.Lock()
		calls = nil
		mu.Unlock()
	}
	takeCalls := func() []homeAssistantCall {
		t.Helper()
		mu.Lock()
		defer mu.Unlock()
		out := append([]homeAssistantCall(nil), calls...)
		return out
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
		return res
	}
	assertCalls := func(t *testing.T, got []homeAssistantCall, want map[string]map[string]bool) {
		t.Helper()
		total := 0
		for _, ids := range want {
			total += len(ids)
		}
		if len(got) != total {
			t.Fatalf("service calls = %+v, want %d per-device calls", got, total)
		}
		seen := map[string]bool{}
		for _, call := range got {
			key := call.Domain + "/" + call.Service
			expected, ok := want[key]
			if !ok {
				t.Fatalf("unexpected service call = %+v", call)
			}
			ids := callEntityIDs(call.Body)
			if len(ids) != 1 {
				t.Fatalf("call %s entity ids = %v, want single entity per call", key, ids)
			}
			id := ids[0]
			if !expected[id] {
				t.Fatalf("call %s unexpected entity id %q (want %v)", key, id, expected)
			}
			seenKey := key + "|" + id
			if seen[seenKey] {
				t.Fatalf("duplicate service call for %s", seenKey)
			}
			seen[seenKey] = true
		}
		for key, ids := range want {
			for id := range ids {
				if !seen[key+"|"+id] {
					t.Fatalf("missing service call %s for %s", key, id)
				}
			}
		}
	}

	// Device group commands apply to every member.
	resetCalls()
	if res := run("打开餐厅灯组"); res.Error != "" || !strings.Contains(res.Result, "餐厅主灯") || !strings.Contains(res.Result, "餐厅灯带") {
		t.Fatalf("turn on group result = %+v", res)
	}
	assertCalls(t, takeCalls(), map[string]map[string]bool{
		"light/turn_on": sortedIDsSet([]string{"light.dining_main", "light.dining_strip"}),
	})

	resetCalls()
	if res := run("关闭餐厅灯组"); res.Error != "" || !strings.Contains(res.Result, "餐厅主灯") || !strings.Contains(res.Result, "餐厅灯带") {
		t.Fatalf("turn off group result = %+v", res)
	}
	assertCalls(t, takeCalls(), map[string]map[string]bool{
		"light/turn_off": sortedIDsSet([]string{"light.dining_main", "light.dining_strip"}),
	})

	// Group query reports each member state.
	if res := run("查询餐厅灯组状态"); res.Error != "" ||
		!strings.Contains(res.Result, "餐厅主灯当前状态：开启") ||
		!strings.Contains(res.Result, "餐厅灯带当前状态：关闭") {
		t.Fatalf("query group result = %+v", res)
	}

	// Group brightness applies to every member light.
	resetCalls()
	if res := run("把餐厅灯组亮度调到50%"); res.Error != "" || !strings.Contains(res.Result, "餐厅主灯") || !strings.Contains(res.Result, "餐厅灯带") {
		t.Fatalf("group brightness result = %+v", res)
	}
	got := takeCalls()
	if len(got) != 2 {
		t.Fatalf("group brightness calls = %+v, want 2", got)
	}
	for _, call := range got {
		if call.Domain != "light" || call.Service != "turn_on" || call.Body["brightness_pct"] != float64(50) {
			t.Fatalf("group brightness call = %+v", call)
		}
	}

	// Groups can reference aliases, device names, and other groups.
	resetCalls()
	if res := run("打开全屋组"); res.Error != "" || !strings.Contains(res.Result, "客厅灯") {
		t.Fatalf("nested group result = %+v", res)
	}
	assertCalls(t, takeCalls(), map[string]map[string]bool{
		"light/turn_on": sortedIDsSet([]string{"light.dining_main", "light.dining_strip", "light.living_room"}),
	})

	resetCalls()
	if res := run("打开客厅灯组"); res.Error != "" || !strings.Contains(res.Result, "客厅灯") || !strings.Contains(res.Result, "咖啡机") {
		t.Fatalf("alias/mixed group result = %+v", res)
	}
	assertCalls(t, takeCalls(), map[string]map[string]bool{
		"light/turn_on":  sortedIDsSet([]string{"light.living_room"}),
		"switch/turn_on": sortedIDsSet([]string{"switch.coffee_machine"}),
	})

	// Brightness on a group containing a non-light device controls the light and
	// reports the remaining failure count without stopping.
	resetCalls()
	if res := run("把客厅灯组亮度调到50%"); res.Error != "" || res.Result != "已将客厅灯亮度调至50%，存在1个设备没有调节成功" {
		t.Fatalf("mixed group brightness result = %+v", res)
	}
	gotCalls := takeCalls()
	if len(gotCalls) != 1 || gotCalls[0].Domain != "light" || gotCalls[0].Service != "turn_on" ||
		gotCalls[0].Body["entity_id"] != "light.living_room" || gotCalls[0].Body["brightness_pct"] != float64(50) {
		t.Fatalf("mixed group brightness calls = %+v", gotCalls)
	}

	// Room + category aggregate commands: light-domain lights plus switch entities
	// whose name contains 灯, but never plugs or config/mode switches.
	diningLights := map[string]map[string]bool{
		"light/turn_off":  sortedIDsSet([]string{"light.dining_main", "light.dining_strip", "light.pendant"}),
		"switch/turn_off": sortedIDsSet([]string{"switch.dining_wall_lamp"}),
	}
	resetCalls()
	if res := run("关闭餐厅所有的灯"); res.Error != "" ||
		!strings.Contains(res.Result, "餐厅主灯") || !strings.Contains(res.Result, "餐厅灯带") ||
		!strings.Contains(res.Result, "小吊灯") || !strings.Contains(res.Result, "餐厅壁灯") ||
		strings.Contains(res.Result, "餐厅插座") || strings.Contains(res.Result, "客厅灯") {
		t.Fatalf("dining all lights result = %+v", res)
	}
	assertCalls(t, takeCalls(), diningLights)

	diningLightsOn := map[string]map[string]bool{
		"light/turn_on":  sortedIDsSet([]string{"light.dining_main", "light.dining_strip", "light.pendant"}),
		"switch/turn_on": sortedIDsSet([]string{"switch.dining_wall_lamp"}),
	}
	resetCalls()
	if res := run("打开餐厅所有的灯"); res.Error != "" || !strings.Contains(res.Result, "小吊灯") || !strings.Contains(res.Result, "餐厅壁灯") ||
		strings.Contains(res.Result, "餐厅插座") {
		t.Fatalf("dining all lights on result = %+v", res)
	}
	assertCalls(t, takeCalls(), diningLightsOn)

	// Suffix phrasing without 所有 also aggregates by room + category when no exact
	// device name matches.
	resetCalls()
	if res := run("把餐厅的灯都关掉"); res.Error != "" || !strings.Contains(res.Result, "小吊灯") || !strings.Contains(res.Result, "餐厅壁灯") ||
		strings.Contains(res.Result, "餐厅插座") {
		t.Fatalf("suffix dining lights result = %+v", res)
	}
	assertCalls(t, takeCalls(), map[string]map[string]bool{
		"light/turn_off":  sortedIDsSet([]string{"light.dining_main", "light.dining_strip", "light.pendant"}),
		"switch/turn_off": sortedIDsSet([]string{"switch.dining_wall_lamp"}),
	})

	// Whole-home lights and all controllable devices.
	allLights := map[string]map[string]bool{
		"light/turn_off":  sortedIDsSet([]string{"light.dining_main", "light.dining_strip", "light.pendant", "light.living_room", "light.bedroom"}),
		"switch/turn_off": sortedIDsSet([]string{"switch.dining_wall_lamp"}),
	}
	resetCalls()
	if res := run("关闭所有灯"); res.Error != "" ||
		!strings.Contains(res.Result, "卧室灯") || !strings.Contains(res.Result, "餐厅壁灯") ||
		strings.Contains(res.Result, "咖啡机") || strings.Contains(res.Result, "餐厅插座") || strings.Contains(res.Result, "客厅空调") {
		t.Fatalf("all lights off result = %+v", res)
	}
	assertCalls(t, takeCalls(), allLights)

	resetCalls()
	if res := run("打开家里所有的灯"); res.Error != "" || !strings.Contains(res.Result, "卧室灯") || !strings.Contains(res.Result, "餐厅壁灯") ||
		strings.Contains(res.Result, "咖啡机") {
		t.Fatalf("home all lights on result = %+v", res)
	}
	assertCalls(t, takeCalls(), map[string]map[string]bool{
		"light/turn_on":  sortedIDsSet([]string{"light.dining_main", "light.dining_strip", "light.pendant", "light.living_room", "light.bedroom"}),
		"switch/turn_on": sortedIDsSet([]string{"switch.dining_wall_lamp"}),
	})

	resetCalls()
	if res := run("关闭所有设备"); res.Error != "" ||
		!strings.Contains(res.Result, "咖啡机") || !strings.Contains(res.Result, "餐厅插座") || !strings.Contains(res.Result, "客厅空调") {
		t.Fatalf("all devices off result = %+v", res)
	}
	assertCalls(t, takeCalls(), map[string]map[string]bool{
		"light/turn_off":   sortedIDsSet([]string{"light.dining_main", "light.dining_strip", "light.pendant", "light.living_room", "light.bedroom"}),
		"switch/turn_off":  sortedIDsSet([]string{"switch.dining_wall_lamp", "switch.dining_plug", "switch.coffee_machine"}),
		"climate/turn_off": sortedIDsSet([]string{"climate.living_ac"}),
	})

	// Query all lights in a room.
	if res := run("查询餐厅所有的灯状态"); res.Error != "" ||
		!strings.Contains(res.Result, "餐厅主灯") || !strings.Contains(res.Result, "餐厅灯带") || !strings.Contains(res.Result, "餐厅壁灯") ||
		!strings.Contains(res.Result, "小吊灯") ||
		strings.Contains(res.Result, "餐厅插座") || strings.Contains(res.Result, "客厅灯") {
		t.Fatalf("query dining all lights result = %+v", res)
	}

	// Unknown room/category target is ignored silently and issues no calls.
	resetCalls()
	if res := run("关闭书房所有的灯"); res.Error != "" || res.Result != "" {
		t.Fatalf("missing room lights result = %+v", res)
	}
	if len(takeCalls()) != 0 {
		t.Fatal("missing aggregate target issued service calls")
	}

	// Invalid group configuration is reported instead of silently ignoring groups.
	if _, err := m.SetVariables(info.ID, map[string]string{
		"baseUrl": fixture.URL,
		"token":   token,
		"groups":  `{not-json`,
	}); err != nil {
		t.Fatalf("SetVariables invalid groups: %v", err)
	}
	if res := run("打开客厅灯"); res.Error == "" || !strings.Contains(res.Error, "设备组配置不是有效 JSON") {
		t.Fatalf("invalid groups config result = %+v", res)
	}

	// Device access whitelist blocks devices outside the list; config action still lists all.
	if _, err := m.SetVariables(info.ID, map[string]string{
		"baseUrl":          fixture.URL,
		"token":            token,
		"deviceAccessMode": "whitelist",
		"deviceAccessList": `["light.living_room"]`,
	}); err != nil {
		t.Fatalf("SetVariables whitelist: %v", err)
	}
	resetCalls()
	if res := run("打开客厅灯"); res.Error != "" || !strings.Contains(res.Result, "客厅灯") {
		t.Fatalf("whitelist allowed result = %+v", res)
	}
	if len(takeCalls()) != 1 {
		t.Fatalf("whitelist allowed calls = %+v", takeCalls())
	}
	resetCalls()
	if res := run("打开卧室灯"); res.Error != "" || res.Result != "" {
		t.Fatalf("whitelist blocked result = %+v", res)
	}
	if len(takeCalls()) != 0 {
		t.Fatalf("whitelist blocked issued calls: %+v", takeCalls())
	}
	if res := run("家里有哪些设备"); !strings.Contains(res.Result, "客厅灯") || strings.Contains(res.Result, "卧室灯") {
		t.Fatalf("whitelist device list = %+v", res)
	}
	rawAll, err := m.RunConfigAction(context.Background(), info.ID, "list_devices", nil)
	if err != nil {
		t.Fatalf("list_devices with whitelist: %v", err)
	}
	allDevices, _ := rawAll.([]any)
	foundBlocked := false
	for _, item := range allDevices {
		if entry, ok := item.(map[string]any); ok && entry["entity_id"] == "light.bedroom" {
			foundBlocked = true
		}
	}
	if !foundBlocked {
		t.Fatalf("config device list should still include blocked device: %#v", rawAll)
	}

	// Device access blacklist blocks only listed devices.
	if _, err := m.SetVariables(info.ID, map[string]string{
		"baseUrl":          fixture.URL,
		"token":            token,
		"deviceAccessMode": "blacklist",
		"deviceAccessList": `["light.bedroom"]`,
	}); err != nil {
		t.Fatalf("SetVariables blacklist: %v", err)
	}
	resetCalls()
	if res := run("打开客厅灯"); res.Error != "" || res.Result == "" {
		t.Fatalf("blacklist allowed result = %+v", res)
	}
	if len(takeCalls()) != 1 {
		t.Fatalf("blacklist allowed calls = %+v", takeCalls())
	}
	resetCalls()
	if res := run("打开卧室灯"); res.Error != "" || res.Result != "" {
		t.Fatalf("blacklist blocked result = %+v", res)
	}
	if len(takeCalls()) != 0 {
		t.Fatalf("blacklist blocked issued calls: %+v", takeCalls())
	}

	// Clearing the mode restores the default (all devices allowed).
	if _, err := m.SetVariables(info.ID, map[string]string{
		"baseUrl": fixture.URL,
		"token":   token,
	}); err != nil {
		t.Fatalf("SetVariables default access: %v", err)
	}
	resetCalls()
	if res := run("打开卧室灯"); res.Error != "" || !strings.Contains(res.Result, "卧室灯") {
		t.Fatalf("default access result = %+v", res)
	}
	if len(takeCalls()) != 1 {
		t.Fatalf("default access calls = %+v", takeCalls())
	}
}

func runWithManager(t *testing.T, m *Manager, query string) ExecResult {
	t.Helper()
	res, err := m.Run(context.Background(), query, DeviceInfo{DID: "did-1", Name: "测试音箱"}, RunOptions{})
	if err != nil {
		t.Fatalf("Run(%q): %v", query, err)
	}
	return res
}
