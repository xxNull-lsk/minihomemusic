package server

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/url"
	"os"
	"strconv"
	"strings"
	"time"

	"minihomemusic/internal/auditlog"
	"minihomemusic/internal/config"
)

const rawLogLinkTTL = 15 * time.Minute

type rawLogLinkResponse struct {
	Action     string    `json:"action"`
	URL        string    `json:"url"`
	ExpiresAt  time.Time `json:"expires_at"`
	TTLSeconds int       `json:"ttl_seconds"`
}

type auditArchiveListResponse struct {
	Archives []auditlog.ArchiveInfo `json:"archives"`
}

type auditArchiveCreateResponse struct {
	OK       bool                 `json:"ok"`
	Archived int                  `json:"archived"`
	Archive  auditlog.ArchiveInfo `json:"archive"`
}

func (s *Server) signRawLogToken(action string, exp int64) string {
	mac := hmac.New(sha256.New, s.streamSecret)
	_, _ = fmt.Fprintf(mac, "rawlog\n%s\n%d", action, exp)
	return base64.RawURLEncoding.EncodeToString(mac.Sum(nil))
}

func (s *Server) newRawLogToken(action string, now time.Time) (string, time.Time) {
	if now.IsZero() {
		now = time.Now()
	}
	exp := now.Add(rawLogLinkTTL)
	token := strconv.FormatInt(exp.Unix(), 10) + "." + s.signRawLogToken(action, exp.Unix())
	return token, exp
}

func (s *Server) validateRawLogLink(r *http.Request, action string) (int, string) {
	raw := strings.TrimSpace(r.URL.Query().Get("token"))
	if raw == "" {
		return http.StatusForbidden, "请先在系统日志页面点击生成日志链接"
	}
	parts := strings.SplitN(raw, ".", 2)
	if len(parts) != 2 {
		return http.StatusForbidden, "日志链接无效，请重新生成"
	}
	exp, err := strconv.ParseInt(parts[0], 10, 64)
	if err != nil {
		return http.StatusForbidden, "日志链接无效，请重新生成"
	}
	expected := s.signRawLogToken(action, exp)
	if !hmac.Equal([]byte(parts[1]), []byte(expected)) {
		return http.StatusForbidden, "日志链接无效，请重新生成"
	}
	if time.Now().Unix() > exp {
		return http.StatusGone, "日志链接已过期（有效期 15 分钟），请在系统日志页面重新生成"
	}
	return 0, ""
}

func (s *Server) handleRawLogLink(w http.ResponseWriter, r *http.Request) {
	var payload struct {
		Action string `json:"action"`
	}
	if err := decodeJSON(r, &payload); err != nil && !errors.Is(err, io.EOF) {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	action := strings.ToLower(strings.TrimSpace(payload.Action))
	switch action {
	case "", "view":
		action = "view"
	case "download":
	default:
		writeError(w, http.StatusBadRequest, "不支持的操作，仅支持 view 或 download")
		return
	}
	token, expires := s.newRawLogToken(action, time.Now())
	values := url.Values{}
	values.Set("token", token)
	if action == "download" {
		values.Set("download", "1")
	}
	writeJSON(w, http.StatusOK, rawLogLinkResponse{
		Action:     action,
		URL:        "/api/logs?" + values.Encode(),
		ExpiresAt:  expires,
		TTLSeconds: int(rawLogLinkTTL.Seconds()),
	})
}

func (s *Server) handleAuditArchivesList(w http.ResponseWriter, r *http.Request) {
	archives, err := s.auditArchives.List()
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	if archives == nil {
		archives = []auditlog.ArchiveInfo{}
	}
	writeJSON(w, http.StatusOK, auditArchiveListResponse{Archives: archives})
}

func (s *Server) handleAuditArchiveCreate(w http.ResponseWriter, r *http.Request) {
	if s.audit == nil {
		writeError(w, http.StatusInternalServerError, "系统日志存储未启用")
		return
	}
	s.logArchiveMu.Lock()
	now := time.Now()
	info, err := s.audit.ArchiveTo(s.auditArchives.Dir(), "manual", now)
	s.logArchiveMu.Unlock()
	if err != nil {
		if errors.Is(err, auditlog.ErrNoEntries) {
			writeError(w, http.StatusBadRequest, "当前没有可归档的日志")
			return
		}
		writeError(w, http.StatusInternalServerError, "归档日志失败: "+err.Error())
		return
	}
	if err := s.setLogArchiveLastRun(now); err != nil {
		s.logger.Warn("更新日志归档时间失败", "err", err)
	}
	writeJSON(w, http.StatusOK, auditArchiveCreateResponse{
		OK:       true,
		Archived: info.EntryCount,
		Archive:  info,
	})
}

func (s *Server) handleAuditArchiveQuery(w http.ResponseWriter, r *http.Request) {
	filter, err := parseAuditFilter(r)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	q := r.URL.Query()
	archiveID := firstQueryValue(q.Get("archive_id"), q.Get("id"), q.Get("archive"))
	result, err := s.auditArchives.Query(archiveID, filter)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			writeError(w, http.StatusNotFound, "归档日志不存在")
			return
		}
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) handleAuditArchiveDownload(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	id := firstQueryValue(q.Get("id"), q.Get("archive_id"))
	if id == "" {
		writeError(w, http.StatusBadRequest, "缺少归档日志 ID")
		return
	}
	format := strings.ToLower(strings.TrimSpace(q.Get("format")))
	if format == "" {
		format = "jsonl"
	}
	ext := ".jsonl"
	contentType := "application/x-ndjson; charset=utf-8"
	switch format {
	case "jsonl", "raw", "ndjson":
		format = "jsonl"
	case "json":
		ext = ".json"
		contentType = "application/json; charset=utf-8"
	case "csv":
		ext = ".csv"
		contentType = "text/csv; charset=utf-8"
	default:
		writeError(w, http.StatusBadRequest, "不支持的下载格式，仅支持 jsonl、json 或 csv")
		return
	}
	data, info, err := s.auditArchives.Download(id, format)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			writeError(w, http.StatusNotFound, "归档日志不存在")
			return
		}
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	filename := info.ID + ext
	w.Header().Set("Content-Type", contentType)
	w.Header().Set("Content-Disposition", fmt.Sprintf(`attachment; filename="%s"`, filename))
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(data)
}

