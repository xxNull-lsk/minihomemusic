package server

import (
	"fmt"
	"net/http"
	"strconv"
	"strings"
	"time"

	"minihomemusic/internal/auditlog"
)

func parseAuditFilter(r *http.Request) (auditlog.Filter, error) {
	q := r.URL.Query()
	filter := auditlog.Filter{
		Type:    strings.TrimSpace(q.Get("type")),
		Status:  strings.TrimSpace(q.Get("status")),
		Keyword: strings.TrimSpace(q.Get("q")),
	}
	if filter.Keyword == "" {
		filter.Keyword = strings.TrimSpace(q.Get("keyword"))
	}
	rawFrom := firstQueryValue(q.Get("from"), q.Get("date_from"), q.Get("start"))
	rawTo := firstQueryValue(q.Get("to"), q.Get("date_to"), q.Get("end"))
	from, err := parseAuditDate(rawFrom, false)
	if err != nil {
		return filter, fmt.Errorf("开始日期格式错误，应为 YYYY-MM-DD")
	}
	to, err := parseAuditDate(rawTo, true)
	if err != nil {
		return filter, fmt.Errorf("结束日期格式错误，应为 YYYY-MM-DD")
	}
	if !from.IsZero() && !to.IsZero() && !from.Before(to) {
		return filter, fmt.Errorf("开始日期不能晚于结束日期")
	}
	filter.From = from
	filter.To = to
	if raw := strings.TrimSpace(q.Get("limit")); raw != "" {
		value, parseErr := strconv.Atoi(raw)
		if parseErr != nil || value <= 0 {
			return filter, fmt.Errorf("limit 参数无效")
		}
		filter.Limit = value
	}
	if raw := strings.TrimSpace(q.Get("offset")); raw != "" {
		value, parseErr := strconv.Atoi(raw)
		if parseErr != nil || value < 0 {
			return filter, fmt.Errorf("offset 参数无效")
		}
		filter.Offset = value
	}
	return filter, nil
}

func firstQueryValue(values ...string) string {
	for _, value := range values {
		if trimmed := strings.TrimSpace(value); trimmed != "" {
			return trimmed
		}
	}
	return ""
}

func parseAuditDate(raw string, endOfDay bool) (time.Time, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return time.Time{}, nil
	}
	if parsed, err := time.ParseInLocation("2006-01-02", raw, time.Local); err == nil {
		if endOfDay {
			return parsed.AddDate(0, 0, 1), nil
		}
		return parsed, nil
	}
	if parsed, err := time.Parse(time.RFC3339, raw); err == nil {
		if endOfDay {
			// An explicit timestamp acts as an inclusive upper bound.
			return parsed.Add(time.Nanosecond), nil
		}
		return parsed, nil
	}
	return time.Time{}, fmt.Errorf("invalid date %q", raw)
}

func (s *Server) handleAuditLogs(w http.ResponseWriter, r *http.Request) {
	filter, err := parseAuditFilter(r)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	if s.audit == nil {
		writeJSON(w, http.StatusOK, auditlog.Result{Entries: []auditlog.Entry{}, Limit: filter.Limit, Offset: filter.Offset})
		return
	}
	writeJSON(w, http.StatusOK, s.audit.Query(filter))
}

func (s *Server) handleAuditLogsExport(w http.ResponseWriter, r *http.Request) {
	filter, err := parseAuditFilter(r)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	format := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("format")))
	if format == "" {
		format = "csv"
	}
	var entries []auditlog.Entry
	if s.audit != nil {
		entries = s.audit.Export(filter)
	}
	if entries == nil {
		entries = []auditlog.Entry{}
	}
	stamp := time.Now().Format("20060102-150405")
	switch format {
	case "csv":
		data, encodeErr := auditlog.EncodeCSV(entries)
		if encodeErr != nil {
			writeError(w, http.StatusInternalServerError, "导出日志失败: "+encodeErr.Error())
			return
		}
		w.Header().Set("Content-Type", "text/csv; charset=utf-8")
		w.Header().Set("Content-Disposition", fmt.Sprintf(`attachment; filename="minihomemusic-logs-%s.csv"`, stamp))
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write(data)
	case "json":
		data, encodeErr := auditlog.EncodeJSON(entries)
		if encodeErr != nil {
			writeError(w, http.StatusInternalServerError, "导出日志失败: "+encodeErr.Error())
			return
		}
		w.Header().Set("Content-Type", "application/json; charset=utf-8")
		w.Header().Set("Content-Disposition", fmt.Sprintf(`attachment; filename="minihomemusic-logs-%s.json"`, stamp))
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write(data)
	default:
		writeError(w, http.StatusBadRequest, "不支持的导出格式，仅支持 csv 或 json")
	}
}
