package applog

import (
	"bytes"
	"log/slog"
	"strings"
	"testing"
)

func TestRedactingHandlerMasksLogs(t *testing.T) {
	var out bytes.Buffer
	logger := slog.New(NewRedactingHandler(slog.NewTextHandler(&out, nil)))
	logger.Warn("请求失败 https://user:pass@host/p?token=querysecret",
		"password", "SuperSecretPw!",
		"url", "https://host/p?api_key=keysecret",
		"has_pass_token", true,
		"play_token", 9,
		"error", "Authorization: Bearer bearersecret",
	)
	text := out.String()
	for _, leaked := range []string{"user:pass", "querysecret", "SuperSecretPw!", "keysecret", "bearersecret"} {
		if strings.Contains(text, leaked) {
			t.Fatalf("log leaked %q: %s", leaked, text)
		}
	}
	for _, keep := range []string{"has_pass_token=true", "play_token=9", "https://host/p"} {
		if !strings.Contains(text, keep) {
			t.Fatalf("log lost %q: %s", keep, text)
		}
	}
}
