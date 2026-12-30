package server

import (
	"context"
	"errors"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"testing"
)

type fakeLyricsCall struct {
	Source string
	ID     string
}

// fakeLyricsOnline embeds fakeOnlineService so it satisfies onlineService, and
// adds the onlineMediaEnhancer methods used by the lyrics handlers.
type fakeLyricsOnline struct {
	fakeOnlineService
	mu        sync.Mutex
	lyrics    map[string]string
	lyricsErr error
	calls     []fakeLyricsCall
}

func (f *fakeLyricsOnline) SongLyrics(_ context.Context, source, id string) (string, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.calls = append(f.calls, fakeLyricsCall{Source: source, ID: id})
	if f.lyricsErr != nil {
		return "", f.lyricsErr
	}
	text, ok := f.lyrics[id]
	if !ok {
		return "", errors.New("该歌曲暂无歌词")
	}
	return text, nil
}

func (f *fakeLyricsOnline) DownloadImage(context.Context, string, int64) ([]byte, string, error) {
	return nil, "", errors.New("not implemented")
}

func (f *fakeLyricsOnline) snapshotCalls() []fakeLyricsCall {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]fakeLyricsCall(nil), f.calls...)
}

func TestLibraryLyricsPreviewDoesNotPersist(t *testing.T) {
	env := newTestEnv(t)
	alpha, _ := env.scanFixtures()
	fake := &fakeLyricsOnline{lyrics: map[string]string{"1001": "[00:00.00] Preview Line"}}
	env.srv.setOnline(fake)

	resp := env.request(http.MethodPost, "/api/library/lyrics/preview", map[string]any{
		"remote_id": "1001",
	})
	env.expectStatus(resp, http.StatusOK)
	got := decodeBody[struct {
		OK     bool   `json:"ok"`
		Lyrics string `json:"lyrics"`
	}](t, resp)
	if !got.OK || got.Lyrics != "[00:00.00] Preview Line" {
		t.Fatalf("preview response = %+v", got)
	}
	calls := fake.snapshotCalls()
	if len(calls) != 1 || calls[0].Source != "netease" || calls[0].ID != "1001" {
		t.Fatalf("SongLyrics calls = %+v", calls)
	}

	// Preview must not write lyrics into the local library.
	localResp := env.request(http.MethodGet, "/api/library/lyrics?id="+url.QueryEscape(alpha.ID), nil)
	env.expectStatus(localResp, http.StatusOK)
	if got := decodeBody[struct {
		Lyrics string `json:"lyrics"`
	}](t, localResp).Lyrics; got != "" {
		t.Fatalf("preview persisted lyrics to library: %q", got)
	}

	// Download endpoint still saves lyrics using the shared helper.
	saveResp := env.request(http.MethodPost, "/api/library/lyrics", map[string]any{
		"track_id":  alpha.ID,
		"remote_id": "1001",
	})
	env.expectStatus(saveResp, http.StatusOK)
	localResp = env.request(http.MethodGet, "/api/library/lyrics?id="+url.QueryEscape(alpha.ID), nil)
	env.expectStatus(localResp, http.StatusOK)
	if got := decodeBody[struct {
		Lyrics string `json:"lyrics"`
	}](t, localResp).Lyrics; got != "[00:00.00] Preview Line" {
		t.Fatalf("saved lyrics = %q", got)
	}
}

func TestLibraryLyricsPreviewValidationAndErrors(t *testing.T) {
	env := newTestEnv(t)
	fake := &fakeLyricsOnline{
		lyricsErr: errors.New("上游歌词接口失败"),
	}
	env.srv.setOnline(fake)

	missing := env.request(http.MethodPost, "/api/library/lyrics/preview", map[string]any{
		"source": "netease",
	})
	env.expectStatus(missing, http.StatusBadRequest)
	if !strings.Contains(string(missing.Body), "缺少歌词来源歌曲 ID") {
		t.Fatalf("missing remote_id body = %s", missing.Body)
	}
	if calls := fake.snapshotCalls(); len(calls) != 0 {
		t.Fatalf("SongLyrics should not be called without remote_id: %+v", calls)
	}

	upstream := env.request(http.MethodPost, "/api/library/lyrics/preview", map[string]any{
		"remote_id": "1001",
		"source":    "netease",
	})
	env.expectStatus(upstream, http.StatusBadGateway)
	if !strings.Contains(string(upstream.Body), "上游歌词接口失败") {
		t.Fatalf("upstream error body = %s", upstream.Body)
	}

	// Plugin source errors also map to 502 via the shared helper.
	pluginErr := env.request(http.MethodPost, "/api/library/lyrics/preview", map[string]any{
		"remote_id": "abc",
		"source":    "plugin:missing-plugin",
	})
	env.expectStatus(pluginErr, http.StatusBadGateway)
}
