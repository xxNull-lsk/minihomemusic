package server

import (
	"crypto/subtle"
	"errors"
	"fmt"
	"math"
	"net/http"
	"strings"
	"time"

	"minihomemusic/internal/auditlog"
	"minihomemusic/internal/auth"
	"minihomemusic/internal/config"
)

type authStatusDTO struct {
	Configured    bool   `json:"configured"`
	Authenticated bool   `json:"authenticated"`
	Username      string `json:"username"`
	LAN           bool   `json:"lan"`
	CSRFToken     string `json:"csrf_token"`
	ExpiresAt     string `json:"expires_at,omitempty"`
}

var errAuthAlreadyConfigured = errors.New("网页账号已初始化，请直接登录")

func authConfigured(cfg config.Config) bool {
	return strings.TrimSpace(cfg.WebUsername) != "" && strings.TrimSpace(cfg.WebPasswordHash) != ""
}

func writeAuthError(w http.ResponseWriter, status int, code, message string) {
	writeJSON(w, status, map[string]string{"error": message, "code": code})
}

func (s *Server) sessionForRequest(r *http.Request) (auth.Session, string, bool) {
	cookie, err := r.Cookie(sessionCookieName)
	if err != nil || strings.TrimSpace(cookie.Value) == "" {
		return auth.Session{}, "", false
	}
	sess, ok := s.sessions.Get(cookie.Value)
	if !ok {
		return auth.Session{}, "", false
	}
	return sess, cookie.Value, true
}

func (s *Server) setSessionCookie(w http.ResponseWriter, r *http.Request, token string) {
	http.SetCookie(w, &http.Cookie{
		Name:     sessionCookieName,
		Value:    token,
		Path:     "/",
		HttpOnly: true,
		Secure:   isHTTPSRequest(r, s.cfg.Get()),
		SameSite: http.SameSiteLaxMode,
		MaxAge:   int(auth.SessionTTL / time.Second),
	})
}

func (s *Server) clearSessionCookie(w http.ResponseWriter, r *http.Request) {
	http.SetCookie(w, &http.Cookie{
		Name:     sessionCookieName,
		Value:    "",
		Path:     "/",
		HttpOnly: true,
		Secure:   isHTTPSRequest(r, s.cfg.Get()),
		SameSite: http.SameSiteLaxMode,
		MaxAge:   -1,
		Expires:  time.Unix(1, 0),
	})
}

func (s *Server) authStatusFor(r *http.Request, sess auth.Session, authenticated bool) authStatusDTO {
	cfg := s.cfg.Get()
	status := authStatusDTO{
		Configured:    authConfigured(cfg),
		Authenticated: authenticated,
		LAN:           s.isLANRequest(r),
	}
	if authenticated {
		status.Username = sess.Username
		status.CSRFToken = sess.CSRF
		if !sess.ExpiresAt.IsZero() {
			status.ExpiresAt = sess.ExpiresAt.Format(time.RFC3339)
		}
	}
	return status
}

func (s *Server) handleAuthStatus(w http.ResponseWriter, r *http.Request) {
	sess, _, ok := s.sessionForRequest(r)
	writeJSON(w, http.StatusOK, s.authStatusFor(r, sess, ok))
}

