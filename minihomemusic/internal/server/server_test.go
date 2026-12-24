package server

import (
	"bufio"
	"bytes"
	"context"
	"encoding/binary"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"reflect"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"minihomemusic/internal/auth"
	"minihomemusic/internal/config"
	"minihomemusic/internal/model"
	"minihomemusic/internal/player"
)

var (
	testWebHashOnce sync.Once
	testWebHash     string
	testWebHashErr  error
)

func testWebPasswordHash(t *testing.T) string {
	t.Helper()
	testWebHashOnce.Do(func() {
		testWebHash, testWebHashErr = auth.HashPassword("test-password-123")
	})
	if testWebHashErr != nil {
		t.Fatalf("hash test password: %v", testWebHashErr)
	}
	return testWebHash
}

type testEnv struct {
	t            *testing.T
	dir          string
	cfgPath      string
	musicDir     string
	store        *config.Store
	srv          *Server
	ts           *httptest.Server
	sessionToken string
	csrfToken    string
}

func newTestEnv(t *testing.T) *testEnv {
	t.Helper()
	allowTempMusicDirs(t)
	dir := t.TempDir()
	cfgPath := filepath.Join(dir, "conf", "setting.json")
	store, err := config.Load(cfgPath)
	if err != nil {
		t.Fatalf("config.Load: %v", err)
	}
	musicDir := filepath.Join(dir, "music")
	if _, err := store.Update(func(c *config.Config) error {
		c.MusicPath = musicDir
		c.WebUsername = "admin"
		c.WebPasswordHash = testWebPasswordHash(t)
		return nil
	}); err != nil {
		t.Fatalf("update config: %v", err)
	}
	logger := slog.New(slog.NewTextHandler(io.Discard, nil))
	srv, err := New(store, "test-version", logger)
	if err != nil {
		t.Fatalf("server.New: %v", err)
	}
	ts := httptest.NewServer(srv.Handler())
	t.Cleanup(ts.Close)
	token, sess, err := srv.sessions.Create("admin", "127.0.0.1", "test-agent")
	if err != nil {
		t.Fatalf("create test session: %v", err)
	}
	return &testEnv{
		t:            t,
		dir:          dir,
		cfgPath:      store.Path(),
		musicDir:     musicDir,
		store:        store,
		srv:          srv,
		ts:           ts,
		sessionToken: token,
		csrfToken:    sess.CSRF,
	}
}

func writeWAV(t *testing.T, path string, sampleRate, dataBytes int) int {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	var data []byte
	data = append(data, "RIFF"...)
	data = binary.LittleEndian.AppendUint32(data, uint32(36+dataBytes))
	data = append(data, "WAVE"...)
	data = append(data, "fmt "...)
	data = binary.LittleEndian.AppendUint32(data, 16)
	data = binary.LittleEndian.AppendUint16(data, 1)
	data = binary.LittleEndian.AppendUint16(data, 1)
	data = binary.LittleEndian.AppendUint32(data, uint32(sampleRate))
	data = binary.LittleEndian.AppendUint32(data, uint32(sampleRate))
	data = binary.LittleEndian.AppendUint16(data, 1)
	data = binary.LittleEndian.AppendUint16(data, 8)
	data = append(data, "data"...)
	data = binary.LittleEndian.AppendUint32(data, uint32(dataBytes))
	data = append(data, make([]byte, dataBytes)...)
	if err := os.WriteFile(path, data, 0o644); err != nil {
		t.Fatal(err)
	}
	return len(data)
}

func (e *testEnv) scan() {
	e.t.Helper()
	if err := e.srv.getLibrary().Scan(context.Background()); err != nil {
		e.t.Fatalf("library scan: %v", err)
	}
}

func (e *testEnv) scanFixtures() (alpha model.Track, beta model.Track) {
	e.t.Helper()
	writeWAV(e.t, filepath.Join(e.musicDir, "Artist - Alpha.wav"), 8000, 8000)
	writeWAV(e.t, filepath.Join(e.musicDir, "Album", "03. Beta.wav"), 8000, 4000)
	writeWAV(e.t, filepath.Join(e.musicDir, "tmp", "Skip.wav"), 8000, 800)
	e.scan()
	resp := e.tracks("")
	for _, tr := range resp.Tracks {
		switch tr.Filename {
		case "Artist - Alpha.wav":
			alpha = tr
		case "03. Beta.wav":
			beta = tr
		}
	}
	if alpha.ID == "" || beta.ID == "" {
		e.t.Fatalf("fixture tracks not found: %+v", resp.Tracks)
	}
	return alpha, beta
}

type apiResponse struct {
	Status  int
	Header  http.Header
	Body    []byte
	Cookies []*http.Cookie
}

type requestOptions struct {
	headers map[string]string
	noAuth  bool
	noCSRF  bool
	cookie  *http.Cookie
	xff     string
}

func (e *testEnv) request(method, path string, body any) apiResponse {
	e.t.Helper()
	return e.doRequest(method, path, body, requestOptions{})
}

func (e *testEnv) authorizeRequest(req *http.Request) {
	e.t.Helper()
	if e.sessionToken != "" {
		req.AddCookie(&http.Cookie{Name: sessionCookieName, Value: e.sessionToken})
	}
	if isUnsafeMethod(req.Method) && e.csrfToken != "" {
		req.Header.Set(csrfHeaderName, e.csrfToken)
	}
}

