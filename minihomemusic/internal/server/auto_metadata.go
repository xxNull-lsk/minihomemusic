package server

import (
	"context"
	"fmt"
	"net/http"
	"strings"
	"time"
	"unicode"

	"minihomemusic/internal/model"
	"minihomemusic/internal/online"
)

func normalizeMatchText(value string) string {
	var b strings.Builder
	for _, r := range strings.ToLower(strings.TrimSpace(value)) {
		if unicode.IsLetter(r) || unicode.IsDigit(r) || unicode.Is(unicode.Han, r) {
			b.WriteRune(r)
		}
	}
	return b.String()
}

func songCandidateScore(track model.Track, title, artist string) int {
	titleNorm := normalizeMatchText(title)
	artistNorm := normalizeMatchText(artist)
	candTitle := normalizeMatchText(track.Title)
	candArtist := normalizeMatchText(track.Artist)
	score := 0
	if titleNorm != "" && candTitle == titleNorm {
		score += 100
	} else if titleNorm != "" && strings.Contains(candTitle, titleNorm) {
		score += 45
	} else if titleNorm != "" && strings.Contains(titleNorm, candTitle) {
		score += 25
	}
	if artistNorm != "" && candArtist != "" {
		if candArtist == artistNorm {
			score += 50
		} else if strings.Contains(candArtist, artistNorm) || strings.Contains(artistNorm, candArtist) {
			score += 25
		} else {
			score -= 20
		}
	}
	return score
}

func rankSongCandidates(candidates []model.Track, title, artist string) []model.Track {
	if len(candidates) <= 1 {
		return append([]model.Track(nil), candidates...)
	}
	ranked := append([]model.Track(nil), candidates...)
	bestScore := make([]int, len(ranked))
	for i := range ranked {
		bestScore[i] = songCandidateScore(ranked[i], title, artist)
	}
	// Stable selection sort keeps the online result order for equal scores.
	for i := 0; i < len(ranked); i++ {
		best := i
		for j := i + 1; j < len(ranked); j++ {
			if bestScore[j] > bestScore[best] {
				best = j
			}
		}
		if best != i {
			ranked[i], ranked[best] = ranked[best], ranked[i]
			bestScore[i], bestScore[best] = bestScore[best], bestScore[i]
		}
	}
	return ranked
}

type autoMetadataOutcome struct {
	CoverUpdated  bool
	LyricsUpdated bool
	CoverURL      string
	Lyrics        string
	Errors        []string
}

type autoMetadataResponse struct {
	OK            bool     `json:"ok"`
	TrackID       string   `json:"track_id"`
	Cover         string   `json:"cover,omitempty"`
	CoverUpdated  bool     `json:"cover_updated"`
	Lyrics        string   `json:"lyrics,omitempty"`
	LyricsUpdated bool     `json:"lyrics_updated"`
	Errors        []string `json:"errors,omitempty"`
}

func (s *Server) beginAutoMeta(key string) bool {
	s.autoMetaMu.Lock()
	defer s.autoMetaMu.Unlock()
	if s.autoMetaRunning == nil {
		s.autoMetaRunning = make(map[string]bool)
	}
	if s.autoMetaRunning[key] {
		return false
	}
	s.autoMetaRunning[key] = true
	return true
}

func (s *Server) endAutoMeta(key string) {
	s.autoMetaMu.Lock()
	delete(s.autoMetaRunning, key)
	s.autoMetaMu.Unlock()
}

func (s *Server) triggerAutoMetadata(trackID string) {
	if s == nil || strings.TrimSpace(trackID) == "" {
		return
	}
	lib := s.getLibrary()
	if lib == nil {
		return
	}
	track, ok := lib.Track(trackID)
	if !ok || track.Type != "local" || strings.TrimSpace(track.Path) == "" {
		return
	}
	needCover := true
	if data, _, err := lib.Cover(trackID); err == nil && len(data) > 0 {
		needCover = false
	}
	needLyrics := true
	if text, err := lib.Lyrics(trackID); err == nil && strings.TrimSpace(text) != "" {
		needLyrics = false
	}
	if !needCover && !needLyrics {
		return
	}
	s.autoMetaMu.Lock()
	if s.autoMetaAttempted == nil {
		s.autoMetaAttempted = make(map[string]bool)
	}
	coverKey := trackID + "|cover"
	lyricsKey := trackID + "|lyrics"
	doCover := needCover && !s.autoMetaAttempted[coverKey]
	doLyrics := needLyrics && !s.autoMetaAttempted[lyricsKey]
	if doCover {
		s.autoMetaAttempted[coverKey] = true
	}
	if doLyrics {
		s.autoMetaAttempted[lyricsKey] = true
	}
	s.autoMetaMu.Unlock()
	if !doCover && !doLyrics {
		return
	}
	go func() {
		ctx, cancel := context.WithTimeout(context.Background(), 35*time.Second)
		defer cancel()
		outcome := s.fetchAutoMetadata(ctx, track, doCover, doLyrics)
		for _, message := range outcome.Errors {
			s.logger.Warn("自动下载歌曲信息失败", "track_id", track.ID, "title", track.Title, "error", message)
		}
	}()
}

