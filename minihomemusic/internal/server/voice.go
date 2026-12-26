package server

import (
	"context"
	"errors"
	"fmt"
	"math/rand/v2"
	"net/http"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"minihomemusic/internal/auditlog"
	"minihomemusic/internal/config"
	"minihomemusic/internal/model"
	"minihomemusic/internal/player"
	"minihomemusic/internal/plugins"
	"minihomemusic/internal/redact"
	"minihomemusic/internal/voiceplugins"
)

const voiceUsageHint = `支持：“播放本地歌曲 卡农”“播放歌曲 卡农”“播放音乐 卡农”“播放 卡农”“播放周杰伦的歌”“播放本地歌单 纯音乐”“播放歌单 纯音乐”“下一首”“上一首”“暂停”“继续”“停止/停/关闭”“刷新智能推荐歌单”“随机播放”“单曲循环”“全部循环”“顺序播放”“加入收藏”“取消收藏”`

const (
	// voiceAutoDownloadDir is the dedicated folder under the music directory
	// for songs downloaded automatically when a voice request misses the local
	// library.
	voiceAutoDownloadDir      = "自动下载"
	voiceAutoDownloadLimit    = 5
	voiceAutoDownloadAttempts = 5
)

type voiceExactCommand struct {
	intent string
	arg    string
}

var voiceExactCommands = map[string]voiceExactCommand{
	"下一首":      {intent: "next"},
	"下一曲":      {intent: "next"},
	"下一首歌":     {intent: "next"},
	"切歌":       {intent: "next"},
	"换一首":      {intent: "next"},
	"上一首":      {intent: "prev"},
	"上一曲":      {intent: "prev"},
	"上一首歌":     {intent: "prev"},
	"暂停":       {intent: "pause"},
	"暂停播放":     {intent: "pause"},
	"暂停音乐":     {intent: "pause"},
	"继续":       {intent: "resume"},
	"继续播放":     {intent: "resume"},
	"恢复播放":     {intent: "resume"},
	"停":        {intent: "stop"},
	"停下":       {intent: "stop"},
	"停一下":      {intent: "stop"},
	"停播":       {intent: "stop"},
	"停止":       {intent: "stop"},
	"停止播放":     {intent: "stop"},
	"停止播放歌曲":   {intent: "stop"},
	"停止播放音乐":   {intent: "stop"},
	"停止音乐":     {intent: "stop"},
	"停止歌曲":     {intent: "stop"},
	"关机":       {intent: "stop"},
	"关闭":       {intent: "stop"},
	"关闭播放":     {intent: "stop"},
	"关闭音乐":     {intent: "stop"},
	"关闭歌曲":     {intent: "stop"},
	"关掉":       {intent: "stop"},
	"关掉音乐":     {intent: "stop"},
	"关掉播放":     {intent: "stop"},
	"结束播放":     {intent: "stop"},
	"别放了":      {intent: "stop"},
	"不要放了":     {intent: "stop"},
	"刷新智能推荐歌单": {intent: "refresh_recommend"},
	"刷新智能推荐":   {intent: "refresh_recommend"},
	"更新智能推荐歌单": {intent: "refresh_recommend"},
	"刷新推荐歌单":   {intent: "refresh_recommend"},
	"随机播放":     {intent: "mode", arg: "shuffle"},
	"单曲循环":     {intent: "mode", arg: "repeat_one"},
	"全部循环":     {intent: "mode", arg: "repeat_all"},
	"列表循环":     {intent: "mode", arg: "repeat_all"},
	"循环播放":     {intent: "mode", arg: "repeat_all"},
	"顺序播放":     {intent: "mode", arg: "sequence"},
	"加入收藏":     {intent: "favorite_add"},
	"收藏歌曲":     {intent: "favorite_add"},
	"收藏这首歌":    {intent: "favorite_add"},
	"喜欢这首歌":    {intent: "favorite_add"},
	"取消收藏":     {intent: "favorite_remove"},
	"取消喜欢":     {intent: "favorite_remove"},
	"播放本地收藏":   {intent: "play_playlist", arg: "收藏"},
	"播放本地收藏歌单": {intent: "play_playlist", arg: "收藏"},
}

var voicePlaylistPrefixes = []string{"播放本地歌单", "播放本地列表", "播放歌单", "播放列表"}

// Longer phrases must come before their shorter suffixes.
var voiceSongPrefixes = []string{"播放本地歌曲", "播放本地音乐", "播放歌曲", "播放音乐"}

func normalizeVoiceQuery(query string) string {
	return voiceplugins.NormalizeQuery(query)
}

func cleanVoiceArg(arg string) string {
	arg = strings.TrimSpace(arg)
	arg = strings.TrimLeft(arg, "：:，,。. 　")
	arg = strings.TrimSpace(arg)
	if strings.HasPrefix(arg, "的") {
		arg = strings.TrimSpace(strings.TrimPrefix(arg, "的"))
	}
	return strings.Trim(arg, "。！？!?，,.;；:：\"“”‘’ ")
}

// parseVoiceCommand maps a spoken query to a supported control intent.
func parseVoiceCommand(query string) (intent, arg string) {
	q := normalizeVoiceQuery(query)
	if q == "" {
		return "", ""
	}
	compact := strings.NewReplacer(" ", "", "　", "").Replace(q)
	if command, ok := voiceExactCommands[compact]; ok {
		return command.intent, command.arg
	}
	if trimmed := strings.TrimRight(compact, "吧啊呀呢吗嘛"); trimmed != compact {
		if command, ok := voiceExactCommands[trimmed]; ok {
			return command.intent, command.arg
		}
	}
	for _, prefix := range voicePlaylistPrefixes {
		if strings.HasPrefix(q, prefix) {
			return "play_playlist", cleanVoiceArg(strings.TrimPrefix(q, prefix))
		}
		if strings.HasPrefix(compact, prefix) {
			return "play_playlist", cleanVoiceArg(strings.TrimPrefix(compact, prefix))
		}
	}
	for _, prefix := range voiceSongPrefixes {
		if strings.HasPrefix(q, prefix) {
			return "play_song", cleanVoiceArg(strings.TrimPrefix(q, prefix))
		}
		if strings.HasPrefix(compact, prefix) {
			return "play_song", cleanVoiceArg(strings.TrimPrefix(compact, prefix))
		}
	}
	// Prefixless "播放..." expressions are handled after the explicit forms
	// above: "播放xxx的歌" targets a playlist/artist, while "播放xxx" first
	// tries a local song, then a local playlist, then online search.
	if strings.HasPrefix(q, "播放") {
		restRaw := strings.TrimSpace(strings.TrimPrefix(q, "播放"))
		restCompact := strings.NewReplacer(" ", "", "　", "").Replace(restRaw)
		for _, suffix := range []string{"的歌曲", "的歌"} {
			if strings.HasSuffix(restCompact, suffix) {
				name := strings.TrimSpace(strings.TrimSuffix(restCompact, suffix))
				if name != "" {
					return "play_artist", cleanVoiceArg(name)
				}
				break
			}
		}
		return "play_flexible", cleanVoiceArg(restRaw)
	}
	return "", ""
}

