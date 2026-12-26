package xiaomi

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"reflect"
	"strings"
	"testing"

	"minihomemusic/internal/model"
)

const testMiioSsecurity = "MDEyMzQ1Njc4OWFiY2RlZg==" // base64("0123456789abcdef")

func writeTokenFile(t *testing.T, path string, value map[string]any) {
	t.Helper()
	data, err := json.Marshal(value)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, data, 0o600); err != nil {
		t.Fatal(err)
	}
}

func loadClientWithDevice(t *testing.T, tokenPath string, hardware string) *Client {
	t.Helper()
	c := New(tokenPath)
	c.mu.Lock()
	c.devices = []model.Device{{
		DID: "12345", DeviceID: "dev-1", Hardware: hardware, Name: "speaker", Online: true,
	}}
	c.devicesLoaded = true
	c.mu.Unlock()
	return c
}

func TestTTSOH2UsesMiotPlayText(t *testing.T) {
	tokenPath := t.TempDir() + "/.mi.token"
	writeTokenFile(t, tokenPath, map[string]any{
		"deviceId": "DEV123", "userId": "777", "passToken": "PT",
		"micoapi":  []string{"sec", "svc"},
		"xiaomiio": []string{testMiioSsecurity, "miio-svc"},
	})
	c := loadClientWithDevice(t, tokenPath, "OH2")
	uri := "/miotspec/action"
	var gotForm url.Values
	var gotHeaders http.Header
	withTransport(c, func(r *http.Request) (*http.Response, error) {
		if r.URL.Scheme+"://"+r.URL.Host+r.URL.Path != miioBase+uri {
			return nil, fmt.Errorf("unexpected URL %s", r.URL.String())
		}
		body, _ := io.ReadAll(r.Body)
		gotForm, _ = url.ParseQuery(string(body))
		gotHeaders = r.Header.Clone()
		return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"message":"ok","result":{"code":0}}`), nil
	})
	if err := c.TTS(context.Background(), "12345", "已关闭餐厅射灯"); err != nil {
		t.Fatalf("TTS: %v", err)
	}
	if gotForm == nil {
		t.Fatal("expected MIoT action request")
	}
	if gotHeaders.Get("User-Agent") != miioUA ||
		!strings.Contains(gotHeaders.Get("Cookie"), "userId=777") ||
		!strings.Contains(gotHeaders.Get("Cookie"), "serviceToken=miio-svc") ||
		!strings.Contains(gotHeaders.Get("Cookie"), "PassportDeviceId=DEV123") {
		t.Fatalf("headers = %+v", gotHeaders)
	}
	var payload struct {
		Params struct {
			DID  string `json:"did"`
			SIID int    `json:"siid"`
			AIID int    `json:"aiid"`
			In   []any  `json:"in"`
		} `json:"params"`
	}
	data := gotForm.Get("data")
	if err := json.Unmarshal([]byte(data), &payload); err != nil {
		t.Fatalf("data JSON: %v (%s)", err, data)
	}
	if payload.Params.DID != "12345" || payload.Params.SIID != 5 || payload.Params.AIID != 3 ||
		!reflect.DeepEqual(payload.Params.In, []any{"已关闭餐厅射灯"}) {
		t.Fatalf("payload = %+v", payload)
	}
	nonce := gotForm.Get("_nonce")
	secBytes, _ := base64.StdEncoding.DecodeString(testMiioSsecurity)
	nonceBytes, _ := base64.StdEncoding.DecodeString(nonce)
	nonceHash := sha256.New()
	nonceHash.Write(secBytes)
	nonceHash.Write(nonceBytes)
	snonce := base64.StdEncoding.EncodeToString(nonceHash.Sum(nil))
	snonceKey, _ := base64.StdEncoding.DecodeString(snonce)
	msg := uri + "&" + snonce + "&" + nonce + "&data=" + data
	mac := hmac.New(sha256.New, snonceKey)
	mac.Write([]byte(msg))
	wantSig := base64.StdEncoding.EncodeToString(mac.Sum(nil))
	if gotForm.Get("signature") != wantSig {
		t.Fatalf("signature = %q, want %q", gotForm.Get("signature"), wantSig)
	}
}

func TestTTSLegacyModelUsesMinaTextToSpeech(t *testing.T) {
	tokenPath := t.TempDir() + "/.mi.token"
	writeTokenFile(t, tokenPath, map[string]any{
		"deviceId": "DEV123", "userId": "777", "passToken": "PT",
		"micoapi": []string{"sec", "svc"},
	})
	c := loadClientWithDevice(t, tokenPath, "X08A")
	var method, path, message string
	withTransport(c, func(r *http.Request) (*http.Response, error) {
		if r.URL.Host != "api2.mina.mi.com" || r.URL.Path != "/remote/ubus" {
			return nil, fmt.Errorf("unexpected URL %s", r.URL.String())
		}
		body, _ := io.ReadAll(r.Body)
		form, _ := url.ParseQuery(string(body))
		method, path, message = form.Get("method"), form.Get("path"), form.Get("message")
		return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"data":{"code":0}}`), nil
	})
	if err := c.TTS(context.Background(), "12345", "测试"); err != nil {
		t.Fatalf("TTS: %v", err)
	}
	if method != "text_to_speech" || path != "mibrain" || !strings.Contains(message, `"text":"测试"`) {
		t.Fatalf("ubus call = %s/%s %s", method, path, message)
	}
}

