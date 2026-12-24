package server

import (
	"encoding/json"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestSystemChangelog(t *testing.T) {
	env := newTestEnv(t)

	missing := env.request(http.MethodGet, "/api/system/changelog", nil)
	env.expectStatus(missing, http.StatusOK)
	var missingBody changelogResponse
	if err := json.Unmarshal(missing.Body, &missingBody); err != nil {
		t.Fatalf("decode missing changelog: %v", err)
	}
	if missingBody.Found || missingBody.Content != "" {
		t.Fatalf("missing changelog = %+v", missingBody)
	}

	content := "# 更新记录\n\n## v1.0.33 · 2026-12-24\n\n- 测试更新内容\n\n## v1.0.32 · 2026-12-23\n\n- 历史版本\n"
	changelogPath := filepath.Join(env.dir, "update.md")
	if err := os.WriteFile(changelogPath, []byte(content), 0o644); err != nil {
		t.Fatalf("write update.md: %v", err)
	}

	resp := env.request(http.MethodGet, "/api/system/changelog", nil)
	env.expectStatus(resp, http.StatusOK)
	var body changelogResponse
	if err := json.Unmarshal(resp.Body, &body); err != nil {
		t.Fatalf("decode changelog: %v", err)
	}
	if !body.Found || body.Content != content || body.Path != changelogPath || body.UpdatedAt.IsZero() {
		t.Fatalf("changelog = %+v", body)
	}
	if !strings.Contains(body.Content, "v1.0.32") || !strings.Contains(body.Content, "测试更新内容") {
		t.Fatalf("changelog content = %q", body.Content)
	}

	unauth := env.doRequest(http.MethodGet, "/api/system/changelog", nil, requestOptions{noAuth: true})
	env.expectStatus(unauth, http.StatusUnauthorized)
}
