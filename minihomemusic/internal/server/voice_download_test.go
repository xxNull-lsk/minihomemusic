package server

import (
	"context"
	"errors"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"

	"minihomemusic/internal/auditlog"
	"minihomemusic/internal/config"
	"minihomemusic/internal/model"
	"minihomemusic/internal/player"
)

type fakeDownloadCall struct {
	Source   string
	ID       string
	DestDir  string
	BaseName string
}

type fakeOnlineService struct {
	t           *testing.T
	mu          sync.Mutex
	results     []model.Track
	searchErr   error
	downloadErr map[string]error
	queries     []string
	limits      []int
	offsets     []int
	downloads   []fakeDownloadCall
}

func (f *fakeOnlineService) Search(_ context.Context, query string, limit int) ([]model.Track, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.queries = append(f.queries, query)
	f.limits = append(f.limits, limit)
	if f.searchErr != nil {
		return nil, f.searchErr
	}
	return append([]model.Track(nil), f.results...), nil
}

func (f *fakeOnlineService) SearchPage(_ context.Context, query string, offset, limit int) ([]model.Track, int, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.queries = append(f.queries, query)
	f.limits = append(f.limits, limit)
	f.offsets = append(f.offsets, offset)
	if f.searchErr != nil {
		return nil, 0, f.searchErr
	}
	total := len(f.results)
	if offset >= total {
		return []model.Track{}, total, nil
	}
	end := offset + limit
	if end > total {
		end = total
	}
	return append([]model.Track(nil), f.results[offset:end]...), total, nil
}

func (f *fakeOnlineService) Resolve(context.Context, string, string) (string, error) {
	return "", errors.New("not implemented")
}

func (f *fakeOnlineService) Stream(w http.ResponseWriter, _ *http.Request, _, _ string) {
	http.Error(w, "not implemented", http.StatusNotImplemented)
}

func (f *fakeOnlineService) DownloadTrack(_ context.Context, source, id, destDir, baseName string) (string, error) {
	f.mu.Lock()
	f.downloads = append(f.downloads, fakeDownloadCall{Source: source, ID: id, DestDir: destDir, BaseName: baseName})
	err := f.downloadErr[id]
	f.mu.Unlock()
	if err != nil {
		return "", err
	}
	if err := os.MkdirAll(destDir, 0o755); err != nil {
		return "", err
	}
	target := filepath.Join(destDir, baseName+".wav")
	writeWAV(f.t, target, 8000, 800)
	return target, nil
}

func (f *fakeOnlineService) searchCalls() []string {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]string(nil), f.queries...)
}

func (f *fakeOnlineService) downloadCalls() []fakeDownloadCall {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]fakeDownloadCall(nil), f.downloads...)
}

func onlineCandidate(id, title, artist string) model.Track {
	return model.Track{
		ID:        "online:netease:" + id,
		Type:      "online",
		Source:    "netease",
		RemoteID:  id,
		Title:     title,
		Artist:    artist,
		Duration:  200,
		StreamURL: "/api/stream/online?source=netease&id=" + id,
	}
}

func setupVoiceAutoEnv(t *testing.T, svc onlineService) (*testEnv, *serverFakeSpeaker, config.Config) {
	t.Helper()
	env := newTestEnv(t)
	if _, err := env.store.Update(func(c *config.Config) error {
		c.Hostname = "http://speaker.local:8090"
		c.DeviceDID = "did-1"
		return nil
	}); err != nil {
		t.Fatalf("update config: %v", err)
	}
	env.srv.setOnline(svc)
	speaker := &serverFakeSpeaker{}
	env.srv.player = player.New(speaker)
	env.srv.player.SetOnUpdate(func(state player.State) { env.srv.broker.Publish("player", state) })
	env.srv.player.SetStreamURLDecorator(env.srv.decorateSpeakerStreamURL)
	t.Cleanup(func() { env.srv.player.ClearQueue(context.Background()) })
	return env, speaker, env.store.Get()
}

