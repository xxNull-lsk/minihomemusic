package auditlog

import (
	"bytes"
	"encoding/csv"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestAuditAddDefaultsAndNormalization(t *testing.T) {
	store, err := NewStore("", 100)
	if err != nil {
		t.Fatalf("NewStore: %v", err)
	}
	before := time.Now()
	entry := store.Add(Entry{
		Action:  " login ",
		Message: "  user logged in  ",
		Meta:    map[string]any{"user": "admin"},
	})
	after := time.Now()

	if entry.Time.IsZero() || entry.Time.Before(before.Add(-time.Second)) || entry.Time.After(after.Add(time.Second)) {
		t.Fatalf("default Time = %v, want around now", entry.Time)
	}
	if entry.ID == "" {
		t.Fatal("default ID is empty")
	}
	if entry.Type != TypeSystem {
		t.Fatalf("default Type = %q, want %q", entry.Type, TypeSystem)
	}
	if entry.Status != StatusInfo {
		t.Fatalf("default Status = %q, want %q", entry.Status, StatusInfo)
	}
	if entry.Action != "login" || entry.Message != "user logged in" {
		t.Fatalf("normalized entry = %+v", entry)
	}
	if len(entry.Meta) != 1 || entry.Meta["user"] != "admin" {
		t.Fatalf("meta = %#v", entry.Meta)
	}

	second := store.Add(Entry{Type: " AUTH ", Status: " SUCCESS ", Action: "login"})
	if second.ID == "" || second.ID == entry.ID {
		t.Fatalf("expected distinct non-empty IDs, got %q and %q", entry.ID, second.ID)
	}
	if second.Type != TypeAuth || second.Status != StatusSuccess {
		t.Fatalf("second entry not normalized: %+v", second)
	}

	emptyMeta := store.Add(Entry{Type: TypePlugin, Action: "install", Meta: map[string]any{}})
	if emptyMeta.Meta != nil {
		t.Fatalf("empty Meta should normalize to nil, got %#v", emptyMeta.Meta)
	}
}

func TestAuditQueryOrderingFiltersAndPagination(t *testing.T) {
	store, err := NewStore("", 100)
	if err != nil {
		t.Fatalf("NewStore: %v", err)
	}
	base := time.Date(2026, 1, 10, 12, 0, 0, 0, time.Local)
	entries := []Entry{
		{Time: base, Type: TypeAuth, Action: "login", Status: StatusSuccess, Message: "admin logged in", Actor: "admin", IP: "192.168.1.10", Meta: map[string]any{"source": "web"}},
		{Time: base.Add(time.Minute), Type: TypePlayback, Action: "play", Status: StatusSuccess, Message: "playing Alpha", Actor: "admin", Meta: map[string]any{"track": "Alpha"}},
		{Time: base.Add(2 * time.Minute), Type: TypeVoice, Action: "command", Status: StatusUnmatched, Message: "unknown voice command", IP: "10.0.0.5"},
		{Time: base.Add(3 * time.Minute), Type: TypeSettings, Action: "update", Status: StatusSuccess, Message: "settings changed by bob", Actor: "bob"},
		{Time: base.Add(4 * time.Minute), Type: TypePlugin, Action: "install", Status: StatusFailure, Message: "plugin install failed", Meta: map[string]any{"plugin": "demo"}},
	}
	for _, entry := range entries {
		store.Add(entry)
	}

	// Newest first.
	all := store.Query(Filter{})
	if all.Total != len(entries) || len(all.Entries) != len(entries) {
		t.Fatalf("query all = %+v", all)
	}
	for i := range all.Entries {
		want := entries[len(entries)-1-i]
		if !all.Entries[i].Time.Equal(want.Time) || all.Entries[i].Action != want.Action {
			t.Fatalf("entry %d = %+v, want %+v", i, all.Entries[i], want)
		}
	}
	if all.Limit != defaultLimit || all.Offset != 0 {
		t.Fatalf("defaults limit/offset = %d/%d", all.Limit, all.Offset)
	}

	// Type filter (case-insensitive) and "all" alias.
	auth := store.Query(Filter{Type: "AUTH"})
	if auth.Total != 1 || len(auth.Entries) != 1 || auth.Entries[0].Type != TypeAuth {
		t.Fatalf("type filter = %+v", auth)
	}
	allAlias := store.Query(Filter{Type: "all"})
	if allAlias.Total != len(entries) {
		t.Fatalf("type=all total = %d", allAlias.Total)
	}

	// Keyword matches message, meta, actor, and ip (case-insensitive).
	cases := []struct {
		keyword string
		want    int
	}{
		{"alpha", 1},    // message + meta
		{"source", 1},   // meta key
		{"bob", 1},      // actor
		{"10.0.0.5", 1}, // ip
		{"admin", 2},    // actor/message in two entries
		{"nothing", 0},  // no match
	}
	for _, tc := range cases {
		got := store.Query(Filter{Keyword: tc.keyword})
		if got.Total != tc.want || len(got.Entries) != tc.want {
			t.Fatalf("keyword %q = %+v, want %d", tc.keyword, got, tc.want)
		}
	}

	// Keyword plus type combination.
	combined := store.Query(Filter{Type: TypeAuth, Keyword: "web"})
	if combined.Total != 1 || combined.Entries[0].Action != "login" {
		t.Fatalf("type+keyword = %+v", combined)
	}
	if got := store.Query(Filter{Type: TypePlugin, Keyword: "alpha"}); got.Total != 0 {
		t.Fatalf("type+keyword mismatch = %+v", got)
	}

	// Limit/offset pagination and Total.
	page1 := store.Query(Filter{Limit: 2})
	if page1.Total != 5 || len(page1.Entries) != 2 || page1.Limit != 2 || page1.Offset != 0 {
		t.Fatalf("page1 = %+v", page1)
	}
	if page1.Entries[0].Type != TypePlugin || page1.Entries[1].Type != TypeSettings {
		t.Fatalf("page1 ordering = %+v", page1.Entries)
	}
	page2 := store.Query(Filter{Limit: 2, Offset: 2})
	if page2.Total != 5 || len(page2.Entries) != 2 || page2.Offset != 2 {
		t.Fatalf("page2 = %+v", page2)
	}
	if page2.Entries[0].Type != TypeVoice || page2.Entries[1].Type != TypePlayback {
		t.Fatalf("page2 ordering = %+v", page2.Entries)
	}
	page3 := store.Query(Filter{Limit: 2, Offset: 4})
	if page3.Total != 5 || len(page3.Entries) != 1 || page3.Entries[0].Type != TypeAuth {
		t.Fatalf("page3 = %+v", page3)
	}
	beyond := store.Query(Filter{Limit: 2, Offset: 10})
	if beyond.Total != 5 || beyond.Entries == nil || len(beyond.Entries) != 0 {
		t.Fatalf("offset beyond = %+v", beyond)
	}

	// Limit clamping.
	if got := store.Query(Filter{Limit: 9999}); got.Limit != maxLimit {
		t.Fatalf("clamped limit = %d, want %d", got.Limit, maxLimit)
	}
	if got := store.Query(Filter{Limit: -1}); got.Limit != defaultLimit {
		t.Fatalf("negative limit = %d, want default", got.Limit)
	}
	if got := store.Query(Filter{Offset: -5}); got.Offset != 0 {
		t.Fatalf("negative offset = %d, want 0", got.Offset)
	}
}

func TestAuditQueryDateRangeBoundaries(t *testing.T) {
	store, err := NewStore("", 100)
	if err != nil {
		t.Fatalf("NewStore: %v", err)
	}
	from := time.Date(2026, 3, 1, 0, 0, 0, 0, time.Local)
	to := time.Date(2026, 3, 3, 0, 0, 0, 0, time.Local)
	store.Add(Entry{Time: from.Add(-time.Second), Type: TypeAuth, Action: "before"})
	store.Add(Entry{Time: from, Type: TypeAuth, Action: "at-from"})
	store.Add(Entry{Time: from.Add(24 * time.Hour), Type: TypeAuth, Action: "middle"})
	store.Add(Entry{Time: to.Add(-time.Nanosecond), Type: TypeAuth, Action: "just-before-to"})
	store.Add(Entry{Time: to, Type: TypeAuth, Action: "at-to"})

	res := store.Query(Filter{From: from, To: to})
	if res.Total != 3 || len(res.Entries) != 3 {
		t.Fatalf("date range result = %+v", res)
	}
	actions := map[string]bool{}
	for _, entry := range res.Entries {
		actions[entry.Action] = true
	}
	if !actions["at-from"] || !actions["middle"] || !actions["just-before-to"] {
		t.Fatalf("included actions = %v", actions)
	}
	if actions["before"] || actions["at-to"] {
		t.Fatalf("boundary actions should be excluded: %v", actions)
	}

	// Only From: inclusive lower bound.
	onlyFrom := store.Query(Filter{From: from})
	if onlyFrom.Total != 4 {
		t.Fatalf("only From total = %d, want 4", onlyFrom.Total)
	}
	// Only To: exclusive upper bound.
	onlyTo := store.Query(Filter{To: to})
	if onlyTo.Total != 4 {
		t.Fatalf("only To total = %d, want 4", onlyTo.Total)
	}
}

func TestAuditPersistenceAndReload(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "logs", "audit.jsonl")
	store, err := NewStore(path, 10)
	if err != nil {
		t.Fatalf("NewStore: %v", err)
	}
	base := time.Date(2026, 2, 1, 8, 0, 0, 0, time.Local)
	for i := 0; i < 4; i++ {
		store.Add(Entry{
			Time:    base.Add(time.Duration(i) * time.Minute),
			Type:    TypePlayback,
			Action:  "play",
			Status:  StatusSuccess,
			Message: "track " + string(rune('a'+i)),
			Meta:    map[string]any{"index": i},
		})
	}

	// File exists and has one JSON object per line.
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatalf("read audit file: %v", err)
	}
	lines := strings.Split(strings.TrimSpace(string(raw)), "\n")
	if len(lines) != 4 {
		t.Fatalf("persisted lines = %d, want 4: %q", len(lines), raw)
	}

	reloaded, err := NewStore(path, 10)
	if err != nil {
		t.Fatalf("reload NewStore: %v", err)
	}
	res := reloaded.Query(Filter{})
	if res.Total != 4 || len(res.Entries) != 4 {
		t.Fatalf("reloaded result = %+v", res)
	}
	for i, entry := range res.Entries {
		wantIndex := 3 - i
		if entry.Message != "track "+string(rune('a'+wantIndex)) {
			t.Fatalf("reloaded entry %d = %+v", i, entry)
		}
		if entry.Meta["index"] != float64(wantIndex) {
			t.Fatalf("reloaded meta %d = %#v", i, entry.Meta)
		}
	}

	// New entries append to the existing file.
	reloaded.Add(Entry{Time: base.Add(10 * time.Minute), Type: TypeVoice, Action: "wake", Message: "wake word"})
	again, err := NewStore(path, 10)
	if err != nil {
		t.Fatalf("second reload NewStore: %v", err)
	}
	if got := again.Query(Filter{}); got.Total != 5 || got.Entries[0].Message != "wake word" {
		t.Fatalf("after append = %+v", got)
	}
}

