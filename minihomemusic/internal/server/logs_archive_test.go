package server

import (
	"encoding/json"
	"net/http"
	"net/url"
	"strings"
	"testing"
	"time"

	"minihomemusic/internal/auditlog"
	"minihomemusic/internal/config"
)

func TestRawLogLinkExpires(t *testing.T) {
	env := newTestEnv(t)
	env.srv.SetLogSource(func() string { return "diagnostic-log-line\n" })

	// Direct access without a generated link is rejected.
	direct := env.request(http.MethodGet, "/api/logs", nil)
	env.expectStatus(direct, http.StatusForbidden)

	// Link generation requires auth.
	unauth := env.doRequest(http.MethodPost, "/api/logs/raw-link", map[string]any{"action": "view"}, requestOptions{noAuth: true})
	env.expectStatus(unauth, http.StatusUnauthorized)

	linkResp := env.request(http.MethodPost, "/api/logs/raw-link", map[string]any{"action": "view"})
	env.expectStatus(linkResp, http.StatusOK)
	link := decodeBody[rawLogLinkResponse](t, linkResp)
	if link.URL == "" || link.TTLSeconds != int(rawLogLinkTTL.Seconds()) || link.Action != "view" {
		t.Fatalf("link response = %+v", link)
	}
	if !strings.HasPrefix(link.URL, "/api/logs?") || !strings.Contains(link.URL, "token=") {
		t.Fatalf("link URL = %q", link.URL)
	}
	if until := time.Until(link.ExpiresAt); until < 14*time.Minute || until > 16*time.Minute {
		t.Fatalf("link expires_at = %v (until %v)", link.ExpiresAt, until)
	}
	view := env.request(http.MethodGet, link.URL, nil)
	env.expectStatus(view, http.StatusOK)
	if !strings.Contains(string(view.Body), "diagnostic-log-line") {
		t.Fatalf("view body = %q", view.Body)
	}

	// A download link also sets attachment content disposition.
	dlResp := env.request(http.MethodPost, "/api/logs/raw-link", map[string]any{"action": "download"})
	env.expectStatus(dlResp, http.StatusOK)
	dl := decodeBody[rawLogLinkResponse](t, dlResp)
	download := env.request(http.MethodGet, dl.URL, nil)
	env.expectStatus(download, http.StatusOK)
	if !strings.Contains(download.Header.Get("Content-Disposition"), "minihomemusic.log") {
		t.Fatalf("download disposition = %q", download.Header.Get("Content-Disposition"))
	}

	// Wrong action token is rejected.
	viewToken := strings.SplitN(strings.TrimPrefix(link.URL, "/api/logs?token="), "&", 2)[0]
	mismatch := env.request(http.MethodGet, "/api/logs?download=1&token="+url.QueryEscape(viewToken), nil)
	env.expectStatus(mismatch, http.StatusForbidden)

	// Expired token is reported as gone and must be regenerated.
	expiredToken, _ := env.srv.newRawLogToken("view", time.Now().Add(-20*time.Minute))
	expired := env.request(http.MethodGet, "/api/logs?token="+url.QueryEscape(expiredToken), nil)
	env.expectStatus(expired, http.StatusGone)
	if !strings.Contains(string(expired.Body), "过期") {
		t.Fatalf("expired body = %q", expired.Body)
	}

	// Tampered token is rejected.
	tampered := env.request(http.MethodGet, "/api/logs?token="+url.QueryEscape(expiredToken+"x"), nil)
	env.expectStatus(tampered, http.StatusForbidden)
}