func voiceScore(query string, track model.Track) int {
	q := strings.ToLower(strings.TrimSpace(query))
	if q == "" || track.Type != "local" {
		return 0
	}
	compactQ := strings.NewReplacer(" ", "", "-", "", "_", "").Replace(q)
	title := strings.ToLower(strings.TrimSpace(track.Title))
	artist := strings.ToLower(strings.TrimSpace(track.Artist))
	album := strings.ToLower(strings.TrimSpace(track.Album))
	filename := strings.ToLower(strings.TrimSpace(track.Filename))
	compactTitle := strings.NewReplacer(" ", "", "-", "", "_", "").Replace(title)
	compactFilename := strings.NewReplacer(" ", "", "-", "", "_", "").Replace(filename)

	switch {
	case title == q || (compactTitle != "" && compactTitle == compactQ):
		return 1000
	case strings.Contains(title, q) || (compactTitle != "" && strings.Contains(compactTitle, compactQ)):
		return 750
	case title != "" && strings.Contains(q, title):
		return 650
	case artist != "" && strings.Contains(artist, q):
		return 450
	case album != "" && strings.Contains(album, q):
		return 350
	case filename != "" && (strings.Contains(filename, q) || strings.Contains(compactFilename, compactQ)):
		return 300
	}
	haystack := strings.Join([]string{title, artist, album, filename}, " ")
	allTokens := true
	count := 0
	for _, token := range strings.Fields(q) {
		count++
		if !strings.Contains(haystack, token) {
			allTokens = false
			break
		}
	}
	if allTokens && count > 0 {
		return 200
	}
	return 0
}

func bestLocalTrack(tracks []model.Track, query string) (model.Track, bool) {
	bestScore := 0
	var best model.Track
	for _, track := range tracks {
		score := voiceScore(query, track)
		if score > bestScore {
			bestScore = score
			best = track
		}
	}
	return best, bestScore > 0
}

func compactMatchText(value string) string {
	value = strings.ToLower(strings.TrimSpace(value))
	return strings.NewReplacer(" ", "", "　", "", "-", "", "_", "").Replace(value)
}

func onlineMatchScore(query string, track model.Track) int {
	q := strings.ToLower(strings.TrimSpace(query))
	if q == "" {
		return 0
	}
	compactQ := compactMatchText(q)
	title := strings.ToLower(strings.TrimSpace(track.Title))
	artist := strings.ToLower(strings.TrimSpace(track.Artist))
	album := strings.ToLower(strings.TrimSpace(track.Album))
	compactTitle := compactMatchText(title)
	switch {
	case title != "" && title == q:
		return 1000
	case compactTitle != "" && compactTitle == compactQ:
		return 1000
	case title != "" && strings.Contains(title, q):
		return 800
	case compactTitle != "" && strings.Contains(compactTitle, compactQ):
		return 800
	case title != "" && strings.Contains(q, title):
		return 700
	case artist != "" && (strings.Contains(artist, q) || strings.Contains(compactMatchText(artist), compactQ)):
		return 500
	case album != "" && strings.Contains(album, q):
		return 400
	}
	haystack := strings.Join([]string{title, artist, album}, " ")
	compactHaystack := compactMatchText(haystack)
	tokens := strings.Fields(q)
	if len(tokens) > 0 {
		for _, token := range tokens {
			if !strings.Contains(haystack, token) && !strings.Contains(compactHaystack, compactMatchText(token)) {
				return 0
			}
		}
		return 300
	}
	if compactQ != "" && strings.Contains(compactHaystack, compactQ) {
		return 250
	}
	return 0
}

// rankVoiceOnlineTracks orders search results by match quality while keeping
// the search engine order for equal scores.
func rankVoiceOnlineTracks(query string, tracks []model.Track) []model.Track {
	type scoredTrack struct {
		track model.Track
		score int
		order int
	}
	scored := make([]scoredTrack, 0, len(tracks))
	for i, track := range tracks {
		if strings.TrimSpace(track.RemoteID) == "" {
			continue
		}
		score := onlineMatchScore(query, track)
		if score <= 0 {
			continue
		}
		scored = append(scored, scoredTrack{track: track, score: score, order: i})
	}
	sort.SliceStable(scored, func(i, j int) bool {
		if scored[i].score != scored[j].score {
			return scored[i].score > scored[j].score
		}
		return scored[i].order < scored[j].order
	})
	out := make([]model.Track, len(scored))
	for i := range scored {
		out[i] = scored[i].track
	}
	return out
}

func safeDownloadBaseName(track model.Track) string {
	clean := func(raw string) string {
		var b strings.Builder
		for _, r := range strings.TrimSpace(raw) {
			switch {
			case r == '/' || r == '\\' || r == ':' || r == '*' || r == '?' || r == '"' || r == '<' || r == '>' || r == '|' || r < 0x20 || r == 0x7f:
				b.WriteRune(' ')
			default:
				b.WriteRune(r)
			}
		}
		return strings.Join(strings.Fields(b.String()), " ")
	}
	artist := clean(track.Artist)
	title := clean(track.Title)
	name := title
	if artist != "" && title != "" {
		name = title + "-" + artist
	} else if title == "" {
		name = artist
	}
	if name == "" {
		name = "online-" + clean(track.RemoteID)
	}
	if runes := []rune(name); len(runes) > 100 {
		name = strings.TrimSpace(string(runes[:100]))
	}
	name = strings.Trim(name, ". ")
	if name == "" {
		name = "online-" + clean(track.RemoteID)
	}
	return name
}

