// Package auditlog stores structured operation records (login, playback,
// voice commands, settings changes and plugin management) so they can be
// browsed and exported from the web UI.
package auditlog

import (
	"bufio"
	"bytes"
	"encoding/csv"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"minihomemusic/internal/redact"
)

// Entry categories.
const (
	TypeAuth     = "auth"
	TypePlayback = "playback"
	TypeVoice    = "voice"
	TypeSettings = "settings"
	TypePlugin   = "plugin"
	TypeSystem   = "system"
)

// Entry statuses.
const (
	StatusSuccess   = "success"
	StatusFailure   = "failure"
	StatusInfo      = "info"
	StatusUnmatched = "unmatched"
)

const (
	defaultMaxEntries = 5000
	defaultMaxBytes   = 8 << 20
	defaultLimit      = 50
	maxLimit          = 500
)

// Entry is one structured audit log record. Secrets must never be stored in
// Message or Meta; callers are responsible for redacting them.
type Entry struct {
	ID      string         `json:"id"`
	Time    time.Time      `json:"time"`
	Type    string         `json:"type"`
	Action  string         `json:"action"`
	Status  string         `json:"status"`
	Message string         `json:"message"`
	Actor   string         `json:"actor,omitempty"`
	IP      string         `json:"ip,omitempty"`
	Meta    map[string]any `json:"meta,omitempty"`
}

// Filter selects audit entries. From is inclusive and To is exclusive.
type Filter struct {
	Type    string
	Status  string
	From    time.Time
	To      time.Time
	Keyword string
	Limit   int
	Offset  int
}

// Result is one page of query results ordered newest first.
type Result struct {
	Entries []Entry `json:"entries"`
	Total   int     `json:"total"`
	Limit   int     `json:"limit"`
	Offset  int     `json:"offset"`
}

// Store keeps a bounded, optionally file-backed list of audit entries.
type Store struct {
	mu         sync.Mutex
	path       string
	maxEntries int
	maxBytes   int
	entries    []Entry
	fileSize   int
	seq        uint64
	now        func() time.Time
}

// NewStore opens (or creates) a JSON-lines audit log at path. An empty path
// keeps the log in memory only.
func NewStore(path string, maxEntries int) (*Store, error) {
	if maxEntries <= 0 {
		maxEntries = defaultMaxEntries
	}
	s := &Store{
		path:       strings.TrimSpace(path),
		maxEntries: maxEntries,
		maxBytes:   defaultMaxBytes,
		entries:    make([]Entry, 0, 64),
		now:        time.Now,
	}
	if s.path == "" {
		return s, nil
	}
	if err := os.MkdirAll(filepath.Dir(s.path), 0o700); err != nil {
		return nil, fmt.Errorf("create audit log directory: %w", err)
	}
	_ = os.Chmod(filepath.Dir(s.path), 0o700)
	if err := s.load(); err != nil {
		return nil, err
	}
	_ = os.Chmod(s.path, 0o600)
	return s, nil
}

func (s *Store) load() error {
	f, err := os.Open(s.path)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return nil
		}
		return fmt.Errorf("open audit log: %w", err)
	}
	defer f.Close()
	info, err := f.Stat()
	if err == nil {
		s.fileSize = int(info.Size())
	}
	scanner := bufio.NewScanner(f)
	scanner.Buffer(make([]byte, 64<<10), 4<<20)
	loaded := make([]Entry, 0, 64)
	for scanner.Scan() {
		line := bytes.TrimSpace(scanner.Bytes())
		if len(line) == 0 {
			continue
		}
		var entry Entry
		if err := json.Unmarshal(line, &entry); err != nil {
			continue
		}
		entry.normalize()
		loaded = append(loaded, entry)
	}
	if err := scanner.Err(); err != nil {
		return fmt.Errorf("read audit log: %w", err)
	}
	if len(loaded) > s.maxEntries {
		loaded = loaded[len(loaded)-s.maxEntries:]
	}
	s.entries = loaded
	if s.fileSize > s.maxBytes {
		s.rewriteLocked()
	}
	return nil
}

func (e *Entry) normalize() {
	e.ID = strings.TrimSpace(e.ID)
	e.Type = strings.ToLower(strings.TrimSpace(e.Type))
	if e.Type == "" {
		e.Type = TypeSystem
	}
	e.Action = strings.TrimSpace(e.Action)
	e.Status = strings.ToLower(strings.TrimSpace(e.Status))
	if e.Status == "" {
		e.Status = StatusInfo
	}
	e.Message = strings.TrimSpace(e.Message)
	e.Actor = strings.TrimSpace(e.Actor)
	e.IP = strings.TrimSpace(e.IP)
	if len(e.Meta) == 0 {
		e.Meta = nil
	}
}

// Add appends an entry to the store and persists it when a path is set.
func (s *Store) Add(entry Entry) Entry {
	s.mu.Lock()
	defer s.mu.Unlock()
	now := s.now()
	entry.normalize()
	// Defence in depth: even if a caller forgot to redact a URL, token or
	// secret-shaped metadata field, it must not be persisted or exported.
	entry.Message = redact.Text(entry.Message)
	entry.Actor = redact.Text(entry.Actor)
	entry.Meta = redact.Map(entry.Meta)
	if entry.Time.IsZero() {
		entry.Time = now
	} else {
		entry.Time = entry.Time.Local()
	}
	if entry.ID == "" {
		s.seq++
		entry.ID = fmt.Sprintf("%d-%d", now.UnixNano(), s.seq)
	}
	if _, err := json.Marshal(entry); err != nil {
		entry.Meta = nil
	}
	s.entries = append(s.entries, entry)
	if len(s.entries) > s.maxEntries {
		s.entries = append(s.entries[:0], s.entries[len(s.entries)-s.maxEntries:]...)
	}
	if s.path != "" {
		s.appendLocked(entry)
	}
	return entry
}

