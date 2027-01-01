package voiceplugins

import (
	"context"
	"crypto/md5"
	"encoding/hex"
	"encoding/json"
	"fmt"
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

type nexhomeControlCall struct {
	Address    string
	Identifier string
	Value      any
}

type nexhomeFixture struct {
	t         *testing.T
	mu        sync.Mutex
	sn        string
	props     map[string]map[string]any
	calls     []nexhomeControlCall
	loginHits int
	devHits   int
}

func md5HexString(text string) string {
	sum := md5.Sum([]byte(text))
	return hex.EncodeToString(sum[:])
}

func (f *nexhomeFixture) addDevice(address, name, typ string, values map[string]any) map[string]any {
	if values == nil {
		values = map[string]any{}
	}
	f.props[address] = values
	return map[string]any{
		"id":      "id-" + address,
		"name":    name,
		"type":    typ,
		"address": address,
	}
}

func (f *nexhomeFixture) setProp(address, identifier string, value any) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.props[address] == nil {
		f.props[address] = map[string]any{}
	}
	f.props[address][identifier] = value
}

func (f *nexhomeFixture) handler(devices []map[string]any) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		timeHeader := r.Header.Get("Time")
		password := r.Header.Get("Password")
		expectedPassword := md5HexString(md5HexString(f.sn) + md5HexString(timeHeader))
		if timeHeader == "" || password == "" ||
			r.Header.Get("Appid") != "10000106" || r.Header.Get("Version") != "v1" {
			f.t.Errorf("missing auth headers: Time=%q Password=%q Appid=%q Version=%q", timeHeader, password, r.Header.Get("Appid"), r.Header.Get("Version"))
			w.WriteHeader(http.StatusUnauthorized)
			_, _ = io.WriteString(w, `{"message":"Unauthorized"}`)
			return
		}
		if password != expectedPassword {
			w.WriteHeader(http.StatusUnauthorized)
			_, _ = io.WriteString(w, `{"message":"Unauthorized"}`)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		switch {
		case r.Method == http.MethodPost && r.URL.Path == "/smarthome/login":
			f.mu.Lock()
			f.loginHits++
			f.mu.Unlock()
			_, _ = io.WriteString(w, `{"result":{}}`)
		case r.Method == http.MethodGet && r.URL.Path == "/smarthome/devices":
			f.mu.Lock()
			f.devHits++
			f.mu.Unlock()
			_ = json.NewEncoder(w).Encode(map[string]any{
				"result": map[string]any{"elements": devices},
			})
		case r.Method == http.MethodPost && r.URL.Path == "/smarthome/devices/properties/realtime":
			var body struct {
				Properties []struct {
					Address    string `json:"address"`
					Identifier string `json:"identifier"`
				} `json:"properties"`
			}
			if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
				f.t.Errorf("decode properties body: %v", err)
				w.WriteHeader(http.StatusBadRequest)
				return
			}
			entries := make([]map[string]any, 0, len(body.Properties))
			f.mu.Lock()
			for _, item := range body.Properties {
				values, ok := f.props[item.Address]
				if !ok {
					continue
				}
				value, ok := values[item.Identifier]
				if !ok {
					continue
				}
				entries = append(entries, map[string]any{
					"address":    item.Address,
					"identifier": item.Identifier,
					"value":      value,
				})
			}
			f.mu.Unlock()
			_ = json.NewEncoder(w).Encode(map[string]any{
				"result": map[string]any{"deviceProperty": entries},
			})
		case r.Method == http.MethodPost && strings.HasPrefix(r.URL.Path, "/smarthome/devices/") && strings.HasSuffix(r.URL.Path, "/control"):
			address := strings.TrimSuffix(strings.TrimPrefix(r.URL.Path, "/smarthome/devices/"), "/control")
			var body struct {
				Identifier string `json:"identifier"`
				Value      any    `json:"value"`
			}
			if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
				f.t.Errorf("decode control body: %v", err)
				w.WriteHeader(http.StatusBadRequest)
				return
			}
			f.mu.Lock()
			if _, ok := f.props[address]; !ok {
				f.mu.Unlock()
				w.WriteHeader(http.StatusNotFound)
				_, _ = io.WriteString(w, `{"message":"device not found"}`)
				return
			}
			if f.props[address] == nil {
				f.props[address] = map[string]any{}
			}
			f.props[address][body.Identifier] = body.Value
			f.calls = append(f.calls, nexhomeControlCall{Address: address, Identifier: body.Identifier, Value: body.Value})
			f.mu.Unlock()
			_, _ = io.WriteString(w, `{"result":{}}`)
		default:
			http.NotFound(w, r)
		}
	}
}

func (f *nexhomeFixture) resetCalls() {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.calls = nil
}

