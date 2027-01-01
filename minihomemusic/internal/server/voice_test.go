package server

import (
	"context"
	"net/http/httptest"
	"strings"
	"testing"

	"minihomemusic/internal/config"
	"minihomemusic/internal/model"
	"minihomemusic/internal/player"
)

func configWithHost(host string, port int) config.Config {
	return config.Config{Hostname: host, Port: port}
}

func TestParseVoiceCommand(t *testing.T) {
	cases := []struct {
		query  string
		intent string
		arg    string
	}{
		{"小爱同学，播放本地歌曲 卡农。", "play_song", "卡农"},
		{"播放本地歌曲晴天", "play_song", "晴天"},
		{"帮我播放本地歌曲 的 卡农！", "play_song", "卡农"},
		{"播放本地歌曲", "play_song", ""},
		{"小爱同学，播放本地音乐 卡农。", "play_song", "卡农"},
		{"播放本地音乐卡农", "play_song", "卡农"},
		{"帮我播放本地音乐的 晴天！", "play_song", "晴天"},
		{"播放本地音乐", "play_song", ""},
		{"播放歌曲 卡农", "play_song", "卡农"},
		{"小爱同学，播放歌曲 卡农。", "play_song", "卡农"},
		{"播放歌曲", "play_song", ""},
		{"播放音乐 晴天", "play_song", "晴天"},
		{"播放音乐", "play_song", ""},
		{"播放 卡农", "play_flexible", "卡农"},
		{"播放卡农", "play_flexible", "卡农"},
		{"帮我播放 纯音乐", "play_flexible", "纯音乐"},
		{"播放周杰伦的歌", "play_artist", "周杰伦"},
		{"播放 周杰伦 的歌曲", "play_artist", "周杰伦"},
		{"播放本地歌单 纯音乐", "play_playlist", "纯音乐"},
		{"播放本地列表华语", "play_playlist", "华语"},
		{"播放歌单 纯音乐", "play_playlist", "纯音乐"},
		{"播放列表华语", "play_playlist", "华语"},
		{"播放本地收藏", "play_playlist", "收藏"},
		{"播放本地收藏歌单", "play_playlist", "收藏"},
		{"播放收藏", "play_flexible", "收藏"},
		{"放歌曲 晴天", "", ""},
		{"下一首", "next", ""},
		{"切歌", "next", ""},
		{"上一曲", "prev", ""},
		{"暂停播放", "pause", ""},
		{"继续播放", "resume", ""},
		{"停", "stop", ""},
		{"停一下", "stop", ""},
		{"停止", "stop", ""},
		{"停止播放", "stop", ""},
		{"停止播放吧", "stop", ""},
		{"关闭", "stop", ""},
		{"关闭音乐", "stop", ""},
		{"关掉音乐", "stop", ""},
		{"关机", "stop", ""},
		{"刷新智能推荐歌单", "refresh_recommend", ""},
		{"小爱同学，刷新智能推荐歌单。", "refresh_recommend", ""},
		{"随机播放", "mode", "shuffle"},
		{"单曲循环", "mode", "repeat_one"},
		{"全部循环", "mode", "repeat_all"},
		{"顺序播放", "mode", "sequence"},
		{"加入收藏", "favorite_add", ""},
		{"取消收藏", "favorite_remove", ""},
		{"今天天气怎么样", "", ""},
	}
	for _, tc := range cases {
		intent, arg := parseVoiceCommand(tc.query)
		if intent != tc.intent || arg != tc.arg {
			t.Errorf("parseVoiceCommand(%q) = (%q, %q), want (%q, %q)", tc.query, intent, arg, tc.intent, tc.arg)
		}
	}
}

func TestVoiceStopCommandsStopSpeakerPlayback(t *testing.T) {
	env := newTestEnv(t)
	speaker := &serverFakeSpeaker{}
	env.srv.player = player.New(speaker)
	env.srv.player.SetOnUpdate(func(player.State) {})
	env.srv.player.SetStreamURLDecorator(env.srv.decorateSpeakerStreamURL)
	t.Cleanup(func() { env.srv.player.ClearQueue(context.Background()) })
	track := model.Track{
		ID: "local:t1", Type: "local", Title: "卡农",
		StreamURL: "/api/stream/local?id=local%3At1", Duration: 120,
	}
	device := model.Device{DID: "did-1", DeviceID: "dev-1"}
	phrases := []string{"停", "停止", "停止播放", "关闭", "关闭音乐", "关掉音乐", "停止播放吧"}
	for _, phrase := range phrases {
		if _, err := env.srv.player.Play(context.Background(), player.PlayRequest{
			Track: &track, Target: player.TargetSpeaker, DeviceDID: "did-1", BaseURL: "http://host:8090",
		}); err != nil {
			t.Fatalf("Play before %q: %v", phrase, err)
		}
		intent, result, err := env.srv.handleVoiceQuery(context.Background(), device, phrase, env.store.Get())
		if err != nil {
			t.Fatalf("handleVoiceQuery(%q): %v", phrase, err)
		}
		if intent != "stop" || !strings.Contains(result, "playing=false") {
			t.Fatalf("handleVoiceQuery(%q) = %q / %q", phrase, intent, result)
		}
		if env.srv.player.State().Playing {
			t.Fatalf("%q did not stop player state", phrase)
		}
		if call, ok := speaker.last("Stop"); !ok || call.DID != "did-1" {
			t.Fatalf("%q speaker Stop call = %+v, %v", phrase, call, ok)
		}
	}
}

