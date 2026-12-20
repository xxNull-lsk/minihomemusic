package xiaomi

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/cookiejar"
	"net/url"
	"strings"
	"time"
)

const (
	qrUA      = "Mozilla/5.0 (Linux; Android 15; 23046RP50C Build/AP3A) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36"
	qrExpires = 120 * time.Second
)

// QRStart is returned when a MiJia QR login session is created.
type QRStart struct {
	ID        string `json:"id"`
	QRURL     string `json:"qr_url"`
	ExpiresIn int    `json:"expires_in"`
}

// QRStatus reports the current state of a QR login session:
// pending, authenticated, expired or error.
type QRStatus struct {
	Status  string `json:"status"`
	Message string `json:"message,omitempty"`
}

type qrSession struct {
	id        string
	qrURL     string
	lpURL     string
	status    string
	message   string
	createdAt time.Time
}

type qrInitReply struct {
	Code        int    `json:"code"`
	Desc        string `json:"desc"`
	Description string `json:"description"`
	Message     string `json:"message"`
	LoginURL    string `json:"loginUrl"`
	QR          string `json:"qr"`
	LP          string `json:"lp"`
}

func (r qrInitReply) errorText() string {
	for _, candidate := range []string{r.Desc, r.Description, r.Message} {
		if strings.TrimSpace(candidate) != "" {
			return strings.TrimSpace(candidate)
		}
	}
	return fmt.Sprintf("code=%d", r.Code)
}

func parsePrefixedJSON(data []byte, dst any) error {
	data = bytes.TrimSpace(data)
	if idx := bytes.Index(data, []byte("&&&START&&&")); idx >= 0 {
		data = data[idx+len("&&&START&&&"):]
	}
	if idx := bytes.IndexByte(data, '{'); idx > 0 {
		data = data[idx:]
	}
	return json.Unmarshal(data, dst)
}

func absoluteHTTPURL(base, raw string) string {
	raw = strings.TrimSpace(raw)
	if raw == "" || strings.HasPrefix(raw, "http://") || strings.HasPrefix(raw, "https://") || strings.HasPrefix(raw, "data:") {
		return raw
	}
	baseURL, err := url.Parse(base)
	if err != nil {
		return raw
	}
	ref, err := url.Parse(raw)
	if err != nil {
		return raw
	}
	return baseURL.ResolveReference(ref).String()
}

func (c *Client) qrHTTPClient(jar http.CookieJar) *http.Client {
	transport := c.transport.Transport
	if base, ok := transport.(*http.Transport); ok && base != nil {
		clone := base.Clone()
		// The long-poll request intentionally holds the connection open until
		// the user scans the QR code (about 120 seconds).
		clone.ResponseHeaderTimeout = 150 * time.Second
		transport = clone
	}
	return &http.Client{Transport: transport, Jar: jar}
}

func qrHeaders(req *http.Request) {
	req.Header.Set("User-Agent", qrUA)
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	req.Header.Set("Connection", "keep-alive")
}

func (c *Client) updateQR(id, status, message string) {
	c.qrMu.Lock()
	if session, ok := c.qrSessions[id]; ok {
		session.status = status
		session.message = message
	}
	c.qrMu.Unlock()
}

