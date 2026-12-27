package voiceplugins

import (
	"context"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"strings"
	"testing"

	"minihomemusic/internal/mihome"
)

func mjsProp(iid int, typ, format string, access []string, extra map[string]any) map[string]any {
	prop := map[string]any{
		"iid":    iid,
		"type":   "urn:miot-spec-v2:property:" + typ + ":00000000:test:1",
		"format": format,
		"access": access,
	}
	for key, value := range extra {
		prop[key] = value
	}
	return prop
}

func mjsValueList(values ...any) []any {
	out := make([]any, 0, len(values)/2)
	for i := 0; i+1 < len(values); i += 2 {
		out = append(out, map[string]any{
			"value":       values[i],
			"description": values[i+1],
		})
	}
	return out
}

func mjsService(iid int, serviceType string, props []any, actions ...map[string]any) map[string]any {
	service := map[string]any{
		"iid":        iid,
		"type":       "urn:miot-spec-v2:service:" + serviceType + ":00007800:test:1",
		"properties": props,
	}
	if len(actions) > 0 {
		service["actions"] = actions
	}
	return service
}

func mjsAction(iid int, actionType string) map[string]any {
	return map[string]any{
		"iid":  iid,
		"type": "urn:miot-spec-v2:action:" + actionType + ":00002800:test:1",
	}
}

func mjsSpec(deviceType string, services ...map[string]any) map[string]any {
	list := make([]any, len(services))
	for i, service := range services {
		list[i] = service
	}
	return map[string]any{
		"type":     "urn:miot-spec-v2:device:" + deviceType + ":0000A000:test:1",
		"services": list,
	}
}