// autoDownloadVoiceTrack searches the online source for query, downloads the
// best matching playable result into the dedicated auto-download folder and
// indexes it in the local library.
func (s *Server) autoDownloadVoiceTrack(ctx context.Context, query string) (track model.Track, downloaded bool, err error) {
	started := time.Now()
	var (
		builtin         []model.Track
		builtinErr      error
		pluginTracks    []model.Track
		pluginErrs      []plugins.PluginSearchError
		candidateCount  int
		attemptCount    int
		attemptFailures []string
		successPath     string
		aiEnabled       bool
		aiSelected      string
		aiError         string
	)
	defer func() {
		if err == nil && !downloaded {
			return
		}
		status := auditlog.StatusSuccess
		message := ""
		meta := map[string]any{
			"trigger":         "voice",
			"query":           query,
			"builtin_count":   len(builtin),
			"plugin_count":    len(pluginTracks),
			"candidate_count": candidateCount,
			"attempts":        attemptCount,
			"duration_ms":     time.Since(started).Milliseconds(),
			"ai_selection":    aiEnabled,
		}
		if builtinErr != nil {
			meta["builtin_error"] = builtinErr.Error()
		}
		if len(pluginErrs) > 0 {
			names := make([]string, 0, len(pluginErrs))
			for _, item := range pluginErrs {
				names = append(names, item.PluginName+": "+item.Error)
			}
			meta["plugin_errors"] = names
		}
		if aiSelected != "" {
			meta["ai_selected"] = aiSelected
		}
		if aiError != "" {
			meta["ai_error"] = aiError
		}
		if len(attemptFailures) > 0 {
			meta["failed_attempts"] = attemptFailures
		}
		if err != nil {
			status = auditlog.StatusFailure
			message = fmt.Sprintf("自动搜索下载失败：%s（%s）", query, err.Error())
			meta["error"] = err.Error()
		} else {
			message = fmt.Sprintf("自动搜索下载完成：%s", trackTitle(&track))
			meta["track_id"] = track.ID
			meta["title"] = track.Title
			meta["artist"] = track.Artist
			meta["source"] = track.Provider
			meta["plugin_id"] = track.PluginID
			meta["remote_id"] = track.RemoteID
			meta["playlist"] = track.PlaylistName
			meta["path"] = successPath
		}
		s.recordAudit(nil, auditlog.Entry{
			Type:    auditlog.TypeSystem,
			Action:  "auto_download",
			Status:  status,
			Message: message,
			Meta:    meta,
		})
	}()

	lib := s.getLibrary()
	if lib == nil {
		return model.Track{}, false, errors.New("曲库不可用")
	}
	svc := s.getOnline()
	mgr := s.getPlugins()
	if svc == nil && mgr == nil {
		return model.Track{}, false, errors.New("在线音乐服务不可用")
	}

	s.voiceDownloadMu.Lock()
	defer s.voiceDownloadMu.Unlock()

	// Another concurrent request may have downloaded the song while waiting.
	if all, _ := lib.Tracks("all", ""); len(all) > 0 {
		if match, ok := bestLocalTrack(all, query); ok {
			return match, false, nil
		}
	}

	s.logger.Info("曲库未找到匹配歌曲，开始在线搜索", "query", query)
	var wg sync.WaitGroup
	if svc != nil {
		wg.Add(1)
		go func() {
			defer wg.Done()
			builtin, builtinErr = svc.Search(ctx, query, voiceAutoDownloadLimit)
		}()
	}
	if mgr != nil {
		wg.Add(1)
		go func() {
			defer wg.Done()
			pluginTracks, pluginErrs = mgr.SearchEnabled(ctx, query, voiceAutoDownloadLimit)
		}()
	}
	wg.Wait()
	var lastErr error
	if builtinErr != nil {
		lastErr = builtinErr
		s.logger.Warn("自动下载：内置在线音源搜索失败", "query", query, "error", builtinErr.Error())
	}
	for _, item := range pluginErrs {
		s.logger.Warn("自动下载：MusicFree 插件搜索失败", "plugin", item.PluginName, "error", item.Error)
	}
	for i := range builtin {
		if builtin[i].Provider == "" {
			builtin[i].Provider = "网易云"
		}
	}
	merged := builtin
	if len(pluginTracks) > 0 {
		lists := make([][]model.Track, 0, 2)
		if len(builtin) > 0 {
			lists = append(lists, builtin)
		}
		lists = append(lists, pluginTracks)
		merged = interleaveTracks(lists, voiceAutoDownloadLimit*2)
	}
	candidates := rankVoiceOnlineTracks(query, merged)
	candidateCount = len(candidates)
	if len(candidates) == 0 {
		if lastErr != nil {
			return model.Track{}, false, fmt.Errorf("曲库中没有找到“%s”的匹配歌曲，在线搜索失败: %w", query, lastErr)
		}
		return model.Track{}, false, fmt.Errorf("曲库和在线搜索都没有找到与“%s”匹配的歌曲", query)
	}
	if aiCfg := s.cfg.Get(); aiCfg.AISelectEnabled {
		aiEnabled = true
		aiCandidates := candidates
		if len(aiCandidates) > aiSelectionCandidateLimit {
			aiCandidates = aiCandidates[:aiSelectionCandidateLimit]
		}
		s.logger.Info("AI 自动选歌开始", "query", query, "model", aiCfg.AIModel, "candidates", len(aiCandidates))
		aiIndex, aiReason, aiErr := s.selectTrackWithAI(ctx, aiCfg, query, aiCandidates)
		switch {
		case aiErr != nil:
			aiError = aiErr.Error()
			s.logger.Warn("AI 自动选歌失败，回退到本地匹配排序", "query", query, "error", aiErr.Error())
		case aiIndex < 0:
			aiError = aiReason
			s.logger.Info("AI 自动选歌未找到匹配歌曲", "query", query, "reason", aiReason)
			return model.Track{}, false, fmt.Errorf("AI 未在搜索结果中选出与“%s”匹配的歌曲", query)
		default:
			selected := candidates[aiIndex]
			aiSelected = selected.Title + " - " + selected.Artist
			selectedProvider := selected.Provider
			if selectedProvider == "" {
				selectedProvider = selected.Source
			}
			s.logger.Info("AI 自动选歌完成",
				"query", query,
				"title", selected.Title,
				"artist", selected.Artist,
				"provider", selectedProvider,
				"index", aiIndex+1,
				"reason", aiReason,
			)
			reordered := make([]model.Track, 0, len(candidates))
			reordered = append(reordered, selected)
			for i, candidate := range candidates {
				if i == aiIndex {
					continue
				}
				reordered = append(reordered, candidate)
			}
			candidates = reordered
		}
	}
	downloadDir := filepath.Join(lib.MusicDir(), voiceAutoDownloadDir)
	attempts := 0
	for _, candidate := range candidates {
		if attempts >= voiceAutoDownloadAttempts || ctx.Err() != nil {
			break
		}
		attempts++
		attemptCount++
		sourceLabel := candidate.Provider
		if sourceLabel == "" {
			sourceLabel = candidate.Source
		}
		s.logger.Info("开始下载在线歌曲",
			"query", query,
			"title", candidate.Title,
			"artist", candidate.Artist,
			"source", sourceLabel,
			"plugin_id", candidate.PluginID,
			"remote_id", candidate.RemoteID,
			"dir", downloadDir,
		)
		baseName := safeDownloadBaseName(candidate)
		var path string
		var downloadErr error
		if pluginID, _ := pluginTrackRef(candidate); pluginID != "" {
			if mgr == nil {
				downloadErr = errors.New("插件系统不可用")
			} else {
				path, downloadErr = mgr.DownloadTrack(ctx, candidate, downloadDir, baseName)
			}
		} else if svc != nil {
			path, downloadErr = svc.DownloadTrack(ctx, candidate.Source, candidate.RemoteID, downloadDir, baseName)
		} else {
			downloadErr = errors.New("在线音乐服务不可用")
		}
		if downloadErr != nil {
			attemptFailures = append(attemptFailures, fmt.Sprintf("%s - %s [%s]: %v", candidate.Title, candidate.Artist, sourceLabel, downloadErr))
			lastErr = downloadErr
			s.logger.Warn("在线歌曲下载失败",
				"query", query,
				"title", candidate.Title,
				"artist", candidate.Artist,
				"source", sourceLabel,
				"plugin_id", candidate.PluginID,
				"remote_id", candidate.RemoteID,
				"error", downloadErr.Error(),
			)
			continue
		}
		indexedTrack, refreshErr := lib.RefreshFile(path)
		if refreshErr != nil {
			attemptFailures = append(attemptFailures, fmt.Sprintf("%s - %s [%s]: 加入曲库失败: %v", candidate.Title, candidate.Artist, sourceLabel, refreshErr))
			lastErr = refreshErr
			s.logger.Warn("将下载歌曲加入曲库失败", "path", path, "error", refreshErr.Error())
			continue
		}
		successPath = path
		s.logger.Info("在线歌曲下载完成",
			"query", query,
			"track_id", indexedTrack.ID,
			"title", indexedTrack.Title,
			"artist", indexedTrack.Artist,
			"source", sourceLabel,
			"playlist", indexedTrack.PlaylistName,
			"path", path,
			"attempts", attemptCount,
			"duration_ms", time.Since(started).Milliseconds(),
		)
		return indexedTrack, true, nil
	}
	if ctx.Err() != nil {
		return model.Track{}, false, ctx.Err()
	}
	if lastErr != nil {
		return model.Track{}, false, fmt.Errorf("在线搜索到“%s”，但下载失败: %w", candidates[0].Title, lastErr)
	}
	return model.Track{}, false, fmt.Errorf("在线搜索到“%s”，但没有可下载的歌曲", candidates[0].Title)
}

