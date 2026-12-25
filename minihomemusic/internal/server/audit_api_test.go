package server

import (
	"bytes"
	"context"
	"encoding/csv"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"

	"minihomemusic/internal/auditlog"
	"minihomemusic/internal/auth"
)

func seedAuditEntries(t *testing.T, env *testEnv) []auditlog.Entry {
	t.Helper()
	base := time.Date(2026, 3, 10, 12, 0, 0, 0, time.Local)
	entries := []auditlog.Entry{
		{
			Time:    base,
			Type:    auditlog.TypeAuth,
			Action:  "login",
			Status:  auditlog.StatusSuccess,
			Message: "admin logged in",
			Actor:   "admin",
			IP:      "192.168.1.10",
			Meta:    map[string]any{"method": "password"},
		},
		{
			Time:    base.Add(24 * time.Hour),
			Type:    auditlog.TypePlayback,
			Action:  "play",
			Status:  auditlog.StatusSuccess,
			Message: "playing Alpha",
			Actor:   "admin",
			Meta:    map[string]any{"track": "Alpha"},
		},
		{
			Time:    base.Add(48 * time.Hour),
			Type:    auditlog.TypeVoice,
			Action:  "command",
			Status:  auditlog.StatusUnmatched,
			Message: "unknown voice command",
			IP:      "10.0.0.5",
		},
		{
			Time:    base.Add(72 * time.Hour),
			Type:    auditlog.TypeSettings,
			Action:  "update",
			Status:  auditlog.StatusSuccess,
			Message: "settings changed by bob",
			Actor:   "bob",
		},
		{
			Time:    base.Add(96 * time.Hour),
			Type:    auditlog.TypePlugin,
			Action:  "install",
			Status:  auditlog.StatusFailure,
			Message: "plugin install failed",
			Meta:    map[string]any{"plugin": "demo"},
		},
	}
	for _, entry := range entries {
		env.srv.recordAudit(nil, entry)
	}
	return entries
}

func TestAuditLogsAPIRequiresAuth(t *testing.T) {
	env := newTestEnv(t)
	resp := env.doRequest(http.MethodGet, "/api/logs/audit", nil, requestOptions{noAuth: true})
	env.expectStatus(resp, http.StatusUnauthorized)

	exportResp := env.doRequest(http.MethodGet, "/api/logs/audit/export?format=csv", nil, requestOptions{noAuth: true})
	env.expectStatus(exportResp, http.StatusUnauthorized)
}

func TestAuditLogsAPIListAndOrdering(t *testing.T) {
	env := newTestEnv(t)
	entries := seedAuditEntries(t, env)

	resp := env.request(http.MethodGet, "/api/logs/audit", nil)
	env.expectStatus(resp, http.StatusOK)
	result := decodeBody[auditlog.Result](t, resp)
	if result.Total != len(entries) || len(result.Entries) != len(entries) {
		t.Fatalf("audit result = %+v", result)
	}
	if result.Limit != 50 || result.Offset != 0 {
		t.Fatalf("default limit/offset = %d/%d", result.Limit, result.Offset)
	}
	// Newest first.
	for i := range result.Entries {
		want := entries[len(entries)-1-i]
		if result.Entries[i].Action != want.Action || !result.Entries[i].Time.Equal(want.Time) {
			t.Fatalf("entry %d = %+v, want %+v", i, result.Entries[i], want)
		}
	}
	if result.Entries[len(result.Entries)-1].ID == "" {
		t.Fatal("seeded entry missing ID")
	}
}