func buildMijiaSpecs() map[string]map[string]any {
	light := mjsSpec("light",
		mjsService(2, "light", []any{
			mjsProp(1, "on", "bool", []string{"read", "write", "notify"}, nil),
			mjsProp(2, "brightness", "uint8", []string{"read", "write", "notify"}, map[string]any{
				"unit": "percentage", "value-range": []any{1, 100, 1},
			}),
			mjsProp(3, "color-temperature", "uint32", []string{"read", "write", "notify"}, map[string]any{
				"unit": "kelvin", "value-range": []any{2500, 6500, 1},
			}),
		}),
	)
	outlet := mjsSpec("outlet",
		mjsService(2, "switch", []any{
			mjsProp(1, "on", "bool", []string{"read", "write", "notify"}, nil),
		}),
	)
	ac := mjsSpec("air-conditioner",
		mjsService(2, "air-conditioner", []any{
			mjsProp(1, "on", "bool", []string{"read", "write", "notify"}, nil),
			mjsProp(2, "mode", "uint8", []string{"read", "write", "notify"}, map[string]any{
				"value-list": mjsValueList(0, "Auto", 1, "Cool", 2, "Dry", 3, "Heat", 4, "Fan"),
			}),
			mjsProp(3, "target-temperature", "float", []string{"read", "write", "notify"}, map[string]any{
				"unit": "celsius", "value-range": []any{16, 30, 1},
			}),
		}),
		mjsService(3, "fan-control", []any{
			mjsProp(1, "fan-level", "uint8", []string{"read", "write", "notify"}, map[string]any{
				"value-list": mjsValueList(0, "Auto", 1, "Low", 2, "Medium", 3, "High"),
			}),
		}),
		mjsService(4, "environment", []any{
			mjsProp(1, "temperature", "float", []string{"read", "notify"}, map[string]any{
				"unit": "celsius", "value-range": []any{-30, 100, 0.1},
			}),
			mjsProp(2, "relative-humidity", "uint8", []string{"read", "notify"}, map[string]any{
				"unit": "percentage", "value-range": []any{0, 100, 1},
			}),
		}),
	)
	curtain := mjsSpec("curtain",
		mjsService(2, "curtain", []any{
			mjsProp(1, "motor-control", "uint8", []string{"write"}, map[string]any{
				"value-list": mjsValueList(0, "Pause", 1, "Open", 2, "Close"),
			}),
			mjsProp(2, "status", "uint8", []string{"read", "notify"}, map[string]any{
				"value-list": mjsValueList(1, "Opening", 2, "Closing", 3, "Obstacle Stop", 4, "Stop"),
			}),
			mjsProp(3, "current-position", "uint8", []string{"read", "notify"}, map[string]any{
				"unit": "percentage", "value-range": []any{0, 100, 1},
			}),
			mjsProp(4, "target-position", "uint8", []string{"read", "write"}, map[string]any{
				"unit": "percentage", "value-range": []any{0, 100, 1},
			}),
		}),
	)
	sensor := mjsSpec("temperature-humidity-sensor",
		mjsService(2, "temperature-humidity-sensor", []any{
			mjsProp(1, "temperature", "float", []string{"read", "notify"}, map[string]any{
				"unit": "celsius", "value-range": []any{-30, 100, 0.1},
			}),
			mjsProp(2, "relative-humidity", "uint8", []string{"read", "notify"}, map[string]any{
				"unit": "percentage", "value-range": []any{0, 100, 1},
			}),
		}),
		mjsService(3, "battery", []any{
			mjsProp(1, "battery-level", "uint8", []string{"read", "notify"}, map[string]any{
				"unit": "percentage", "value-range": []any{0, 100, 1},
			}),
		}),
	)
	vacuum := mjsSpec("vacuum",
		mjsService(140, "battery", []any{
			mjsProp(1, "battery-level", "uint8", []string{"read", "notify"}, map[string]any{
				"unit": "percentage", "value-range": []any{0, 100, 1},
			}),
		}, mjsAction(1, "start-charge")),
		mjsService(371, "vacuum", []any{
			mjsProp(1, "status", "uint8", []string{"read", "notify"}, map[string]any{
				"value-list": mjsValueList(0, "Sleeping", 1, "Idle", 2, "Cleaning", 3, "Back Home"),
			}),
		}, mjsAction(1, "start-sweep"), mjsAction(2, "stop-sweeping")),
	)
	speaker := mjsSpec("speaker",
		mjsService(2, "speaker", []any{
			mjsProp(1, "volume", "uint8", []string{"read", "write"}, map[string]any{
				"unit": "percentage", "value-range": []any{0, 100, 1},
			}),
		}),
	)
	ceilingFan := mjsSpec("ceiling-fan",
		mjsService(2, "ceiling-fan", []any{
			mjsProp(1, "on", "bool", []string{"read", "write", "notify"}, nil),
			mjsProp(2, "fan-level", "int32", []string{"read", "write", "notify"}, map[string]any{
				"value-list": mjsValueList(0, "Auto", 1, "Level1"),
			}),
		}),
		mjsService(3, "fan-speed-control", []any{
			mjsProp(1, "fan-speed-control", "int32", []string{"read", "write", "notify"}, map[string]any{
				"unit": "percentage", "value-range": []any{25, 100, 1},
			}),
		}),
	)
	humidifier := mjsSpec("humidifier",
		mjsService(2, "humidifier", []any{
			mjsProp(1, "on", "bool", []string{"read", "write", "notify"}, nil),
			mjsProp(2, "fan-level", "uint8", []string{"read", "write", "notify"}, map[string]any{
				"value-list": mjsValueList(0, "Auto", 1, "Level1", 2, "Level2", 3, "Level3"),
			}),
			mjsProp(3, "target-humidity", "uint8", []string{"read", "write", "notify"}, map[string]any{
				"unit": "percentage", "value-range": []any{30, 80, 1},
			}),
		}),
	)
	purifier := mjsSpec("air-purifier",
		mjsService(2, "air-purifier", []any{
			mjsProp(1, "on", "bool", []string{"read", "write", "notify"}, nil),
			mjsProp(2, "mode", "uint8", []string{"read", "write", "notify"}, map[string]any{
				"value-list": mjsValueList(0, "Smart", 1, "Silent", 2, "Strong"),
			}),
		}),
		mjsService(3, "environment", []any{
			mjsProp(1, "temperature", "float", []string{"read", "notify"}, map[string]any{
				"unit": "celsius", "value-range": []any{-30, 100, 0.1},
			}),
			mjsProp(2, "relative-humidity", "uint8", []string{"read", "notify"}, map[string]any{
				"unit": "percentage", "value-range": []any{0, 100, 1},
			}),
			mjsProp(3, "pm2.5-density", "float", []string{"read", "notify"}, map[string]any{
				"value-range": []any{0, 1000, 1},
			}),
		}),
		mjsService(4, "filter", []any{
			mjsProp(1, "filter-life-level", "uint8", []string{"read", "notify"}, map[string]any{
				"unit": "percentage", "value-range": []any{0, 100, 1},
			}),
		}),
	)
	bathHeater := mjsSpec("bath-heater",
		mjsService(2, "ptc-bath-heater", []any{
			mjsProp(1, "mode", "uint8", []string{"read", "write", "notify"}, map[string]any{
				"value-list": mjsValueList(2, "Heat", 3, "Ventilate", 4, "Dry", 1, "Fan", 5, "Idle"),
			}),
		}),
	)
	irFan := mjsSpec("fan",
		mjsService(2, "ir-fan-control", []any{},
			mjsAction(1, "fan-speed-down"),
			mjsAction(2, "fan-speed-up"),
			mjsAction(3, "turn-off"),
			mjsAction(4, "turn-on"),
		),
	)
	return map[string]map[string]any{
		"yeelink.light.test":      light,
		"lumi.plug.test":          outlet,
		"lumi.acpartner.test":     ac,
		"lumi.curtain.test":       curtain,
		"lfsmt.sensor.test":       sensor,
		"lambot.vacuum.test":      vacuum,
		"xiaomi.wifispeaker.test": speaker,
		"dmaker.fan.test":         ceilingFan,
		"zhimi.humidifier.test":   humidifier,
		"baomi.purifier.test":     purifier,
		"huayi.bath.test":         bathHeater,
		"orvibo.fan.test":         irFan,
	}
}

