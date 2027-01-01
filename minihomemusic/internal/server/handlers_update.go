package server

import (
	"context"
	"errors"
	"io"
	"net/http"
	"os"
	"strconv"
	"strings"
	"time"

	"minihomemusic/internal/auditlog"
	"minihomemusic/internal/updater"
)

const updateCheckTimeout = 35 * time.Second

func (s *Server) writeUpdateUnavailable(w http.ResponseWriter) {
	if s.localMode {
		writeError(w, http.StatusConflict, "本机独立模式不支持服务器升级，请更新客户端应用")
		return
	}
	writeError(w, http.StatusServiceUnavailable, "升级服务不可用")
}

func (s *Server) handleUpdateCheck(w http.ResponseWriter, r *http.Request) {
	if s.updateMgr == nil {
		s.logger.Warn("检查更新失败：升级服务不可用")
		s.writeUpdateUnavailable(w)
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
		s.writeUpdateUnavailable(w)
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
		s.writeUpdateUnavailable(w)
		return
	}
	writeJSON(w, http.StatusOK, s.updateMgr.Status())
}

func (s *Server) handleUpdateUpload(w http.ResponseWriter, r *http.Request) {
	if s.updateMgr == nil {
		s.logger.Warn("上传升级失败：升级服务不可用")
		s.writeUpdateUnavailable(w)
		return
	}
	if s.updateMgr.Busy() {
		writeError(w, http.StatusConflict, "正在升级中，请稍候")
		return
	}

	var (
		fileName     string
		assetName    string
		version      string
		expectedSHA  string
		sizeRaw      string
		uploadedSize int64
		tempPath     string
	)
	failUpload := func(status int, message string, extra map[string]any) {
		meta := map[string]any{
			"mode":       "upload",
			"filename":   fileName,
			"asset_name": assetName,
			"version":    version,
			"size":       uploadedSize,
		}
		for key, value := range extra {
			meta[key] = value
		}
		s.logger.Warn("上传升级失败", "filename", fileName, "error", message)
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeSystem,
			Action:  "update_apply",
			Status:  auditlog.StatusFailure,
			Message: "手动上传升级失败：" + message,
			Meta:    meta,
		})
		writeError(w, status, message)
	}

	r.Body = http.MaxBytesReader(w, r.Body, updater.MaxDownloadBytes+(1<<20))
	reader, err := r.MultipartReader()
	if err != nil {
		failUpload(http.StatusBadRequest, "解析上传文件失败: "+err.Error(), nil)
		return
	}
	defer func() {
		if tempPath != "" {
			_ = os.Remove(tempPath)
		}
	}()

	fields := make(map[string]string)
	for {
		part, err := reader.NextPart()
		if errors.Is(err, io.EOF) {
			break
		}
		if err != nil {
			var maxErr *http.MaxBytesError
			if errors.As(err, &maxErr) {
				failUpload(http.StatusRequestEntityTooLarge, "升级包过大（最大 512 MB）", nil)
				return
			}
			failUpload(http.StatusBadRequest, "读取上传内容失败: "+err.Error(), nil)
			return
		}
		fieldName := part.FormName()
		if fieldName != "file" {
			data, readErr := io.ReadAll(io.LimitReader(part, 4096))
			_ = part.Close()
			if readErr != nil {
				var maxErr *http.MaxBytesError
				if errors.As(readErr, &maxErr) {
					failUpload(http.StatusRequestEntityTooLarge, "上传内容过大", nil)
					return
				}
				failUpload(http.StatusBadRequest, "读取上传参数失败: "+readErr.Error(), nil)
				return
			}
			switch fieldName {
			case "asset_name", "version", "sha256", "size":
				fields[fieldName] = strings.TrimSpace(string(data))
			}
			continue
		}
		if tempPath != "" {
			_ = part.Close()
			failUpload(http.StatusBadRequest, "一次只能上传一个升级包文件", nil)
			return
		}
		fileName = strings.TrimSpace(part.FileName())
		if fileName == "" {
			fileName = "upgrade-package"
		}
		tempFile, createErr := os.CreateTemp("", "minihomemusic-upload-*")
		if createErr != nil {
			_ = part.Close()
			failUpload(http.StatusInternalServerError, "创建临时升级文件失败: "+createErr.Error(), nil)
			return
		}
		tempPath = tempFile.Name()
		written, copyErr := io.Copy(tempFile, io.LimitReader(part, updater.MaxDownloadBytes+1))
		uploadedSize = written
		_ = part.Close()
		if copyErr == nil {
			copyErr = tempFile.Sync()
		}
		closeErr := tempFile.Close()
		if copyErr == nil {
			copyErr = closeErr
		}
		if copyErr != nil {
			var maxErr *http.MaxBytesError
			if errors.As(copyErr, &maxErr) || written > updater.MaxDownloadBytes {
				failUpload(http.StatusRequestEntityTooLarge, "升级包过大（最大 512 MB）", nil)
				return
			}
			failUpload(http.StatusBadRequest, "保存上传的升级包失败: "+copyErr.Error(), nil)
			return
		}
		if written > updater.MaxDownloadBytes {
			failUpload(http.StatusRequestEntityTooLarge, "升级包过大（最大 512 MB）", nil)
			return
		}
	}
	if tempPath == "" {
		failUpload(http.StatusBadRequest, "请选择要上传的升级包文件", nil)
		return
	}
	if uploadedSize == 0 {
		failUpload(http.StatusBadRequest, "升级包文件为空", nil)
		return
	}
	assetName = fields["asset_name"]
	version = fields["version"]
	expectedSHA = fields["sha256"]
	sizeRaw = fields["size"]
	var expectedSize int64
	if sizeRaw != "" {
		parsed, parseErr := strconv.ParseInt(sizeRaw, 10, 64)
		if parseErr != nil || parsed < 0 {
			failUpload(http.StatusBadRequest, "升级包大小参数无效", nil)
			return
		}
		expectedSize = parsed
	}
	if err := s.updateMgr.StartUpload(tempPath, updater.UploadInfo{
		FileName:       fileName,
		AssetName:      assetName,
		Version:        version,
		ExpectedSHA256: expectedSHA,
		ExpectedSize:   expectedSize,
	}); err != nil {
		status := http.StatusBadRequest
		if errors.Is(err, updater.ErrBusy) {
			status = http.StatusConflict
		}
		failUpload(status, err.Error(), nil)
		return
	}
	status := s.updateMgr.Status()
	s.logger.Info("已开始手动上传升级", "filename", fileName, "asset", assetName, "version", version, "size", uploadedSize)
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypeSystem,
		Action:  "update_apply",
		Status:  auditlog.StatusSuccess,
		Message: "开始系统升级（手动上传升级包）" + uploadVersionSuffix(version),
		Meta: map[string]any{
			"mode":            "upload",
			"filename":        fileName,
			"asset_name":      assetName,
			"version":         version,
			"size":            uploadedSize,
			"expected_sha256": expectedSHA,
			"status":          status,
		},
	})
	writeJSON(w, http.StatusAccepted, status)
}

func uploadVersionSuffix(version string) string {
	trimmed := strings.TrimSpace(version)
	if trimmed == "" {
		return ""
	}
	return "：v" + strings.TrimPrefix(strings.TrimPrefix(trimmed, "v"), "V")
}