func TestAuditLogsAPIFilters(t *testing.T) {
	env := newTestEnv(t)
	seedAuditEntries(t, env)

	// Type filter.
	typeResp := env.request(http.MethodGet, "/api/logs/audit?type=auth", nil)
	env.expectStatus(typeResp, http.StatusOK)
	typeResult := decodeBody[auditlog.Result](t, typeResp)
	if typeResult.Total != 1 || len(typeResult.Entries) != 1 || typeResult.Entries[0].Type != auditlog.TypeAuth {
		t.Fatalf("type filter = %+v", typeResult)
	}

	// Keyword filter across message/meta/actor/ip.
	keywordCases := []struct {
		q    string
		want int
	}{
		{"alpha", 1},
		{"password", 1},
		{"bob", 1},
		{"10.0.0.5", 1},
		{"admin", 2},
		{"nothing-matches", 0},
	}
	for _, tc := range keywordCases {
		resp := env.request(http.MethodGet, "/api/logs/audit?q="+url.QueryEscape(tc.q), nil)
		env.expectStatus(resp, http.StatusOK)
		got := decodeBody[auditlog.Result](t, resp)
		if got.Total != tc.want || len(got.Entries) != tc.want {
			t.Fatalf("q=%q result = %+v, want %d", tc.q, got, tc.want)
		}
	}

	// Date from/to filter (local dates, from inclusive, to inclusive via next day).
	dateResp := env.request(http.MethodGet, "/api/logs/audit?from=2026-03-11&to=2026-03-12", nil)
	env.expectStatus(dateResp, http.StatusOK)
	dateResult := decodeBody[auditlog.Result](t, dateResp)
	if dateResult.Total != 2 || len(dateResult.Entries) != 2 {
		t.Fatalf("date range result = %+v", dateResult)
	}
	if dateResult.Entries[0].Type != auditlog.TypeVoice || dateResult.Entries[1].Type != auditlog.TypePlayback {
		t.Fatalf("date range ordering = %+v", dateResult.Entries)
	}

	// Combined filters: type + keyword + date.
	combined := env.request(http.MethodGet, "/api/logs/audit?type=playback&q=alpha&from=2026-03-11&to=2026-03-11", nil)
	env.expectStatus(combined, http.StatusOK)
	combinedResult := decodeBody[auditlog.Result](t, combined)
	if combinedResult.Total != 1 || len(combinedResult.Entries) != 1 || combinedResult.Entries[0].Action != "play" {
		t.Fatalf("combined filter = %+v", combinedResult)
	}
	mismatch := env.request(http.MethodGet, "/api/logs/audit?type=plugin&q=alpha", nil)
	env.expectStatus(mismatch, http.StatusOK)
	if got := decodeBody[auditlog.Result](t, mismatch); got.Total != 0 || len(got.Entries) != 0 {
		t.Fatalf("type+keyword mismatch = %+v", got)
	}
}

func TestAuditLogsAPIPaginationAndValidation(t *testing.T) {
	env := newTestEnv(t)
	seedAuditEntries(t, env)

	page1 := env.request(http.MethodGet, "/api/logs/audit?limit=2&offset=0", nil)
	env.expectStatus(page1, http.StatusOK)
	p1 := decodeBody[auditlog.Result](t, page1)
	if p1.Total != 5 || len(p1.Entries) != 2 || p1.Limit != 2 || p1.Offset != 0 {
		t.Fatalf("page1 = %+v", p1)
	}
	if p1.Entries[0].Type != auditlog.TypePlugin || p1.Entries[1].Type != auditlog.TypeSettings {
		t.Fatalf("page1 entries = %+v", p1.Entries)
	}

	page2 := env.request(http.MethodGet, "/api/logs/audit?limit=2&offset=2", nil)
	env.expectStatus(page2, http.StatusOK)
	p2 := decodeBody[auditlog.Result](t, page2)
	if p2.Total != 5 || len(p2.Entries) != 2 || p2.Limit != 2 || p2.Offset != 2 {
		t.Fatalf("page2 = %+v", p2)
	}
	if p2.Entries[0].Type != auditlog.TypeVoice || p2.Entries[1].Type != auditlog.TypePlayback {
		t.Fatalf("page2 entries = %+v", p2.Entries)
	}

	beyond := env.request(http.MethodGet, "/api/logs/audit?limit=2&offset=10", nil)
	env.expectStatus(beyond, http.StatusOK)
	got := decodeBody[auditlog.Result](t, beyond)
	if got.Total != 5 || got.Entries == nil || len(got.Entries) != 0 {
		t.Fatalf("beyond page = %+v", got)
	}

	// Invalid parameters return 400.
	badQueries := []string{
		"/api/logs/audit?from=not-a-date",
		"/api/logs/audit?to=not-a-date",
		"/api/logs/audit?from=2026-03-12&to=2026-03-10",
		"/api/logs/audit?limit=0",
		"/api/logs/audit?limit=-1",
		"/api/logs/audit?limit=abc",
		"/api/logs/audit?offset=-1",
		"/api/logs/audit?offset=abc",
		"/api/logs/audit/export?format=csv&from=bad",
	}
	for _, path := range badQueries {
		resp := env.request(http.MethodGet, path, nil)
		if resp.Status != http.StatusBadRequest {
			t.Fatalf("GET %s status = %d, want 400; body=%s", path, resp.Status, resp.Body)
		}
	}
}

