package xiaomi

import (
	"bytes"
	"context"
	"crypto/hmac"
	"crypto/md5"
	cryptorand "crypto/rand"
	"crypto/sha1"
	"crypto/sha256"
	"encoding/base64"
	"encoding/binary"
	"encoding/hex"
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
	miioBase = "https://api.io.mi.com/app"
	// Newer MiHome client UA; the old UA can be rejected by
	// /home/device_list with client withdraw.
	miioUA = "iOS-18.5-9.6.603-iPhone12,3--D7744744F7AF32F0544445285880DD63E47D9BE9-8816080-84A3F44E137B71AE-iPhone"
)

// ttsMiotCommands maps speaker hardware to the MIoT play-text action
// (siid, aiid). OH2 and OH2P do not speak via the MiNA mibrain
// text_to_speech channel; play-text works and also interrupts a native reply
// that is currently playing.
var ttsMiotCommands = map[string][2]int{
	"OH2":   {5, 3},
	"OH2P":  {7, 3},
	"LX06":  {5, 1},
	"S12":   {5, 1},
	"L15A":  {7, 3},
	"LX5A":  {5, 1},
	"LX01":  {5, 1},
	"LX05":  {5, 1},
	"X10A":  {7, 3},
	"L17A":  {7, 3},
	"ASX4B": {5, 3},
	"L06A":  {5, 1},
	"L05B":  {5, 3},
	"L05C":  {5, 3},
	"X6A":   {7, 3},
	"X08E":  {7, 3},
	"L09A":  {3, 1},
	"LX04":  {5, 1},
}

// TTSInterruptsNativeReply reports whether this hardware uses MIoT play-text
// for TTS, which interrupts a native XiaoAi reply that is currently playing.
func TTSInterruptsNativeReply(hardware string) bool {
	_, ok := ttsMiotCommands[strings.ToUpper(strings.TrimSpace(hardware))]
	return ok
}

// WarmupTTS opens the MIoT token/HTTP connection path used for play-text and
// play-control pause so the first voice command is not slowed down by TLS and
// login setup.
func (c *Client) WarmupTTS(ctx context.Context, did string) error {
	device, err := c.deviceByDID(ctx, did)
	if err != nil {
		return err
	}
	if _, ok := ttsMiotCommands[strings.ToUpper(strings.TrimSpace(device.Hardware))]; !ok {
		return nil
	}
	warmCtx, cancel := context.WithTimeout(ctx, 15*time.Second)
	defer cancel()
	auth, err := c.ensureMiioAuth(warmCtx)
	if err != nil {
		return err
	}
	return c.miioRequest(warmCtx, auth, "/miotspec/prop/get", map[string]any{
		"params": []map[string]any{{"did": device.DID, "siid": 2, "piid": 1}},
	})
}

// PauseNativeVoice silently pauses the speaker's current native assistant
// output via the MIoT play-control pause action when the hardware exposes it.
func (c *Client) PauseNativeVoice(ctx context.Context, did string) (bool, error) {
	device, err := c.deviceByDID(ctx, did)
	if err != nil {
		return false, err
	}
	cmd, ok := pauseMiotCommands[strings.ToUpper(strings.TrimSpace(device.Hardware))]
	if !ok {
		return false, nil
	}
	if err := c.miotAction(ctx, device.DID, cmd[0], cmd[1], []any{}); err != nil {
		return true, err
	}
	return true, nil
}

// pauseMiotCommands maps hardware to the MIoT play-control pause action.
var pauseMiotCommands = map[string][2]int{
	"OH2":  {3, 3},
	"OH2P": {3, 3},
	"LX06": {3, 2},
}

// NativeVoicePauseSupported reports whether the hardware has a MIoT
// play-control pause action that can silently stop a native reply.
func NativeVoicePauseSupported(hardware string) bool {
	_, ok := pauseMiotCommands[strings.ToUpper(strings.TrimSpace(hardware))]
	return ok
}

type miioAuth struct {
	UserID       string
	DeviceID     string
	Ssecurity    string
	ServiceToken string
}