func (f *nexhomeFixture) takeCalls() []nexhomeControlCall {
	f.mu.Lock()
	defer f.mu.Unlock()
	out := append([]nexhomeControlCall(nil), f.calls...)
	f.calls = nil
	return out
}

func nexhomeCallValue(call nexhomeControlCall) string {
	switch v := call.Value.(type) {
	case string:
		return v
	case float64:
		if v == float64(int64(v)) {
			return fmt.Sprintf("%d", int64(v))
		}
		return fmt.Sprintf("%v", v)
	case nil:
		return ""
	default:
		return fmt.Sprintf("%v", v)
	}
}

type nexhomeTransport func(*http.Request) (*http.Response, error)

func (fn nexhomeTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	return fn(req)
}

func TestNexhomeDeviceListReset(t *testing.T) {
	m, err := New(t.TempDir(), "", nil)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := m.SetVariables(BuiltinNexhomeID, map[string]string{"baseUrl": "gateway.test:8085", "sn": "TEST-SN-123456"}); err != nil {
		t.Fatal(err)
	}
	reads := 0
	m.client.Transport = nexhomeTransport(func(req *http.Request) (*http.Response, error) {
		if req.Body != nil {
			defer req.Body.Close()
		}
		body := `{}`
		switch req.Method + " " + req.URL.Path {
		case "POST /smarthome/login":
		case "GET /smarthome/devices":
			reads++
			if reads != 2 {
				return nil, fmt.Errorf("read: connection reset by peer")
			}
			body = `{"result":{"elements":[{"address":"light","name":"餐厅灯","type":"1"}]}}`
		default:
			return nil, fmt.Errorf("unexpected request: %s", req.URL.Path)
		}
		return &http.Response{StatusCode: 200, Body: io.NopCloser(strings.NewReader(body))}, nil
	})
	list := func() error {
		_, err := m.RunConfigAction(context.Background(), BuiltinNexhomeID, "list_devices", nil)
		return err
	}
	if err := list(); err != nil || reads != 2 {
		t.Fatalf("transient reset: reads=%d err=%v", reads, err)
	}
	if err := list(); err == nil || !strings.Contains(err.Error(), "connection reset by peer") || reads != 4 {
		t.Fatalf("persistent reset: reads=%d err=%v", reads, err)
	}
}