func TestBestLocalTrack(t *testing.T) {
	tracks := []model.Track{
		{ID: "1", Type: "local", Title: "卡农", Artist: "理查德", Album: "经典", Filename: "卡农.mp3"},
		{ID: "2", Type: "local", Title: "My Heart Will Go On", Artist: "Kenny G", Filename: "My Heart Will Go On-Kenny G.mp3"},
		{ID: "3", Type: "online", Source: "netease", Title: "晴天", Artist: "周杰伦"},
	}
	match, ok := bestLocalTrack(tracks, "卡农")
	if !ok || match.ID != "1" {
		t.Fatalf("match = %+v, %v", match, ok)
	}
	match, ok = bestLocalTrack(tracks, "kenny g")
	if !ok || match.ID != "2" {
		t.Fatalf("artist match = %+v, %v", match, ok)
	}
	match, ok = bestLocalTrack(tracks, "heart")
	if !ok || match.ID != "2" {
		t.Fatalf("contains match = %+v, %v", match, ok)
	}
	if _, ok := bestLocalTrack(tracks, "晴天"); ok {
		t.Fatal("online track should not match local voice playback")
	}
	if _, ok := bestLocalTrack(tracks, "不存在的歌"); ok {
		t.Fatal("unexpected match")
	}
}

func TestVoiceBaseURLFallsBackToLAN(t *testing.T) {
	srv := &Server{}
	if got := srv.voiceBaseURL(configWithHost("http://10.0.0.5:8090/", 8090)); got != "http://10.0.0.5:8090" {
		t.Fatalf("voiceBaseURL hostname = %q", got)
	}
}

func TestEmbeddedSpeakerURLUsesCurrentPortUnlessConfigured(t *testing.T) {
	env := newTestEnv(t)
	env.srv.localMode = true
	req := httptest.NewRequest("GET", "http://127.0.0.1:18090/", nil)
	for _, port := range []int{18090, 42321} {
		env.store.Override(func(c *config.Config) {
			c.Bind, c.Port, c.Hostname = "0.0.0.0", port, ""
		})
		if urls := lanURLs(port); len(urls) > 0 {
			if got := env.srv.requestBaseURL(req); got != urls[0] {
				t.Fatalf("embedded stream URL = %q, want %q", got, urls[0])
			}
		}
	}
	env.store.Override(func(c *config.Config) { c.Hostname = "http://speaker.local:9010" })
	if got := env.srv.requestBaseURL(req); got != "http://speaker.local:9010" {
		t.Fatalf("configured stream URL was replaced: %q", got)
	}
}

func TestOnlineMatchScoreAndRanking(t *testing.T) {
	tracks := []model.Track{
		{RemoteID: "1", Title: "完全无关", Artist: "Someone"},
		{RemoteID: "2", Title: "卡农 (钢琴版)", Artist: "Piano"},
		{RemoteID: "3", Title: "卡农", Artist: "Pachelbel"},
		{RemoteID: "4", Title: "晴天", Artist: "周杰伦"},
	}
	ranked := rankVoiceOnlineTracks("卡农", tracks)
	if len(ranked) != 2 || ranked[0].RemoteID != "3" || ranked[1].RemoteID != "2" {
		t.Fatalf("ranked = %+v", ranked)
	}
	if got := onlineMatchScore("周杰伦 晴天", tracks[3]); got != 700 {
		t.Fatalf("title-in-query score = %d, want 700", got)
	}
	if got := onlineMatchScore("周杰伦 晴天", model.Track{Title: "晴天 现场", Artist: "周杰伦"}); got != 300 {
		t.Fatalf("token score = %d, want 300", got)
	}
	if got := onlineMatchScore("不存在的歌", tracks[0]); got != 0 {
		t.Fatalf("unrelated score = %d, want 0", got)
	}
}

func TestSafeDownloadBaseName(t *testing.T) {
	cases := []struct {
		track model.Track
		want  string
	}{
		{model.Track{Title: "卡农", Artist: "Pachelbel", RemoteID: "1"}, "卡农-Pachelbel"},
		{model.Track{Title: `A/B:C*D?E"F<G>H|I`, Artist: "Artist", RemoteID: "2"}, "A B C D E F G H I-Artist"},
		{model.Track{Title: "  ", Artist: "", RemoteID: "42"}, "online-42"},
		{model.Track{Title: strings.Repeat("长", 160), Artist: "", RemoteID: "7"}, strings.Repeat("长", 100)},
		{model.Track{Title: "..Song..", Artist: "", RemoteID: "8"}, "Song"},
	}
	for _, tc := range cases {
		if got := safeDownloadBaseName(tc.track); got != tc.want {
			t.Errorf("safeDownloadBaseName(%+v) = %q, want %q", tc.track, got, tc.want)
		}
	}
}