func (s *Server) voiceBaseURL(cfg config.Config) string {
	if base := strings.TrimSpace(cfg.Hostname); base != "" {
		return strings.TrimRight(base, "/")
	}
	if urls := lanURLs(cfg.Port); len(urls) > 0 {
		return strings.TrimRight(urls[0], "/")
	}
	return ""
}

func (s *Server) findVoiceDevice(cfg config.Config, requestedDID string) (model.Device, bool) {
	devices := s.getDeviceService().Devices()
	want := strings.TrimSpace(requestedDID)
	if want == "" {
		want = strings.TrimSpace(cfg.DeviceDID)
	}
	if want != "" {
		for _, device := range devices {
			if device.DID == want || device.DeviceID == want {
				return device, true
			}
		}
		return model.Device{}, false
	}
	if len(devices) > 0 {
		return devices[0], true
	}
	return model.Device{}, false
}

func (s *Server) findVoicePlaylist(cfg config.Config, arg string) (model.Playlist, bool) {
	arg = strings.TrimSpace(arg)
	lib := s.getLibrary()
	playlists := lib.Playlists()
	aliases := map[string]string{
		"收藏": "favorites", "我的收藏": "favorites",
		"最近": "recent", "最近添加": "recent",
		"全部": "all", "全部歌曲": "all", "所有歌曲": "all",
	}
	if id, ok := aliases[arg]; ok {
		for _, playlist := range playlists {
			if playlist.ID == id {
				return playlist, true
			}
		}
	}
	if arg == "" {
		return model.Playlist{}, false
	}
	lower := strings.ToLower(arg)
	var contains []model.Playlist
	for _, playlist := range playlists {
		name := strings.ToLower(playlist.Name)
		if name == lower || strings.EqualFold(playlist.ID, arg) {
			return playlist, true
		}
		if strings.Contains(name, lower) {
			contains = append(contains, playlist)
		}
	}
	if len(contains) > 0 {
		sort.SliceStable(contains, func(i, j int) bool {
			return len([]rune(contains[i].Name)) < len([]rune(contains[j].Name))
		})
		return contains[0], true
	}
	return model.Playlist{}, false
}

func trackTitle(track *model.Track) string {
	if track == nil {
		return ""
	}
	if strings.TrimSpace(track.Artist) != "" {
		return fmt.Sprintf("《%s》 - %s", track.Title, track.Artist)
	}
	return fmt.Sprintf("《%s》", track.Title)
}

// interruptSpeakerNativeResponse stops the speaker's own XiaoAi reply and
// playback (including mibrain TTS) so MiniHomeMusic's action is not followed by
// a stale "没有找到…" native answer.
func (s *Server) interruptSpeakerNativeResponse(ctx context.Context, device model.Device) {
	if strings.TrimSpace(device.DID) == "" {
		return
	}
	if svc := s.getDeviceService(); svc != nil {
		stopCtx, cancel := context.WithTimeout(ctx, 4*time.Second)
		_, err := svc.StopNativeVoice(stopCtx, device.DID, true)
		cancel()
		if err == nil {
			return
		}
		s.logger.Debug("停止小爱原生语音失败", "did", device.DID, "error", err.Error())
	}
	ctrl := s.getSpeakerController()
	if ctrl == nil {
		return
	}
	stopCtx, cancel := context.WithTimeout(ctx, 6*time.Second)
	defer cancel()
	if err := ctrl.Stop(stopCtx, device.DID); err != nil {
		s.logger.Debug("停止小爱原生响应失败", "did", device.DID, "error", err.Error())
	}
}

var (
	nativeReplyPollInterval = 150 * time.Millisecond
	nativeReplyWaitWindow   = 300 * time.Millisecond
	nativeReplyGuardWindow  = 3 * time.Second
)

// nativeReplySuppression tracks one attempt to silence the speaker's own
// XiaoAi reply for a handled voice command. A background guard repeatedly
// sends stop requests while the command runs (so firmware whose status field
// does not expose the assistant TTS channel is still interrupted), and before
// MiniHomeMusic speaks or plays it waits briefly for a reply that has not
// started yet so stale native answers do not overlap the response.
type nativeReplySuppression struct {
	query       string
	device      model.Device
	expectReply bool
	allowMedia  bool
	stop        chan struct{}
	stopped     chan struct{}
	done        chan struct{}
	cancel      context.CancelFunc
	attempts    int
	finished    bool
}

type nativeReplySuppressionKey struct{}

func withNativeReplySuppression(ctx context.Context, sup *nativeReplySuppression) context.Context {
	if sup == nil {
		return ctx
	}
	return context.WithValue(ctx, nativeReplySuppressionKey{}, sup)
}

func nativeReplySuppressionFromContext(ctx context.Context) *nativeReplySuppression {
	sup, _ := ctx.Value(nativeReplySuppressionKey{}).(*nativeReplySuppression)
	return sup
}

func nativeReplySuppressionAllowMedia(intent string, playbackActive bool) bool {
	switch intent {
	case "play_song", "play_flexible", "play_artist", "play_playlist", "stop":
		return true
	}
	return !playbackActive
}

func voiceIntentProducesOutput(intent string) bool {
	switch intent {
	case "play_song", "play_flexible", "play_artist", "play_playlist":
		return true
	}
	return false
}

func (s *Server) speakerPlaybackActive(did string) bool {
	if s.player == nil || strings.TrimSpace(did) == "" {
		return false
	}
	state := s.player.State()
	return state.Playing && state.Target == player.TargetSpeaker && state.DeviceDID == did
}

func (s *Server) tryStopNativeVoice(ctx context.Context, device model.Device, allowMedia bool) (bool, error) {
	svc := s.getDeviceService()
	if svc == nil {
		return false, errors.New("设备服务不可用")
	}
	stopCtx, cancel := context.WithTimeout(ctx, 4*time.Second)
	defer cancel()
	return svc.StopNativeVoice(stopCtx, device.DID, allowMedia)
}

func (s *Server) startNativeReplySuppression(ctx context.Context, device model.Device, query string, expectReply, allowMedia bool) *nativeReplySuppression {
	sup := &nativeReplySuppression{
		query:       query,
		device:      device,
		expectReply: expectReply,
		allowMedia:  allowMedia,
		stop:        make(chan struct{}),
		stopped:     make(chan struct{}),
		done:        make(chan struct{}),
	}
	guardCtx, cancel := context.WithTimeout(ctx, nativeReplyGuardWindow+5*time.Second)
	sup.cancel = cancel
	s.logger.Info("开始拦截小爱原生语音回复",
		"did", device.DID, "query", query, "expect_reply", expectReply, "allow_media", allowMedia)
	go func() {
		defer close(sup.done)
		defer cancel()
		started := time.Now()
		for {
			stopped, err := s.tryStopNativeVoice(guardCtx, device, allowMedia)
			sup.attempts++
			if err != nil {
				s.logger.Debug("检查小爱原生语音状态失败", "did", device.DID, "error", err.Error())
			}
			if stopped {
				close(sup.stopped)
				s.logger.Info("已停止小爱原生语音回复",
					"did", device.DID, "query", query, "stage", "matched", "attempts", sup.attempts)
				return
			}
			if !expectReply || time.Since(started) >= nativeReplyGuardWindow {
				return
			}
			select {
			case <-sup.stop:
				return
			case <-guardCtx.Done():
				return
			case <-time.After(nativeReplyPollInterval):
			}
		}
	}()
	return sup
}

