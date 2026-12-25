package xiaomi

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"testing"

	"minihomemusic/internal/model"
)

func TestOH2PlaybackAndControlsUseCorrectAPI(t *testing.T) {
	var mu sync.Mutex
	var calls []struct {
		method  string
		path    string
		message map[string]any
	}

	c := New(t.TempDir() + "/.mi.token")
	c.mu.Lock()
	c.token.UserID = "12345"
	c.token.Micoapi = []string{"sec", "service-token"}
	c.devices = []model.Device{{DID: "did-1", DeviceID: "dev-1", Hardware: "OH2", Name: "Xiaomi 智能音箱", Online: true}}
	c.devicesLoaded = true
	c.mu.Unlock()

	withTransport(c, func(r *http.Request) (*http.Response, error) {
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
		mu.Lock()
		calls = append(calls, struct {
			method  string
			path    string
			message map[string]any
		}{method: form.Get("method"), path: form.Get("path"), message: message})
		mu.Unlock()
		return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"data":{"code":0}}`), nil
	})

	ctx := context.Background()
	if err := c.PlayURL(ctx, "did-1", "http://10.0.2.10:8090/api/stream/local?id=abc"); err != nil {
		t.Fatalf("PlayURL: %v", err)
	}
	if err := c.Pause(ctx, "did-1"); err != nil {
		t.Fatalf("Pause: %v", err)
	}
	if err := c.Resume(ctx, "did-1"); err != nil {
		t.Fatalf("Resume: %v", err)
	}
	if err := c.Stop(ctx, "did-1"); err != nil {
		t.Fatalf("Stop: %v", err)
	}

	mu.Lock()
	defer mu.Unlock()
	expected := []struct {
		action string
		media  string
	}{
		{"pause", "common"},
		{"play", "common"},
		{"pause", "common"},
		{"stop", "common"},
		{"pause", "app_ios"},
		{"stop", "app_ios"},
	}
	if len(calls) != len(expected)+2 {
		t.Fatalf("calls = %d, want %d", len(calls), len(expected)+2)
	}
	if calls[0].method != "player_play_music" {
		t.Fatalf("OH2 play method = %q, want player_play_music", calls[0].method)
	}
	music, _ := calls[0].message["music"].(string)
	if !strings.Contains(music, "http://10.0.2.10:8090/api/stream/local?id=abc") {
		t.Fatalf("play_music payload missing stream url: %s", music)
	}
	stopTTS := calls[3]
	if stopTTS.method != "stop_tts" || stopTTS.path != "mibrain" {
		t.Fatalf("Stop native TTS call = %s/%s, want stop_tts/mibrain", stopTTS.path, stopTTS.method)
	}
	for i, want := range expected[:2] {
		call := calls[i+1]
		if call.method != "player_play_operation" || call.message["action"] != want.action || call.message["media"] != want.media {
			t.Fatalf("call %d = %s %v, want action=%s media=%s", i+1, call.method, call.message, want.action, want.media)
		}
	}
	for i, want := range expected[2:] {
		call := calls[i+4]
		if call.method != "player_play_operation" || call.message["action"] != want.action || call.message["media"] != want.media {
			t.Fatalf("call %d = %s %v, want action=%s media=%s", i+4, call.method, call.message, want.action, want.media)
		}
	}
}

func TestLegacySpeakerKeepsAppIOSMedia(t *testing.T) {
	var calls []map[string]any
	c := New(t.TempDir() + "/.mi.token")
	c.mu.Lock()
	c.token.UserID = "12345"
	c.token.Micoapi = []string{"sec", "service-token"}
	c.devices = []model.Device{{DID: "did-2", DeviceID: "dev-2", Hardware: "LX06", Name: "old speaker", Online: true}}
	c.devicesLoaded = true
	c.mu.Unlock()
	withTransport(c, func(r *http.Request) (*http.Response, error) {
		body, _ := io.ReadAll(r.Body)
		form, _ := url.ParseQuery(string(body))
		var message map[string]any
		_ = json.Unmarshal([]byte(form.Get("message")), &message)
		calls = append(calls, map[string]any{"method": form.Get("method"), "message": message})
		return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"data":{"code":0}}`), nil
	})
	if err := c.Pause(context.Background(), "did-2"); err != nil {
		t.Fatalf("Pause: %v", err)
	}
	if len(calls) != 1 || calls[0]["method"] != "player_play_operation" {
		t.Fatalf("calls = %+v", calls)
	}
	msg, _ := calls[0]["message"].(map[string]any)
	if msg["media"] != "app_ios" || msg["action"] != "pause" {
		t.Fatalf("legacy message = %+v", msg)
	}
}