func TestVoicePlaySongAutoDownloadsWhenLibraryMisses(t *testing.T) {
	fake := &fakeOnlineService{t: t, results: []model.Track{
		onlineCandidate("1001", "卡农", "Pachelbel"),
	}}
	env, speaker, cfg := setupVoiceAutoEnv(t, fake)
	device := model.Device{DID: "did-1", DeviceID: "dev-1", Name: "Xiaomi 智能音箱", Hardware: "OH2", Online: true}

	intent, result, err := env.srv.handleVoiceQuery(context.Background(), device, "小爱同学，播放本地歌曲 卡农。", cfg)
	if err != nil {
		t.Fatalf("handleVoiceQuery: %v", err)
	}
	if intent != "play_song" || !strings.Contains(result, "自动搜索下载并播放") || !strings.Contains(result, "卡农") {
		t.Fatalf("intent/result = %q / %q", intent, result)
	}
	if queries := fake.searchCalls(); len(queries) != 1 || queries[0] != "卡农" {
		t.Fatalf("search queries = %v", queries)
	}
	if fake.limits[0] != voiceAutoDownloadLimit {
		t.Fatalf("search limit = %d, want %d", fake.limits[0], voiceAutoDownloadLimit)
	}
	downloads := fake.downloadCalls()
	if len(downloads) != 1 {
		t.Fatalf("downloads = %+v", downloads)
	}
	wantDir := filepath.Join(env.musicDir, "自动下载")
	dl := downloads[0]
	if dl.Source != "netease" || dl.ID != "1001" || dl.DestDir != wantDir || dl.BaseName != "卡农-Pachelbel" {
		t.Fatalf("download call = %+v", dl)
	}
	downloadedPath := filepath.Join(wantDir, "卡农-Pachelbel.wav")
	if info, err := os.Stat(downloadedPath); err != nil || info.Size() == 0 {
		t.Fatalf("downloaded file missing: %v", err)
	}

	// The new file is indexed in the library and visible as its own folder playlist.
	tracks := env.tracks("")
	if tracks.Total != 1 || len(tracks.Tracks) != 1 {
		t.Fatalf("library tracks = %+v", tracks)
	}
	track := tracks.Tracks[0]
	if track.Type != "local" || track.Title != "卡农" || track.Artist != "Pachelbel" || track.PlaylistName != "自动下载" {
		t.Fatalf("downloaded track = %+v", track)
	}
	if canonical, ok := env.srv.getLibrary().Track(track.ID); !ok || canonical.Path != downloadedPath {
		t.Fatalf("track path = %q, %v, want %q", canonical.Path, ok, downloadedPath)
	}
	foundFolder := false
	for _, playlist := range env.srv.getLibrary().Playlists() {
		if playlist.Name == "自动下载" && playlist.Kind == "folder" && playlist.Count == 1 {
			foundFolder = true
		}
	}
	if !foundFolder {
		t.Fatalf("missing 自动下载 playlist: %+v", env.srv.getLibrary().Playlists())
	}

	state := env.srv.player.State()
	if !state.Playing || state.Target != player.TargetSpeaker || state.Track == nil || state.Track.ID != track.ID {
		t.Fatalf("player state = %+v", state)
	}
	if call, ok := speaker.last("PlayURL"); !ok || call.DID != "did-1" {
		t.Fatalf("PlayURL call = %+v, %v", call, ok)
	} else {
		assertSpeakerStreamURL(t, env.srv, call.URL, cfg.Hostname, track.StreamURL)
	}

	// A repeated request now matches the local downloaded file and does not search again.
	intent, result, err = env.srv.handleVoiceQuery(context.Background(), device, "播放本地歌曲 卡农", cfg)
	if err != nil {
		t.Fatalf("second handleVoiceQuery: %v", err)
	}
	if intent != "play_song" || !strings.Contains(result, "播放本地歌曲") || strings.Contains(result, "自动搜索下载") {
		t.Fatalf("second intent/result = %q / %q", intent, result)
	}
	if len(fake.searchCalls()) != 1 || len(fake.downloadCalls()) != 1 {
		t.Fatalf("second request hit online again: queries=%v downloads=%v", fake.searchCalls(), fake.downloadCalls())
	}
}

func TestVoiceAutoDownloadFallsBackToNextCandidate(t *testing.T) {
	fake := &fakeOnlineService{
		t: t,
		results: []model.Track{
			onlineCandidate("1001", "卡农", "VIP Artist"),
			onlineCandidate("1002", "卡农 (钢琴版)", "Good Artist"),
		},
		downloadErr: map[string]error{"1001": errors.New("暂无可用音源")},
	}
	env, _, cfg := setupVoiceAutoEnv(t, fake)
	device := model.Device{DID: "did-1", DeviceID: "dev-1"}

	intent, result, err := env.srv.handleVoiceQuery(context.Background(), device, "播放本地歌曲 卡农", cfg)
	if err != nil {
		t.Fatalf("handleVoiceQuery: %v", err)
	}
	if intent != "play_song" || !strings.Contains(result, "卡农 (钢琴版)") {
		t.Fatalf("intent/result = %q / %q", intent, result)
	}
	downloads := fake.downloadCalls()
	if len(downloads) != 2 || downloads[0].ID != "1001" || downloads[1].ID != "1002" {
		t.Fatalf("download attempts = %+v", downloads)
	}
	if _, err := os.Stat(filepath.Join(env.musicDir, "自动下载", "卡农 (钢琴版)-Good Artist.wav")); err != nil {
		t.Fatalf("fallback file missing: %v", err)
	}
	audit := env.srv.audit.Query(auditlog.Filter{Type: auditlog.TypeSystem, Keyword: "auto_download"})
	found := false
	for _, entry := range audit.Entries {
		if entry.Action != "auto_download" {
			continue
		}
		found = true
		if entry.Status != auditlog.StatusSuccess || !strings.Contains(entry.Message, "自动搜索下载完成") {
			t.Fatalf("auto_download audit entry = %+v", entry)
		}
		if entry.Meta["query"] != "卡农" || entry.Meta["attempts"] != 2 {
			t.Fatalf("auto_download audit meta = %+v", entry.Meta)
		}
		failures, _ := entry.Meta["failed_attempts"].([]string)
		if len(failures) != 1 || !strings.Contains(failures[0], "1001") && !strings.Contains(failures[0], "VIP Artist") {
			t.Fatalf("failed_attempts = %#v", entry.Meta["failed_attempts"])
		}
	}
	if !found {
		t.Fatalf("missing auto_download audit entry: %+v", audit.Entries)
	}
}