func (s *Server) finishNativeReplySuppression(ctx context.Context, sup *nativeReplySuppression) {
	if sup == nil || sup.finished {
		return
	}
	sup.finished = true
	if sup.expectReply && sup.allowMedia {
		timer := time.NewTimer(nativeReplyWaitWindow)
		select {
		case <-sup.stopped:
		case <-sup.done:
		case <-ctx.Done():
		case <-timer.C:
		}
		timer.Stop()
	} else {
		select {
		case <-sup.done:
		case <-ctx.Done():
		}
	}
	if sup.cancel != nil {
		sup.cancel()
	}
	close(sup.stop)
	select {
	case <-sup.done:
	case <-ctx.Done():
	}
	stopped := false
	select {
	case <-sup.stopped:
		stopped = true
	default:
	}
	if !stopped && sup.expectReply && sup.allowMedia {
		s.logger.Info("小爱原生语音未检测到播放，已发送停止请求",
			"did", sup.device.DID, "query", sup.query, "attempts", sup.attempts)
	}
}

var nativePausePollInterval = 120 * time.Millisecond

// nativeReplyPause repeatedly pauses the speaker's native assistant output
// via the MIoT play-control pause action while a plugin command executes, so
// a stale native error is silenced before the plugin feedback is spoken.
type nativeReplyPause struct {
	query     string
	device    model.Device
	stop      chan struct{}
	done      chan struct{}
	cancel    context.CancelFunc
	attempts  int
	supported bool
	finished  bool
}

type nativeReplyPauseKey struct{}

func withNativeReplyPause(ctx context.Context, pause *nativeReplyPause) context.Context {
	if pause == nil {
		return ctx
	}
	return context.WithValue(ctx, nativeReplyPauseKey{}, pause)
}

func nativeReplyPauseFromContext(ctx context.Context) *nativeReplyPause {
	pause, _ := ctx.Value(nativeReplyPauseKey{}).(*nativeReplyPause)
	return pause
}

func (s *Server) pauseNativeVoice(ctx context.Context, device model.Device) (bool, error) {
	svc := s.getDeviceService()
	if svc == nil {
		return false, errors.New("设备服务不可用")
	}
	pauseCtx, cancel := context.WithTimeout(ctx, 2*time.Second)
	defer cancel()
	return svc.PauseNativeVoice(pauseCtx, device.DID)
}

func (s *Server) startNativePauseGuard(ctx context.Context, device model.Device, query string, allowDuringPlayback bool) *nativeReplyPause {
	if !allowDuringPlayback && s.speakerPlaybackActive(device.DID) {
		return nil
	}
	pause := &nativeReplyPause{
		query:  query,
		device: device,
		stop:   make(chan struct{}),
		done:   make(chan struct{}),
	}
	guardCtx, cancel := context.WithTimeout(ctx, 5*time.Second)
	pause.cancel = cancel
	s.logger.Info("开始打断小爱原生语音回复", "did", device.DID, "query", query, "mode", "pause")
	go func() {
		defer close(pause.done)
		defer cancel()
		for {
			supported, err := s.pauseNativeVoice(guardCtx, device)
			pause.attempts++
			if err == nil {
				pause.supported = supported
			}
			if err != nil {
				s.logger.Debug("暂停小爱原生语音失败", "did", device.DID, "error", err.Error())
			} else if !supported {
				return
			}
			select {
			case <-pause.stop:
				return
			case <-guardCtx.Done():
				return
			case <-time.After(nativePausePollInterval):
			}
		}
	}()
	return pause
}

func (s *Server) finishNativePause(ctx context.Context, pause *nativeReplyPause) {
	if pause == nil || pause.finished {
		return
	}
	pause.finished = true
	// Let an in-flight pause finish instead of aborting it: canceling the
	// request can tear down the warm HTTP connection and leave a pending
	// native reply un-paused while the final request reconnects.
	close(pause.stop)
	select {
	case <-pause.done:
	case <-ctx.Done():
		if pause.cancel != nil {
			pause.cancel()
		}
		return
	}
	if pause.cancel != nil {
		pause.cancel()
	}
	if !pause.supported {
		return
	}
	finalCtx, cancel := context.WithTimeout(ctx, 2*time.Second)
	defer cancel()
	supported, err := s.pauseNativeVoice(finalCtx, pause.device)
	if err == nil && supported {
		s.logger.Info("已暂停小爱原生语音回复",
			"did", pause.device.DID, "query", pause.query, "attempts", pause.attempts+1)
	}
}

func (s *Server) finishNativePauseForPlayback(ctx context.Context, pause *nativeReplyPause) {
	if pause == nil || pause.finished {
		return
	}
	pause.finished = true
	close(pause.stop)
	select {
	case <-pause.done:
	case <-ctx.Done():
		if pause.cancel != nil {
			pause.cancel()
		}
		return
	}
	if pause.cancel != nil {
		pause.cancel()
	}
	if pause.supported {
		s.logger.Info("已暂停小爱原生语音回复",
			"did", pause.device.DID, "query", pause.query, "attempts", pause.attempts)
	}
}

// speakVoiceFeedback reports a matched voice plugin result on the speaker.
func (s *Server) speakVoiceFeedback(ctx context.Context, device model.Device, text string) {
	s.finishNativeReplySuppression(ctx, nativeReplySuppressionFromContext(ctx))
	s.finishNativePause(ctx, nativeReplyPauseFromContext(ctx))
	text = strings.TrimSpace(text)
	if text == "" || strings.TrimSpace(device.DID) == "" {
		return
	}
	if runes := []rune(text); len(runes) > 120 {
		text = string(runes[:120]) + "…"
	}
	svc := s.getDeviceService()
	if svc == nil {
		return
	}
	ttsCtx, cancel := context.WithTimeout(ctx, 15*time.Second)
	defer cancel()
	if err := svc.TTS(ttsCtx, device.DID, text); err != nil {
		s.logger.Warn("语音结果播报失败", "did", device.DID, "error", err.Error())
	}
}

func (s *Server) playOnSpeaker(ctx context.Context, device model.Device, queue []model.Track, index int, baseURL string) error {
	if len(queue) == 0 {
		return errors.New("可播放列表为空")
	}
	if baseURL == "" {
		return errors.New("未配置主机地址（hostname），小爱音箱无法访问本机音频流")
	}
	if index < 0 || index >= len(queue) {
		index = 0
	}
	if sup := nativeReplySuppressionFromContext(ctx); sup != nil {
		s.finishNativeReplySuppression(ctx, sup)
	}
	if pause := nativeReplyPauseFromContext(ctx); pause != nil {
		s.finishNativePauseForPlayback(ctx, pause)
	} else {
		// Stop any native XiaoAi response/playback before replacing it with our stream.
		s.interruptSpeakerNativeResponse(ctx, device)
	}
	_, err := s.withPlaybackAudit(nil, "voice", func() (player.State, error) {
		return s.player.Play(ctx, player.PlayRequest{
			Track:     &queue[index],
			Queue:     queue,
			Index:     &index,
			Target:    player.TargetSpeaker,
			DeviceDID: device.DID,
			BaseURL:   baseURL,
		})
	})
	return err
}

