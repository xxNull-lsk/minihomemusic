package xiaomi

import (
	"bytes"
	"context"
	"crypto/md5"
	"crypto/rand"
	"crypto/sha1"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/http/cookiejar"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"

	"minihomemusic/internal/model"
)

var (
	ErrNotConfigured = errors.New("尚未配置小米账号或登录 Cookie")
	ErrNeedVerify    = errors.New("小米账号登录需要安全验证，请使用米家 App 扫码登录或 Cookie 登录")
)

// VerifyError describes a Xiaomi secondary-verification gate. It wraps
// ErrNeedVerify so callers can use errors.Is while still showing actionable
// details such as securityStatus=16.
type VerifyError struct {
	Stage              string
	Code               int
	SecurityStatus     int
	Reason             string
	PasswordAccepted   bool
	HasNotificationURL bool
	HasCaptcha         bool
}

func (e *VerifyError) Error() string {
	detail := ""
	switch {
	case e.SecurityStatus != 0 && e.Code != 0:
		detail = fmt.Sprintf("securityStatus=%d，code=%d", e.SecurityStatus, e.Code)
	case e.SecurityStatus != 0:
		detail = fmt.Sprintf("securityStatus=%d", e.SecurityStatus)
	case e.Code != 0:
		detail = fmt.Sprintf("code=%d", e.Code)
	}
	if e.Reason != "" {
		if detail != "" {
			detail += "，" + e.Reason
		} else {
			detail = e.Reason
		}
	}
	var b strings.Builder
	b.WriteString("小米登录需要安全验证")
	if detail != "" {
		b.WriteString("（")
		b.WriteString(detail)
		b.WriteString("）")
	}
	if e.PasswordAccepted {
		b.WriteString("。密码校验已通过，但该账号或设备触发了新设备风控，密码登录无法继续")
	}
	b.WriteString("。请改用「米家扫码」登录，或使用浏览器 Cookie 登录")
	return b.String()
}

func (e *VerifyError) Unwrap() error { return ErrNeedVerify }

const (
	accountBase   = "https://account.xiaomi.com"
	minaBase      = "https://api2.mina.mi.com"
	mihomeUA      = "MiHome/6.0.103 (com.xiaomi.mihome; build:6.0.103.1; iOS 14.4.0) Alamofire/6.0.103 MICO/iOSApp/appStore/6.0.103"
	audioID       = "1582971365183456177"
	audioContent  = "355454500"
	requestPrefix = "app_ios_"
)

var playMusicAPIModels = map[string]struct{}{
	"LX04": {}, "LX05": {}, "L05B": {}, "L05C": {}, "L06": {}, "L06A": {},
	"X08A": {}, "X10A": {}, "X08C": {}, "X08E": {}, "X8F": {},
	"X4B": {}, "X6A": {}, "OH2": {}, "OH2P": {},
}

// Newer speakers acknowledge media=app_ios on player_play_operation without
// actually pausing/stopping; media=common controls the active playback.
var commonMediaControlModels = map[string]struct{}{
	"OH2": {}, "OH2P": {},
}

// flexString decodes a value that Xiaomi sometimes returns as a number and
// sometimes as a string.
type flexString string

func (f *flexString) UnmarshalJSON(data []byte) error {
	trimmed := strings.TrimSpace(string(data))
	if trimmed == "" || trimmed == "null" {
		*f = ""
		return nil
	}
	if strings.HasPrefix(trimmed, `"`) {
		var value string
		if err := json.Unmarshal(data, &value); err != nil {
			return err
		}
		*f = flexString(value)
		return nil
	}
	*f = flexString(trimmed)
	return nil
}

func (f flexString) String() string { return string(f) }

type token struct {
	DeviceID  string     `json:"deviceId"`
	Account   string     `json:"account,omitempty"`
	UserID    flexString `json:"userId,omitempty"`
	PassToken string     `json:"passToken,omitempty"`
	Micoapi   []string   `json:"micoapi,omitempty"`
	Xiaomiio  []string   `json:"xiaomiio,omitempty"`
}

func (t token) serviceToken() string {
	if len(t.Micoapi) >= 2 {
		return t.Micoapi[1]
	}
	return ""
}

func (t token) ssecurity() string {
	if len(t.Micoapi) >= 2 {
		return t.Micoapi[0]
	}
	return ""
}

func (t token) miioServiceToken() string {
	if len(t.Xiaomiio) >= 2 {
		return t.Xiaomiio[1]
	}
	return ""
}

func (t token) miioSsecurity() string {
	if len(t.Xiaomiio) >= 2 {
		return t.Xiaomiio[0]
	}
	return ""
}

// Client handles Xiaomi account login, MiNA device discovery and speaker
// playback commands. It persists the session token in the legacy .mi.token
// format so an existing xiaomusic config directory can be reused directly.
type Client struct {
	transport *http.Client
	tokenPath string

	mu       sync.RWMutex
	loginMu  sync.Mutex
	miioMu   sync.Mutex
	logger   *slog.Logger
	token    token
	account  string
	password string
	cookie   string
	credSig  string

	fadeEnabled bool

	deviceMu      sync.RWMutex
	devices       []model.Device
	devicesLoaded bool

	qrMu       sync.Mutex
	qrSessions map[string]*qrSession

	// Mi Home / MIoT cloud state (see mihome.go).
	mihomeMu       sync.Mutex
	miotModelCache map[string]miotModelCacheEntry
	miotSpecCache  map[string]miotSpecCacheEntry
	miotSpecBases  []string
}

func New(tokenPath string) *Client {
	tr := &http.Transport{
		Proxy:                 http.ProxyFromEnvironment,
		MaxIdleConns:          16,
		MaxIdleConnsPerHost:   4,
		IdleConnTimeout:       90 * time.Second,
		TLSHandshakeTimeout:   10 * time.Second,
		ResponseHeaderTimeout: 15 * time.Second,
		ForceAttemptHTTP2:     true,
	}
	c := &Client{
		transport:   &http.Client{Transport: tr},
		tokenPath:   tokenPath,
		logger:      slog.New(slog.NewTextHandler(io.Discard, nil)),
		qrSessions:  make(map[string]*qrSession),
		fadeEnabled: true,
	}
	c.loadToken()
	if c.token.DeviceID == "" {
		c.token.DeviceID = randomString(16)
	}
	return c
}

// SetLogger configures where diagnostic logs are written. Credentials and
// tokens are never included in log attributes.
func (c *Client) SetLogger(logger *slog.Logger) {
	if logger == nil {
		logger = slog.New(slog.NewTextHandler(io.Discard, nil))
	}
	c.mu.Lock()
	c.logger = logger
	c.mu.Unlock()
}

// SetFadeEnabled toggles volume fades when switching speaker tracks.
func (c *Client) SetFadeEnabled(enabled bool) {
	c.mu.Lock()
	c.fadeEnabled = enabled
	c.mu.Unlock()
}

func (c *Client) fadeEnabledValue() bool {
	c.mu.RLock()
	enabled := c.fadeEnabled
	c.mu.RUnlock()
	return enabled
}

func (c *Client) log() *slog.Logger {
	c.mu.RLock()
	logger := c.logger
	c.mu.RUnlock()
	if logger == nil {
		return slog.New(slog.NewTextHandler(io.Discard, nil))
	}
	return logger
}

func redactedURL(raw string) string {
	u, err := url.Parse(strings.TrimSpace(raw))
	if err != nil || u.Scheme == "" || u.Host == "" {
		return "<invalid-url>"
	}
	return u.Scheme + "://" + u.Host + u.Path
}