func (s *Server) handleAuthSetup(w http.ResponseWriter, r *http.Request) {
	if !s.isLANRequest(r) {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeAuth,
			Action:  "setup",
			Status:  auditlog.StatusFailure,
			Message: "初始化网页访问账号失败：仅支持局域网访问",
			Meta:    map[string]any{"reason": "lan_only"},
		})
		writeAuthError(w, http.StatusForbidden, "lan_only", "首次初始化账号仅支持局域网访问")
		return
	}
	if authConfigured(s.cfg.Get()) {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeAuth,
			Action:  "setup",
			Status:  auditlog.StatusFailure,
			Message: "初始化网页访问账号失败：账号已初始化",
			Meta:    map[string]any{"reason": "already_configured"},
		})
		writeAuthError(w, http.StatusConflict, "already_configured", errAuthAlreadyConfigured.Error())
		return
	}
	var body struct {
		Username string `json:"username"`
		Password string `json:"password"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	username := strings.TrimSpace(body.Username)
	if err := auth.ValidateUsername(username); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	if err := auth.ValidatePassword(body.Password); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	hash, err := auth.HashPassword(body.Password)
	if err != nil {
		s.logger.Error("生成网页账号密码哈希失败", "error", err.Error())
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeAuth,
			Action:  "setup",
			Status:  auditlog.StatusFailure,
			Message: "初始化网页访问账号失败：生成密码哈希失败",
			Actor:   username,
			Meta:    map[string]any{"username": username, "reason": "hash_failed", "error": err.Error()},
		})
		writeError(w, http.StatusInternalServerError, "创建账号失败，请稍后重试")
		return
	}
	if _, err := s.cfg.Update(func(c *config.Config) error {
		if authConfigured(*c) {
			return errAuthAlreadyConfigured
		}
		c.WebUsername = username
		c.WebPasswordHash = hash
		return nil
	}); err != nil {
		if errors.Is(err, errAuthAlreadyConfigured) {
			s.recordAudit(r, auditlog.Entry{
				Type:    auditlog.TypeAuth,
				Action:  "setup",
				Status:  auditlog.StatusFailure,
				Message: "初始化网页访问账号失败：账号已初始化",
				Actor:   username,
				Meta:    map[string]any{"username": username, "reason": "already_configured"},
			})
			writeAuthError(w, http.StatusConflict, "already_configured", err.Error())
			return
		}
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeAuth,
			Action:  "setup",
			Status:  auditlog.StatusFailure,
			Message: "初始化网页访问账号失败：保存账号失败",
			Actor:   username,
			Meta:    map[string]any{"username": username, "reason": "save_failed", "error": err.Error()},
		})
		writeError(w, http.StatusInternalServerError, "保存账号失败: "+err.Error())
		return
	}
	ip := s.clientIP(r).String()
	token, sess, err := s.sessions.Create(username, ip, userAgent(r))
	if err != nil {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeAuth,
			Action:  "setup",
			Status:  auditlog.StatusFailure,
			Message: "初始化网页访问账号失败：创建登录会话失败",
			Actor:   username,
			Meta:    map[string]any{"username": username, "reason": "session_create_failed", "error": err.Error()},
		})
		writeError(w, http.StatusInternalServerError, "创建登录会话失败")
		return
	}
	s.setSessionCookie(w, r, token)
	s.logger.Info("已初始化网页访问账号", "username", username, "ip", ip)
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypeAuth,
		Action:  "setup",
		Status:  auditlog.StatusSuccess,
		Message: "初始化网页访问账号：" + username,
		Actor:   username,
		Meta:    map[string]any{"username": username},
	})
	writeJSON(w, http.StatusOK, s.authStatusFor(r, sess, true))
}

func (s *Server) handleAuthLogin(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Username string `json:"username"`
		Password string `json:"password"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	cfg := s.cfg.Get()
	if !authConfigured(cfg) {
		writeAuthError(w, http.StatusConflict, "setup_required", "尚未初始化网页访问账号，请先在局域网内完成初始化")
		return
	}
	username := strings.TrimSpace(body.Username)
	ip := s.clientIP(r).String()
	allowed, retryAfter := s.loginLimiter.Allow(ip)
	if !allowed {
		seconds := int(math.Ceil(retryAfter.Seconds()))
		if seconds < 1 {
			seconds = 1
		}
		w.Header().Set("Retry-After", fmt.Sprintf("%d", seconds))
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeAuth,
			Action:  "login",
			Status:  auditlog.StatusFailure,
			Message: "登录被限流：" + username,
			Actor:   username,
			Meta:    map[string]any{"username": username, "retry_after": seconds, "reason": "rate_limited"},
		})
		writeJSON(w, http.StatusTooManyRequests, map[string]any{
			"error":       fmt.Sprintf("登录尝试过于频繁，请在 %d 秒后重试", seconds),
			"code":        "rate_limited",
			"retry_after": seconds,
		})
		return
	}
	usernameOK := subtle.ConstantTimeCompare([]byte(cfg.WebUsername), []byte(username)) == 1
	passwordOK := false
	if cfg.WebPasswordHash != "" {
		passwordOK = auth.VerifyPassword(cfg.WebPasswordHash, body.Password)
	} else {
		auth.VerifyDummy(body.Password)
	}
	if !usernameOK || !passwordOK {
		s.loginLimiter.Fail(ip)
		s.logger.Warn("网页账号登录失败", "username", username, "ip", ip)
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeAuth,
			Action:  "login",
			Status:  auditlog.StatusFailure,
			Message: "登录失败：" + username + "（用户名或密码错误）",
			Actor:   username,
			Meta:    map[string]any{"username": username, "reason": "invalid_credentials"},
		})
		writeAuthError(w, http.StatusUnauthorized, "invalid_credentials", "用户名或密码错误")
		return
	}
	s.loginLimiter.Success(ip)
	token, sess, err := s.sessions.Create(cfg.WebUsername, ip, userAgent(r))
	if err != nil {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeAuth,
			Action:  "login",
			Status:  auditlog.StatusFailure,
			Message: "登录失败：" + username + "（创建登录会话失败）",
			Actor:   username,
			Meta:    map[string]any{"username": username, "reason": "session_create_failed", "error": err.Error()},
		})
		writeError(w, http.StatusInternalServerError, "创建登录会话失败")
		return
	}
	s.setSessionCookie(w, r, token)
	s.logger.Info("网页账号登录成功", "username", cfg.WebUsername, "ip", ip)
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypeAuth,
		Action:  "login",
		Status:  auditlog.StatusSuccess,
		Message: "登录成功：" + username,
		Actor:   username,
		Meta:    map[string]any{"username": username},
	})
	writeJSON(w, http.StatusOK, s.authStatusFor(r, sess, true))
}

