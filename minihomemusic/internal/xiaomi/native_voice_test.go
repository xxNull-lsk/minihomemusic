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
			if call.Action == "stop" || call.Action == "pause" {
				f.mu.Lock()
				f.playing = false
				f.mu.Unlock()
			}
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
	if fake.playing {
		t.Fatal("expected media stop to clear playing state")
	}
	var statusCalls, stopTTSCalls, stopActions int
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
			mediaStops[call.Media] = true
		}
	}
	if statusCalls != 1 || stopTTSCalls != 1 || stopActions != 2 {
		t.Fatalf("calls = %+v", fake.calls)
	}
	if !mediaStops["common"] || !mediaStops["app_ios"] {
		t.Fatalf("media stops = %+v, want common and app_ios", mediaStops)
	}
}

func TestStopNativeVoiceSkipsWhenIdle(t *testing.T) {
	fake := &nativeVoiceFake{playing: false}
	c := newNativeVoiceTestClient(t, fake, "LX06")
	stopped, err := c.StopNativeVoice(context.Background(), "did-1", true)
	if err != nil || stopped {
		t.Fatalf("StopNativeVoice = %v, %v", stopped, err)
	}
	fake.mu.Lock()
	defer fake.mu.Unlock()
	if len(fake.calls) != 1 || fake.calls[0].Method != "player_get_play_status" {
		t.Fatalf("calls = %+v, want only status query", fake.calls)
	}
}

func TestStopNativeVoicePrefersMibrainStopTTS(t *testing.T) {
	fake := &nativeVoiceFake{playing: true, stopTTSSupported: true}
	c := newNativeVoiceTestClient(t, fake, "LX06")
	stopped, err := c.StopNativeVoice(context.Background(), "did-1", true)
	if err != nil || !stopped {
		t.Fatalf("StopNativeVoice = %v, %v", stopped, err)
	}
	fake.mu.Lock()
	defer fake.mu.Unlock()
	for _, call := range fake.calls {
		if call.Method == "player_play_operation" {
			t.Fatalf("unexpected mediaplayer fallback when stop_tts works: %+v", fake.calls)
		}
	}
	if len(fake.calls) != 2 || fake.calls[1].Method != "stop_tts" {
		t.Fatalf("calls = %+v", fake.calls)
	}
}

func TestStopNativeVoiceHonorsAllowMediaFalse(t *testing.T) {
	fake := &nativeVoiceFake{playing: true}
	c := newNativeVoiceTestClient(t, fake, "OH2")
	stopped, err := c.StopNativeVoice(context.Background(), "did-1", false)
	if err != nil || stopped {
		t.Fatalf("StopNativeVoice = %v, %v", stopped, err)
	}
	fake.mu.Lock()
	defer fake.mu.Unlock()
	for _, call := range fake.calls {
		if call.Method == "player_play_operation" {
			t.Fatalf("unexpected mediaplayer stop with allowMedia=false: %+v", fake.calls)
		}
	}
}
