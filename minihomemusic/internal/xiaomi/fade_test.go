package xiaomi

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"reflect"
	"strings"
	"sync"
	"testing"
	"time"

	"minihomemusic/internal/model"
)

func TestFadeVolumes(t *testing.T) {
	if got := fadeVolumes(30, 6, 2); !reflect.DeepEqual(got, []int{18, 6}) {
		t.Fatalf("fadeVolumes(30,6,2) = %v", got)
	}
	if got := fadeVolumes(6, 30, 2); !reflect.DeepEqual(got, []int{18, 30}) {
		t.Fatalf("fadeVolumes(6,30,2) = %v", got)
	}
	if got := fadeVolumes(20, 20, 3); got != nil {
		t.Fatalf("fadeVolumes equal = %v", got)
	}
}

func TestPlayURLFadeRampsSpeakerVolumeAndRestores(t *testing.T) {
	oldDelay := fadeStepDelay
	fadeStepDelay = 0
	t.Cleanup(func() { fadeStepDelay = oldDelay })

	c := New(t.TempDir() + "/.mi.token")
	c.mu.Lock()
	c.token.UserID = "12345"
	c.token.Micoapi = []string{"sec", "service-token"}
	c.devices = []model.Device{{DID: "did-1", DeviceID: "dev-1", Hardware: "OH2", Name: "speaker", Online: true}}
	c.devicesLoaded = true
	c.mu.Unlock()

	var mu sync.Mutex
	var events []string
	statusMedia := ""
	volumeMedia := ""
	withTransport(c, func(r *http.Request) (*http.Response, error) {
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
		mu.Lock()
		defer mu.Unlock()
		switch method {
		case "player_get_play_status":
			statusMedia, _ = message["media"].(string)
			events = append(events, "status")
			return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"data":{"code":0,"info":"{\"volume\":30,\"status\":1}"}}`), nil
		case "player_set_volume":
			volumeMedia, _ = message["media"].(string)
			volume, _ := message["volume"].(float64)
			events = append(events, fmt.Sprintf("volume:%d", int(volume)))
			return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"data":{"code":0}}`), nil
		case "player_play_music":
			events = append(events, "play")
			music, _ := message["music"].(string)
			if !strings.Contains(music, "http://10.0.2.10:8090/api/stream/local?id=next") {
				return nil, fmt.Errorf("missing stream url in music payload")
			}
			return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"data":{"code":0}}`), nil
		default:
			return nil, fmt.Errorf("unexpected method %s", method)
		}
	})

	if err := c.PlayURLFade(context.Background(), "did-1", "http://10.0.2.10:8090/api/stream/local?id=next", true); err != nil {
		t.Fatalf("PlayURLFade: %v", err)
	}
	mu.Lock()
	defer mu.Unlock()
	want := []string{"status", "volume:18", "volume:6", "play", "volume:18", "volume:30"}
	if !reflect.DeepEqual(events, want) {
		t.Fatalf("events = %v, want %v", events, want)
	}
	if statusMedia != "common" || volumeMedia != "common" {
		t.Fatalf("OH2 media = status:%q volume:%q, want common", statusMedia, volumeMedia)
	}
}

func TestPlayURLFadeSkippedWhenDisabled(t *testing.T) {
	oldDelay := fadeStepDelay
	fadeStepDelay = 0
	t.Cleanup(func() { fadeStepDelay = oldDelay })

	for _, tc := range []struct {
		name    string
		disable bool
		fade    bool
	}{
		{name: "fade false", fade: false},
		{name: "setting disabled", disable: true, fade: true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			c := New(t.TempDir() + "/.mi.token")
			c.mu.Lock()
			c.token.UserID = "12345"
			c.token.Micoapi = []string{"sec", "service-token"}
			c.devices = []model.Device{{DID: "did-1", DeviceID: "dev-1", Hardware: "OH2", Name: "speaker", Online: true}}
			c.devicesLoaded = true
			c.mu.Unlock()
			c.SetFadeEnabled(!tc.disable)

			var methods []string
			withTransport(c, func(r *http.Request) (*http.Response, error) {
				body, _ := io.ReadAll(r.Body)
				form, _ := url.ParseQuery(string(body))
				methods = append(methods, form.Get("method"))
				return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"data":{"code":0}}`), nil
			})
			if err := c.PlayURLFade(context.Background(), "did-1", "http://host/stream", tc.fade); err != nil {
				t.Fatalf("PlayURLFade: %v", err)
			}
			if !reflect.DeepEqual(methods, []string{"player_play_music"}) {
				t.Fatalf("methods = %v, want only player_play_music", methods)
			}
		})
	}
}

