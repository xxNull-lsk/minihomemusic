package auditlog

import (
	"bufio"
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"
)

// ErrNoEntries is returned when an archive is requested but the active log is
// empty.
var ErrNoEntries = errors.New("当前没有可归档的日志")

// ArchiveInfo describes one persisted audit log archive.
type ArchiveInfo struct {
	ID           string    `json:"id"`
	FileName     string    `json:"file_name,omitempty"`
	CreatedAt    time.Time `json:"created_at"`
	EntryCount   int       `json:"entry_count"`
	FirstEntryAt string    `json:"first_entry_at,omitempty"`
	LastEntryAt  string    `json:"last_entry_at,omitempty"`
	SizeBytes    int64     `json:"size_bytes"`
	Trigger      string    `json:"trigger,omitempty"`
}

// ArchivedEntry is an audit entry returned from an archive query together
// with the archive it came from.
type ArchivedEntry struct {
	Entry
	ArchiveID string `json:"archive_id"`
}

// ArchiveQueryResult is one page of archive search results ordered newest
// first.
type ArchiveQueryResult struct {
	Entries []ArchivedEntry `json:"entries"`
	Total   int             `json:"total"`
	Limit   int             `json:"limit"`
	Offset  int             `json:"offset"`
}

// Count returns the number of entries currently held by the live log store.
func (s *Store) Count() int {
	s.mu.Lock()
	defer s.mu.Unlock()
	return len(s.entries)
}

// ArchiveTo writes all current entries to a new JSONL archive in dir, then
// clears the live store (both memory and the backing file). The entries are
// written oldest first so each archive reads chronologically. If writing or
// clearing fails, the live log is left untouched.
func (s *Store) ArchiveTo(dir, trigger string, now time.Time) (ArchiveInfo, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if len(s.entries) == 0 {
		return ArchiveInfo{}, ErrNoEntries
	}
	dir = strings.TrimSpace(dir)
	if dir == "" {
		return ArchiveInfo{}, errors.New("归档目录不能为空")
	}
	if now.IsZero() {
		now = s.now()
	}
	now = now.Local()
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return ArchiveInfo{}, fmt.Errorf("创建归档目录失败: %w", err)
	}
	_ = os.Chmod(dir, 0o700)

	entries := append([]Entry(nil), s.entries...)
	var buf bytes.Buffer
	for _, entry := range entries {
		data, err := json.Marshal(entry)
		if err != nil {
			continue
		}
		buf.Write(data)
		buf.WriteByte('\n')
	}
	if buf.Len() == 0 {
		return ArchiveInfo{}, ErrNoEntries
	}

	base := "audit-" + now.Format("20060102-150405")
	name := base
	for i := 2; ; i++ {
		_, err := os.Stat(filepath.Join(dir, name+".jsonl"))
		if errors.Is(err, os.ErrNotExist) {
			break
		}
		name = fmt.Sprintf("%s-%d", base, i)
	}
	fileName := name + ".jsonl"
	info := ArchiveInfo{
		ID:         name,
		FileName:   fileName,
		CreatedAt:  now,
		EntryCount: len(entries),
		Trigger:    strings.TrimSpace(trigger),
		SizeBytes:  int64(buf.Len()),
	}
	if len(entries) > 0 {
		info.FirstEntryAt = entries[0].Time.Format(time.RFC3339Nano)
		info.LastEntryAt = entries[len(entries)-1].Time.Format(time.RFC3339Nano)
	}
	metaData, err := json.MarshalIndent(info, "", "  ")
	if err != nil {
		return ArchiveInfo{}, fmt.Errorf("编码归档元数据失败: %w", err)
	}

	archivePath := filepath.Join(dir, fileName)
	metaPath := filepath.Join(dir, name+".meta.json")
	if err := writeFileAtomic(archivePath, buf.Bytes()); err != nil {
		return ArchiveInfo{}, fmt.Errorf("写入归档文件失败: %w", err)
	}
	if err := writeFileAtomic(metaPath, metaData); err != nil {
		_ = os.Remove(archivePath)
		return ArchiveInfo{}, fmt.Errorf("写入归档元数据失败: %w", err)
	}

	if s.path != "" {
		if err := os.WriteFile(s.path, nil, 0o600); err != nil {
			_ = os.Remove(archivePath)
			_ = os.Remove(metaPath)
			return ArchiveInfo{}, fmt.Errorf("清空当前日志文件失败: %w", err)
		}
		_ = os.Chmod(s.path, 0o600)
	}
	s.entries = make([]Entry, 0, 64)
	s.fileSize = 0
	return info, nil
}

