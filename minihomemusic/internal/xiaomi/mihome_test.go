package xiaomi

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"reflect"
	"strings"
	"testing"
)

func newMiHomeTestClient(t *testing.T) *Client {
	t.Helper()
	tokenPath := t.TempDir() + "/.mi.token"
	writeTokenFile(t, tokenPath, map[string]any{
		"deviceId":  "DEV123",
		"userId":    "777",
		"passToken": "PT",
		"xiaomiio":  []string{testMiioSsecurity, "miio-svc"},
	})
	return New(tokenPath)
}

func readMiioForm(t *testing.T, r *http.Request) (url.Values, string) {
	t.Helper()
	body, err := io.ReadAll(r.Body)
	if err != nil {
		t.Fatalf("read form: %v", err)
	}
	form, err := url.ParseQuery(string(body))
	if err != nil {
		t.Fatalf("parse form: %v", err)
	}
	return form, form.Get("data")
}

func assertMiioSignature(t *testing.T, uri string, form url.Values, data string) {
	t.Helper()
	nonce := form.Get("_nonce")
	signature := form.Get("signature")
	if nonce == "" || signature == "" {
		t.Fatalf("missing nonce/signature in form: %v", form)
	}
	secBytes, err := base64.StdEncoding.DecodeString(testMiioSsecurity)
	if err != nil {
		t.Fatal(err)
	}
	nonceBytes, err := base64.StdEncoding.DecodeString(nonce)
	if err != nil {
		t.Fatal(err)
	}
	nonceHash := sha256.New()
	nonceHash.Write(secBytes)
	nonceHash.Write(nonceBytes)
	snonce := base64.StdEncoding.EncodeToString(nonceHash.Sum(nil))
	snonceKey, err := base64.StdEncoding.DecodeString(snonce)
	if err != nil {
		t.Fatal(err)
	}
	msg := uri + "&" + snonce + "&" + nonce + "&data=" + data
	mac := hmac.New(sha256.New, snonceKey)
	mac.Write([]byte(msg))
	want := base64.StdEncoding.EncodeToString(mac.Sum(nil))
	if signature != want {
		t.Fatalf("signature = %q, want %q", signature, want)
	}
}