// StartQRLogin creates a MiJia QR login session. The returned QR URL renders
// a PNG; a background goroutine waits for the MiJia App scan and then finishes
// the Xiaomi login and stores the refreshed .mi.token.
func (c *Client) StartQRLogin(ctx context.Context) (QRStart, error) {
	ctx, cancel := context.WithTimeout(ctx, 20*time.Second)
	defer cancel()
	logger := c.log()

	jar, err := cookiejar.New(nil)
	if err != nil {
		return QRStart{}, err
	}
	client := c.qrHTTPClient(jar)
	accountURL, _ := url.Parse(accountBase + "/")
	deviceID := randomString(16)
	passO := randomString(16)
	jar.SetCookies(accountURL, []*http.Cookie{
		{Name: "deviceId", Value: deviceID, Path: "/"},
		{Name: "pass_o", Value: passO, Path: "/"},
		{Name: "uLocale", Value: "zh_CN", Path: "/"},
	})

	serviceURL := accountBase + "/pass/serviceLogin?_json=true&sid=mijia&_locale=zh_CN"
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, serviceURL, nil)
	if err != nil {
		return QRStart{}, err
	}
	qrHeaders(req)
	resp, err := client.Do(req)
	if err != nil {
		safe := safeErrorText(err)
		logger.Warn("米家扫码登录初始化请求失败", "stage", "qrServiceLogin", "error", safe)
		return QRStart{}, fmt.Errorf("米家登录初始化失败: %s", safe)
	}
	body, readErr := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	_ = resp.Body.Close()
	if readErr != nil {
		return QRStart{}, fmt.Errorf("读取米家登录初始化响应失败: %s", safeErrorText(readErr))
	}
	if resp.StatusCode != http.StatusOK {
		logger.Warn("米家扫码登录初始化返回异常 HTTP 状态", "stage", "qrServiceLogin", "http_status", resp.StatusCode)
		return QRStart{}, fmt.Errorf("米家登录初始化返回 HTTP %d", resp.StatusCode)
	}
	var serviceReply loginReply
	if err := parsePrefixedJSON(body, &serviceReply); err != nil {
		return QRStart{}, fmt.Errorf("解析米家登录初始化响应失败: %s", safeErrorText(err))
	}
	logger.Info("米家扫码登录 serviceLogin 响应", serviceReply.logAttrs()...)
	if strings.TrimSpace(serviceReply.Location) == "" {
		return QRStart{}, fmt.Errorf("米家登录初始化失败: %s", shortText(serviceReply.errorText()))
	}

	location, err := url.Parse(serviceReply.Location)
	if err != nil {
		return QRStart{}, fmt.Errorf("解析米家登录跳转地址失败: %s", safeErrorText(err))
	}
	params := location.Query()
	params.Set("theme", "")
	params.Set("bizDeviceType", "")
	params.Set("_hasLogo", "false")
	params.Set("_qrsize", "240")
	params.Set("_dc", fmt.Sprintf("%d", time.Now().UnixMilli()))
	loginURL := accountBase + "/longPolling/loginUrl?" + params.Encode()

	req, err = http.NewRequestWithContext(ctx, http.MethodGet, loginURL, nil)
	if err != nil {
		return QRStart{}, err
	}
	qrHeaders(req)
	resp, err = client.Do(req)
	if err != nil {
		safe := safeErrorText(err)
		logger.Warn("获取米家登录二维码失败", "stage", "qrLoginUrl", "error", safe)
		return QRStart{}, fmt.Errorf("获取米家登录二维码失败: %s", safe)
	}
	body, readErr = io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	_ = resp.Body.Close()
	if readErr != nil {
		return QRStart{}, fmt.Errorf("读取米家登录二维码响应失败: %s", safeErrorText(readErr))
	}
	if resp.StatusCode != http.StatusOK {
		logger.Warn("米家登录二维码接口返回异常 HTTP 状态", "stage", "qrLoginUrl", "http_status", resp.StatusCode)
		return QRStart{}, fmt.Errorf("获取米家登录二维码返回 HTTP %d", resp.StatusCode)
	}
	var init qrInitReply
	if err := parsePrefixedJSON(body, &init); err != nil {
		return QRStart{}, fmt.Errorf("解析米家登录二维码响应失败: %s", safeErrorText(err))
	}
	if init.Code != 0 {
		logger.Warn("米家登录二维码接口返回错误", "stage", "qrLoginUrl", "code", init.Code, "message", shortText(init.errorText()))
		return QRStart{}, fmt.Errorf("获取米家登录二维码失败: %s", shortText(init.errorText()))
	}
	qrURL := absoluteHTTPURL(accountBase+"/", init.QR)
	lpURL := absoluteHTTPURL(accountBase+"/", init.LP)
	if qrURL == "" || lpURL == "" {
		logger.Warn("米家登录二维码响应缺少字段", "stage", "qrLoginUrl", "has_qr", init.QR != "", "has_lp", init.LP != "")
		return QRStart{}, errors.New("米家登录二维码响应缺少 qr 或 lp 字段")
	}

	id := randomString(24)
	now := time.Now()
	c.qrMu.Lock()
	for sessionID, session := range c.qrSessions {
		if now.Sub(session.createdAt) > 10*time.Minute || session.status != "pending" {
			delete(c.qrSessions, sessionID)
		}
	}
	c.qrSessions[id] = &qrSession{
		id:        id,
		qrURL:     qrURL,
		lpURL:     lpURL,
		status:    "pending",
		message:   "等待米家 App 扫码",
		createdAt: now,
	}
	c.qrMu.Unlock()

	logger.Info("米家扫码登录会话已创建", "session", id, "expires_seconds", int(qrExpires.Seconds()))
	go c.finishQRLogin(id, lpURL, deviceID)
	return QRStart{ID: id, QRURL: qrURL, ExpiresIn: int(qrExpires.Seconds())}, nil
}

