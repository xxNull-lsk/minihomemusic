package server

import (
	"errors"
	"net/http"
	"os"
	"path/filepath"
	"strings"

	"minihomemusic/internal/config"
	"minihomemusic/internal/library"
)

func (s *Server) libraryForManage(w http.ResponseWriter) *library.Library {
	lib := s.getLibrary()
	if lib == nil {
		writeError(w, http.StatusServiceUnavailable, "曲库不可用")
		return nil
	}
	return lib
}

func (s *Server) handleFolderCreate(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Name string `json:"name"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	lib := s.libraryForManage(w)
	if lib == nil {
		return
	}
	playlist, err := lib.CreateFolder(body.Name)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	s.logger.Info("已创建文件夹歌单", "id", playlist.ID, "name", playlist.Name)
	writeJSON(w, http.StatusOK, map[string]any{
		"playlist":  playlist,
		"playlists": lib.Playlists(),
	})
}

func (s *Server) handleFoldersList(w http.ResponseWriter, _ *http.Request) {
	lib := s.libraryForManage(w)
	if lib == nil {
		return
	}
	folders, err := lib.Folders()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "读取文件夹歌单失败: "+err.Error())
		return
	}
	if folders == nil {
		folders = []library.FolderInfo{}
	}
	writeJSON(w, http.StatusOK, map[string]any{"folders": folders})
}

func (s *Server) handleFolderRename(w http.ResponseWriter, r *http.Request) {
	var body struct {
		ID      string `json:"id"`
		Name    string `json:"name"`
		NewName string `json:"new_name"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	id := strings.TrimSpace(body.ID)
	if id == "" {
		writeError(w, http.StatusBadRequest, "缺少文件夹歌单 ID")
		return
	}
	newName := strings.TrimSpace(body.Name)
	if newName == "" {
		newName = strings.TrimSpace(body.NewName)
	}
	lib := s.libraryForManage(w)
	if lib == nil {
		return
	}
	playlist, err := lib.RenameFolder(id, newName)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	s.logger.Info("已重命名文件夹歌单", "id", id, "name", playlist.Name)
	folders, _ := lib.Folders()
	writeJSON(w, http.StatusOK, map[string]any{
		"playlist":  playlist,
		"folders":   folders,
		"playlists": lib.Playlists(),
	})
}