func (s *Server) fetchAutoMetadata(ctx context.Context, track model.Track, doCover, doLyrics bool) autoMetadataOutcome {
	outcome := autoMetadataOutcome{}
	svc := s.getOnline()
	if svc == nil {
		outcome.Errors = append(outcome.Errors, "在线音乐服务不可用")
		return outcome
	}
	enhancer, err := s.mediaEnhancer()
	if err != nil {
		outcome.Errors = append(outcome.Errors, err.Error())
		return outcome
	}
	query := strings.TrimSpace(strings.TrimSpace(track.Title) + " " + strings.TrimSpace(track.Artist))
	if query == "" {
		outcome.Errors = append(outcome.Errors, "歌曲缺少名称或歌手信息")
		return outcome
	}
	candidates, searchErr := svc.Search(ctx, query, 10)
	if searchErr != nil {
		outcome.Errors = append(outcome.Errors, fmt.Sprintf("搜索歌曲信息失败：%v", searchErr))
		return outcome
	}
	if len(candidates) == 0 {
		outcome.Errors = append(outcome.Errors, "未找到匹配的在线歌曲信息")
		return outcome
	}
	ranked := rankSongCandidates(candidates, track.Title, track.Artist)
	lib := s.getLibrary()
	if lib == nil {
		outcome.Errors = append(outcome.Errors, "曲库不可用")
		return outcome
	}
	if doCover {
		var lastErr string
		for _, candidate := range ranked {
			coverURL := strings.TrimSpace(candidate.Cover)
			if coverURL == "" {
				continue
			}
			data, mime, err := enhancer.DownloadImage(ctx, coverURL, 12<<20)
			if err != nil {
				lastErr = err.Error()
				continue
			}
			if updated, err := lib.SaveCover(track.ID, data, mime); err == nil {
				outcome.CoverUpdated = true
				outcome.CoverURL = updated.Cover
				s.logger.Info("自动下载歌曲封面", "track_id", track.ID, "title", updated.Title, "from", candidate.Title)
				break
			} else {
				lastErr = err.Error()
			}
		}
		if !outcome.CoverUpdated {
			message := "未能自动下载封面"
			if lastErr != "" {
				message += "：" + lastErr
			}
			outcome.Errors = append(outcome.Errors, message)
		}
	}
	if !doLyrics {
		return outcome
	}
	if mgr := s.getPlugins(); mgr != nil {
		pluginTracks, _ := mgr.SearchEnabled(ctx, query, 6)
		for _, candidate := range rankSongCandidates(pluginTracks, track.Title, track.Artist) {
			pluginID := strings.TrimSpace(candidate.PluginID)
			remoteID := strings.TrimSpace(candidate.RemoteID)
			if pluginID == "" || remoteID == "" {
				continue
			}
			lyrics, err := mgr.GetLyric(ctx, pluginID, remoteID)
			if err != nil || strings.TrimSpace(lyrics) == "" {
				continue
			}
			if err := lib.SaveLyrics(track.ID, lyrics); err == nil {
				outcome.LyricsUpdated = true
				outcome.Lyrics = strings.TrimSpace(lyrics)
				s.logger.Info("通过插件自动下载歌曲歌词", "track_id", track.ID, "title", track.Title, "plugin_id", pluginID, "from", candidate.Title)
				return outcome
			}
		}
	}
	cfg := s.cfg.Get()
	ordered := ranked
	if cfg.AISelectEnabled && strings.TrimSpace(cfg.AIAPIURL) != "" && strings.TrimSpace(cfg.AIModel) != "" {
		if index, reason, err := s.selectTrackWithAI(ctx, cfg, query, ranked); err == nil && index >= 0 && index < len(ranked) {
			chosen := ranked[index]
			rest := make([]model.Track, 0, len(ranked))
			rest = append(rest, chosen)
			for i, candidate := range ranked {
				if i != index {
					rest = append(rest, candidate)
				}
			}
			ordered = rest
			s.logger.Info("AI 选择最佳歌词来源", "track_id", track.ID, "title", track.Title, "chosen", chosen.Title, "artist", chosen.Artist, "reason", reason)
		}
	}
	var lastLyricsErr string
	for _, candidate := range ordered {
		remoteID := strings.TrimSpace(candidate.RemoteID)
		if remoteID == "" {
			continue
		}
		source := strings.TrimSpace(candidate.Source)
		if source == "" {
			source = online.SourceNetease
		}
		lyrics, err := enhancer.SongLyrics(ctx, source, remoteID)
		if err != nil {
			lastLyricsErr = err.Error()
			continue
		}
		if strings.TrimSpace(lyrics) == "" {
			continue
		}
		if err := lib.SaveLyrics(track.ID, lyrics); err == nil {
			outcome.LyricsUpdated = true
			outcome.Lyrics = strings.TrimSpace(lyrics)
			s.logger.Info("自动下载歌曲歌词", "track_id", track.ID, "title", track.Title, "from", candidate.Title)
			break
		} else {
			lastLyricsErr = err.Error()
		}
	}
	if !outcome.LyricsUpdated {
		message := "未能自动下载歌词"
		if lastLyricsErr != "" {
			message += "：" + lastLyricsErr
		}
		outcome.Errors = append(outcome.Errors, message)
	}
	return outcome
}