func TestAuditMaxEntriesTrimming(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "audit.jsonl")
	store, err := NewStore(path, 3)
	if err != nil {
		t.Fatalf("NewStore: %v", err)
	}
	base := time.Date(2026, 4, 1, 9, 0, 0, 0, time.Local)
	for i := 0; i < 5; i++ {
		store.Add(Entry{
			Time:    base.Add(time.Duration(i) * time.Minute),
			Type:    TypeSystem,
			Action:  "tick",
			Message: "msg-" + string(rune('0'+i)),
		})
	}
	res := store.Query(Filter{})
	if res.Total != 3 || len(res.Entries) != 3 {
		t.Fatalf("in-memory trimmed result = %+v", res)
	}
	// Newest first: msg-4, msg-3, msg-2.
	for i, want := range []string{"msg-4", "msg-3", "msg-2"} {
		if res.Entries[i].Message != want {
			t.Fatalf("trimmed entry %d = %q, want %q", i, res.Entries[i].Message, want)
		}
	}

	// A fresh store on the same file also trims to maxEntries.
	reloaded, err := NewStore(path, 3)
	if err != nil {
		t.Fatalf("reload NewStore: %v", err)
	}
	again := reloaded.Query(Filter{})
	if again.Total != 3 {
		t.Fatalf("reloaded trimmed total = %d, want 3", again.Total)
	}
	for i, want := range []string{"msg-4", "msg-3", "msg-2"} {
		if again.Entries[i].Message != want {
			t.Fatalf("reloaded trimmed entry %d = %q, want %q", i, again.Entries[i].Message, want)
		}
	}
}