func pathOnly(raw string) string {
	if idx := strings.IndexByte(raw, '?'); idx >= 0 {
		return raw[:idx]
	}
	return raw
}

func safeErrorText(err error) string {
	if err == nil {
		return ""
	}
	var urlErr *url.Error
	if errors.As(err, &urlErr) {
		return urlErr.Op + " " + redactedURL(urlErr.URL) + ": " + safeErrorText(urlErr.Err)
	}
	return err.Error()
}

func shortText(value string) string {
	value = strings.TrimSpace(strings.ReplaceAll(strings.ReplaceAll(value, "\n", " "), "\r", " "))
	runes := []rune(value)
	if len(runes) > 180 {
		return string(runes[:180]) + "…"
	}
	return value
}

func randomString(n int) string {
	const alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
	buf := make([]byte, n)
	if _, err := rand.Read(buf); err != nil {
		return strconv.FormatInt(time.Now().UnixNano(), 36) + "000000000000000000000000"
	}
	for i := range buf {
		buf[i] = alphabet[int(buf[i])%len(alphabet)]
	}
	return string(buf)
}

func (c *Client) loadToken() {
	if c.tokenPath == "" {
		return
	}
	data, err := os.ReadFile(c.tokenPath)
	if err != nil {
		return
	}
	var loaded token
	if err := json.Unmarshal(data, &loaded); err != nil {
		return
	}
	c.token = loaded
	_ = os.Chmod(c.tokenPath, 0o600)
}

func (c *Client) saveTokenLocked() {
	if c.tokenPath == "" {
		return
	}
	if err := os.MkdirAll(filepath.Dir(c.tokenPath), 0o755); err != nil {
		return
	}
	data, err := json.MarshalIndent(c.token, "", "  ")
	if err != nil {
		return
	}
	tmp, err := os.CreateTemp(filepath.Dir(c.tokenPath), ".mi-token-*.tmp")
	if err != nil {
		return
	}
	name := tmp.Name()
	defer func() {
		_ = tmp.Close()
		_ = os.Remove(name)
	}()
	if err := tmp.Chmod(0o600); err != nil {
		return
	}
	if _, err := tmp.Write(append(data, '\n')); err != nil {
		return
	}
	if err := tmp.Close(); err != nil {
		return
	}
	_ = os.Rename(name, c.tokenPath)
}

// SetCredentials updates account credentials. Changing them invalidates an
// existing session unless a valid new cookie supplies its own session.
func (c *Client) SetCredentials(account, password, cookie string) {
	account = strings.TrimSpace(account)
	cookie = strings.TrimSpace(cookie)
	sigBytes := sha256.Sum256([]byte(account + "\x00" + password + "\x00" + cookie))
	sig := hex.EncodeToString(sigBytes[:])

	c.mu.Lock()
	defer c.mu.Unlock()
	changed := c.credSig != sig
	clear := false
	if c.credSig != "" && changed {
		clear = true
	} else if c.credSig == "" && account != "" && c.token.Account != "" && c.token.Account != account {
		// A persisted token remembers which account it belongs to. Legacy
		// tokens without an account field are kept for backwards compatibility.
		clear = true
	}
	if clear {
		c.token.UserID = ""
		c.token.PassToken = ""
		c.token.Micoapi = nil
		c.token.Xiaomiio = nil
		c.token.Account = ""
		c.deviceMu.Lock()
		c.devices = nil
		c.devicesLoaded = false
		c.deviceMu.Unlock()
		c.saveTokenLocked()
	}
	c.account, c.password, c.cookie = account, password, cookie
	c.credSig = sig
	if cookie != "" && changed {
		c.applyCookieLocked(cookie)
	}
}

func (c *Client) applyCookieLocked(raw string) {
	values := parseCookieString(raw)
	changed := false
	if value := values["userid"]; value != "" && string(c.token.UserID) != value {
		c.token.UserID = flexString(value)
		changed = true
	}
	if value := values["passtoken"]; value != "" && c.token.PassToken != value {
		c.token.PassToken = value
		changed = true
	}
	if value := values["servicetoken"]; value != "" {
		if c.token.serviceToken() != value || len(c.token.Micoapi) < 2 {
			security := c.token.ssecurity()
			c.token.Micoapi = []string{security, value}
			changed = true
		}
	}
	if value := values["deviceid"]; value != "" && c.token.DeviceID != value {
		c.token.DeviceID = value
		changed = true
	}
	if changed {
		c.saveTokenLocked()
	}
}

func parseCookieString(raw string) map[string]string {
	out := make(map[string]string)
	for _, part := range strings.Split(raw, ";") {
		part = strings.TrimSpace(part)
		if part == "" {
			continue
		}
		key, value, ok := strings.Cut(part, "=")
		if !ok {
			continue
		}
		key = strings.ToLower(strings.TrimSpace(key))
		value = strings.Trim(strings.TrimSpace(value), `"`)
		if key != "" && value != "" {
			out[key] = value
		}
	}
	return out
}

type loginReply struct {
	Code            int        `json:"code"`
	Desc            string     `json:"desc"`
	Description     string     `json:"description"`
	Message         string     `json:"message"`
	Result          string     `json:"result"`
	QS              flexString `json:"qs"`
	SID             flexString `json:"sid"`
	Sign            flexString `json:"_sign"`
	Callback        flexString `json:"callback"`
	Location        string     `json:"location"`
	Nonce           flexString `json:"nonce"`
	Ssecurity       string     `json:"ssecurity"`
	UserID          flexString `json:"userId"`
	PassToken       string     `json:"passToken"`
	NotificationURL string     `json:"notificationUrl"`
	CaptchaURL      string     `json:"captchaUrl"`
	SecurityStatus  int        `json:"securityStatus"`
}

func (r loginReply) errorText() string {
	for _, candidate := range []string{r.Desc, r.Description, r.Message} {
		if strings.TrimSpace(candidate) != "" {
			return candidate
		}
	}
	if r.Code != 0 {
		return fmt.Sprintf("code=%d", r.Code)
	}
	return "未知错误"
}

func (r loginReply) descText() string {
	for _, candidate := range []string{r.Desc, r.Description, r.Message} {
		if strings.TrimSpace(candidate) != "" {
			return strings.TrimSpace(candidate)
		}
	}
	return ""
}

// logAttrs returns only presence flags and non-sensitive status fields.
func (r loginReply) logAttrs() []any {
	return []any{
		"code", r.Code,
		"desc", shortText(r.descText()),
		"result", r.Result,
		"security_status", r.SecurityStatus,
		"has_location", r.Location != "",
		"has_nonce", r.Nonce.String() != "",
		"has_ssecurity", r.Ssecurity != "",
		"has_user_id", r.UserID.String() != "",
		"has_pass_token", r.PassToken != "",
		"has_notification_url", r.NotificationURL != "",
		"has_captcha", r.CaptchaURL != "",
	}
}

func (r loginReply) missingAuthFields() []string {
	var missing []string
	if r.Location == "" {
		missing = append(missing, "location")
	}
	if r.Nonce.String() == "" {
		missing = append(missing, "nonce")
	}
	if r.Ssecurity == "" {
		missing = append(missing, "ssecurity")
	}
	return missing
}

func (r loginReply) needsVerification() bool {
	return r.NotificationURL != "" || r.SecurityStatus != 0 || r.CaptchaURL != ""
}

