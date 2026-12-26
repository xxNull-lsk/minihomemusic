package server

import (
	"context"
	"errors"
	"net/http"
	"net/url"
	"sync"
	"testing"

	"minihomemusic/internal/config"
	"minihomemusic/internal/model"
	"minihomemusic/internal/player"
	"minihomemusic/internal/speaker"
)

type fakeDeviceService struct {
	mu sync.Mutex

	configured bool
	devices    []model.Device

	refreshDevices []model.Device
	refreshErr     error
	refreshCalls   int

	status    map[string]any
	statusErr error

	qrStart    speaker.QRStart
	qrStartErr error
	qrStatus   speaker.QRStatus
	qrErr      error

	ttsCalls []string
	ttsErr   error

	ttsInterruptsNative  bool
	pauseNativeSupported bool
	nativeVoicePlaying   bool
	pauseNativeCalls     []string
	stopNativeCalls      []nativeStopCall
	stopNativeFn         func(did string, allowMedia bool) (bool, error)

	account, password, cookie string
	fadeEnabled               *bool

	conversations []speaker.ConversationRecord
	convErr       error
}

func (f *fakeDeviceService) Configured() bool { return f.configured }

func (f *fakeDeviceService) Devices() []model.Device {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]model.Device(nil), f.devices...)
}

func (f *fakeDeviceService) RefreshDevices(context.Context) ([]model.Device, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.refreshCalls++
	if f.refreshErr != nil {
		return nil, f.refreshErr
	}
	if f.refreshDevices != nil {
		f.devices = append([]model.Device(nil), f.refreshDevices...)
	}
	return append([]model.Device(nil), f.devices...), nil
}

func (f *fakeDeviceService) SetCredentials(account, password, cookie string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.account, f.password, f.cookie = account, password, cookie
}

func (f *fakeDeviceService) SetFadeEnabled(enabled bool) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.fadeEnabled = &enabled
}

func (f *fakeDeviceService) StartQRLogin(context.Context) (speaker.QRStart, error) {
	if f.qrStartErr != nil {
		return speaker.QRStart{}, f.qrStartErr
	}
	return f.qrStart, nil
}

func (f *fakeDeviceService) QRStatus(string) (speaker.QRStatus, error) {
	if f.qrErr != nil {
		return speaker.QRStatus{}, f.qrErr
	}
	return f.qrStatus, nil
}

type nativeStopCall struct {
	DID        string
	AllowMedia bool
}

func (f *fakeDeviceService) TTS(_ context.Context, did, text string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.ttsErr != nil {
		return f.ttsErr
	}
	f.ttsCalls = append(f.ttsCalls, did+":"+text)
	return nil
}

func (f *fakeDeviceService) TTSInterruptsNativeReply(string) bool {
	return f.ttsInterruptsNative
}

func (f *fakeDeviceService) PauseNativeVoice(_ context.Context, did string) (bool, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.pauseNativeCalls = append(f.pauseNativeCalls, did)
	return f.pauseNativeSupported, nil
}

func (f *fakeDeviceService) NativeVoicePauseSupported(string) bool {
	return f.pauseNativeSupported
}

func (f *fakeDeviceService) WarmupTTS(context.Context, string) error {
	return nil
}

func (f *fakeDeviceService) StopNativeVoice(_ context.Context, did string, allowMedia bool) (bool, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.stopNativeCalls = append(f.stopNativeCalls, nativeStopCall{DID: did, AllowMedia: allowMedia})
	if f.stopNativeFn != nil {
		return f.stopNativeFn(did, allowMedia)
	}
	if f.nativeVoicePlaying {
		f.nativeVoicePlaying = false
		return true, nil
	}
	return false, nil
}

func (f *fakeDeviceService) PlayerStatus(context.Context, string) (map[string]any, error) {
	if f.statusErr != nil {
		return nil, f.statusErr
	}
	return f.status, nil
}

func (f *fakeDeviceService) LatestConversation(context.Context, string, string) ([]speaker.ConversationRecord, error) {
	if f.convErr != nil {
		return nil, f.convErr
	}
	return append([]speaker.ConversationRecord(nil), f.conversations...), nil
}

