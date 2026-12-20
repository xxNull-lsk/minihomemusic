package xiaomi

import (
	"context"
	"crypto/md5"
	"crypto/sha1"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"reflect"
	"strings"
	"sync"
	"testing"

	"minihomemusic/internal/model"
)

type roundTripFunc func(*http.Request) (*http.Response, error)

func (f roundTripFunc) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func fakeHTTPResponse(req *http.Request, status int, body string, cookies ...*http.Cookie) *http.Response {
	header := make(http.Header)
	header.Set("Content-Type", "application/json")
	for _, cookie := range cookies {
		header.Add("Set-Cookie", cookie.String())
	}
	return &http.Response{
		StatusCode: status,
		Status:     fmt.Sprintf("%d %s", status, http.StatusText(status)),
		Header:     header,
		Body:       io.NopCloser(strings.NewReader(body)),
		Request:    req,
	}
}

func withTransport(c *Client, fn roundTripFunc) {
	c.transport = &http.Client{Transport: fn}
}

func TestFlexString(t *testing.T) {
	type wrapper struct {
		Value flexString `json:"v"`
	}
	cases := []struct {
		raw  string
		want string
	}{
		{`{"v":"hello"}`, "hello"},
		{`{"v":123456}`, "123456"},
		{`{"v":null}`, ""},
		{`{"v":""}`, ""},
		{`{"v": 42 }`, "42"},
		{`{}`, ""},
	}
	for _, tc := range cases {
		var got wrapper
		if err := json.Unmarshal([]byte(tc.raw), &got); err != nil {
			t.Fatalf("Unmarshal(%s): %v", tc.raw, err)
		}
		if got.Value.String() != tc.want {
			t.Errorf("Unmarshal(%s) = %q, want %q", tc.raw, got.Value.String(), tc.want)
		}
	}
	var bad wrapper
	if err := json.Unmarshal([]byte(`{"v":"unterminated}`), &bad); err == nil {
		t.Fatal("expected unmarshal error")
	}
}

func TestParseCookieString(t *testing.T) {
	raw := ` userId = 123 ; passToken=abc==; serviceToken="quoted token"; DeviceID=dev; empty=; =noname; novalue; foo = bar ; ; SID=1; sid=2 `
	got := parseCookieString(raw)
	want := map[string]string{
		"userid":       "123",
		"passtoken":    "abc==",
		"servicetoken": "quoted token",
		"deviceid":     "dev",
		"foo":          "bar",
		"sid":          "2",
	}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("parseCookieString = %#v, want %#v", got, want)
	}
	if empty := parseCookieString("  ; ; "); len(empty) != 0 || empty == nil {
		t.Fatalf("empty cookie parse = %#v", empty)
	}
}

func TestParseLoginReply(t *testing.T) {
	body := []byte(`&&&START&&&{"code":0,"userId":123456,"qs":7,"sid":"micoapi","_sign":"SIG","callback":"CB","nonce":98765,"ssecurity":"SEC","passToken":"PT","location":"https://loc"}`)
	reply, err := parseLoginReply(body)
	if err != nil {
		t.Fatalf("parseLoginReply: %v", err)
	}
	if reply.Code != 0 || reply.UserID.String() != "123456" || reply.QS.String() != "7" ||
		reply.SID.String() != "micoapi" || reply.Sign.String() != "SIG" || reply.Callback.String() != "CB" ||
		reply.Nonce.String() != "98765" || reply.Ssecurity != "SEC" || reply.PassToken != "PT" ||
		reply.Location != "https://loc" {
		t.Fatalf("unexpected reply: %+v", reply)
	}

	// Garbage before the JSON object is skipped.
	reply, err = parseLoginReply([]byte(`prefix {"code":3,"desc":"desc-wins","description":"d","message":"m"}`))
	if err != nil || reply.Code != 3 || reply.errorText() != "desc-wins" {
		t.Fatalf("prefixed reply = %+v, %v", reply, err)
	}
	if text := (loginReply{Code: 4, Description: "desc-field"}).errorText(); text != "desc-field" {
		t.Fatalf("description fallback = %q", text)
	}
	if text := (loginReply{Code: 4, Message: "msg-field"}).errorText(); text != "msg-field" {
		t.Fatalf("message fallback = %q", text)
	}
	if text := (loginReply{Code: 9}).errorText(); text != "code=9" {
		t.Fatalf("code fallback = %q", text)
	}

	// String nonce also decodes via flexString.
	reply, err = parseLoginReply([]byte(`&&&START&&&{"code":0,"nonce":"abc"}`))
	if err != nil || reply.Nonce.String() != "abc" {
		t.Fatalf("string nonce reply = %+v, %v", reply, err)
	}
	if _, err := parseLoginReply([]byte(`&&&START&&&{bad`)); err == nil || !strings.Contains(err.Error(), "解析小米登录响应失败") {
		t.Fatalf("invalid login reply err = %v", err)
	}
}