func cookieNames(cookies []*http.Cookie) string {
	if len(cookies) == 0 {
		return ""
	}
	names := make([]string, 0, len(cookies))
	for _, cookie := range cookies {
		if cookie != nil && cookie.Name != "" {
			names = append(names, cookie.Name)
		}
	}
	return strings.Join(names, ",")
}

func parseLoginReply(body []byte) (loginReply, error) {
	body = bytes.TrimSpace(body)
	if idx := bytes.Index(body, []byte("&&&START&&&")); idx >= 0 {
		body = body[idx+len("&&&START&&&"):]
	}
	if idx := bytes.IndexByte(body, '{'); idx > 0 {
		body = body[idx:]
	}
	var reply loginReply
	if err := json.Unmarshal(body, &reply); err != nil {
		return reply, fmt.Errorf("解析小米登录响应失败: %w", err)
	}
	return reply, nil
}

func (c *Client) login(ctx context.Context, force bool) (token, error) {
	c.loginMu.Lock()
	defer c.loginMu.Unlock()
	logger := c.log()

	c.mu.RLock()
	if !force && c.token.serviceToken() != "" && c.token.UserID != "" {
		tok := c.token
		c.mu.RUnlock()
		return tok, nil
	}
	account, password := c.account, c.password
	current := c.token
	c.mu.RUnlock()

	if current.DeviceID == "" {
		current.DeviceID = randomString(16)
	}
	if !force && current.serviceToken() != "" && current.UserID != "" {
		return current, nil
	}
	if account == "" && password == "" && current.PassToken == "" && current.serviceToken() == "" {
		return token{}, ErrNotConfigured
	}
	if account == "" || password == "" {
		if current.PassToken == "" && current.serviceToken() == "" {
			return token{}, fmt.Errorf("%w: 填写账号密码，或提供包含 passToken/userId 的 Cookie", ErrNotConfigured)
		}
		// A passToken/cookie can still obtain a fresh serviceToken. If it fails,
		// report the missing account/password clearly.
	}
	logger.Info("小米登录开始",
		"force", force,
		"has_account", account != "",
		"has_password", password != "",
		"has_pass_token", current.PassToken != "",
		"has_service_token", current.serviceToken() != "",
	)

	ctx, cancel := context.WithTimeout(ctx, 22*time.Second)
	defer cancel()
	jar, err := cookiejar.New(nil)
	if err != nil {
		return token{}, err
	}
	session := &http.Client{Transport: c.transport.Transport, Jar: jar}
	accountURL, _ := url.Parse(accountBase + "/")
	cookies := []*http.Cookie{
		{Name: "sdkVersion", Value: "3.9", Path: "/"},
		{Name: "deviceId", Value: current.DeviceID, Path: "/"},
	}
	if current.UserID != "" {
		cookies = append(cookies, &http.Cookie{Name: "userId", Value: current.UserID.String(), Path: "/"})
	}
	if current.PassToken != "" {
		cookies = append(cookies, &http.Cookie{Name: "passToken", Value: current.PassToken, Path: "/"})
	}
	jar.SetCookies(accountURL, cookies)

	getJSON := func(rawURL string) (loginReply, error) {
		req, reqErr := http.NewRequestWithContext(ctx, http.MethodGet, rawURL, nil)
		if reqErr != nil {
			return loginReply{}, fmt.Errorf("构建小米账号请求失败: %s", safeErrorText(reqErr))
		}
		req.Header.Set("User-Agent", mihomeUA)
		resp, reqErr := session.Do(req)
		if reqErr != nil {
			return loginReply{}, fmt.Errorf("请求小米账号接口失败: %s", safeErrorText(reqErr))
		}
		defer resp.Body.Close()
		data, readErr := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
		if readErr != nil {
			return loginReply{}, readErr
		}
		if resp.StatusCode != http.StatusOK {
			return loginReply{}, fmt.Errorf("小米账号接口返回 HTTP %d", resp.StatusCode)
		}
		return parseLoginReply(data)
	}

	reply, err := getJSON(accountBase + "/pass/serviceLogin?sid=micoapi&_json=true")
	if err != nil {
		logger.Warn("小米 serviceLogin 请求失败", "stage", "serviceLogin", "error", err.Error())
		return token{}, fmt.Errorf("小米登录请求失败: %w", err)
	}
	logger.Info("小米 serviceLogin 响应", reply.logAttrs()...)
	if reply.Code != 0 || len(reply.missingAuthFields()) > 0 {
		if account == "" || password == "" {
			logger.Warn("小米登录需要账号密码或有效 Cookie",
				"stage", "serviceLogin",
				"service_login_code", reply.Code,
				"security_status", reply.SecurityStatus,
				"has_pass_token", current.PassToken != "",
			)
			return token{}, fmt.Errorf("%w: passToken 或 Cookie 已失效，请填写小米账号密码", ErrNotConfigured)
		}
		logger.Info("小米开始账号密码校验", "stage", "serviceLoginAuth2", "service_login_code", reply.Code)
		hash := md5.Sum([]byte(password))
		form := url.Values{}
		form.Set("_json", "true")
		form.Set("qs", reply.QS.String())
		form.Set("sid", firstNonEmpty(reply.SID.String(), "micoapi"))
		form.Set("_sign", reply.Sign.String())
		form.Set("callback", reply.Callback.String())
		form.Set("user", account)
		form.Set("hash", strings.ToUpper(hex.EncodeToString(hash[:])))
		req, reqErr := http.NewRequestWithContext(ctx, http.MethodPost, accountBase+"/pass/serviceLoginAuth2", strings.NewReader(form.Encode()))
		if reqErr != nil {
			logger.Warn("构建小米 serviceLoginAuth2 请求失败", "stage", "serviceLoginAuth2", "error", safeErrorText(reqErr))
			return token{}, reqErr
		}
		req.Header.Set("User-Agent", mihomeUA)
		req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
		resp, reqErr := session.Do(req)
		if reqErr != nil {
			safe := safeErrorText(reqErr)
			logger.Warn("小米 serviceLoginAuth2 请求失败", "stage", "serviceLoginAuth2", "error", safe)
			return token{}, fmt.Errorf("小米账号登录请求失败: %s", safe)
		}
		data, readErr := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
		_ = resp.Body.Close()
		if readErr != nil {
			logger.Warn("读取小米 serviceLoginAuth2 响应失败", "stage", "serviceLoginAuth2", "error", safeErrorText(readErr))
			return token{}, readErr
		}
		if resp.StatusCode != http.StatusOK {
			logger.Warn("小米 serviceLoginAuth2 返回异常 HTTP 状态", "stage", "serviceLoginAuth2", "http_status", resp.StatusCode)
			return token{}, fmt.Errorf("小米账号登录返回 HTTP %d", resp.StatusCode)
		}
		reply, err = parseLoginReply(data)
		if err != nil {
			logger.Warn("解析小米 serviceLoginAuth2 响应失败", "stage", "serviceLoginAuth2", "error", err.Error(), "response_bytes", len(data))
			return token{}, err
		}
		args := append([]any{"http_status", resp.StatusCode, "response_bytes", len(data)}, reply.logAttrs()...)
		logger.Info("小米 serviceLoginAuth2 响应", args...)
		if reply.Code != 0 {
			if reply.needsVerification() {
				verr := &VerifyError{
					Stage:              "serviceLoginAuth2",
					Code:               reply.Code,
					SecurityStatus:     reply.SecurityStatus,
					Reason:             shortText(reply.descText()),
					PasswordAccepted:   false,
					HasNotificationURL: reply.NotificationURL != "",
					HasCaptcha:         reply.CaptchaURL != "",
				}
				logger.Warn("小米密码登录被安全验证拦截",
					"stage", verr.Stage,
					"code", verr.Code,
					"security_status", verr.SecurityStatus,
					"reason", verr.Reason,
					"has_notification_url", verr.HasNotificationURL,
					"has_captcha", verr.HasCaptcha,
					"password_accepted", false,
				)
				return token{}, verr
			}
			logger.Warn("小米账号密码校验失败",
				"stage", "serviceLoginAuth2",
				"code", reply.Code,
				"reason", shortText(reply.descText()),
			)
			return token{}, fmt.Errorf("小米账号登录失败: %s", reply.errorText())
		}
		if missing := reply.missingAuthFields(); len(missing) > 0 {
			if reply.needsVerification() {
				reason := shortText(reply.descText())
				if reason == "" || strings.EqualFold(reason, "成功") {
					reason = "需要二次验证"
				}
				verr := &VerifyError{
					Stage:              "serviceLoginAuth2",
					Code:               reply.Code,
					SecurityStatus:     reply.SecurityStatus,
					Reason:             reason,
					PasswordAccepted:   true,
					HasNotificationURL: reply.NotificationURL != "",
					HasCaptcha:         reply.CaptchaURL != "",
				}
				logger.Warn("小米密码校验通过但被二次验证拦截",
					"stage", verr.Stage,
					"code", verr.Code,
					"security_status", verr.SecurityStatus,
					"reason", verr.Reason,
					"missing_fields", strings.Join(missing, ","),
					"has_notification_url", verr.HasNotificationURL,
					"has_captcha", verr.HasCaptcha,
					"password_accepted", true,
				)
				return token{}, verr
			}
			logger.Warn("小米登录响应缺少必要字段",
				"stage", "serviceLoginAuth2",
				"code", reply.Code,
				"security_status", reply.SecurityStatus,
				"result", reply.Result,
				"missing_fields", strings.Join(missing, ","),
				"reason", shortText(reply.descText()),
			)
			return token{}, fmt.Errorf("小米登录响应缺少必要字段（%s），可能触发了安全验证", strings.Join(missing, ","))
		}
	}

	if reply.UserID == "" {
		reply.UserID = current.UserID
	}
	if reply.PassToken == "" {
		reply.PassToken = current.PassToken
	}
	logger.Info("小米登录参数已就绪",
		"has_user_id", reply.UserID.String() != "",
		"has_pass_token", reply.PassToken != "",
		"location", redactedURL(reply.Location),
	)

	nsec := "nonce=" + reply.Nonce.String() + "&" + reply.Ssecurity
	digest := sha1.Sum([]byte(nsec))
	clientSign := base64.StdEncoding.EncodeToString(digest[:])
	sep := "&"
	if !strings.Contains(reply.Location, "?") {
		sep = "?"
	}
	tokenReq, err := http.NewRequestWithContext(ctx, http.MethodGet, reply.Location+sep+"clientSign="+url.QueryEscape(clientSign), nil)
	if err != nil {
		logger.Warn("构建小米 serviceToken 请求失败", "stage", "serviceTokenService", "error", safeErrorText(err))
		return token{}, err
	}
	tokenReq.Header.Set("User-Agent", mihomeUA)
	tokenResp, err := session.Do(tokenReq)
	if err != nil {
		safe := safeErrorText(err)
		logger.Warn("小米 serviceToken 请求失败", "stage", "serviceTokenService", "error", safe)
		return token{}, fmt.Errorf("获取小米服务令牌失败: %s", safe)
	}
	_, _ = io.Copy(io.Discard, io.LimitReader(tokenResp.Body, 1<<20))
	_ = tokenResp.Body.Close()
	finalURL := ""
	if tokenResp.Request != nil && tokenResp.Request.URL != nil {
		finalURL = tokenResp.Request.URL.String()
	}
	logger.Info("小米 serviceToken 响应",
		"stage", "serviceTokenService",
		"http_status", tokenResp.StatusCode,
		"final_url", redactedURL(finalURL),
		"set_cookies", cookieNames(tokenResp.Cookies()),
	)

	serviceToken := ""
	for _, cookie := range tokenResp.Cookies() {
		if cookie.Name == "serviceToken" && cookie.Value != "" {
			serviceToken = cookie.Value
		}
	}
	if serviceToken == "" && tokenResp.Request != nil && tokenResp.Request.URL != nil {
		for _, cookie := range jar.Cookies(tokenResp.Request.URL) {
			if cookie.Name == "serviceToken" && cookie.Value != "" {
				serviceToken = cookie.Value
			}
		}
	}
	if serviceToken == "" {
		logger.Warn("小米 serviceToken 响应未包含 serviceToken",
			"stage", "serviceTokenService",
			"http_status", tokenResp.StatusCode,
			"final_url", redactedURL(finalURL),
			"set_cookies", cookieNames(tokenResp.Cookies()),
		)
		return token{}, errors.New("小米登录成功但未返回 serviceToken")
	}

	next := token{
		DeviceID:  current.DeviceID,
		Account:   firstNonEmpty(account, current.Account),
		UserID:    reply.UserID,
		PassToken: reply.PassToken,
		Micoapi:   []string{reply.Ssecurity, serviceToken},
		Xiaomiio:  current.Xiaomiio,
	}
	c.mu.Lock()
	c.token = next
	c.saveTokenLocked()
	c.mu.Unlock()
	logger.Info("小米登录成功",
		"has_user_id", reply.UserID.String() != "",
		"has_pass_token", reply.PassToken != "",
		"service_token_len", len(serviceToken),
	)
	return next, nil
}

