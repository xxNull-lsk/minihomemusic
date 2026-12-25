package auditlog

import (
	"strings"
	"testing"
)

func TestAddRedactsMessageAndMeta(t *testing.T) {
	store, err := NewStore("", 10)
	if err != nil {
		t.Fatal(err)
	}
	entry := store.Add(Entry{
		Type:    TypePlugin,
		Action:  "install",
		Status:  StatusFailure,
		Message: "安装失败 https://user:pass@example.com/plugin.js?token=querysecret",
		Meta: map[string]any{
			"url":      "https://user:pass@example.com/plugin.js?token=querysecret",
			"password": "SuperSecretPw!",
			"error":    "Authorization: Bearer bearersecret",
		},
	})
	if strings.Contains(entry.Message, "user:pass") || strings.Contains(entry.Message, "querysecret") {
		t.Fatalf("message leaked: %q", entry.Message)
	}
	if entry.Meta["url"] != "https://example.com/plugin.js" || entry.Meta["password"] != "***" {
		t.Fatalf("meta = %#v", entry.Meta)
	}
	if strings.Contains(entry.Meta["error"].(string), "bearersecret") {
		t.Fatalf("error leaked: %#v", entry.Meta["error"])
	}
	exported, err := EncodeCSV([]Entry{entry})
	if err != nil {
		t.Fatal(err)
	}
	for _, leaked := range []string{"user:pass", "querysecret", "SuperSecretPw!", "bearersecret"} {
		if strings.Contains(string(exported), leaked) {
			t.Fatalf("CSV leaked %q", leaked)
		}
	}
}

func TestQueryByStatus(t *testing.T) {
	store, err := NewStore("", 10)
	if err != nil {
		t.Fatal(err)
	}
	store.Add(Entry{Type: TypeAuth, Status: StatusSuccess, Action: "login"})
	store.Add(Entry{Type: TypeAuth, Status: StatusFailure, Action: "login"})
	store.Add(Entry{Type: TypeVoice, Status: StatusUnmatched, Action: "voice_command"})
	res := store.Query(Filter{Status: "failure"})
	if res.Total != 1 || res.Entries[0].Status != StatusFailure {
		t.Fatalf("status filter = %+v", res)
	}
	combined := store.Query(Filter{Type: TypeAuth, Status: "success"})
	if combined.Total != 1 || combined.Entries[0].Status != StatusSuccess {
		t.Fatalf("combined status filter = %+v", combined)
	}
}
