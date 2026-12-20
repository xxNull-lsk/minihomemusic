package xiaomi

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"strings"
	"sync"
	"testing"
	"time"
)

func TestLoginSecurityStatus16IsActionableAndRedacted(t *testing.T) {
	var logBuf bytes.Buffer
	c := New(t.TempDir() + "/.mi.token")
	c.SetLogger(slog.New(slog.NewTextHandler(&logBuf, &slog.HandlerOptions{Level: slog.LevelDebug})))
	c.SetCredentials("13800138000", "SuperSecretPw!", "")

	withTransport(c, func(r *http.Request) (*http.Response, error) {
		switch r.URL.Path {
		case "/pass/serviceLogin":
			return fakeHTTPResponse(r, http.StatusOK,
				`&&&START&&&{"code":70016,"desc":"登录验证失败","qs":"%3Fsid%3Dmicoapi","sid":"micoapi","_sign":"SIGN","callback":"https://api2.mina.mi.com/sts"}`), nil
		case "/pass/serviceLoginAuth2":
			return fakeHTTPResponse(r, http.StatusOK,
				`&&&START&&&{"code":0,"description":"成功","desc":"成功","result":"ok","securityStatus":16,"notificationUrl":"https://account.xiaomi.com/fe/service/identity/authStart?sid=micoapi&context=SECRET_CONTEXT","location":"","captchaUrl":null}`), nil
		default:
			return nil, fmt.Errorf("unexpected request %s", r.URL.String())
		}
	})

	err := c.Login(context.Background())
	if !errors.Is(err, ErrNeedVerify) {
		t.Fatalf("err = %v, want ErrNeedVerify", err)
	}
	var verifyErr *VerifyError
	if !errors.As(err, &verifyErr) {
		t.Fatalf("error type = %T, want *VerifyError", err)
	}
	if verifyErr.SecurityStatus != 16 || !verifyErr.PasswordAccepted || !verifyErr.HasNotificationURL {
		t.Fatalf("verify error = %+v", verifyErr)
	}
	msg := err.Error()
	for _, want := range []string{"securityStatus=16", "密码校验已通过", "米家扫码", "Cookie"} {
		if !strings.Contains(msg, want) {
			t.Fatalf("error %q missing %q", msg, want)
		}
	}

	logs := logBuf.String()
	for _, want := range []string{
		"小米 serviceLogin 响应",
		"小米 serviceLoginAuth2 响应",
		"security_status=16",
		"has_notification_url=true",
		"小米密码校验通过但被二次验证拦截",
		"password_accepted=true",
	} {
		if !strings.Contains(logs, want) {
			t.Fatalf("logs missing %q:\n%s", want, logs)
		}
	}
	for _, secret := range []string{"SuperSecretPw", "13800138000", "SECRET_CONTEXT", "authStart"} {
		if strings.Contains(logs, secret) {
			t.Fatalf("logs leaked %q:\n%s", secret, logs)
		}
	}
	if strings.Contains(strings.ToLower(logs), "hash=") {
		t.Fatalf("logs should not include login form payload:\n%s", logs)
	}
}

