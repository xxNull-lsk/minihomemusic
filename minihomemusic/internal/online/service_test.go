package online

import (
	"context"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"
)

func newTestService(t *testing.T) *Service {
	t.Helper()
	svc, err := New("")
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	return svc
}

func newSearchService(t *testing.T, handler http.HandlerFunc) (*Service, *httptest.Server) {
	t.Helper()
	ts := httptest.NewServer(handler)
	t.Cleanup(ts.Close)
	svc := newTestService(t)
	svc.searchURL = ts.URL + "/api/search/get"
	return svc, ts
}

func TestNewProxyValidation(t *testing.T) {
	if _, err := New(""); err != nil {
		t.Fatalf("New empty proxy: %v", err)
	}
	svc, err := New("http://127.0.0.1:7890")
	if err != nil {
		t.Fatalf("New valid proxy: %v", err)
	}
	if svc.searchURL == "" || svc.outerURL == "" || svc.cache == nil || svc.now == nil {
		t.Fatalf("service not initialized: %+v", svc)
	}
	for _, bad := range []string{"://bad", "localhost:7890", "http://"} {
		if _, err := New(bad); err == nil {
			t.Errorf("New(%q) expected error", bad)
		}
	}
}

func TestValidateSourceID(t *testing.T) {
	cases := []struct {
		source  string
		id      string
		wantErr bool
	}{
		{"", "123", false},
		{"netease", "123", false},
		{"netease", " 123 ", false},
		{"qq", "123", true},
		{"netease", "", true},
		{"netease", "12a", true},
		{"netease", "-1", true},
		{"netease", "../1", true},
	}
	for _, tc := range cases {
		err := validateSourceID(tc.source, tc.id)
		if tc.wantErr && err == nil {
			t.Errorf("validateSourceID(%q,%q) expected error", tc.source, tc.id)
		}
		if !tc.wantErr && err != nil {
			t.Errorf("validateSourceID(%q,%q) = %v", tc.source, tc.id, err)
		}
	}
}