func TestOnlineSearchAuditLogging(t *testing.T) {
	env := newTestEnv(t)
	fake := &fakeOnlineService{t: t, results: []model.Track{
		onlineCandidate("2001", "晴天", "周杰伦"),
		onlineCandidate("2002", "晴天 (Live)", "周杰伦"),
	}}
	env.srv.setOnline(fake)
	resp := env.request(http.MethodGet, "/api/search?q="+url.QueryEscape("晴天")+"&source=netease", nil)
	env.expectStatus(resp, http.StatusOK)

	audit := env.srv.audit.Query(auditlog.Filter{Type: auditlog.TypeSystem, Keyword: "online_search"})
	found := false
	for _, entry := range audit.Entries {
		if entry.Action != "online_search" {
			continue
		}
		found = true
		if entry.Status != auditlog.StatusSuccess || entry.Meta["query"] != "晴天" ||
			entry.Meta["source"] != "netease" || entry.Meta["result_count"] != 2 ||
			entry.Meta["first_title"] != "晴天" {
			t.Fatalf("online_search audit entry = %+v", entry)
		}
	}
	if !found {
		t.Fatalf("missing online_search audit entry: %+v", audit.Entries)
	}

	// A failing search is also recorded with its error.
	env.srv.setOnline(&fakeOnlineService{t: t, searchErr: errors.New("上游超时")})
	failResp := env.request(http.MethodGet, "/api/search?q="+url.QueryEscape("卡农")+"&source=netease", nil)
	env.expectStatus(failResp, http.StatusBadGateway)
	audit = env.srv.audit.Query(auditlog.Filter{Type: auditlog.TypeSystem, Keyword: "online_search", Status: auditlog.StatusFailure})
	if audit.Total != 1 || !strings.Contains(audit.Entries[0].Message, "在线搜索") || audit.Entries[0].Meta["error"] != "上游超时" {
		t.Fatalf("failed online_search audit = %+v", audit)
	}
}

func TestVoiceLocalMatchSkipsOnlineSearch(t *testing.T) {
	fake := &fakeOnlineService{t: t}
	env, _, cfg := setupVoiceAutoEnv(t, fake)
	writeWAV(t, filepath.Join(env.musicDir, "本地", "卡农-Pachelbel.wav"), 8000, 800)
	env.scan()

	_, result, err := env.srv.handleVoiceQuery(context.Background(), model.Device{DID: "did-1", DeviceID: "dev-1"}, "播放本地歌曲 卡农", cfg)
	if err != nil {
		t.Fatalf("handleVoiceQuery: %v", err)
	}
	if !strings.Contains(result, "播放本地歌曲") || strings.Contains(result, "自动搜索下载") {
		t.Fatalf("result = %q", result)
	}
	if calls := fake.searchCalls(); len(calls) != 0 {
		t.Fatalf("local match still searched online: %v", calls)
	}
}

func TestVoiceAutoDownloadErrors(t *testing.T) {
	device := model.Device{DID: "did-1", DeviceID: "dev-1"}
	cases := []struct {
		name string
		fake *fakeOnlineService
		want string
	}{
		{
			name: "search error",
			fake: &fakeOnlineService{t: t, searchErr: errors.New("网络不可用")},
			want: "在线搜索失败",
		},
		{
			name: "no matching result",
			fake: &fakeOnlineService{t: t, results: []model.Track{onlineCandidate("1001", "完全无关的歌", "Someone")}},
			want: "都没有找到",
		},
		{
			name: "download failure",
			fake: &fakeOnlineService{
				t:           t,
				results:     []model.Track{onlineCandidate("1001", "卡农", "Pachelbel")},
				downloadErr: map[string]error{"1001": errors.New("vip only")},
			},
			want: "下载失败",
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			env, _, cfg := setupVoiceAutoEnv(t, tc.fake)
			intent, result, err := env.srv.handleVoiceQuery(context.Background(), device, "播放本地歌曲 卡农", cfg)
			if err == nil {
				t.Fatalf("expected error, intent=%q result=%q", intent, result)
			}
			if !strings.Contains(err.Error(), tc.want) {
				t.Fatalf("err = %v, want contains %q", err, tc.want)
			}
		})
	}
}