func TestTokenHelpers(t *testing.T) {
	cases := []struct {
		tok     token
		service string
		sec     string
	}{
		{token{}, "", ""},
		{token{Micoapi: []string{"a"}}, "", ""},
		{token{Micoapi: []string{"a", "b"}}, "b", "a"},
		{token{Micoapi: []string{"a", "b", "c"}}, "b", "a"},
	}
	for _, tc := range cases {
		if got := tc.tok.serviceToken(); got != tc.service {
			t.Errorf("serviceToken(%v) = %q, want %q", tc.tok.Micoapi, got, tc.service)
		}
		if got := tc.tok.ssecurity(); got != tc.sec {
			t.Errorf("ssecurity(%v) = %q, want %q", tc.tok.Micoapi, got, tc.sec)
		}
	}
}

func expectedClientSign(nonce, security string) string {
	sum := sha1.Sum([]byte("nonce=" + nonce + "&" + security))
	return base64.StdEncoding.EncodeToString(sum[:])
}

type loginRequestRecord struct {
	Method      string
	URL         string
	ContentType string
	Cookies     map[string]string
	Form        url.Values
}

func captureLoginRequest(r *http.Request) loginRequestRecord {
	rec := loginRequestRecord{
		Method:      r.Method,
		URL:         r.URL.String(),
		ContentType: r.Header.Get("Content-Type"),
		Cookies:     map[string]string{},
	}
	for _, cookie := range r.Cookies() {
		rec.Cookies[cookie.Name] = cookie.Value
	}
	if r.Method == http.MethodPost {
		_ = r.ParseForm()
		rec.Form = r.PostForm
	}
	return rec
}