func TestSearchParsesAndNormalisesResults(t *testing.T) {
	var mu sync.Mutex
	var gotQuery string
	var gotHeaders http.Header
	hits := 0
	response := `{
		"code": 200,
		"result": {"songCount": 42, "songs": [
			{
				"id": 1001,
				"name": " Song One ",
				"fee": 1,
				"artists": [
					{"name": " Artist A ", "img1v1Url": "http://img/a.jpg"},
					{"name": "   ", "img1v1Url": ""},
					{"name": "Artist B"}
				],
				"album": {"name": " Album X ", "picUrl": "http://pic/1.jpg"},
				"duration": 245000
			},
			{"id": 1001, "name": "Duplicate"},
			{"id": 0, "name": "No ID"},
			{"id": 1002, "name": "   "},
			{
				"id": 1003,
				"name": "Song Two",
				"artists": [{"name": "Solo", "img1v1Url": "http://artist/pic.jpg"}],
				"album": {"name": "", "picUrl": ""},
				"duration": 125500
			},
			{
				"id": 1004,
				"name": "Song Three",
				"artists": [],
				"album": {"name": "", "picUrl": "https://cover/3.jpg"},
				"duration": 0
			}
		]}
	}`
	svc, _ := newSearchService(t, func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api/search/get" {
			t.Errorf("unexpected path %q", r.URL.Path)
		}
		if r.Method != http.MethodGet {
			t.Errorf("unexpected method %q", r.Method)
		}
		mu.Lock()
		hits++
		gotQuery = r.URL.RawQuery
		gotHeaders = r.Header.Clone()
		mu.Unlock()
		w.Header().Set("Content-Type", "application/json")
		_, _ = io.WriteString(w, response)
	})

	tracks, err := svc.Search(context.Background(), "  周杰伦  ", 2)
	if err != nil {
		t.Fatalf("Search: %v", err)
	}
	if len(tracks) != 2 {
		t.Fatalf("Search returned %d tracks, want 2: %+v", len(tracks), tracks)
	}
	first := tracks[0]
	if first.ID != "online:netease:1001" || first.Type != "online" || first.Source != "netease" ||
		first.RemoteID != "1001" || first.Title != "Song One" || first.Artist != "Artist A / Artist B" ||
		first.Album != "Album X" || first.Duration != 245 || first.Cover != "https://pic/1.jpg" ||
		first.StreamURL != "/api/stream/online?source=netease&id=1001" {
		t.Fatalf("unexpected first track: %+v", first)
	}
	second := tracks[1]
	if second.RemoteID != "1003" || second.Title != "Song Two" || second.Artist != "Solo" ||
		second.Duration != 125.5 || second.Cover != "https://artist/pic.jpg" ||
		second.StreamURL != "/api/stream/online?source=netease&id=1003" {
		t.Fatalf("unexpected second track: %+v", second)
	}

	mu.Lock()
	q := gotQuery
	headers := gotHeaders
	count := hits
	mu.Unlock()
	if count != 1 {
		t.Fatalf("search request count = %d", count)
	}
	if !strings.Contains(q, "s=%E5%91%A8%E6%9D%B0%E4%BC%A6") {
		t.Fatalf("query missing trimmed search term: %q", q)
	}
	for _, part := range []string{"type=1", "offset=0", "limit=2"} {
		if !strings.Contains(q, part) {
			t.Errorf("query %q missing %q", q, part)
		}
	}
	if headers.Get("User-Agent") != userAgent {
		t.Errorf("UA = %q", headers.Get("User-Agent"))
	}
	if headers.Get("Referer") != "https://music.163.com/" {
		t.Errorf("Referer = %q", headers.Get("Referer"))
	}
	if !strings.Contains(headers.Get("Accept"), "application/json") {
		t.Errorf("Accept = %q", headers.Get("Accept"))
	}

	// Third song and limit handling.
	all, err := svc.Search(context.Background(), "x", 10)
	if err != nil || len(all) != 3 {
		t.Fatalf("Search all = %d, %v", len(all), err)
	}
	if all[2].RemoteID != "1004" || all[2].Artist != "" || all[2].Duration != 0 || all[2].Cover != "https://cover/3.jpg" {
		t.Fatalf("third track = %+v", all[2])
	}

	// Default and clamped limits.
	if _, err := svc.Search(context.Background(), "x", 0); err != nil {
		t.Fatal(err)
	}
	mu.Lock()
	if !strings.Contains(gotQuery, "limit=24") {
		t.Errorf("default limit missing: %q", gotQuery)
	}
	mu.Unlock()
	if _, err := svc.Search(context.Background(), "x", 500); err != nil {
		t.Fatal(err)
	}
	mu.Lock()
	if !strings.Contains(gotQuery, "limit=50") {
		t.Errorf("clamped limit missing: %q", gotQuery)
	}
	mu.Unlock()

	// SearchPage forwards the upstream offset and returns the total count.
	pageTracks, total, err := svc.SearchPage(context.Background(), "x", 3, 2)
	if err != nil {
		t.Fatalf("SearchPage: %v", err)
	}
	if len(pageTracks) != 2 || total != 42 {
		t.Fatalf("SearchPage = %d tracks, total %d", len(pageTracks), total)
	}
	mu.Lock()
	if !strings.Contains(gotQuery, "offset=3") || !strings.Contains(gotQuery, "limit=2") {
		t.Errorf("SearchPage query = %q, want offset=3 and limit=2", gotQuery)
	}
	mu.Unlock()

	// Empty query short-circuits without hitting the network.
	before := hits
	empty, err := svc.Search(context.Background(), "   ", 10)
	if err != nil || len(empty) != 0 || empty == nil {
		t.Fatalf("empty Search = %#v, %v", empty, err)
	}
	mu.Lock()
	if hits != before {
		t.Fatal("empty query performed an HTTP request")
	}
	mu.Unlock()
}

