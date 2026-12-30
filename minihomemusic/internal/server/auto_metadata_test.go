package server

import (
	"context"
	"errors"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"testing"

	"minihomemusic/internal/model"
)

type fakeAutoMetadataOnline struct {
	fakeOnlineService
	mu        sync.Mutex
	imageErr  error
	lyricsErr error
}

func (f *fakeAutoMetadataOnline) SongLyrics(_ context.Context, source, id string) (string, error) {
	if f.lyricsErr != nil {
		return "", f.lyricsErr
	}
	return "[00:00.00] 自动下载歌词\n[00:05.00] Auto Line", nil
}

func (f *fakeAutoMetadataOnline) DownloadImage(_ context.Context, rawURL string, _ int64) ([]byte, string, error) {
	if f.imageErr != nil {
		return nil, "", f.imageErr
	}
	return []byte{0x89, 'P', 'N', 'G', 0x0d, 0x0a, 0x1a, 0x0a}, "image/png", nil
}

func TestLibraryAutoMetadataDownloadsMissingCoverAndLyrics(t *testing.T) {
	env := newTestEnv(t)
	alpha, _ := env.scanFixtures()
	fake := &fakeAutoMetadataOnline{
		fakeOnlineService: fakeOnlineService{
			results: []model.Track{{
				ID:        "online:netease:1001",
				Type:      "online",
				Source:    "netease",
				RemoteID:  "1001",
				Title:     alpha.Title,
				Artist:    alpha.Artist,
				Cover:     "https://cover.test/alpha.png",
				StreamURL: "/api/stream/online?source=netease&id=1001",
			}},
		},
	}
	env.srv.setOnline(fake)

	resp := env.request(http.MethodPost, "/api/library/tracks/auto-metadata", map[string]any{
		"track_id": alpha.ID,
	})
	env.expectStatus(resp, http.StatusOK)
	got := decodeBody[autoMetadataResponse](t, resp)
	if !got.OK || !got.CoverUpdated || !got.LyricsUpdated {
		t.Fatalf("auto metadata response = %+v", got)
	}
	if !strings.Contains(got.Cover, "/api/library/cover") {
		t.Fatalf("cover URL = %q", got.Cover)
	}
	if !strings.Contains(got.Lyrics, "自动下载歌词") {
		t.Fatalf("lyrics = %q", got.Lyrics)
	}
	if calls := fake.searchCalls(); len(calls) != 1 {
		t.Fatalf("search calls = %v, want 1", calls)
	}

	lyricsResp := env.request(http.MethodGet, "/api/library/lyrics?id="+url.QueryEscape(alpha.ID), nil)
	env.expectStatus(lyricsResp, http.StatusOK)
	if lyrics := decodeBody[struct {
		Lyrics string `json:"lyrics"`
	}](t, lyricsResp).Lyrics; !strings.Contains(lyrics, "自动下载歌词") {
		t.Fatalf("saved lyrics = %q", lyrics)
	}
	coverResp := env.request(http.MethodGet, got.Cover, nil)
	env.expectStatus(coverResp, http.StatusOK)
	if string(coverResp.Body) == "" {
		t.Fatal("saved cover is empty")
	}

	// A second call with both metadata present must not search again.
	second := env.request(http.MethodPost, "/api/library/tracks/auto-metadata", map[string]any{
		"track_id": alpha.ID,
	})
	env.expectStatus(second, http.StatusOK)
	again := decodeBody[autoMetadataResponse](t, second)
	if !again.OK || again.CoverUpdated || again.LyricsUpdated || again.Errors != nil {
		t.Fatalf("second auto metadata response = %+v", again)
	}
	if again.Cover == "" || !strings.Contains(again.Lyrics, "自动下载歌词") {
		t.Fatalf("existing metadata not returned: %+v", again)
	}
	if calls := fake.searchCalls(); len(calls) != 1 {
		t.Fatalf("search calls after cached = %v, want 1", calls)
	}
}

func TestLibraryAutoMetadataReportsFailuresWithoutSaving(t *testing.T) {
	env := newTestEnv(t)
	alpha, _ := env.scanFixtures()
	fake := &fakeAutoMetadataOnline{
		fakeOnlineService: fakeOnlineService{
			results: []model.Track{{
				ID:        "online:netease:1001",
				Type:      "online",
				Source:    "netease",
				RemoteID:  "1001",
				Title:     alpha.Title,
				Artist:    alpha.Artist,
				Cover:     "https://cover.test/alpha.png",
				StreamURL: "/api/stream/online?source=netease&id=1001",
			}},
		},
		imageErr:  errors.New("封面下载超时"),
		lyricsErr: errors.New("歌词接口失败"),
	}
	env.srv.setOnline(fake)

	resp := env.request(http.MethodPost, "/api/library/tracks/auto-metadata", map[string]any{
		"track_id": alpha.ID,
	})
	env.expectStatus(resp, http.StatusOK)
	got := decodeBody[autoMetadataResponse](t, resp)
	if got.OK || got.CoverUpdated || got.LyricsUpdated {
		t.Fatalf("failed auto metadata response = %+v", got)
	}
	if len(got.Errors) != 2 {
		t.Fatalf("errors = %v, want cover and lyrics failure", got.Errors)
	}
	joined := strings.Join(got.Errors, " | ")
	if !strings.Contains(joined, "封面") || !strings.Contains(joined, "歌词") {
		t.Fatalf("errors = %q", joined)
	}
	lyricsResp := env.request(http.MethodGet, "/api/library/lyrics?id="+url.QueryEscape(alpha.ID), nil)
	env.expectStatus(lyricsResp, http.StatusOK)
	if lyrics := decodeBody[struct {
		Lyrics string `json:"lyrics"`
	}](t, lyricsResp).Lyrics; lyrics != "" {
		t.Fatalf("failed lyrics were saved: %q", lyrics)
	}
}

func TestLibraryAutoMetadataValidatesTrack(t *testing.T) {
	env := newTestEnv(t)
	_, _ = env.scanFixtures()

	missing := env.request(http.MethodPost, "/api/library/tracks/auto-metadata", map[string]any{
		"track_id": "local:missing",
	})
	env.expectStatus(missing, http.StatusNotFound)

	noID := env.request(http.MethodPost, "/api/library/tracks/auto-metadata", map[string]any{})
	env.expectStatus(noID, http.StatusBadRequest)
}