func TestEnsureMiioAuthLogsInAndPersistsToken(t *testing.T) {
	tokenPath := t.TempDir() + "/.mi.token"
	writeTokenFile(t, tokenPath, map[string]any{
		"deviceId": "DEV123", "userId": "777", "passToken": "PT",
		"micoapi": []string{"sec", "svc"},
	})
	c := loadClientWithDevice(t, tokenPath, "OH2")
	loginCalls := 0
	actionCalls := 0
	withTransport(c, func(r *http.Request) (*http.Response, error) {
		switch r.URL.Host {
		case "account.xiaomi.com":
			if r.URL.Path != "/pass/serviceLogin" || r.URL.Query().Get("sid") != "xiaomiio" {
				return nil, fmt.Errorf("unexpected login URL %s", r.URL.String())
			}
			loginCalls++
			return fakeHTTPResponse(r, http.StatusOK,
				fmt.Sprintf(`&&&START&&&{"code":0,"location":"https://sts.example.com/token","nonce":123,"ssecurity":%q,"userId":777,"passToken":"PT"}`, testMiioSsecurity)), nil
		case "sts.example.com":
			if r.URL.Path != "/token" {
				return nil, fmt.Errorf("unexpected sts URL %s", r.URL.String())
			}
			return fakeHTTPResponse(r, http.StatusOK, "ok", &http.Cookie{Name: "serviceToken", Value: "miio-svc", Path: "/"}), nil
		case "api.io.mi.com":
			if r.URL.Path != "/app/miotspec/action" {
				return nil, fmt.Errorf("unexpected miio URL %s", r.URL.String())
			}
			actionCalls++
			return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"message":"ok","result":{"code":0}}`), nil
		default:
			return nil, fmt.Errorf("unexpected host %s", r.URL.Host)
		}
	})
	if err := c.TTS(context.Background(), "12345", "测试一"); err != nil {
		t.Fatalf("TTS one: %v", err)
	}
	if err := c.TTS(context.Background(), "12345", "测试二"); err != nil {
		t.Fatalf("TTS two: %v", err)
	}
	if loginCalls != 1 || actionCalls != 2 {
		t.Fatalf("loginCalls=%d actionCalls=%d", loginCalls, actionCalls)
	}
	raw, err := os.ReadFile(tokenPath)
	if err != nil {
		t.Fatal(err)
	}
	var saved struct {
		Xiaomiio []string `json:"xiaomiio"`
	}
	if err := json.Unmarshal(raw, &saved); err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(saved.Xiaomiio, []string{testMiioSsecurity, "miio-svc"}) {
		t.Fatalf("saved token = %s", raw)
	}
}

func TestTTSInterruptsNativeReplyByHardware(t *testing.T) {
	for _, hw := range []string{"OH2", "oh2p", "LX06", "L05C"} {
		if !TTSInterruptsNativeReply(hw) {
			t.Fatalf("%s should use interrupting TTS", hw)
		}
	}
	for _, hw := range []string{"X08A", "unknown", ""} {
		if TTSInterruptsNativeReply(hw) {
			t.Fatalf("%s should not use interrupting TTS", hw)
		}
	}
}

func TestPauseNativeVoiceOH2UsesMiotPauseAction(t *testing.T) {
	tokenPath := t.TempDir() + "/.mi.token"
	writeTokenFile(t, tokenPath, map[string]any{
		"deviceId": "DEV123", "userId": "777", "passToken": "PT",
		"micoapi":  []string{"sec", "svc"},
		"xiaomiio": []string{testMiioSsecurity, "miio-svc"},
	})
	c := loadClientWithDevice(t, tokenPath, "OH2")
	var payload struct {
		Params struct {
			DID  string `json:"did"`
			SIID int    `json:"siid"`
			AIID int    `json:"aiid"`
			In   []any  `json:"in"`
		} `json:"params"`
	}
	requests := 0
	withTransport(c, func(r *http.Request) (*http.Response, error) {
		requests++
		if r.URL.Path != "/app/miotspec/action" {
			return nil, fmt.Errorf("unexpected URL %s", r.URL.String())
		}
		body, _ := io.ReadAll(r.Body)
		form, _ := url.ParseQuery(string(body))
		if err := json.Unmarshal([]byte(form.Get("data")), &payload); err != nil {
			return nil, err
		}
		return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"message":"ok","result":{"code":0}}`), nil
	})
	supported, err := c.PauseNativeVoice(context.Background(), "12345")
	if err != nil || !supported {
		t.Fatalf("PauseNativeVoice = %v, %v", supported, err)
	}
	if requests != 1 || payload.Params.DID != "12345" || payload.Params.SIID != 3 || payload.Params.AIID != 3 ||
		len(payload.Params.In) != 0 {
		t.Fatalf("pause payload = %+v requests=%d", payload, requests)
	}

	other := loadClientWithDevice(t, tokenPath, "X08A")
	withTransport(other, func(r *http.Request) (*http.Response, error) {
		return nil, fmt.Errorf("unexpected request for unsupported hardware: %s", r.URL.String())
	})
	if supported, err := other.PauseNativeVoice(context.Background(), "12345"); err != nil || supported {
		t.Fatalf("unsupported PauseNativeVoice = %v, %v", supported, err)
	}
}

func TestWarmupTTSOH2UsesMiotPropertyRead(t *testing.T) {
	tokenPath := t.TempDir() + "/.mi.token"
	writeTokenFile(t, tokenPath, map[string]any{
		"deviceId": "DEV123", "userId": "777", "passToken": "PT",
		"micoapi":  []string{"sec", "svc"},
		"xiaomiio": []string{testMiioSsecurity, "miio-svc"},
	})
	c := loadClientWithDevice(t, tokenPath, "OH2")
	requests := 0
	withTransport(c, func(r *http.Request) (*http.Response, error) {
		requests++
		if r.URL.Path != "/app/miotspec/prop/get" {
			return nil, fmt.Errorf("unexpected URL %s", r.URL.String())
		}
		return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"result":[{"code":0,"value":21}]}`), nil
	})
	if err := c.WarmupTTS(context.Background(), "12345"); err != nil {
		t.Fatalf("WarmupTTS: %v", err)
	}
	if requests != 1 {
		t.Fatalf("requests = %d, want 1", requests)
	}
}