func TestLoginSigningSuccess(t *testing.T) {
	tokenPath := t.TempDir() + "/.mi.token"
	c := New(tokenPath)
	originalDeviceID := c.token.DeviceID
	if len(originalDeviceID) != 16 {
		t.Fatalf("random DeviceID = %q", originalDeviceID)
	}
	c.SetCredentials("user@example.com", "secret", "")

	var mu sync.Mutex
	var requests []loginRequestRecord
	signature := expectedClientSign("123456", "SSEC")

	withTransport(c, func(r *http.Request) (*http.Response, error) {
		mu.Lock()
		requests = append(requests, captureLoginRequest(r))
		mu.Unlock()
		if r.Header.Get("User-Agent") != mihomeUA {
			t.Errorf("login UA = %q", r.Header.Get("User-Agent"))
		}
		switch r.URL.Host {
		case "account.xiaomi.com":
			if r.URL.Path == "/pass/serviceLogin" {
				if r.URL.Query().Get("sid") != "micoapi" || r.URL.Query().Get("_json") != "true" {
					t.Errorf("serviceLogin query = %q", r.URL.RawQuery)
				}
				return fakeHTTPResponse(r, http.StatusOK,
					`&&&START&&&{"code":0,"location":"https://sts.example.com/token","nonce":123456,"ssecurity":"SSEC","userId":777,"passToken":"PT"}`), nil
			}
			t.Errorf("unexpected account path %s", r.URL.Path)
			return fakeHTTPResponse(r, http.StatusNotFound, `{}`), nil
		case "sts.example.com":
			if r.URL.Path != "/token" {
				t.Errorf("token path = %q", r.URL.Path)
			}
			if got := r.URL.Query().Get("clientSign"); got != signature {
				t.Errorf("clientSign = %q, want %q", got, signature)
			}
			if len(r.URL.Query()) != 1 {
				t.Errorf("token query = %q", r.URL.RawQuery)
			}
			return fakeHTTPResponse(r, http.StatusOK, "ok", &http.Cookie{Name: "serviceToken", Value: "svc-token", Path: "/"}), nil
		default:
			return nil, fmt.Errorf("unexpected host %s", r.URL.Host)
		}
	})

	if err := c.Login(context.Background()); err != nil {
		t.Fatalf("Login: %v", err)
	}
	c.mu.RLock()
	tok := c.token
	c.mu.RUnlock()
	if tok.DeviceID != originalDeviceID || tok.UserID.String() != "777" || tok.PassToken != "PT" ||
		!reflect.DeepEqual(tok.Micoapi, []string{"SSEC", "svc-token"}) {
		t.Fatalf("token after login = %+v", tok)
	}

	mu.Lock()
	defer mu.Unlock()
	if len(requests) != 2 {
		t.Fatalf("login requests = %d: %+v", len(requests), requests)
	}
	first := requests[0]
	if first.Method != http.MethodGet || first.Cookies["sdkVersion"] != "3.9" ||
		first.Cookies["deviceId"] != originalDeviceID {
		t.Fatalf("first login request = %+v", first)
	}
	if requests[1].Method != http.MethodGet {
		t.Fatalf("token request method = %q", requests[1].Method)
	}

	info, err := os.Stat(tokenPath)
	if err != nil {
		t.Fatalf("token file missing: %v", err)
	}
	if info.Mode().Perm() != 0o600 {
		t.Fatalf("token file perm = %o", info.Mode().Perm())
	}
	raw, err := os.ReadFile(tokenPath)
	if err != nil {
		t.Fatal(err)
	}
	var saved map[string]any
	if err := json.Unmarshal(raw, &saved); err != nil {
		t.Fatalf("token file JSON: %v", err)
	}
	if saved["deviceId"] != originalDeviceID || saved["userId"] != "777" {
		t.Fatalf("saved token = %v", saved)
	}

	// A fresh client loads the token and does not log in again.
	reloaded := New(tokenPath)
	reloaded.mu.RLock()
	reloadedTok := reloaded.token
	reloaded.mu.RUnlock()
	if reloadedTok.DeviceID != originalDeviceID || reloadedTok.serviceToken() != "svc-token" ||
		reloadedTok.UserID.String() != "777" || reloadedTok.PassToken != "PT" {
		t.Fatalf("reloaded token = %+v", reloadedTok)
	}
	withTransport(reloaded, func(r *http.Request) (*http.Response, error) {
		return nil, errors.New("unexpected network call")
	})
	if sess, err := reloaded.ensureSession(context.Background()); err != nil || sess.serviceToken() != "svc-token" {
		t.Fatalf("ensureSession reloaded = %+v, %v", sess, err)
	}
}

func TestLoginUsesAmpersandWhenLocationHasQuery(t *testing.T) {
	tokenPath := t.TempDir() + "/.mi.token"
	c := New(tokenPath)
	c.SetCredentials("user", "pass", "")
	signature := expectedClientSign("n", "sec-q")
	withTransport(c, func(r *http.Request) (*http.Response, error) {
		switch r.URL.Host {
		case "account.xiaomi.com":
			return fakeHTTPResponse(r, http.StatusOK,
				`{"code":0,"location":"https://sts.example.com/token?source=abc","nonce":"n","ssecurity":"sec-q","userId":1}`), nil
		case "sts.example.com":
			if r.URL.Query().Get("source") != "abc" || r.URL.Query().Get("clientSign") != signature {
				t.Errorf("token query = %q", r.URL.RawQuery)
			}
			return fakeHTTPResponse(r, http.StatusOK, "ok", &http.Cookie{Name: "serviceToken", Value: "svc-q", Path: "/"}), nil
		}
		return nil, fmt.Errorf("unexpected host %s", r.URL.Host)
	})
	if err := c.Login(context.Background()); err != nil {
		t.Fatalf("Login: %v", err)
	}
	if c.token.serviceToken() != "svc-q" {
		t.Fatalf("serviceToken = %q", c.token.serviceToken())
	}
}