func TestPlayURLFadeRestoresVolumeAfterPlayFailure(t *testing.T) {
	oldDelay := fadeStepDelay
	fadeStepDelay = 0
	t.Cleanup(func() { fadeStepDelay = oldDelay })

	c := New(t.TempDir() + "/.mi.token")
	c.mu.Lock()
	c.token.UserID = "12345"
	c.token.Micoapi = []string{"sec", "service-token"}
	c.devices = []model.Device{{DID: "did-1", DeviceID: "dev-1", Hardware: "OH2", Name: "speaker", Online: true}}
	c.devicesLoaded = true
	c.mu.Unlock()

	var volumes []int
	withTransport(c, func(r *http.Request) (*http.Response, error) {
		body, _ := io.ReadAll(r.Body)
		form, _ := url.ParseQuery(string(body))
		var message map[string]any
		_ = json.Unmarshal([]byte(form.Get("message")), &message)
		switch form.Get("method") {
		case "player_get_play_status":
			return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"data":{"code":0,"info":"{\"volume\":24}"}}`), nil
		case "player_set_volume":
			volume, _ := message["volume"].(float64)
			volumes = append(volumes, int(volume))
			return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"data":{"code":0}}`), nil
		case "player_play_music":
			return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"data":{"code":1,"message":"play failed"}}`), nil
		default:
			return nil, fmt.Errorf("unexpected method %s", form.Get("method"))
		}
	})

	err := c.PlayURLFade(context.Background(), "did-1", "http://host/stream", true)
	if err == nil {
		t.Fatal("expected play error")
	}
	if len(volumes) < 2 || volumes[len(volumes)-1] != 24 {
		t.Fatalf("volume sequence = %v, want final restore to 24", volumes)
	}
	// Fade out must have reached the low volume before playback failed.
	if volumes[len(volumes)-2] >= 24 {
		t.Fatalf("volume sequence = %v, expected fade below original before restore", volumes)
	}
}

func TestPlayURLFadeFallsBackWhenVolumeUnknown(t *testing.T) {
	oldDelay := fadeStepDelay
	fadeStepDelay = 0
	t.Cleanup(func() { fadeStepDelay = oldDelay })

	c := New(t.TempDir() + "/.mi.token")
	c.mu.Lock()
	c.token.UserID = "12345"
	c.token.Micoapi = []string{"sec", "service-token"}
	c.devices = []model.Device{{DID: "did-1", DeviceID: "dev-1", Hardware: "OH2", Name: "speaker", Online: true}}
	c.devicesLoaded = true
	c.mu.Unlock()

	var methods []string
	withTransport(c, func(r *http.Request) (*http.Response, error) {
		body, _ := io.ReadAll(r.Body)
		form, _ := url.ParseQuery(string(body))
		methods = append(methods, form.Get("method"))
		if form.Get("method") == "player_get_play_status" {
			return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"data":{"code":1,"message":"not supported"}}`), nil
		}
		return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"data":{"code":0}}`), nil
	})

	if err := c.PlayURLFade(context.Background(), "did-1", "http://host/stream", true); err != nil {
		t.Fatalf("PlayURLFade fallback: %v", err)
	}
	if len(methods) == 0 || methods[len(methods)-1] != "player_play_music" {
		t.Fatalf("methods = %v, want fallback player_play_music", methods)
	}
	for _, method := range methods {
		if method == "player_set_volume" {
			t.Fatalf("methods = %v, unexpected volume change when volume unknown", methods)
		}
	}
}

func TestPlayURLFadeRestoresVolumeWhenContextCanceled(t *testing.T) {
	oldDelay := fadeStepDelay
	fadeStepDelay = 10 * time.Millisecond
	t.Cleanup(func() { fadeStepDelay = oldDelay })

	c := New(t.TempDir() + "/.mi.token")
	c.mu.Lock()
	c.token.UserID = "12345"
	c.token.Micoapi = []string{"sec", "service-token"}
	c.devices = []model.Device{{DID: "did-1", DeviceID: "dev-1", Hardware: "OH2", Name: "speaker", Online: true}}
	c.devicesLoaded = true
	c.mu.Unlock()

	var volumes []int
	withTransport(c, func(r *http.Request) (*http.Response, error) {
		body, _ := io.ReadAll(r.Body)
		form, _ := url.ParseQuery(string(body))
		var message map[string]any
		_ = json.Unmarshal([]byte(form.Get("message")), &message)
		switch form.Get("method") {
		case "player_get_play_status":
			return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"data":{"code":0,"info":"{\"volume\":30}"}}`), nil
		case "player_set_volume":
			volume, _ := message["volume"].(float64)
			volumes = append(volumes, int(volume))
			return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"data":{"code":0}}`), nil
		case "player_play_music":
			return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"data":{"code":0}}`), nil
		default:
			return nil, errors.New("unexpected method")
		}
	})

	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	err := c.PlayURLFade(ctx, "did-1", "http://host/stream", true)
	if err == nil {
		t.Fatal("expected cancellation error")
	}
	// No volume was changed yet, so no restore call is needed.
	if len(volumes) != 0 {
		t.Fatalf("volumes = %v, want none", volumes)
	}
}