func TestNexhomeExamplePlugin(t *testing.T) {
	scriptBytes, err := os.ReadFile(filepath.Join("embedded", "nexhome.js"))
	if err != nil {
		t.Fatalf("read example plugin: %v", err)
	}

	const sn = "TEST-SN-123456"
	fixture := &nexhomeFixture{t: t, sn: sn, props: map[string]map[string]any{}}
	devices := []map[string]any{
		fixture.addDevice("addr-light", "客厅灯", "2", map[string]any{"PowerSwitch": "0", "Brightness": 40}),
		fixture.addDevice("addr-strip", "客厅灯带", "1", map[string]any{"PowerSwitch": "0"}),
		fixture.addDevice("addr-dining", "餐厅吊灯", "1", map[string]any{"PowerSwitch": "0"}),
		fixture.addDevice("addr-color", "书房灯", "51", map[string]any{"PowerSwitch": "0", "Brightness": 30, "ColorTem": 2700}),
		fixture.addDevice("addr-ac", "主卧空调", "3", map[string]any{
			"PowerSwitch": "0", "WorkMode": "0", "Windspeed": "0", "Temperature": "27", "TemperatureSet": "26",
		}),
		fixture.addDevice("addr-curtain", "客厅窗帘", "6", map[string]any{"Location": 0}),
		fixture.addDevice("addr-curtain2", "次卧窗帘", "108", map[string]any{"Open": "0", "Close": "1"}),
		fixture.addDevice("addr-fan", "客厅新风", "10", map[string]any{"PowerSwitch": "0", "Windspeed": "0"}),
		fixture.addDevice("addr-heat", "卫生间地暖", "35", map[string]any{"PowerSwitch": "0", "Temperature": "20", "TemperatureSet": "22"}),
		fixture.addDevice("addr-glass", "浴室雾化玻璃", "132", map[string]any{"PowerSwitch": "0"}),
		fixture.addDevice("addr-sensor", "客厅温湿度", "5", map[string]any{"Temperature": "24.5", "Humidity": "55"}),
		fixture.addDevice("addr-unknown", "未知面板", "999", map[string]any{}),
	}
	gateway := httptest.NewServer(fixture.handler(devices))
	defer gateway.Close()

	dir := t.TempDir()
	var logBuf strings.Builder
	logger := slog.New(slog.NewTextHandler(&logBuf, nil))
	m, err := New(dir, "", logger)
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	info, err := m.Save("nexhome-test", "nexhome.js", string(scriptBytes), nil)
	if err != nil {
		t.Fatalf("Save example plugin: %v", err)
	}
	if info.Name != "NEXHOME 语音控制" || info.Version != "1.1.2" || len(info.Commands) != 13 ||
		len(info.Variables) != 8 || len(info.ConfigActions) != 1 || info.ConfigActions[0] != "list_devices" {
		t.Fatalf("plugin info = %+v", info)
	}
	if info.Help == nil || len(info.Help.Sections) != 6 || info.Help.Intro == "" {
		t.Fatalf("plugin help = %+v", info.Help)
	}
	if info.Variables[0].Key != "baseUrl" || info.Variables[0].Group != "连接配置" ||
		info.Variables[1].Key != "sn" || info.Variables[1].Group != "连接配置" ||
		info.Variables[2].Key != "onWords" || info.Variables[7].Key != "deviceListCommands" {
		t.Fatalf("plugin variables = %+v", info.Variables)
	}
	if len(info.Commands[0].Examples) != 2 || info.Commands[0].Examples[0] != "刷新NEXHOME设备" {
		t.Fatalf("command examples = %+v", info.Commands[0])
	}

	if res := runWithManager(t, m, "打开客厅灯"); res.Error == "" || !strings.Contains(res.Error, "NEXHOME 网关地址") {
		t.Fatalf("unconfigured address result = %+v", res)
	}
	if _, err := m.SetVariables(info.ID, map[string]string{
		"baseUrl": strings.TrimPrefix(gateway.URL, "http://"),
	}); err != nil {
		t.Fatalf("SetVariables baseUrl: %v", err)
	}
	if res := runWithManager(t, m, "打开客厅灯"); res.Error == "" || !strings.Contains(res.Error, "IOTID") {
		t.Fatalf("unconfigured sn result = %+v", res)
	}

	if _, err := m.SetVariables(info.ID, map[string]string{
		"baseUrl": strings.TrimPrefix(gateway.URL, "http://"),
		"sn":      sn,
	}); err != nil {
		t.Fatalf("SetVariables: %v", err)
	}
	// Configuration values survive a manager reload from disk.
	reloaded, err := New(dir, "", logger)
	if err != nil {
		t.Fatalf("reload manager: %v", err)
	}
	reloadedInfo, ok := reloaded.Get(info.ID)
	if !ok || reloadedInfo.VariableValues["sn"] != sn || len(reloadedInfo.Variables) != 8 {
		t.Fatalf("reloaded plugin = %+v, %v", reloadedInfo, ok)
	}
	m = reloaded

	// Config action exposes the device list for the plugin detail UI.
	rawDevices, err := m.RunConfigAction(context.Background(), info.ID, "list_devices", nil)
	if err != nil {
		t.Fatalf("RunConfigAction list_devices: %v", err)
	}
	deviceList, ok := rawDevices.([]any)
	if !ok || len(deviceList) != len(devices) {
		t.Fatalf("list_devices result = %#v", rawDevices)
	}
	foundLight, foundSensor, foundUnknown := false, false, false
	for _, item := range deviceList {
		device, ok := item.(map[string]any)
		if !ok {
			t.Fatalf("device entry = %#v", item)
		}
		switch device["entity_id"] {
		case "addr-light":
			foundLight = device["name"] == "客厅灯" && device["domain"] == "调光灯" && device["controllable"] == true
		case "addr-sensor":
			foundSensor = device["name"] == "客厅温湿度" && device["controllable"] == false
		case "addr-unknown":
			foundUnknown = device["controllable"] == false
		}
	}
	if !foundLight || !foundSensor || !foundUnknown {
		t.Fatalf("list_devices entries missing expected devices: %#v", deviceList)
	}
	if _, err := m.RunConfigAction(context.Background(), info.ID, "missing_action", nil); err != ErrConfigActionNotFound {
		t.Fatalf("missing action err = %v", err)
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
	assertCall := func(call nexhomeControlCall, address, identifier, value string) {
		t.Helper()
		if call.Address != address || call.Identifier != identifier || nexhomeCallValue(call) != value {
			t.Fatalf("control call = %+v, want %s %s=%s", call, address, identifier, value)
		}
	}

	// Turn on / off light.
	fixture.resetCalls()
	if res := run("打开客厅灯"); res.Error != "" || res.Result != "已打开客厅灯" {
		t.Fatalf("turn on result = %+v", res)
	}
	calls := fixture.takeCalls()
	if len(calls) != 1 {
		t.Fatalf("turn on calls = %+v", calls)
	}
	assertCall(calls[0], "addr-light", "PowerSwitch", "1")
	if res := run("关闭客厅灯"); res.Error != "" || res.Result != "已关闭客厅灯" {
		t.Fatalf("turn off result = %+v", res)
	}
	calls = fixture.takeCalls()
	if len(calls) != 1 {
		t.Fatalf("turn off calls = %+v", calls)
	}
	assertCall(calls[0], "addr-light", "PowerSwitch", "0")

	// Brightness (digits and Chinese percent), including powering on first.
	fixture.resetCalls()
	if res := run("把客厅灯亮度调到60%"); res.Error != "" || res.Result != "已将客厅灯亮度调至60%" {
		t.Fatalf("brightness result = %+v", res)
	}
	calls = fixture.takeCalls()
	if len(calls) < 2 {
		t.Fatalf("brightness calls = %+v", calls)
	}
	assertCall(calls[len(calls)-1], "addr-light", "Brightness", "60")
	assertCall(calls[0], "addr-light", "PowerSwitch", "1")
	if res := run("客厅灯亮度百分之四十五"); res.Error != "" || res.Result != "已将客厅灯亮度调至45%" {
		t.Fatalf("chinese brightness result = %+v", res)
	}
	calls = fixture.takeCalls()
	assertCall(calls[len(calls)-1], "addr-light", "Brightness", "45")
	if res := run("把客厅灯亮度调到0%"); res.Error != "" || res.Result != "已关闭客厅灯" {
		t.Fatalf("zero brightness result = %+v", res)
	}
	calls = fixture.takeCalls()
	if len(calls) != 1 {
		t.Fatalf("zero brightness calls = %+v", calls)
	}
	assertCall(calls[0], "addr-light", "PowerSwitch", "0")

	// Color temperature by kelvin and warm light words.
	fixture.resetCalls()
	if res := run("把书房灯色温调到4000K"); res.Error != "" || res.Result != "已将书房灯色温调至4000K" {
		t.Fatalf("color temp result = %+v", res)
	}
	calls = fixture.takeCalls()
	assertCall(calls[len(calls)-1], "addr-color", "ColorTem", "4000")
	if res := run("把书房灯调成暖光"); res.Error != "" || res.Result != "已将书房灯色温调至2700K" {
		t.Fatalf("warm light result = %+v", res)
	}
	calls = fixture.takeCalls()
	assertCall(calls[len(calls)-1], "addr-color", "ColorTem", "2700")
	fixture.resetCalls()
	if res := run("把客厅灯色温调到4000K"); res.Error != "" || !strings.Contains(res.Result, "存在1个设备没有调节成功") {
		t.Fatalf("non color temp light result = %+v", res)
	}
	if calls := fixture.takeCalls(); len(calls) != 0 {
		t.Fatalf("non color temp light issued calls: %+v", calls)
	}

	// Temperature on AC and floor heating.
	fixture.resetCalls()
	if res := run("把主卧空调调到26度"); res.Error != "" || res.Result != "已将主卧空调温度调至26度" {
		t.Fatalf("temperature result = %+v", res)
	}
	calls = fixture.takeCalls()
	if len(calls) != 1 {
		t.Fatalf("temperature calls = %+v", calls)
	}
	assertCall(calls[0], "addr-ac", "TemperatureSet", "26")
	if res := run("主卧空调温度设为二十五"); res.Error != "" || res.Result != "已将主卧空调温度调至25度" {
		t.Fatalf("chinese temperature result = %+v", res)
	}
	calls = fixture.takeCalls()
	assertCall(calls[len(calls)-1], "addr-ac", "TemperatureSet", "25")
	if res := run("主卧空调温度设为25.5"); res.Error != "" || res.Result != "已将主卧空调温度调至25.5度" {
		t.Fatalf("decimal temperature result = %+v", res)
	}
	calls = fixture.takeCalls()
	assertCall(calls[len(calls)-1], "addr-ac", "TemperatureSet", "25.5")
	if res := run("把卫生间地暖温度设为24度"); res.Error != "" || res.Result != "已将卫生间地暖温度调至24度" {
		t.Fatalf("floor heating result = %+v", res)
	}
	calls = fixture.takeCalls()
	assertCall(calls[len(calls)-1], "addr-heat", "TemperatureSet", "24")

	// AC mode and fan speed.
	fixture.resetCalls()
	if res := run("把主卧空调调到制冷模式"); res.Error != "" || res.Result != "已将主卧空调切换到制冷模式" {
		t.Fatalf("climate mode result = %+v", res)
	}
	calls = fixture.takeCalls()
	if len(calls) < 2 {
		t.Fatalf("climate mode calls = %+v", calls)
	}
	assertCall(calls[0], "addr-ac", "PowerSwitch", "1")
	assertCall(calls[len(calls)-1], "addr-ac", "WorkMode", "0")
	if res := run("打开主卧空调制热模式"); res.Error != "" || res.Result != "已将主卧空调切换到制热模式" {
		t.Fatalf("open climate mode result = %+v", res)
	}
	calls = fixture.takeCalls()
	assertCall(calls[len(calls)-1], "addr-ac", "WorkMode", "1")
	fixture.resetCalls()
	if res := run("把主卧空调风速调到高速"); res.Error != "" || res.Result != "已将主卧空调风速调至高速" {
		t.Fatalf("fan speed result = %+v", res)
	}
	calls = fixture.takeCalls()
	assertCall(calls[len(calls)-1], "addr-ac", "Windspeed", "3")
	fixture.resetCalls()
	if res := run("把客厅新风调到低速"); res.Error != "" || res.Result != "已将客厅新风风速调至低速" {
		t.Fatalf("fresh air speed result = %+v", res)
	}
	calls = fixture.takeCalls()
	if len(calls) < 2 {
		t.Fatalf("fresh air speed calls = %+v", calls)
	}
	assertCall(calls[0], "addr-fan", "PowerSwitch", "1")
	assertCall(calls[len(calls)-1], "addr-fan", "Windspeed", "1")
	fixture.resetCalls()
	if res := run("把客厅灯风速调到高速"); res.Error != "" || !strings.Contains(res.Result, "存在1个设备没有调节成功") {
		t.Fatalf("light fan speed result = %+v", res)
	}
	if calls := fixture.takeCalls(); len(calls) != 0 {
		t.Fatalf("light fan speed issued calls: %+v", calls)
	}

	// Curtains: open, close, stop and position.
	fixture.resetCalls()
	if res := run("打开客厅窗帘"); res.Error != "" || res.Result != "已打开客厅窗帘" {
		t.Fatalf("open curtain result = %+v", res)
	}
	calls = fixture.takeCalls()
	if len(calls) != 1 {
		t.Fatalf("open curtain calls = %+v", calls)
	}
	assertCall(calls[0], "addr-curtain", "Open", "1")
	if res := run("关闭客厅窗帘"); res.Error != "" || res.Result != "已关闭客厅窗帘" {
		t.Fatalf("close curtain result = %+v", res)
	}
	calls = fixture.takeCalls()
	if len(calls) != 1 {
		t.Fatalf("close curtain calls = %+v", calls)
	}
	assertCall(calls[0], "addr-curtain", "Close", "1")
	if res := run("暂停客厅窗帘"); res.Error != "" || res.Result != "已停止客厅窗帘" {
		t.Fatalf("stop curtain result = %+v", res)
	}
	calls = fixture.takeCalls()
	if len(calls) != 1 {
		t.Fatalf("stop curtain calls = %+v", calls)
	}
	assertCall(calls[0], "addr-curtain", "Stop", "1")
	if res := run("把客厅窗帘打开到50%"); res.Error != "" || res.Result != "已将客厅窗帘位置调至50%" {
		t.Fatalf("curtain position result = %+v", res)
	}
	calls = fixture.takeCalls()
	if len(calls) != 1 {
		t.Fatalf("curtain position calls = %+v", calls)
	}
	assertCall(calls[0], "addr-curtain", "Location", "50")
	if res := run("客厅窗帘位置调到80%"); res.Error != "" || res.Result != "已将客厅窗帘位置调至80%" {
		t.Fatalf("curtain position 2 result = %+v", res)
	}
	calls = fixture.takeCalls()
	assertCall(calls[len(calls)-1], "addr-curtain", "Location", "80")
	if res := run("把客厅窗帘调到40%"); res.Error != "" || res.Result != "已将客厅窗帘位置调至40%" {
		t.Fatalf("curtain percent fallback result = %+v", res)
	}
	calls = fixture.takeCalls()
	assertCall(calls[len(calls)-1], "addr-curtain", "Location", "40")
	fixture.resetCalls()
	if res := run("把次卧窗帘打开到50%"); res.Error != "" || !strings.Contains(res.Result, "存在1个设备没有调节成功") {
		t.Fatalf("non-position curtain result = %+v", res)
	}
	if calls := fixture.takeCalls(); len(calls) != 0 {
		t.Fatalf("non-position curtain issued calls: %+v", calls)
	}
	fixture.resetCalls()
	if res := run("打开次卧窗帘"); res.Error != "" || res.Result != "已打开次卧窗帘" {
		t.Fatalf("open on/off curtain result = %+v", res)
	}
	calls = fixture.takeCalls()
	if len(calls) != 1 {
		t.Fatalf("open on/off curtain calls = %+v", calls)
	}
	assertCall(calls[0], "addr-curtain2", "Open", "1")
	if res := run("关闭次卧窗帘"); res.Error != "" || res.Result != "已关闭次卧窗帘" {
		t.Fatalf("close on/off curtain result = %+v", res)
	}
	calls = fixture.takeCalls()
	if len(calls) != 1 {
		t.Fatalf("close on/off curtain calls = %+v", calls)
	}
	assertCall(calls[0], "addr-curtain2", "Close", "1")
	fixture.setProp("addr-curtain2", "Open", "0")
	fixture.setProp("addr-curtain2", "Close", "1")

	// Switch device.
	fixture.resetCalls()
	if res := run("打开浴室雾化玻璃"); res.Error != "" || res.Result != "已打开浴室雾化玻璃" {
		t.Fatalf("switch result = %+v", res)
	}
	calls = fixture.takeCalls()
	if len(calls) != 1 {
		t.Fatalf("switch calls = %+v", calls)
	}
	assertCall(calls[0], "addr-glass", "PowerSwitch", "1")

	// State queries read fresh properties from the gateway (including external changes).
	fixture.setProp("addr-light", "PowerSwitch", "1")
	fixture.setProp("addr-light", "Brightness", 60)
	if res := run("查询客厅灯状态"); res.Error != "" ||
		!strings.Contains(res.Result, "客厅灯当前状态：开启") || !strings.Contains(res.Result, "亮度60%") {
		t.Fatalf("query light result = %+v", res)
	}
	if res := run("客厅温度多少"); res.Error != "" ||
		res.Result != "客厅温湿度当前：温度24.5度，湿度55%" {
		t.Fatalf("query sensor result = %+v", res)
	}
	if res := run("主卧空调怎么样了"); res.Error != "" ||
		!strings.Contains(res.Result, "主卧空调当前状态：开启") ||
		!strings.Contains(res.Result, "模式制热") ||
		!strings.Contains(res.Result, "风速高速") ||
		!strings.Contains(res.Result, "当前温度27度") ||
		!strings.Contains(res.Result, "目标温度25.5度") {
		t.Fatalf("query climate result = %+v", res)
	}
	if res := run("次卧窗帘状态怎么样"); res.Error != "" || !strings.Contains(res.Result, "次卧窗帘当前状态：关闭") {
		t.Fatalf("query cover result = %+v", res)
	}

	// Device list and refresh.
	if res := run("家里有哪些设备"); res.Error != "" ||
		!strings.Contains(res.Result, "共找到 10 个可控设备") || !strings.Contains(res.Result, "客厅灯") ||
		strings.Contains(res.Result, "客厅温湿度") {
		t.Fatalf("device list result = %+v", res)
	}
	fixture.mu.Lock()
	beforeDevHits := fixture.devHits
	fixture.mu.Unlock()
	if res := run("刷新NEXHOME设备"); res.Error != "" || res.Result != "已刷新 NEXHOME 设备，共 12 个设备，其中 10 个可控设备" {
		t.Fatalf("refresh result = %+v", res)
	}
	fixture.mu.Lock()
	afterDevHits := fixture.devHits
	fixture.mu.Unlock()
	if afterDevHits <= beforeDevHits {
		t.Fatalf("refresh device hits = %d, before %d", afterDevHits, beforeDevHits)
	}

	// Aliases (canonical and legacy), groups, nested groups, multi-targets and room aggregate.
	if _, err := m.SetVariables(info.ID, map[string]string{
		"baseUrl": strings.TrimPrefix(gateway.URL, "http://"),
		"sn":      sn,
		"aliases": `{"addr-light": "客厅大灯", "全部灯": ["addr-light", "addr-strip"]}`,
		"groups":  `{"客厅灯组": ["addr-light", "addr-strip"], "餐厅灯组": ["餐厅吊灯"], "全屋组": ["客厅灯组", "addr-dining"]}`,
	}); err != nil {
		t.Fatalf("SetVariables aliases/groups: %v", err)
	}
	fixture.resetCalls()
	if res := run("打开客厅大灯"); res.Error != "" || res.Result != "已打开客厅灯" {
		t.Fatalf("canonical alias result = %+v", res)
	}
	calls = fixture.takeCalls()
	if len(calls) != 1 {
		t.Fatalf("alias calls = %+v", calls)
	}
	assertCall(calls[0], "addr-light", "PowerSwitch", "1")
	fixture.resetCalls()
	if res := run("打开全部灯"); res.Error != "" || res.Result != "已打开客厅灯，已打开客厅灯带" {
		t.Fatalf("legacy alias result = %+v", res)
	}
	calls = fixture.takeCalls()
	if len(calls) != 2 {
		t.Fatalf("legacy alias calls = %+v", calls)
	}
	fixture.resetCalls()
	if res := run("打开客厅灯组"); res.Error != "" ||
		!strings.Contains(res.Result, "客厅灯") || !strings.Contains(res.Result, "客厅灯带") {
		t.Fatalf("group result = %+v", res)
	}
	calls = fixture.takeCalls()
	if len(calls) != 2 {
		t.Fatalf("group calls = %+v", calls)
	}
	fixture.resetCalls()
	if res := run("打开全屋组"); res.Error != "" ||
		!strings.Contains(res.Result, "客厅灯") || !strings.Contains(res.Result, "餐厅吊灯") {
		t.Fatalf("nested group result = %+v", res)
	}
	calls = fixture.takeCalls()
	if len(calls) != 3 {
		t.Fatalf("nested group calls = %+v", calls)
	}
	fixture.resetCalls()
	if res := run("关闭客厅大灯和餐厅吊灯"); res.Error != "" ||
		!strings.Contains(res.Result, "客厅灯") || !strings.Contains(res.Result, "餐厅吊灯") {
		t.Fatalf("multi target result = %+v", res)
	}
	calls = fixture.takeCalls()
	if len(calls) != 2 {
		t.Fatalf("multi target calls = %+v", calls)
	}
	fixture.resetCalls()
	if res := run("关闭客厅所有的灯"); res.Error != "" ||
		!strings.Contains(res.Result, "客厅灯") || !strings.Contains(res.Result, "客厅灯带") ||
		strings.Contains(res.Result, "餐厅吊灯") || strings.Contains(res.Result, "书房灯") {
		t.Fatalf("aggregate lights result = %+v", res)
	}
	calls = fixture.takeCalls()
	if len(calls) != 2 {
		t.Fatalf("aggregate lights calls = %+v", calls)
	}
	fixture.resetCalls()
	if res := run("关闭所有灯"); res.Error != "" ||
		!strings.Contains(res.Result, "客厅灯") || !strings.Contains(res.Result, "餐厅吊灯") || !strings.Contains(res.Result, "书房灯") {
		t.Fatalf("all lights result = %+v", res)
	}
	calls = fixture.takeCalls()
	if len(calls) != 4 {
		t.Fatalf("all lights calls = %+v", calls)
	}
	fixture.resetCalls()
	if res := run("关闭厨房所有的灯"); res.Error != "" || res.Result != "" {
		t.Fatalf("missing aggregate result = %+v", res)
	}
	if calls := fixture.takeCalls(); len(calls) != 0 {
		t.Fatalf("missing aggregate issued calls: %+v", calls)
	}
	fixture.resetCalls()
	if res := run("关闭不存在的设备"); res.Error != "" || res.Result != "" {
		t.Fatalf("missing device result = %+v", res)
	}
	if calls := fixture.takeCalls(); len(calls) != 0 {
		t.Fatalf("missing device issued calls: %+v", calls)
	}

	// Group state query and group brightness.
	if res := run("查询客厅灯组状态"); res.Error != "" ||
		!strings.Contains(res.Result, "客厅灯当前状态") || !strings.Contains(res.Result, "客厅灯带当前状态") {
		t.Fatalf("query group result = %+v", res)
	}
	fixture.resetCalls()
	if res := run("把客厅灯组亮度调到50%"); res.Error != "" ||
		res.Result != "已将客厅灯亮度调至50%，存在1个设备没有调节成功" {
		t.Fatalf("mixed group brightness result = %+v", res)
	}

	// Local scenes execute steps in order, including aggregate and temperature.
	if _, err := m.SetVariables(info.ID, map[string]string{
		"baseUrl": strings.TrimPrefix(gateway.URL, "http://"),
		"sn":      sn,
		"aliases": `{"addr-light": "客厅大灯"}`,
		"scenes":  `{"观影模式": ["关闭客厅所有的灯", "关闭客厅窗帘", "把主卧空调调到26度"]}`,
	}); err != nil {
		t.Fatalf("SetVariables scenes: %v", err)
	}
	fixture.resetCalls()
	if res := run("切换到观影模式"); res.Error != "" ||
		!strings.HasPrefix(res.Result, "已执行情景模式“观影模式”：") ||
		!strings.Contains(res.Result, "已关闭客厅灯") || !strings.Contains(res.Result, "已关闭客厅窗帘") ||
		!strings.Contains(res.Result, "已将主卧空调温度调至26度") {
		t.Fatalf("scene result = %+v", res)
	}
	calls = fixture.takeCalls()
	if len(calls) < 4 {
		t.Fatalf("scene calls = %+v", calls)
	}

	// Custom voice keywords replace the defaults.
	if _, err := m.SetVariables(info.ID, map[string]string{
		"baseUrl":  strings.TrimPrefix(gateway.URL, "http://"),
		"sn":       sn,
		"onWords":  "点亮",
		"offWords": "熄灭",
	}); err != nil {
		t.Fatalf("SetVariables custom keywords: %v", err)
	}
	fixture.resetCalls()
	if res := run("点亮客厅灯"); res.Error != "" || res.Result != "已打开客厅灯" {
		t.Fatalf("custom on word result = %+v", res)
	}
	if res := run("熄灭客厅灯"); res.Error != "" || res.Result != "已关闭客厅灯" {
		t.Fatalf("custom off word result = %+v", res)
	}
	if unmatched, err := m.Run(context.Background(), "打开客厅灯", DeviceInfo{DID: "did-1", Name: "测试音箱"}, RunOptions{}); err != nil || unmatched.Matched {
		t.Fatalf("removed default on word still matched: %+v, %v", unmatched, err)
	}

	// Invalid configured JSON is reported clearly.
	if _, err := m.SetVariables(info.ID, map[string]string{
		"baseUrl": strings.TrimPrefix(gateway.URL, "http://"),
		"sn":      sn,
		"groups":  `{not-json`,
	}); err != nil {
		t.Fatalf("SetVariables invalid groups: %v", err)
	}
	if res := run("打开客厅灯"); res.Error == "" || !strings.Contains(res.Error, "设备组配置不是有效 JSON") {
		t.Fatalf("invalid groups result = %+v", res)
	}

	// Wrong SN / authentication failure is reported with a clear hint.
	if _, err := m.SetVariables(info.ID, map[string]string{
		"baseUrl": strings.TrimPrefix(gateway.URL, "http://"),
		"sn":      "WRONG-SN",
	}); err != nil {
		t.Fatalf("SetVariables wrong SN: %v", err)
	}
	if res := run("刷新NEXHOME设备"); res.Error == "" || !strings.Contains(res.Error, "认证失败") {
		t.Fatalf("auth failure result = %+v", res)
	}

	// Device access whitelist blocks devices outside the list; config action still lists all.
	if _, err := m.SetVariables(info.ID, map[string]string{
		"baseUrl":          strings.TrimPrefix(gateway.URL, "http://"),
		"sn":               sn,
		"deviceAccessMode": "whitelist",
		"deviceAccessList": `["addr-light"]`,
	}); err != nil {
		t.Fatalf("SetVariables whitelist: %v", err)
	}
	fixture.resetCalls()
	if res := run("打开客厅灯"); res.Error != "" || res.Result != "已打开客厅灯" {
		t.Fatalf("whitelist allowed result = %+v", res)
	}
	if calls := fixture.takeCalls(); len(calls) != 1 {
		t.Fatalf("whitelist allowed calls = %+v", calls)
	}
	fixture.resetCalls()
	if res := run("打开餐厅吊灯"); res.Error != "" || res.Result != "" {
		t.Fatalf("whitelist blocked result = %+v", res)
	}
	if calls := fixture.takeCalls(); len(calls) != 0 {
		t.Fatalf("whitelist blocked issued calls: %+v", calls)
	}
	if res := run("家里有哪些设备"); !strings.Contains(res.Result, "客厅灯") || strings.Contains(res.Result, "餐厅吊灯") {
		t.Fatalf("whitelist device list = %+v", res)
	}
	rawAll, err := m.RunConfigAction(context.Background(), info.ID, "list_devices", nil)
	if err != nil {
		t.Fatalf("list_devices with whitelist: %v", err)
	}
	allDevices, _ := rawAll.([]any)
	foundBlocked := false
	for _, item := range allDevices {
		if entry, ok := item.(map[string]any); ok && entry["entity_id"] == "addr-dining" {
			foundBlocked = true
		}
	}
	if !foundBlocked {
		t.Fatalf("config device list should still include blocked device: %#v", rawAll)
	}

	// Device access blacklist blocks only listed devices.
	if _, err := m.SetVariables(info.ID, map[string]string{
		"baseUrl":          strings.TrimPrefix(gateway.URL, "http://"),
		"sn":               sn,
		"deviceAccessMode": "blacklist",
		"deviceAccessList": `["addr-dining"]`,
	}); err != nil {
		t.Fatalf("SetVariables blacklist: %v", err)
	}
	fixture.resetCalls()
	if res := run("打开客厅灯"); res.Error != "" || res.Result != "已打开客厅灯" {
		t.Fatalf("blacklist allowed result = %+v", res)
	}
	fixture.resetCalls()
	if res := run("打开餐厅吊灯"); res.Error != "" || res.Result != "" {
		t.Fatalf("blacklist blocked result = %+v", res)
	}
	if calls := fixture.takeCalls(); len(calls) != 0 {
		t.Fatalf("blacklist blocked issued calls: %+v", calls)
	}

	// Clearing the mode restores the default (all devices allowed).
	if _, err := m.SetVariables(info.ID, map[string]string{
		"baseUrl": strings.TrimPrefix(gateway.URL, "http://"),
		"sn":      sn,
	}); err != nil {
		t.Fatalf("SetVariables default access: %v", err)
	}
	fixture.resetCalls()
	if res := run("打开餐厅吊灯"); res.Error != "" || res.Result != "已打开餐厅吊灯" {
		t.Fatalf("default access result = %+v", res)
	}

	// Configured SN and request signatures must never appear in logs.
	if strings.Contains(logBuf.String(), sn) || strings.Contains(logBuf.String(), "WRONG-SN") {
		t.Fatalf("SN leaked into logs: %s", logBuf.String())
	}
}