func TestLoginAuth2Signing(t *testing.T) {
	tokenPath := t.TempDir() + "/.mi.token"
	c := New(tokenPath)
	c.SetCredentials("alice", "s3cret", "")
	sum := md5.Sum([]byte("s3cret"))
	wantHash := strings.ToUpper(hex.EncodeToString(sum[:]))
	signature := expectedClientSign("abc", "SEC2")

	var mu sync.Mutex
	var requests []loginRequestRecord
	withTransport(c, func(r *http.Request) (*http.Response, error) {
		mu.Lock()
		requests = append(requests, captureLoginRequest(r))
		mu.Unlock()
		if r.Header.Get("User-Agent") != mihomeUA {
			t.Errorf("UA = %q", r.Header.Get("User-Agent"))
		}
		switch {
		case r.URL.Path == "/pass/serviceLogin":
			return fakeHTTPResponse(r, http.StatusOK,
				`{"code":400,"qs":"QSVAL","sid":"","_sign":"SIGNVAL","callback":"CBVAL"}`), nil
		case r.URL.Path == "/pass/serviceLoginAuth2":
			if r.Method != http.MethodPost {
				t.Errorf("auth2 method = %q", r.Method)
			}
			if !strings.HasPrefix(r.Header.Get("Content-Type"), "application/x-www-form-urlencoded") {
				t.Errorf("auth2 content type = %q", r.Header.Get("Content-Type"))
			}
			form := r.PostForm
			expect := map[string]string{
				"_json":    "true",
				"qs":       "QSVAL",
				"sid":      "micoapi",
				"_sign":    "SIGNVAL",
				"callback": "CBVAL",
				"user":     "alice",
				"hash":     wantHash,
			}
			for key, want := range expect {
				if got := form.Get(key); got != want {
					t.Errorf("auth2 form %s = %q, want %q", key, got, want)
				}
			}
			return fakeHTTPResponse(r, http.StatusOK,
				`{"code":0,"location":"https://sts.example.com/token?source=x","nonce":"abc","ssecurity":"SEC2","userId":321,"passToken":"PT2"}`), nil
		case r.URL.Host == "sts.example.com":
			if r.URL.Query().Get("source") != "x" || r.URL.Query().Get("clientSign") != signature {
				t.Errorf("token query = %q", r.URL.RawQuery)
			}
			return fakeHTTPResponse(r, http.StatusOK, "ok", &http.Cookie{Name: "serviceToken", Value: "svc2", Path: "/"}), nil
		default:
			return nil, fmt.Errorf("unexpected request %s %s", r.Method, r.URL.String())
		}
	})
	if err := c.Login(context.Background()); err != nil {
		t.Fatalf("Login auth2: %v", err)
	}
	c.mu.RLock()
	tok := c.token
	c.mu.RUnlock()
	if tok.UserID.String() != "321" || tok.PassToken != "PT2" ||
		!reflect.DeepEqual(tok.Micoapi, []string{"SEC2", "svc2"}) {
		t.Fatalf("token after auth2 = %+v", tok)
	}
	mu.Lock()
	if len(requests) != 3 {
		t.Fatalf("request count = %d", len(requests))
	}
	mu.Unlock()
}