func (e *testEnv) doRequest(method, path string, body any, opts requestOptions) apiResponse {
	e.t.Helper()
	var reader io.Reader
	if body != nil {
		switch value := body.(type) {
		case string:
			reader = strings.NewReader(value)
		default:
			data, err := json.Marshal(body)
			if err != nil {
				e.t.Fatalf("marshal request body: %v", err)
			}
			reader = bytes.NewReader(data)
		}
	}
	req, err := http.NewRequest(method, e.ts.URL+path, reader)
	if err != nil {
		e.t.Fatalf("new request: %v", err)
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	for key, value := range opts.headers {
		req.Header.Set(key, value)
	}
	if opts.xff != "" {
		req.Header.Set("X-Forwarded-For", opts.xff)
	}
	if !opts.noAuth {
		if opts.cookie != nil {
			req.AddCookie(opts.cookie)
		} else if e.sessionToken != "" {
			req.AddCookie(&http.Cookie{Name: sessionCookieName, Value: e.sessionToken})
		}
	}
	if !opts.noCSRF && isUnsafeMethod(method) && e.csrfToken != "" {
		req.Header.Set(csrfHeaderName, e.csrfToken)
	}
	resp, err := e.ts.Client().Do(req)
	if err != nil {
		e.t.Fatalf("%s %s: %v", method, path, err)
	}
	defer resp.Body.Close()
	data, err := io.ReadAll(resp.Body)
	if err != nil {
		e.t.Fatalf("read response: %v", err)
	}
	return apiResponse{Status: resp.StatusCode, Header: resp.Header.Clone(), Body: data, Cookies: resp.Cookies()}
}

func (e *testEnv) expectStatus(resp apiResponse, want int) {
	e.t.Helper()
	if resp.Status != want {
		e.t.Fatalf("status = %d, want %d; body=%s", resp.Status, want, resp.Body)
	}
}

func assertSpeakerStreamURL(t *testing.T, srv *Server, got, base, streamPath string) {
	t.Helper()
	want := base + streamPath
	gotURL, err := url.Parse(got)
	if err != nil {
		t.Fatalf("parse speaker URL %q: %v", got, err)
	}
	wantURL, err := url.Parse(want)
	if err != nil {
		t.Fatalf("parse expected URL %q: %v", want, err)
	}
	wantPath := wantURL.Path
	if strings.HasPrefix(wantPath, webStreamPrefix) {
		wantPath = speakerStreamPrefix + strings.TrimPrefix(wantPath, webStreamPrefix)
	}
	values := gotURL.Query()
	if values.Get("st") == "" {
		t.Fatalf("speaker URL %q has no signed token", got)
	}
	values.Del("st")
	if gotURL.Scheme != wantURL.Scheme || gotURL.Host != wantURL.Host ||
		gotURL.Path != wantPath || values.Encode() != wantURL.Query().Encode() {
		t.Fatalf("speaker URL = %q, want base+path %q with signed token", got, base+wantPath)
	}
	req := httptest.NewRequest(http.MethodGet, got, nil)
	if !srv.validStreamToken(req) {
		t.Fatalf("speaker URL token is not valid: %q", got)
	}
}

func decodeBody[T any](t *testing.T, resp apiResponse) T {
	t.Helper()
	var out T
	if err := json.Unmarshal(resp.Body, &out); err != nil {
		t.Fatalf("decode response %q: %v", string(resp.Body), err)
	}
	return out
}

func decodeMap(t *testing.T, resp apiResponse) map[string]any {
	t.Helper()
	return decodeBody[map[string]any](t, resp)
}

type tracksResponse struct {
	Playlist string        `json:"playlist"`
	Query    string        `json:"query"`
	Total    int           `json:"total"`
	Tracks   []model.Track `json:"tracks"`
}

func (e *testEnv) tracks(query string) tracksResponse {
	e.t.Helper()
	path := "/api/library/tracks"
	if query != "" {
		path += "?" + query
	}
	resp := e.request(http.MethodGet, path, nil)
	e.expectStatus(resp, http.StatusOK)
	return decodeBody[tracksResponse](e.t, resp)
}

type settingsResponse struct {
	Settings settingsDTO   `json:"settings"`
	System   systemInfoDTO `json:"system"`
}

type bootstrapResponse struct {
	Version      string         `json:"version"`
	Settings     settingsDTO    `json:"settings"`
	System       systemInfoDTO  `json:"system"`
	Devices      devicesPayload `json:"devices"`
	Library      libraryEvent   `json:"library"`
	Favorites    []model.Track  `json:"favorites"`
	Player       player.State   `json:"player"`
	Capabilities struct {
		OnlineSources []string `json:"online_sources"`
	} `json:"capabilities"`
}

func TestStaticHealthBootstrapAndSystem(t *testing.T) {
	env := newTestEnv(t)
	env.scanFixtures()

	health := env.request(http.MethodGet, "/api/health", nil)
	env.expectStatus(health, http.StatusOK)
	if health.Header.Get("X-Content-Type-Options") != "nosniff" {
		t.Fatalf("missing nosniff header: %v", health.Header)
	}
	if health.Header.Get("Cache-Control") != "no-store" {
		t.Fatalf("api Cache-Control = %q", health.Header.Get("Cache-Control"))
	}
	hmap := decodeMap(t, health)
	if hmap["status"] != "ok" || hmap["version"] != "test-version" {
		t.Fatalf("health body = %v", hmap)
	}

	systemResp := env.request(http.MethodGet, "/api/system/info", nil)
	env.expectStatus(systemResp, http.StatusOK)
	system := decodeBody[systemInfoDTO](t, systemResp)
	if system.Version != "test-version" || system.Port != config.DefaultPort ||
		system.Bind != config.DefaultBind || system.ConfigPath != env.cfgPath ||
		system.MusicPath != env.musicDir || system.StartedAt.IsZero() || system.UptimeSeconds < 0 {
		t.Fatalf("system info = %+v", system)
	}
	if system.LANURLs == nil {
		t.Fatal("LANURLs should be an array")
	}

	bootResp := env.request(http.MethodGet, "/api/bootstrap", nil)
	env.expectStatus(bootResp, http.StatusOK)
	boot := decodeBody[bootstrapResponse](t, bootResp)
	if boot.Version != "test-version" {
		t.Fatalf("bootstrap version = %q", boot.Version)
	}
	if boot.Settings.MusicPath != env.musicDir || boot.Settings.PasswordSet || boot.Settings.CookieSet ||
		boot.Settings.OnlineSource != "netease" || boot.Settings.ExcludeDirs == nil {
		t.Fatalf("bootstrap settings = %+v", boot.Settings)
	}
	if boot.System.ConfigPath != env.cfgPath || boot.System.MusicPath != env.musicDir {
		t.Fatalf("bootstrap system = %+v", boot.System)
	}
	if boot.Devices.Devices == nil || len(boot.Devices.Devices) != 0 || boot.Devices.SelectedDID != "" {
		t.Fatalf("bootstrap devices = %+v", boot.Devices)
	}
	if boot.Library.Status.Tracks != 2 || boot.Library.Status.Scanning || boot.Library.Status.LastScan.IsZero() {
		t.Fatalf("bootstrap library status = %+v", boot.Library.Status)
	}
	if len(boot.Library.Playlists) < 3 {
		t.Fatalf("bootstrap playlists = %+v", boot.Library.Playlists)
	}
	if boot.Favorites == nil || len(boot.Favorites) != 0 {
		t.Fatalf("bootstrap favorites = %#v", boot.Favorites)
	}
	if boot.Player.Target != player.TargetSpeaker || boot.Player.Mode != player.ModeSequence ||
		boot.Player.Volume != 70 || boot.Player.Playing || boot.Player.Track != nil || boot.Player.Queue == nil {
		t.Fatalf("bootstrap player = %+v", boot.Player)
	}
	if !reflect.DeepEqual(boot.Capabilities.OnlineSources, []string{"netease"}) {
		t.Fatalf("capabilities = %+v", boot.Capabilities)
	}

	settingsResp := env.request(http.MethodGet, "/api/settings", nil)
	env.expectStatus(settingsResp, http.StatusOK)
	settingsEnv := decodeBody[settingsResponse](t, settingsResp)
	if settingsEnv.Settings.MusicPath != env.musicDir || settingsEnv.Settings.Port != config.DefaultPort ||
		settingsEnv.System.ConfigPath != env.cfgPath {
		t.Fatalf("settings envelope = %+v", settingsEnv)
	}

	// Static frontend fallback and API 404s.
	index := env.request(http.MethodGet, "/", nil)
	env.expectStatus(index, http.StatusOK)
	if !strings.Contains(string(index.Body), "MiniHomeMusic") || !strings.Contains(string(index.Body), "<div id=\"root\">") {
		t.Fatalf("index body = %q", index.Body)
	}
	if ct := index.Header.Get("Content-Type"); !strings.HasPrefix(ct, "text/html") {
		t.Fatalf("index content type = %q", ct)
	}
	if index.Header.Get("Cache-Control") != "no-cache" {
		t.Fatalf("index cache-control = %q", index.Header.Get("Cache-Control"))
	}
	spa := env.request(http.MethodGet, "/some/client/route", nil)
	env.expectStatus(spa, http.StatusOK)
	if !strings.Contains(string(spa.Body), "<div id=\"root\">") {
		t.Fatalf("spa body = %q", spa.Body)
	}
	missingAsset := env.request(http.MethodGet, "/assets/missing.js", nil)
	env.expectStatus(missingAsset, http.StatusNotFound)
	apiMissing := env.request(http.MethodGet, "/api/unknown", nil)
	env.expectStatus(apiMissing, http.StatusNotFound)
	if !strings.Contains(string(apiMissing.Body), "接口不存在") {
		t.Fatalf("api 404 body = %q", apiMissing.Body)
	}
	postRoot := env.request(http.MethodPost, "/", nil)
	env.expectStatus(postRoot, http.StatusMethodNotAllowed)
}

func TestLibraryTracksStreamLyricsCoverAndRefresh(t *testing.T) {
	env := newTestEnv(t)
	alpha, beta := env.scanFixtures()
	sidecar := filepath.Join(env.musicDir, "Artist - Alpha.lrc")
	if err := os.WriteFile(sidecar, []byte("\n[00:00.00] Hello\n[00:01.00] World\n\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	alphaFileSize := 44 + 8000

	// Playlists.
	plResp := env.request(http.MethodGet, "/api/library/playlists", nil)
	env.expectStatus(plResp, http.StatusOK)
	playlists := decodeBody[struct {
		Playlists []model.Playlist `json:"playlists"`
	}](t, plResp)
	if len(playlists.Playlists) < 4 {
		t.Fatalf("playlists = %+v", playlists.Playlists)
	}
	var folderID string
	for _, pl := range playlists.Playlists {
		if pl.Kind == "folder" && pl.Name == "Album" {
			folderID = pl.ID
			if pl.Count != 1 {
				t.Fatalf("folder playlist = %+v", pl)
			}
		}
	}
	if folderID == "" || !strings.HasPrefix(folderID, "folder:") {
		t.Fatalf("folder playlist missing: %+v", playlists.Playlists)
	}

	// Status.
	statusResp := env.request(http.MethodGet, "/api/library/status", nil)
	env.expectStatus(statusResp, http.StatusOK)
	statusEvent := decodeBody[libraryEvent](t, statusResp)
	if statusEvent.Status.Tracks != 2 || statusEvent.Status.Scanning || statusEvent.Status.LastScan.IsZero() {
		t.Fatalf("library status = %+v", statusEvent.Status)
	}

	// Tracks listing.
	all := env.tracks("")
	if all.Total != 2 || all.Playlist != "all" || len(all.Tracks) != 2 {
		t.Fatalf("all tracks = %+v", all)
	}
	var foundAlpha model.Track
	for _, tr := range all.Tracks {
		if tr.ID == alpha.ID {
			foundAlpha = tr
		}
		if tr.Type != "local" || tr.StreamURL == "" || !strings.HasPrefix(tr.StreamURL, "/api/stream/local?id=") {
			t.Fatalf("unexpected track fields: %+v", tr)
		}
	}
	if foundAlpha.ID == "" || foundAlpha.Title != "Alpha" || foundAlpha.Artist != "Artist" ||
		foundAlpha.Duration < 0.99 || foundAlpha.Duration > 1.01 {
		t.Fatalf("alpha track = %+v", foundAlpha)
	}
	if beta.Title != "Beta" || beta.PlaylistName != "Album" || beta.PlaylistID != folderID {
		t.Fatalf("beta track = %+v", beta)
	}

	// Query filters and playlist filters.
	if got := env.tracks("q=alpha"); got.Total != 1 || got.Tracks[0].ID != alpha.ID {
		t.Fatalf("q=alpha = %+v", got)
	}
	if got := env.tracks("q=album+beta"); got.Total != 1 || got.Tracks[0].ID != beta.ID {
		t.Fatalf("q=album beta = %+v", got)
	}
	if got := env.tracks("q=nothing-matches"); got.Total != 0 || got.Tracks == nil || len(got.Tracks) != 0 {
		t.Fatalf("empty query result = %#v", got)
	}
	if got := env.tracks("id=" + url.QueryEscape(folderID)); got.Total != 1 || got.Tracks[0].ID != beta.ID {
		t.Fatalf("folder tracks = %+v", got)
	}
	if got := env.tracks("playlist=favorites"); got.Total != 0 {
		t.Fatalf("favorites tracks = %+v", got)
	}

	// Lyrics sidecar and missing IDs.
	lyricsResp := env.request(http.MethodGet, "/api/library/lyrics?id="+url.QueryEscape(alpha.ID), nil)
	env.expectStatus(lyricsResp, http.StatusOK)
	if got := decodeBody[struct {
		Lyrics string `json:"lyrics"`
	}](t, lyricsResp).Lyrics; got != "[00:00.00] Hello\n[00:01.00] World" {
		t.Fatalf("lyrics = %q", got)
	}
	noLyricsResp := env.request(http.MethodGet, "/api/library/lyrics?id="+url.QueryEscape(beta.ID), nil)
	env.expectStatus(noLyricsResp, http.StatusOK)
	if got := decodeBody[struct {
		Lyrics string `json:"lyrics"`
	}](t, noLyricsResp).Lyrics; got != "" {
		t.Fatalf("beta lyrics = %q", got)
	}
	missingLyrics := env.request(http.MethodGet, "/api/library/lyrics?id=missing", nil)
	env.expectStatus(missingLyrics, http.StatusNotFound)
	if !strings.Contains(string(missingLyrics.Body), "歌曲不存在") {
		t.Fatalf("missing lyrics body = %q", missingLyrics.Body)
	}

	// Covers (fixtures have no embedded artwork).
	env.expectStatus(env.request(http.MethodGet, "/api/library/cover?id="+url.QueryEscape(alpha.ID), nil), http.StatusNotFound)
	env.expectStatus(env.request(http.MethodGet, "/api/library/cover?id=missing", nil), http.StatusNotFound)

	// Local streaming with and without Range.
	streamPath := "/api/stream/local?id=" + url.QueryEscape(alpha.ID)
	full := env.request(http.MethodGet, streamPath, nil)
	env.expectStatus(full, http.StatusOK)
	if full.Header.Get("Content-Type") != "audio/wav" {
		t.Fatalf("stream content type = %q", full.Header.Get("Content-Type"))
	}
	if len(full.Body) != alphaFileSize {
		t.Fatalf("stream length = %d, want %d", len(full.Body), alphaFileSize)
	}
	req, _ := http.NewRequest(http.MethodGet, env.ts.URL+streamPath, nil)
	env.authorizeRequest(req)
	req.Header.Set("Range", "bytes=0-3")
	resp, err := env.ts.Client().Do(req)
	if err != nil {
		t.Fatal(err)
	}
	part, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != http.StatusPartialContent {
		t.Fatalf("range status = %d", resp.StatusCode)
	}
	if string(part) != "RIFF" {
		t.Fatalf("range body = %q", part)
	}
	if got := resp.Header.Get("Content-Range"); got != "bytes 0-3/"+strconv.Itoa(alphaFileSize) {
		t.Fatalf("Content-Range = %q", got)
	}
	if resp.Header.Get("Content-Type") != "audio/wav" {
		t.Fatalf("range content type = %q", resp.Header.Get("Content-Type"))
	}
	headReq, _ := http.NewRequest(http.MethodHead, env.ts.URL+streamPath, nil)
	env.authorizeRequest(headReq)
	headResp, err := env.ts.Client().Do(headReq)
	if err != nil {
		t.Fatal(err)
	}
	headBody, _ := io.ReadAll(headResp.Body)
	headResp.Body.Close()
	if headResp.StatusCode != http.StatusOK || len(headBody) != 0 || headResp.Header.Get("Content-Length") != strconv.Itoa(alphaFileSize) {
		t.Fatalf("HEAD stream status=%d len=%d headers=%v", headResp.StatusCode, len(headBody), headResp.Header)
	}
	env.expectStatus(env.request(http.MethodGet, "/api/stream/local?id=missing", nil), http.StatusNotFound)
	env.expectStatus(env.request(http.MethodGet, "/api/stream/local", nil), http.StatusNotFound)

	// Refresh triggers an asynchronous rescan.
	before := env.srv.getLibrary().Status().LastScan
	refresh := env.request(http.MethodPost, "/api/library/refresh", nil)
	env.expectStatus(refresh, http.StatusAccepted)
	if started, _ := decodeMap(t, refresh)["started"].(bool); !started {
		t.Fatalf("refresh response = %s", refresh.Body)
	}
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		status := env.srv.getLibrary().Status()
		if !status.Scanning && status.LastScan.After(before) && status.Tracks == 2 {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatalf("library refresh did not complete, status=%+v", env.srv.getLibrary().Status())
}

func TestFavoritesAPIAndPersistence(t *testing.T) {
	env := newTestEnv(t)
	alpha, _ := env.scanFixtures()

	favResp := env.request(http.MethodGet, "/api/favorites", nil)
	env.expectStatus(favResp, http.StatusOK)
	if got := decodeBody[struct {
		Favorites []model.Track `json:"favorites"`
	}](t, favResp); got.Favorites == nil || len(got.Favorites) != 0 {
		t.Fatalf("initial favorites = %#v", got.Favorites)
	}

	// Validation errors.
	env.expectStatus(env.request(http.MethodPost, "/api/favorites", "{bad"), http.StatusBadRequest)
	badType := env.request(http.MethodPost, "/api/favorites", map[string]any{
		"track":    map[string]any{"id": "x", "type": "weird"},
		"favorite": true,
	})
	env.expectStatus(badType, http.StatusBadRequest)
	if !strings.Contains(string(badType.Body), "未知歌曲类型") {
		t.Fatalf("bad type body = %q", badType.Body)
	}
	missingLocal := env.request(http.MethodPost, "/api/favorites", map[string]any{
		"track":    map[string]any{"id": "local:nope", "type": "local"},
		"favorite": true,
	})
	env.expectStatus(missingLocal, http.StatusBadRequest)
	if !strings.Contains(string(missingLocal.Body), "本地歌曲不存在") {
		t.Fatalf("missing local body = %q", missingLocal.Body)
	}
	badOnlineID := env.request(http.MethodPost, "/api/favorites", map[string]any{
		"track":    map[string]any{"id": "online:netease:12x", "type": "online"},
		"favorite": true,
	})
	env.expectStatus(badOnlineID, http.StatusBadRequest)
	if !strings.Contains(string(badOnlineID.Body), "无效的在线歌曲 ID") {
		t.Fatalf("bad online body = %q", badOnlineID.Body)
	}
	badSource := env.request(http.MethodPost, "/api/favorites", map[string]any{
		"track":    map[string]any{"id": "online:qq:12", "type": "online", "source": "qq", "remote_id": "12"},
		"favorite": true,
	})
	env.expectStatus(badSource, http.StatusBadRequest)
	if !strings.Contains(string(badSource.Body), "不支持的在线音源") {
		t.Fatalf("bad source body = %q", badSource.Body)
	}

	// Favourite the local track with spoofed fields: server canonicalises.
	spoofed := alpha
	spoofed.Title = "Spoofed"
	localResp := env.request(http.MethodPost, "/api/favorites", map[string]any{
		"track":    spoofed,
		"favorite": true,
	})
	env.expectStatus(localResp, http.StatusOK)
	localFavs := decodeBody[struct {
		Favorites []model.Track `json:"favorites"`
	}](t, localResp).Favorites
	if len(localFavs) != 1 || localFavs[0].ID != alpha.ID || localFavs[0].Title != "Alpha" {
		t.Fatalf("local favorite result = %+v", localFavs)
	}

	// Favourite an online track: fields are sanitised.
	onlineResp := env.request(http.MethodPost, "/api/favorites", map[string]any{
		"track": map[string]any{
			"id":       "online:netease:12345",
			"type":     "online",
			"title":    "   ",
			"cover":    "http://img.example/cover.jpg",
			"duration": -5,
			"path":     "/secret/local/path",
		},
		"favorite": true,
	})
	env.expectStatus(onlineResp, http.StatusOK)
	onlineFavs := decodeBody[struct {
		Favorites []model.Track `json:"favorites"`
	}](t, onlineResp).Favorites
	if len(onlineFavs) != 2 {
		t.Fatalf("favorites after online = %+v", onlineFavs)
	}
	online := onlineFavs[1]
	if online.ID != "online:netease:12345" || online.Type != "online" || online.Source != "netease" ||
		online.RemoteID != "12345" || online.Title != "未知歌曲" || online.Duration != 0 ||
		online.Cover != "https://img.example/cover.jpg" ||
		online.StreamURL != "/api/stream/online?source=netease&id=12345" || online.Path != "" {
		t.Fatalf("sanitised online favorite = %+v", online)
	}

	// A second online item with an unsupported cover scheme drops the cover.
	online2Resp := env.request(http.MethodPost, "/api/favorites", map[string]any{
		"track": map[string]any{
			"type":      "online",
			"source":    "netease",
			"remote_id": "777",
			"title":     "  Trimmed Title  ",
			"artist":    " Artist ",
			"album":     " Album ",
			"cover":     "javascript:alert(1)",
			"duration":  123.5,
		},
		"favorite": true,
	})
	env.expectStatus(online2Resp, http.StatusOK)
	online2Favs := decodeBody[struct {
		Favorites []model.Track `json:"favorites"`
	}](t, online2Resp).Favorites
	if len(online2Favs) != 3 {
		t.Fatalf("favorites after online2 = %+v", online2Favs)
	}
	second := online2Favs[2]
	if second.ID != "online:netease:777" || second.Title != "Trimmed Title" || second.Artist != "Artist" ||
		second.Album != "Album" || second.Cover != "" || second.Duration != 123.5 {
		t.Fatalf("second online favorite = %+v", second)
	}

	// Persistence file on disk mirrors current favourites.
	favPath := filepath.Join(env.srv.cfg.Dir(), "favorites.json")
	raw, err := os.ReadFile(favPath)
	if err != nil {
		t.Fatalf("read favorites file: %v", err)
	}
	var persisted []model.Track
	if err := json.Unmarshal(raw, &persisted); err != nil || len(persisted) != 3 {
		t.Fatalf("persisted favorites = %s, %v", raw, err)
	}

	// Unfavourite local track and verify remaining list.
	removeResp := env.request(http.MethodPost, "/api/favorites", map[string]any{
		"track":    alpha,
		"favorite": false,
	})
	env.expectStatus(removeResp, http.StatusOK)
	afterRemove := decodeBody[struct {
		Favorites []model.Track `json:"favorites"`
	}](t, removeResp).Favorites
	if len(afterRemove) != 2 {
		t.Fatalf("favorites after removal = %+v", afterRemove)
	}
	for _, tr := range afterRemove {
		if tr.ID == alpha.ID {
			t.Fatalf("removed local favorite remained: %+v", tr)
		}
	}

	getResp := env.request(http.MethodGet, "/api/favorites", nil)
	env.expectStatus(getResp, http.StatusOK)
	listed := decodeBody[struct {
		Favorites []model.Track `json:"favorites"`
	}](t, getResp).Favorites
	if len(listed) != 2 || listed[0].ID != "online:netease:12345" {
		t.Fatalf("listed favorites = %+v", listed)
	}
}

func TestSettingsValidationAndApply(t *testing.T) {
	env := newTestEnv(t)
	writeWAV(t, filepath.Join(env.musicDir, "One.wav"), 8000, 800)
	env.scan()

	initial := env.request(http.MethodGet, "/api/settings", nil)
	env.expectStatus(initial, http.StatusOK)
	initialEnv := decodeBody[settingsResponse](t, initial)
	if initialEnv.Settings.PasswordSet || initialEnv.Settings.CookieSet {
		t.Fatalf("initial secret flags = %+v", initialEnv.Settings)
	}
	if !initialEnv.Settings.FadeEnabled {
		t.Fatalf("fade_enabled should default to true: %+v", initialEnv.Settings)
	}

	// Malformed bodies.
	env.expectStatus(env.request(http.MethodPut, "/api/settings", "{bad"), http.StatusBadRequest)
	env.expectStatus(env.request(http.MethodPut, "/api/settings", `{"account":"a"} 123`), http.StatusBadRequest)

	// Validation errors leave config unchanged.
	env.expectStatus(env.request(http.MethodPut, "/api/settings", map[string]any{"hostname": "speaker.local"}), http.StatusBadRequest)
	env.expectStatus(env.request(http.MethodPut, "/api/settings", map[string]any{"hostname": "ftp://x"}), http.StatusBadRequest)
	badProxy := env.request(http.MethodPut, "/api/settings", map[string]any{"proxy": "localhost:7890"})
	env.expectStatus(badProxy, http.StatusBadRequest)
	emptyMusic := env.request(http.MethodPut, "/api/settings", map[string]any{"music_path": "   "})
	env.expectStatus(emptyMusic, http.StatusBadRequest)
	if !strings.Contains(string(emptyMusic.Body), "音乐目录不能为空") {
		t.Fatalf("empty music body = %q", emptyMusic.Body)
	}

	// Empty password/cookie in the patch are ignored.
	emptySecrets := env.request(http.MethodPut, "/api/settings", map[string]any{"password": "", "cookie": ""})
	env.expectStatus(emptySecrets, http.StatusOK)
	if got := decodeBody[settingsResponse](t, emptySecrets).Settings; got.PasswordSet || got.CookieSet {
		t.Fatalf("empty secret patch changed flags: %+v", got)
	}

	// Valid update persists and applies.
	updateResp := env.request(http.MethodPut, "/api/settings", map[string]any{
		"account":      "  user  ",
		"password":     "secret",
		"cookie":       "userId=9; serviceToken=svc; passToken=pt; deviceId=dev",
		"hostname":     "http://speaker.local:8090///",
		"device_did":   " did-1 ",
		"proxy":        " http://127.0.0.1:7890 ",
		"exclude_dirs": []string{" tmp ", "custom", "tmp", ""},
		"fade_enabled": false,
	})
	env.expectStatus(updateResp, http.StatusOK)
	updated := decodeBody[settingsResponse](t, updateResp).Settings
	if updated.Account != "user" || !updated.PasswordSet || !updated.CookieSet ||
		updated.Hostname != "http://speaker.local:8090" || updated.DeviceDID != "did-1" ||
		updated.Proxy != "http://127.0.0.1:7890" ||
		!reflect.DeepEqual(updated.ExcludeDirs, []string{"tmp", "custom"}) ||
		updated.FadeEnabled || updated.MusicPath != env.musicDir {
		t.Fatalf("updated settings = %+v", updated)
	}
	raw, err := os.ReadFile(env.cfgPath)
	if err != nil {
		t.Fatal(err)
	}
	var disk map[string]any
	if err := json.Unmarshal(raw, &disk); err != nil {
		t.Fatalf("config file json: %v", err)
	}
	if disk["account"] != "user" || disk["password"] != "secret" ||
		!strings.Contains(disk["cookie"].(string), "userId=9") ||
		disk["hostname"] != "http://speaker.local:8090" || disk["device_did"] != "did-1" ||
		disk["proxy"] != "http://127.0.0.1:7890" || disk["fade_enabled"] != false {
		t.Fatalf("persisted config = %v", disk)
	}
	// Cookie credentials are applied to the Xiaomi client token file.
	if _, err := os.Stat(filepath.Join(env.srv.cfg.Dir(), ".mi.token")); err != nil {
		t.Fatalf("expected .mi.token after cookie update: %v", err)
	}

	// Failed validation does not overwrite persisted values.
	env.expectStatus(env.request(http.MethodPut, "/api/settings", map[string]any{"hostname": "not-a-url"}), http.StatusBadRequest)
	if got := env.store.Get(); got.Hostname != "http://speaker.local:8090" || got.DeviceDID != "did-1" {
		t.Fatalf("failed update changed config: %+v", got)
	}

	// Clearing password via empty string does not clear the stored secret.
	keepSecret := env.request(http.MethodPut, "/api/settings", map[string]any{
		"password": "",
		"account":  "user2",
	})
	env.expectStatus(keepSecret, http.StatusOK)
	if got := decodeBody[settingsResponse](t, keepSecret).Settings; !got.PasswordSet || got.Account != "user2" {
		t.Fatalf("update with empty password = %+v", got)
	}
	if got := env.store.Get(); got.Password != "secret" {
		t.Fatalf("password was cleared: %q", got.Password)
	}

	// Clearing hostname persists the empty value.
	clearHost := env.request(http.MethodPut, "/api/settings", map[string]any{"hostname": ""})
	env.expectStatus(clearHost, http.StatusOK)
	if got := decodeBody[settingsResponse](t, clearHost).Settings; got.Hostname != "" {
		t.Fatalf("cleared hostname = %q", got.Hostname)
	}

	// Changing the music path swaps the library and triggers an async scan.
	newMusic := filepath.Join(env.dir, "new-music")
	writeWAV(t, filepath.Join(newMusic, "New.wav"), 8000, 1600)
	beforeLast := env.srv.getLibrary().Status().LastScan
	moveResp := env.request(http.MethodPut, "/api/settings", map[string]any{
		"music_path":   newMusic,
		"exclude_dirs": []string{"tmp"},
	})
	env.expectStatus(moveResp, http.StatusOK)
	if got := decodeBody[settingsResponse](t, moveResp).Settings; got.MusicPath != newMusic {
		t.Fatalf("new music path = %q", got.MusicPath)
	}
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		lib := env.srv.getLibrary()
		status := lib.Status()
		if !status.Scanning && status.Tracks == 1 && status.LastScan.After(beforeLast) {
			tracks, total := lib.Tracks("all", "")
			if total == 1 && len(tracks) == 1 && tracks[0].Filename == "New.wav" {
				return
			}
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatalf("library was not rescanned after music_path update: status=%+v tracks=%+v", env.srv.getLibrary().Status(), env.tracks(""))
}

func TestDevicesAPI(t *testing.T) {
	env := newTestEnv(t)

	devResp := env.request(http.MethodGet, "/api/devices", nil)
	env.expectStatus(devResp, http.StatusOK)
	devices := decodeBody[devicesPayload](t, devResp)
	if devices.Devices == nil || len(devices.Devices) != 0 || devices.SelectedDID != "" || devices.Error != "" {
		t.Fatalf("initial devices = %+v", devices)
	}

	refresh := env.request(http.MethodPost, "/api/devices/refresh", nil)
	env.expectStatus(refresh, http.StatusBadRequest)
	if !strings.Contains(string(refresh.Body), "尚未配置") {
		t.Fatalf("refresh error body = %q", refresh.Body)
	}
	afterErr := env.request(http.MethodGet, "/api/devices", nil)
	env.expectStatus(afterErr, http.StatusOK)
	afterDevices := decodeBody[devicesPayload](t, afterErr)
	if afterDevices.Error == "" || !strings.Contains(afterDevices.Error, "尚未配置") {
		t.Fatalf("devices error not recorded: %+v", afterDevices)
	}

	statusResp := env.request(http.MethodGet, "/api/devices/status", nil)
	env.expectStatus(statusResp, http.StatusBadRequest)
	if !strings.Contains(string(statusResp.Body), "请先选择或刷新小爱音箱") {
		t.Fatalf("status error body = %q", statusResp.Body)
	}

	env.expectStatus(env.request(http.MethodPost, "/api/devices/tts", "{bad"), http.StatusBadRequest)
	longText := strings.Repeat("字", 121)
	longResp := env.request(http.MethodPost, "/api/devices/tts", map[string]any{"text": longText})
	env.expectStatus(longResp, http.StatusBadRequest)
	if !strings.Contains(string(longResp.Body), "语音内容过长") {
		t.Fatalf("long tts body = %q", longResp.Body)
	}
	noDidResp := env.request(http.MethodPost, "/api/devices/tts", map[string]any{"text": "hello"})
	env.expectStatus(noDidResp, http.StatusBadRequest)
	if !strings.Contains(string(noDidResp.Body), "请先选择或刷新小爱音箱") {
		t.Fatalf("tts missing did body = %q", noDidResp.Body)
	}

	// Selected DID is exposed.
	if _, err := env.store.Update(func(c *config.Config) error {
		c.DeviceDID = "did-x"
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	selResp := env.request(http.MethodGet, "/api/devices", nil)
	env.expectStatus(selResp, http.StatusOK)
	if got := decodeBody[devicesPayload](t, selResp).SelectedDID; got != "did-x" {
		t.Fatalf("selected did = %q", got)
	}
}

func TestOnlineEndpointsValidation(t *testing.T) {
	env := newTestEnv(t)

	empty := env.request(http.MethodGet, "/api/search?q=", nil)
	env.expectStatus(empty, http.StatusOK)
	searchBody := decodeBody[struct {
		Query   string        `json:"query"`
		Source  string        `json:"source"`
		Total   int           `json:"total"`
		Results []model.Track `json:"results"`
	}](t, empty)
	if searchBody.Query != "" || searchBody.Source != "netease" || searchBody.Total != 0 ||
		searchBody.Results == nil || len(searchBody.Results) != 0 {
		t.Fatalf("empty search response = %+v", searchBody)
	}

	badSource := env.request(http.MethodGet, "/api/search?q=hello&source=qq", nil)
	env.expectStatus(badSource, http.StatusBadRequest)
	if !strings.Contains(string(badSource.Body), "不支持的在线音源") {
		t.Fatalf("bad search source body = %q", badSource.Body)
	}
	badSourceNoQuery := env.request(http.MethodGet, "/api/search?source=qq", nil)
	env.expectStatus(badSourceNoQuery, http.StatusBadRequest)

	// Stream validation errors happen before any upstream request.
	badID := env.request(http.MethodGet, "/api/stream/online?source=netease&id=abc", nil)
	env.expectStatus(badID, http.StatusBadRequest)
	if !strings.Contains(string(badID.Body), "无效的歌曲 ID") {
		t.Fatalf("bad stream id body = %q", badID.Body)
	}
	missingID := env.request(http.MethodGet, "/api/stream/online?id=", nil)
	env.expectStatus(missingID, http.StatusBadRequest)
	unsupported := env.request(http.MethodGet, "/api/stream/online?source=qq&id=123", nil)
	env.expectStatus(unsupported, http.StatusBadRequest)
	if !strings.Contains(string(unsupported.Body), "不支持的在线音源") {
		t.Fatalf("unsupported stream source body = %q", unsupported.Body)
	}
}

func TestPlayerEndpoints(t *testing.T) {
	env := newTestEnv(t)
	alpha, beta := env.scanFixtures()

	// Initial state.
	getResp := env.request(http.MethodGet, "/api/player", nil)
	env.expectStatus(getResp, http.StatusOK)
	initial := decodeBody[player.State](t, getResp)
	if initial.Target != player.TargetSpeaker || initial.Mode != player.ModeSequence ||
		initial.Volume != 70 || initial.Playing || initial.Track != nil || initial.Queue == nil ||
		len(initial.Queue) != 0 || initial.PlayToken != 0 {
		t.Fatalf("initial player state = %+v", initial)
	}

	// Validation errors.
	env.expectStatus(env.request(http.MethodPost, "/api/player/play", "{bad"), http.StatusBadRequest)
	emptyPlay := env.request(http.MethodPost, "/api/player/play", map[string]any{})
	env.expectStatus(emptyPlay, http.StatusBadRequest)
	if !strings.Contains(string(emptyPlay.Body), "缺少要播放的歌曲") {
		t.Fatalf("empty play body = %q", emptyPlay.Body)
	}
	env.expectStatus(env.request(http.MethodPost, "/api/player/play", map[string]any{
		"track": map[string]any{"id": "local:missing", "type": "local"},
	}), http.StatusBadRequest)
	env.expectStatus(env.request(http.MethodPost, "/api/player/play", map[string]any{
		"track": map[string]any{"id": "x", "type": "unknown"},
	}), http.StatusBadRequest)
	badTarget := env.request(http.MethodPost, "/api/player/play", map[string]any{
		"track":  alpha,
		"target": "tv",
	})
	env.expectStatus(badTarget, http.StatusBadRequest)
	if !strings.Contains(string(badTarget.Body), "未知播放目标") {
		t.Fatalf("bad target body = %q", badTarget.Body)
	}
	noSpeakerDID := env.request(http.MethodPost, "/api/player/play", map[string]any{
		"track":  alpha,
		"target": player.TargetSpeaker,
	})
	env.expectStatus(noSpeakerDID, http.StatusBadRequest)
	if !strings.Contains(string(noSpeakerDID.Body), "请先连接并选择小爱音箱") {
		t.Fatalf("no speaker did body = %q", noSpeakerDID.Body)
	}
	badOnline := env.request(http.MethodPost, "/api/player/play", map[string]any{
		"track": map[string]any{"id": "online:netease:12x", "type": "online", "remote_id": "12x"},
	})
	env.expectStatus(badOnline, http.StatusBadRequest)
	if !strings.Contains(string(badOnline.Body), "无效的在线歌曲 ID") {
		t.Fatalf("bad online body = %q", badOnline.Body)
	}

	// Queue with an invalid selected index is rejected; invalid items elsewhere
	// are dropped.
	badIndex := env.request(http.MethodPost, "/api/player/play", map[string]any{
		"queue": []model.Track{alpha, {ID: "local:missing", Type: "local"}},
		"index": 1,
	})
	env.expectStatus(badIndex, http.StatusBadRequest)
	if !strings.Contains(string(badIndex.Body), "选中的歌曲无效") {
		t.Fatalf("bad selected index body = %q", badIndex.Body)
	}

	// Play browser queue.
	playResp := env.request(http.MethodPost, "/api/player/play", map[string]any{
		"queue":  []model.Track{alpha, beta},
		"index":  0,
		"target": player.TargetBrowser,
	})
	env.expectStatus(playResp, http.StatusOK)
	state := decodeBody[player.State](t, playResp)
	if !state.Playing || state.Target != player.TargetBrowser || state.Track == nil ||
		state.Track.ID != alpha.ID || state.Index != 0 || len(state.Queue) != 2 ||
		state.Duration < 0.99 || state.PlayToken != 1 {
		t.Fatalf("play state = %+v", state)
	}

	// GET reflects the same state.
	stateGet := decodeBody[player.State](t, env.request(http.MethodGet, "/api/player", nil))
	if !stateGet.Playing || stateGet.Track == nil || stateGet.Track.ID != alpha.ID {
		t.Fatalf("player GET = %+v", stateGet)
	}

	// Pause / resume / pause no-op.
	if s := decodeBody[player.State](t, env.request(http.MethodPost, "/api/player/pause", nil)); s.Playing {
		t.Fatalf("pause state = %+v", s)
	}
	if s := decodeBody[player.State](t, env.request(http.MethodPost, "/api/player/pause", nil)); s.Playing {
		t.Fatalf("second pause state = %+v", s)
	}
	if s := decodeBody[player.State](t, env.request(http.MethodPost, "/api/player/resume", nil)); !s.Playing {
		t.Fatalf("resume state = %+v", s)
	}
	if s := decodeBody[player.State](t, env.request(http.MethodGet, "/api/player", nil)); !s.Playing {
		t.Fatalf("GET after resume = %+v", s)
	}

	// Seek and sync.
	env.expectStatus(env.request(http.MethodPost, "/api/player/seek", "{bad"), http.StatusBadRequest)
	seekResp := env.request(http.MethodPost, "/api/player/seek", map[string]any{"position": 0.4})
	env.expectStatus(seekResp, http.StatusOK)
	if s := decodeBody[player.State](t, seekResp); s.Position < 0.39 || s.Position > 0.55 {
		t.Fatalf("seek position = %+v", s)
	}
	seekClamp := decodeBody[player.State](t, env.request(http.MethodPost, "/api/player/seek", map[string]any{"position": 999}))
	if seekClamp.Position != alpha.Duration {
		t.Fatalf("clamped seek position = %v, want %v", seekClamp.Position, alpha.Duration)
	}
	syncResp := env.request(http.MethodPost, "/api/player/sync", map[string]any{"position": 0.25})
	env.expectStatus(syncResp, http.StatusOK)
	if ok, _ := decodeMap(t, syncResp)["ok"].(bool); !ok {
		t.Fatalf("sync body = %s", syncResp.Body)
	}
	if s := decodeBody[player.State](t, env.request(http.MethodGet, "/api/player", nil)); s.Position < 0.24 || s.Position > 0.4 {
		t.Fatalf("position after sync = %+v", s)
	}
	env.expectStatus(env.request(http.MethodPost, "/api/player/sync", "{bad"), http.StatusBadRequest)

	// Modes.
	modeResp := env.request(http.MethodPost, "/api/player/mode", map[string]any{"mode": player.ModeRepeatAll})
	env.expectStatus(modeResp, http.StatusOK)
	if s := decodeBody[player.State](t, modeResp); s.Mode != player.ModeRepeatAll {
		t.Fatalf("mode state = %+v", s)
	}
	env.expectStatus(env.request(http.MethodPost, "/api/player/mode", map[string]any{"mode": "bogus"}), http.StatusBadRequest)
	env.expectStatus(env.request(http.MethodPost, "/api/player/mode", "{bad"), http.StatusBadRequest)
	if s := decodeBody[player.State](t, env.request(http.MethodPost, "/api/player/mode", map[string]any{"mode": player.ModeSequence})); s.Mode != player.ModeSequence {
		t.Fatalf("mode sequence state = %+v", s)
	}

	// Volume clamping.
	volHigh := decodeBody[player.State](t, env.request(http.MethodPost, "/api/player/volume", map[string]any{"volume": 150}))
	if volHigh.Volume != 100 {
		t.Fatalf("high volume = %d", volHigh.Volume)
	}
	volLow := decodeBody[player.State](t, env.request(http.MethodPost, "/api/player/volume", map[string]any{"volume": -5}))
	if volLow.Volume != 0 {
		t.Fatalf("low volume = %d", volLow.Volume)
	}
	volMid := decodeBody[player.State](t, env.request(http.MethodPost, "/api/player/volume", map[string]any{"volume": 55}))
	if volMid.Volume != 55 {
		t.Fatalf("mid volume = %d", volMid.Volume)
	}
	env.expectStatus(env.request(http.MethodPost, "/api/player/volume", "{bad"), http.StatusBadRequest)

	// Next/previous in sequence mode.
	// Start again from index 0 with position 0.
	env.expectStatus(env.request(http.MethodPost, "/api/player/play", map[string]any{
		"queue": []model.Track{alpha, beta}, "index": 0, "target": player.TargetBrowser,
	}), http.StatusOK)
	nextResp := env.request(http.MethodPost, "/api/player/next", nil)
	env.expectStatus(nextResp, http.StatusOK)
	nextState := decodeBody[player.State](t, nextResp)
	if !nextState.Playing || nextState.Index != 1 || nextState.Track == nil || nextState.Track.ID != beta.ID {
		t.Fatalf("next state = %+v", nextState)
	}
	endResp := env.request(http.MethodPost, "/api/player/next", map[string]any{"auto": false})
	env.expectStatus(endResp, http.StatusOK)
	endState := decodeBody[player.State](t, endResp)
	if endState.Playing || endState.Index != 1 || endState.Position != beta.Duration {
		t.Fatalf("end of queue state = %+v", endState)
	}
	if _, err := env.srv.player.Seek(0); err != nil {
		t.Fatal(err)
	}
	prevResp := env.request(http.MethodPost, "/api/player/prev", nil)
	env.expectStatus(prevResp, http.StatusOK)
	prevState := decodeBody[player.State](t, prevResp)
	if prevState.Index != 0 || prevState.Track == nil || prevState.Track.ID != alpha.ID || !prevState.Playing {
		t.Fatalf("prev state = %+v", prevState)
	}
	env.expectStatus(env.request(http.MethodPost, "/api/player/next", "{bad"), http.StatusBadRequest)

	// Queue removal and clear.
	rmAfter := env.request(http.MethodPost, "/api/player/queue/remove", map[string]any{"index": 1})
	env.expectStatus(rmAfter, http.StatusOK)
	rmState := decodeBody[player.State](t, rmAfter)
	if len(rmState.Queue) != 1 || rmState.Index != 0 || rmState.Track == nil || rmState.Track.ID != alpha.ID {
		t.Fatalf("remove after state = %+v", rmState)
	}
	rmInvalid := env.request(http.MethodPost, "/api/player/queue/remove", map[string]any{"index": 9})
	env.expectStatus(rmInvalid, http.StatusBadRequest)
	if !strings.Contains(string(rmInvalid.Body), "队列索引无效") {
		t.Fatalf("invalid remove body = %q", rmInvalid.Body)
	}
	env.expectStatus(env.request(http.MethodPost, "/api/player/queue/remove", "{bad"), http.StatusBadRequest)
	rmOnly := env.request(http.MethodPost, "/api/player/queue/remove", map[string]any{"index": 0})
	env.expectStatus(rmOnly, http.StatusOK)
	rmOnlyState := decodeBody[player.State](t, rmOnly)
	if len(rmOnlyState.Queue) != 0 || rmOnlyState.Track != nil || rmOnlyState.Playing {
		t.Fatalf("remove only state = %+v", rmOnlyState)
	}

	replay := decodeBody[player.State](t, env.request(http.MethodPost, "/api/player/play", map[string]any{
		"track": alpha, "target": player.TargetBrowser,
	}))
	if !replay.Playing || replay.Track == nil || replay.Track.ID != alpha.ID {
		t.Fatalf("replay state = %+v", replay)
	}
	clearResp := env.request(http.MethodPost, "/api/player/queue/clear", nil)
	env.expectStatus(clearResp, http.StatusOK)
	clearState := decodeBody[player.State](t, clearResp)
	if len(clearState.Queue) != 0 || clearState.Track != nil || clearState.Playing ||
		clearState.Duration != 0 || clearState.PlayToken != replay.PlayToken+1 {
		t.Fatalf("clear state = %+v", clearState)
	}

	// Target endpoint basic and error handling.
	targetBrowser := env.request(http.MethodPost, "/api/player/target", map[string]any{"target": player.TargetBrowser})
	env.expectStatus(targetBrowser, http.StatusOK)
	badTargetResp := env.request(http.MethodPost, "/api/player/target", map[string]any{"target": "tv"})
	if badTargetResp.Status < 400 || !strings.Contains(string(badTargetResp.Body), "未知播放目标") {
		t.Fatalf("target error = %d %s", badTargetResp.Status, badTargetResp.Body)
	}
	env.expectStatus(env.request(http.MethodPost, "/api/player/target", "{bad"), http.StatusBadRequest)
}

type serverSpeakerCall struct {
	Method string
	DID    string
	URL    string
	Volume int
}

type serverFakeSpeaker struct {
	mu        sync.Mutex
	calls     []serverSpeakerCall
	playErr   error
	stopErr   error
	pauseErr  error
	resumeErr error
	volErr    error
}

func (f *serverFakeSpeaker) record(c serverSpeakerCall) {
	f.mu.Lock()
	f.calls = append(f.calls, c)
	f.mu.Unlock()
}

func (f *serverFakeSpeaker) PlayURL(_ context.Context, did, streamURL string) error {
	f.record(serverSpeakerCall{Method: "PlayURL", DID: did, URL: streamURL})
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.playErr
}

func (f *serverFakeSpeaker) Stop(_ context.Context, did string) error {
	f.record(serverSpeakerCall{Method: "Stop", DID: did})
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.stopErr
}

func (f *serverFakeSpeaker) Pause(_ context.Context, did string) error {
	f.record(serverSpeakerCall{Method: "Pause", DID: did})
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.pauseErr
}

func (f *serverFakeSpeaker) Resume(_ context.Context, did string) error {
	f.record(serverSpeakerCall{Method: "Resume", DID: did})
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.resumeErr
}

func (f *serverFakeSpeaker) SetVolume(_ context.Context, did string, volume int) error {
	f.record(serverSpeakerCall{Method: "SetVolume", DID: did, Volume: volume})
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.volErr
}

func (f *serverFakeSpeaker) snapshot() []serverSpeakerCall {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]serverSpeakerCall(nil), f.calls...)
}

func (f *serverFakeSpeaker) last(method string) (serverSpeakerCall, bool) {
	calls := f.snapshot()
	for i := len(calls) - 1; i >= 0; i-- {
		if calls[i].Method == method {
			return calls[i], true
		}
	}
	return serverSpeakerCall{}, false
}

func (f *serverFakeSpeaker) ops() []string {
	calls := f.snapshot()
	out := make([]string, len(calls))
	for i, call := range calls {
		out[i] = call.Method + ":" + call.DID
	}
	return out
}

func TestPlayerSpeakerEndpoints(t *testing.T) {
	env := newTestEnv(t)
	alpha, beta := env.scanFixtures()

	// Configure speaker settings through the settings API.
	settingsResp := env.request(http.MethodPut, "/api/settings", map[string]any{
		"hostname":   "http://speaker.local:8090/",
		"device_did": "did-1",
	})
	env.expectStatus(settingsResp, http.StatusOK)

	speaker := &serverFakeSpeaker{}
	env.srv.player = player.New(speaker)
	env.srv.player.SetOnUpdate(func(state player.State) { env.srv.broker.Publish("player", state) })
	env.srv.player.SetStreamURLDecorator(env.srv.decorateSpeakerStreamURL)
	t.Cleanup(func() { env.srv.player.ClearQueue(context.Background()) })

	// Play to speaker; DID falls back to the configured selected device and
	// URL is based on the configured hostname.
	playResp := env.request(http.MethodPost, "/api/player/play", map[string]any{
		"queue":  []model.Track{alpha, beta},
		"index":  0,
		"target": player.TargetSpeaker,
	})
	env.expectStatus(playResp, http.StatusOK)
	state := decodeBody[player.State](t, playResp)
	if !state.Playing || state.Target != player.TargetSpeaker || state.DeviceDID != "did-1" ||
		state.Track == nil || state.Track.ID != alpha.ID {
		t.Fatalf("speaker play state = %+v", state)
	}
	playCall, ok := speaker.last("PlayURL")
	if !ok || playCall.DID != "did-1" {
		t.Fatalf("PlayURL call = %+v, %v", playCall, ok)
	}
	assertSpeakerStreamURL(t, env.srv, playCall.URL, "http://speaker.local:8090", alpha.StreamURL)

	// Pause/resume delegate to the speaker.
	if s := decodeBody[player.State](t, env.request(http.MethodPost, "/api/player/pause", nil)); s.Playing {
		t.Fatalf("speaker pause state = %+v", s)
	}
	if call, ok := speaker.last("Pause"); !ok || call.DID != "did-1" {
		t.Fatalf("Pause call = %+v, %v", call, ok)
	}
	if s := decodeBody[player.State](t, env.request(http.MethodPost, "/api/player/resume", nil)); !s.Playing {
		t.Fatalf("speaker resume state = %+v", s)
	}
	if call, ok := speaker.last("Resume"); !ok || call.DID != "did-1" {
		t.Fatalf("Resume call = %+v, %v", call, ok)
	}

	// Volume delegates to the speaker.
	volResp := env.request(http.MethodPost, "/api/player/volume", map[string]any{"volume": 40})
	env.expectStatus(volResp, http.StatusOK)
	if s := decodeBody[player.State](t, volResp); s.Volume != 40 {
		t.Fatalf("speaker volume state = %+v", s)
	}
	if call, ok := speaker.last("SetVolume"); !ok || call.DID != "did-1" || call.Volume != 40 {
		t.Fatalf("SetVolume call = %+v, %v", call, ok)
	}

	// Next pushes the next track URL.
	nextState := decodeBody[player.State](t, env.request(http.MethodPost, "/api/player/next", nil))
	if nextState.Index != 1 || nextState.Track == nil || nextState.Track.ID != beta.ID {
		t.Fatalf("speaker next state = %+v", nextState)
	}
	if call, ok := speaker.last("PlayURL"); !ok || call.DID != "did-1" {
		t.Fatalf("next PlayURL = %+v, %v", call, ok)
	} else {
		assertSpeakerStreamURL(t, env.srv, call.URL, "http://speaker.local:8090", beta.StreamURL)
	}

	// Target switch to another DID stops the old speaker and pushes to the new.
	targetResp := env.request(http.MethodPost, "/api/player/target", map[string]any{
		"target":     player.TargetSpeaker,
		"device_did": "did-2",
	})
	env.expectStatus(targetResp, http.StatusOK)
	targetState := decodeBody[player.State](t, targetResp)
	if targetState.Target != player.TargetSpeaker || targetState.DeviceDID != "did-2" || !targetState.Playing {
		t.Fatalf("target switch state = %+v", targetState)
	}
	ops := speaker.ops()
	foundStop := false
	for _, op := range ops {
		if op == "Stop:did-1" {
			foundStop = true
			break
		}
	}
	if !foundStop {
		t.Fatalf("expected Stop:did-1 in ops=%v", ops)
	}
	if call, ok := speaker.last("PlayURL"); !ok || call.DID != "did-2" {
		t.Fatalf("target PlayURL = %+v, %v", call, ok)
	} else {
		assertSpeakerStreamURL(t, env.srv, call.URL, "http://speaker.local:8090", beta.StreamURL)
	}

	// Switching back to browser stops the active speaker.
	browserResp := env.request(http.MethodPost, "/api/player/target", map[string]any{"target": player.TargetBrowser})
	env.expectStatus(browserResp, http.StatusOK)
	browserState := decodeBody[player.State](t, browserResp)
	if browserState.Target != player.TargetBrowser || !browserState.Playing {
		t.Fatalf("browser target state = %+v", browserState)
	}
	if call, ok := speaker.last("Stop"); !ok || call.DID != "did-2" {
		t.Fatalf("expected Stop:did-2, got %+v, %v", call, ok)
	}

	// Speaker error is surfaced by the API as 502.
	env.expectStatus(env.request(http.MethodPost, "/api/player/play", map[string]any{
		"track": alpha, "target": player.TargetSpeaker, "device_did": "did-2",
	}), http.StatusOK)
	speaker.mu.Lock()
	speaker.pauseErr = errors.New("speaker refused")
	speaker.mu.Unlock()
	pauseErrResp := env.request(http.MethodPost, "/api/player/pause", nil)
	env.expectStatus(pauseErrResp, http.StatusBadGateway)
	if !strings.Contains(string(pauseErrResp.Body), "暂停小爱音箱失败") {
		t.Fatalf("pause error body = %q", pauseErrResp.Body)
	}
	if s := decodeBody[player.State](t, env.request(http.MethodGet, "/api/player", nil)); !s.Playing {
		t.Fatalf("state after failed pause = %+v", s)
	}
}

func TestEventsEndpointInitialEvents(t *testing.T) {
	env := newTestEnv(t)
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, env.ts.URL+"/api/events", nil)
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
		resp.Body.Close()
		t.Fatalf("events status = %d", resp.StatusCode)
	}
	if ct := resp.Header.Get("Content-Type"); !strings.HasPrefix(ct, "text/event-stream") {
		t.Fatalf("events content type = %q", ct)
	}
	found := map[string]bool{}
	reader := bufio.NewReader(resp.Body)
	for len(found) < 3 {
		line, readErr := reader.ReadString('\n')
		if readErr != nil {
			t.Fatalf("read events: %v (found=%v)", readErr, found)
		}
		if strings.HasPrefix(line, "event: ") {
			found[strings.TrimSpace(strings.TrimPrefix(line, "event: "))] = true
		}
	}
	for _, name := range []string{"player", "library", "devices"} {
		if !found[name] {
			t.Fatalf("missing initial event %q (found=%v)", name, found)
		}
	}
	cancel()
	resp.Body.Close()
}

func TestBrokerSubscribePublishUnsubscribe(t *testing.T) {
	broker := NewBroker()
	ch, unsub := broker.Subscribe()
	broker.Publish("player", map[string]any{"playing": true})
	select {
	case event := <-ch:
		if event.Name != "player" || !strings.Contains(string(event.Data), `"playing":true`) {
			t.Fatalf("event = %+v %s", event, event.Data)
		}
	case <-time.After(time.Second):
		t.Fatal("timed out waiting for event")
	}
	unsub()
	if _, ok := <-ch; ok {
		t.Fatal("channel not closed after unsubscribe")
	}
	// Unsubscribing twice and publishing after unsubscribe must not panic.
	unsub()
	broker.Publish("still-alive", 1)

	// Slow subscribers drop events instead of blocking.
	slow, unsubSlow := broker.Subscribe()
	defer unsubSlow()
	for i := 0; i < 100; i++ {
		broker.Publish("flood", i)
	}
	if len(slow) > 32 {
		t.Fatalf("slow subscriber buffered %d events", len(slow))
	}
	// JSON-incompatible payloads are ignored.
	ignored, unsubIgnored := broker.Subscribe()
	defer unsubIgnored()
	broker.Publish("bad", func() {})
	select {
	case event := <-ignored:
		t.Fatalf("unexpected event for bad payload: %+v", event)
	default:
	}
}