func (s *Server) handleAuthLogout(w http.ResponseWriter, r *http.Request) {
	ctx, ok := authFromRequest(r)
	if !ok {
		writeAuthError(w, http.StatusUnauthorized, "unauthorized", "请先登录")
		return
	}
	s.sessions.Revoke(ctx.token)
	s.clearSessionCookie(w, r)
	s.logger.Info("网页账号已退出登录", "username", ctx.session.Username, "ip", s.clientIP(r).String())
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypeAuth,
		Action:  "logout",
		Status:  auditlog.StatusSuccess,
		Message: "退出登录：" + ctx.session.Username,
		Actor:   ctx.session.Username,
	})
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

func (s *Server) handleAuthLogoutAll(w http.ResponseWriter, r *http.Request) {
	ctx, ok := authFromRequest(r)
	if !ok {
		writeAuthError(w, http.StatusUnauthorized, "unauthorized", "请先登录")
		return
	}
	s.sessions.RevokeAll()
	s.clearSessionCookie(w, r)
	s.logger.Info("网页账号已退出全部设备", "username", ctx.session.Username, "ip", s.clientIP(r).String())
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypeAuth,
		Action:  "logout_all",
		Status:  auditlog.StatusSuccess,
		Message: "退出全部设备登录：" + ctx.session.Username,
		Actor:   ctx.session.Username,
	})
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

func (s *Server) handleAuthSessions(w http.ResponseWriter, r *http.Request) {
	ctx, ok := authFromRequest(r)
	if !ok {
		writeAuthError(w, http.StatusUnauthorized, "unauthorized", "请先登录")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"sessions": s.sessions.List(ctx.token)})
}