func TestLoginErrors(t *testing.T) {
	ctx := context.Background()

	t.Run("not configured", func(t *testing.T) {
		c := New(t.TempDir() + "/.mi.token")
		withTransport(c, func(r *http.Request) (*http.Response, error) {
			return nil, errors.New("unexpected network call")
		})
		if err := c.Login(ctx); !errors.Is(err, ErrNotConfigured) {
			t.Fatalf("err = %v, want ErrNotConfigured", err)
		}
	})

	t.Run("expired passToken cookie", func(t *testing.T) {
		c := New(t.TempDir() + "/.mi.token")
		c.SetCredentials("", "", "passToken=OLD; userId=55")
		calls := 0
		withTransport(c, func(r *http.Request) (*http.Response, error) {
			calls++
			if r.URL.Host != "account.xiaomi.com" || r.URL.Path != "/pass/serviceLogin" {
				return nil, fmt.Errorf("unexpected %s", r.URL.String())
			}
			return fakeHTTPResponse(r, http.StatusOK, `{"code":400}`), nil
		})
		err := c.Login(ctx)
		if !errors.Is(err, ErrNotConfigured) || !strings.Contains(err.Error(), "passToken") {
			t.Fatalf("err = %v", err)
		}
		if calls != 1 {
			t.Fatalf("calls = %d, want 1", calls)
		}
	})

	t.Run("security verification required", func(t *testing.T) {
		c := New(t.TempDir() + "/.mi.token")
		c.SetCredentials("user", "pw", "")
		withTransport(c, func(r *http.Request) (*http.Response, error) {
			if r.URL.Path == "/pass/serviceLogin" {
				return fakeHTTPResponse(r, http.StatusOK, `{"code":400}`), nil
			}
			return fakeHTTPResponse(r, http.StatusOK, `{"code":1,"notificationUrl":"https://verify.example.com","securityStatus":1}`), nil
		})
		if err := c.Login(ctx); !errors.Is(err, ErrNeedVerify) {
			t.Fatalf("err = %v, want ErrNeedVerify", err)
		}
	})

	t.Run("wrong password", func(t *testing.T) {
		c := New(t.TempDir() + "/.mi.token")
		c.SetCredentials("user", "bad", "")
		withTransport(c, func(r *http.Request) (*http.Response, error) {
			if r.URL.Path == "/pass/serviceLogin" {
				return fakeHTTPResponse(r, http.StatusOK, `{"code":400}`), nil
			}
			return fakeHTTPResponse(r, http.StatusOK, `{"code":1,"desc":"bad password"}`), nil
		})
		err := c.Login(ctx)
		if err == nil || !strings.Contains(err.Error(), "小米账号登录失败: bad password") || errors.Is(err, ErrNeedVerify) {
			t.Fatalf("err = %v", err)
		}
	})

	t.Run("missing fields after success code", func(t *testing.T) {
		c := New(t.TempDir() + "/.mi.token")
		c.SetCredentials("user", "pw", "")
		withTransport(c, func(r *http.Request) (*http.Response, error) {
			if r.URL.Path == "/pass/serviceLogin" {
				return fakeHTTPResponse(r, http.StatusOK, `{"code":400}`), nil
			}
			return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"location":"https://sts.example.com/token"}`), nil
		})
		err := c.Login(ctx)
		if err == nil || !strings.Contains(err.Error(), "缺少必要字段") {
			t.Fatalf("err = %v", err)
		}
	})

	t.Run("token response without serviceToken cookie", func(t *testing.T) {
		c := New(t.TempDir() + "/.mi.token")
		c.SetCredentials("user", "pw", "")
		withTransport(c, func(r *http.Request) (*http.Response, error) {
			if r.URL.Path == "/pass/serviceLogin" {
				return fakeHTTPResponse(r, http.StatusOK,
					`{"code":0,"location":"https://sts.example.com/token","nonce":"n","ssecurity":"s","userId":1}`), nil
			}
			return fakeHTTPResponse(r, http.StatusOK, "ok"), nil
		})
		err := c.Login(ctx)
		if err == nil || !strings.Contains(err.Error(), "未返回 serviceToken") {
			t.Fatalf("err = %v", err)
		}
	})

	t.Run("http error", func(t *testing.T) {
		c := New(t.TempDir() + "/.mi.token")
		c.SetCredentials("user", "pw", "")
		withTransport(c, func(r *http.Request) (*http.Response, error) {
			return fakeHTTPResponse(r, http.StatusInternalServerError, "oops"), nil
		})
		err := c.Login(ctx)
		if err == nil || !strings.Contains(err.Error(), "小米账号接口返回 HTTP 500") {
			t.Fatalf("err = %v", err)
		}
	})

	t.Run("transport failure", func(t *testing.T) {
		c := New(t.TempDir() + "/.mi.token")
		c.SetCredentials("user", "pw", "")
		withTransport(c, func(r *http.Request) (*http.Response, error) {
			return nil, errors.New("dial failed")
		})
		err := c.Login(ctx)
		if err == nil || !strings.Contains(err.Error(), "小米登录请求失败") {
			t.Fatalf("err = %v", err)
		}
	})

	t.Run("invalid json", func(t *testing.T) {
		c := New(t.TempDir() + "/.mi.token")
		c.SetCredentials("user", "pw", "")
		withTransport(c, func(r *http.Request) (*http.Response, error) {
			return fakeHTTPResponse(r, http.StatusOK, `&&&START&&&{bad`), nil
		})
		err := c.Login(ctx)
		if err == nil || !strings.Contains(err.Error(), "解析小米登录响应失败") {
			t.Fatalf("err = %v", err)
		}
	})
}

func TestCookieApplicationAndCredentialChange(t *testing.T) {
	tokenPath := t.TempDir() + "/.mi.token"
	c := New(tokenPath)
	c.SetCredentials("", "", `userId=42; passToken=PT1; serviceToken=ST1; deviceId=DEV1`)

	c.mu.RLock()
	tok := c.token
	c.mu.RUnlock()
	if tok.UserID.String() != "42" || tok.PassToken != "PT1" || tok.DeviceID != "DEV1" ||
		tok.serviceToken() != "ST1" || !reflect.DeepEqual(tok.Micoapi, []string{"", "ST1"}) {
		t.Fatalf("token after cookie = %+v", tok)
	}
	info, err := os.Stat(tokenPath)
	if err != nil || info.Mode().Perm() != 0o600 {
		t.Fatalf("token file stat = %v, %v", info, err)
	}
	raw, err := os.ReadFile(tokenPath)
	if err != nil {
		t.Fatal(err)
	}
	var saved token
	if err := json.Unmarshal(raw, &saved); err != nil {
		t.Fatal(err)
	}
	if saved.UserID.String() != "42" || saved.PassToken != "PT1" || saved.DeviceID != "DEV1" ||
		!reflect.DeepEqual(saved.Micoapi, []string{"", "ST1"}) {
		t.Fatalf("saved token = %+v", saved)
	}

	// Existing ssecurity is preserved when updating only serviceToken.
	c.mu.Lock()
	c.token.Micoapi = []string{"SEC", "OLD"}
	c.applyCookieLocked("serviceToken=NEW")
	updated := c.token
	c.mu.Unlock()
	if !reflect.DeepEqual(updated.Micoapi, []string{"SEC", "NEW"}) {
		t.Fatalf("serviceToken update = %v", updated.Micoapi)
	}

	// Reload from disk.
	reloaded := New(tokenPath)
	if reloaded.token.DeviceID != "DEV1" || reloaded.token.UserID.String() != "42" ||
		reloaded.token.serviceToken() != "NEW" || reloaded.token.ssecurity() != "SEC" {
		t.Fatalf("reloaded token = %+v", reloaded.token)
	}

	// First credentials call keeps a previously loaded token, changing them
	// later clears in-memory auth state and devices.
	reloaded.SetCredentials("account", "pw1", "")
	if reloaded.token.serviceToken() == "" || reloaded.token.UserID == "" {
		t.Fatalf("initial SetCredentials unexpectedly cleared token: %+v", reloaded.token)
	}
	reloaded.deviceMu.Lock()
	reloaded.devices = []model.Device{{}}
	reloaded.devicesLoaded = true
	reloaded.deviceMu.Unlock()
	reloaded.SetCredentials("account", "pw2", "")
	reloaded.mu.RLock()
	cleared := reloaded.token
	reloaded.mu.RUnlock()
	if cleared.UserID != "" || cleared.PassToken != "" || cleared.Micoapi != nil {
		t.Fatalf("credential change did not clear token: %+v", cleared)
	}
	if cleared.DeviceID != "DEV1" {
		t.Fatalf("credential change lost DeviceID: %+v", cleared)
	}
	reloaded.deviceMu.RLock()
	loadedDevices := reloaded.devicesLoaded
	deviceCount := len(reloaded.devices)
	reloaded.deviceMu.RUnlock()
	if loadedDevices || deviceCount != 0 {
		t.Fatalf("credential change did not clear devices: loaded=%v count=%d", loadedDevices, deviceCount)
	}
}

func TestRandomStringAndHelpers(t *testing.T) {
	if got := randomString(0); got != "" {
		t.Fatalf("randomString(0) = %q", got)
	}
	const alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
	a := randomString(32)
	b := randomString(32)
	if len(a) != 32 || len(b) != 32 {
		t.Fatalf("randomString length = %d/%d", len(a), len(b))
	}
	if a == b {
		t.Fatal("randomString returned identical strings")
	}
	for _, r := range a {
		if !strings.ContainsRune(alphabet, r) {
			t.Fatalf("randomString char %q outside alphabet", r)
		}
	}
	if got := firstNonEmpty("", "   ", "value", "other"); got != "value" {
		t.Fatalf("firstNonEmpty = %q", got)
	}
	if got := firstNonEmpty("", " "); got != "" {
		t.Fatalf("firstNonEmpty empty = %q", got)
	}
	original := url.Values{"a": {"1", "2"}, "b": {"x"}}
	cloned := cloneValues(original)
	cloned.Set("a", "changed")
	cloned.Set("c", "new")
	if !reflect.DeepEqual(original, url.Values{"a": {"1", "2"}, "b": {"x"}}) {
		t.Fatalf("cloneValues aliased original: %v", original)
	}
}

func TestRefreshDevicesParsesAndCallsMina(t *testing.T) {
	tokenPath := t.TempDir() + "/.mi.token"
	c := New(tokenPath)
	c.mu.Lock()
	c.token = token{
		DeviceID: "dev0",
		UserID:   "u1",
		Micoapi:  []string{"sec0", "svc0"},
	}
	c.mu.Unlock()

	payload := `{
		"code": 0,
		"message": "ok",
		"data": [
			{"deviceID":"internal-1","miotDID":"did-1","hardware":"LX04","name":"Living Room","alias":"  Living Alias  "},
			{"deviceID":"internal-dup","miotDID":"did-1","hardware":"LX04","name":"Duplicate","alias":"dup"},
			{"deviceID":"internal-2","miotDID":"did-2","hardware":"S12","name":"Bedroom","alias":""},
			{"deviceID":"internal-3","miotDID":"did-3","hardware":"X","name":"","alias":""},
			{"deviceID":"","miotDID":"did-4","hardware":"X","name":"No Device ID"},
			{"deviceID":"internal-5","miotDID":"","hardware":"X","name":"No DID"}
		]
	}`
	withTransport(c, func(r *http.Request) (*http.Response, error) {
		if r.URL.Host != "api2.mina.mi.com" || r.URL.Path != "/admin/v2/device_list" {
			t.Errorf("unexpected URL %s", r.URL.String())
		}
		if r.Method != http.MethodGet || r.URL.Query().Get("master") != "0" {
			t.Errorf("unexpected request %s?%s", r.Method, r.URL.RawQuery)
		}
		if r.URL.Query().Get("requestId") == "" || !strings.HasPrefix(r.URL.Query().Get("requestId"), "app_ios_") {
			t.Errorf("requestId = %q", r.URL.Query().Get("requestId"))
		}
		if r.Header.Get("User-Agent") != mihomeUA {
			t.Errorf("UA = %q", r.Header.Get("User-Agent"))
		}
		cookie := r.Header.Get("Cookie")
		if !strings.Contains(cookie, "userId=u1") || !strings.Contains(cookie, "serviceToken=svc0") {
			t.Errorf("Cookie = %q", cookie)
		}
		return fakeHTTPResponse(r, http.StatusOK, payload), nil
	})

	devices, err := c.RefreshDevices(context.Background())
	if err != nil {
		t.Fatalf("RefreshDevices: %v", err)
	}
	if len(devices) != 3 {
		t.Fatalf("devices = %+v", devices)
	}
	if devices[0].DID != "did-1" || devices[0].DeviceID != "internal-1" || devices[0].Name != "Living Alias" ||
		devices[0].Hardware != "LX04" || !devices[0].Online || len(devices) != 3 {
		t.Fatalf("device[0] = %+v", devices[0])
	}
	if devices[1].DID != "did-2" || devices[1].Name != "Bedroom" {
		t.Fatalf("device[1] = %+v", devices[1])
	}
	if devices[2].DID != "did-3" || devices[2].Name != "小爱音箱 did-3" {
		t.Fatalf("device[2] = %+v", devices[2])
	}
	cached := c.Devices()
	if len(cached) != 3 {
		t.Fatalf("Devices() = %+v", cached)
	}
	cached[0].Name = "mutated"
	if c.Devices()[0].Name == "mutated" {
		t.Fatal("Devices exposed internal slice")
	}
}

func TestRefreshDevicesErrors(t *testing.T) {
	t.Run("api error envelope", func(t *testing.T) {
		c := New(t.TempDir() + "/.mi.token")
		c.mu.Lock()
		c.token = token{DeviceID: "dev0", UserID: "u1", Micoapi: []string{"sec", "svc"}}
		c.mu.Unlock()
		withTransport(c, func(r *http.Request) (*http.Response, error) {
			return fakeHTTPResponse(r, http.StatusOK, `{"code":100,"message":"internal boom"}`), nil
		})
		_, err := c.RefreshDevices(context.Background())
		if err == nil || !strings.Contains(err.Error(), "小米接口错误: internal boom") {
			t.Fatalf("err = %v", err)
		}
	})

	t.Run("http error", func(t *testing.T) {
		c := New(t.TempDir() + "/.mi.token")
		c.mu.Lock()
		c.token = token{DeviceID: "dev0", UserID: "u1", Micoapi: []string{"sec", "svc"}}
		c.mu.Unlock()
		withTransport(c, func(r *http.Request) (*http.Response, error) {
			return fakeHTTPResponse(r, http.StatusInternalServerError, "oops"), nil
		})
		_, err := c.RefreshDevices(context.Background())
		if err == nil || !strings.Contains(err.Error(), "HTTP 500") {
			t.Fatalf("err = %v", err)
		}
	})

	t.Run("device not found triggers refresh", func(t *testing.T) {
		c := New(t.TempDir() + "/.mi.token")
		c.mu.Lock()
		c.token = token{DeviceID: "dev0", UserID: "u1", Micoapi: []string{"sec", "svc"}}
		c.mu.Unlock()
		withTransport(c, func(r *http.Request) (*http.Response, error) {
			return fakeHTTPResponse(r, http.StatusOK, `{"code":0,"data":[]}`), nil
		})
		if _, err := c.deviceByDID(context.Background(), "missing"); err == nil ||
			!strings.Contains(err.Error(), "未找到小爱音箱 missing") {
			t.Fatalf("deviceByDID err = %v", err)
		}
		if _, err := c.deviceByDID(context.Background(), ""); err == nil ||
			!strings.Contains(err.Error(), "未选择小爱音箱") {
			t.Fatalf("blank deviceByDID err = %v", err)
		}
	})
}

func TestIsAuthFailureAndEnvelope(t *testing.T) {
	if !isAuthFailure(http.StatusUnauthorized, miEnvelope{}) {
		t.Fatal("401 should be auth failure")
	}
	if !isAuthFailure(http.StatusOK, miEnvelope{Code: 70016}) {
		t.Fatal("code 70016 should be auth failure")
	}
	if !isAuthFailure(http.StatusOK, miEnvelope{Message: "token expired"}) {
		t.Fatal("token message should be auth failure")
	}
	if isAuthFailure(http.StatusOK, miEnvelope{Code: 100, Message: "boom"}) {
		t.Fatal("generic error should not be auth failure")
	}
	env := miEnvelope{Code: 5, Desc: "desc", Message: "msg"}
	if env.errorText() != "msg" {
		t.Fatalf("errorText = %q", env.errorText())
	}
	if (miEnvelope{Code: 5}).errorText() != "code=5" {
		t.Fatal("errorText code fallback failed")
	}
}