func TestMiHomeDevices(t *testing.T) {
	c := newMiHomeTestClient(t)
	var paths []string
	var deviceListPayload map[string]any
	var roomPayload map[string]any
	withTransport(c, func(r *http.Request) (*http.Response, error) {
		if r.URL.Scheme+"://"+r.URL.Host != "https://api.io.mi.com" {
			return nil, fmt.Errorf("unexpected host %s", r.URL.Host)
		}
		form, data := readMiioForm(t, r)
		paths = append(paths, r.URL.Path)
		if r.Header.Get("User-Agent") != miioUA {
			t.Errorf("UA = %q", r.Header.Get("User-Agent"))
		}
		if !strings.Contains(r.Header.Get("Cookie"), "serviceToken=miio-svc") {
			t.Errorf("Cookie = %q", r.Header.Get("Cookie"))
		}
		switch r.URL.Path {
		case "/app/home/device_list":
			assertMiioSignature(t, "/home/device_list", form, data)
			if err := json.Unmarshal([]byte(data), &deviceListPayload); err != nil {
				t.Errorf("device_list payload: %v", err)
			}
			return fakeHTTPResponse(r, http.StatusOK, `{
				"code": 0,
				"message": "ok",
				"result": {
					"list": [
						{"did":"d1","name":"吸顶灯","model":"yeelink.light.ceil","isOnline":true,"localip":"192.168.1.10","mac":"AA:BB","home_name":"","room_name":""},
						{"did":"d2","name":"","model":"lumi.curtain","isOnline":1},
						{"did":"d3","name":"传感器","model":"lumi.sensor","isOnline":"true"},
						{"did":"d4","name":"插座","model":"cuco.plug","isOnline":0},
						{"did":"d5","name":"已有房间","model":"m","isOnline":"yes","home_name":"原家庭","room_name":"原房间"},
						{"did":"","name":"无DID","model":"skip","isOnline":true},
						{"did":"d6","name":"布尔关","model":"m","isOnline":false}
					]
				}
			}`), nil
		case "/app/v2/homeroom/gethome_merged":
			assertMiioSignature(t, "/v2/homeroom/gethome_merged", form, data)
			if err := json.Unmarshal([]byte(data), &roomPayload); err != nil {
				t.Errorf("gethome_merged payload: %v", err)
			}
			return fakeHTTPResponse(r, http.StatusOK, `{
				"code": 0,
				"result": {
					"devices": {
						"d2": {"home_name":"我的家","room_name":"客厅"}
					},
					"homelist": [
						{"name":"我家","roomlist":[{"name":"卧室","dids":["d1","d4","d5"]}]}
					]
				}
			}`), nil
		default:
			return nil, fmt.Errorf("unexpected URL %s", r.URL.String())
		}
	})

	devices, err := c.MiHomeDevices(context.Background())
	if err != nil {
		t.Fatalf("MiHomeDevices: %v", err)
	}
	if !reflect.DeepEqual(paths, []string{"/app/home/device_list", "/app/v2/homeroom/gethome_merged"}) {
		t.Fatalf("paths = %v", paths)
	}
	if deviceListPayload["getVirtualModel"] != true || deviceListPayload["getHuamiDevices"] != float64(1) ||
		deviceListPayload["get_split_device"] != false || deviceListPayload["support_smart_home"] != true {
		t.Fatalf("device_list payload = %#v", deviceListPayload)
	}
	if roomPayload["fg"] != true || roomPayload["fetch_share"] != true ||
		roomPayload["fetch_share_dev"] != true || roomPayload["fetch_cariot"] != true ||
		roomPayload["limit"] != float64(300) || roomPayload["app_ver"] != float64(7) ||
		roomPayload["plat_form"] != float64(0) {
		t.Fatalf("gethome_merged payload = %#v", roomPayload)
	}
	if len(devices) != 6 {
		t.Fatalf("devices = %#v", devices)
	}
	want := []MiHomeDevice{
		{DID: "d1", Name: "吸顶灯", Model: "yeelink.light.ceil", Online: true, LocalIP: "192.168.1.10", MAC: "AA:BB", HomeName: "我家", RoomName: "卧室"},
		{DID: "d2", Name: "d2", Model: "lumi.curtain", Online: true, HomeName: "我的家", RoomName: "客厅"},
		{DID: "d3", Name: "传感器", Model: "lumi.sensor", Online: true},
		{DID: "d4", Name: "插座", Model: "cuco.plug", Online: false, HomeName: "我家", RoomName: "卧室"},
		{DID: "d5", Name: "已有房间", Model: "m", Online: true, HomeName: "原家庭", RoomName: "原房间"},
		{DID: "d6", Name: "布尔关", Model: "m", Online: false},
	}
	if !reflect.DeepEqual(devices, want) {
		t.Fatalf("devices =\n%#v\nwant\n%#v", devices, want)
	}
}

func TestMiHomeDevicesSkipsRoomEnrichmentWhenComplete(t *testing.T) {
	c := newMiHomeTestClient(t)
	roomCalls := 0
	withTransport(c, func(r *http.Request) (*http.Response, error) {
		switch r.URL.Path {
		case "/app/home/device_list":
			return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"result":{"list":[{"did":"d1","name":"灯","model":"m","isOnline":true,"home_name":"家","room_name":"房"}]}}`), nil
		case "/app/v2/homeroom/gethome_merged":
			roomCalls++
			return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"result":{}}`), nil
		default:
			return nil, fmt.Errorf("unexpected URL %s", r.URL.String())
		}
	})
	devices, err := c.MiHomeDevices(context.Background())
	if err != nil || len(devices) != 1 || devices[0].HomeName != "家" || devices[0].RoomName != "房" {
		t.Fatalf("devices = %#v, err = %v", devices, err)
	}
	if roomCalls != 0 {
		t.Fatalf("roomCalls = %d, want 0", roomCalls)
	}
}