func TestQRLoginStartAndPendingSession(t *testing.T) {
	lpStarted := make(chan struct{})
	releaseLP := make(chan struct{})
	var lpOnce sync.Once

	c := New(t.TempDir() + "/.mi.token")
	withTransport(c, func(r *http.Request) (*http.Response, error) {
		switch {
		case r.URL.Host == "account.xiaomi.com" && r.URL.Path == "/pass/serviceLogin":
			deviceID, err := r.Cookie("deviceId")
			if err != nil || len(deviceID.Value) < 8 {
				return nil, fmt.Errorf("missing deviceId cookie: %v", err)
			}
			if _, err := r.Cookie("pass_o"); err != nil {
				return nil, fmt.Errorf("missing pass_o cookie: %v", err)
			}
			return fakeHTTPResponse(r, http.StatusOK,
				`&&&START&&&{"code":70016,"desc":"登录验证失败","location":"https://account.xiaomi.com/fe/service/login?_json=true&sid=mijia&qs=abc&_sign=sig&callback=https%3A%2F%2Fapi2.mina.mi.com%2Fsts"}`), nil
		case r.URL.Host == "account.xiaomi.com" && r.URL.Path == "/longPolling/loginUrl":
			q := r.URL.Query()
			if q.Get("sid") != "mijia" || q.Get("_qrsize") != "240" || q.Get("_hasLogo") != "false" || q.Get("_dc") == "" {
				return nil, fmt.Errorf("unexpected loginUrl query: %v", q)
			}
			return fakeHTTPResponse(r, http.StatusOK,
				`&&&START&&&{"code":0,"desc":"成功","qr":"https://account.xiaomi.com/pass/qr/login?ticket=test-ticket","lp":"https://lp.example.com/lp?k=test-key"}`), nil
		case r.URL.Host == "lp.example.com":
			lpOnce.Do(func() { close(lpStarted) })
			select {
			case <-releaseLP:
				return fakeHTTPResponse(r, http.StatusOK, `&&&START&&&{"code":-1,"desc":"二维码已过期"}`), nil
			case <-r.Context().Done():
				return nil, r.Context().Err()
			}
		default:
			return nil, fmt.Errorf("unexpected request %s", r.URL.String())
		}
	})

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	start, err := c.StartQRLogin(ctx)
	if err != nil {
		t.Fatalf("StartQRLogin: %v", err)
	}
	if start.ID == "" || !strings.Contains(start.QRURL, "account.xiaomi.com/pass/qr/login") || start.ExpiresIn != 120 {
		t.Fatalf("start = %+v", start)
	}
	status, err := c.QRStatus(start.ID)
	if err != nil || status.Status != "pending" {
		t.Fatalf("status after start = %+v, %v", status, err)
	}
	if _, err := c.QRStatus("missing"); err == nil {
		t.Fatal("expected error for unknown QR session")
	}

	select {
	case <-lpStarted:
	case <-time.After(2 * time.Second):
		t.Fatal("long-poll goroutine did not start")
	}
	close(releaseLP)
	deadline := time.Now().Add(3 * time.Second)
	for {
		status, err = c.QRStatus(start.ID)
		if err != nil {
			t.Fatalf("QRStatus: %v", err)
		}
		if status.Status != "pending" {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("QR session stayed pending after poll finished")
		}
		time.Sleep(20 * time.Millisecond)
	}
	if status.Status != "error" || !strings.Contains(status.Message, "二维码已过期") {
		t.Fatalf("final status = %+v", status)
	}
}

func TestConfiguredRequiresVerifiedSession(t *testing.T) {
	c := New(t.TempDir() + "/.mi.token")
	if c.Configured() {
		t.Fatal("fresh client must not be bound")
	}
	c.SetCredentials("user", "pw", "")
	if c.Configured() {
		t.Fatal("saved credentials without a login session must not count as bound")
	}
	c.mu.Lock()
	c.token.UserID = "12345"
	c.token.Micoapi = []string{"sec", "service-token"}
	c.mu.Unlock()
	if !c.Configured() {
		t.Fatal("session with userId and serviceToken should be bound")
	}
	c.invalidateServiceToken()
	if c.Configured() {
		t.Fatal("invalidated session must not count as bound")
	}
}

func TestQRHTTPClientExtendsLongPollTimeout(t *testing.T) {
	c := New(t.TempDir() + "/.mi.token")
	client := c.qrHTTPClient(nil)
	transport, ok := client.Transport.(*http.Transport)
	if !ok {
		t.Fatalf("transport type = %T", client.Transport)
	}
	if transport.ResponseHeaderTimeout < 130*time.Second {
		t.Fatalf("QR long-poll timeout = %s, want >= 130s", transport.ResponseHeaderTimeout)
	}
	base, ok := c.transport.Transport.(*http.Transport)
	if !ok {
		t.Fatalf("base transport type = %T", c.transport.Transport)
	}
	if base.ResponseHeaderTimeout >= 130*time.Second {
		t.Fatalf("base client timeout unexpectedly changed: %s", base.ResponseHeaderTimeout)
	}
}

func TestParsePrefixedJSON(t *testing.T) {
	var out qrInitReply
	body := `&&&START&&&{"code":0,"qr":"QR","lp":"LP"}`
	if err := parsePrefixedJSON([]byte(body), &out); err != nil {
		t.Fatalf("parsePrefixedJSON: %v", err)
	}
	if out.Code != 0 || out.QR != "QR" || out.LP != "LP" {
		t.Fatalf("out = %+v", out)
	}
	if err := parsePrefixedJSON([]byte("not json"), &out); err == nil {
		t.Fatal("expected parse error")
	}
}