type mijiaPropCall struct {
	DID   string
	Props []mihome.Prop
}

type mijiaActionCall struct {
	DID        string
	SIID, AIID int
	Args       []any
}

type fakeMijiaService struct {
	devices     []mihome.Device
	specs       map[string]map[string]any
	values      map[string]any
	failSet     map[string]int
	setCalls    []mijiaPropCall
	getCalls    []mijiaPropCall
	actionCalls []mijiaActionCall
}

func newFakeMijiaService() *fakeMijiaService {
	specs := buildMijiaSpecs()
	devices := []mihome.Device{
		{DID: "light-living", Name: "客厅吸顶灯", Model: "yeelink.light.test", Online: true, RoomName: "客厅"},
		{DID: "light-dining", Name: "餐厅吊灯", Model: "yeelink.light.test", Online: true, RoomName: "餐厅"},
		{DID: "light-study", Name: "书房台灯", Model: "yeelink.light.test", Online: true, RoomName: "书房"},
		{DID: "ac-master", Name: "主卧空调", Model: "lumi.acpartner.test", Online: true, RoomName: "主卧"},
		{DID: "curtain-living", Name: "客厅窗帘", Model: "lumi.curtain.test", Online: true, RoomName: "客厅"},
		{DID: "sensor-living", Name: "客厅温湿度", Model: "lfsmt.sensor.test", Online: true, RoomName: "客厅"},
		{DID: "vacuum-1", Name: "扫地机器人", Model: "lambot.vacuum.test", Online: true, RoomName: "客厅"},
		{DID: "plug-bedroom", Name: "卧室插座", Model: "lumi.plug.test", Online: true, RoomName: "卧室"},
		{DID: "plug-offline", Name: "离线插座", Model: "lumi.plug.test", Online: false, RoomName: "书房"},
		{DID: "plug-broken", Name: "故障插座", Model: "lumi.plug.test", Online: true, RoomName: "书房"},
		{DID: "speaker-1", Name: "小爱音箱", Model: "xiaomi.wifispeaker.test", Online: true, RoomName: "客厅"},
		{DID: "fan-ceiling", Name: "客厅吊扇", Model: "dmaker.fan.test", Online: true, RoomName: "客厅"},
		{DID: "humidifier-1", Name: "客厅加湿器", Model: "zhimi.humidifier.test", Online: true, RoomName: "客厅"},
		{DID: "purifier-1", Name: "客厅净化器", Model: "baomi.purifier.test", Online: true, RoomName: "客厅"},
		{DID: "bath-1", Name: "卫生间浴霸", Model: "huayi.bath.test", Online: true, RoomName: "卫生间"},
		{DID: "ir-fan", Name: "风扇遥控", Model: "orvibo.fan.test", Online: true, RoomName: "客厅"},
		{DID: "window-balcony", Name: "阳台窗户", Model: "lumi.curtain.test", Online: true, RoomName: "阳台"},
		{DID: "unknown-1", Name: "未知设备", Model: "unknown.model", Online: true, RoomName: "客厅"},
	}
	values := map[string]any{
		"light-living|2|1":   false,
		"light-living|2|2":   30,
		"light-living|2|3":   3000,
		"light-dining|2|1":   false,
		"light-dining|2|2":   80,
		"light-dining|2|3":   4000,
		"light-study|2|1":    false,
		"light-study|2|2":    50,
		"light-study|2|3":    3500,
		"ac-master|2|1":      false,
		"ac-master|2|2":      1,
		"ac-master|2|3":      24,
		"ac-master|3|1":      0,
		"ac-master|4|1":      26.5,
		"ac-master|4|2":      50,
		"curtain-living|2|2": 4,
		"curtain-living|2|3": 20,
		"curtain-living|2|4": 20,
		"sensor-living|2|1":  24.5,
		"sensor-living|2|2":  55,
		"sensor-living|3|1":  88,
		"vacuum-1|140|1":     70,
		"vacuum-1|371|1":     1,
		"plug-bedroom|2|1":   false,
		"plug-offline|2|1":   false,
		"plug-broken|2|1":    false,
		"speaker-1|2|1":      50,
		"fan-ceiling|2|1":    false,
		"fan-ceiling|2|2":    0,
		"fan-ceiling|3|1":    25,
		"humidifier-1|2|1":   false,
		"humidifier-1|2|2":   0,
		"humidifier-1|2|3":   50,
		"purifier-1|2|1":     false,
		"purifier-1|2|2":     0,
		"purifier-1|3|1":     25.5,
		"purifier-1|3|2":     40,
		"purifier-1|3|3":     18,
		"purifier-1|4|1":     85,
		"bath-1|2|1":         5,
		"window-balcony|2|2": 4,
		"window-balcony|2|3": 20,
		"window-balcony|2|4": 20,
	}
	return &fakeMijiaService{
		devices: devices,
		specs:   specs,
		values:  values,
		failSet: map[string]int{"plug-broken": 101},
	}
}