func TestAuditReloadSkipsMalformedLines(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "audit.jsonl")
	base := time.Date(2026, 5, 1, 10, 0, 0, 0, time.Local)
	valid1, _ := json.Marshal(Entry{Time: base, Type: TypeAuth, Action: "login", Status: StatusSuccess, Message: "first"})
	valid2, _ := json.Marshal(Entry{Time: base.Add(time.Minute), Type: TypeAuth, Action: "logout", Status: StatusSuccess, Message: "second"})
	content := string(valid1) + "\n{not valid json\n\n" + string(valid2) + "\nnot-json-at-all\n"
	if err := os.WriteFile(path, []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}

	store, err := NewStore(path, 10)
	if err != nil {
		t.Fatalf("NewStore with malformed file: %v", err)
	}
	res := store.Query(Filter{})
	if res.Total != 2 || len(res.Entries) != 2 {
		t.Fatalf("malformed skip result = %+v", res)
	}
	if res.Entries[0].Message != "second" || res.Entries[1].Message != "first" {
		t.Fatalf("reloaded entries = %+v", res.Entries)
	}
}

func TestAuditRewriteBoundsFileSize(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "audit.jsonl")
	store, err := NewStore(path, 3)
	if err != nil {
		t.Fatalf("NewStore: %v", err)
	}
	for i := 0; i < 10; i++ {
		store.Add(Entry{Type: TypeSystem, Action: "tick", Message: "entry"})
	}
	info, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	// The file is compacted once its size exceeds the byte cap; with a tiny
	// byte cap the rewritten file only contains the retained entries.
	if store.fileSize != int(info.Size()) {
		t.Fatalf("tracked file size = %d, actual = %d", store.fileSize, info.Size())
	}
	store.mu.Lock()
	store.maxBytes = 1
	store.mu.Unlock()
	store.Add(Entry{Type: TypeSystem, Action: "tick", Message: "trigger-rewrite"})
	compacted, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	lines := strings.Split(strings.TrimSpace(string(compacted)), "\n")
	if len(lines) != 3 {
		t.Fatalf("compacted lines = %d, want 3: %q", len(lines), compacted)
	}
	reloaded, err := NewStore(path, 3)
	if err != nil {
		t.Fatalf("reload after rewrite: %v", err)
	}
	got := reloaded.Query(Filter{})
	if got.Total != 3 || got.Entries[0].Message != "trigger-rewrite" {
		t.Fatalf("reloaded after rewrite = %+v", got)
	}
}