func (s *Server) handleAuthSessionRevoke(w http.ResponseWriter, r *http.Request) {
	ctx, ok := authFromRequest(r)
	if !ok {
		writeAuthError(w, http.StatusUnauthorized, "unauthorized", "请先登录")
		return
	}
	var body struct {
		ID string `json:"id"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	found, current := s.sessions.RevokeByID(ctx.token, body.ID)
	if !found {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeAuth,
			Action:  "session_revoke",
			Status:  auditlog.StatusFailure,
			Message: "撤销登录会话失败：会话不存在或已过期",
			Actor:   ctx.session.Username,
			Meta:    map[string]any{"session_id": body.ID, "reason": "not_found"},
		})
		writeError(w, http.StatusNotFound, "会话不存在或已过期")
		return
	}
	if current {
		s.clearSessionCookie(w, r)
	}
	s.logger.Info("已撤销网页登录会话", "username", ctx.session.Username, "current", current, "ip", s.clientIP(r).String())
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypeAuth,
		Action:  "session_revoke",
		Status:  auditlog.StatusSuccess,
		Message: "撤销登录会话",
		Actor:   ctx.session.Username,
		Meta:    map[string]any{"session_id": body.ID, "current": current},
	})
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

func (s *Server) handleAuthAccountUpdate(w http.ResponseWriter, r *http.Request) {
	ctx, ok := authFromRequest(r)
	if !ok {
		writeAuthError(w, http.StatusUnauthorized, "unauthorized", "请先登录")
		return
	}
	var body struct {
		CurrentPassword string  `json:"current_password"`
		Username        *string `json:"username"`
		NewPassword     string  `json:"new_password"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	cfg := s.cfg.Get()
	if !authConfigured(cfg) {
		writeAuthError(w, http.StatusConflict, "setup_required", "尚未初始化网页访问账号")
		return
	}
	ip := s.clientIP(r).String()
	allowed, retryAfter := s.loginLimiter.Allow(ip)
	if !allowed {
		seconds := int(math.Ceil(retryAfter.Seconds()))
		if seconds < 1 {
			seconds = 1
		}
		w.Header().Set("Retry-After", fmt.Sprintf("%d", seconds))
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeAuth,
			Action:  "account_update",
			Status:  auditlog.StatusFailure,
			Message: "更新网页账号安全信息失败：操作过于频繁",
			Actor:   ctx.session.Username,
			Meta:    map[string]any{"username": ctx.session.Username, "retry_after": seconds, "reason": "rate_limited"},
		})
		writeJSON(w, http.StatusTooManyRequests, map[string]any{
			"error":       fmt.Sprintf("尝试过于频繁，请在 %d 秒后重试", seconds),
			"code":        "rate_limited",
			"retry_after": seconds,
		})
		return
	}
	if strings.TrimSpace(body.CurrentPassword) == "" {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeAuth,
			Action:  "account_update",
			Status:  auditlog.StatusFailure,
			Message: "更新网页账号安全信息失败：请输入当前密码",
			Actor:   ctx.session.Username,
			Meta:    map[string]any{"username": ctx.session.Username, "reason": "validation_failed"},
		})
		writeError(w, http.StatusBadRequest, "请输入当前密码")
		return
	}
	if !auth.VerifyPassword(cfg.WebPasswordHash, body.CurrentPassword) {
		s.loginLimiter.Fail(ip)
		s.logger.Warn("网页账号修改校验失败", "username", ctx.session.Username, "ip", ip)
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeAuth,
			Action:  "account_update",
			Status:  auditlog.StatusFailure,
			Message: "更新网页账号安全信息失败：当前密码不正确",
			Actor:   ctx.session.Username,
			Meta:    map[string]any{"username": ctx.session.Username, "reason": "invalid_current_password"},
		})
		writeError(w, http.StatusBadRequest, "当前密码不正确")
		return
	}
	nextUsername := cfg.WebUsername
	if body.Username != nil {
		nextUsername = strings.TrimSpace(*body.Username)
		if err := auth.ValidateUsername(nextUsername); err != nil {
			s.recordAudit(r, auditlog.Entry{
				Type:    auditlog.TypeAuth,
				Action:  "account_update",
				Status:  auditlog.StatusFailure,
				Message: "更新网页账号安全信息失败：用户名格式无效",
				Actor:   ctx.session.Username,
				Meta:    map[string]any{"username": nextUsername, "reason": "validation_failed", "error": err.Error()},
			})
			writeError(w, http.StatusBadRequest, err.Error())
			return
		}
	}
	usernameChanged := nextUsername != cfg.WebUsername
	passwordChanged := body.NewPassword != ""
	if !usernameChanged && !passwordChanged {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeAuth,
			Action:  "account_update",
			Status:  auditlog.StatusFailure,
			Message: "更新网页账号安全信息失败：没有需要修改的账号信息",
			Actor:   ctx.session.Username,
			Meta:    map[string]any{"username": nextUsername, "reason": "no_changes"},
		})
		writeError(w, http.StatusBadRequest, "没有需要修改的账号信息")
		return
	}
	var nextHash string
	if passwordChanged {
		if err := auth.ValidatePassword(body.NewPassword); err != nil {
			s.recordAudit(r, auditlog.Entry{
				Type:    auditlog.TypeAuth,
				Action:  "account_update",
				Status:  auditlog.StatusFailure,
				Message: "更新网页账号安全信息失败：新密码不符合要求",
				Actor:   ctx.session.Username,
				Meta:    map[string]any{"username": nextUsername, "reason": "validation_failed", "error": err.Error()},
			})
			writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		hash, err := auth.HashPassword(body.NewPassword)
		if err != nil {
			s.logger.Error("生成网页账号密码哈希失败", "error", err.Error())
			s.recordAudit(r, auditlog.Entry{
				Type:    auditlog.TypeAuth,
				Action:  "account_update",
				Status:  auditlog.StatusFailure,
				Message: "更新网页账号安全信息失败：生成密码哈希失败",
				Actor:   ctx.session.Username,
				Meta:    map[string]any{"username": nextUsername, "reason": "hash_failed", "error": err.Error()},
			})
			writeError(w, http.StatusInternalServerError, "更新账号失败，请稍后重试")
			return
		}
		nextHash = hash
	}
	if _, err := s.cfg.Update(func(c *config.Config) error {
		if usernameChanged {
			c.WebUsername = nextUsername
		}
		if passwordChanged {
			c.WebPasswordHash = nextHash
		}
		return nil
	}); err != nil {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeAuth,
			Action:  "account_update",
			Status:  auditlog.StatusFailure,
			Message: "更新网页账号安全信息失败：保存账号失败",
			Actor:   ctx.session.Username,
			Meta:    map[string]any{"username": nextUsername, "reason": "save_failed", "error": err.Error()},
		})
		writeError(w, http.StatusInternalServerError, "保存账号失败: "+err.Error())
		return
	}
	s.loginLimiter.Success(ip)
	s.sessions.UpdateUsername(nextUsername)
	newToken, newSess, rotated := s.sessions.Rotate(ctx.token)
	if !rotated {
		token, sess, err := s.sessions.Create(nextUsername, ip, userAgent(r))
		if err != nil {
			s.recordAudit(r, auditlog.Entry{
				Type:    auditlog.TypeAuth,
				Action:  "account_update",
				Status:  auditlog.StatusFailure,
				Message: "更新网页账号安全信息失败：刷新登录会话失败",
				Actor:   nextUsername,
				Meta:    map[string]any{"username": nextUsername, "reason": "session_refresh_failed", "error": err.Error()},
			})
			writeError(w, http.StatusInternalServerError, "刷新登录会话失败")
			return
		}
		s.sessions.RevokeOthers(token)
		newToken, newSess = token, sess
	} else {
		s.sessions.RevokeOthers(newToken)
	}
	s.setSessionCookie(w, r, newToken)
	s.logger.Info("网页账号安全信息已更新", "username", nextUsername, "password_changed", passwordChanged, "ip", ip)
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypeAuth,
		Action:  "account_update",
		Status:  auditlog.StatusSuccess,
		Message: "更新网页账号安全信息：" + nextUsername,
		Actor:   nextUsername,
		Meta:    map[string]any{"username": nextUsername, "username_changed": usernameChanged, "password_changed": passwordChanged},
	})
	writeJSON(w, http.StatusOK, s.authStatusFor(r, newSess, true))
}

func userAgent(r *http.Request) string {
	ua := strings.TrimSpace(r.Header.Get("User-Agent"))
	if len(ua) > 200 {
		ua = ua[:200]
	}
	return ua
}
