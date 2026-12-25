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
		s.logger.Warn("检查更新失败：升级服务不可用")
		writeError(w, http.StatusServiceUnavailable, "升级服务不可用")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), updateCheckTimeout)
	defer cancel()
	result, err := s.updateMgr.Check(ctx, s.cfg.Get().UpgradeURL)
	if err != nil {
		s.logger.Warn("检查更新失败", "err", err.Error())
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeSystem,
			Action:  "update_check",
			Status:  auditlog.StatusFailure,
			Message: "检查更新失败：" + err.Error(),
			Meta: map[string]any{
				"current_version": s.version,
				"error":           err.Error(),
			},
		})
		writeError(w, http.StatusBadGateway, "检查更新失败: "+err.Error())
		return
	}
	message := "检查更新：当前已是最新版本"
	if result.UpdateAvailable && result.LatestVersion != "" {
		message = "检查更新：发现新版本 v" + result.LatestVersion
	}
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypeSystem,
		Action:  "update_check",
		Status:  auditlog.StatusSuccess,
		Message: message,
		Meta: map[string]any{
			"current_version":  result.CurrentVersion,
			"latest_version":   result.LatestVersion,
			"update_available": result.UpdateAvailable,
		},
	})
	writeJSON(w, http.StatusOK, result)
}

// recordUpdateEvent persists terminal background upgrade outcomes reported by
// the updater manager so system logs show whether an upgrade finished, failed
// or rolled back after the initial "开始系统升级" entry.
func (s *Server) recordUpdateEvent(event string, status updater.Status) {
	entry := auditlog.Entry{
		Type:   auditlog.TypeSystem,
		Action: "update_apply",
		Meta: map[string]any{
			"event":           event,
			"state":           status.State,
			"current_version": status.CurrentVersion,
			"latest_version":  status.LatestVersion,
			"download_bytes":  status.Downloaded,
			"total_bytes":     status.Total,
			"error":           status.Error,
			"detail":          status.Message,
		},
	}
	switch event {
	case "completed":
		entry.Status = auditlog.StatusSuccess
		entry.Message = "系统升级完成"
		if status.LatestVersion != "" {
			entry.Message += "：v" + status.CurrentVersion + " → v" + status.LatestVersion
		}
	case "skipped":
		entry.Status = auditlog.StatusInfo
		entry.Message = "系统升级已跳过：" + status.Message
	case "rolled_back":
		entry.Status = auditlog.StatusFailure
		entry.Message = "系统升级失败，已回退旧版本：" + status.Message
	default:
		entry.Status = auditlog.StatusFailure
		entry.Message = "系统升级失败：" + status.Message
	}
	s.recordAudit(nil, entry)
}

func (s *Server) handleUpdateApply(w http.ResponseWriter, r *http.Request) {
	if s.updateMgr == nil {
		s.logger.Warn("开始升级失败：升级服务不可用")
		writeError(w, http.StatusServiceUnavailable, "升级服务不可用")
		return
	}
	if err := s.updateMgr.Start(s.cfg.Get().UpgradeURL); err != nil {
		s.logger.Warn("开始升级失败", "err", err.Error())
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
