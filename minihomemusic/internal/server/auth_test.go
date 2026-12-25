package server

import (
	"bufio"
	"context"
	"encoding/json"
	"io"
	"log/slog"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"minihomemusic/internal/auth"
	"minihomemusic/internal/config"
	"minihomemusic/internal/player"
)

func newAuthTestEnv(t *testing.T, configured bool) *testEnv {
	t.Helper()
	allowTempMusicDirs(t)
	dir := t.TempDir()
	store, err := config.Load(filepath.Join(dir, "conf", "setting.json"))
	if err != nil {
		t.Fatalf("config.Load: %v", err)
	}
	musicDir := filepath.Join(dir, "music")
	if _, err := store.Update(func(c *config.Config) error {
		c.MusicPath = musicDir
		if configured {
			c.WebUsername = "admin"
			c.WebPasswordHash = testWebPasswordHash(t)
		}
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
	return &testEnv{
		t:        t,
		dir:      dir,
		cfgPath:  store.Path(),
		musicDir: musicDir,
		store:    store,
		srv:      srv,
		ts:       ts,
	}
}

func cookieNamed(cookies []*http.Cookie, name string) *http.Cookie {
	for _, cookie := range cookies {
		if cookie.Name == name {
			return cookie
		}
	}
	return nil
}

func mustAuthStatus(t *testing.T, resp apiResponse) authStatusDTO {
	t.Helper()
	if resp.Status != http.StatusOK {
		t.Fatalf("auth status = %d body=%s", resp.Status, resp.Body)
	}
	return decodeBody[authStatusDTO](t, resp)
}

func TestAuthSetupLoginAndSessionLifecycle(t *testing.T) {
	env := newAuthTestEnv(t, false)

	// Static app and public endpoints are reachable before login.
	root := env.doRequest(http.MethodGet, "/", nil, requestOptions{noAuth: true})
	env.expectStatus(root, http.StatusOK)
	if !strings.Contains(root.Header.Get("Content-Security-Policy"), "frame-ancestors 'none'") {
		t.Fatalf("missing CSP header: %q", root.Header.Get("Content-Security-Policy"))
	}
	if root.Header.Get("X-Frame-Options") != "DENY" || root.Header.Get("X-Content-Type-Options") != "nosniff" {
		t.Fatalf("missing security headers: %v", root.Header)
	}
	env.expectStatus(env.doRequest(http.MethodGet, "/api/health", nil, requestOptions{noAuth: true}), http.StatusOK)

	status := mustAuthStatus(t, env.doRequest(http.MethodGet, "/api/auth/status", nil, requestOptions{noAuth: true}))
	if status.Configured || status.Authenticated || !status.LAN || status.CSRFToken != "" || status.Username != "" {
		t.Fatalf("initial auth status = %+v", status)
	}
	// Protected endpoints reject anonymous calls with JSON 401.
	unauth := env.doRequest(http.MethodGet, "/api/bootstrap", nil, requestOptions{noAuth: true})
	env.expectStatus(unauth, http.StatusUnauthorized)
	if decodeBody[map[string]string](t, unauth)["code"] != "unauthorized" {
		t.Fatalf("unauthorized body = %s", unauth.Body)
	}

	// Initial setup is LAN-only.
	remoteSetup := env.doRequest(http.MethodPost, "/api/auth/setup", map[string]string{
		"username": "admin", "password": "s3cure-pass!",
	}, requestOptions{noAuth: true, xff: "203.0.113.10"})
	env.expectStatus(remoteSetup, http.StatusForbidden)
	if decodeBody[map[string]string](t, remoteSetup)["code"] != "lan_only" {
		t.Fatalf("remote setup body = %s", remoteSetup.Body)
	}
	// Weak password rejected.
	weak := env.doRequest(http.MethodPost, "/api/auth/setup", map[string]string{
		"username": "admin", "password": "short",
	}, requestOptions{noAuth: true})
	env.expectStatus(weak, http.StatusBadRequest)

	setup := env.doRequest(http.MethodPost, "/api/auth/setup", map[string]string{
		"username": "admin", "password": "s3cure-pass!",
	}, requestOptions{noAuth: true})
	setupStatus := mustAuthStatus(t, setup)
	if !setupStatus.Configured || !setupStatus.Authenticated || setupStatus.Username != "admin" ||
		setupStatus.CSRFToken == "" || setupStatus.ExpiresAt == "" {
		t.Fatalf("setup status = %+v", setupStatus)
	}
	sessionCookie := cookieNamed(setup.Cookies, sessionCookieName)
	if sessionCookie == nil || sessionCookie.Value == "" || !sessionCookie.HttpOnly || sessionCookie.SameSite != http.SameSiteLaxMode {
		t.Fatalf("session cookie = %+v", sessionCookie)
	}
	if sessionCookie.Secure {
		t.Fatal("http cookie unexpectedly marked Secure")
	}
	cfg := env.store.Get()
	if cfg.WebUsername != "admin" || cfg.WebPasswordHash == "" || strings.Contains(cfg.WebPasswordHash, "s3cure-pass!") {
		t.Fatalf("stored web account = %+v", cfg)
	}
	if !auth.VerifyPassword(cfg.WebPasswordHash, "s3cure-pass!") {
		t.Fatal("stored password hash does not verify")
	}
	rawCfg, err := os.ReadFile(env.cfgPath)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(rawCfg), "s3cure-pass!") {
		t.Fatal("config file contains plaintext web password")
	}
	info, err := os.Stat(env.cfgPath)
	if err != nil {
		t.Fatal(err)
	}
	if info.Mode().Perm() != 0o600 {
		t.Fatalf("config mode = %o, want 600", info.Mode().Perm())
	}

	// Setup cannot run twice.
	again := env.doRequest(http.MethodPost, "/api/auth/setup", map[string]string{
		"username": "other", "password": "another-pass-123",
	}, requestOptions{noAuth: true})
	env.expectStatus(again, http.StatusConflict)

	// Session status works with the cookie.
	status2 := mustAuthStatus(t, env.doRequest(http.MethodGet, "/api/auth/status", nil, requestOptions{cookie: sessionCookie}))
	if !status2.Configured || !status2.Authenticated || status2.Username != "admin" ||
		status2.CSRFToken != setupStatus.CSRFToken {
		t.Fatalf("authenticated status = %+v", status2)
	}

	// CSRF is required for state-changing calls.
	noCSRF := env.doRequest(http.MethodPost, "/api/library/refresh", nil, requestOptions{
		cookie: sessionCookie, noCSRF: true,
	})
	env.expectStatus(noCSRF, http.StatusForbidden)
	if decodeBody[map[string]string](t, noCSRF)["code"] != "csrf_failed" {
		t.Fatalf("csrf body = %s", noCSRF.Body)
	}
	wrongCSRF := env.doRequest(http.MethodPost, "/api/library/refresh", nil, requestOptions{
		cookie:  sessionCookie,
		headers: map[string]string{csrfHeaderName: "wrong"},
	})
	env.expectStatus(wrongCSRF, http.StatusForbidden)
	withCSRF := env.doRequest(http.MethodPost, "/api/library/refresh", nil, requestOptions{
		cookie:  sessionCookie,
		headers: map[string]string{csrfHeaderName: setupStatus.CSRFToken},
	})
	env.expectStatus(withCSRF, http.StatusAccepted)

	// Logout revokes the session and clears the cookie.
	logout := env.doRequest(http.MethodPost, "/api/auth/logout", nil, requestOptions{
		cookie:  sessionCookie,
		headers: map[string]string{csrfHeaderName: setupStatus.CSRFToken},
	})
	env.expectStatus(logout, http.StatusOK)
	cleared := cookieNamed(logout.Cookies, sessionCookieName)
	if cleared == nil || cleared.MaxAge >= 0 {
		t.Fatalf("logout cookie = %+v", cleared)
	}
	env.expectStatus(env.doRequest(http.MethodGet, "/api/bootstrap", nil, requestOptions{cookie: sessionCookie}), http.StatusUnauthorized)
	status3 := mustAuthStatus(t, env.doRequest(http.MethodGet, "/api/auth/status", nil, requestOptions{cookie: sessionCookie}))
	if status3.Authenticated {
		t.Fatalf("status after logout = %+v", status3)
	}
}

func TestAuthLoginRateLimitAndSecureCookie(t *testing.T) {
	env := newAuthTestEnv(t, true)
	xff := "198.51.100.7"
	for i := 0; i < 5; i++ {
		resp := env.doRequest(http.MethodPost, "/api/auth/login", map[string]string{
			"username": "admin", "password": "wrong-password",
		}, requestOptions{noAuth: true, xff: xff})
		env.expectStatus(resp, http.StatusUnauthorized)
		if decodeBody[map[string]string](t, resp)["code"] != "invalid_credentials" {
			t.Fatalf("login failure body = %s", resp.Body)
		}
	}
	locked := env.doRequest(http.MethodPost, "/api/auth/login", map[string]string{
		"username": "admin", "password": "test-password-123",
	}, requestOptions{noAuth: true, xff: xff})
	env.expectStatus(locked, http.StatusTooManyRequests)
	if locked.Header.Get("Retry-After") == "" {
		t.Fatal("missing Retry-After header")
	}
	var lockedBody struct {
		Code       string `json:"code"`
		RetryAfter int    `json:"retry_after"`
	}
	if err := json.Unmarshal(locked.Body, &lockedBody); err != nil {
		t.Fatal(err)
	}
	if lockedBody.Code != "rate_limited" || lockedBody.RetryAfter <= 0 {
		t.Fatalf("rate limit body = %s", locked.Body)
	}

	// A different client IP is unaffected and gets an HttpOnly Secure cookie
	// when the reverse proxy terminates HTTPS.
	login := env.doRequest(http.MethodPost, "/api/auth/login", map[string]string{
		"username": "admin", "password": "test-password-123",
	}, requestOptions{
		noAuth:  true,
		xff:     "198.51.100.8",
		headers: map[string]string{"X-Forwarded-Proto": "https"},
	})
	status := mustAuthStatus(t, login)
	if !status.Authenticated || status.CSRFToken == "" {
		t.Fatalf("login status = %+v", status)
	}
	cookie := cookieNamed(login.Cookies, sessionCookieName)
	if cookie == nil || !cookie.HttpOnly || !cookie.Secure || cookie.SameSite != http.SameSiteLaxMode {
		t.Fatalf("https login cookie = %+v", cookie)
	}
	if login.Header.Get("Strict-Transport-Security") == "" {
		t.Fatal("missing HSTS header for HTTPS request")
	}

	// Unknown username gets the same generic error.
	badUser := env.doRequest(http.MethodPost, "/api/auth/login", map[string]string{
		"username": "nobody", "password": "test-password-123",
	}, requestOptions{noAuth: true, xff: "198.51.100.9"})
	env.expectStatus(badUser, http.StatusUnauthorized)
	if strings.Contains(string(badUser.Body), "nobody") {
		t.Fatalf("error leaks username: %s", badUser.Body)
	}
}

func TestAuthSessionsAndAccountUpdate(t *testing.T) {
	env := newAuthTestEnv(t, true)
	login := func(xff string) (*http.Cookie, authStatusDTO) {
		t.Helper()
		resp := env.doRequest(http.MethodPost, "/api/auth/login", map[string]string{
			"username": "admin", "password": "test-password-123",
		}, requestOptions{noAuth: true, xff: xff})
		status := mustAuthStatus(t, resp)
		cookie := cookieNamed(resp.Cookies, sessionCookieName)
		if cookie == nil {
			t.Fatal("login returned no session cookie")
		}
		return cookie, status
	}
	cookie1, status1 := login("198.51.100.10")
	cookie2, _ := login("198.51.100.11")

	listResp := env.doRequest(http.MethodGet, "/api/auth/sessions", nil, requestOptions{cookie: cookie1})
	env.expectStatus(listResp, http.StatusOK)
	var list struct {
		Sessions []auth.SessionInfo `json:"sessions"`
	}
	if err := json.Unmarshal(listResp.Body, &list); err != nil {
		t.Fatal(err)
	}
	if len(list.Sessions) != 2 {
		t.Fatalf("sessions = %+v", list.Sessions)
	}
	var currentID, otherID string
	for _, sess := range list.Sessions {
		if sess.ID == "" || sess.IP == "" {
			t.Fatalf("incomplete session info: %+v", sess)
		}
		if sess.Current {
			currentID = sess.ID
		} else {
			otherID = sess.ID
		}
	}
	if currentID == "" || otherID == "" {
		t.Fatalf("current/other session not identified: %+v", list.Sessions)
	}

	// Revoking another session invalidates its cookie only.
	revoke := env.doRequest(http.MethodPost, "/api/auth/sessions/revoke", map[string]string{"id": otherID}, requestOptions{
		cookie:  cookie1,
		headers: map[string]string{csrfHeaderName: status1.CSRFToken},
	})
	env.expectStatus(revoke, http.StatusOK)
	env.expectStatus(env.doRequest(http.MethodGet, "/api/bootstrap", nil, requestOptions{cookie: cookie2}), http.StatusUnauthorized)
	env.expectStatus(env.doRequest(http.MethodGet, "/api/bootstrap", nil, requestOptions{cookie: cookie1}), http.StatusOK)

	// Account updates require the current password and rotate session secrets.
	badCurrent := env.doRequest(http.MethodPut, "/api/auth/account", map[string]string{
		"current_password": "wrong", "username": "owner",
	}, requestOptions{cookie: cookie1, headers: map[string]string{csrfHeaderName: status1.CSRFToken}})
	env.expectStatus(badCurrent, http.StatusBadRequest)

	// Create a second live session to verify credential changes revoke others.
	otherCookie, _ := login("198.51.100.12")

	update := env.doRequest(http.MethodPut, "/api/auth/account", map[string]string{
		"current_password": "test-password-123",
		"username":         "owner",
		"new_password":     "new-password-456",
	}, requestOptions{
		cookie:  cookie1,
		headers: map[string]string{csrfHeaderName: status1.CSRFToken},
	})
	updated := mustAuthStatus(t, update)
	if !updated.Authenticated || updated.Username != "owner" || updated.CSRFToken == "" || updated.CSRFToken == status1.CSRFToken {
		t.Fatalf("updated status = %+v", updated)
	}
	newCookie := cookieNamed(update.Cookies, sessionCookieName)
	if newCookie == nil || newCookie.Value == cookie1.Value {
		t.Fatalf("new session cookie = %+v", newCookie)
	}
	cfg := env.store.Get()
	if cfg.WebUsername != "owner" || !auth.VerifyPassword(cfg.WebPasswordHash, "new-password-456") {
		t.Fatalf("updated config = %+v", cfg)
	}
	if auth.VerifyPassword(cfg.WebPasswordHash, "test-password-123") {
		t.Fatal("old password still verifies")
	}
	// Old token, other session, and old CSRF are all invalid.
	env.expectStatus(env.doRequest(http.MethodGet, "/api/bootstrap", nil, requestOptions{cookie: cookie1}), http.StatusUnauthorized)
	env.expectStatus(env.doRequest(http.MethodGet, "/api/bootstrap", nil, requestOptions{cookie: otherCookie}), http.StatusUnauthorized)
	env.expectStatus(env.doRequest(http.MethodGet, "/api/bootstrap", nil, requestOptions{cookie: newCookie}), http.StatusOK)
	oldCSRF := env.doRequest(http.MethodPost, "/api/library/refresh", nil, requestOptions{
		cookie:  newCookie,
		headers: map[string]string{csrfHeaderName: status1.CSRFToken},
	})
	env.expectStatus(oldCSRF, http.StatusForbidden)

	// Old credentials no longer work; new ones do.
	oldLogin := env.doRequest(http.MethodPost, "/api/auth/login", map[string]string{
		"username": "admin", "password": "test-password-123",
	}, requestOptions{noAuth: true, xff: "198.51.100.13"})
	env.expectStatus(oldLogin, http.StatusUnauthorized)
	newLogin := env.doRequest(http.MethodPost, "/api/auth/login", map[string]string{
		"username": "owner", "password": "new-password-456",
	}, requestOptions{noAuth: true, xff: "198.51.100.14"})
	newStatus := mustAuthStatus(t, newLogin)
	secondCookie := cookieNamed(newLogin.Cookies, sessionCookieName)

	// Logout-all kills every active session.
	logoutAll := env.doRequest(http.MethodPost, "/api/auth/logout-all", nil, requestOptions{
		cookie:  newCookie,
		headers: map[string]string{csrfHeaderName: updated.CSRFToken},
	})
	env.expectStatus(logoutAll, http.StatusOK)
	env.expectStatus(env.doRequest(http.MethodGet, "/api/bootstrap", nil, requestOptions{cookie: newCookie}), http.StatusUnauthorized)
	env.expectStatus(env.doRequest(http.MethodGet, "/api/bootstrap", nil, requestOptions{cookie: secondCookie}), http.StatusUnauthorized)
	if newStatus.Authenticated != true || newStatus.CSRFToken == "" {
		t.Fatalf("second login status = %+v", newStatus)
	}
}

func TestRemoteWebAccessAllowedButDeviceAPIsLANOnly(t *testing.T) {
	env := newTestEnv(t)
	alpha, beta := env.scanFixtures()
	remote := "203.0.113.20"
	remoteOpts := requestOptions{xff: remote}

	// Remote status is marked as non-LAN while still authenticated.
	status := mustAuthStatus(t, env.doRequest(http.MethodGet, "/api/auth/status", nil, remoteOpts))
	if status.LAN || !status.Authenticated {
		t.Fatalf("remote auth status = %+v", status)
	}

	// Remote bootstrap hides device data and settings device id.
	bootResp := env.doRequest(http.MethodGet, "/api/bootstrap", nil, remoteOpts)
	env.expectStatus(bootResp, http.StatusOK)
	var boot struct {
		Access struct {
			LAN bool `json:"lan"`
		} `json:"access"`
		Devices  devicesPayload `json:"devices"`
		Settings settingsDTO    `json:"settings"`
		Player   struct {
			DeviceDID string `json:"device_did"`
		} `json:"player"`
	}
	if err := json.Unmarshal(bootResp.Body, &boot); err != nil {
		t.Fatal(err)
	}
	if boot.Access.LAN || len(boot.Devices.Devices) != 0 || boot.Devices.SelectedDID != "" ||
		boot.Settings.DeviceDID != "" || boot.Player.DeviceDID != "" {
		t.Fatalf("remote bootstrap leaked device data: %+v", boot)
	}
	lanBoot := env.doRequest(http.MethodGet, "/api/bootstrap", nil, requestOptions{})
	var lanBootBody map[string]any
	if err := json.Unmarshal(lanBoot.Body, &lanBootBody); err != nil {
		t.Fatal(err)
	}
	if access, _ := lanBootBody["access"].(map[string]any); access["lan"] != true {
		t.Fatalf("lan bootstrap access = %v", lanBootBody["access"])
	}

	// Remote web features still work after authentication.
	for _, path := range []string{
		"/api/library/playlists",
		"/api/library/tracks",
		"/api/favorites",
		"/api/search?q=",
		"/api/player",
		"/api/settings",
		"/api/system/info",
	} {
		resp := env.doRequest(http.MethodGet, path, nil, remoteOpts)
		env.expectStatus(resp, http.StatusOK)
	}
	// And anonymous remote requests are still denied, including streams.
	env.expectStatus(env.doRequest(http.MethodGet, "/api/library/tracks", nil, requestOptions{noAuth: true, xff: remote}), http.StatusUnauthorized)
	streamPath := "/api/stream/local?id=" + alpha.ID
	env.expectStatus(env.doRequest(http.MethodGet, streamPath, nil, requestOptions{noAuth: true, xff: remote}), http.StatusUnauthorized)
	// LAN speakers also need a valid signed stream URL instead of a session.
	env.expectStatus(env.doRequest(http.MethodGet, streamPath, nil, requestOptions{noAuth: true}), http.StatusUnauthorized)
	signedURL := env.srv.decorateSpeakerStreamURL("http://speaker.local:8090" + streamPath)
	parsedSigned, err := url.Parse(signedURL)
	if err != nil {
		t.Fatalf("parse signed URL %q: %v", signedURL, err)
	}
	signedRequestPath := parsedSigned.RequestURI()
	env.expectStatus(env.doRequest(http.MethodGet, signedRequestPath, nil, requestOptions{noAuth: true}), http.StatusOK)
	env.expectStatus(env.doRequest(http.MethodGet, signedRequestPath, nil, requestOptions{noAuth: true, xff: remote}), http.StatusOK)
	// Tampered tokens and tokens for another path are rejected.
	tampered := strings.Replace(signedRequestPath, "st=", "st=x", 1)
	env.expectStatus(env.doRequest(http.MethodGet, tampered, nil, requestOptions{noAuth: true}), http.StatusUnauthorized)
	env.expectStatus(env.doRequest(http.MethodGet, "/api/stream/local?id="+beta.ID+"&"+parsedSigned.RawQuery, nil, requestOptions{noAuth: true}), http.StatusUnauthorized)
	// Remote browser playback streams work with a valid session.
	env.expectStatus(env.doRequest(http.MethodGet, streamPath, nil, remoteOpts), http.StatusOK)
	env.expectStatus(env.doRequest(http.MethodGet, "/api/library/tracks", nil, requestOptions{noAuth: true}), http.StatusUnauthorized)

	// Device APIs are blocked for remote clients.
	deviceRequests := []struct {
		method string
		path   string
		body   any
	}{
		{http.MethodGet, "/api/devices", nil},
		{http.MethodPost, "/api/devices/refresh", nil},
		{http.MethodGet, "/api/devices/status", nil},
		{http.MethodPost, "/api/devices/tts", map[string]string{"did": "did-1", "text": "hi"}},
		{http.MethodPost, "/api/xiaomi/qr/start", nil},
		{http.MethodGet, "/api/xiaomi/qr/status?id=x", nil},
		{http.MethodPost, "/api/voice/command", map[string]string{"query": "播放歌曲"}},
	}
	for _, tc := range deviceRequests {
		resp := env.doRequest(tc.method, tc.path, tc.body, remoteOpts)
		env.expectStatus(resp, http.StatusForbidden)
		var body map[string]string
		if err := json.Unmarshal(resp.Body, &body); err != nil || body["code"] != "lan_only" {
			t.Fatalf("%s %s body = %s", tc.method, tc.path, resp.Body)
		}
	}

	// Simulate a bound speaker output so the remote speaker restrictions are
	// exercised (an unbound instance now defaults to browser playback).
	env.srv.player.ConfigureDefault(player.TargetSpeaker, "")

	// Speaker playback and controls are blocked remotely, both switching and
	// state-based mutations.
	targetResp := env.doRequest(http.MethodPost, "/api/player/target", map[string]string{"target": "speaker"}, remoteOpts)
	env.expectStatus(targetResp, http.StatusForbidden)
	playResp := env.doRequest(http.MethodPost, "/api/player/play", map[string]any{
		"track": map[string]any{"id": "x", "type": "local"}, "target": "speaker",
	}, remoteOpts)
	env.expectStatus(playResp, http.StatusForbidden)
	for _, path := range []string{
		"/api/player/pause",
		"/api/player/resume",
		"/api/player/stop",
		"/api/player/next",
		"/api/player/prev",
		"/api/player/mode",
		"/api/player/volume",
		"/api/player/seek",
		"/api/player/sync",
		"/api/player/queue/remove",
		"/api/player/queue/clear",
	} {
		resp := env.doRequest(http.MethodPost, path, map[string]any{
			"mode": "sequence", "volume": 50, "position": 1, "index": 0, "auto": false,
		}, remoteOpts)
		env.expectStatus(resp, http.StatusForbidden)
	}

	// Switching the shared output to the browser lets remote browser playback
	// controls work again.
	switchBrowser := env.doRequest(http.MethodPost, "/api/player/target", map[string]string{"target": "browser"}, remoteOpts)
	env.expectStatus(switchBrowser, http.StatusOK)
	modeResp := env.doRequest(http.MethodPost, "/api/player/mode", map[string]string{"mode": "shuffle"}, remoteOpts)
	env.expectStatus(modeResp, http.StatusOK)
	volumeResp := env.doRequest(http.MethodPost, "/api/player/volume", map[string]int{"volume": 40}, remoteOpts)
	env.expectStatus(volumeResp, http.StatusOK)
	pauseResp := env.doRequest(http.MethodPost, "/api/player/pause", nil, remoteOpts)
	env.expectStatus(pauseResp, http.StatusOK)

	// LAN clients can still access device APIs and speaker switching.
	env.expectStatus(env.request(http.MethodGet, "/api/devices", nil), http.StatusOK)
	env.expectStatus(env.request(http.MethodPost, "/api/player/target", map[string]string{"target": "speaker"}), http.StatusBadRequest)
}

func TestRemoteEventStreamOmitsDevices(t *testing.T) {
	env := newTestEnv(t)
	ctx, cancel := context.WithTimeout(context.Background(), 400*time.Millisecond)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, env.ts.URL+"/api/events", nil)
	if err != nil {
		t.Fatal(err)
	}
	env.authorizeRequest(req)
	req.Header.Set("X-Forwarded-For", "203.0.113.30")
	resp, err := env.ts.Client().Do(req)
	if err != nil {
		t.Fatalf("GET events: %v", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("events status = %d", resp.StatusCode)
	}
	var collected strings.Builder
	reader := bufio.NewReader(resp.Body)
	for {
		line, readErr := reader.ReadString('\n')
		if line != "" {
			collected.WriteString(line)
		}
		if readErr != nil {
			break
		}
	}
	text := collected.String()
	if !strings.Contains(text, "event: player") || !strings.Contains(text, "event: library") {
		t.Fatalf("missing initial player/library events: %q", text)
	}
	if strings.Contains(text, "event: devices") {
		t.Fatalf("remote event stream leaked devices event: %q", text)
	}
	if strings.Contains(text, "device_did") {
		t.Fatalf("remote event stream leaked device_did: %q", text)
	}
}

func TestResolveClientIPAndLANClassification(t *testing.T) {
	cfg := config.Default()
	req := httptest.NewRequest(http.MethodGet, "/", nil)
	req.RemoteAddr = "203.0.113.50:12345"
	req.Header.Set("X-Forwarded-For", "192.168.1.9")
	if got := resolveClientIP(req, cfg); got == nil || !got.Equal(net.ParseIP("203.0.113.50")) {
		t.Fatalf("untrusted peer XFF honored: %v", got)
	}
	// Direct LAN peer stays LAN.
	req2 := httptest.NewRequest(http.MethodGet, "/", nil)
	req2.RemoteAddr = "192.168.1.20:5000"
	if got := resolveClientIP(req2, cfg); !isLANIP(got) {
		t.Fatalf("lan peer classified remote: %v", got)
	}
	// Loopback reverse proxy forwards public client.
	req3 := httptest.NewRequest(http.MethodGet, "/", nil)
	req3.RemoteAddr = "127.0.0.1:5000"
	req3.Header.Set("X-Forwarded-For", "203.0.113.5")
	if got := resolveClientIP(req3, cfg); got == nil || got.String() != "203.0.113.5" || isLANIP(got) {
		t.Fatalf("loopback proxy client = %v", got)
	}
	// Spoofed leftmost entry is ignored; nearest non-trusted hop wins.
	req4 := httptest.NewRequest(http.MethodGet, "/", nil)
	req4.RemoteAddr = "127.0.0.1:5000"
	req4.Header.Set("X-Forwarded-For", "127.0.0.1, 198.51.100.77, 192.168.1.2")
	if got := resolveClientIP(req4, cfg); got == nil || got.String() != "192.168.1.2" {
		t.Fatalf("proxy chain client = %v", got)
	}
	// Configured trusted proxy ranges.
	cfg.TrustedProxies = config.CSVList{"10.0.0.0/8"}
	req5 := httptest.NewRequest(http.MethodGet, "/", nil)
	req5.RemoteAddr = "10.1.2.3:9000"
	req5.Header.Set("X-Forwarded-For", "198.51.100.3")
	if got := resolveClientIP(req5, cfg); got == nil || got.String() != "198.51.100.3" {
		t.Fatalf("trusted proxy client = %v", got)
	}
	for _, ip := range []string{"127.0.0.1", "::1", "10.0.0.1", "172.16.1.1", "192.168.1.1", "fe80::1"} {
		if !isLANIP(net.ParseIP(ip)) {
			t.Errorf("isLANIP(%s) = false", ip)
		}
	}
	for _, ip := range []string{"8.8.8.8", "203.0.113.1", "2001:db8::1"} {
		if isLANIP(net.ParseIP(ip)) {
			t.Errorf("isLANIP(%s) = true", ip)
		}
	}
	if isLANIP(nil) {
		t.Error("nil IP classified LAN")
	}
}