func playlistStartModeForConfig(cfg config.Config) string {
	if cfg.PlaylistStartMode == "first" {
		return "first"
	}
	return "random"
}

func playlistPlayModeForConfig(cfg config.Config) string {
	if cfg.PlaylistPlayMode == "repeat_all" {
		return "repeat_all"
	}
	return "shuffle"
}

func (s *Server) playPlaylistQueueOnSpeaker(ctx context.Context, device model.Device, cfg config.Config, queue []model.Track, baseURL string) (int, error) {
	if len(queue) == 0 {
		return 0, errors.New("可播放列表为空")
	}
	mode := player.ModeShuffle
	if playlistPlayModeForConfig(cfg) == "repeat_all" {
		mode = player.ModeRepeatAll
	}
	if _, err := s.player.SetMode(mode); err != nil {
		return 0, err
	}
	index := 0
	if playlistStartModeForConfig(cfg) == "random" {
		index = rand.IntN(len(queue))
	}
	if err := s.playOnSpeaker(ctx, device, queue, index, baseURL); err != nil {
		return 0, err
	}
	return index, nil
}

func (s *Server) playRandomAllOnSpeaker(ctx context.Context, device model.Device, baseURL string) (int, error) {
	lib := s.getLibrary()
	tracks, _ := lib.Tracks("all", "")
	if len(tracks) == 0 {
		return 0, errors.New("曲库为空，无法随机播放")
	}
	if _, err := s.player.SetMode(player.ModeShuffle); err != nil {
		return 0, err
	}
	index := rand.IntN(len(tracks))
	if err := s.playOnSpeaker(ctx, device, tracks, index, baseURL); err != nil {
		return 0, err
	}
	return len(tracks), nil
}

func (s *Server) playVoiceTrackMatch(ctx context.Context, device model.Device, match model.Track, baseURL string) (model.Track, error) {
	lib := s.getLibrary()
	playlistID := match.PlaylistID
	if playlistID == "" {
		playlistID = "all"
	}
	queue, _ := lib.Tracks(playlistID, "")
	index := -1
	for i := range queue {
		if queue[i].ID == match.ID {
			index = i
			break
		}
	}
	if index < 0 {
		queue = []model.Track{match}
		index = 0
	}
	if err := s.playOnSpeaker(ctx, device, queue, index, baseURL); err != nil {
		return model.Track{}, err
	}
	return queue[index], nil
}

func voiceArtistTracks(tracks []model.Track, query string) []model.Track {
	target := compactMatchText(query)
	if target == "" {
		return nil
	}
	out := make([]model.Track, 0)
	for _, track := range tracks {
		if track.Type != "local" {
			continue
		}
		artist := compactMatchText(track.Artist)
		if artist == "" {
			continue
		}
		if artist == target || strings.Contains(artist, target) || strings.Contains(target, artist) {
			out = append(out, track)
		}
	}
	return out
}

type voiceAuditContextKey struct{}

type voiceAuditInfo struct {
	source       string
	r            *http.Request
	nativeAnswer string
}

