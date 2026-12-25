package server

import (
	"fmt"
	"net/http"
	"strings"

	"minihomemusic/internal/auditlog"
	"minihomemusic/internal/model"
	"minihomemusic/internal/player"
)

// withPlaybackAudit attaches the trigger source (and optional HTTP request for
// actor/IP attribution) to a playback state change. The trigger is consumed
// synchronously by auditPlaybackState inside the player broadcast callback and
// cleared even when the operation fails or does not start playback.
func (s *Server) withPlaybackAudit(r *http.Request, trigger string, fn func() (player.State, error)) (player.State, error) {
	s.playbackTriggerMu.Lock()
	s.playbackTrigger = trigger
	s.playbackTriggerRequest = r
	s.playbackTriggerMu.Unlock()
	defer func() {
		s.playbackTriggerMu.Lock()
		s.playbackTrigger = ""
		s.playbackTriggerRequest = nil
		s.playbackTriggerMu.Unlock()
	}()
	return fn()
}

func (s *Server) consumePlaybackTrigger() (string, *http.Request) {
	s.playbackTriggerMu.Lock()
	defer s.playbackTriggerMu.Unlock()
	trigger := s.playbackTrigger
	req := s.playbackTriggerRequest
	s.playbackTrigger = ""
	s.playbackTriggerRequest = nil
	if trigger == "" {
		trigger = "auto_next"
	}
	return trigger, req
}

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

	trigger, request := s.consumePlaybackTrigger()
	track := state.Track
	meta := playbackTrackMeta(track)
	meta["trigger"] = trigger
	meta["target"] = state.Target
	meta["device_did"] = state.DeviceDID
	meta["mode"] = state.Mode
	meta["index"] = state.Index
	meta["queue_size"] = len(state.Queue)
	meta["play_token"] = state.PlayToken
	s.recordAudit(request, auditlog.Entry{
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

func playbackOutputLabel(target string) string {
	switch target {
	case player.TargetSpeaker:
		return "小爱音箱"
	case player.TargetBrowser:
		return "本机浏览器"
	default:
		return target
	}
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