func firstNonEmpty(values ...string) string {
	for _, value := range values {
		if strings.TrimSpace(value) != "" {
			return value
		}
	}
	return ""
}

func (c *Client) ensureSession(ctx context.Context) (token, error) {
	c.mu.RLock()
	tok := c.token
	c.mu.RUnlock()
	if tok.UserID != "" && tok.serviceToken() != "" {
		return tok, nil
	}
	return c.login(ctx, false)
}

func (c *Client) invalidateServiceToken() {
	c.mu.Lock()
	if len(c.token.Micoapi) >= 2 {
		c.token.Micoapi = []string{c.token.Micoapi[0], ""}
		c.saveTokenLocked()
	}
	c.mu.Unlock()
}

// Login forces a fresh Xiaomi login (used by the "刷新设备" action).
func (c *Client) Login(ctx context.Context) error {
	_, err := c.login(ctx, true)
	return err
}

type miEnvelope struct {
	Code        int             `json:"code"`
	Message     string          `json:"message"`
	Desc        string          `json:"desc"`
	Description string          `json:"description"`
	Data        json.RawMessage `json:"data"`
}

func (e miEnvelope) errorText() string {
	for _, candidate := range []string{e.Message, e.Desc, e.Description} {
		if strings.TrimSpace(candidate) != "" {
			return candidate
		}
	}
	if e.Code != 0 {
		return fmt.Sprintf("code=%d", e.Code)
	}
	return "未知错误"
}