func TestSearchErrors(t *testing.T) {
	t.Run("http error", func(t *testing.T) {
		svc, _ := newSearchService(t, func(w http.ResponseWriter, r *http.Request) {
			http.Error(w, "nope", http.StatusInternalServerError)
		})
		if _, err := svc.Search(context.Background(), "q", 2); err == nil || !strings.Contains(err.Error(), "HTTP 500") {
			t.Fatalf("err = %v", err)
		}
	})
	t.Run("invalid json", func(t *testing.T) {
		svc, _ := newSearchService(t, func(w http.ResponseWriter, r *http.Request) {
			_, _ = io.WriteString(w, "not-json")
		})
		if _, err := svc.Search(context.Background(), "q", 2); err == nil || !strings.Contains(err.Error(), "解析在线搜索结果失败") {
			t.Fatalf("err = %v", err)
		}
	})
	t.Run("api error code", func(t *testing.T) {
		svc, _ := newSearchService(t, func(w http.ResponseWriter, r *http.Request) {
			_, _ = io.WriteString(w, `{"code":500}`)
		})
		if _, err := svc.Search(context.Background(), "q", 2); err == nil || !strings.Contains(err.Error(), "错误码 500") {
			t.Fatalf("err = %v", err)
		}
	})
	t.Run("empty result", func(t *testing.T) {
		svc, _ := newSearchService(t, func(w http.ResponseWriter, r *http.Request) {
			_, _ = io.WriteString(w, `{"code":200,"result":{"songs":[]}}`)
		})
		tracks, err := svc.Search(context.Background(), "q", 2)
		if err != nil || tracks == nil || len(tracks) != 0 {
			t.Fatalf("tracks = %#v, %v", tracks, err)
		}
	})
	t.Run("request error", func(t *testing.T) {
		svc := newTestService(t)
		svc.searchURL = "http://[::1"
		if _, err := svc.Search(context.Background(), "q", 2); err == nil {
			t.Fatal("expected request creation error")
		}
	})
}

func TestResolveHeadersCachingAndExpiry(t *testing.T) {
	var mu sync.Mutex
	songHits := 0
	var songHeaders http.Header
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/song":
			if r.URL.Query().Get("id") != "123.mp3" {
				t.Errorf("unexpected id query: %q", r.URL.RawQuery)
			}
			mu.Lock()
			songHits++
			songHeaders = r.Header.Clone()
			mu.Unlock()
			http.Redirect(w, r, "/media/123.mp3", http.StatusFound)
		case "/media/123.mp3":
			w.Header().Set("Content-Type", "audio/mpeg")
			w.WriteHeader(http.StatusPartialContent)
			_, _ = io.WriteString(w, "ID")
		default:
			http.NotFound(w, r)
		}
	}))
	defer ts.Close()

	svc := newTestService(t)
	svc.outerURL = ts.URL + "/song"
	now := time.Date(2026, 1, 2, 3, 4, 5, 0, time.UTC)
	svc.now = func() time.Time { return now }

	resolved, err := svc.Resolve(context.Background(), "", "123")
	if err != nil {
		t.Fatalf("Resolve: %v", err)
	}
	wantURL := ts.URL + "/media/123.mp3"
	if resolved != wantURL {
		t.Fatalf("Resolve = %q, want %q", resolved, wantURL)
	}
	mu.Lock()
	hits := songHits
	headers := songHeaders
	mu.Unlock()
	if hits != 1 {
		t.Fatalf("song hits = %d", hits)
	}
	if headers.Get("Range") != "bytes=0-1" || headers.Get("Accept") != "*/*" {
		t.Fatalf("probe headers = %v", headers)
	}
	if headers.Get("User-Agent") != userAgent || headers.Get("Referer") != "https://music.163.com/" {
		t.Fatalf("probe browser headers = %v", headers)
	}

	if cached, ok := svc.cachedURL("netease", "123"); !ok || cached != wantURL {
		t.Fatalf("cachedURL = %q, %v", cached, ok)
	}
	if again, err := svc.Resolve(context.Background(), "netease", "123"); err != nil || again != wantURL {
		t.Fatalf("cached Resolve = %q, %v", again, err)
	}
	mu.Lock()
	if songHits != 1 {
		t.Fatalf("cached resolve hit upstream again: %d", songHits)
	}
	mu.Unlock()

	// Expire the cache entry.
	now = now.Add(4*time.Minute + time.Second)
	if _, ok := svc.cachedURL("netease", "123"); ok {
		t.Fatal("cache entry did not expire")
	}
	if again, err := svc.Resolve(context.Background(), "netease", "123"); err != nil || again != wantURL {
		t.Fatalf("expired Resolve = %q, %v", again, err)
	}
	mu.Lock()
	if songHits != 2 {
		t.Fatalf("expired resolve hits = %d, want 2", songHits)
	}
	mu.Unlock()
}