func TestAuditEncodeCSV(t *testing.T) {
	entries := []Entry{
		{
			Time:    time.Date(2026, 6, 1, 13, 45, 0, 0, time.Local),
			Type:    TypeAuth,
			Action:  "login",
			Status:  StatusSuccess,
			Message: "hello, \"world\"",
			Actor:   "admin",
			IP:      "192.168.1.2",
			Meta:    map[string]any{"method": "password"},
		},
		{
			Time:    time.Date(2026, 6, 1, 13, 46, 0, 0, time.Local),
			Type:    TypeSystem,
			Action:  "unsafe",
			Status:  StatusInfo,
			Message: "=SUM(A1:A2)",
		},
		{
			Time:    time.Date(2026, 6, 1, 13, 47, 0, 0, time.Local),
			Type:    TypeSystem,
			Action:  "unsafe2",
			Status:  StatusInfo,
			Message: "+cmd|' /C calc'!A0",
		},
	}

	data, err := EncodeCSV(entries)
	if err != nil {
		t.Fatalf("EncodeCSV: %v", err)
	}
	if !bytes.HasPrefix(data, []byte{0xEF, 0xBB, 0xBF}) {
		t.Fatalf("CSV missing UTF-8 BOM: %x", data[:min(len(data), 4)])
	}
	body := data[3:]
	reader := csv.NewReader(bytes.NewReader(body))
	rows, err := reader.ReadAll()
	if err != nil {
		t.Fatalf("parse CSV: %v", err)
	}
	if len(rows) != 4 {
		t.Fatalf("CSV rows = %d, want 4: %v", len(rows), rows)
	}
	if strings.Join(rows[0], ",") != "时间,类型,动作,状态,消息,操作者,IP,详情" {
		t.Fatalf("CSV header = %v", rows[0])
	}
	first := rows[1]
	if len(first) != 8 {
		t.Fatalf("first row columns = %d: %v", len(first), first)
	}
	if first[0] != "2026-06-01 13:45:00" || first[1] != TypeAuth || first[2] != "login" ||
		first[3] != StatusSuccess || first[4] != "hello, \"world\"" ||
		first[5] != "admin" || first[6] != "192.168.1.2" {
		t.Fatalf("first row = %#v", first)
	}
	var meta map[string]any
	if err := json.Unmarshal([]byte(first[7]), &meta); err != nil || meta["method"] != "password" {
		t.Fatalf("meta cell = %q (%v)", first[7], err)
	}
	// Formula injection is neutralized with a leading apostrophe.
	if rows[2][4] != "'=SUM(A1:A2)" {
		t.Fatalf("formula cell = %q", rows[2][4])
	}
	if rows[3][4] != "'+cmd|' /C calc'!A0" {
		t.Fatalf("second formula cell = %q", rows[3][4])
	}
	if !strings.Contains(string(body), `"hello, ""world"""`) {
		t.Fatalf("CSV body missing escaped message: %q", body)
	}
}