func isAuthFailure(status int, env miEnvelope) bool {
	if status == http.StatusUnauthorized || status == http.StatusForbidden {
		return true
	}
	if env.Code == 401 || env.Code == 70016 {
		return true
	}
	message := strings.ToLower(env.Message + " " + env.Desc + " " + env.Description)
	return strings.Contains(message, "auth") || strings.Contains(message, "登录") || strings.Contains(message, "token")
}

func (c *Client) doMiRequest(ctx context.Context, tok token, method, uri string, form url.Values) (int, []byte, error) {
	var body io.Reader
	if method == http.MethodPost && form != nil {
		body = strings.NewReader(form.Encode())
	}
	req, err := http.NewRequestWithContext(ctx, method, minaBase+uri, body)
	if err != nil {
		return 0, nil, err
	}
	req.Header.Set("User-Agent", mihomeUA)
	req.Header.Set("Cookie", fmt.Sprintf("userId=%s; serviceToken=%s", tok.UserID.String(), tok.serviceToken()))
	if method == http.MethodPost {
		req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	}
	resp, err := c.transport.Do(req)
	if err != nil {
		return 0, nil, err
	}
	defer resp.Body.Close()
	data, err := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	if err != nil {
		return resp.StatusCode, nil, err
	}
	return resp.StatusCode, data, nil
}

func (c *Client) minaRequest(ctx context.Context, uri string, form url.Values) (json.RawMessage, error) {
	requestID := requestPrefix + randomString(30)
	method := http.MethodGet
	if form != nil {
		method = http.MethodPost
		form = cloneValues(form)
		form.Set("requestId", requestID)
	} else {
		sep := "&"
		if !strings.Contains(uri, "?") {
			sep = "?"
		}
		uri += sep + "requestId=" + requestID
	}

	var lastErr error
	logger := c.log()
	path := pathOnly(uri)
	for attempt := 0; attempt < 2; attempt++ {
		logger.Info("小米 MiNA 请求", "method", method, "path", path, "attempt", attempt+1)
		tok, err := c.ensureSession(ctx)
		if err != nil {
			logger.Warn("小米 MiNA 请求无法取得登录态", "path", path, "attempt", attempt+1, "error", err.Error())
			return nil, err
		}
		status, body, err := c.doMiRequest(ctx, tok, method, uri, form)
		if err != nil {
			safe := safeErrorText(err)
			logger.Warn("小米 MiNA 请求失败", "method", method, "path", path, "attempt", attempt+1, "error", safe)
			return nil, fmt.Errorf("小米接口请求失败: %s", safe)
		}
		var env miEnvelope
		parseErr := json.Unmarshal(body, &env)
		if status != http.StatusOK {
			if parseErr == nil && isAuthFailure(status, env) && attempt == 0 {
				logger.Warn("小米 MiNA 登录态失效，刷新登录后重试",
					"path", path, "http_status", status, "api_code", env.Code, "message", shortText(env.errorText()))
				c.invalidateServiceToken()
				lastErr = fmt.Errorf("小米登录状态已失效 (%s)", env.errorText())
				continue
			}
			logger.Warn("小米 MiNA 返回异常 HTTP 状态",
				"path", path, "http_status", status, "api_code", env.Code,
				"message", shortText(env.errorText()), "response_bytes", len(body))
			return nil, fmt.Errorf("小米接口返回 HTTP %d", status)
		}
		if parseErr != nil {
			logger.Warn("解析小米 MiNA 响应失败",
				"path", path, "http_status", status, "response_bytes", len(body), "error", parseErr.Error())
			return nil, fmt.Errorf("解析小米接口响应失败: %w", parseErr)
		}
		if env.Code != 0 {
			if isAuthFailure(status, env) && attempt == 0 {
				logger.Warn("小米 MiNA 登录态失效，刷新登录后重试",
					"path", path, "http_status", status, "api_code", env.Code, "message", shortText(env.errorText()))
				c.invalidateServiceToken()
				lastErr = fmt.Errorf("小米登录状态已失效: %s", env.errorText())
				continue
			}
			logger.Warn("小米 MiNA 接口返回业务错误",
				"path", path, "http_status", status, "api_code", env.Code,
				"message", shortText(env.errorText()), "response_bytes", len(body))
			return nil, fmt.Errorf("小米接口错误: %s", env.errorText())
		}
		logger.Info("小米 MiNA 请求完成",
			"path", path, "http_status", status, "api_code", env.Code, "response_bytes", len(body))
		return env.Data, nil
	}
	if lastErr != nil {
		return nil, lastErr
	}
	return nil, errors.New("小米接口请求失败")
}

func cloneValues(in url.Values) url.Values {
	out := url.Values{}
	for key, values := range in {
		out[key] = append([]string(nil), values...)
	}
	return out
}

func (c *Client) ubusRequest(ctx context.Context, deviceID, method, path string, message any) (json.RawMessage, error) {
	return c.ubusRequestWithOptions(ctx, deviceID, method, path, message, true)
}

// ubusRequestQuiet is used for optional device methods (for example
// mibrain stop_tts, which some firmware does not expose) so unsupported calls
// do not spam warnings in the diagnostic log.
func (c *Client) ubusRequestQuiet(ctx context.Context, deviceID, method, path string, message any) (json.RawMessage, error) {
	return c.ubusRequestWithOptions(ctx, deviceID, method, path, message, false)
}

func (c *Client) ubusRequestWithOptions(ctx context.Context, deviceID, method, path string, message any, logWarning bool) (json.RawMessage, error) {
	payload, err := json.Marshal(message)
	if err != nil {
		return nil, err
	}
	form := url.Values{}
	form.Set("deviceId", deviceID)
	form.Set("message", string(payload))
	form.Set("method", method)
	form.Set("path", path)
	data, err := c.minaRequest(ctx, "/remote/ubus", form)
	if err != nil {
		return nil, err
	}
	trimmed := bytes.TrimSpace(data)
	if len(trimmed) == 0 {
		return nil, nil
	}
	var inner struct {
		Code    int    `json:"code"`
		Message string `json:"message"`
		Desc    string `json:"desc"`
		Info    string `json:"info"`
	}
	if err := json.Unmarshal(trimmed, &inner); err != nil {
		return trimmed, nil
	}
	if inner.Code != 0 {
		msg := firstNonEmpty(inner.Message, inner.Desc, fmt.Sprintf("code=%d", inner.Code))
		if logWarning {
			c.log().Warn("小米 ubus 指令返回错误",
				"method", method,
				"path", path,
				"ubus_code", inner.Code,
				"message", shortText(msg),
				"info", shortText(inner.Info),
			)
		}
		return trimmed, fmt.Errorf("%s 执行失败: %s", method, msg)
	}
	if logWarning {
		c.log().Info("小米 ubus 指令完成",
			"method", method,
			"path", path,
			"ubus_code", inner.Code,
			"info", shortText(inner.Info),
		)
	}
	return trimmed, nil
}