func TestResolveErrorsAndContentTypes(t *testing.T) {
	newOuter := func(t *testing.T, handler http.HandlerFunc) *Service {
		t.Helper()
		ts := httptest.NewServer(handler)
		t.Cleanup(ts.Close)
		svc := newTestService(t)
		svc.outerURL = ts.URL + "/outer"
		return svc
	}

	t.Run("validation", func(t *testing.T) {
		requests := 0
		svc := newOuter(t, func(w http.ResponseWriter, r *http.Request) {
			requests++
			w.Header().Set("Content-Type", "audio/mpeg")
		})
		if _, err := svc.Resolve(context.Background(), "qq", "1"); err == nil || !strings.Contains(err.Error(), "不支持的在线音源") {
			t.Fatalf("unsupported source err = %v", err)
		}
		if _, err := svc.Resolve(context.Background(), "netease", "abc"); err == nil || !strings.Contains(err.Error(), "无效的歌曲 ID") {
			t.Fatalf("invalid id err = %v", err)
		}
		if requests != 0 {
			t.Fatalf("validation failures hit upstream %d times", requests)
		}
	})

	t.Run("unplayable responses", func(t *testing.T) {
		cases := []struct {
			name        string
			status      int
			contentType string
		}{
			{"404", http.StatusNotFound, "audio/mpeg"},
			{"403", http.StatusForbidden, "audio/mpeg"},
			{"html", http.StatusOK, "text/html; charset=utf-8"},
			{"json", http.StatusOK, "application/json"},
			{"plain", http.StatusOK, "text/plain"},
		}
		for _, tc := range cases {
			t.Run(tc.name, func(t *testing.T) {
				svc := newOuter(t, func(w http.ResponseWriter, r *http.Request) {
					w.Header().Set("Content-Type", tc.contentType)
					w.WriteHeader(tc.status)
					_, _ = io.WriteString(w, "body")
				})
				_, err := svc.Resolve(context.Background(), "netease", "42")
				if err == nil {
					t.Fatal("expected unplayable error")
				}
				if !errors.Is(err, ErrUnplayable) {
					t.Fatalf("err %v does not wrap ErrUnplayable", err)
				}
			})
		}
	})

	t.Run("allowed content types and final URL", func(t *testing.T) {
		for _, contentType := range []string{"audio/mpeg", "audio/flac", "video/mp4", "application/octet-stream"} {
			t.Run(contentType, func(t *testing.T) {
				var requestedPath, requestedRawQuery string
				svc := newOuter(t, func(w http.ResponseWriter, r *http.Request) {
					requestedPath = r.URL.Path
					requestedRawQuery = r.URL.RawQuery
					w.Header().Set("Content-Type", contentType)
					w.WriteHeader(http.StatusOK)
					_, _ = io.WriteString(w, "audio")
				})
				url, err := svc.Resolve(context.Background(), "netease", "77")
				if err != nil {
					t.Fatalf("Resolve: %v", err)
				}
				if !strings.HasSuffix(url, "/outer?id=77.mp3") {
					t.Fatalf("resolved URL = %q", url)
				}
				if requestedPath != "/outer" || requestedRawQuery != "id=77.mp3" {
					t.Fatalf("upstream request = %s?%s", requestedPath, requestedRawQuery)
				}
			})
		}
	})

	t.Run("context cancellation", func(t *testing.T) {
		svc := newOuter(t, func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Content-Type", "audio/mpeg")
			_, _ = io.WriteString(w, "audio")
		})
		ctx, cancel := context.WithCancel(context.Background())
		cancel()
		_, err := svc.Resolve(ctx, "netease", "5")
		if err == nil || !errors.Is(err, context.Canceled) {
			t.Fatalf("canceled Resolve err = %v", err)
		}
	})
}