func (s *Server) handleFolderDelete(w http.ResponseWriter, r *http.Request) {
	var body struct {
		ID         string `json:"id"`
		PlaylistID string `json:"playlist_id"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	id := strings.TrimSpace(body.ID)
	if id == "" {
		id = strings.TrimSpace(body.PlaylistID)
	}
	if id == "" {
		writeError(w, http.StatusBadRequest, "缺少文件夹歌单 ID")
		return
	}
	lib := s.libraryForManage(w)
	if lib == nil {
		return
	}
	if err := lib.DeleteFolder(id); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	s.logger.Info("已删除文件夹歌单", "id", id)
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":        true,
		"playlists": lib.Playlists(),
	})
}

func (s *Server) targetFolderName(lib *library.Library, playlistID string) (string, error) {
	playlistID = strings.TrimSpace(playlistID)
	if playlistID == "" {
		return "", errors.New("请选择目标文件夹歌单")
	}
	for _, playlist := range lib.Playlists() {
		if playlist.ID != playlistID {
			continue
		}
		if playlist.Kind != "folder" {
			return "", errors.New("只能操作文件夹歌单")
		}
		if playlist.ID == "uncategorized" {
			return "", nil
		}
		return playlist.Name, nil
	}
	return "", errors.New("目标文件夹歌单不存在")
}

func (s *Server) handleTrackMove(w http.ResponseWriter, r *http.Request) {
	s.handleTrackTransfer(w, r, true)
}

func (s *Server) handleTrackCopy(w http.ResponseWriter, r *http.Request) {
	s.handleTrackTransfer(w, r, false)
}

func (s *Server) handleTrackTransfer(w http.ResponseWriter, r *http.Request, move bool) {
	var body struct {
		ID               string `json:"id"`
		TargetPlaylistID string `json:"target_playlist_id"`
		TargetFolder     string `json:"target_folder"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	id := strings.TrimSpace(body.ID)
	if id == "" {
		writeError(w, http.StatusBadRequest, "缺少歌曲 ID")
		return
	}
	lib := s.libraryForManage(w)
	if lib == nil {
		return
	}
	destFolder := strings.TrimSpace(body.TargetFolder)
	if destFolder == "" {
		var err error
		destFolder, err = s.targetFolderName(lib, body.TargetPlaylistID)
		if err != nil {
			writeError(w, http.StatusBadRequest, err.Error())
			return
		}
	}
	var track interface{}
	var err error
	if move {
		track, err = lib.MoveTrack(id, destFolder)
	} else {
		track, err = lib.CopyTrack(id, destFolder)
	}
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	action := "复制"
	if move {
		action = "移动"
	}
	s.logger.Info("文件夹歌单歌曲"+action, "track_id", id, "folder", destFolder)
	writeJSON(w, http.StatusOK, map[string]any{
		"track":     track,
		"playlists": lib.Playlists(),
	})
}

func (s *Server) handleTrackDelete(w http.ResponseWriter, r *http.Request) {
	var body struct {
		ID string `json:"id"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	id := strings.TrimSpace(body.ID)
	if id == "" {
		writeError(w, http.StatusBadRequest, "缺少歌曲 ID")
		return
	}
	lib := s.libraryForManage(w)
	if lib == nil {
		return
	}
	track, err := lib.DeleteTrack(id)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	s.logger.Info("已从文件夹歌单删除歌曲", "track_id", id, "title", track.Title)
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":        true,
		"removed":   track,
		"playlists": lib.Playlists(),
	})
}

func themeTopFolder(raw string) string {
	cleaned := strings.Trim(strings.TrimSpace(strings.ReplaceAll(raw, `\`, "/")), "/")
	if cleaned == "" {
		return ""
	}
	return strings.TrimSpace(strings.Split(cleaned, "/")[0])
}

func singleThemeTopFolder(raw string) (string, bool) {
	cleaned := strings.Trim(strings.TrimSpace(strings.ReplaceAll(raw, `\`, "/")), "/")
	if cleaned == "" || strings.Contains(cleaned, "/") || cleaned == "." || cleaned == ".." {
		return "", false
	}
	return cleaned, true
}

// syncAIThemeFolders renames the top-level playlist folder when a theme's
// single-level download directory changes, keeping AI-themed playlists in sync
// with their theme configuration.
func (s *Server) syncAIThemeFolders(before, updated config.Config) {
	lib := s.getLibrary()
	if lib == nil {
		return
	}
	beforeByID := make(map[string]config.AIRecommendTheme, len(before.AIRecommendThemes))
	for _, theme := range before.AIRecommendThemes {
		if theme.ID != "" {
			beforeByID[theme.ID] = theme
		}
	}
	usedTopFolders := make(map[string]int, len(updated.AIRecommendThemes))
	newTopFolders := make(map[string]int, len(updated.AIRecommendThemes))
	for _, theme := range updated.AIRecommendThemes {
		top := themeTopFolder(theme.Directory)
		if top != "" {
			usedTopFolders[top]++
			newTopFolders[top]++
		}
	}
	for _, theme := range updated.AIRecommendThemes {
		oldTheme, ok := beforeByID[theme.ID]
		if !ok {
			continue
		}
		oldDir, oldSingle := singleThemeTopFolder(oldTheme.Directory)
		newDir, newSingle := singleThemeTopFolder(theme.Directory)
		if !oldSingle || !newSingle || oldDir == newDir {
			continue
		}
		// Rename only when the old folder is no longer shared and the target
		// folder does not collide with another theme or an existing folder.
		if usedTopFolders[oldDir] > 0 || newTopFolders[newDir] > 1 {
			continue
		}
		oldPath := filepath.Join(lib.MusicDir(), oldDir)
		if info, err := os.Stat(oldPath); err != nil || !info.IsDir() {
			continue
		}
		newPath := filepath.Join(lib.MusicDir(), newDir)
		if _, err := os.Stat(newPath); err == nil {
			continue
		}
		playlistID := ""
		for _, playlist := range lib.Playlists() {
			if playlist.Kind == "folder" && playlist.ID != "uncategorized" && playlist.Name == oldDir {
				playlistID = playlist.ID
				break
			}
		}
		if playlistID == "" {
			continue
		}
		if _, err := lib.RenameFolder(playlistID, newDir); err != nil {
			s.logger.Warn("同步 AI 推荐主题歌单目录失败", "theme", theme.Name, "from", oldDir, "to", newDir, "error", err.Error())
			continue
		}
		s.logger.Info("已同步 AI 推荐主题歌单目录", "theme", theme.Name, "from", oldDir, "to", newDir)
	}
}
