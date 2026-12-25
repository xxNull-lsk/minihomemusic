// Package redact centralises secret masking for application and audit logs.
// Callers should still avoid logging secrets in the first place; this package
// is a defence-in-depth layer for URLs, error strings and plugin output.
package redact

import (
	"encoding/json"
	"fmt"
	"net/url"
	"regexp"
	"sort"
	"strings"
)

// Mask replaces sensitive values in logs.
const Mask = "***"

var (
	urlPattern = regexp.MustCompile(`https?://[^\s"'<>]+`)
	// Match key=value / key: value pairs where the key names a secret. The
	// leading boundary avoids matching flags such as has_pass_token=true.
	kvPattern     = regexp.MustCompile(`(?i)(^|[^A-Za-z0-9_])(access[_-]?token|refresh[_-]?token|pass[_-]?token|service[_-]?token|api[_-]?key|apikey|password|passwd|pwd|cookie|authorization|ssecurity|nonce|client[_-]?sign|_sign|signature|secret|token|userid|user[_-]?id)(\s*[:=]\s*)("[^"]*"|'[^']*'|[^\s,;&"'<>）】]+)`)
	bearerPattern = regexp.MustCompile(`(?i)\bBearer\s+[A-Za-z0-9._~+/=-]+`)
	// Header patterns stop at the end of their own value so that unrelated
	// text on the same log line is preserved (and redacted independently).
	authHeaderPattern   = regexp.MustCompile(`(?i)\bAuthorization\s*:\s*(?:Bearer\s+)?[^\s,;]+`)
	cookieHeaderPattern = regexp.MustCompile(`(?i)\b(Cookie|Set-Cookie)\s*:\s*[^;\r\n]+`)
	stPattern           = regexp.MustCompile(`([?&])st=[^&\s"'<>]+`)
)

var keyReplacer = strings.NewReplacer("-", "_", " ", "_", ".", "_")

func normalizeKey(key string) string {
	return keyReplacer.Replace(strings.ToLower(strings.TrimSpace(key)))
}

var sensitiveKeys = map[string]struct{}{
	"password":          {},
	"password_hash":     {},
	"web_password":      {},
	"web_password_hash": {},
	"passwd":            {},
	"pwd":               {},
	"cookie":            {},
	"cookies":           {},
	"token":             {},
	"access_token":      {},
	"refresh_token":     {},
	"pass_token":        {},
	"passtoken":         {},
	"service_token":     {},
	"servicetoken":      {},
	"api_key":           {},
	"apikey":            {},
	"secret":            {},
	"ssecurity":         {},
	"nonce":             {},
	"sign":              {},
	"_sign":             {},
	"signature":         {},
	"client_sign":       {},
	"clientsign":        {},
	"authorization":     {},
	"script":            {},
	"scripts":           {},
	"variable_values":   {},
	"variables":         {},
	"headers":           {},
	"qr_url":            {},
	"qrurl":             {},
	"qr_ticket":         {},
	"lp_url":            {},
	"notification_url":  {},
	"captcha_url":       {},
	"stream_url":        {},
}

// IsSensitiveKey reports whether a structured log key holds a secret value.
// Presence flags, counts, timestamps and change indicators are not sensitive.
func IsSensitiveKey(key string) bool {
	norm := normalizeKey(key)
	if norm == "" {
		return false
	}
	if _, ok := sensitiveKeys[norm]; ok {
		return true
	}
	for _, suffix := range []string{
		"_changed", "_set", "_count", "_keys", "_bytes", "_length", "_len",
		"_at", "_status", "_version", "_id",
	} {
		if strings.HasSuffix(norm, suffix) {
			return false
		}
	}
	if strings.HasPrefix(norm, "has_") || strings.HasPrefix(norm, "missing_") {
		return false
	}
	if norm == "play_token" {
		return false
	}
	for _, suffix := range []string{
		"_password", "_passwd", "_pwd", "_secret", "_cookie", "_api_key",
		"_apikey", "_token", "_signature", "_authorization", "_headers",
	} {
		if strings.HasSuffix(norm, suffix) {
			return true
		}
	}
	return false
}

// URL reduces a URL to scheme, host and path: credentials, query parameters
// and fragments may all carry tokens or signatures, so they are stripped.
// Non-sensitive paths and bare hostnames are preserved.
func URL(raw string) string {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return raw
	}
	parsed, err := url.Parse(trimmed)
	if err != nil || parsed.Scheme == "" || parsed.Host == "" {
		return raw
	}
	parsed.User = nil
	parsed.RawQuery = ""
	parsed.ForceQuery = false
	parsed.Fragment = ""
	return parsed.String()
}

