package server

import (
	"context"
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
		s.autoFetchTrackMetadata(ctx, track, doCover, doLyrics)
	}()
}

func (s *Server) autoFetchTrackMetadata(ctx context.Context, track model.Track, doCover, doLyrics bool) {
	svc := s.getOnline()
	if svc == nil {
		return
	}
	enhancer, err := s.mediaEnhancer()
	if err != nil {
		return
	}
	query := strings.TrimSpace(strings.TrimSpace(track.Title) + " " + strings.TrimSpace(track.Artist))
	if query == "" {
		return
	}
	candidates, err := svc.Search(ctx, query, 10)
	if err != nil || len(candidates) == 0 {
		return
	}
	ranked := rankSongCandidates(candidates, track.Title, track.Artist)
	lib := s.getLibrary()
	if lib == nil {
		return
	}
	if doCover {
		for _, candidate := range ranked {
			coverURL := strings.TrimSpace(candidate.Cover)
			if coverURL == "" {
				continue
			}
			data, mime, err := enhancer.DownloadImage(ctx, coverURL, 12<<20)
			if err != nil {
				continue
			}
			if updated, err := lib.SaveCover(track.ID, data, mime); err == nil {
				s.logger.Info("自动下载歌曲封面", "track_id", track.ID, "title", updated.Title, "from", candidate.Title)
				break
			}
		}
	}
	if !doLyrics {
		return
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
				s.logger.Info("通过插件自动下载歌曲歌词", "track_id", track.ID, "title", track.Title, "plugin_id", pluginID, "from", candidate.Title)
				return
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
		if err != nil || strings.TrimSpace(lyrics) == "" {
			continue
		}
		if err := lib.SaveLyrics(track.ID, lyrics); err == nil {
			s.logger.Info("自动下载歌曲歌词", "track_id", track.ID, "title", track.Title, "from", candidate.Title)
			break
		}
	}
}