func TestStreamProxyRangeAndHeaders(t *testing.T) {
	var mu sync.Mutex
	resolveRequests := 0
	streamRequests := 0
	var lastUpstream http.Header
	var lastUpstreamMethod string
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/song" || r.URL.Query().Get("id") != "456.mp3" {
			http.NotFound(w, r)
			return
		}
		mu.Lock()
		lastUpstream = r.Header.Clone()
		lastUpstreamMethod = r.Method
		mu.Unlock()
		rangeHeader := r.Header.Get("Range")
		if r.Method == http.MethodHead {
			w.Header().Set("Content-Type", "audio/mpeg")
			w.Header().Set("Content-Length", "10")
			w.Header().Set("Accept-Ranges", "bytes")
			w.WriteHeader(http.StatusOK)
			return
		}
		if rangeHeader == "bytes=0-1" {
			mu.Lock()
			resolveRequests++
			mu.Unlock()
			w.Header().Set("Content-Type", "audio/mpeg")
			w.WriteHeader(http.StatusPartialContent)
			_, _ = io.WriteString(w, "AB")
			return
		}
		mu.Lock()
		streamRequests++
		mu.Unlock()
		if rangeHeader == "bytes=2-5" {
			w.Header().Set("Content-Type", "audio/mpeg")
			w.Header().Set("Content-Length", "4")
			w.Header().Set("Content-Range", "bytes 2-5/10")
			w.Header().Set("Accept-Ranges", "bytes")
			w.Header().Set("Last-Modified", "Wed, 21 Oct 2015 07:28:00 GMT")
			w.Header().Set("ETag", `"song-etag"`)
			w.WriteHeader(http.StatusPartialContent)
			_, _ = io.WriteString(w, "CDEF")
			return
		}
		w.Header().Set("Content-Type", "audio/mpeg")
		w.Header().Set("Content-Length", "10")
		w.Header().Set("Accept-Ranges", "bytes")
		w.WriteHeader(http.StatusOK)
		_, _ = io.WriteString(w, "0123456789")
	}))
	defer ts.Close()

	svc := newTestService(t)
	svc.outerURL = ts.URL + "/song"

	// Range request is forwarded and the 206 response is proxied verbatim.
	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodGet, "/api/stream/online?source=netease&id=456", nil)
	req.Header.Set("Range", "bytes=2-5")
	svc.Stream(rec, req, "netease", "456")
	resp := rec.Result()
	body, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != http.StatusPartialContent {
		t.Fatalf("status = %d, body=%s", resp.StatusCode, body)
	}
	if string(body) != "CDEF" {
		t.Fatalf("body = %q", body)
	}
	expectedHeaders := map[string]string{
		"Content-Type":   "audio/mpeg",
		"Content-Length": "4",
		"Content-Range":  "bytes 2-5/10",
		"Accept-Ranges":  "bytes",
		"Last-Modified":  "Wed, 21 Oct 2015 07:28:00 GMT",
		"ETag":           `"song-etag"`,
		"Cache-Control":  "private, max-age=0",
	}
	for name, want := range expectedHeaders {
		if got := resp.Header.Get(name); got != want {
			t.Errorf("header %s = %q, want %q", name, got, want)
		}
	}
	mu.Lock()
	if resolveRequests != 1 || streamRequests != 1 {
		t.Fatalf("requests resolve=%d stream=%d", resolveRequests, streamRequests)
	}
	upstream := lastUpstream
	method := lastUpstreamMethod
	mu.Unlock()
	if method != http.MethodGet {
		t.Errorf("upstream method = %q", method)
	}
	if upstream.Get("Range") != "bytes=2-5" || upstream.Get("Accept-Encoding") != "identity" ||
		upstream.Get("Accept") != "*/*" || upstream.Get("User-Agent") != userAgent ||
		upstream.Get("Referer") != "https://music.163.com/" {
		t.Errorf("upstream headers = %v", upstream)
	}

	// Second request reuses the cached resolve URL.
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodGet, "/api/stream/online?source=netease&id=456", nil)
	svc.Stream(rec, req, "netease", "456")
	resp = rec.Result()
	body, _ = io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK || string(body) != "0123456789" {
		t.Fatalf("full stream status=%d body=%q", resp.StatusCode, body)
	}
	mu.Lock()
	if resolveRequests != 1 || streamRequests != 2 {
		t.Fatalf("cached requests resolve=%d stream=%d", resolveRequests, streamRequests)
	}
	mu.Unlock()

	// HEAD does not copy a body.
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodHead, "/api/stream/online?source=netease&id=456", nil)
	svc.Stream(rec, req, "netease", "456")
	resp = rec.Result()
	body, _ = io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK || len(body) != 0 {
		t.Fatalf("HEAD status=%d body=%q", resp.StatusCode, body)
	}
	if resp.Header.Get("Content-Length") != "10" {
		t.Fatalf("HEAD content-length = %q", resp.Header.Get("Content-Length"))
	}
	mu.Lock()
	if lastUpstreamMethod != http.MethodHead {
		t.Fatalf("upstream HEAD method = %q", lastUpstreamMethod)
	}
	mu.Unlock()
}

