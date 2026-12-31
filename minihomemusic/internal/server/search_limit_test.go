package server

import (
	"fmt"
	"net/http"
	"testing"

	"minihomemusic/internal/model"
)

func TestOnlineSearchPaginationDefaultsAndLimits(t *testing.T) {
	env := newTestEnv(t)
	fake := &fakeOnlineService{t: t}
	for i := 0; i < 30; i++ {
		fake.results = append(fake.results, onlineCandidate(
			fmt.Sprintf("%d", 1000+i),
			fmt.Sprintf("song-%d", i),
			"artist",
		))
	}
	env.srv.setOnline(fake)

	type searchResponse struct {
		Query    string        `json:"query"`
		Source   string        `json:"source"`
		Page     int           `json:"page"`
		Limit    int           `json:"limit"`
		Total    int           `json:"total"`
		HasMore  bool          `json:"has_more"`
		Results  []model.Track `json:"results"`
		Warnings []string      `json:"warnings"`
	}
	call := func(query string) searchResponse {
		t.Helper()
		resp := env.request(http.MethodGet, "/api/search"+query, nil)
		env.expectStatus(resp, http.StatusOK)
		return decodeBody[searchResponse](t, resp)
	}

	first := call("?q=hello&source=netease")
	if first.Page != 1 || first.Limit != 24 || first.Total != 30 || !first.HasMore ||
		len(first.Results) != 24 || first.Results[0].RemoteID != "1000" || first.Results[23].RemoteID != "1023" {
		t.Fatalf("default page = %+v", first)
	}

	second := call("?q=hello&source=netease&page=2&limit=7")
	if second.Page != 2 || second.Limit != 7 || second.Total != 30 || !second.HasMore ||
		len(second.Results) != 7 || second.Results[0].RemoteID != "1007" || second.Results[6].RemoteID != "1013" {
		t.Fatalf("second page = %+v", second)
	}

	clamped := call("?q=hello&source=netease&limit=100")
	if clamped.Page != 1 || clamped.Limit != 50 || clamped.Total != 30 || clamped.HasMore ||
		len(clamped.Results) != 30 {
		t.Fatalf("clamped page = %+v", clamped)
	}

	empty := call("?q=&source=netease")
	if empty.Page != 1 || empty.Limit != 24 || empty.Total != 0 || empty.HasMore ||
		empty.Results == nil || len(empty.Results) != 0 {
		t.Fatalf("empty search = %+v", empty)
	}

	fake.mu.Lock()
	limits := append([]int(nil), fake.limits...)
	offsets := append([]int(nil), fake.offsets...)
	fake.mu.Unlock()
	if len(limits) != 3 || limits[0] != 24 || limits[1] != 7 || limits[2] != 50 {
		t.Fatalf("upstream limits = %v, want [24 7 50]", limits)
	}
	if len(offsets) != 3 || offsets[0] != 0 || offsets[1] != 7 || offsets[2] != 0 {
		t.Fatalf("upstream offsets = %v, want [0 7 0]", offsets)
	}
}