func writeFileAtomic(path string, data []byte) error {
	dir := filepath.Dir(path)
	tmp, err := os.CreateTemp(dir, ".audit-tmp-*")
	if err != nil {
		return err
	}
	tmpName := tmp.Name()
	defer func() {
		_ = tmp.Close()
		_ = os.Remove(tmpName)
	}()
	if err := tmp.Chmod(0o600); err != nil {
		return err
	}
	if _, err := tmp.Write(data); err != nil {
		return err
	}
	if err := tmp.Sync(); err != nil {
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	return os.Rename(tmpName, path)
}

// ArchiveManager manages persisted audit log archives under one directory.
type ArchiveManager struct {
	dir string
}

// NewArchiveManager creates a manager rooted at dir. The directory is created
// lazily when the first archive is written.
func NewArchiveManager(dir string) *ArchiveManager {
	return &ArchiveManager{dir: strings.TrimSpace(dir)}
}

// Dir returns the archive directory path.
func (m *ArchiveManager) Dir() string {
	if m == nil {
		return ""
	}
	return m.dir
}

func validArchiveID(id string) (string, error) {
	id = strings.TrimSpace(id)
	id = strings.TrimSuffix(id, ".jsonl")
	if id == "" {
		return "", errors.New("缺少归档日志 ID")
	}
	if filepath.Base(id) != id || strings.Contains(id, "..") || strings.ContainsAny(id, `/\`) {
		return "", errors.New("归档日志 ID 无效")
	}
	return id, nil
}

// List returns all archives ordered newest first.
func (m *ArchiveManager) List() ([]ArchiveInfo, error) {
	out := make([]ArchiveInfo, 0)
	if m == nil || m.dir == "" {
		return out, nil
	}
	items, err := os.ReadDir(m.dir)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return out, nil
		}
		return nil, fmt.Errorf("读取归档目录失败: %w", err)
	}
	for _, item := range items {
		if item.IsDir() || !strings.HasSuffix(item.Name(), ".jsonl") {
			continue
		}
		id := strings.TrimSuffix(item.Name(), ".jsonl")
		info, infoErr := m.info(id)
		if infoErr != nil {
			continue
		}
		out = append(out, info)
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].CreatedAt.Equal(out[j].CreatedAt) {
			return out[i].ID > out[j].ID
		}
		return out[i].CreatedAt.After(out[j].CreatedAt)
	})
	return out, nil
}

func (m *ArchiveManager) archivePath(id string) string {
	return filepath.Join(m.dir, id+".jsonl")
}

func (m *ArchiveManager) info(id string) (ArchiveInfo, error) {
	if m == nil || m.dir == "" {
		return ArchiveInfo{}, os.ErrNotExist
	}
	id, err := validArchiveID(id)
	if err != nil {
		return ArchiveInfo{}, err
	}
	stat, err := os.Stat(m.archivePath(id))
	if err != nil {
		return ArchiveInfo{}, err
	}
	info := ArchiveInfo{ID: id, FileName: id + ".jsonl", SizeBytes: stat.Size(), CreatedAt: stat.ModTime()}
	if data, readErr := os.ReadFile(filepath.Join(m.dir, id+".meta.json")); readErr == nil {
		var meta ArchiveInfo
		if json.NewDecoder(bytes.NewReader(data)).Decode(&meta) == nil {
			meta.ID = id
			if meta.FileName == "" {
				meta.FileName = id + ".jsonl"
			}
			if meta.CreatedAt.IsZero() {
				meta.CreatedAt = stat.ModTime()
			}
			return meta, nil
		}
	}
	// Sidecar metadata missing or malformed: derive it from the archive data.
	entries, err := m.readEntries(id)
	if err != nil {
		return ArchiveInfo{}, err
	}
	info.EntryCount = len(entries)
	if len(entries) > 0 {
		info.FirstEntryAt = entries[0].Time.Format(time.RFC3339Nano)
		info.LastEntryAt = entries[len(entries)-1].Time.Format(time.RFC3339Nano)
	}
	return info, nil
}

func (m *ArchiveManager) readEntries(id string) ([]Entry, error) {
	id, err := validArchiveID(id)
	if err != nil {
		return nil, err
	}
	f, err := os.Open(m.archivePath(id))
	if err != nil {
		return nil, err
	}
	defer f.Close()
	scanner := bufio.NewScanner(f)
	scanner.Buffer(make([]byte, 64<<10), 4<<20)
	entries := make([]Entry, 0, 64)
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
		entries = append(entries, entry)
	}
	if err := scanner.Err(); err != nil {
		return nil, fmt.Errorf("读取归档日志失败: %w", err)
	}
	return entries, nil
}

func normalizeFilter(filter Filter) normalizedFilter {
	typ := strings.ToLower(strings.TrimSpace(filter.Type))
	if typ == "all" {
		typ = ""
	}
	status := strings.ToLower(strings.TrimSpace(filter.Status))
	if status == "all" {
		status = ""
	}
	return normalizedFilter{
		typ:     typ,
		status:  status,
		from:    filter.From,
		to:      filter.To,
		keyword: strings.ToLower(strings.TrimSpace(filter.Keyword)),
	}
}

type normalizedFilter struct {
	typ     string
	status  string
	from    time.Time
	to      time.Time
	keyword string
}

func (f normalizedFilter) match(entry Entry) bool {
	if f.typ != "" && entry.Type != f.typ {
		return false
	}
	if f.status != "" && entry.Status != f.status {
		return false
	}
	if !f.from.IsZero() && entry.Time.Before(f.from) {
		return false
	}
	if !f.to.IsZero() && !entry.Time.Before(f.to) {
		return false
	}
	if f.keyword != "" && !entryMatchesKeyword(entry, f.keyword) {
		return false
	}
	return true
}

// Query searches entries across one archive (archiveID set) or all archives.
// Entries are returned newest first, paginated with the same Limit/Offset
// semantics as Store.Query.
func (m *ArchiveManager) Query(archiveID string, filter Filter) (ArchiveQueryResult, error) {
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
	ids := make([]string, 0)
	if strings.TrimSpace(archiveID) != "" {
		id, err := validArchiveID(archiveID)
		if err != nil {
			return ArchiveQueryResult{}, err
		}
		if _, err := os.Stat(m.archivePath(id)); err != nil {
			return ArchiveQueryResult{}, err
		}
		ids = append(ids, id)
	} else {
		list, err := m.List()
		if err != nil {
			return ArchiveQueryResult{}, err
		}
		for _, info := range list {
			ids = append(ids, info.ID)
		}
	}

	matcher := normalizeFilter(filter)
	matched := make([]ArchivedEntry, 0)
	for _, id := range ids {
		entries, err := m.readEntries(id)
		if err != nil {
			if errors.Is(err, os.ErrNotExist) {
				continue
			}
			return ArchiveQueryResult{}, err
		}
		for _, entry := range entries {
			if matcher.match(entry) {
				matched = append(matched, ArchivedEntry{Entry: entry, ArchiveID: id})
			}
		}
	}
	sort.SliceStable(matched, func(i, j int) bool {
		return matched[i].Time.After(matched[j].Time)
	})
	total := len(matched)
	page := make([]ArchivedEntry, 0)
	if offset < total {
		end := offset + limit
		if end > total {
			end = total
		}
		page = append(page, matched[offset:end]...)
	}
	return ArchiveQueryResult{Entries: page, Total: total, Limit: limit, Offset: offset}, nil
}

// Download returns one archive rendered in the requested format: jsonl (the
// original archive), json or csv.
func (m *ArchiveManager) Download(id, format string) ([]byte, ArchiveInfo, error) {
	id, err := validArchiveID(id)
	if err != nil {
		return nil, ArchiveInfo{}, err
	}
	info, err := m.info(id)
	if err != nil {
		return nil, ArchiveInfo{}, err
	}
	format = strings.ToLower(strings.TrimSpace(format))
	switch format {
	case "", "jsonl", "raw", "ndjson":
		data, err := os.ReadFile(m.archivePath(id))
		if err != nil {
			return nil, ArchiveInfo{}, err
		}
		return data, info, nil
	case "json", "csv":
		entries, err := m.readEntries(id)
		if err != nil {
			return nil, ArchiveInfo{}, err
		}
		sort.SliceStable(entries, func(i, j int) bool {
			return entries[i].Time.After(entries[j].Time)
		})
		if format == "json" {
			data, err := EncodeJSON(entries)
			return data, info, err
		}
		data, err := EncodeCSV(entries)
		return data, info, err
	default:
		return nil, ArchiveInfo{}, fmt.Errorf("不支持的下载格式: %s", format)
	}
}
