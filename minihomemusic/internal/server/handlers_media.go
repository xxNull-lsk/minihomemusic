package server

import (
	"context"
	"errors"
	"net/http"
	"strconv"
	"strings"

	"minihomemusic/internal/online"
)

type onlineMediaEnhancer interface {
	SongLyrics(ctx context.Context, source, id string) (string, error)
	DownloadImage(ctx context.Context, rawURL string, maxBytes int64) ([]byte, string, error)
}

func (s *Server) mediaEnhancer() (onlineMediaEnhancer, error) {
	svc := s.getOnline()
	if svc == nil {
		return nil, errors.New("在线音乐服务不可用")
	}
	enhancer, ok := svc.(onlineMediaEnhancer)
	if !ok {
		return nil, errors.New("在线音乐服务不支持该操作")
	}
	return enhancer, nil
}

func (s *Server) handleLibraryCoverUpdate(w http.ResponseWriter, r *http.Request) {
	var body struct {
		TrackID string `json:"track_id"`
		URL     string `json:"url"`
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
	track, ok := lib.Track(trackID)
	if !ok {
		writeError(w, http.StatusNotFound, "歌曲不存在")
		return
	}
	if track.Type != "local" {
		writeError(w, http.StatusBadRequest, "仅支持本地歌曲修改封面")
		return
	}
	enhancer, err := s.mediaEnhancer()
	if err != nil {
		writeError(w, http.StatusServiceUnavailable, err.Error())
		return
	}
	data, mime, err := enhancer.DownloadImage(r.Context(), strings.TrimSpace(body.URL), 12<<20)
	if err != nil {
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	updated, err := lib.SaveCover(trackID, data, mime)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	s.logger.Info("更新歌曲封面", "track_id", trackID, "title", updated.Title, "size", len(data))
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":    true,
		"track": updated,
		"cover": updated.Cover,
	})
}

func (s *Server) resolveSongLyrics(ctx context.Context, source, remoteID string) (string, int, error) {
	source = strings.TrimSpace(source)
	if strings.HasPrefix(source, "plugin:") {
		mgr := s.getPlugins()
		if mgr == nil {
			return "", http.StatusServiceUnavailable, errors.New("插件系统不可用")
		}
		pluginID := strings.TrimPrefix(source, "plugin:")
		lyrics, err := mgr.GetLyric(ctx, pluginID, remoteID)
		if err != nil {
			return "", http.StatusBadGateway, err
		}
		return lyrics, http.StatusOK, nil
	}
	enhancer, err := s.mediaEnhancer()
	if err != nil {
		return "", http.StatusServiceUnavailable, err
	}
	if source == "" {
		source = online.SourceNetease
	}
	lyrics, err := enhancer.SongLyrics(ctx, source, remoteID)
	if err != nil {
		return "", http.StatusBadGateway, err
	}
	return lyrics, http.StatusOK, nil
}

func (s *Server) handleLibraryLyricsDownload(w http.ResponseWriter, r *http.Request) {
	var body struct {
		TrackID  string `json:"track_id"`
		RemoteID string `json:"remote_id"`
		Source   string `json:"source"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	trackID := strings.TrimSpace(body.TrackID)
	remoteID := strings.TrimSpace(body.RemoteID)
	if trackID == "" {
		writeError(w, http.StatusBadRequest, "缺少歌曲 ID")
		return
	}
	if remoteID == "" {
		writeError(w, http.StatusBadRequest, "缺少歌词来源歌曲 ID")
		return
	}
	lib := s.getLibrary()
	track, ok := lib.Track(trackID)
	if !ok {
		writeError(w, http.StatusNotFound, "歌曲不存在")
		return
	}
	if track.Type != "local" {
		writeError(w, http.StatusBadRequest, "仅支持本地歌曲保存歌词")
		return
	}
	source := strings.TrimSpace(body.Source)
	lyrics, status, err := s.resolveSongLyrics(r.Context(), source, remoteID)
	if err != nil {
		writeError(w, status, err.Error())
		return
	}
	if err := lib.SaveLyrics(trackID, lyrics); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	if strings.HasPrefix(source, "plugin:") {
		pluginID := strings.TrimPrefix(source, "plugin:")
		s.logger.Info("通过插件下载并保存歌曲歌词", "track_id", trackID, "title", track.Title, "plugin_id", pluginID, "remote_id", remoteID)
	} else {
		s.logger.Info("下载并保存歌曲歌词", "track_id", trackID, "title", track.Title, "remote_id", remoteID)
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":     true,
		"lyrics": lyrics,
	})
}

func (s *Server) handleLibraryLyricsPreview(w http.ResponseWriter, r *http.Request) {
	var body struct {
		RemoteID string `json:"remote_id"`
		Source   string `json:"source"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	remoteID := strings.TrimSpace(body.RemoteID)
	if remoteID == "" {
		writeError(w, http.StatusBadRequest, "缺少歌词来源歌曲 ID")
		return
	}
	lyrics, status, err := s.resolveSongLyrics(r.Context(), body.Source, remoteID)
	if err != nil {
		writeError(w, status, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":     true,
		"lyrics": lyrics,
	})
}

func (s *Server) handleLibraryCoverPreview(w http.ResponseWriter, r *http.Request) {
	rawURL := strings.TrimSpace(r.URL.Query().Get("url"))
	if rawURL == "" {
		writeError(w, http.StatusBadRequest, "缺少封面地址")
		return
	}
	enhancer, err := s.mediaEnhancer()
	if err != nil {
		writeError(w, http.StatusServiceUnavailable, err.Error())
		return
	}
	data, mime, err := enhancer.DownloadImage(r.Context(), rawURL, 12<<20)
	if err != nil {
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	w.Header().Set("Content-Type", mime)
	w.Header().Set("Content-Length", strconv.Itoa(len(data)))
	w.Header().Set("Cache-Control", "public, max-age=86400")
	_, _ = w.Write(data)
}