// handleVoiceQuery parses and executes one spoken command. A zero intent with
// nil error means the phrase was not matched by MiniHomeMusic.
func (s *Server) handleVoiceQuery(ctx context.Context, device model.Device, query string, cfg config.Config) (intent, result string, err error) {
	auditInfo := voiceAuditInfo{source: "voice"}
	if info, ok := ctx.Value(voiceAuditContextKey{}).(voiceAuditInfo); ok {
		auditInfo = info
	}
	auditQuery := strings.TrimSpace(query)
	auditArg := ""
	var pluginInfo voicePluginRunInfo
	defer func() {
		status := auditlog.StatusSuccess
		var message string
		switch {
		case err != nil:
			status = auditlog.StatusFailure
			message = fmt.Sprintf("语音指令执行失败：%s（%s）", auditQuery, err.Error())
		case intent == "":
			status = auditlog.StatusUnmatched
			message = fmt.Sprintf("语音指令未匹配：%s", auditQuery)
		case result != "":
			message = fmt.Sprintf("语音指令执行成功：%s → %s", auditQuery, result)
		default:
			message = fmt.Sprintf("语音指令执行成功：%s", auditQuery)
		}
		meta := map[string]any{
			"query":       auditQuery,
			"intent":      intent,
			"device_did":  device.DID,
			"device_name": device.Name,
			"source":      auditInfo.source,
		}
		if auditArg != "" {
			meta["arg"] = auditArg
		}
		if result != "" {
			meta["result"] = result
		}
		if err != nil {
			meta["error"] = err.Error()
		}
		if intent == "voice_plugin" {
			meta["matched"] = true
			if pluginInfo.ID != "" {
				meta["plugin_id"] = pluginInfo.ID
			}
			if pluginInfo.Name != "" {
				meta["plugin_name"] = pluginInfo.Name
			}
			if pluginInfo.CommandID != "" {
				meta["command_id"] = pluginInfo.CommandID
			}
		}
		s.recordAudit(auditInfo.r, auditlog.Entry{
			Type:    auditlog.TypeVoice,
			Action:  "voice_command",
			Status:  status,
			Message: message,
			Meta:    meta,
		})
	}()

	var arg string
	intent, arg = parseVoiceCommand(query)
	auditArg = arg
	if intent == "" {
		if theme, ok := matchThemeVoiceCommand(cfg, query); ok {
			intent = "refresh_recommend"
			arg = theme.ID
			auditArg = arg
		}
	}
	if intent == "" {
		fromSpeaker := auditInfo.source == "speaker"
		svc := s.getDeviceService()
		ttsInterrupts := fromSpeaker && svc != nil && svc.TTSInterruptsNativeReply(device.Hardware)
		var sup *nativeReplySuppression
		var pause *nativeReplyPause
		if result, pluginErr, matched, info := s.runVoicePluginQuery(ctx, device, query, func() {
			if !fromSpeaker {
				return
			}
			if ttsInterrupts {
				pause = s.startNativePauseGuard(ctx, device, query, false)
			} else {
				sup = s.startNativeReplySuppression(
					ctx,
					device,
					query,
					true,
					true,
				)
			}
		}); matched {
			pluginInfo = info
			if fromSpeaker {
				if sup != nil {
					ctx = withNativeReplySuppression(ctx, sup)
					defer s.finishNativeReplySuppression(ctx, sup)
				}
				if pause != nil {
					ctx = withNativeReplyPause(ctx, pause)
					defer s.finishNativePause(ctx, pause)
				}
				feedback := result
				if pluginErr != nil {
					feedback = pluginErr.Error()
				}
				s.speakVoiceFeedback(ctx, device, feedback)
			}
			return "voice_plugin", result, pluginErr
		}
	}
	if intent == "" {
		return "", "", nil
	}
	s.logger.Info("语音指令匹配", "did", device.DID, "query", query, "intent", intent, "arg", arg)
	if auditInfo.source == "speaker" {
		expectReply := strings.TrimSpace(auditInfo.nativeAnswer) != "" || voiceIntentProducesOutput(intent)
		svc := s.getDeviceService()
		pauseSupported := svc != nil && svc.NativeVoicePauseSupported(device.Hardware)
		outputIntent := voiceIntentProducesOutput(intent)
		if !(pauseSupported && outputIntent) {
			sup := s.startNativeReplySuppression(
				ctx,
				device,
				query,
				expectReply,
				nativeReplySuppressionAllowMedia(intent, s.speakerPlaybackActive(device.DID)),
			)
			ctx = withNativeReplySuppression(ctx, sup)
			defer s.finishNativeReplySuppression(ctx, sup)
		}
		if outputIntent {
			pause := s.startNativePauseGuard(ctx, device, query, true)
			if pause != nil {
				ctx = withNativeReplyPause(ctx, pause)
				defer s.finishNativePause(ctx, pause)
			}
		}
	}
	defer func(baseCtx context.Context) {
		if err == nil || intent == "" || intent == "voice_plugin" || auditInfo.source != "speaker" {
			return
		}
		feedbackCtx, feedbackCancel := context.WithTimeout(baseCtx, 15*time.Second)
		defer feedbackCancel()
		s.speakVoiceFeedback(feedbackCtx, device, redact.Text(err.Error()))
	}(ctx)
	ctx, cancel := context.WithTimeout(ctx, 10*time.Minute)
	defer cancel()
	lib := s.getLibrary()

	switch intent {
	case "play_song":
		if arg == "" {
			count, err := s.playRandomAllOnSpeaker(ctx, device, s.voiceBaseURL(cfg))
			if err != nil {
				return intent, "", err
			}
			return intent, fmt.Sprintf("随机播放全部歌曲（%d 首）", count), nil
		}
		all, _ := lib.Tracks("all", "")
		match, ok := bestLocalTrack(all, arg)
		downloaded := false
		if !ok {
			s.logger.Info("曲库未找到匹配歌曲，尝试自动在线搜索下载", "query", arg)
			var err error
			match, downloaded, err = s.autoDownloadVoiceTrack(ctx, arg)
			if err != nil {
				return intent, "", err
			}
		}
		played, err := s.playVoiceTrackMatch(ctx, device, match, s.voiceBaseURL(cfg))
		if err != nil {
			return intent, "", err
		}
		if downloaded {
			return intent, "曲库未找到，已自动搜索下载并播放" + trackTitle(&played), nil
		}
		return intent, "播放本地歌曲" + trackTitle(&played), nil

	case "play_flexible":
		if arg == "" {
			count, err := s.playRandomAllOnSpeaker(ctx, device, s.voiceBaseURL(cfg))
			if err != nil {
				return intent, "", err
			}
			return intent, fmt.Sprintf("随机播放全部歌曲（%d 首）", count), nil
		}
		baseURL := s.voiceBaseURL(cfg)
		all, _ := lib.Tracks("all", "")
		if match, ok := bestLocalTrack(all, arg); ok {
			played, err := s.playVoiceTrackMatch(ctx, device, match, baseURL)
			if err != nil {
				return intent, "", err
			}
			return intent, "播放本地歌曲" + trackTitle(&played), nil
		}
		if playlist, ok := s.findVoicePlaylist(cfg, arg); ok {
			queue, _ := lib.Tracks(playlist.ID, "")
			if len(queue) > 0 {
				if _, err := s.playPlaylistQueueOnSpeaker(ctx, device, cfg, queue, baseURL); err != nil {
					return intent, "", err
				}
				return intent, fmt.Sprintf("播放本地歌单“%s”（%d 首）", playlist.Name, len(queue)), nil
			}
		}
		s.logger.Info("曲库中没有匹配歌曲或歌单，尝试自动在线搜索下载", "query", arg)
		match, _, err := s.autoDownloadVoiceTrack(ctx, arg)
		if err != nil {
			return intent, "", err
		}
		played, err := s.playVoiceTrackMatch(ctx, device, match, baseURL)
		if err != nil {
			return intent, "", err
		}
		return intent, "曲库未找到，已自动搜索下载并播放" + trackTitle(&played), nil

	case "play_artist":
		if arg == "" {
			return intent, "", errors.New("语音口令缺少歌手或歌单名，例如：播放周杰伦的歌")
		}
		baseURL := s.voiceBaseURL(cfg)
		if playlist, ok := s.findVoicePlaylist(cfg, arg); ok {
			queue, _ := lib.Tracks(playlist.ID, "")
			if len(queue) > 0 {
				if _, err := s.playPlaylistQueueOnSpeaker(ctx, device, cfg, queue, baseURL); err != nil {
					return intent, "", err
				}
				return intent, fmt.Sprintf("播放歌单“%s”（%d 首）", playlist.Name, len(queue)), nil
			}
		}
		all, _ := lib.Tracks("all", "")
		if artistTracks := voiceArtistTracks(all, arg); len(artistTracks) > 0 {
			if _, err := s.playPlaylistQueueOnSpeaker(ctx, device, cfg, artistTracks, baseURL); err != nil {
				return intent, "", err
			}
			return intent, fmt.Sprintf("播放 %s 的歌曲（%d 首）", arg, len(artistTracks)), nil
		}
		s.logger.Info("没有找到对应的歌单或本地歌手歌曲，尝试自动在线搜索下载", "query", arg)
		match, _, err := s.autoDownloadVoiceTrack(ctx, arg)
		if err != nil {
			return intent, "", err
		}
		played, err := s.playVoiceTrackMatch(ctx, device, match, baseURL)
		if err != nil {
			return intent, "", err
		}
		return intent, "未找到对应歌单，已自动搜索下载并播放" + trackTitle(&played), nil

	case "play_playlist":
		if arg == "" {
			return intent, "", errors.New("语音口令缺少歌单名，例如：播放歌单 纯音乐")
		}
		playlist, ok := s.findVoicePlaylist(cfg, arg)
		if !ok {
			return intent, "", fmt.Errorf("没有找到歌单“%s”", arg)
		}
		queue, _ := lib.Tracks(playlist.ID, "")
		if len(queue) == 0 {
			return intent, "", fmt.Errorf("歌单“%s”里没有可播放的歌曲", playlist.Name)
		}
		if _, err := s.playPlaylistQueueOnSpeaker(ctx, device, cfg, queue, s.voiceBaseURL(cfg)); err != nil {
			return intent, "", err
		}
		return intent, fmt.Sprintf("播放本地歌单“%s”（%d 首）", playlist.Name, len(queue)), nil

	case "next":
		state, err := s.player.Next(ctx, false)
		if err != nil {
			return intent, "", err
		}
		return intent, "下一首" + trackTitle(state.Track), nil
	case "prev":
		state, err := s.player.Previous(ctx)
		if err != nil {
			return intent, "", err
		}
		return intent, "上一首" + trackTitle(state.Track), nil
	case "pause":
		state, err := s.player.Pause(ctx)
		if err != nil {
			return intent, "", err
		}
		s.auditPlaybackControl(auditInfo.r, "pause", "暂停播放", state)
		return intent, fmt.Sprintf("暂停播放: playing=%v", state.Playing), nil
	case "resume":
		state, err := s.player.Resume(ctx)
		if err != nil {
			return intent, "", err
		}
		s.auditPlaybackControl(auditInfo.r, "resume", "继续播放", state)
		return intent, fmt.Sprintf("继续播放: playing=%v", state.Playing), nil
	case "stop":
		beforeState := s.player.State()
		state, err := s.player.Stop(ctx)
		if err != nil {
			return intent, "", err
		}
		// If the server player was controlling the browser (or another device),
		// also stop the speaker that heard the command so native playback or a
		// stale stream cannot keep playing.
		playerStoppedDevice := beforeState.Target == player.TargetSpeaker && beforeState.DeviceDID == device.DID
		if !playerStoppedDevice && strings.TrimSpace(device.DID) != "" {
			stopCtx, cancel := context.WithTimeout(ctx, 15*time.Second)
			stopErr := s.getSpeakerController().Stop(stopCtx, device.DID)
			cancel()
			if stopErr != nil {
				return intent, "", fmt.Errorf("停止小爱音箱失败: %w", stopErr)
			}
		}
		s.auditPlaybackControl(auditInfo.r, "stop", "停止播放", state)
		return intent, fmt.Sprintf("停止播放: playing=%v", state.Playing), nil
	case "mode":
		state, err := s.player.SetMode(arg)
		if err != nil {
			return intent, "", err
		}
		return intent, "播放模式已切换为 " + state.Mode, nil
	case "refresh_recommend":
		var result SmartRecommendResult
		var err error
		if strings.TrimSpace(arg) != "" {
			result, err = s.refreshSmartRecommendationTheme(ctx, arg, "voice")
		} else {
			result, err = s.refreshAllSmartRecommendations(ctx, "voice")
		}
		if err != nil {
			return intent, "", err
		}
		return intent, result.Message, nil
	case "favorite_add", "favorite_remove":
		state := s.player.State()
		if state.Track == nil {
			return intent, "", errors.New("当前没有正在播放的歌曲")
		}
		add := intent == "favorite_add"
		if _, err := lib.SetFavorite(*state.Track, add); err != nil {
			return intent, "", err
		}
		if add {
			return intent, "已收藏" + trackTitle(state.Track), nil
		}
		return intent, "已取消收藏" + trackTitle(state.Track), nil
	default:
		return "", "", nil
	}
}

