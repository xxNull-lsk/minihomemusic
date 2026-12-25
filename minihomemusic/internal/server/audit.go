package server

import (
	"net/http"
	"time"

	"minihomemusic/internal/auditlog"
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
	s.audit.Add(entry)
}