func TestAuditArchiveAPI(t *testing.T) {
	env := newTestEnv(t)
	seedAuditEntries(t, env)

	for _, path := range []string{"/api/logs/archives", "/api/logs/archives/query", "/api/logs/archives/download?id=x"} {
		resp := env.doRequest(http.MethodGet, path, nil, requestOptions{noAuth: true})
		env.expectStatus(resp, http.StatusUnauthorized)
	}

	create := env.request(http.MethodPost, "/api/logs/archives", map[string]any{})
	env.expectStatus(create, http.StatusOK)
	created := decodeBody[auditArchiveCreateResponse](t, create)
	if !created.OK || created.Archived != 5 || created.Archive.ID == "" || created.Archive.Trigger != "manual" {
		t.Fatalf("create response = %+v", created)
	}

	// Current logs are cleared.
	current := decodeBody[auditlog.Result](t, env.request(http.MethodGet, "/api/logs/audit", nil))
	if current.Total != 0 || len(current.Entries) != 0 {
		t.Fatalf("current logs after archive = %+v", current)
	}

	// Archiving again when empty fails with a clear message.
	emptyCreate := env.request(http.MethodPost, "/api/logs/archives", map[string]any{})
	env.expectStatus(emptyCreate, http.StatusBadRequest)
	if !strings.Contains(string(emptyCreate.Body), "没有可归档") {
		t.Fatalf("empty archive body = %q", emptyCreate.Body)
	}

	listResp := env.request(http.MethodGet, "/api/logs/archives", nil)
	env.expectStatus(listResp, http.StatusOK)
	list := decodeBody[auditArchiveListResponse](t, listResp)
	if len(list.Archives) != 1 || list.Archives[0].ID != created.Archive.ID || list.Archives[0].EntryCount != 5 {
		t.Fatalf("archive list = %+v", list)
	}

	query := decodeBody[auditlog.ArchiveQueryResult](t, env.request(http.MethodGet, "/api/logs/archives/query?q=alpha", nil))
	if query.Total != 1 || len(query.Entries) != 1 || query.Entries[0].Action != "play" || query.Entries[0].ArchiveID != created.Archive.ID {
		t.Fatalf("archive query = %+v", query)
	}
	byID := decodeBody[auditlog.ArchiveQueryResult](t, env.request(http.MethodGet, "/api/logs/archives/query?archive_id="+url.QueryEscape(created.Archive.ID)+"&type=auth", nil))
	if byID.Total != 1 || byID.Entries[0].Type != auditlog.TypeAuth {
		t.Fatalf("archive query by id = %+v", byID)
	}
	missing := env.request(http.MethodGet, "/api/logs/archives/query?archive_id=does-not-exist", nil)
	env.expectStatus(missing, http.StatusNotFound)

	// Downloads: jsonl, csv, json.
	jsonlResp := env.request(http.MethodGet, "/api/logs/archives/download?id="+url.QueryEscape(created.Archive.ID), nil)
	env.expectStatus(jsonlResp, http.StatusOK)
	if len(strings.Split(strings.TrimSpace(string(jsonlResp.Body)), "\n")) != 5 {
		t.Fatalf("jsonl download = %q", jsonlResp.Body)
	}
	if !strings.Contains(jsonlResp.Header.Get("Content-Disposition"), created.Archive.ID+".jsonl") {
		t.Fatalf("jsonl disposition = %q", jsonlResp.Header.Get("Content-Disposition"))
	}
	csvResp := env.request(http.MethodGet, "/api/logs/archives/download?id="+url.QueryEscape(created.Archive.ID)+"&format=csv", nil)
	env.expectStatus(csvResp, http.StatusOK)
	if !strings.Contains(string(csvResp.Body), "时间,类型,动作") || !strings.Contains(string(csvResp.Body), "playing Alpha") {
		t.Fatalf("csv download = %q", csvResp.Body)
	}
	jsonResp := env.request(http.MethodGet, "/api/logs/archives/download?id="+url.QueryEscape(created.Archive.ID)+"&format=json", nil)
	env.expectStatus(jsonResp, http.StatusOK)
	var decoded []auditlog.Entry
	if err := json.Unmarshal(jsonResp.Body, &decoded); err != nil || len(decoded) != 5 {
		t.Fatalf("json download = %q (%v)", jsonResp.Body, err)
	}
	badFormat := env.request(http.MethodGet, "/api/logs/archives/download?id="+url.QueryEscape(created.Archive.ID)+"&format=xml", nil)
	env.expectStatus(badFormat, http.StatusBadRequest)
	badID := env.request(http.MethodGet, "/api/logs/archives/download?id="+url.QueryEscape("../audit.jsonl"), nil)
	env.expectStatus(badID, http.StatusBadRequest)
}

func TestAutoArchiveInterval(t *testing.T) {
	env := newTestEnv(t)
	seedAuditEntries(t, env)
	base := time.Date(2026, 10, 1, 12, 0, 0, 0, time.Local)

	// First check establishes the schedule baseline without archiving.
	if _, archived, err := env.srv.maybeAutoArchive(base); err != nil || archived {
		t.Fatalf("baseline maybeAutoArchive = archived %v, err %v", archived, err)
	}
	if archives, _ := env.srv.auditArchives.List(); len(archives) != 0 {
		t.Fatalf("unexpected archive after baseline: %+v", archives)
	}
	// Not due yet.
	if _, archived, err := env.srv.maybeAutoArchive(base.Add(6 * 24 * time.Hour)); err != nil || archived {
		t.Fatalf("not due maybeAutoArchive = archived %v, err %v", archived, err)
	}
	// Due after 7 days: archive current logs and clear them.
	info, archived, err := env.srv.maybeAutoArchive(base.Add(7*24*time.Hour + time.Minute))
	if err != nil || !archived {
		t.Fatalf("due maybeAutoArchive = archived %v, err %v", archived, err)
	}
	if info.EntryCount != 5 || info.Trigger != "auto" {
		t.Fatalf("auto archive info = %+v", info)
	}
	current := decodeBody[auditlog.Result](t, env.request(http.MethodGet, "/api/logs/audit", nil))
	if current.Total != 0 {
		t.Fatalf("current logs after auto archive = %+v", current)
	}
	// Disabled config does not auto archive.
	env.srv.recordAudit(nil, auditlog.Entry{Type: auditlog.TypeSystem, Action: "tick", Message: "tick"})
	if _, err := env.store.Update(func(c *config.Config) error {
		c.LogArchiveEnabled = false
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	if _, archived, err := env.srv.maybeAutoArchive(base.Add(20 * 24 * time.Hour)); err != nil || archived {
		t.Fatalf("disabled maybeAutoArchive = archived %v, err %v", archived, err)
	}
	if env.srv.audit.Count() != 1 {
		t.Fatalf("disabled auto archive changed current logs: %d", env.srv.audit.Count())
	}
}
