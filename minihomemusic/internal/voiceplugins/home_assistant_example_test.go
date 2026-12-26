package voiceplugins

import (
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
	scriptBytes, err := os.ReadFile(filepath.Join("..", "..", "examples", "voice-plugins", "home-assistant.js"))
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
	if info.Name != "Home Assistant 语音控制" || len(info.Commands) != 7 {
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
	if info.Help == nil || info.Help.Intro == "" || len(info.Help.Sections) != 5 ||
		info.Help.Sections[0].Title != "首次使用（4 步）" || len(info.Help.Sections[0].Items) != 4 {
		t.Fatalf("plugin help = %+v", info.Help)
	}
	if len(info.Commands) != 7 || len(info.Commands[0].Examples) != 2 || info.Commands[0].Examples[0] != "刷新智能家居设备" {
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

	// Missing device and authentication failure are reported as voice plugin errors.
	if res := run("打开不存在的设备"); res.Error == "" || !strings.Contains(res.Error, "没有找到名为“不存在的设备”的设备") {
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
	scriptBytes, err := os.ReadFile(filepath.Join("..", "..", "examples", "voice-plugins", "home-assistant.js"))
	if err != nil {
		t.Fatalf("read example plugin: %v", err)
	}

	const token = "test-ha-token-123"
	var mu sync.Mutex
	serviceCalls := 0
	fixture := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer "+token {
			w.WriteHeader(http.StatusUnauthorized)
			_, _ = io.WriteString(w, `{"message":"Unauthorized"}`)
			return
		}
		switch {
		case r.Method == http.MethodGet && r.URL.Path == "/api/states":
			w.Header().Set("Content-Type", "application/json")
			_, _ = io.WriteString(w, `[{"entity_id":"light.offline_lamp","state":"unavailable","attributes":{"friendly_name":"离线灯"}}]`)
		case r.Method == http.MethodPost && strings.HasPrefix(r.URL.Path, "/api/services/"):
			mu.Lock()
			serviceCalls++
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
	info, err := m.Save("ha-offline", "home-assistant.js", string(scriptBytes), nil)
	if err != nil {
		t.Fatalf("Save plugin: %v", err)
	}
	if _, err := m.SetVariables(info.ID, map[string]string{
		"baseUrl": fixture.URL,
		"token":   token,
	}); err != nil {
		t.Fatalf("SetVariables: %v", err)
	}

	// State queries still describe unavailable devices.
	query := runWithManager(t, m, "查询离线灯状态")
	if query.Error != "" || !strings.Contains(query.Result, "不可用") {
		t.Fatalf("query unavailable result = %+v", query)
	}

	// Control commands must not report success while Home Assistant keeps the entity unavailable.
	for _, command := range []string{"打开离线灯", "关闭离线灯", "把离线灯亮度调到50%"} {
		res := runWithManager(t, m, command)
		if res.Error == "" || !strings.Contains(res.Error, "不可用（unavailable）") || !strings.Contains(res.Error, "light.offline_lamp") {
			t.Fatalf("%q result = %+v", command, res)
		}
	}
	mu.Lock()
	calls := serviceCalls
	mu.Unlock()
	if calls != 0 {
		t.Fatalf("service calls = %d, want 0 for unavailable entities", calls)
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

func TestHomeAssistantExamplePluginGroupsAndAggregateCommands(t *testing.T) {
	scriptBytes, err := os.ReadFile(filepath.Join("..", "..", "examples", "voice-plugins", "home-assistant.js"))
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
		if len(got) != len(want) {
			t.Fatalf("service calls = %+v, want %d grouped calls", got, len(want))
		}
		for _, call := range got {
			key := call.Domain + "/" + call.Service
			expected, ok := want[key]
			if !ok {
				t.Fatalf("unexpected service call = %+v", call)
			}
			ids := callEntityIDs(call.Body)
			if len(ids) != len(expected) {
				t.Fatalf("call %s entity ids = %v, want %v", key, ids, expected)
			}
			for _, id := range ids {
				if !expected[id] {
					t.Fatalf("call %s unexpected entity id %q (want %v)", key, id, expected)
				}
			}
			delete(want, key)
		}
		if len(want) != 0 {
			t.Fatalf("missing service calls: %+v", want)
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

	// Brightness on a group containing a non-light device fails before any service call.
	resetCalls()
	if res := run("把客厅灯组亮度调到50%"); res.Error == "" || !strings.Contains(res.Error, "不是灯光设备") {
		t.Fatalf("mixed group brightness result = %+v", res)
	}
	if len(takeCalls()) != 0 {
		t.Fatal("mixed group brightness issued service calls before validation")
	}

	// Room + category aggregate commands: only lights in the dining room, including
	// switch-based lamps and lights from the same-name "餐厅" group, and never the
	// dining room plug.
	diningLights := map[string]map[string]bool{
		"light/turn_off":  sortedIDsSet([]string{"light.dining_main", "light.dining_strip", "light.pendant"}),
		"switch/turn_off": sortedIDsSet([]string{"switch.dining_wall_lamp"}),
	}
	resetCalls()
	if res := run("关闭餐厅所有的灯"); res.Error != "" ||
		!strings.Contains(res.Result, "餐厅主灯") || !strings.Contains(res.Result, "餐厅灯带") || !strings.Contains(res.Result, "餐厅壁灯") ||
		!strings.Contains(res.Result, "小吊灯") ||
		strings.Contains(res.Result, "餐厅插座") || strings.Contains(res.Result, "客厅灯") {
		t.Fatalf("dining all lights result = %+v", res)
	}
	assertCalls(t, takeCalls(), diningLights)

	diningLightsOn := map[string]map[string]bool{
		"light/turn_on":  sortedIDsSet([]string{"light.dining_main", "light.dining_strip", "light.pendant"}),
		"switch/turn_on": sortedIDsSet([]string{"switch.dining_wall_lamp"}),
	}
	resetCalls()
	if res := run("打开餐厅所有的灯"); res.Error != "" || !strings.Contains(res.Result, "餐厅壁灯") || !strings.Contains(res.Result, "小吊灯") || strings.Contains(res.Result, "餐厅插座") {
		t.Fatalf("dining all lights on result = %+v", res)
	}
	assertCalls(t, takeCalls(), diningLightsOn)

	// Suffix phrasing without 所有 also aggregates by room + category when no exact
	// device name matches.
	resetCalls()
	if res := run("把餐厅的灯都关掉"); res.Error != "" || !strings.Contains(res.Result, "餐厅壁灯") || !strings.Contains(res.Result, "小吊灯") || strings.Contains(res.Result, "餐厅插座") {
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
	if res := run("打开家里所有的灯"); res.Error != "" || !strings.Contains(res.Result, "卧室灯") || strings.Contains(res.Result, "咖啡机") {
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

	// Unknown room/category target reports a clear error and issues no calls.
	resetCalls()
	if res := run("关闭书房所有的灯"); res.Error == "" || !strings.Contains(res.Error, "没有找到“书房”里的灯") {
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
}

func runWithManager(t *testing.T, m *Manager, query string) ExecResult {
	t.Helper()
	res, err := m.Run(context.Background(), query, DeviceInfo{DID: "did-1", Name: "测试音箱"}, RunOptions{})
	if err != nil {
		t.Fatalf("Run(%q): %v", query, err)
	}
	return res
}