func (c *Client) finishQRLogin(id, lpURL, deviceID string) {
	logger := c.log()
	ctx, cancel := context.WithTimeout(context.Background(), 135*time.Second)
	defer cancel()

	jar, _ := cookiejar.New(nil)
	client := c.qrHTTPClient(jar)
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, lpURL, nil)
	if err != nil {
		c.updateQR(id, "error", "构造米家扫码轮询请求失败")
		return
	}
	qrHeaders(req)
	resp, err := client.Do(req)
	if err != nil {
		if ctx.Err() != nil {
			logger.Info("米家扫码登录等待超时", "session", id)
			c.updateQR(id, "expired", "二维码已过期，请刷新后重新扫码")
			return
		}
		safe := safeErrorText(err)
		logger.Warn("米家扫码登录轮询失败", "session", id, "error", safe)
		c.updateQR(id, "error", "等待扫码登录失败，请刷新二维码重试")
		return
	}
	body, readErr := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	_ = resp.Body.Close()
	if readErr != nil {
		logger.Warn("读取米家扫码登录结果失败", "session", id, "error", safeErrorText(readErr))
		c.updateQR(id, "error", "读取扫码结果失败，请刷新二维码重试")
		return
	}
	var pollReply loginReply
	if err := parsePrefixedJSON(body, &pollReply); err != nil {
		logger.Warn("解析米家扫码登录结果失败", "session", id, "error", safeErrorText(err))
		c.updateQR(id, "error", "解析扫码结果失败，请刷新二维码重试")
		return
	}
	logger.Info("米家扫码登录轮询响应",
		"session", id,
		"http_status", resp.StatusCode,
		"code", pollReply.Code,
		"message", shortText(pollReply.descText()),
		"has_location", pollReply.Location != "",
		"has_user_id", pollReply.UserID.String() != "",
		"has_pass_token", pollReply.PassToken != "",
	)
	if pollReply.Code != 0 || strings.TrimSpace(pollReply.Location) == "" || pollReply.UserID.String() == "" || pollReply.PassToken == "" {
		msg := shortText(pollReply.descText())
		if msg == "" {
			msg = "二维码已过期或扫码被取消"
		}
		c.updateQR(id, "error", msg+"，请刷新二维码重试")
		return
	}

	callbackURL := absoluteHTTPURL(lpURL, pollReply.Location)
	req, err = http.NewRequestWithContext(ctx, http.MethodGet, callbackURL, nil)
	if err != nil {
		c.updateQR(id, "error", "处理米家登录回调失败")
		return
	}
	qrHeaders(req)
	resp, err = client.Do(req)
	if err != nil {
		safe := safeErrorText(err)
		logger.Warn("米家扫码登录回调失败", "session", id, "error", safe)
		c.updateQR(id, "error", "处理米家登录回调失败，请刷新二维码重试")
		return
	}
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 1<<20))
	_ = resp.Body.Close()
	callbackURLParsed, _ := url.Parse(callbackURL)
	logger.Info("米家扫码登录回调完成",
		"session", id,
		"http_status", resp.StatusCode,
		"set_cookies", cookieNames(resp.Cookies()),
	)
	if callbackURLParsed != nil {
		for _, cookie := range jar.Cookies(callbackURLParsed) {
			if cookie.Name == "deviceId" && strings.TrimSpace(cookie.Value) != "" {
				deviceID = cookie.Value
			}
		}
	}

	c.mu.Lock()
	c.token.DeviceID = deviceID
	c.token.UserID = pollReply.UserID
	c.token.PassToken = pollReply.PassToken
	c.token.Micoapi = nil
	c.saveTokenLocked()
	c.mu.Unlock()

	loginCtx, loginCancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer loginCancel()
	if _, err := c.login(loginCtx, true); err != nil {
		logger.Warn("米家扫码完成但获取小米服务令牌失败", "session", id, "error", err.Error())
		c.updateQR(id, "error", "扫码完成，但获取小爱登录态失败："+err.Error())
		return
	}
	logger.Info("米家扫码登录完成", "session", id)
	c.updateQR(id, "authenticated", "扫码成功，登录已完成")
}

// QRStatus returns the state of a QR login session.
func (c *Client) QRStatus(id string) (QRStatus, error) {
	id = strings.TrimSpace(id)
	c.qrMu.Lock()
	defer c.qrMu.Unlock()
	session, ok := c.qrSessions[id]
	if !ok {
		return QRStatus{}, errors.New("扫码会话不存在或已过期，请刷新二维码")
	}
	status := session.status
	message := session.message
	if status == "pending" && time.Since(session.createdAt) > qrExpires+20*time.Second {
		status = "expired"
		message = "二维码已过期，请刷新后重新扫码"
		session.status = status
		session.message = message
	}
	return QRStatus{Status: status, Message: message}, nil
}
