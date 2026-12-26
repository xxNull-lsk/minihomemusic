package auditlog

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestStoreArchiveToWritesArchiveAndClearsLiveLog(t *testing.T) {
	dir := t.TempDir()
	livePath := filepath.Join(dir, "audit.jsonl")
	archiveDir := filepath.Join(dir, "archives")
	store, err := NewStore(livePath, 100)
	if err != nil {
		t.Fatal(err)
	}
	base := time.Date(2026, 10, 1, 9, 0, 0, 0, time.Local)
	for i := 0; i < 3; i++ {
		store.Add(Entry{
			Time:    base.Add(time.Duration(i) * time.Minute),
			Type:    TypeVoice,
			Action:  "command",
			Status:  StatusSuccess,
			Message: "track " + string(rune('a'+i)),
		})
	}
	now := base.Add(time.Hour)
	info, err := store.ArchiveTo(archiveDir, "manual", now)
	if err != nil {
		t.Fatalf("ArchiveTo: %v", err)
	}
	if info.EntryCount != 3 || info.Trigger != "manual" || info.ID == "" {
		t.Fatalf("archive info = %+v", info)
	}
	if store.Count() != 0 {
		t.Fatalf("live count after archive = %d, want 0", store.Count())
	}
	if got := store.Query(Filter{}); got.Total != 0 {
		t.Fatalf("live query after archive = %+v", got)
	}
	raw, err := os.ReadFile(livePath)
	if err != nil {
		t.Fatal(err)
	}
	if strings.TrimSpace(string(raw)) != "" {
		t.Fatalf("live file not cleared: %q", raw)
	}
	// Archive can be listed and queried through the manager.
	manager := NewArchiveManager(archiveDir)
	list, err := manager.List()
	if err != nil {
		t.Fatal(err)
	}
	if len(list) != 1 || list[0].ID != info.ID || list[0].EntryCount != 3 || list[0].SizeBytes <= 0 {
		t.Fatalf("archive list = %+v", list)
	}
	result, err := manager.Query(info.ID, Filter{Keyword: "track b"})
	if err != nil {
		t.Fatal(err)
	}
	if result.Total != 1 || result.Entries[0].Message != "track b" || result.Entries[0].ArchiveID != info.ID {
		t.Fatalf("archive query = %+v", result)
	}
	all, err := manager.Query("", Filter{})
	if err != nil {
		t.Fatal(err)
	}
	if all.Total != 3 || all.Entries[0].Message != "track c" || all.Entries[2].Message != "track a" {
		t.Fatalf("archive query all = %+v", all)
	}
	// Download formats.
	jsonl, _, err := manager.Download(info.ID, "jsonl")
	if err != nil {
		t.Fatal(err)
	}
	if strings.Count(strings.TrimSpace(string(jsonl)), "\n") != 2 {
		t.Fatalf("jsonl download = %q", jsonl)
	}
	csvData, _, err := manager.Download(info.ID, "csv")
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(csvData), "track b") || !strings.Contains(string(csvData), "时间,类型,动作") {
		t.Fatalf("csv download = %q", csvData)
	}
	jsonData, _, err := manager.Download(info.ID, "json")
	if err != nil {
		t.Fatal(err)
	}
	var decoded []Entry
	if err := json.Unmarshal(jsonData, &decoded); err != nil || len(decoded) != 3 {
		t.Fatalf("json download = %s (%v)", jsonData, err)
	}
	// New entries after archive stay in the live log and are not mixed in.
	store.Add(Entry{Type: TypeSystem, Action: "after", Message: "after archive"})
	if store.Count() != 1 {
		t.Fatalf("new live count = %d", store.Count())
	}
}

func TestArchiveToEmptyStoreReturnsErrNoEntries(t *testing.T) {
	store, _ := NewStore("", 10)
	if _, err := store.ArchiveTo(t.TempDir(), "manual", time.Now()); err != ErrNoEntries {
		t.Fatalf("ArchiveTo empty err = %v, want ErrNoEntries", err)
	}
}

func TestArchiveManagerRejectsInvalidIDsAndMissingArchives(t *testing.T) {
	manager := NewArchiveManager(t.TempDir())
	for _, id := range []string{"../audit", "sub/dir", `sub\dir`, ".."} {
		if _, err := manager.Query(id, Filter{}); err == nil {
			t.Fatalf("Query(%q) succeeded, want error", id)
		}
	}
	if result, err := manager.Query("", Filter{}); err != nil || result.Total != 0 {
		t.Fatalf("Query all empty = %+v, err %v", result, err)
	}
	if _, _, err := manager.Download("missing", "jsonl"); !os.IsNotExist(err) {
		t.Fatalf("Download missing err = %v, want not exist", err)
	}
}

func TestArchiveManagerDerivesInfoWithoutSidecar(t *testing.T) {
	dir := t.TempDir()
	manager := NewArchiveManager(dir)
	path := filepath.Join(dir, "audit-20261001-090000.jsonl")
	entries := []Entry{
		{ID: "1", Time: time.Date(2026, 10, 1, 9, 0, 0, 0, time.Local), Type: TypeAuth, Action: "login", Status: StatusSuccess, Message: "first"},
	}
	var builder strings.Builder
	for _, entry := range entries {
		data, _ := json.Marshal(entry)
		builder.Write(data)
		builder.WriteByte('\n')
	}
	if err := os.WriteFile(path, []byte(builder.String()), 0o600); err != nil {
		t.Fatal(err)
	}
	list, err := manager.List()
	if err != nil {
		t.Fatal(err)
	}
	if len(list) != 1 || list[0].ID != "audit-20261001-090000" || list[0].EntryCount != 1 || list[0].FirstEntryAt == "" {
		t.Fatalf("derived list = %+v", list)
	}
	if _, _, err := manager.Download("audit-20261001-090000", "xml"); err == nil {
		t.Fatalf("unsupported format succeeded")
	}
}