func sleepWithContext(ctx context.Context, delay time.Duration) bool {
	timer := time.NewTimer(delay)
	defer timer.Stop()
	select {
	case <-ctx.Done():
		return false
	case <-timer.C:
		return true
	}
}

func (s *Server) voiceLoop(ctx context.Context) {
	s.logger.Info("语音口令轮询已启动", "interval", "80ms")
	lastTimes := make(map[string]int64)
	var lastErrAt time.Time
	var lastErrText string

	for {
		if ctx.Err() != nil {
			return
		}
		cfg := s.cfg.Get()
		if !cfg.VoiceEnabled {
			if !sleepWithContext(ctx, 3*time.Second) {
				return
			}
			continue
		}
		device, ok := s.findVoiceDevice(cfg, "")
		if !ok {
			if !sleepWithContext(ctx, 500*time.Millisecond) {
				return
			}
			continue
		}
		if _, seen := lastTimes[device.DID]; !seen {
			lastTimes[device.DID] = time.Now().UnixMilli()
			s.logger.Info("语音口令开始监听设备",
				"did", device.DID, "name", device.Name, "hardware", device.Hardware, "interval", "80ms")
			go func(dev model.Device) {
				warmCtx, warmCancel := context.WithTimeout(ctx, 15*time.Second)
				defer warmCancel()
				if err := s.getDeviceService().WarmupTTS(warmCtx, dev.DID); err != nil {
					s.logger.Debug("预热语音播报通道失败", "did", dev.DID, "error", err.Error())
				}
			}(device)
		}

		pollCtx, cancel := context.WithTimeout(ctx, 10*time.Second)
		records, err := s.getDeviceService().LatestConversation(pollCtx, device.DeviceID, device.Hardware)
		cancel()
		if err != nil {
			if ctx.Err() != nil {
				return
			}
			text := err.Error()
			if text != lastErrText || time.Since(lastErrAt) > 60*time.Second {
				s.logger.Warn("读取小爱语音对话失败", "did", device.DID, "error", text)
				lastErrText = text
				lastErrAt = time.Now()
			}
			if !sleepWithContext(ctx, 3*time.Second) {
				return
			}
			continue
		}
		lastErrText = ""

		sort.SliceStable(records, func(i, j int) bool { return records[i].Time < records[j].Time })
		for _, record := range records {
			if record.Time <= lastTimes[device.DID] {
				continue
			}
			lastTimes[device.DID] = record.Time
			query := strings.TrimSpace(record.Query)
			if query == "" {
				continue
			}
			s.logger.Info("语音识别到新指令", "did", device.DID, "query", query)
			voiceCtx := context.WithValue(ctx, voiceAuditContextKey{}, voiceAuditInfo{
				source:       "speaker",
				nativeAnswer: record.Answer,
			})
			intent, result, handleErr := s.handleVoiceQuery(voiceCtx, device, query, cfg)
			if handleErr != nil {
				s.logger.Warn("语音指令执行失败", "query", query, "intent", intent, "error", handleErr.Error())
			} else if intent == "" {
				s.logger.Info("语音指令未匹配", "query", query, "hint", voiceUsageHint)
			} else {
				s.logger.Info("语音指令执行完成", "query", query, "intent", intent, "result", result)
			}
		}
		if !sleepWithContext(ctx, 80*time.Millisecond) {
			return
		}
	}
}

// handleVoiceCommand exposes the same command executor over HTTP for testing
// and automation without speaking to a physical speaker.
func (s *Server) handleVoiceCommand(w http.ResponseWriter, r *http.Request) {
	var body struct {
		DID   string `json:"did"`
		Query string `json:"query"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	query := strings.TrimSpace(body.Query)
	if query == "" {
		writeError(w, http.StatusBadRequest, "缺少语音文本 query")
		return
	}
	cfg := s.cfg.Get()
	device, ok := s.findVoiceDevice(cfg, body.DID)
	if !ok {
		ctx, cancel := context.WithTimeout(r.Context(), 15*time.Second)
		_, _ = s.refreshDevices(ctx)
		cancel()
		device, ok = s.findVoiceDevice(cfg, body.DID)
	}
	if !ok {
		writeError(w, http.StatusBadRequest, "没有可用的已连接小爱音箱")
		return
	}
	s.logger.Info("收到模拟语音指令", "did", device.DID, "query", query)
	voiceCtx := context.WithValue(r.Context(), voiceAuditContextKey{}, voiceAuditInfo{source: "web_api", r: r})
	intent, result, err := s.handleVoiceQuery(voiceCtx, device, query, cfg)
	if err != nil {
		s.logger.Warn("语音指令执行失败", "query", query, "intent", intent, "error", err.Error())
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	if intent == "" {
		writeJSON(w, http.StatusOK, map[string]any{"matched": false, "query": query, "hint": voiceUsageHint})
		return
	}
	s.logger.Info("语音指令执行完成", "query", query, "intent", intent, "result", result)
	writeJSON(w, http.StatusOK, map[string]any{"matched": true, "intent": intent, "result": result})
}