func (f *fakeMijiaService) ListDevices(ctx context.Context) ([]mihome.Device, error) {
	return append([]mihome.Device(nil), f.devices...), nil
}

func (f *fakeMijiaService) Spec(ctx context.Context, model string) (map[string]any, error) {
	if spec, ok := f.specs[model]; ok {
		return spec, nil
	}
	return nil, errors.New("未找到 MIoT 设备规格")
}

func (f *fakeMijiaService) GetProps(ctx context.Context, did string, props []mihome.Prop) ([]mihome.PropResult, error) {
	f.getCalls = append(f.getCalls, mijiaPropCall{DID: did, Props: append([]mihome.Prop(nil), props...)})
	results := make([]mihome.PropResult, 0, len(props))
	for _, prop := range props {
		value, ok := f.values[fmt.Sprintf("%s|%d|%d", did, prop.SIID, prop.PIID)]
		if !ok {
			results = append(results, mihome.PropResult{DID: did, SIID: prop.SIID, PIID: prop.PIID, Code: 3})
			continue
		}
		results = append(results, mihome.PropResult{DID: did, SIID: prop.SIID, PIID: prop.PIID, Code: 0, Value: value})
	}
	return results, nil
}

func (f *fakeMijiaService) SetProps(ctx context.Context, did string, props []mihome.Prop) ([]mihome.PropResult, error) {
	f.setCalls = append(f.setCalls, mijiaPropCall{DID: did, Props: append([]mihome.Prop(nil), props...)})
	if code := f.failSet[did]; code != 0 {
		results := make([]mihome.PropResult, 0, len(props))
		for _, prop := range props {
			results = append(results, mihome.PropResult{DID: did, SIID: prop.SIID, PIID: prop.PIID, Code: code})
		}
		return results, nil
	}
	results := make([]mihome.PropResult, 0, len(props))
	for _, prop := range props {
		f.values[fmt.Sprintf("%s|%d|%d", did, prop.SIID, prop.PIID)] = prop.Value
		results = append(results, mihome.PropResult{DID: did, SIID: prop.SIID, PIID: prop.PIID, Code: 0})
	}
	return results, nil
}

func (f *fakeMijiaService) Action(ctx context.Context, did string, siid, aiid int, args []any) error {
	f.actionCalls = append(f.actionCalls, mijiaActionCall{DID: did, SIID: siid, AIID: aiid, Args: append([]any(nil), args...)})
	switch {
	case did == "vacuum-1" && siid == 371 && aiid == 1:
		f.values["vacuum-1|371|1"] = 2
	case did == "vacuum-1" && siid == 371 && aiid == 2:
		f.values["vacuum-1|371|1"] = 1
	}
	return nil
}

func (f *fakeMijiaService) resetCalls() {
	f.setCalls = nil
	f.getCalls = nil
	f.actionCalls = nil
}

func (f *fakeMijiaService) value(did string, siid, piid int) any {
	return f.values[fmt.Sprintf("%s|%d|%d", did, siid, piid)]
}

func (f *fakeMijiaService) numericValue(did string, siid, piid int) float64 {
	switch v := f.value(did, siid, piid).(type) {
	case int:
		return float64(v)
	case int64:
		return float64(v)
	case float64:
		return v
	case bool:
		if v {
			return 1
		}
		return 0
	}
	return 0
}