func TestStreamRetriesAfterForbidden(t *testing.T) {
	var mu sync.Mutex
	resolveRequests := 0
	streamRequests := 0
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Range") == "bytes=0-1" {
			mu.Lock()
			resolveRequests++
			mu.Unlock()
			w.Header().Set("Content-Type", "audio/mpeg")
			_, _ = io.WriteString(w, "OK")
			return
		}
		mu.Lock()
		streamRequests++
		attempt := streamRequests
		mu.Unlock()
		if attempt == 1 {
			w.Header().Set("Content-Type", "text/plain")
			w.WriteHeader(http.StatusForbidden)
			_, _ = io.WriteString(w, "expired url")
			return
		}
		w.Header().Set("Content-Type", "audio/mpeg")
		w.WriteHeader(http.StatusOK)
		_, _ = io.WriteString(w, "recovered-audio")
	}))
	defer ts.Close()

	svc := newTestService(t)
	svc.outerURL = ts.URL + "/outer"
	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodGet, "/api/stream/online?source=netease&id=9", nil)
	svc.Stream(rec, req, "netease", "9")
	resp := rec.Result()
	body, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK || string(body) != "recovered-audio" {
		t.Fatalf("retry status=%d body=%q", resp.StatusCode, body)
	}
	mu.Lock()
	if resolveRequests != 2 || streamRequests != 2 {
		t.Fatalf("retry counts resolve=%d stream=%d, want 2/2", resolveRequests, streamRequests)
	}
	if _, ok := svc.cachedURL("netease", "9"); !ok {
		t.Fatal("resolve cache was not refreshed after retry")
	}
	mu.Unlock()
}

func TestStreamErrors(t *testing.T) {
	t.Run("invalid parameters", func(t *testing.T) {
		svc := newTestService(t)
		cases := []struct {
			source string
			id     string
		}{
			{"netease", "abc"},
			{"netease", ""},
			{"qq", "123"},
		}
		for _, tc := range cases {
			rec := httptest.NewRecorder()
			req := httptest.NewRequest(http.MethodGet, "/api/stream/online", nil)
			svc.Stream(rec, req, tc.source, tc.id)
			if rec.Code != http.StatusBadRequest {
				t.Errorf("Stream(%q,%q) status = %d, want 400", tc.source, tc.id, rec.Code)
			}
		}
	})

	t.Run("unplayable maps to 404", func(t *testing.T) {
		ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Content-Type", "text/html")
			_, _ = io.WriteString(w, "<html>blocked</html>")
		}))
		defer ts.Close()
		svc := newTestService(t)
		svc.outerURL = ts.URL + "/outer"
		rec := httptest.NewRecorder()
		req := httptest.NewRequest(http.MethodGet, "/api/stream/online?source=netease&id=5", nil)
		svc.Stream(rec, req, "netease", "5")
		if rec.Code != http.StatusNotFound {
			t.Fatalf("status = %d, body=%s", rec.Code, rec.Body.String())
		}
		if !strings.Contains(rec.Body.String(), ErrUnplayable.Error()) {
			t.Fatalf("body = %q", rec.Body.String())
		}
	})

	t.Run("network failure maps to 502", func(t *testing.T) {
		svc := newTestService(t)
		// Reserved closed port on loopback; ProxyFromEnvironment bypasses loopback.
		svc.outerURL = "http://127.0.0.1:1/outer"
		rec := httptest.NewRecorder()
		req := httptest.NewRequest(http.MethodGet, "/api/stream/online?source=netease&id=5", nil)
		svc.Stream(rec, req, "netease", "5")
		if rec.Code != http.StatusBadGateway {
			t.Fatalf("status = %d, body=%s", rec.Code, rec.Body.String())
		}
	})
}