func TestMiHomeDevicesIgnoresRoomEnrichmentFailure(t *testing.T) {
	c := newMiHomeTestClient(t)
	roomCalls := 0
	withTransport(c, func(r *http.Request) (*http.Response, error) {
		switch r.URL.Path {
		case "/app/home/device_list":
			return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"result":{"list":[{"did":"d1","name":"灯","model":"m","isOnline":true}]}}`), nil
		case "/app/v2/homeroom/gethome_merged":
			roomCalls++
			return fakeHTTPResponse(r, http.StatusOK, `{"code":500,"message":"boom"}`), nil
		default:
			return nil, fmt.Errorf("unexpected URL %s", r.URL.String())
		}
	})
	devices, err := c.MiHomeDevices(context.Background())
	if err != nil {
		t.Fatalf("MiHomeDevices: %v", err)
	}
	if len(devices) != 1 || devices[0].DID != "d1" || devices[0].HomeName != "" || devices[0].RoomName != "" {
		t.Fatalf("devices = %#v", devices)
	}
	if roomCalls != 1 {
		t.Fatalf("roomCalls = %d, want 1", roomCalls)
	}
}

func TestMiHomeGetProps(t *testing.T) {
	c := newMiHomeTestClient(t)
	props := make([]MiHomeProp, 51)
	for i := range props {
		props[i] = MiHomeProp{SIID: 2, PIID: i}
	}
	var chunkSizes []int
	var captured []map[string]any
	withTransport(c, func(r *http.Request) (*http.Response, error) {
		if r.URL.Path != "/app/miotspec/prop/get" {
			return nil, fmt.Errorf("unexpected URL %s", r.URL.String())
		}
		form, data := readMiioForm(t, r)
		assertMiioSignature(t, "/miotspec/prop/get", form, data)
		var payload struct {
			Params []map[string]any `json:"params"`
		}
		if err := json.Unmarshal([]byte(data), &payload); err != nil {
			return nil, err
		}
		chunkSizes = append(chunkSizes, len(payload.Params))
		captured = append(captured, payload.Params...)
		if len(chunkSizes) == 1 {
			entries := make([]map[string]any, 0, len(payload.Params))
			for i := range payload.Params {
				entry := map[string]any{"siid": 2, "piid": i, "code": 0, "value": false}
				switch i {
				case 0:
					entry["value"] = true
					entry["did"] = "d1"
				case 1:
					entry["value"] = 42
				case 2:
					entry["did"] = ""
					entry["value"] = "abc"
				case 5:
					entry["code"] = -4001
				}
				entries = append(entries, entry)
			}
			raw, _ := json.Marshal(map[string]any{"code": 0, "message": "ok", "result": entries})
			return fakeHTTPResponse(r, http.StatusOK, string(raw)), nil
		}
		return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"message":"ok","result":[{"siid":2,"piid":50,"code":0,"value":true}]}`), nil
	})
	results, err := c.MiHomeGetProps(context.Background(), "d1", props)
	if err != nil {
		t.Fatalf("MiHomeGetProps: %v", err)
	}
	if !reflect.DeepEqual(chunkSizes, []int{50, 1}) {
		t.Fatalf("chunkSizes = %v", chunkSizes)
	}
	if len(captured) != 51 {
		t.Fatalf("captured params = %d", len(captured))
	}
	for i, param := range captured {
		if param["did"] != "d1" || param["siid"] != float64(2) || param["piid"] != float64(i) {
			t.Fatalf("param[%d] = %#v", i, param)
		}
	}
	if len(results) != 51 {
		t.Fatalf("results = %d", len(results))
	}
	if results[0].DID != "d1" || results[0].Value != true || results[0].Code != 0 {
		t.Fatalf("results[0] = %#v", results[0])
	}
	if results[1].DID != "d1" || results[1].Value != float64(42) {
		t.Fatalf("results[1] = %#v", results[1])
	}
	if results[2].DID != "d1" || results[2].Value != "abc" {
		t.Fatalf("results[2] = %#v", results[2])
	}
	if results[3].Value != false {
		t.Fatalf("results[3] = %#v", results[3])
	}
	if results[5].Code != -4001 {
		t.Fatalf("results[5] = %#v", results[5])
	}
	if results[50].DID != "d1" || results[50].PIID != 50 || results[50].Value != true {
		t.Fatalf("results[50] = %#v", results[50])
	}
}