// RefreshDevices logs in (if needed) and fetches the MiNA speaker list.
func (c *Client) RefreshDevices(ctx context.Context) ([]model.Device, error) {
	ctx, cancel := context.WithTimeout(ctx, 18*time.Second)
	defer cancel()
	data, err := c.minaRequest(ctx, "/admin/v2/device_list?master=0", nil)
	if err != nil {
		return nil, err
	}
	var raw []struct {
		DeviceID string `json:"deviceID"`
		MiotDID  string `json:"miotDID"`
		Hardware string `json:"hardware"`
		Name     string `json:"name"`
		Alias    string `json:"alias"`
	}
	if err := json.Unmarshal(data, &raw); err != nil {
		return nil, fmt.Errorf("解析设备列表失败: %w", err)
	}
	devices := make([]model.Device, 0, len(raw))
	seen := make(map[string]struct{}, len(raw))
	for _, item := range raw {
		if item.DeviceID == "" || item.MiotDID == "" {
			continue
		}
		if _, ok := seen[item.MiotDID]; ok {
			continue
		}
		seen[item.MiotDID] = struct{}{}
		name := strings.TrimSpace(item.Alias)
		if name == "" {
			name = strings.TrimSpace(item.Name)
		}
		if name == "" {
			name = "小爱音箱 " + item.MiotDID
		}
		devices = append(devices, model.Device{
			DID:      item.MiotDID,
			DeviceID: item.DeviceID,
			Hardware: item.Hardware,
			Name:     name,
			Online:   true,
		})
	}
	c.deviceMu.Lock()
	c.devices = devices
	c.devicesLoaded = true
	c.deviceMu.Unlock()
	c.log().Info("小米设备列表刷新完成", "count", len(devices))
	return append([]model.Device(nil), devices...), nil
}

// Devices returns the last fetched speaker list.
func (c *Client) Devices() []model.Device {
	c.deviceMu.RLock()
	defer c.deviceMu.RUnlock()
	return append([]model.Device(nil), c.devices...)
}

// Configured reports whether a verified Xiaomi login session exists. A merely
// saved account/password that failed verification does not count as bound, so
// the first-run guide remains available for QR/Cookie verification.
func (c *Client) Configured() bool {
	c.mu.RLock()
	defer c.mu.RUnlock()
	return c.token.UserID != "" && c.token.serviceToken() != ""
}

func (c *Client) deviceByDID(ctx context.Context, did string) (model.Device, error) {
	did = strings.TrimSpace(did)
	if did == "" {
		return model.Device{}, errors.New("未选择小爱音箱")
	}
	lookup := func() (model.Device, bool) {
		c.deviceMu.RLock()
		defer c.deviceMu.RUnlock()
		for _, device := range c.devices {
			if device.DID == did || device.DeviceID == did {
				return device, true
			}
		}
		return model.Device{}, false
	}
	if device, ok := lookup(); ok {
		return device, nil
	}
	if _, err := c.RefreshDevices(ctx); err != nil {
		return model.Device{}, err
	}
	if device, ok := lookup(); ok {
		return device, nil
	}
	return model.Device{}, fmt.Errorf("未找到小爱音箱 %s", did)
}

// PlayURL asks the speaker to play an absolute URL.
func (c *Client) PlayURL(ctx context.Context, did, streamURL string) error {
	device, err := c.deviceByDID(ctx, did)
	if err != nil {
		return err
	}
	return c.playDeviceURL(ctx, device, streamURL)
}

func (c *Client) playDeviceURL(ctx context.Context, device model.Device, streamURL string) error {
	ctx, cancel := context.WithTimeout(ctx, 15*time.Second)
	defer cancel()
	if _, ok := playMusicAPIModels[device.Hardware]; ok {
		c.log().Info("小爱音箱播放指令",
			"hardware", device.Hardware,
			"api", "player_play_music",
			"url", redactedURL(streamURL),
		)
		music := map[string]any{
			"payload": map[string]any{
				"audio_type": "",
				"audio_items": []any{
					map[string]any{
						"item_id": map[string]any{
							"audio_id": audioID,
							"cp": map[string]any{
								"album_id":      "-1",
								"episode_index": 0,
								"id":            audioContent,
								"name":          "xiaowei",
							},
						},
						"stream": map[string]any{"url": streamURL},
					},
				},
				"list_params": map[string]any{
					"listId":          "-1",
					"loadmore_offset": 0,
					"origin":          "xiaowei",
					"type":            "MUSIC",
				},
			},
			"play_behavior": "REPLACE_ALL",
		}
		musicJSON, _ := json.Marshal(music)
		_, err := c.ubusRequest(ctx, device.DeviceID, "player_play_music", "mediaplayer", map[string]any{
			"startaudioid": audioID,
			"music":        string(musicJSON),
		})
		return err
	}
	_, err := c.ubusRequest(ctx, device.DeviceID, "player_play_url", "mediaplayer", map[string]any{
		"url":   streamURL,
		"type":  2,
		"media": "app_ios",
	})
	c.log().Info("小爱音箱播放指令",
		"hardware", device.Hardware,
		"api", "player_play_url",
		"url", redactedURL(streamURL),
		"error", func() string {
			if err != nil {
				return err.Error()
			}
			return ""
		}(),
	)
	return err
}

var fadeStepDelay = 40 * time.Millisecond

// PlayURLFade pushes a stream URL to the speaker, optionally fading the device
// volume down before the switch and back up afterwards. The original device
// volume is always restored, even when playback or the caller's context fails.
func (c *Client) PlayURLFade(ctx context.Context, did, streamURL string, fade bool) error {
	device, err := c.deviceByDID(ctx, did)
	if err != nil {
		return err
	}
	if !fade || !c.fadeEnabledValue() {
		return c.playDeviceURL(ctx, device, streamURL)
	}
	logger := c.log()
	original, ok := c.deviceVolume(ctx, device)
	if !ok || original <= 1 {
		reason := "设备音量过低"
		if !ok {
			reason = "未读取到设备音量"
		}
		logger.Info("小爱音箱跳过渐入渐出", "hardware", device.Hardware, "reason", reason, "volume", original)
		return c.playDeviceURL(ctx, device, streamURL)
	}
	low := original / 5
	if low < 1 {
		low = 1
	}
	if low >= original {
		low = original - 1
	}
	changed := false
	restore := func() {
		if !changed {
			return
		}
		restoreCtx, cancel := context.WithTimeout(context.Background(), 6*time.Second)
		defer cancel()
		if err := c.setVolumeDevice(restoreCtx, device, original); err != nil {
			logger.Warn("恢复小爱音箱音量失败", "hardware", device.Hardware, "volume", original, "error", err.Error())
			return
		}
		changed = false
		logger.Info("已恢复小爱音箱音量", "hardware", device.Hardware, "volume", original)
	}
	logger.Info("小爱音箱渐入渐出开始", "hardware", device.Hardware, "volume", original, "low_volume", low)

	for _, volume := range fadeVolumes(original, low, 2) {
		if err := ctx.Err(); err != nil {
			logger.Warn("小爱音箱淡出被取消", "hardware", device.Hardware, "error", err.Error())
			restore()
			return err
		}
		changed = true
		if err := c.setVolumeDevice(ctx, device, volume); err != nil {
			logger.Warn("小爱音箱设置淡出音量失败，回退直接播放",
				"hardware", device.Hardware, "volume", volume, "error", err.Error())
			restore()
			return c.playDeviceURL(ctx, device, streamURL)
		}
		logger.Info("小爱音箱淡出", "hardware", device.Hardware, "volume", volume)
		if err := sleepContext(ctx, fadeStepDelay); err != nil {
			restore()
			return err
		}
	}

	if err := c.playDeviceURL(ctx, device, streamURL); err != nil {
		restore()
		return err
	}

	for _, volume := range fadeVolumes(low, original, 2) {
		if err := ctx.Err(); err != nil {
			logger.Warn("小爱音箱淡入被取消，恢复原音量", "hardware", device.Hardware, "error", err.Error())
			restore()
			return nil
		}
		if err := c.setVolumeDevice(ctx, device, volume); err != nil {
			logger.Warn("小爱音箱设置淡入音量失败，恢复原音量",
				"hardware", device.Hardware, "volume", volume, "error", err.Error())
			restore()
			return nil
		}
		logger.Info("小爱音箱淡入", "hardware", device.Hardware, "volume", volume)
		if err := sleepContext(ctx, fadeStepDelay); err != nil {
			restore()
			return nil
		}
	}
	changed = false
	logger.Info("小爱音箱渐入渐出完成", "hardware", device.Hardware, "volume", original)
	return nil
}

