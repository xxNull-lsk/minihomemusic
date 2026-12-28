package server

import (
	"errors"
	"net/http"
	"os"
	"path/filepath"
	"strings"

	"minihomemusic/internal/auditlog"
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
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeSystem,
			Action:  "folder_create",
			Status:  auditlog.StatusFailure,
			Message: "创建文件夹歌单失败：" + err.Error(),
			Meta:    map[string]any{"name": body.Name, "error": err.Error()},
		})
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	s.logger.Info("已创建文件夹歌单", "id", playlist.ID, "name", playlist.Name)
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypeSystem,
		Action:  "folder_create",
		Status:  auditlog.StatusSuccess,
		Message: "创建文件夹歌单：" + playlist.Name,
		Meta:    map[string]any{"playlist_id": playlist.ID, "name": playlist.Name},
	})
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
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeSystem,
			Action:  "folder_rename",
			Status:  auditlog.StatusFailure,
			Message: "重命名文件夹歌单失败：" + err.Error(),
			Meta:    map[string]any{"playlist_id": id, "new_name": newName, "error": err.Error()},
		})
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	s.logger.Info("已重命名文件夹歌单", "id", id, "name", playlist.Name)
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypeSystem,
		Action:  "folder_rename",
		Status:  auditlog.StatusSuccess,
		Message: "重命名文件夹歌单为：" + playlist.Name,
		Meta:    map[string]any{"playlist_id": playlist.ID, "name": playlist.Name},
	})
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
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeSystem,
			Action:  "folder_delete",
			Status:  auditlog.StatusFailure,
			Message: "删除文件夹歌单失败：" + err.Error(),
			Meta:    map[string]any{"playlist_id": id, "error": err.Error()},
		})
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	s.logger.Info("已删除文件夹歌单", "id", id)
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypeSystem,
		Action:  "folder_delete",
		Status:  auditlog.StatusSuccess,
		Message: "删除文件夹歌单：" + id,
		Meta:    map[string]any{"playlist_id": id},
	})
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
	action := "复制"
	auditAction := "track_copy"
	if move {
		action = "移动"
		auditAction = "track_move"
	}
	if err != nil {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeSystem,
			Action:  auditAction,
			Status:  auditlog.StatusFailure,
			Message: action + "歌曲失败：" + err.Error(),
			Meta:    map[string]any{"track_id": id, "folder": destFolder, "error": err.Error()},
		})
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	s.logger.Info("文件夹歌单歌曲"+action, "track_id", id, "folder", destFolder)
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypeSystem,
		Action:  auditAction,
		Status:  auditlog.StatusSuccess,
		Message: action + "歌曲到文件夹：" + destFolder,
		Meta:    map[string]any{"track_id": id, "folder": destFolder},
	})
	writeJSON(w, http.StatusOK, map[string]any{
		"track":     track,
		"playlists": lib.Playlists(),
	})
}

func (s *Server) uploadTargetFolder(lib *library.Library, playlistID string) (string, error) {
	id := strings.TrimSpace(playlistID)
	if id == "" || id == "all" || id == "uncategorized" {
		return "", nil
	}
	for _, playlist := range lib.Playlists() {
		if playlist.ID != id {
			continue
		}
		if playlist.Kind != "folder" {
			return "", errors.New("只能上传到文件夹歌单")
		}
		return playlist.Name, nil
	}
	return "", errors.New("目标文件夹歌单不存在")
}

func (s *Server) handleTrackUpload(w http.ResponseWriter, r *http.Request) {
	lib := s.libraryForManage(w)
	if lib == nil {
		return
	}
	r.Body = http.MaxBytesReader(w, r.Body, library.MaxTrackUploadBytes+(2<<20))
	if err := r.ParseMultipartForm(16 << 20); err != nil {
		var maxErr *http.MaxBytesError
		if errors.As(err, &maxErr) {
			writeError(w, http.StatusRequestEntityTooLarge, "歌曲文件过大（最大 512 MB）")
			return
		}
		writeError(w, http.StatusBadRequest, "解析上传文件失败: "+err.Error())
		return
	}
	if r.MultipartForm != nil {
		defer r.MultipartForm.RemoveAll()
	}
	playlistID := strings.TrimSpace(r.FormValue("target_playlist_id"))
	if playlistID == "" {
		playlistID = strings.TrimSpace(r.FormValue("playlist_id"))
	}
	destFolder, err := s.uploadTargetFolder(lib, playlistID)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	file, header, err := r.FormFile("file")
	if err != nil {
		writeError(w, http.StatusBadRequest, "请选择要上传的歌曲文件")
		return
	}
	defer file.Close()
	track, err := lib.ImportUploadedTrack(
		header.Filename,
		destFolder,
		file,
		library.MaxTrackUploadBytes,
	)
	if err != nil {
		status := http.StatusBadRequest
		if errors.Is(err, library.ErrUploadTooLarge) {
			status = http.StatusRequestEntityTooLarge
		}
		s.logger.Warn("上传歌曲失败", "filename", header.Filename, "error", err.Error())
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeSystem,
			Action:  "track_upload",
			Status:  auditlog.StatusFailure,
			Message: "上传歌曲失败：" + err.Error(),
			Meta: map[string]any{
				"filename": header.Filename,
				"folder":   destFolder,
				"error":    err.Error(),
			},
		})
		writeError(w, status, err.Error())
		return
	}
	s.logger.Info("已上传本地歌曲", "track_id", track.ID, "filename", track.Filename, "playlist", track.PlaylistName, "size", header.Size)
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypeSystem,
		Action:  "track_upload",
		Status:  auditlog.StatusSuccess,
		Message: "上传歌曲到曲库：" + track.Title,
		Meta: map[string]any{
			"track_id":    track.ID,
			"title":       track.Title,
			"artist":      track.Artist,
			"filename":    track.Filename,
			"folder":      destFolder,
			"playlist_id": track.PlaylistID,
			"size":        header.Size,
		},
	})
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
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeSystem,
			Action:  "track_delete",
			Status:  auditlog.StatusFailure,
			Message: "删除歌曲失败：" + err.Error(),
			Meta:    map[string]any{"track_id": id, "error": err.Error()},
		})
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	s.logger.Info("已从文件夹歌单删除歌曲", "track_id", id, "title", track.Title)
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypeSystem,
		Action:  "track_delete",
		Status:  auditlog.StatusSuccess,
		Message: "从曲库删除歌曲：" + track.Title,
		Meta:    map[string]any{"track_id": track.ID, "title": track.Title, "artist": track.Artist},
	})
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