func TestAuditEncodeJSON(t *testing.T) {
	entries := []Entry{
		{
			Time:    time.Date(2026, 7, 1, 8, 30, 0, 0, time.Local),
			Type:    TypeVoice,
			Action:  "command",
			Status:  StatusUnmatched,
			Message: "说一下",
			Meta:    map[string]any{"raw": "hi"},
		},
	}
	data, err := EncodeJSON(entries)
	if err != nil {
		t.Fatalf("EncodeJSON: %v", err)
	}
	var decoded []Entry
	if err := json.Unmarshal(data, &decoded); err != nil {
		t.Fatalf("JSON decode: %v (%s)", err, data)
	}
	if len(decoded) != 1 || decoded[0].Type != TypeVoice || decoded[0].Action != "command" ||
		decoded[0].Status != StatusUnmatched || decoded[0].Message != "说一下" ||
		decoded[0].Meta["raw"] != "hi" || !decoded[0].Time.Equal(entries[0].Time) {
		t.Fatalf("decoded entries = %+v", decoded)
	}

	empty, err := EncodeJSON(nil)
	if err != nil {
		t.Fatalf("EncodeJSON(nil): %v", err)
	}
	if strings.TrimSpace(string(empty)) != "[]" {
		t.Fatalf("EncodeJSON(nil) = %q, want []", empty)
	}
	var nilDecoded []Entry
	if err := json.Unmarshal(empty, &nilDecoded); err != nil || nilDecoded == nil || len(nilDecoded) != 0 {
		t.Fatalf("nil decoded = %#v, err = %v", nilDecoded, err)
	}
}

func TestAuditExportAppliesFiltersWithoutPagination(t *testing.T) {
	store, err := NewStore("", 100)
	if err != nil {
		t.Fatalf("NewStore: %v", err)
	}
	base := time.Date(2026, 8, 1, 0, 0, 0, 0, time.Local)
	for i := 0; i < 5; i++ {
		store.Add(Entry{Time: base.Add(time.Duration(i) * time.Hour), Type: TypePlayback, Action: "play", Message: "song"})
	}
	store.Add(Entry{Time: base.Add(10 * time.Hour), Type: TypeAuth, Action: "login", Message: "song login"})

	exported := store.Export(Filter{Type: TypePlayback, Limit: 1, Offset: 1})
	if len(exported) != 5 {
		t.Fatalf("export length = %d, want 5", len(exported))
	}
	for i, entry := range exported {
		if entry.Type != TypePlayback {
			t.Fatalf("exported non-playback entry: %+v", entry)
		}
		if i > 0 && entry.Time.After(exported[i-1].Time) {
			t.Fatalf("export not newest first at %d: %v before %v", i, entry.Time, exported[i-1].Time)
		}
	}
	if got := store.Export(Filter{Keyword: "nothing"}); got == nil || len(got) != 0 {
		t.Fatalf("empty export = %#v", got)
	}
	storeEmpty, _ := NewStore("", 10)
	if got := storeEmpty.Export(Filter{}); got == nil || len(got) != 0 {
		t.Fatalf("empty store export = %#v", got)
	}
}

func min(a, b int) int {
	if a < b {
		return a
	}
	return b
}
