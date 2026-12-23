package server

import (
	"context"
	"errors"
	"net/http"
	"time"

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
		if errors.Is(err, updater.ErrBusy) {
			writeError(w, http.StatusConflict, "正在升级中，请稍候")
			return
		}
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusAccepted, s.updateMgr.Status())
}

func (s *Server) handleUpdateStatus(w http.ResponseWriter, r *http.Request) {
	if s.updateMgr == nil {
		writeError(w, http.StatusServiceUnavailable, "升级服务不可用")
		return
	}
	writeJSON(w, http.StatusOK, s.updateMgr.Status())
}
