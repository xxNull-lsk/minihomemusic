package server

import (
	"fmt"
	"net/http"
	"strings"

	"minihomemusic/internal/auditlog"
	"minihomemusic/internal/model"
	"minihomemusic/internal/player"
)

// auditPlaybackState records a playback start whenever the player advances to
// a new play token (manual play, voice playback, auto-next or output switch).
func (s *Server) auditPlaybackState(state player.State) {
	if !state.Playing || state.Track == nil || state.PlayToken <= 0 {
		return
	}
	s.playbackAuditMu.Lock()
	if state.PlayToken <= s.lastPlaybackToken {
		s.playbackAuditMu.Unlock()
		return
	}
	s.lastPlaybackToken = state.PlayToken
	s.playbackAuditMu.Unlock()

	track := state.Track
	meta := playbackTrackMeta(track)
	meta["target"] = state.Target
	meta["device_did"] = state.DeviceDID
	meta["mode"] = state.Mode
	meta["index"] = state.Index
	meta["queue_size"] = len(state.Queue)
	meta["play_token"] = state.PlayToken
	s.recordAudit(nil, auditlog.Entry{
		Type:    auditlog.TypePlayback,
		Action:  "play",
		Status:  auditlog.StatusSuccess,
		Message: "开始播放" + auditTrackLabel(track),
		Meta:    meta,
	})
}

func (s *Server) auditPlaybackControl(r *http.Request, action, verb string, state player.State) {
	meta := map[string]any{
		"target":     state.Target,
		"device_did": state.DeviceDID,
		"playing":    state.Playing,
		"mode":       state.Mode,
	}
	message := verb
	if state.Track != nil {
		meta["track_id"] = state.Track.ID
		meta["title"] = state.Track.Title
		meta["artist"] = state.Track.Artist
		message += auditTrackLabel(state.Track)
	}
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypePlayback,
		Action:  action,
		Status:  auditlog.StatusSuccess,
		Message: message,
		Meta:    meta,
	})
}

func (s *Server) auditPlaybackFailure(r *http.Request, action, verb string, err error, track *model.Track, target string) {
	meta := map[string]any{
		"target": target,
	}
	if err != nil {
		meta["error"] = err.Error()
	}
	if track != nil {
		meta["track_id"] = track.ID
		meta["title"] = track.Title
		meta["artist"] = track.Artist
	}
	message := verb + "失败"
	if err != nil {
		message += "：" + err.Error()
	}
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypePlayback,
		Action:  action,
		Status:  auditlog.StatusFailure,
		Message: message,
		Meta:    meta,
	})
}

func playbackTrackMeta(track *model.Track) map[string]any {
	if track == nil {
		return map[string]any{}
	}
	meta := map[string]any{
		"track_id": track.ID,
		"title":    track.Title,
		"artist":   track.Artist,
		"album":    track.Album,
		"type":     track.Type,
		"source":   track.Source,
	}
	if track.PluginID != "" {
		meta["plugin_id"] = track.PluginID
	}
	if track.Provider != "" {
		meta["provider"] = track.Provider
	}
	if track.RemoteID != "" {
		meta["remote_id"] = track.RemoteID
	}
	if track.PlaylistID != "" {
		meta["playlist_id"] = track.PlaylistID
	}
	if track.PlaylistName != "" {
		meta["playlist_name"] = track.PlaylistName
	}
	return meta
}

func auditTrackLabel(track *model.Track) string {
	if track == nil {
		return ""
	}
	title := strings.TrimSpace(track.Title)
	if title == "" {
		title = "未知歌曲"
	}
	artist := strings.TrimSpace(track.Artist)
	if artist != "" {
		return fmt.Sprintf("《%s》 - %s", title, artist)
	}
	return fmt.Sprintf("《%s》", title)
}