func (s *Store) appendLocked(entry Entry) {
	data, err := json.Marshal(entry)
	if err != nil {
		return
	}
	f, err := os.OpenFile(s.path, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600)
	if err != nil {
		return
	}
	line := append(data, '\n')
	n, _ := f.Write(line)
	_ = f.Close()
	if n > 0 {
		s.fileSize += n
	}
	if s.fileSize > s.maxBytes {
		s.rewriteLocked()
	}
}

func (s *Store) rewriteLocked() {
	if s.path == "" {
		return
	}
	var buf bytes.Buffer
	for _, entry := range s.entries {
		data, err := json.Marshal(entry)
		if err != nil {
			continue
		}
		buf.Write(data)
		buf.WriteByte('\n')
	}
	if err := os.WriteFile(s.path, buf.Bytes(), 0o600); err == nil {
		s.fileSize = buf.Len()
	}
}

// Query returns matching entries ordered newest first, paginated by Limit and
// Offset. Limit defaults to 50 and is capped at 500.
func (s *Store) Query(filter Filter) Result {
	limit := filter.Limit
	if limit <= 0 {
		limit = defaultLimit
	}
	if limit > maxLimit {
		limit = maxLimit
	}
	offset := filter.Offset
	if offset < 0 {
		offset = 0
	}
	matched := s.match(filter)
	total := len(matched)
	entries := make([]Entry, 0)
	if offset < total {
		end := offset + limit
		if end > total {
			end = total
		}
		entries = append(entries, matched[offset:end]...)
	}
	return Result{Entries: entries, Total: total, Limit: limit, Offset: offset}
}

// Export returns all entries matching the filter (ignoring Limit/Offset),
// ordered newest first.
func (s *Store) Export(filter Filter) []Entry {
	matched := s.match(filter)
	if matched == nil {
		matched = []Entry{}
	}
	return matched
}

func (s *Store) match(filter Filter) []Entry {
	s.mu.Lock()
	defer s.mu.Unlock()
	typ := strings.ToLower(strings.TrimSpace(filter.Type))
	if typ == "all" {
		typ = ""
	}
	status := strings.ToLower(strings.TrimSpace(filter.Status))
	if status == "all" {
		status = ""
	}
	keyword := strings.ToLower(strings.TrimSpace(filter.Keyword))
	out := make([]Entry, 0, len(s.entries))
	for i := len(s.entries) - 1; i >= 0; i-- {
		entry := s.entries[i]
		if typ != "" && entry.Type != typ {
			continue
		}
		if status != "" && entry.Status != status {
			continue
		}
		if !filter.From.IsZero() && entry.Time.Before(filter.From) {
			continue
		}
		if !filter.To.IsZero() && !entry.Time.Before(filter.To) {
			continue
		}
		if keyword != "" && !entryMatchesKeyword(entry, keyword) {
			continue
		}
		out = append(out, entry)
	}
	return out
}

func entryMatchesKeyword(entry Entry, keyword string) bool {
	parts := []string{entry.Message, entry.Action, entry.Type, entry.Status, entry.Actor, entry.IP}
	if len(entry.Meta) > 0 {
		if data, err := json.Marshal(entry.Meta); err == nil {
			parts = append(parts, string(data))
		}
	}
	for _, part := range parts {
		if part != "" && strings.Contains(strings.ToLower(part), keyword) {
			return true
		}
	}
	return false
}

// EncodeCSV renders entries as a UTF-8 CSV document (with BOM for Excel).
func EncodeCSV(entries []Entry) ([]byte, error) {
	var buf bytes.Buffer
	buf.WriteString("\xEF\xBB\xBF")
	writer := csv.NewWriter(&buf)
	header := []string{"时间", "类型", "动作", "状态", "消息", "操作者", "IP", "详情"}
	if err := writer.Write(header); err != nil {
		return nil, err
	}
	for _, entry := range entries {
		meta := ""
		if len(entry.Meta) > 0 {
			if data, err := json.Marshal(entry.Meta); err == nil {
				meta = string(data)
			}
		}
		row := []string{
			entry.Time.Format("2006-01-02 15:04:05"),
			entry.Type,
			entry.Action,
			entry.Status,
			entry.Message,
			entry.Actor,
			entry.IP,
			meta,
		}
		for i := range row {
			row[i] = safeCSVCell(row[i])
		}
		if err := writer.Write(row); err != nil {
			return nil, err
		}
	}
	writer.Flush()
	if err := writer.Error(); err != nil {
		return nil, err
	}
	return buf.Bytes(), nil
}

// safeCSVCell prevents spreadsheet formula injection from user-controlled text,
// including formulas hidden behind leading spaces or control characters.
func safeCSVCell(value string) string {
	if value == "" {
		return value
	}
	trimmed := strings.TrimLeft(value, " \t\r\n")
	if trimmed == "" {
		return value
	}
	switch trimmed[0] {
	case '=', '+', '-', '@':
		return "'" + value
	}
	return value
}

// EncodeJSON renders entries as a pretty-printed JSON array.
func EncodeJSON(entries []Entry) ([]byte, error) {
	if entries == nil {
		entries = []Entry{}
	}
	return json.MarshalIndent(entries, "", "  ")
}