// Text masks secrets in arbitrary log messages and error strings.
func Text(text string) string {
	if text == "" {
		return text
	}
	out := bearerPattern.ReplaceAllString(text, "Bearer "+Mask)
	out = authHeaderPattern.ReplaceAllString(out, "Authorization: "+Mask)
	out = cookieHeaderPattern.ReplaceAllString(out, "$1: "+Mask)
	out = urlPattern.ReplaceAllStringFunc(out, func(match string) string {
		trailing := ""
		for len(match) > 0 {
			last := match[len(match)-1]
			if strings.ContainsRune(".,;:!?)]}，。；：！？）】", rune(last)) {
				trailing = string(last) + trailing
				match = match[:len(match)-1]
				continue
			}
			break
		}
		// Avoid stripping the closing slash of a bare scheme://host.
		if strings.HasSuffix(match, "://") {
			match += trailing
			trailing = ""
		}
		return URL(match) + trailing
	})
	out = kvPattern.ReplaceAllString(out, "${1}${2}${3}"+Mask)
	out = stPattern.ReplaceAllString(out, "${1}st="+Mask)
	return out
}

// ReplaceValues masks exact secret values (for example configured plugin
// variables) inside text. Very short values are ignored to avoid corrupting
// unrelated words.
func ReplaceValues(text string, values map[string]string) string {
	if text == "" || len(values) == 0 {
		return text
	}
	secrets := make([]string, 0, len(values))
	seen := make(map[string]struct{}, len(values))
	for _, value := range values {
		if len([]rune(value)) < 4 {
			continue
		}
		if _, ok := seen[value]; ok {
			continue
		}
		seen[value] = struct{}{}
		secrets = append(secrets, value)
	}
	sort.SliceStable(secrets, func(i, j int) bool {
		return len(secrets[i]) > len(secrets[j])
	})
	for _, secret := range secrets {
		if strings.Contains(text, secret) {
			text = strings.ReplaceAll(text, secret, Mask)
		}
	}
	return text
}

// Map returns a sanitised deep copy of structured metadata.
func Map(meta map[string]any) map[string]any {
	if meta == nil {
		return nil
	}
	out := make(map[string]any, len(meta))
	for key, value := range meta {
		if IsSensitiveKey(key) && !isFlagValue(value) {
			out[key] = Mask
			continue
		}
		out[key] = Value(value)
	}
	return out
}

func isFlagValue(value any) bool {
	switch value.(type) {
	case bool, int, int8, int16, int32, int64, uint, uint8, uint16, uint32, uint64, float32, float64:
		return true
	}
	return false
}

// Value recursively sanitises a metadata value.
func Value(value any) any {
	switch v := value.(type) {
	case nil:
		return nil
	case string:
		return Text(v)
	case error:
		return Text(v.Error())
	case map[string]any:
		return Map(v)
	case map[string]string:
		out := make(map[string]string, len(v))
		for key, val := range v {
			if IsSensitiveKey(key) {
				out[key] = Mask
				continue
			}
			out[key] = Text(val)
		}
		return out
	case []string:
		out := make([]string, len(v))
		for i, item := range v {
			out[i] = Text(item)
		}
		return out
	case []any:
		out := make([]any, len(v))
		for i, item := range v {
			out[i] = Value(item)
		}
		return out
	case bool, int, int8, int16, int32, int64, uint, uint8, uint16, uint32, uint64, float32, float64, json.Number:
		return v
	default:
		// Fall back to JSON for structs and uncommon maps/slices, then walk the
		// generic representation so nested secrets are still redacted.
		data, err := json.Marshal(value)
		if err != nil {
			return Text(fmt.Sprint(value))
		}
		var generic any
		if err := json.Unmarshal(data, &generic); err != nil {
			return Text(fmt.Sprint(value))
		}
		return Value(generic)
	}
}

// ReplaceValuesInMap replaces exact configured secret values in metadata
// while preserving key-based and pattern-based redaction by the caller.
func ReplaceValuesInMap(meta map[string]any, values map[string]string) map[string]any {
	if meta == nil || len(values) == 0 {
		return meta
	}
	out := make(map[string]any, len(meta))
	for key, value := range meta {
		out[key] = replaceValuesInValue(value, values)
	}
	return out
}

func replaceValuesInValue(value any, secrets map[string]string) any {
	switch v := value.(type) {
	case string:
		return ReplaceValues(v, secrets)
	case error:
		return ReplaceValues(v.Error(), secrets)
	case map[string]any:
		return ReplaceValuesInMap(v, secrets)
	case map[string]string:
		out := make(map[string]string, len(v))
		for key, val := range v {
			out[key] = ReplaceValues(val, secrets)
		}
		return out
	case []string:
		out := make([]string, len(v))
		for i, item := range v {
			out[i] = ReplaceValues(item, secrets)
		}
		return out
	case []any:
		out := make([]any, len(v))
		for i, item := range v {
			out[i] = replaceValuesInValue(item, secrets)
		}
		return out
	default:
		return value
	}
}
