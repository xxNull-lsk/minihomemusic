package server

import (
	"context"
	"errors"
	"net/http"
	"time"

	"minihomemusic/internal/auditlog"
	"minihomemusic/internal/updater"
)

const updateCheckTimeout = 35 * time.Second

func (s *Server) handleUpdateCheck(w http.ResponseWriter, r *http.Request) {
	if s.updateMgr == nil {
		writeError(w, http.StatusServiceUnavailable, "升级服务不可用")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), updateCheckTimeout)
	defer cancel()
	result, err := s.updateMgr.Check(ctx, s.cfg.Get().UpgradeURL)
	if err != nil {
		writeError(w, http.StatusBadGateway, "检查更新失败: "+err.Error())
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) handleUpdateApply(w http.ResponseWriter, r *http.Request) {
	if s.updateMgr == nil {
		writeError(w, http.StatusServiceUnavailable, "升级服务不可用")
		return
	}
	if err := s.updateMgr.Start(s.cfg.Get().UpgradeURL); err != nil {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeSystem,
			Action:  "update_apply",
			Status:  auditlog.StatusFailure,
			Message: "启动系统升级失败：" + err.Error(),
			Meta:    map[string]any{"error": err.Error()},
		})
		if errors.Is(err, updater.ErrBusy) {
			writeError(w, http.StatusConflict, "正在升级中，请稍候")
			return
		}
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	status := s.updateMgr.Status()
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypeSystem,
		Action:  "update_apply",
		Status:  auditlog.StatusSuccess,
		Message: "开始系统升级",
		Meta:    map[string]any{"status": status},
	})
	writeJSON(w, http.StatusAccepted, status)
}

func (s *Server) handleUpdateStatus(w http.ResponseWriter, r *http.Request) {
	if s.updateMgr == nil {
		writeError(w, http.StatusServiceUnavailable, "升级服务不可用")
		return
	}
	writeJSON(w, http.StatusOK, s.updateMgr.Status())
}