func TestDeviceManagementUsesInjectedDeviceService(t *testing.T) {
	env := newTestEnv(t)
	devices := []model.Device{{
		DID: "did-1", DeviceID: "dev-1", Hardware: "OH2", Name: "测试音箱", Online: true,
	}}
	fake := &fakeDeviceService{
		configured: true,
		devices:    devices,
		status:     map[string]any{"playing": true},
		qrStart:    speaker.QRStart{ID: "qr-1", QRURL: "https://account.xiaomi.com/qr", ExpiresIn: 120},
		qrStatus:   speaker.QRStatus{Status: "pending", Message: "等待扫码"},
	}
	env.srv.setDeviceService(fake)
	if _, err := env.store.Update(func(c *config.Config) error {
		c.DeviceDID = "did-1"
		return nil
	}); err != nil {
		t.Fatal(err)
	}

	settings := env.request(http.MethodGet, "/api/settings", nil)
	env.expectStatus(settings, http.StatusOK)
	if !decodeBody[settingsEnvelope](t, settings).Bound {
		t.Fatal("settings bound should reflect injected DeviceService")
	}

	listResp := env.request(http.MethodGet, "/api/devices", nil)
	env.expectStatus(listResp, http.StatusOK)
	list := decodeBody[devicesPayload](t, listResp)
	if len(list.Devices) != 1 || list.Devices[0].DID != "did-1" || list.SelectedDID != "did-1" {
		t.Fatalf("devices response = %+v", list)
	}

	refreshResp := env.request(http.MethodPost, "/api/devices/refresh", nil)
	env.expectStatus(refreshResp, http.StatusOK)
	if fake.refreshCalls != 1 {
		t.Fatalf("refresh calls = %d, want 1", fake.refreshCalls)
	}

	statusResp := env.request(http.MethodGet, "/api/devices/status?did=did-1", nil)
	env.expectStatus(statusResp, http.StatusOK)
	if status := decodeBody[struct {
		Status map[string]any `json:"status"`
	}](t, statusResp).Status; status["playing"] != true {
		t.Fatalf("player status = %+v", status)
	}

	ttsResp := env.request(http.MethodPost, "/api/devices/tts", map[string]any{
		"did": "did-1", "text": "你好",
	})
	env.expectStatus(ttsResp, http.StatusOK)
	if len(fake.ttsCalls) != 1 || fake.ttsCalls[0] != "did-1:你好" {
		t.Fatalf("tts calls = %+v", fake.ttsCalls)
	}

	qrStartResp := env.request(http.MethodPost, "/api/xiaomi/qr/start", nil)
	env.expectStatus(qrStartResp, http.StatusOK)
	if got := decodeBody[speaker.QRStart](t, qrStartResp); got.ID != "qr-1" {
		t.Fatalf("qr start = %+v", got)
	}
	qrStatusResp := env.request(http.MethodGet, "/api/xiaomi/qr/status?id=qr-1", nil)
	env.expectStatus(qrStatusResp, http.StatusOK)
	if got := decodeBody[speaker.QRStatus](t, qrStatusResp); got.Status != "pending" {
		t.Fatalf("qr status = %+v", got)
	}

	// Settings apply must talk to the port instead of a concrete client.
	update := env.request(http.MethodPut, "/api/settings", map[string]any{
		"account": "user@example.com", "password": "pw", "cookie": "userId=1; serviceToken=svc",
		"fade_enabled": false,
	})
	env.expectStatus(update, http.StatusOK)
	if fake.account != "user@example.com" || fake.password != "pw" || fake.cookie == "" {
		t.Fatalf("credentials not forwarded: %+v", fake)
	}
	if fake.fadeEnabled == nil || *fake.fadeEnabled {
		t.Fatalf("fade flag not forwarded: %+v", fake.fadeEnabled)
	}

	// Port error sentinels map to the same management HTTP status.
	fake.refreshErr = errors.Join(errors.New("验证失败"), speaker.ErrNeedVerify)
	failResp := env.request(http.MethodPost, "/api/devices/refresh", nil)
	env.expectStatus(failResp, http.StatusBadRequest)
}

