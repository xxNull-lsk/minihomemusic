package xiaomi

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"sync"
	"testing"

	"minihomemusic/internal/model"
)

type nativeVoiceUbusCall struct {
	Method  string
	Path    string
	Action  string
	Media   string
	Message map[string]any
}

type nativeVoiceFake struct {
	mu               sync.Mutex
	playing          bool
	stopTTSSupported bool
	calls            []nativeVoiceUbusCall
}

func (f *nativeVoiceFake) transport(t *testing.T) roundTripFunc {
	t.Helper()
	return func(r *http.Request) (*http.Response, error) {
		if r.URL.Host != "api2.mina.mi.com" || r.URL.Path != "/remote/ubus" {
			return nil, fmt.Errorf("unexpected request %s", r.URL.String())
		}
		body, _ := io.ReadAll(r.Body)
		form, err := url.ParseQuery(string(body))
		if err != nil {
			return nil, err
		}
		var message map[string]any
		if err := json.Unmarshal([]byte(form.Get("message")), &message); err != nil {
			return nil, err
		}
		method := form.Get("method")
		call := nativeVoiceUbusCall{
			Method:  method,
			Path:    form.Get("path"),
			Message: message,
		}
		if action, ok := message["action"].(string); ok {
			call.Action = action
		}
		if media, ok := message["media"].(string); ok {
			call.Media = media
		}
		f.mu.Lock()
		f.calls = append(f.calls, call)
		playing := f.playing
		f.mu.Unlock()

		switch method {
		case "player_get_play_status":
			status := 0
			if playing {
				status = 1
			}
			return fakeHTTPResponse(r, http.StatusOK, fmt.Sprintf(`{"code":0,"data":{"code":0,"info":"{\"status\":%d}"}}`, status)), nil
		case "stop_tts":
			if f.stopTTSSupported {
				return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"data":{"code":0}}`), nil
			}
			return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"data":{"code":101,"message":"not support"}}`), nil
		case "player_play_operation":
			return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"data":{"code":0}}`), nil
		default:
			return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"data":{"code":0}}`), nil
		}
	}
}

func newNativeVoiceTestClient(t *testing.T, fake *nativeVoiceFake, hardware string) *Client {
	t.Helper()
	c := New(t.TempDir() + "/.mi.token")
	c.mu.Lock()
	c.token.UserID = "12345"
	c.token.Micoapi = []string{"sec", "service-token"}
	c.devices = []model.Device{{DID: "did-1", DeviceID: "dev-1", Hardware: hardware, Name: "speaker", Online: true}}
	c.devicesLoaded = true
	c.mu.Unlock()
	withTransport(c, fake.transport(t))
	return c
}

func TestStopNativeVoiceFallsBackToMediaStopWhenStopTTSUsingUnsupported(t *testing.T) {
	fake := &nativeVoiceFake{playing: true}
	c := newNativeVoiceTestClient(t, fake, "OH2")
	stopped, err := c.StopNativeVoice(context.Background(), "did-1", true)
	if err != nil || !stopped {
		t.Fatalf("StopNativeVoice = %v, %v", stopped, err)
	}
	fake.mu.Lock()
	defer fake.mu.Unlock()
	var statusCalls, stopTTSCalls, stopActions, mediaControlCalls int
	var noMediaStop bool
	mediaStops := map[string]bool{}
	for _, call := range fake.calls {
		switch call.Method {
		case "player_get_play_status":
			statusCalls++
		case "stop_tts":
			if call.Path != "mibrain" {
				t.Fatalf("stop_tts path = %q", call.Path)
			}
			stopTTSCalls++
		case "player_play_operation":
			if call.Action != "stop" {
				t.Fatalf("unexpected media action = %+v", call)
			}
			stopActions++
			if call.Media == "" {
				noMediaStop = true
			} else {
				mediaStops[call.Media] = true
			}
		case "media_control":
			if call.Action != "stop" || call.Message["player"] != "mediaplayer" {
				t.Fatalf("unexpected media_control call = %+v", call)
			}
			mediaControlCalls++
		}
	}
	if statusCalls != 2 || stopTTSCalls != 1 || stopActions != 3 || mediaControlCalls != 1 || !noMediaStop {
		t.Fatalf("calls = %+v", fake.calls)
	}
	if !mediaStops["common"] || !mediaStops["app_ios"] {
		t.Fatalf("media stops = %+v, want common and app_ios", mediaStops)
	}
}

func TestStopNativeVoiceSendsStopsEvenWhenStatusIsIdle(t *testing.T) {
	fake := &nativeVoiceFake{playing: false}
	c := newNativeVoiceTestClient(t, fake, "LX06")
	stopped, err := c.StopNativeVoice(context.Background(), "did-1", true)
	if err != nil || stopped {
		t.Fatalf("StopNativeVoice = %v, %v", stopped, err)
	}
	fake.mu.Lock()
	defer fake.mu.Unlock()
	var statusCalls, stopTTSCalls, stopActions, mediaControlCalls int
	for _, call := range fake.calls {
		switch call.Method {
		case "player_get_play_status":
			statusCalls++
		case "stop_tts":
			stopTTSCalls++
		case "player_play_operation":
			if call.Action == "stop" {
				stopActions++
			}
		case "media_control":
			mediaControlCalls++
		}
	}
	if statusCalls != 1 || stopTTSCalls != 1 || stopActions != 3 || mediaControlCalls != 1 {
		t.Fatalf("calls = %+v", fake.calls)
	}
}

func TestStopNativeVoiceReportsStoppedWhenPlayingAndCommandsAccepted(t *testing.T) {
	fake := &nativeVoiceFake{playing: true, stopTTSSupported: true}
	c := newNativeVoiceTestClient(t, fake, "LX06")
	stopped, err := c.StopNativeVoice(context.Background(), "did-1", true)
	if err != nil || !stopped {
		t.Fatalf("StopNativeVoice = %v, %v", stopped, err)
	}
	fake.mu.Lock()
	defer fake.mu.Unlock()
	var stopTTSCalls int
	for _, call := range fake.calls {
		if call.Method == "stop_tts" && call.Path == "mibrain" {
			stopTTSCalls++
		}
	}
	if stopTTSCalls != 1 {
		t.Fatalf("stop_tts calls = %d, calls = %+v", stopTTSCalls, fake.calls)
	}
}

func TestStopNativeVoiceHonorsAllowMediaFalse(t *testing.T) {
	fake := &nativeVoiceFake{playing: true}
	c := newNativeVoiceTestClient(t, fake, "OH2")
	stopped, _ := c.StopNativeVoice(context.Background(), "did-1", false)
	if stopped {
		t.Fatal("StopNativeVoice should not report stopped without a successful stop")
	}
	fake.mu.Lock()
	defer fake.mu.Unlock()
	for _, call := range fake.calls {
		if call.Method == "player_play_operation" || call.Method == "media_control" {
			t.Fatalf("unexpected media stop with allowMedia=false: %+v", fake.calls)
		}
	}
}
