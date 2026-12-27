package server

import (
	"net/http"
	"testing"

	"minihomemusic/internal/voiceplugins"
)

func TestServerWiresMiHomeContextForVoicePlugins(t *testing.T) {
	env := newTestEnv(t)
	script := `module.exports = {
  name: "米家桥接检查",
  version: "1.0.0",
  match: "检查米家桥接",
  handler(ctx) {
    if (!ctx.mihome) { return "missing"; }
    const keys = ["devices", "spec", "get", "set", "action"].filter(function (key) {
      return typeof ctx.mihome[key] === "function";
    });
    return typeof ctx.mihome + ":" + keys.join(",");
  }
};`
	saveResp := env.request(http.MethodPost, "/api/voice/plugins/save", map[string]any{
		"file_name": "mihome-check.js",
		"script":    script,
	})
	env.expectStatus(saveResp, http.StatusOK)
	saved := decodeBody[nativeVoicePluginSaveResponse](t, saveResp).Plugin
	testResp := env.request(http.MethodPost, "/api/voice/plugins/test", map[string]any{
		"id": saved.ID, "query": "检查米家桥接",
	})
	env.expectStatus(testResp, http.StatusOK)
	got := decodeBody[voiceplugins.ExecResult](t, testResp)
	if !got.Matched || got.Error != "" || got.Result != "object:devices,spec,get,set,action" {
		t.Fatalf("mihome context result = %+v", got)
	}
}
