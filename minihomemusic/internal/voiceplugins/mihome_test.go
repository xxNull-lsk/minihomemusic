package voiceplugins

import (
	"context"
	"errors"
	"io"
	"log/slog"
	"reflect"
	"strings"
	"testing"

	"minihomemusic/internal/mihome"
)

type fakeMiHomeService struct {
	devices      []mihome.Device
	specs        map[string]map[string]any
	getResults   []mihome.PropResult
	setResults   []mihome.PropResult
	getErr       error
	actionErr    error
	lastGetDID   string
	lastGetProps []mihome.Prop
	lastSetDID   string
	lastSetProps []mihome.Prop
	lastAction   struct {
		did        string
		siid, aiid int
		args       []any
	}
}

func (f *fakeMiHomeService) ListDevices(ctx context.Context) ([]mihome.Device, error) {
	return f.devices, nil
}

func (f *fakeMiHomeService) Spec(ctx context.Context, model string) (map[string]any, error) {
	if spec, ok := f.specs[model]; ok {
		return spec, nil
	}
	return nil, errors.New("型号规格不存在")
}

func (f *fakeMiHomeService) GetProps(ctx context.Context, did string, props []mihome.Prop) ([]mihome.PropResult, error) {
	f.lastGetDID = did
	f.lastGetProps = append([]mihome.Prop(nil), props...)
	if f.getErr != nil {
		return nil, f.getErr
	}
	return f.getResults, nil
}

func (f *fakeMiHomeService) SetProps(ctx context.Context, did string, props []mihome.Prop) ([]mihome.PropResult, error) {
	f.lastSetDID = did
	f.lastSetProps = append([]mihome.Prop(nil), props...)
	return f.setResults, nil
}

func (f *fakeMiHomeService) Action(ctx context.Context, did string, siid, aiid int, args []any) error {
	f.lastAction.did = did
	f.lastAction.siid = siid
	f.lastAction.aiid = aiid
	f.lastAction.args = args
	return f.actionErr
}

func TestMiHomeContextBridge(t *testing.T) {
	fake := &fakeMiHomeService{
		devices: []mihome.Device{{
			DID: "did-1", Name: "客厅灯", Model: "yeelink.light.lamp2", Online: true, RoomName: "客厅",
		}},
		specs: map[string]map[string]any{
			"yeelink.light.lamp2": {
				"type": "urn:miot-spec-v2:device:light:0000A001:yeelink-lamp2:2",
				"services": []any{
					map[string]any{
						"iid": float64(2),
						"properties": []any{
							map[string]any{"iid": float64(1), "type": "urn:miot-spec-v2:property:on:00000006:yeelink-lamp2:2"},
						},
					},
				},
			},
		},
		getResults: []mihome.PropResult{{DID: "did-1", SIID: 2, PIID: 1, Code: 0, Value: true}},
		setResults: []mihome.PropResult{{DID: "did-1", SIID: 2, PIID: 1, Code: 0}},
	}
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	m, err := New(t.TempDir(), "", logger)
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	m.SetMiHome(fake)
	script := `module.exports = {
  name: "米家桥接测试",
  commands: [
    { id: "all", match: "桥接全部", handler(ctx) {
      if (!ctx.mihome) { throw new Error("missing ctx.mihome"); }
      const devices = ctx.mihome.devices();
      const spec = ctx.mihome.spec(devices[0].model);
      const got = ctx.mihome.get(devices[0].did, [{siid:2, piid:1}, {siid:2, piid:2}]);
      const set = ctx.mihome.set(devices[0].did, [{siid:2, piid:1, value:false}, {siid:2, piid:2, value:0}]);
      ctx.mihome.action(devices[0].did, 2, 1, ["abc", 2]);
      return JSON.stringify({
        device: devices[0].did + ":" + devices[0].name + ":" + devices[0].room_name,
        specType: spec.type,
        propCount: spec.services.length,
        got: got[0].value + ":" + got[0].code,
        setCode: set[0].code
      });
    }},
    { id: "bad", match: "桥接参数错误", handler(ctx) {
      return ctx.mihome.get("did-1", "not-an-array");
    }},
    { id: "error", match: "桥接接口错误", handler(ctx) {
      return ctx.mihome.get("did-1", [{siid:2, piid:1}]);
    }}
  ]
};`
	if _, err := m.Save("bridge-test", "bridge-test.js", script, nil); err != nil {
		t.Fatalf("Save: %v", err)
	}
	res, err := m.Run(context.Background(), "桥接全部", DeviceInfo{}, RunOptions{})
	if err != nil || !res.Matched || res.Error != "" {
		t.Fatalf("Run all = %+v, %v", res, err)
	}
	want := `{"device":"did-1:客厅灯:客厅","specType":"urn:miot-spec-v2:device:light:0000A001:yeelink-lamp2:2","propCount":1,"got":"true:0","setCode":0}`
	if res.Result != want {
		t.Fatalf("result = %s, want %s", res.Result, want)
	}
	if fake.lastGetDID != "did-1" || len(fake.lastGetProps) != 2 ||
		fake.lastGetProps[0].SIID != 2 || fake.lastGetProps[0].PIID != 1 ||
		fake.lastGetProps[1].SIID != 2 || fake.lastGetProps[1].PIID != 2 {
		t.Fatalf("get props = %s %+v", fake.lastGetDID, fake.lastGetProps)
	}
	if fake.lastSetDID != "did-1" || len(fake.lastSetProps) != 2 {
		t.Fatalf("set props = %s %+v", fake.lastSetDID, fake.lastSetProps)
	}
	if v, ok := fake.lastSetProps[0].Value.(bool); !ok || v {
		t.Fatalf("set false value = %#v", fake.lastSetProps[0].Value)
	}
	if fake.lastSetProps[1].Value == nil || fake.lastSetProps[1].Value == false {
		t.Fatalf("set zero value = %#v", fake.lastSetProps[1].Value)
	}
	if fake.lastAction.did != "did-1" || fake.lastAction.siid != 2 || fake.lastAction.aiid != 1 ||
		!reflect.DeepEqual(fake.lastAction.args, []any{"abc", int64(2)}) {
		t.Fatalf("action = %+v", fake.lastAction)
	}

	// Invalid JS arguments fail with an actionable error.
	res, err = m.Run(context.Background(), "桥接参数错误", DeviceInfo{}, RunOptions{})
	if err != nil || !res.Matched || !strings.Contains(res.Error, "属性列表必须是数组") {
		t.Fatalf("bad args result = %+v, %v", res, err)
	}

	// Provider errors are propagated to the plugin error result.
	fake.getErr = errors.New("小米 MIoT 请求失败")
	res, err = m.Run(context.Background(), "桥接接口错误", DeviceInfo{}, RunOptions{})
	if err != nil || !res.Matched || !strings.Contains(res.Error, "小米 MIoT 请求失败") {
		t.Fatalf("provider error result = %+v, %v", res, err)
	}
	// After an error the runtime remains usable.
	fake.getErr = nil
	res, err = m.Run(context.Background(), "桥接全部", DeviceInfo{}, RunOptions{})
	if err != nil || !res.Matched || res.Error != "" {
		t.Fatalf("Run after error = %+v, %v", res, err)
	}
}