func (s *Server) setLogArchiveLastRun(when time.Time) error {
	_, err := s.cfg.Update(func(c *config.Config) error {
		c.LogArchiveLastRun = when.Format(time.RFC3339)
		return nil
	})
	return err
}

func (s *Server) ensureLogArchiveBaseline(now time.Time) error {
	cfg := s.cfg.Get()
	if !cfg.LogArchiveEnabled || strings.TrimSpace(cfg.LogArchiveLastRun) != "" {
		return nil
	}
	return s.setLogArchiveLastRun(now)
}

// maybeAutoArchive archives and clears the current logs when the configured
// interval has elapsed since the last archive.
func (s *Server) maybeAutoArchive(now time.Time) (auditlog.ArchiveInfo, bool, error) {
	cfg := s.cfg.Get()
	if !cfg.LogArchiveEnabled {
		return auditlog.ArchiveInfo{}, false, nil
	}
	if strings.TrimSpace(cfg.LogArchiveLastRun) == "" {
		if err := s.setLogArchiveLastRun(now); err != nil {
			return auditlog.ArchiveInfo{}, false, err
		}
		return auditlog.ArchiveInfo{}, false, nil
	}
	last, err := time.Parse(time.RFC3339, cfg.LogArchiveLastRun)
	if err != nil {
		if setErr := s.setLogArchiveLastRun(now); setErr != nil {
			return auditlog.ArchiveInfo{}, false, setErr
		}
		return auditlog.ArchiveInfo{}, false, nil
	}
	interval := cfg.LogArchiveIntervalDays
	if interval <= 0 {
		interval = 7
	}
	if now.Before(last.Add(time.Duration(interval) * 24 * time.Hour)) {
		return auditlog.ArchiveInfo{}, false, nil
	}
	s.logArchiveMu.Lock()
	if s.audit == nil || s.audit.Count() == 0 {
		s.logArchiveMu.Unlock()
		return auditlog.ArchiveInfo{}, false, nil
	}
	info, archiveErr := s.audit.ArchiveTo(s.auditArchives.Dir(), "auto", now)
	s.logArchiveMu.Unlock()
	if archiveErr != nil {
		return auditlog.ArchiveInfo{}, false, archiveErr
	}
	if err := s.setLogArchiveLastRun(now); err != nil {
		s.logger.Warn("更新日志归档时间失败", "err", err)
	}
	s.logger.Info("系统日志已自动归档", "archive", info.ID, "entries", info.EntryCount)
	return info, true, nil
}

func (s *Server) logArchiveLoop(ctx context.Context) {
	if err := s.ensureLogArchiveBaseline(time.Now()); err != nil {
		s.logger.Warn("初始化日志归档基线时间失败", "err", err)
	}
	check := func() {
		if _, archived, err := s.maybeAutoArchive(time.Now()); err != nil && ctx.Err() == nil {
			s.logger.Warn("定时归档系统日志失败", slog.Any("err", err))
		} else if archived && ctx.Err() == nil {
			// Archive event details are persisted in the archive metadata.
		}
	}
	check()
	ticker := time.NewTicker(time.Minute)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			check()
		}
	}
}
