package server

import (
	"bufio"
	"bytes"
	"compress/gzip"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"strings"
	"testing"
	"time"

	"minihomemusic/internal/model"
)

func TestPlayerControlResponsesCanOmitQueueAndGzip(t *testing.T) {
	env := newTestEnv(t)
	alpha, beta := env.scanFixtures()

	playBody := map[string]any{
		"queue": []model.Track{alpha, beta},
		"index": 0,
	}
	resp := env.request(http.MethodPost, "/api/player/play", playBody)
	env.expectStatus(resp, http.StatusOK)
	if !bytes.Contains(resp.Body, []byte(`"queue":`)) {
		t.Fatalf("default play response should include queue: %s", resp.Body)
	}

	// Compact play response omits the queue but still returns the rest of the
	// state, including the queue revision.
	compactPlay := env.request(http.MethodPost, "/api/player/play?omit_queue=1", playBody)
	env.expectStatus(compactPlay, http.StatusOK)
	var compactState map[string]any
	if err := json.Unmarshal(compactPlay.Body, &compactState); err != nil {
		t.Fatalf("decode compact play: %v", err)
	}
	if _, ok := compactState["queue"]; ok {
		t.Fatalf("compact play response included queue: %s", compactPlay.Body)
	}
	if compactState["track"] == nil || compactState["playing"] != true {
		t.Fatalf("compact play response missing state: %s", compactPlay.Body)
	}

	pauseResp := env.request(http.MethodPost, "/api/player/pause?omit_queue=1", nil)
	env.expectStatus(pauseResp, http.StatusOK)
	if strings.Contains(string(pauseResp.Body), `"queue"`) {
		t.Fatalf("compact pause response included queue: %s", pauseResp.Body)
	}

	fullPause := env.request(http.MethodPost, "/api/player/resume", nil)
	env.expectStatus(fullPause, http.StatusOK)
	if !bytes.Contains(fullPause.Body, []byte(`"queue":`)) {
		t.Fatalf("default resume response should include queue: %s", fullPause.Body)
	}

	// A client advertising gzip receives compressed JSON.
	gzipResp := env.doRequest(http.MethodGet, "/api/library/tracks", nil, requestOptions{
		headers: map[string]string{"Accept-Encoding": "gzip"},
	})
	env.expectStatus(gzipResp, http.StatusOK)
	if got := gzipResp.Header.Get("Content-Encoding"); got != "gzip" {
		t.Fatalf("Content-Encoding = %q, want gzip", got)
	}
	if strings.Contains(string(gzipResp.Body), `"tracks"`) {
		t.Fatal("gzip response body was not compressed")
	}
	zr, err := gzip.NewReader(bytes.NewReader(gzipResp.Body))
	if err != nil {
		t.Fatalf("gzip reader: %v", err)
	}
	decoded, err := io.ReadAll(zr)
	if err != nil {
		t.Fatalf("read gzip response: %v", err)
	}
	_ = zr.Close()
	var tracks tracksResponse
	if err := json.Unmarshal(decoded, &tracks); err != nil {
		t.Fatalf("decode gzip tracks: %v", err)
	}
	if len(tracks.Tracks) != 2 {
		t.Fatalf("gzip tracks = %d, want 2", len(tracks.Tracks))
	}
}

func TestCompactSSEOmitsUnchangedQueue(t *testing.T) {
	env := newTestEnv(t)
	alpha, beta := env.scanFixtures()
	env.expectStatus(env.request(http.MethodPost, "/api/player/play?omit_queue=1", map[string]any{
		"queue": []model.Track{alpha, beta},
		"index": 0,
	}), http.StatusOK)

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, env.ts.URL+"/api/events?compact=1", nil)
	if err != nil {
		t.Fatal(err)
	}
	env.authorizeRequest(req)
	resp, err := env.ts.Client().Do(req)
	if err != nil {
		t.Fatalf("GET events: %v", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("events status = %d", resp.StatusCode)
	}
	reader := bufio.NewReader(resp.Body)

	readPlayerEvent := func() map[string]any {
		t.Helper()
		eventName := ""
		for {
			line, readErr := reader.ReadString('\n')
			if readErr != nil {
				t.Fatalf("read event: %v", readErr)
			}
			line = strings.TrimSpace(line)
			if strings.HasPrefix(line, "event: ") {
				eventName = strings.TrimSpace(strings.TrimPrefix(line, "event: "))
				continue
			}
			if eventName != "player" || !strings.HasPrefix(line, "data: ") {
				if line == "" {
					eventName = ""
				}
				continue
			}
			var payload map[string]any
			if err := json.Unmarshal([]byte(strings.TrimPrefix(line, "data: ")), &payload); err != nil {
				t.Fatalf("decode player event: %v", err)
			}
			return payload
		}
	}

	initial := readPlayerEvent()
	if _, ok := initial["queue"]; !ok {
		t.Fatalf("initial player event should include queue: %v", initial)
	}

	env.expectStatus(env.request(http.MethodPost, "/api/player/pause?omit_queue=1", nil), http.StatusOK)
	pauseEvent := readPlayerEvent()
	if _, ok := pauseEvent["queue"]; ok {
		t.Fatalf("pause event should omit unchanged queue: %v", pauseEvent)
	}
	if pauseEvent["playing"] != false {
		t.Fatalf("pause event playing = %v", pauseEvent["playing"])
	}

	playEventResp := env.request(http.MethodPost, "/api/player/play?omit_queue=1", map[string]any{
		"queue": []model.Track{beta, alpha},
		"index": 0,
	})
	env.expectStatus(playEventResp, http.StatusOK)
	changed := readPlayerEvent()
	if _, ok := changed["queue"]; !ok {
		t.Fatalf("queue change event should include queue: %v", changed)
	}
}