func TestMiHomeGetPropsValidationAndEmpty(t *testing.T) {
	c := newMiHomeTestClient(t)
	withTransport(c, func(r *http.Request) (*http.Response, error) {
		return nil, errors.New("unexpected network call")
	})
	if _, err := c.MiHomeGetProps(context.Background(), " ", []MiHomeProp{{SIID: 1, PIID: 1}}); err == nil {
		t.Fatal("expected error for empty did")
	}
	if _, err := c.MiHomeGetProps(context.Background(), "d1", nil); err == nil {
		t.Fatal("expected error for empty props")
	}

	empty := newMiHomeTestClient(t)
	withTransport(empty, func(r *http.Request) (*http.Response, error) {
		return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"result":null}`), nil
	})
	got, err := empty.MiHomeGetProps(context.Background(), "d1", []MiHomeProp{{SIID: 2, PIID: 1}})
	if err != nil || len(got) != 0 {
		t.Fatalf("empty result = %#v, err = %v", got, err)
	}

	unconfigured := New(t.TempDir() + "/.mi.token")
	withTransport(unconfigured, func(r *http.Request) (*http.Response, error) {
		return nil, errors.New("unexpected network call")
	})
	if _, err := unconfigured.MiHomeGetProps(context.Background(), "d1", []MiHomeProp{{SIID: 2, PIID: 1}}); !errors.Is(err, ErrNotConfigured) {
		t.Fatalf("unconfigured err = %v, want ErrNotConfigured", err)
	}
}

func TestMiHomeSetProps(t *testing.T) {
	c := newMiHomeTestClient(t)
	props := make([]MiHomeProp, 21)
	for i := range props {
		props[i] = MiHomeProp{SIID: 2, PIID: i, Value: i + 10}
	}
	props[0].Value = false
	props[1].Value = 0
	props[2].Value = ""
	props[3].Value = "hello"
	var chunkSizes []int
	var rawDatas []string
	withTransport(c, func(r *http.Request) (*http.Response, error) {
		if r.URL.Path != "/app/miotspec/prop/set" {
			return nil, fmt.Errorf("unexpected URL %s", r.URL.String())
		}
		form, data := readMiioForm(t, r)
		assertMiioSignature(t, "/miotspec/prop/set", form, data)
		rawDatas = append(rawDatas, data)
		var payload struct {
			Params []json.RawMessage `json:"params"`
		}
		if err := json.Unmarshal([]byte(data), &payload); err != nil {
			return nil, err
		}
		chunkSizes = append(chunkSizes, len(payload.Params))
		if len(chunkSizes) == 1 {
			return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"result":[{"did":"d1","siid":2,"piid":0,"code":0},{"siid":2,"piid":1,"code":-4001}]}`), nil
		}
		return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"result":[{"siid":2,"piid":20,"code":0}]}`), nil
	})
	results, err := c.MiHomeSetProps(context.Background(), "d1", props)
	if err != nil {
		t.Fatalf("MiHomeSetProps: %v", err)
	}
	if !reflect.DeepEqual(chunkSizes, []int{20, 1}) {
		t.Fatalf("chunkSizes = %v", chunkSizes)
	}
	if !strings.Contains(rawDatas[0], `"value":false`) {
		t.Fatalf("false value not serialized: %s", rawDatas[0])
	}
	if !strings.Contains(rawDatas[0], `"value":0`) {
		t.Fatalf("zero value not serialized: %s", rawDatas[0])
	}
	if !strings.Contains(rawDatas[0], `"value":""`) {
		t.Fatalf("empty string value not serialized: %s", rawDatas[0])
	}
	if !strings.Contains(rawDatas[0], `"value":"hello"`) {
		t.Fatalf("string value not serialized: %s", rawDatas[0])
	}
	if len(results) != 3 {
		t.Fatalf("results = %#v", results)
	}
	if results[0].DID != "d1" || results[0].Code != 0 || results[0].PIID != 0 {
		t.Fatalf("results[0] = %#v", results[0])
	}
	if results[1].DID != "d1" || results[1].Code != -4001 || results[1].PIID != 1 {
		t.Fatalf("results[1] = %#v", results[1])
	}
	if results[2].DID != "d1" || results[2].Code != 0 || results[2].PIID != 20 {
		t.Fatalf("results[2] = %#v", results[2])
	}
}

func TestMiHomeSetPropsEmptyResultAccepted(t *testing.T) {
	for _, result := range []string{`[]`, `null`} {
		c := newMiHomeTestClient(t)
		withTransport(c, func(r *http.Request) (*http.Response, error) {
			if r.URL.Path != "/app/miotspec/prop/set" {
				return nil, fmt.Errorf("unexpected URL %s", r.URL.String())
			}
			return fakeHTTPResponse(r, http.StatusOK, fmt.Sprintf(`{"code":0,"result":%s}`, result)), nil
		})
		got, err := c.MiHomeSetProps(context.Background(), "d1", []MiHomeProp{{SIID: 2, PIID: 1, Value: true}})
		if err != nil || got != nil {
			t.Fatalf("result %s: got = %#v, err = %v", result, got, err)
		}
	}
	c := newMiHomeTestClient(t)
	withTransport(c, func(r *http.Request) (*http.Response, error) {
		return nil, errors.New("unexpected network call")
	})
	if _, err := c.MiHomeSetProps(context.Background(), "", []MiHomeProp{{SIID: 2, PIID: 1}}); err == nil {
		t.Fatal("expected error for empty did")
	}
	if _, err := c.MiHomeSetProps(context.Background(), "d1", nil); err == nil {
		t.Fatal("expected error for empty props")
	}
}

func TestMiHomeAction(t *testing.T) {
	cases := []struct {
		name        string
		args        []any
		result      string
		wantErrText []string
	}{
		{name: "object success", args: []any{"hi"}, result: `{"code":0}`},
		{name: "array success", args: nil, result: `[{"code":0}]`},
		{name: "null result", args: nil, result: `null`},
		{name: "object error", args: nil, result: `{"code":-4004,"message":"not support"}`, wantErrText: []string{"code=-4004", "not support"}},
		{name: "array error", args: nil, result: `[{"code":0},{"code":-704220043,"message":"device offline"}]`, wantErrText: []string{"code=-704220043", "device offline"}},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			c := newMiHomeTestClient(t)
			withTransport(c, func(r *http.Request) (*http.Response, error) {
				if r.URL.Path != "/app/miotspec/action" {
					return nil, fmt.Errorf("unexpected URL %s", r.URL.String())
				}
				form, data := readMiioForm(t, r)
				assertMiioSignature(t, "/miotspec/action", form, data)
				var payload struct {
					Params struct {
						DID  string          `json:"did"`
						SIID int             `json:"siid"`
						AIID int             `json:"aiid"`
						In   json.RawMessage `json:"in"`
					} `json:"params"`
				}
				if err := json.Unmarshal([]byte(data), &payload); err != nil {
					return nil, err
				}
				if payload.Params.DID != "d1" || payload.Params.SIID != 2 || payload.Params.AIID != 1 {
					t.Errorf("params = %+v", payload.Params)
				}
				if tc.args == nil {
					if string(payload.Params.In) != "[]" {
						t.Errorf("nil args serialized as %s, want []", payload.Params.In)
					}
				} else {
					var in []any
					if err := json.Unmarshal(payload.Params.In, &in); err != nil {
						t.Errorf("in json: %v", err)
					}
					if !reflect.DeepEqual(in, tc.args) {
						t.Errorf("in = %#v, want %#v", in, tc.args)
					}
				}
				return fakeHTTPResponse(r, http.StatusOK, fmt.Sprintf(`{"code":0,"message":"ok","result":%s}`, tc.result)), nil
			})
			err := c.MiHomeAction(context.Background(), "d1", 2, 1, tc.args)
			if len(tc.wantErrText) == 0 {
				if err != nil {
					t.Fatalf("MiHomeAction: %v", err)
				}
				return
			}
			if err == nil {
				t.Fatal("expected action error")
			}
			for _, want := range tc.wantErrText {
				if !strings.Contains(err.Error(), want) {
					t.Fatalf("err = %v, want substring %q", err, want)
				}
			}
		})
	}

	c := newMiHomeTestClient(t)
	withTransport(c, func(r *http.Request) (*http.Response, error) {
		return nil, errors.New("unexpected network call")
	})
	if err := c.MiHomeAction(context.Background(), "", 2, 1, nil); err == nil {
		t.Fatal("expected error for empty did")
	}
}

func TestMiHomeSpec(t *testing.T) {
	c := newMiHomeTestClient(t)
	c.miotSpecBases = []string{"http://bad.test", "http://good.test"}
	badCalls := 0
	instancesCalls := 0
	instanceCalls := 0
	withTransport(c, func(r *http.Request) (*http.Response, error) {
		switch r.URL.Host {
		case "bad.test":
			badCalls++
			return fakeHTTPResponse(r, http.StatusBadGateway, "bad gateway"), nil
		case "good.test":
			if r.Header.Get("User-Agent") == "" {
				t.Errorf("missing User-Agent")
			}
			switch r.URL.Path {
			case "/miot-spec-v2/instances":
				if r.URL.Query().Get("status") != "all" {
					t.Errorf("instances query = %q", r.URL.RawQuery)
				}
				instancesCalls++
				return fakeHTTPResponse(r, http.StatusOK, `{"instances":[
					{"status":"dev","model":"yeelink.light.ceil27","version":9,"type":"urn:dev:9"},
					{"status":"released","model":"yeelink.light.ceil27","version":1,"type":"urn:rel:1"},
					{"status":"released","model":"yeelink.light.ceil27","version":3,"type":"urn:rel:3"},
					{"status":"released","model":"other.model","version":99,"type":"urn:other:99"},
					{"status":"dev","model":"only.dev","version":1,"type":"urn:dev:1"},
					{"status":"dev","model":"only.dev","version":5,"type":"urn:dev:5"}
				]}`), nil
			case "/miot-spec-v2/instance":
				typ := r.URL.Query().Get("type")
				instanceCalls++
				switch typ {
				case "urn:rel:3":
					return fakeHTTPResponse(r, http.StatusOK, `{"type":"urn:rel:3","description":"灯","services":[{"iid":2}]}`), nil
				case "urn:dev:5":
					return fakeHTTPResponse(r, http.StatusOK, `{"type":"urn:dev:5","description":"传感器","services":[{"iid":3}]}`), nil
				default:
					return nil, fmt.Errorf("unexpected type %q", typ)
				}
			default:
				return nil, fmt.Errorf("unexpected path %s", r.URL.Path)
			}
		default:
			return nil, fmt.Errorf("unexpected host %s", r.URL.Host)
		}
	})

	spec, err := c.MiHomeSpec(context.Background(), "yeelink.light.ceil27")
	if err != nil {
		t.Fatalf("MiHomeSpec: %v", err)
	}
	if spec["type"] != "urn:rel:3" || spec["description"] != "灯" {
		t.Fatalf("spec = %#v", spec)
	}
	if instancesCalls != 1 || instanceCalls != 1 || badCalls != 2 {
		t.Fatalf("counts: bad=%d instances=%d instance=%d", badCalls, instancesCalls, instanceCalls)
	}

	// Mutating the returned spec must not affect the cache.
	spec["mutated"] = true
	services, _ := spec["services"].([]any)
	if len(services) != 1 {
		t.Fatalf("services = %#v", spec["services"])
	}
	services[0].(map[string]any)["iid"] = float64(99)

	again, err := c.MiHomeSpec(context.Background(), "yeelink.light.ceil27")
	if err != nil {
		t.Fatalf("MiHomeSpec cached: %v", err)
	}
	if _, ok := again["mutated"]; ok {
		t.Fatalf("cached spec was mutated: %#v", again)
	}
	againServices, _ := again["services"].([]any)
	if againServices[0].(map[string]any)["iid"] != float64(2) {
		t.Fatalf("cached nested value was mutated: %#v", again)
	}
	if instancesCalls != 1 || instanceCalls != 1 || badCalls != 2 {
		t.Fatalf("cache miss: bad=%d instances=%d instance=%d", badCalls, instancesCalls, instanceCalls)
	}

	// A model with only dev entries picks the highest version.
	onlyDev, err := c.MiHomeSpec(context.Background(), "only.dev")
	if err != nil {
		t.Fatalf("MiHomeSpec only.dev: %v", err)
	}
	if onlyDev["type"] != "urn:dev:5" || onlyDev["description"] != "传感器" {
		t.Fatalf("onlyDev spec = %#v", onlyDev)
	}
	if instancesCalls != 2 || instanceCalls != 2 {
		t.Fatalf("counts after second model: instances=%d instance=%d", instancesCalls, instanceCalls)
	}
}

func TestMiHomeSpecErrors(t *testing.T) {
	c := newMiHomeTestClient(t)
	withTransport(c, func(r *http.Request) (*http.Response, error) {
		return nil, errors.New("unexpected network call")
	})
	if _, err := c.MiHomeSpec(context.Background(), " "); err == nil {
		t.Fatal("expected error for empty model")
	}

	notFound := newMiHomeTestClient(t)
	notFound.miotSpecBases = []string{"http://good.test"}
	withTransport(notFound, func(r *http.Request) (*http.Response, error) {
		if r.URL.Path != "/miot-spec-v2/instances" {
			return nil, fmt.Errorf("unexpected URL %s", r.URL.String())
		}
		return fakeHTTPResponse(r, http.StatusOK, `{"instances":[{"status":"released","model":"other","version":1,"type":"urn:x"}]}`), nil
	})
	if _, err := notFound.MiHomeSpec(context.Background(), "missing.model"); err == nil ||
		!strings.Contains(err.Error(), "未找到型号 missing.model") {
		t.Fatalf("missing model err = %v", err)
	}

	instanceFail := newMiHomeTestClient(t)
	instanceFail.miotSpecBases = []string{"http://good.test"}
	withTransport(instanceFail, func(r *http.Request) (*http.Response, error) {
		switch r.URL.Path {
		case "/miot-spec-v2/instances":
			return fakeHTTPResponse(r, http.StatusOK, `{"instances":[{"status":"released","model":"m","version":1,"type":"urn:m:1"}]}`), nil
		case "/miot-spec-v2/instance":
			if r.URL.Query().Get("type") != "urn:m:1" {
				t.Errorf("type query = %q", r.URL.Query().Get("type"))
			}
			return fakeHTTPResponse(r, http.StatusOK, `{bad json`), nil
		default:
			return nil, fmt.Errorf("unexpected URL %s", r.URL.String())
		}
	})
	if _, err := instanceFail.MiHomeSpec(context.Background(), "m"); err == nil ||
		!strings.Contains(err.Error(), "获取米家设备规格失败") {
		t.Fatalf("instance fail err = %v", err)
	}
}