// loginForService performs the Xiaomi account login for one service SID
// (for example xiaomiio) using the saved passToken first and falling back to
// account/password when needed.
func (c *Client) loginForService(ctx context.Context, sid string, current token, account, password string) (loginReply, string, error) {
	logger := c.log()
	jar, err := cookiejar.New(nil)
	if err != nil {
		return loginReply{}, "", err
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

	reply, err := getJSON(accountBase + "/pass/serviceLogin?sid=" + url.QueryEscape(sid) + "&_json=true")
	if err != nil {
		logger.Warn("小米 serviceLogin 请求失败", "sid", sid, "stage", "serviceLogin", "error", err.Error())
		return loginReply{}, "", fmt.Errorf("小米登录请求失败: %w", err)
	}
	if reply.Code != 0 || len(reply.missingAuthFields()) > 0 {
		if account == "" || password == "" {
			logger.Warn("小米登录需要账号密码或有效 Cookie",
				"sid", sid,
				"stage", "serviceLogin",
				"service_login_code", reply.Code,
				"security_status", reply.SecurityStatus,
				"has_pass_token", current.PassToken != "",
			)
			return loginReply{}, "", fmt.Errorf("%w: passToken 或 Cookie 已失效，请填写小米账号密码", ErrNotConfigured)
		}
		hash := md5Password(password)
		form := url.Values{}
		form.Set("_json", "true")
		form.Set("qs", reply.QS.String())
		form.Set("sid", firstNonEmpty(reply.SID.String(), sid))
		form.Set("_sign", reply.Sign.String())
		form.Set("callback", reply.Callback.String())
		form.Set("user", account)
		form.Set("hash", hash)
		req, reqErr := http.NewRequestWithContext(ctx, http.MethodPost, accountBase+"/pass/serviceLoginAuth2", strings.NewReader(form.Encode()))
		if reqErr != nil {
			return loginReply{}, "", reqErr
		}
		req.Header.Set("User-Agent", mihomeUA)
		req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
		resp, reqErr := session.Do(req)
		if reqErr != nil {
			return loginReply{}, "", fmt.Errorf("小米账号登录请求失败: %s", safeErrorText(reqErr))
		}
		data, readErr := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
		_ = resp.Body.Close()
		if readErr != nil {
			return loginReply{}, "", readErr
		}
		if resp.StatusCode != http.StatusOK {
			return loginReply{}, "", fmt.Errorf("小米账号登录返回 HTTP %d", resp.StatusCode)
		}
		reply, err = parseLoginReply(data)
		if err != nil {
			return loginReply{}, "", err
		}
		if reply.Code != 0 {
			if reply.needsVerification() {
				return loginReply{}, "", &VerifyError{
					Stage:              "serviceLoginAuth2",
					Code:               reply.Code,
					SecurityStatus:     reply.SecurityStatus,
					Reason:             shortText(reply.descText()),
					PasswordAccepted:   false,
					HasNotificationURL: reply.NotificationURL != "",
					HasCaptcha:         reply.CaptchaURL != "",
				}
			}
			return loginReply{}, "", fmt.Errorf("小米账号登录失败: %s", reply.errorText())
		}
		if missing := reply.missingAuthFields(); len(missing) > 0 {
			if reply.needsVerification() {
				reason := shortText(reply.descText())
				if reason == "" || strings.EqualFold(reason, "成功") {
					reason = "需要二次验证"
				}
				return loginReply{}, "", &VerifyError{
					Stage:              "serviceLoginAuth2",
					Code:               reply.Code,
					SecurityStatus:     reply.SecurityStatus,
					Reason:             reason,
					PasswordAccepted:   true,
					HasNotificationURL: reply.NotificationURL != "",
					HasCaptcha:         reply.CaptchaURL != "",
				}
			}
			return loginReply{}, "", fmt.Errorf("小米登录响应缺少必要字段（%s），可能触发了安全验证", strings.Join(missing, ","))
		}
	}
	if reply.UserID == "" {
		reply.UserID = current.UserID
	}
	if reply.PassToken == "" {
		reply.PassToken = current.PassToken
	}
	nsec := "nonce=" + reply.Nonce.String() + "&" + reply.Ssecurity
	digest := sha1.Sum([]byte(nsec))
	clientSign := base64.StdEncoding.EncodeToString(digest[:])
	sep := "&"
	if !strings.Contains(reply.Location, "?") {
		sep = "?"
	}
	tokenReq, err := http.NewRequestWithContext(ctx, http.MethodGet, reply.Location+sep+"clientSign="+url.QueryEscape(clientSign), nil)
	if err != nil {
		return loginReply{}, "", err
	}
	tokenReq.Header.Set("User-Agent", mihomeUA)
	tokenResp, err := session.Do(tokenReq)
	if err != nil {
		return loginReply{}, "", fmt.Errorf("获取小米服务令牌失败: %s", safeErrorText(err))
	}
	_, _ = io.Copy(io.Discard, io.LimitReader(tokenResp.Body, 1<<20))
	_ = tokenResp.Body.Close()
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
		return loginReply{}, "", errors.New("小米登录成功但未返回 serviceToken")
	}
	return reply, serviceToken, nil
}