// handleLibraryAutoMetadata lets a client that controls playback locally ask
// the server to fetch missing cover art and lyrics for a local track. Failures
// are reported through the response without failing HTTP so playback can keep
// running while the client surfaces an error message.
func (s *Server) handleLibraryAutoMetadata(w http.ResponseWriter, r *http.Request) {
	var body struct {
		TrackID string `json:"track_id"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	trackID := strings.TrimSpace(body.TrackID)
	if trackID == "" {
		writeError(w, http.StatusBadRequest, "缺少歌曲 ID")
		return
	}
	lib := s.getLibrary()
	if lib == nil {
		writeError(w, http.StatusServiceUnavailable, "曲库不可用")
		return
	}
	track, ok := lib.Track(trackID)
	if !ok {
		writeError(w, http.StatusNotFound, "歌曲不存在")
		return
	}
	if track.Type != "local" || strings.TrimSpace(track.Path) == "" {
		writeError(w, http.StatusBadRequest, "仅支持本地歌曲自动下载封面和歌词")
		return
	}
	response := autoMetadataResponse{OK: true, TrackID: trackID, Cover: track.Cover}
	needCover := true
	if data, _, err := lib.Cover(trackID); err == nil && len(data) > 0 {
		needCover = false
	}
	needLyrics := true
	existingLyrics := ""
	if text, err := lib.Lyrics(trackID); err == nil && strings.TrimSpace(text) != "" {
		needLyrics = false
		existingLyrics = text
	}
	if !needCover && !needLyrics {
		response.Lyrics = existingLyrics
		writeJSON(w, http.StatusOK, response)
		return
	}
	doCover := false
	if needCover {
		doCover = s.beginAutoMeta(trackID + "|cover")
	}
	doLyrics := false
	if needLyrics {
		doLyrics = s.beginAutoMeta(trackID + "|lyrics")
	}
	if !doCover && !doLyrics {
		response.Lyrics = existingLyrics
		writeJSON(w, http.StatusOK, response)
		return
	}
	defer func() {
		if doCover {
			s.endAutoMeta(trackID + "|cover")
		}
		if doLyrics {
			s.endAutoMeta(trackID + "|lyrics")
		}
	}()
	ctx, cancel := context.WithTimeout(r.Context(), 35*time.Second)
	defer cancel()
	outcome := s.fetchAutoMetadata(ctx, track, doCover, doLyrics)
	response.CoverUpdated = outcome.CoverUpdated
	response.LyricsUpdated = outcome.LyricsUpdated
	response.Errors = outcome.Errors
	response.OK = len(response.Errors) == 0
	if updated, ok := lib.Track(trackID); ok && updated.Cover != "" {
		response.Cover = updated.Cover
	}
	if outcome.LyricsUpdated {
		response.Lyrics = outcome.Lyrics
	} else if needLyrics {
		if text, err := lib.Lyrics(trackID); err == nil {
			response.Lyrics = text
		}
	} else {
		response.Lyrics = existingLyrics
	}
	writeJSON(w, http.StatusOK, response)
}
