package server

import (
	"net/http"

	"minihomemusic/internal/auditlog"
	"minihomemusic/internal/config"
)

// handleOnboardingDismiss persists that the first-run binding prompt has been
// shown and skipped, so later logins do not repeat the reminder.
func (s *Server) handleOnboardingDismiss(w http.ResponseWriter, r *http.Request) {
	if _, err := s.cfg.Update(func(c *config.Config) error {
		c.BindingPromptSeen = true
		return nil
	}); err != nil {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeSystem,
			Action:  "onboarding_dismiss",
			Status:  auditlog.StatusFailure,
			Message: "保存首次绑定引导状态失败：" + err.Error(),
			Meta:    map[string]any{"error": err.Error()},
		})
		writeError(w, http.StatusInternalServerError, "保存引导状态失败: "+err.Error())
		return
	}
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypeSystem,
		Action:  "onboarding_dismiss",
		Status:  auditlog.StatusInfo,
		Message: "已跳过首次绑定小米账号引导，后续登录不再自动提醒",
	})
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "binding_prompt_seen": true})
}