func TestSpeakerControlUsesInjectedSpeakerController(t *testing.T) {
	env := newTestEnv(t)
	alpha, _ := env.scanFixtures()
	if _, err := env.store.Update(func(c *config.Config) error {
		c.Hostname = "http://speaker.local:8090"
		c.DeviceDID = "did-1"
		return nil
	}); err != nil {
		t.Fatal(err)
	}

	speakerFake := &serverFakeSpeaker{}
	env.srv.setSpeakerController(speakerFake)
	t.Cleanup(func() { env.srv.player.ClearQueue(context.Background()) })

	playResp := env.request(http.MethodPost, "/api/player/play", map[string]any{
		"track":  alpha,
		"target": player.TargetSpeaker,
	})
	env.expectStatus(playResp, http.StatusOK)
	playCall, ok := speakerFake.last("PlayURL")
	if !ok || playCall.DID != "did-1" {
		t.Fatalf("PlayURL call = %+v, %v", playCall, ok)
	}
	assertSpeakerStreamURL(t, env.srv, playCall.URL, "http://speaker.local:8090", alpha.StreamURL)

	// Voice playback reuses the same injected SpeakerController (stop native
	// playback first, then play through the player) without Xiaomi network I/O.
	before := len(speakerFake.snapshot())
	device := model.Device{DID: "did-1", DeviceID: "dev-1", Hardware: "OH2", Name: "测试音箱", Online: true}
	intent, _, err := env.srv.handleVoiceQuery(context.Background(), device, "播放歌曲 Alpha", env.store.Get())
	if err != nil || intent != "play_song" {
		t.Fatalf("voice play intent=%q err=%v", intent, err)
	}
	calls := speakerFake.snapshot()[before:]
	var sawStop, sawPlay bool
	for _, call := range calls {
		if call.Method == "Stop" && call.DID == "did-1" {
			sawStop = true
		}
		if call.Method == "PlayURL" && call.DID == "did-1" {
			sawPlay = true
		}
	}
	if !sawStop || !sawPlay {
		t.Fatalf("voice speaker calls = %+v, want Stop + PlayURL on did-1", calls)
	}
}

func TestSpeakerStreamBoundaryIsSeparatedFromWebAPI(t *testing.T) {
	env := newTestEnv(t)
	alpha, _ := env.scanFixtures()

	webPath := "/api/stream/local?id=" + url.QueryEscape(alpha.ID)
	signedRaw := env.srv.decorateSpeakerStreamURL("http://speaker.local:8090" + webPath)
	signedURL, err := url.Parse(signedRaw)
	if err != nil {
		t.Fatalf("parse signed speaker URL: %v", err)
	}
	if signedURL.Path != "/speaker/stream/local" {
		t.Fatalf("speaker stream path = %q, want /speaker/stream/local", signedURL.Path)
	}
	signedPath := signedURL.RequestURI()

	// Speaker ingress accepts the signed token without a browser session.
	env.expectStatus(env.doRequest(http.MethodGet, signedPath, nil, requestOptions{noAuth: true}), http.StatusOK)

	// Web route rejects the speaker token and requires a browser session.
	webWithToken := "/api/stream/local?" + signedURL.RawQuery
	env.expectStatus(env.doRequest(http.MethodGet, webWithToken, nil, requestOptions{noAuth: true}), http.StatusUnauthorized)
	env.expectStatus(env.request(http.MethodGet, webPath, nil), http.StatusOK)

	// Speaker ingress never uses a browser session in place of st.
	speakerPathOnly := "/speaker/stream/local?id=" + url.QueryEscape(alpha.ID)
	env.expectStatus(env.request(http.MethodGet, speakerPathOnly, nil), http.StatusUnauthorized)

	// Unknown speaker paths are 404, not the SPA fallback.
	env.expectStatus(env.request(http.MethodGet, "/speaker/unknown", nil), http.StatusNotFound)
}
