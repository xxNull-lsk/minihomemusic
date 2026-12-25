package server

import (
	"net/http"
	"net/url"
	"strings"
	"time"

	"minihomemusic/internal/auditlog"
	"minihomemusic/internal/redact"
)

// recordAudit stores one structured audit entry. IP and actor are filled from
// the request when the caller did not provide them. Secrets must be redacted
// by the caller before calling this helper.
func (s *Server) recordAudit(r *http.Request, entry auditlog.Entry) {
	if s == nil || s.audit == nil {
		return
	}
	if entry.Time.IsZero() {
		entry.Time = time.Now()
	}
	if r != nil {
		if entry.IP == "" {
			if ip := s.clientIP(r); ip != nil {
				entry.IP = ip.String()
			}
		}
		if entry.Actor == "" {
			if ac, ok := authFromRequest(r); ok {
				entry.Actor = ac.session.Username
			}
		}
	}
	entry.Message = redact.Text(entry.Message)
	entry.Actor = redact.Text(entry.Actor)
	if secrets := s.auditSecretValues(); len(secrets) > 0 {
		entry.Message = redact.ReplaceValues(entry.Message, secrets)
		entry.Actor = redact.ReplaceValues(entry.Actor, secrets)
		entry.Meta = redact.ReplaceValuesInMap(entry.Meta, secrets)
	}
	s.audit.Add(entry)
}

// auditSecretValues collects configured secrets and plugin variable values so
// they can also be masked when an error message or plugin output echoes them
// without a recognisable key=value or URL pattern.
func (s *Server) auditSecretValues() map[string]string {
	secrets := make(map[string]string)
	add := func(value string) {
		if value = strings.TrimSpace(value); value != "" {
			secrets[value] = value
		}
	}
	cfg := s.cfg.Get()
	add(cfg.Password)
	add(cfg.Cookie)
	add(cfg.AIAPIKey)
	add(cfg.WebPasswordHash)
	if cfg.Proxy != "" {
		if parsed, err := url.Parse(cfg.Proxy); err == nil && parsed.User != nil {
			if password, ok := parsed.User.Password(); ok {
				add(password)
			}
		}
	}
	if mgr := s.getPlugins(); mgr != nil {
		for _, info := range mgr.List() {
			for _, value := range info.VariableValues {
				add(value)
			}
		}
	}
	if s.voicePlugins != nil {
		for _, info := range s.voicePlugins.List() {
			for _, value := range info.VariableValues {
				add(value)
			}
		}
	}
	return secrets
}

// RecordSystemEvent records a system-level audit entry without an HTTP
// request, for example application startup or shutdown from main.
func (s *Server) RecordSystemEvent(action, status, message string, meta map[string]any) {
	if s == nil {
		return
	}
	s.recordAudit(nil, auditlog.Entry{
		Type:    auditlog.TypeSystem,
		Action:  action,
		Status:  status,
		Message: message,
		Meta:    meta,
	})
}