func fadeVolumes(from, to, steps int) []int {
	if from == to {
		return nil
	}
	if steps < 2 {
		steps = 2
	}
	out := make([]int, 0, steps)
	for i := 1; i <= steps; i++ {
		volume := from + (to-from)*i/steps
		if i == steps {
			volume = to
		}
		if volume == from {
			continue
		}
		if len(out) > 0 && out[len(out)-1] == volume {
			continue
		}
		out = append(out, volume)
	}
	return out
}

func sleepContext(ctx context.Context, delay time.Duration) error {
	if delay <= 0 {
		return ctx.Err()
	}
	timer := time.NewTimer(delay)
	defer timer.Stop()
	select {
	case <-ctx.Done():
		return ctx.Err()
	case <-timer.C:
		return nil
	}
}

func volumeFromInfo(info map[string]any) (int, bool) {
	if info == nil {
		return 0, false
	}
	value, ok := info["volume"]
	if !ok || value == nil {
		return 0, false
	}
	switch v := value.(type) {
	case float64:
		return int(v), true
	case int:
		return v, true
	case int64:
		return int(v), true
	case json.Number:
		if parsed, err := v.Int64(); err == nil {
			return int(parsed), true
		}
		if parsed, err := v.Float64(); err == nil {
			return int(parsed), true
		}
	case string:
		if parsed, err := strconv.Atoi(strings.TrimSpace(v)); err == nil {
			return parsed, true
		}
	}
	return 0, false
}

func parsePlayStatusInfo(data []byte) map[string]any {
	var wrapper struct {
		Info json.RawMessage `json:"info"`
	}
	if err := json.Unmarshal(data, &wrapper); err == nil && len(wrapper.Info) > 0 {
		infoBytes := bytes.TrimSpace(wrapper.Info)
		if len(infoBytes) > 1 && infoBytes[0] == '"' {
			var infoText string
			if err := json.Unmarshal(infoBytes, &infoText); err == nil {
				infoBytes = []byte(infoText)
			}
		}
		var info map[string]any
		if err := json.Unmarshal(infoBytes, &info); err == nil {
			return info
		}
	}
	var direct map[string]any
	if err := json.Unmarshal(data, &direct); err == nil {
		return direct
	}
	return nil
}

func (c *Client) deviceVolume(ctx context.Context, device model.Device) (int, bool) {
	mediaOrder := []string{"app_ios", "common"}
	if _, ok := commonMediaControlModels[device.Hardware]; ok {
		mediaOrder = []string{"common", "app_ios"}
	}
	for _, media := range mediaOrder {
		reqCtx, cancel := context.WithTimeout(ctx, 6*time.Second)
		data, err := c.ubusRequest(reqCtx, device.DeviceID, "player_get_play_status", "mediaplayer", map[string]any{"media": media})
		cancel()
		if err != nil {
			c.log().Warn("读取小爱音箱音量失败", "hardware", device.Hardware, "media", media, "error", err.Error())
			continue
		}
		if volume, ok := volumeFromInfo(parsePlayStatusInfo(data)); ok {
			c.log().Info("读取小爱音箱当前音量", "hardware", device.Hardware, "media", media, "volume", volume)
			return volume, true
		}
		c.log().Warn("小爱音箱状态未包含音量", "hardware", device.Hardware, "media", media)
	}
	return 0, false
}

func (c *Client) setVolumeDevice(ctx context.Context, device model.Device, volume int) error {
	if volume < 0 {
		volume = 0
	}
	if volume > 100 {
		volume = 100
	}
	media := "app_ios"
	if _, ok := commonMediaControlModels[device.Hardware]; ok {
		media = "common"
	}
	call := func(mediaType string) error {
		reqCtx, cancel := context.WithTimeout(ctx, 8*time.Second)
		defer cancel()
		_, callErr := c.ubusRequest(reqCtx, device.DeviceID, "player_set_volume", "mediaplayer", map[string]any{
			"volume": volume,
			"media":  mediaType,
		})
		return callErr
	}
	if err := call(media); err != nil {
		alternate := "app_ios"
		if media == "app_ios" {
			alternate = "common"
		}
		if retryErr := call(alternate); retryErr == nil {
			return nil
		}
		return err
	}
	return nil
}

func (c *Client) playerAction(ctx context.Context, did, action string) error {
	device, err := c.deviceByDID(ctx, did)
	if err != nil {
		return err
	}
	media := "app_ios"
	if _, ok := commonMediaControlModels[device.Hardware]; ok {
		// OH2/OH2P accept the mediaplayer command with media=common, while
		// media=app_ios is acknowledged by the proxy but ignored by the device.
		media = "common"
	}
	if err := c.playerActionMedia(ctx, device, media, action); err != nil {
		alternate := "common"
		if media == "common" {
			alternate = "app_ios"
		}
		if retryErr := c.playerActionMedia(ctx, device, alternate, action); retryErr == nil {
			return nil
		}
		return err
	}
	return nil
}

func (c *Client) playerActionMedia(ctx context.Context, device model.Device, media, action string) error {
	reqCtx, cancel := context.WithTimeout(ctx, 12*time.Second)
	defer cancel()
	_, callErr := c.ubusRequest(reqCtx, device.DeviceID, "player_play_operation", "mediaplayer", map[string]any{
		"action": action,
		"media":  media,
	})
	return callErr
}

// stopNativeTTS asks the speaker's mibrain service to cancel its own voice
// reply. This is separate from mediaplayer playback on models where the native
// assistant TTS runs in the mibrain channel.
func (c *Client) stopNativeTTS(ctx context.Context, device model.Device) error {
	reqCtx, cancel := context.WithTimeout(ctx, 1500*time.Millisecond)
	defer cancel()
	if _, err := c.ubusRequestQuiet(reqCtx, device.DeviceID, "stop_tts", "mibrain", map[string]any{}); err != nil {
		c.log().Debug("小爱原生 TTS 停止指令不可用",
			"hardware", device.Hardware,
			"error", shortText(err.Error()),
		)
		return err
	}
	return nil
}

