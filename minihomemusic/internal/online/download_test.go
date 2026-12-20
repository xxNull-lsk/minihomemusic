package online

import (
	"context"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
)

func TestDownloadTrackSavesFileAndReusesExisting(t *testing.T) {
	payload := []byte("ID3-fake-mp3-audio-content")
	var mu sync.Mutex
	requests := 0
	var downloadHeaders http.Header
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/song" {
			http.NotFound(w, r)
			return
		}
		if r.URL.Query().Get("id") != "123.mp3" {
			t.Errorf("unexpected id query: %q", r.URL.RawQuery)
		}
		mu.Lock()
		requests++
		if r.Header.Get("Range") == "" {
			downloadHeaders = r.Header.Clone()
		}
		mu.Unlock()
		w.Header().Set("Content-Type", "audio/mpeg")
		_, _ = w.Write(payload)
	}))
	defer ts.Close()

	svc := newTestService(t)
	svc.outerURL = ts.URL + "/song"
	dir := t.TempDir()
	path, err := svc.DownloadTrack(context.Background(), "netease", "123", dir, "Artist - Title")
	if err != nil {
		t.Fatalf("DownloadTrack: %v", err)
	}
	wantPath := filepath.Join(dir, "Artist - Title.mp3")
	if path != wantPath {
		t.Fatalf("path = %q, want %q", path, wantPath)
	}
	saved, err := os.ReadFile(path)
	if err != nil {
		t.Fatalf("read saved: %v", err)
	}
	if string(saved) != string(payload) {
		t.Fatalf("saved = %q, want %q", saved, payload)
	}
	info, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	if info.Mode().Perm() != 0o644 {
		t.Fatalf("mode = %v, want 0644", info.Mode().Perm())
	}
	mu.Lock()
	before := requests
	headers := downloadHeaders
	mu.Unlock()
	if headers.Get("Range") != "" {
		t.Errorf("download request should not send Range: %v", headers)
	}
	if headers.Get("User-Agent") != userAgent || headers.Get("Referer") != "https://music.163.com/" || headers.Get("Accept-Encoding") != "identity" {
		t.Errorf("download headers = %v", headers)
	}

	// Calling again reuses the complete file without hitting upstream.
	again, err := svc.DownloadTrack(context.Background(), "netease", "123", dir, "Artist - Title")
	if err != nil || again != path {
		t.Fatalf("reused DownloadTrack = %q, %v", again, err)
	}
	mu.Lock()
	if requests != before {
		t.Fatalf("reuse performed extra requests: %d -> %d", before, requests)
	}
	mu.Unlock()
}

func TestDownloadTrackValidatesInputs(t *testing.T) {
	svc := newTestService(t)
	dir := t.TempDir()
	cases := []struct {
		name     string
		source   string
		id       string
		dir      string
		baseName string
		want     string
	}{
		{"source", "qq", "1", dir, "x", "不支持的在线音源"},
		{"id", "netease", "abc", dir, "x", "无效的歌曲 ID"},
		{"dir", "netease", "1", "  ", "x", "缺少下载目录"},
		{"base path", "netease", "1", dir, "../escape", "无效的下载文件名"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			_, err := svc.DownloadTrack(context.Background(), tc.source, tc.id, tc.dir, tc.baseName)
			if err == nil || !strings.Contains(err.Error(), tc.want) {
				t.Fatalf("err = %v, want contains %q", err, tc.want)
			}
		})
	}
}

func TestDownloadTrackErrorsAndCancellation(t *testing.T) {
	t.Run("html response is unplayable", func(t *testing.T) {
		ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Content-Type", "text/html; charset=utf-8")
			_, _ = io.WriteString(w, "<html>copyright</html>")
		}))
		defer ts.Close()
		svc := newTestService(t)
		svc.outerURL = ts.URL + "/song"
		_, err := svc.DownloadTrack(context.Background(), "netease", "9", t.TempDir(), "x")
		if !errors.Is(err, ErrUnplayable) {
			t.Fatalf("err = %v, want ErrUnplayable", err)
		}
	})

	t.Run("cancelled context", func(t *testing.T) {
		ctx, cancel := context.WithCancel(context.Background())
		cancel()
		svc := newTestService(t)
		_, err := svc.DownloadTrack(ctx, "netease", "9", t.TempDir(), "x")
		if !errors.Is(err, context.Canceled) {
			t.Fatalf("err = %v, want context.Canceled", err)
		}
	})

	t.Run("flac extension from content type", func(t *testing.T) {
		ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Content-Type", "audio/flac")
			_, _ = io.WriteString(w, "FLACDATA")
		}))
		defer ts.Close()
		svc := newTestService(t)
		svc.outerURL = ts.URL + "/song"
		path, err := svc.DownloadTrack(context.Background(), "netease", "9", t.TempDir(), "Song")
		if err != nil {
			t.Fatalf("DownloadTrack: %v", err)
		}
		if filepath.Ext(path) != ".flac" {
			t.Fatalf("path = %q, want .flac", path)
		}
	})
}