func md5Password(password string) string {
	// Kept in one place for both account login paths.
	hash := md5.Sum([]byte(password))
	return strings.ToUpper(hex.EncodeToString(hash[:]))
}

func (c *Client) ensureMiioAuth(ctx context.Context) (miioAuth, error) {
	build := func(tok token) (miioAuth, bool) {
		if tok.UserID == "" || tok.miioServiceToken() == "" || tok.miioSsecurity() == "" {
			return miioAuth{}, false
		}
		return miioAuth{
			UserID:       tok.UserID.String(),
			DeviceID:     tok.DeviceID,
			Ssecurity:    tok.miioSsecurity(),
			ServiceToken: tok.miioServiceToken(),
		}, true
	}
	c.mu.RLock()
	auth, ok := build(c.token)
	account, password := c.account, c.password
	c.mu.RUnlock()
	if ok {
		return auth, nil
	}
	c.miioMu.Lock()
	defer c.miioMu.Unlock()
	c.mu.RLock()
	tok := c.token
	account, password = c.account, c.password
	c.mu.RUnlock()
	if auth, ok := build(tok); ok {
		return auth, nil
	}
	if account == "" && password == "" && tok.PassToken == "" {
		return miioAuth{}, fmt.Errorf("%w: 未配置小米账号或登录 Cookie", ErrNotConfigured)
	}
	if tok.DeviceID == "" {
		tok.DeviceID = randomString(16)
	}
	loginCtx, cancel := context.WithTimeout(ctx, 22*time.Second)
	defer cancel()
	reply, serviceToken, err := c.loginForService(loginCtx, "xiaomiio", tok, account, password)
	if err != nil {
		return miioAuth{}, fmt.Errorf("登录小米 MIoT 服务失败: %w", err)
	}
	userID := reply.UserID.String()
	if userID == "" {
		userID = tok.UserID.String()
	}
	c.mu.Lock()
	if c.token.DeviceID == "" {
		c.token.DeviceID = tok.DeviceID
	}
	if c.token.UserID == "" && userID != "" {
		c.token.UserID = flexString(userID)
	}
	if c.token.PassToken == "" && reply.PassToken != "" {
		c.token.PassToken = reply.PassToken
	}
	c.token.Xiaomiio = []string{reply.Ssecurity, serviceToken}
	c.saveTokenLocked()
	deviceID := c.token.DeviceID
	c.mu.Unlock()
	c.log().Info("小米 MIoT 服务登录成功",
		"has_user_id", userID != "",
		"service_token_len", len(serviceToken),
	)
	return miioAuth{UserID: userID, DeviceID: deviceID, Ssecurity: reply.Ssecurity, ServiceToken: serviceToken}, nil
}

func (c *Client) clearMiioToken() {
	c.mu.Lock()
	c.token.Xiaomiio = nil
	c.saveTokenLocked()
	c.mu.Unlock()
}

func (c *Client) miotAction(ctx context.Context, did string, siid, aiid int, args []any) error {
	if args == nil {
		args = []any{}
	}
	payload := map[string]any{
		"params": map[string]any{
			"did":  did,
			"siid": siid,
			"aiid": aiid,
			"in":   args,
		},
	}
	result, err := c.miioCall(ctx, "/miotspec/action", payload)
	if err != nil {
		return err
	}
	return miioResultObjectError(result)
}

// miioCall runs a signed MIoT request, refreshing the miio login once when
// the service reports an authentication failure. It returns the raw JSON
// "result" field from the response envelope.
func (c *Client) miioCall(ctx context.Context, uri string, payload any) (json.RawMessage, error) {
	var lastErr error
	for attempt := 0; attempt < 2; attempt++ {
		auth, err := c.ensureMiioAuth(ctx)
		if err != nil {
			return nil, err
		}
		result, err := c.miioSignedRequest(ctx, auth, uri, payload)
		if err == nil {
			return result, nil
		}
		lastErr = err
		if attempt == 1 || !isMiioAuthError(err) {
			return nil, err
		}
		c.clearMiioToken()
	}
	if lastErr != nil {
		return nil, lastErr
	}
	return nil, errors.New("小米 MIoT 请求失败")
}

