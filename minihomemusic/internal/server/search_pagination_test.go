package server

import (
	"fmt"
	"net/http"
	"testing"

	"minihomemusic/internal/model"
)

func TestOnlineSearchAllSourcesPagination(t *testing.T) {
	env := newTestEnv(t)
	fake := &fakeOnlineService{t: t}
	for i := 0; i < 60; i++ {
		fake.results = append(fake.results, onlineCandidate(
			fmt.Sprintf("%d", 5000+i),
			fmt.Sprintf("网易歌曲%d", i),
			"歌手",
		))
	}
	env.srv.setOnline(fake)

	pluginSource := `
const total = 60;
module.exports = {
  platform: "分页插件",
  version: "1.0.0",
  async search(query, page, type, limit) {
    const size = Number(limit) > 0 ? Math.min(Number(limit), 50) : 24;
    const start = (Math.max(1, Number(page) || 1) - 1) * size;
    const data = [];
    for (let i = 0; i < size && start + i < total; i++) {
      const n = start + i;
      data.push({ id: "q" + n, title: "插件歌曲" + n, artist: "歌手" });
    }
    return { isEnd: start + data.length >= total, data };
  }
};`
	if _, err := env.srv.plugins.InstallUpload("pagination-test.js", []byte(pluginSource)); err != nil {
		t.Fatalf("InstallUpload: %v", err)
	}

	type response struct {
		Page    int           `json:"page"`
		Limit   int           `json:"limit"`
		Total   int           `json:"total"`
		HasMore bool          `json:"has_more"`
		Results []model.Track `json:"results"`
	}
	seen := make(map[string]bool)
	total := 0
	pages := 0
	for page := 1; page <= 10; page++ {
		resp := env.request(http.MethodGet, fmt.Sprintf("/api/search?q=paged&source=all&page=%d", page), nil)
		env.expectStatus(resp, http.StatusOK)
		body := decodeBody[response](t, resp)
		if body.Page != page || body.Limit != 24 || body.Total != 0 {
			t.Fatalf("page %d metadata = %+v", page, body)
		}
		if len(body.Results) > 24 {
			t.Fatalf("page %d returned %d results", page, len(body.Results))
		}
		for _, track := range body.Results {
			if seen[track.ID] {
				t.Fatalf("page %d repeated track %s", page, track.ID)
			}
			seen[track.ID] = true
		}
		total += len(body.Results)
		pages = page
		if !body.HasMore {
			break
		}
	}
	if pages != 5 || total != 120 || len(seen) != 120 {
		t.Fatalf("pagination pages=%d total=%d unique=%d, want 5/120/120", pages, total, len(seen))
	}
	if !seen["online:netease:5000"] || !seen["online:netease:5059"] ||
		!seen["plugin:"+pluginIDForTest(env, "分页插件")+":q0"] ||
		!seen["plugin:"+pluginIDForTest(env, "分页插件")+":q59"] {
		t.Fatalf("pagination missed expected tracks; unique=%d", len(seen))
	}
}

func pluginIDForTest(env *testEnv, platform string) string {
	for _, info := range env.srv.plugins.List() {
		if info.Platform == platform {
			return info.ID
		}
	}
	return ""
}
