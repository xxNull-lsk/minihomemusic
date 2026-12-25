package redact

import (
	"strings"
	"testing"
)

func TestURLStripsCredentialsQueryAndFragment(t *testing.T) {
	cases := map[string]string{
		"https://user:pass@example.com/a/b?token=secret&st=1.2#frag": "https://example.com/a/b",
		"http://127.0.0.1:7890/proxy":                                "http://127.0.0.1:7890/proxy",
		"":                                                           "",
		"not a url":                                                  "not a url",
	}
	for input, want := range cases {
		if got := URL(input); got != want {
			t.Fatalf("URL(%q) = %q, want %q", input, got, want)
		}
	}
}

func TestTextRedactsSecrets(t *testing.T) {
	input := "请求 https://u:p@host/x?token=qsecret&st=signed 失败: Authorization: Bearer abc.def " +
		"Cookie: userId=1; passToken=cookieval; api_key=key123 play_token=77 has_pass_token=true"
	got := Text(input)
	for _, leaked := range []string{"u:p", "qsecret", "signed", "abc.def", "cookieval", "key123"} {
		if strings.Contains(got, leaked) {
			t.Fatalf("Text leaked %q in %q", leaked, got)
		}
	}
	for _, keep := range []string{"https://host/x", "play_token=77", "has_pass_token=true"} {
		if !strings.Contains(got, keep) {
			t.Fatalf("Text lost safe text %q in %q", keep, got)
		}
	}
}

func TestMapRedactsSensitiveKeysAndNestedValues(t *testing.T) {
	in := map[string]any{
		"password":      "secret-password",
		"play_token":    7,
		"variable_keys": []string{"token", "key"},
		"headers":       map[string]string{"Authorization": "Bearer secret"},
		"url":           "https://user:pass@example.com/path?token=abc#frag",
		"script":        "module.exports = { token: 'abc' }",
		"nested": map[string]any{
			"cookie": "userId=1; passToken=abc",
			"name":   "demo",
		},
	}
	out := Map(in)
	if out["password"] != Mask || out["headers"] != Mask || out["script"] != Mask {
		t.Fatalf("sensitive fields not masked: %+v", out)
	}
	if out["play_token"] != 7 {
		t.Fatalf("play_token should stay visible: %+v", out)
	}
	if out["url"] != "https://example.com/path" {
		t.Fatalf("url = %v", out["url"])
	}
	if keys, ok := out["variable_keys"].([]string); !ok || len(keys) != 2 || keys[0] != "token" {
		t.Fatalf("variable_keys = %#v", out["variable_keys"])
	}
	nested, ok := out["nested"].(map[string]any)
	if !ok || nested["cookie"] != Mask || nested["name"] != "demo" {
		t.Fatalf("nested = %#v", out["nested"])
	}
	if _, mutated := in["password"].(string); !mutated || in["password"] != "secret-password" {
		t.Fatal("Map mutated caller metadata")
	}
}

func TestReplaceValuesMasksExactSecrets(t *testing.T) {
	values := map[string]string{
		"token":  "super-secret-token",
		"short":  "abc",
		"beare":  "Bearer",
		"nested": "token-value",
	}
	got := ReplaceValues("failed with super-secret-token and token-value; abc untouched", values)
	if strings.Contains(got, "super-secret-token") || strings.Contains(got, "token-value") {
		t.Fatalf("ReplaceValues leaked: %q", got)
	}
	if !strings.Contains(got, "abc") {
		t.Fatalf("short value should be untouched: %q", got)
	}
}