func TestAuditLogsAPIExport(t *testing.T) {
	env := newTestEnv(t)
	seedAuditEntries(t, env)

	// CSV export filtered by type.
	csvResp := env.request(http.MethodGet, "/api/logs/audit/export?format=csv&type=playback", nil)
	env.expectStatus(csvResp, http.StatusOK)
	if ct := csvResp.Header.Get("Content-Type"); !strings.Contains(ct, "text/csv") {
		t.Fatalf("CSV Content-Type = %q", ct)
	}
	if cd := csvResp.Header.Get("Content-Disposition"); !strings.Contains(cd, "attachment") || !strings.Contains(cd, ".csv") {
		t.Fatalf("CSV Content-Disposition = %q", cd)
	}
	if !bytes.HasPrefix(csvResp.Body, []byte{0xEF, 0xBB, 0xBF}) {
		t.Fatalf("CSV export missing BOM: %x", csvResp.Body[:minInt(len(csvResp.Body), 4)])
	}
	rows, err := csv.NewReader(bytes.NewReader(csvResp.Body[3:])).ReadAll()
	if err != nil {
		t.Fatalf("parse CSV export: %v", err)
	}
	if len(rows) != 2 {
		t.Fatalf("CSV export rows = %d, want 2 (header + 1 entry): %v", len(rows), rows)
	}
	if rows[1][2] != "play" || rows[1][4] != "playing Alpha" {
		t.Fatalf("CSV export row = %v", rows[1])
	}

	// Default format is CSV.
	defaultFormat := env.request(http.MethodGet, "/api/logs/audit/export", nil)
	env.expectStatus(defaultFormat, http.StatusOK)
	if ct := defaultFormat.Header.Get("Content-Type"); !strings.Contains(ct, "text/csv") {
		t.Fatalf("default export Content-Type = %q", ct)
	}

	// JSON export filtered by keyword.
	jsonResp := env.request(http.MethodGet, "/api/logs/audit/export?format=json&q=admin", nil)
	env.expectStatus(jsonResp, http.StatusOK)
	if ct := jsonResp.Header.Get("Content-Type"); !strings.Contains(ct, "application/json") {
		t.Fatalf("JSON Content-Type = %q", ct)
	}
	if cd := jsonResp.Header.Get("Content-Disposition"); !strings.Contains(cd, "attachment") || !strings.Contains(cd, ".json") {
		t.Fatalf("JSON Content-Disposition = %q", cd)
	}
	var exported []auditlog.Entry
	if err := json.Unmarshal(jsonResp.Body, &exported); err != nil {
		t.Fatalf("decode JSON export: %v (%s)", err, jsonResp.Body)
	}
	if len(exported) != 2 {
		t.Fatalf("JSON export entries = %d, want 2: %+v", len(exported), exported)
	}
	for _, entry := range exported {
		if entry.Actor != "admin" {
			t.Fatalf("JSON export included unexpected entry: %+v", entry)
		}
	}

	// Empty export is a valid JSON array.
	emptyJSON := env.request(http.MethodGet, "/api/logs/audit/export?format=json&q=nothing-matches", nil)
	env.expectStatus(emptyJSON, http.StatusOK)
	var emptyEntries []auditlog.Entry
	if err := json.Unmarshal(emptyJSON.Body, &emptyEntries); err != nil || emptyEntries == nil || len(emptyEntries) != 0 {
		t.Fatalf("empty JSON export = %q (%v)", emptyJSON.Body, err)
	}

	// Unsupported format is rejected.
	badFormat := env.request(http.MethodGet, "/api/logs/audit/export?format=xml", nil)
	env.expectStatus(badFormat, http.StatusBadRequest)
	if !strings.Contains(string(badFormat.Body), "csv") || !strings.Contains(string(badFormat.Body), "json") {
		t.Fatalf("unsupported format body = %q", badFormat.Body)
	}

	// Export ignores limit/offset.
	limited := env.request(http.MethodGet, "/api/logs/audit/export?format=json&limit=1&offset=3", nil)
	env.expectStatus(limited, http.StatusOK)
	var limitedEntries []auditlog.Entry
	if err := json.Unmarshal(limited.Body, &limitedEntries); err != nil {
		t.Fatalf("decode limited export: %v", err)
	}
	if len(limitedEntries) != 5 {
		t.Fatalf("limited export entries = %d, want 5", len(limitedEntries))
	}
}

func TestAuditLogsAPIRequestActorAndIPAutoFill(t *testing.T) {
	env := newTestEnv(t)
	req := httptest.NewRequest(http.MethodGet, "/api/logs/audit", nil)
	req.RemoteAddr = "192.168.1.50:43210"
	req = req.WithContext(context.WithValue(req.Context(), authContextKey{}, authContext{
		session: auth.Session{Username: "admin"},
	}))
	env.srv.recordAudit(req, auditlog.Entry{Type: auditlog.TypeAuth, Action: "probe", Message: "from request"})
	env.srv.recordAudit(nil, auditlog.Entry{Type: auditlog.TypeSystem, Action: "manual", Message: "manual entry"})

	result := decodeBody[auditlog.Result](t, env.request(http.MethodGet, "/api/logs/audit", nil))
	if result.Total != 2 {
		t.Fatalf("total = %d, want 2", result.Total)
	}
	manual := result.Entries[0]
	if manual.Action != "manual" || manual.Actor != "" || manual.IP != "" {
		t.Fatalf("manual entry = %+v", manual)
	}
	probe := result.Entries[1]
	if probe.Action != "probe" || probe.Actor != "admin" || probe.IP != "192.168.1.50" {
		t.Fatalf("auto-filled entry = %+v", probe)
	}
}

func minInt(a, b int) int {
	if a < b {
		return a
	}
	return b
}