// StopNativeVoice sends stop commands for a native XiaoAi voice reply. It
// probes playback state to report whether a reply was observed, but always
// sends the stop requests so firmware whose status field does not reflect the
// assistant TTS channel can still be interrupted. Stop requests are sent in
// parallel to every known channel: mibrain stop_tts, mediaplayer stop for
// app_ios/common, a media-less mediaplayer stop, and media_control stop.
func (c *Client) StopNativeVoice(ctx context.Context, did string, allowMedia bool) (bool, error) {
	device, err := c.deviceByDID(ctx, did)
	if err != nil {
		return false, err
	}
	stopCtx, cancelStop := context.WithTimeout(ctx, 2500*time.Millisecond)
	defer cancelStop()
	var (
		wg        sync.WaitGroup
		mu        sync.Mutex
		lastErr   error
		success   bool
		playing   bool
		statusErr error
	)
	record := func(method string, callErr error) {
		mu.Lock()
		defer mu.Unlock()
		if callErr == nil {
			success = true
			c.log().Debug("小爱原生语音停止指令成功", "method", method)
		} else {
			if lastErr == nil {
				lastErr = callErr
			}
			c.log().Debug("小爱原生语音停止指令失败", "method", method, "error", shortText(callErr.Error()))
		}
	}
	wg.Add(1)
	go func() {
		defer wg.Done()
		statusCtx, cancel := context.WithTimeout(stopCtx, 1500*time.Millisecond)
		defer cancel()
		p, err := c.nativeVoicePlaying(statusCtx, device)
		mu.Lock()
		playing, statusErr = p, err
		mu.Unlock()
	}()
	wg.Add(1)
	go func() {
		defer wg.Done()
		record("mibrain/stop_tts", c.stopNativeTTS(stopCtx, device))
	}()
	if allowMedia {
		mediaOrder := []string{"app_ios", "common"}
		if _, ok := commonMediaControlModels[device.Hardware]; ok {
			mediaOrder = []string{"common", "app_ios"}
		}
		for _, media := range mediaOrder {
			media := media
			wg.Add(1)
			go func() {
				defer wg.Done()
				_, callErr := c.ubusRequestQuiet(stopCtx, device.DeviceID, "player_play_operation", "mediaplayer", map[string]any{
					"action": "stop",
					"media":  media,
				})
				record("mediaplayer/"+media+"/stop", callErr)
			}()
		}
		wg.Add(2)
		go func() {
			defer wg.Done()
			_, callErr := c.ubusRequestQuiet(stopCtx, device.DeviceID, "player_play_operation", "mediaplayer", map[string]any{
				"action": "stop",
			})
			record("mediaplayer/stop", callErr)
		}()
		go func() {
			defer wg.Done()
			_, callErr := c.ubusRequestQuiet(stopCtx, device.DeviceID, "media_control", "mediaplayer", map[string]any{
				"player": "mediaplayer",
				"action": "stop",
			})
			record("mediaplayer/media_control/stop", callErr)
		}()
	}
	wg.Wait()
	if statusErr != nil {
		c.log().Debug("读取小爱播放状态失败，仍已发送停止请求",
			"hardware", device.Hardware, "error", shortText(statusErr.Error()))
	}
	if playing {
		c.log().Info("检测到小爱原生语音播放", "hardware", device.Hardware, "allow_media", allowMedia, "stopped", success)
	}
	if playing && success {
		return true, nil
	}
	if !success && lastErr != nil {
		return false, lastErr
	}
	return false, nil
}

func (c *Client) nativeVoicePlaying(ctx context.Context, device model.Device) (bool, error) {
	mediaOrder := []string{"app_ios"}
	if _, ok := commonMediaControlModels[device.Hardware]; ok {
		mediaOrder = []string{"common", "app_ios"}
	}
	type statusResult struct {
		playing bool
		err     error
	}
	results := make(chan statusResult, len(mediaOrder))
	for _, media := range mediaOrder {
		media := media
		go func() {
			reqCtx, cancel := context.WithTimeout(ctx, 1500*time.Millisecond)
			defer cancel()
			data, err := c.ubusRequest(reqCtx, device.DeviceID, "player_get_play_status", "mediaplayer", map[string]any{"media": media})
			if err != nil {
				results <- statusResult{err: err}
				return
			}
			results <- statusResult{playing: playStatusPlaying(parsePlayStatusInfo(data))}
		}()
	}
	var lastErr error
	playing := false
	for i := 0; i < len(mediaOrder); i++ {
		result := <-results
		if result.playing {
			playing = true
		}
		if result.err != nil {
			lastErr = result.err
		}
	}
	if playing {
		return true, nil
	}
	return false, lastErr
}

func playStatusPlaying(info map[string]any) bool {
	if info == nil {
		return false
	}
	value, ok := info["status"]
	if !ok {
		return false
	}
	switch v := value.(type) {
	case float64:
		return int(v) == 1
	case int:
		return v == 1
	case int64:
		return v == 1
	case json.Number:
		if parsed, err := v.Int64(); err == nil {
			return parsed == 1
		}
	case string:
		if parsed, err := strconv.Atoi(strings.TrimSpace(v)); err == nil {
			return parsed == 1
		}
	}
	return false
}

func (c *Client) Stop(ctx context.Context, did string) error {
	device, err := c.deviceByDID(ctx, did)
	if err != nil {
		return err
	}
	c.stopNativeTTS(ctx, device)
	primary := "app_ios"
	if _, ok := commonMediaControlModels[device.Hardware]; ok {
		primary = "common"
	}
	alternate := "common"
	if primary == "common" {
		alternate = "app_ios"
	}
	// Newer OH2/OH2P firmware ignore a bare stop while playing and some
	// firmware acknowledge the alternate media namespace without acting on the
	// active stream. Send pause+stop to both media namespaces so voice stop
	// commands reliably release playback.
	anySuccess := false
	var lastErr error
	for _, media := range []string{primary, alternate} {
		pauseErr := c.playerActionMedia(ctx, device, media, "pause")
		stopErr := c.playerActionMedia(ctx, device, media, "stop")
		if pauseErr == nil || stopErr == nil {
			anySuccess = true
		}
		if stopErr != nil {
			lastErr = stopErr
		} else if pauseErr != nil {
			lastErr = pauseErr
		}
	}
	if anySuccess {
		return nil
	}
	if lastErr != nil {
		return lastErr
	}
	return errors.New("停止小爱音箱失败")
}

func (c *Client) Pause(ctx context.Context, did string) error {
	return c.playerAction(ctx, did, "pause")
}

func (c *Client) Resume(ctx context.Context, did string) error {
	return c.playerAction(ctx, did, "play")
}

// SetVolume changes speaker volume (0-100).
func (c *Client) SetVolume(ctx context.Context, did string, volume int) error {
	device, err := c.deviceByDID(ctx, did)
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(ctx, 12*time.Second)
	defer cancel()
	return c.setVolumeDevice(ctx, device, volume)
}

// TTS asks the speaker to speak text.
func (c *Client) TTS(ctx context.Context, did, text string) error {
	device, err := c.deviceByDID(ctx, did)
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(ctx, 12*time.Second)
	defer cancel()
	if cmd, ok := ttsMiotCommands[strings.ToUpper(strings.TrimSpace(device.Hardware))]; ok {
		if err := c.miotAction(ctx, device.DID, cmd[0], cmd[1], []any{text}); err != nil {
			return fmt.Errorf("小爱音箱播报失败: %w", err)
		}
		return nil
	}
	_, err = c.ubusRequest(ctx, device.DeviceID, "text_to_speech", "mibrain", map[string]any{
		"text": text,
	})
	return err
}

// PlayerStatus returns the parsed player_get_play_status info map.
func (c *Client) PlayerStatus(ctx context.Context, did string) (map[string]any, error) {
	device, err := c.deviceByDID(ctx, did)
	if err != nil {
		return nil, err
	}
	ctx, cancel := context.WithTimeout(ctx, 12*time.Second)
	defer cancel()
	data, err := c.ubusRequest(ctx, device.DeviceID, "player_get_play_status", "mediaplayer", map[string]any{"media": "app_ios"})
	if err != nil {
		return nil, err
	}
	if info := parsePlayStatusInfo(data); info != nil {
		return info, nil
	}
	return map[string]any{"raw": string(data)}, nil
}