func isMiioAuthError(err error) bool {
	if err == nil {
		return false
	}
	text := strings.ToLower(err.Error())
	return strings.Contains(text, "http 401") || strings.Contains(text, "code=401") ||
		strings.Contains(text, "70016") || strings.Contains(text, "auth") || strings.Contains(text, "登录")
}

func (c *Client) miioRequest(ctx context.Context, auth miioAuth, uri string, payload any) error {
	result, err := c.miioSignedRequest(ctx, auth, uri, payload)
	if err != nil {
		return err
	}
	return miioResultObjectError(result)
}

func miioResultObjectError(result json.RawMessage) error {
	trimmed := bytes.TrimSpace(result)
	if len(trimmed) == 0 || trimmed[0] != '{' {
		return nil
	}
	var body struct {
		Code    int    `json:"code"`
		Message string `json:"message"`
		Msg     string `json:"msg"`
	}
	if err := json.Unmarshal(trimmed, &body); err == nil && body.Code != 0 {
		return fmt.Errorf("小米 MIoT 执行失败 code=%d: %s", body.Code, shortText(firstNonEmpty(body.Message, body.Msg, "unknown")))
	}
	return nil
}

// miioSignedRequest performs one signed MIoT POST and validates the response
// envelope. It returns the raw "result" value without interpreting it.
func (c *Client) miioSignedRequest(ctx context.Context, auth miioAuth, uri string, payload any) (json.RawMessage, error) {
	dataBytes, err := json.Marshal(payload)
	if err != nil {
		return nil, err
	}
	data := string(dataBytes)
	nonceRaw := make([]byte, 12)
	if _, err := cryptorand.Read(nonceRaw[:8]); err != nil {
		return nil, err
	}
	binary.BigEndian.PutUint32(nonceRaw[8:], uint32(time.Now().Unix()/60))
	nonce := base64.StdEncoding.EncodeToString(nonceRaw)
	secBytes, err := base64.StdEncoding.DecodeString(auth.Ssecurity)
	if err != nil {
		return nil, fmt.Errorf("解析小米 MIoT 登录凭据失败: %w", err)
	}
	nonceBytes, err := base64.StdEncoding.DecodeString(nonce)
	if err != nil {
		return nil, err
	}
	nonceHash := sha256.New()
	nonceHash.Write(secBytes)
	nonceHash.Write(nonceBytes)
	snonce := base64.StdEncoding.EncodeToString(nonceHash.Sum(nil))
	snonceKey, err := base64.StdEncoding.DecodeString(snonce)
	if err != nil {
		return nil, err
	}
	msg := uri + "&" + snonce + "&" + nonce + "&data=" + data
	mac := hmac.New(sha256.New, snonceKey)
	mac.Write([]byte(msg))
	form := url.Values{}
	form.Set("_nonce", nonce)
	form.Set("data", data)
	form.Set("signature", base64.StdEncoding.EncodeToString(mac.Sum(nil)))
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, miioBase+uri, strings.NewReader(form.Encode()))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	req.Header.Set("User-Agent", miioUA)
	req.Header.Set("x-xiaomi-protocal-flag-cli", "PROTOCAL-HTTP2")
	req.Header.Set("Cookie", fmt.Sprintf("userId=%s; serviceToken=%s; PassportDeviceId=%s",
		auth.UserID, auth.ServiceToken, auth.DeviceID))
	resp, err := c.transport.Do(req)
	if err != nil {
		return nil, fmt.Errorf("小米 MIoT 请求失败: %s", safeErrorText(err))
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(io.LimitReader(resp.Body, 2<<20))
	if err != nil {
		return nil, fmt.Errorf("读取小米 MIoT 响应失败: %s", safeErrorText(err))
	}
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("小米 MIoT 接口返回 HTTP %d", resp.StatusCode)
	}
	var env struct {
		Code    int             `json:"code"`
		Message string          `json:"message"`
		Result  json.RawMessage `json:"result"`
	}
	if err := json.Unmarshal(body, &env); err != nil {
		return nil, fmt.Errorf("解析小米 MIoT 响应失败: %w", err)
	}
	if env.Code != 0 {
		return nil, fmt.Errorf("小米 MIoT 接口错误 code=%d: %s", env.Code, shortText(firstNonEmpty(env.Message, "unknown")))
	}
	if len(env.Result) == 0 {
		return nil, nil
	}
	return append(json.RawMessage(nil), env.Result...), nil
}