func newMijiaTestManager(t *testing.T) (*Manager, *fakeMijiaService) {
	t.Helper()
	fake := newFakeMijiaService()
	m, err := New(t.TempDir(), "", slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	m.SetMiHome(fake)
	if _, err := m.Toggle(BuiltinMijiaID, true); err != nil {
		t.Fatalf("enable mijia builtin: %v", err)
	}
	return m, fake
}

func runMijia(t *testing.T, m *Manager, query string) ExecResult {
	t.Helper()
	res, err := m.Run(context.Background(), query, DeviceInfo{DID: "speaker-1", Name: "测试音箱"}, RunOptions{})
	if err != nil {
		t.Fatalf("Run(%q): %v", query, err)
	}
	if !res.Matched || res.PluginID != BuiltinMijiaID {
		t.Fatalf("Run(%q) not matched to mijia: %+v", query, res)
	}
	if res.Error != "" {
		t.Fatalf("Run(%q) error: %+v", query, res)
	}
	return res
}

func TestMijiaPluginBasicControls(t *testing.T) {
	m, fake := newMijiaTestManager(t)

	res := runMijia(t, m, "打开客厅灯")
	if !strings.Contains(res.Result, "客厅吸顶灯") {
		t.Fatalf("turn on result = %+v", res)
	}
	if got := fake.value("light-living", 2, 1); got != true {
		t.Fatalf("light-living on = %#v", got)
	}

	runMijia(t, m, "关闭客厅灯")
	if got := fake.value("light-living", 2, 1); got != false {
		t.Fatalf("light-living off = %#v", got)
	}

	runMijia(t, m, "把客厅灯亮度调到60%")
	if got := fake.value("light-living", 2, 1); got != true {
		t.Fatalf("brightness did not power on: %#v", got)
	}
	if got := fake.numericValue("light-living", 2, 2); got != 60 {
		t.Fatalf("brightness = %v, want 60", got)
	}

	runMijia(t, m, "把客厅灯色温调到4000K")
	if got := fake.numericValue("light-living", 2, 3); got != 4000 {
		t.Fatalf("color-temp = %v, want 4000", got)
	}

	runMijia(t, m, "把主卧空调调到26度")
	if got := fake.numericValue("ac-master", 2, 3); got != 26 {
		t.Fatalf("target temp = %v, want 26", got)
	}

	runMijia(t, m, "把主卧空调调到制冷模式")
	if got := fake.numericValue("ac-master", 2, 2); got != 1 {
		t.Fatalf("ac mode = %v, want 1 (Cool)", got)
	}
	if got := fake.value("ac-master", 2, 1); got != true {
		t.Fatalf("ac mode did not power on: %#v", got)
	}

	runMijia(t, m, "把主卧空调风速调到高速")
	if got := fake.numericValue("ac-master", 3, 1); got != 3 {
		t.Fatalf("fan level = %v, want 3 (High)", got)
	}

	runMijia(t, m, "关闭卧室插座")
	if got := fake.value("plug-bedroom", 2, 1); got != false {
		t.Fatalf("plug-bedroom = %#v", got)
	}
	runMijia(t, m, "打开卧室插座")
	if got := fake.value("plug-bedroom", 2, 1); got != true {
		t.Fatalf("plug-bedroom on = %#v", got)
	}
}

func TestMijiaPluginCurtainAndVacuum(t *testing.T) {
	m, fake := newMijiaTestManager(t)

	runMijia(t, m, "关闭客厅窗帘")
	if got := fake.numericValue("curtain-living", 2, 1); got != 2 {
		t.Fatalf("curtain close motor = %v, want 2", got)
	}
	runMijia(t, m, "把客厅窗帘打开到50%")
	if got := fake.numericValue("curtain-living", 2, 4); got != 50 {
		t.Fatalf("curtain target position = %v, want 50", got)
	}
	runMijia(t, m, "暂停客厅窗帘")
	if got := fake.numericValue("curtain-living", 2, 1); got != 0 {
		t.Fatalf("curtain pause motor = %v, want 0", got)
	}

	runMijia(t, m, "打开扫地机器人")
	if len(fake.actionCalls) == 0 {
		t.Fatal("vacuum start action not called")
	}
	last := fake.actionCalls[len(fake.actionCalls)-1]
	if last.DID != "vacuum-1" || last.SIID != 371 || last.AIID != 1 {
		t.Fatalf("vacuum start action = %+v", last)
	}
	runMijia(t, m, "关闭扫地机器人")
	last = fake.actionCalls[len(fake.actionCalls)-1]
	if last.DID != "vacuum-1" || last.SIID != 371 || last.AIID != 2 {
		t.Fatalf("vacuum stop action = %+v", last)
	}
	state := runMijia(t, m, "查询扫地机器人状态")
	if !strings.Contains(state.Result, "扫地机器人") {
		t.Fatalf("vacuum state = %+v", state)
	}
}

func TestMijiaPluginAggregateGroupAliasSceneAndQuery(t *testing.T) {
	m, fake := newMijiaTestManager(t)
	_, err := m.SetVariables(BuiltinMijiaID, map[string]string{
		"aliases": `{"light-living":"客厅主灯","sensor-living":"客厅温湿度计"}`,
		"groups":  `{"客厅灯组":["light-living","light-study"]}`,
		"scenes":  `{"回家模式":["打开客厅灯","把主卧空调调到26度"]}`,
	})
	if err != nil {
		t.Fatalf("SetVariables: %v", err)
	}

	runMijia(t, m, "打开客厅主灯")
	if got := fake.value("light-living", 2, 1); got != true {
		t.Fatalf("alias target = %#v", got)
	}

	runMijia(t, m, "关闭客厅灯组")
	if got := fake.value("light-living", 2, 1); got != false {
		t.Fatalf("group living = %#v", got)
	}
	if got := fake.value("light-study", 2, 1); got != false {
		t.Fatalf("group study = %#v", got)
	}

	runMijia(t, m, "关闭餐厅所有的灯")
	if got := fake.value("light-dining", 2, 1); got != false {
		t.Fatalf("room aggregate dining = %#v", got)
	}
	if got := fake.value("light-study", 2, 1); got != false {
		t.Fatalf("room aggregate changed study = %#v", got)
	}

	runMijia(t, m, "关闭客厅吸顶灯、书房台灯")
	// Both were already off; verify commands succeeded and logs/result mention both names.
	res := runMijia(t, m, "查询客厅灯状态")
	if !strings.Contains(res.Result, "客厅吸顶灯") {
		t.Fatalf("query light = %+v", res)
	}

	fake.resetCalls()
	scene := runMijia(t, m, "回家模式")
	if !strings.Contains(scene.Result, "回家模式") || !strings.Contains(scene.Result, "客厅吸顶灯") {
		t.Fatalf("scene result = %+v", scene)
	}
	if got := fake.value("light-living", 2, 1); got != true {
		t.Fatalf("scene light = %#v", got)
	}
	if got := fake.numericValue("ac-master", 2, 3); got != 26 {
		t.Fatalf("scene ac temp = %v", got)
	}

	sensorRes := runMijia(t, m, "客厅温度多少")
	if !strings.Contains(sensorRes.Result, "24.5") || !strings.Contains(sensorRes.Result, "55") {
		t.Fatalf("sensor query = %+v", sensorRes)
	}

	list := runMijia(t, m, "家里有哪些设备")
	if !strings.Contains(list.Result, "可控设备") || !strings.Contains(list.Result, "客厅吸顶灯") {
		t.Fatalf("device list = %+v", list)
	}

	refresh := runMijia(t, m, "刷新米家设备")
	if !strings.Contains(refresh.Result, "刷新") {
		t.Fatalf("refresh = %+v", refresh)
	}
}

func TestMijiaPluginFanPurifierBathHeaterAndQueries(t *testing.T) {
	m, fake := newMijiaTestManager(t)

	// fan-level with only Auto/Level1 falls back to the range-based fan-speed-control.
	runMijia(t, m, "打开客厅吊扇")
	if got := fake.value("fan-ceiling", 2, 1); got != true {
		t.Fatalf("ceiling fan on = %#v", got)
	}
	runMijia(t, m, "把客厅吊扇风速调到高速")
	if got := fake.numericValue("fan-ceiling", 3, 1); got != 100 {
		t.Fatalf("ceiling fan speed = %v, want 100", got)
	}

	// Ordered level value-lists map Chinese speeds even when labels are Level1/2/3.
	runMijia(t, m, "把客厅加湿器风速调到高速")
	if got := fake.numericValue("humidifier-1", 2, 2); got != 3 {
		t.Fatalf("humidifier high = %v, want 3", got)
	}
	runMijia(t, m, "把客厅加湿器风速调到中速")
	if got := fake.numericValue("humidifier-1", 2, 2); got != 2 {
		t.Fatalf("humidifier medium = %v, want 2", got)
	}
	runMijia(t, m, "把客厅加湿器风速调到低速")
	if got := fake.numericValue("humidifier-1", 2, 2); got != 1 {
		t.Fatalf("humidifier low = %v, want 1", got)
	}

	// Querying a purifier with extra environment/filter sensors must not fail.
	runMijia(t, m, "把客厅净化器调到睡眠模式")
	if got := fake.numericValue("purifier-1", 2, 2); got != 1 {
		t.Fatalf("purifier mode = %v, want 1 (Silent)", got)
	}
	if got := fake.value("purifier-1", 2, 1); got != true {
		t.Fatalf("purifier mode did not power on: %#v", got)
	}
	state := runMijia(t, m, "查询客厅净化器状态")
	for _, want := range []string{"客厅净化器", "静音", "PM2.5", "滤芯", "25.5"} {
		if !strings.Contains(state.Result, want) {
			t.Fatalf("purifier state missing %q: %+v", want, state)
		}
	}

	// Mode-only bath heater supports mode switching and simulated on/off.
	runMijia(t, m, "把卫生间浴霸调到换气模式")
	if got := fake.numericValue("bath-1", 2, 1); got != 3 {
		t.Fatalf("bath heater mode = %v, want 3 (Ventilate)", got)
	}
	runMijia(t, m, "打开卫生间浴霸")
	if got := fake.numericValue("bath-1", 2, 1); got != 2 {
		t.Fatalf("bath heater on = %v, want 2 (Heat)", got)
	}
	runMijia(t, m, "关闭卫生间浴霸")
	if got := fake.numericValue("bath-1", 2, 1); got != 5 {
		t.Fatalf("bath heater off = %v, want 5 (Idle)", got)
	}
	state = runMijia(t, m, "查询卫生间浴霸状态")
	if !strings.Contains(state.Result, "卫生间浴霸") {
		t.Fatalf("bath heater state = %+v", state)
	}

	// IR-only devices use MIoT actions for on/off.
	runMijia(t, m, "打开风扇遥控")
	if len(fake.actionCalls) == 0 {
		t.Fatal("IR fan on action not called")
	}
	last := fake.actionCalls[len(fake.actionCalls)-1]
	if last.DID != "ir-fan" || last.SIID != 2 || last.AIID != 4 {
		t.Fatalf("IR fan on action = %+v", last)
	}
	runMijia(t, m, "关闭风扇遥控")
	last = fake.actionCalls[len(fake.actionCalls)-1]
	if last.DID != "ir-fan" || last.SIID != 2 || last.AIID != 3 {
		t.Fatalf("IR fan off action = %+v", last)
	}

	// Electric windows use the same cover controls as curtains.
	runMijia(t, m, "暂停阳台窗户")
	if got := fake.numericValue("window-balcony", 2, 1); got != 0 {
		t.Fatalf("window pause motor = %v, want 0", got)
	}
	runMijia(t, m, "把阳台窗户打开到60%")
	if got := fake.numericValue("window-balcony", 2, 4); got != 60 {
		t.Fatalf("window target position = %v, want 60", got)
	}
}

func TestMijiaPluginFailureDoesNotAbortAndConfigDevices(t *testing.T) {
	m, fake := newMijiaTestManager(t)

	// Missing devices and offline devices are ignored silently without errors.
	res := runMijia(t, m, "打开不存在的设备")
	if res.Result != "" {
		t.Fatalf("missing device result = %+v", res)
	}
	fake.resetCalls()
	res = runMijia(t, m, "打开离线插座")
	if res.Result != "" {
		t.Fatalf("offline plug result = %+v", res)
	}
	if len(fake.setCalls) != 0 {
		t.Fatalf("offline plug set calls = %+v, want 0", fake.setCalls)
	}
	res = runMijia(t, m, "查询离线插座状态")
	if res.Result != "" {
		t.Fatalf("offline plug query result = %+v", res)
	}

	// An online device whose execution fails is reported as a failure.
	res = runMijia(t, m, "打开故障插座")
	if res.Result != "存在1个设备没有开启" {
		t.Fatalf("online failure result = %+v", res)
	}
	if len(fake.setCalls) != 1 || fake.setCalls[0].DID != "plug-broken" {
		t.Fatalf("online failure plug set calls = %+v", fake.setCalls)
	}

	// A device reported offline by the cloud is also ignored silently.
	fake.failSet["plug-broken"] = 11
	fake.resetCalls()
	res = runMijia(t, m, "打开故障插座")
	if res.Result != "" {
		t.Fatalf("cloud offline plug result = %+v", res)
	}
	if len(fake.setCalls) != 1 || fake.setCalls[0].DID != "plug-broken" {
		t.Fatalf("cloud offline plug set calls = %+v", fake.setCalls)
	}
	fake.failSet["plug-broken"] = 101

	// Unsupported capability reports a failure instead of panicking.
	res = runMijia(t, m, "把客厅吸顶灯温度调到25度")
	if !strings.Contains(res.Result, "没有调节成功") && !strings.Contains(res.Result, "不支持") && !strings.Contains(res.Result, "不是") {
		t.Fatalf("unsupported capability result = %+v", res)
	}

	devices, err := m.RunConfigAction(context.Background(), BuiltinMijiaID, "list_devices", nil)
	if err != nil {
		t.Fatalf("list_devices: %v", err)
	}
	list, ok := devices.([]any)
	if !ok || len(list) == 0 {
		t.Fatalf("list_devices result = %#v", devices)
	}
	foundLight := false
	foundUnknown := false
	for _, item := range list {
		entry, _ := item.(map[string]any)
		if entry["entity_id"] == "light-living" {
			foundLight = true
			if entry["controllable"] != true {
				t.Fatalf("light entry = %#v", entry)
			}
		}
		if entry["entity_id"] == "unknown-1" {
			foundUnknown = true
			if entry["controllable"] == true {
				t.Fatalf("unsupported device should not be controllable: %#v", entry)
			}
		}
	}
	if !foundLight {
		t.Fatalf("list_devices entries missing light: light=%v unknown=%v", foundLight, foundUnknown)
	}
}

func TestMijiaPluginDeviceAccessList(t *testing.T) {
	m, fake := newMijiaTestManager(t)

	if _, err := m.SetVariables(BuiltinMijiaID, map[string]string{
		"deviceAccessMode": "whitelist",
		"deviceAccessList": `["light-living"]`,
	}); err != nil {
		t.Fatalf("SetVariables whitelist: %v", err)
	}
	fake.resetCalls()
	if res := runMijia(t, m, "打开客厅灯"); !strings.Contains(res.Result, "客厅吸顶灯") {
		t.Fatalf("whitelist allowed result = %+v", res)
	}
	if len(fake.setCalls) != 1 || fake.setCalls[0].DID != "light-living" {
		t.Fatalf("whitelist allowed set calls = %+v", fake.setCalls)
	}
	fake.resetCalls()
	if res := runMijia(t, m, "打开餐厅吊灯"); res.Result != "" {
		t.Fatalf("whitelist blocked result = %+v", res)
	}
	if len(fake.setCalls) != 0 {
		t.Fatalf("whitelist blocked issued sets: %+v", fake.setCalls)
	}
	if res := runMijia(t, m, "家里有哪些设备"); !strings.Contains(res.Result, "客厅吸顶灯") || strings.Contains(res.Result, "餐厅吊灯") {
		t.Fatalf("whitelist device list = %+v", res)
	}
	rawAll, err := m.RunConfigAction(context.Background(), BuiltinMijiaID, "list_devices", nil)
	if err != nil {
		t.Fatalf("list_devices with whitelist: %v", err)
	}
	allDevices, _ := rawAll.([]any)
	foundBlocked := false
	for _, item := range allDevices {
		if entry, ok := item.(map[string]any); ok && entry["entity_id"] == "light-dining" {
			foundBlocked = true
		}
	}
	if !foundBlocked {
		t.Fatalf("config device list should still include blocked device: %#v", rawAll)
	}

	if _, err := m.SetVariables(BuiltinMijiaID, map[string]string{
		"deviceAccessMode": "blacklist",
		"deviceAccessList": `["light-dining"]`,
	}); err != nil {
		t.Fatalf("SetVariables blacklist: %v", err)
	}
	fake.resetCalls()
	if res := runMijia(t, m, "打开客厅灯"); !strings.Contains(res.Result, "客厅吸顶灯") {
		t.Fatalf("blacklist allowed result = %+v", res)
	}
	fake.resetCalls()
	if res := runMijia(t, m, "打开餐厅吊灯"); res.Result != "" {
		t.Fatalf("blacklist blocked result = %+v", res)
	}
	if len(fake.setCalls) != 0 {
		t.Fatalf("blacklist blocked issued sets: %+v", fake.setCalls)
	}

	if _, err := m.SetVariables(BuiltinMijiaID, map[string]string{}); err != nil {
		t.Fatalf("SetVariables default access: %v", err)
	}
	fake.resetCalls()
	if res := runMijia(t, m, "打开餐厅吊灯"); !strings.Contains(res.Result, "餐厅吊灯") {
		t.Fatalf("default access result = %+v", res)
	}
}

func TestMijiaPluginWithoutHostBridge(t *testing.T) {
	m, err := New(t.TempDir(), "", slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	if _, err := m.Toggle(BuiltinMijiaID, true); err != nil {
		t.Fatalf("toggle: %v", err)
	}
	res, err := m.Run(context.Background(), "打开客厅灯", DeviceInfo{}, RunOptions{})
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if !res.Matched || res.Error == "" {
		t.Fatalf("expected configuration error without ctx.mihome: %+v", res)
	}
}
