package server

import (
	"context"
	"errors"
	"io/fs"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"

	"minihomemusic/internal/auditlog"
	"minihomemusic/internal/model"
	"minihomemusic/internal/online"
)

const defaultDownloadDir = "在线搜歌"

func resolveDownloadDir(musicDir, raw string) (string, string, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		raw = defaultDownloadDir
	}
	if strings.ContainsRune(raw, '\x00') {
		return "", "", errors.New("下载目录包含无效字符")
	}
	// Treat both slash styles as path separators for user convenience.
	raw = strings.ReplaceAll(raw, `\`, "/")
	cleaned := filepath.FromSlash(raw)
	var abs string
	if filepath.IsAbs(cleaned) {
		abs = filepath.Clean(cleaned)
	} else {
		abs = filepath.Clean(filepath.Join(musicDir, cleaned))
	}
	rel, err := filepath.Rel(musicDir, abs)
	if err != nil {
		return "", "", errors.New("无效的下载目录")
	}
	if rel == ".." || strings.HasPrefix(rel, ".."+string(filepath.Separator)) || filepath.IsAbs(rel) {
		return "", "", errors.New("下载目录必须位于音乐目录内，不能越出音乐目录")
	}
	label := filepath.ToSlash(rel)
	if label == "." {
		label = ""
	}
	return abs, label, nil
}

func listDownloadDirs(musicDir string, excludes []string) ([]string, error) {
	if err := os.MkdirAll(musicDir, 0o755); err != nil {
		return nil, err
	}
	excludeSet := make(map[string]struct{}, len(excludes))
	for _, name := range excludes {
		if value := strings.TrimSpace(name); value != "" {
			excludeSet[value] = struct{}{}
		}
	}
	dirs := make([]string, 0, 16)
	err := filepath.WalkDir(musicDir, func(p string, entry fs.DirEntry, walkErr error) error {
		if walkErr != nil {
			if p == musicDir {
				return walkErr
			}
			if entry != nil && entry.IsDir() {
				return filepath.SkipDir
			}
			return nil
		}
		if p == musicDir {
			return nil
		}
		if !entry.IsDir() {
			return nil
		}
		name := entry.Name()
		if strings.HasPrefix(name, ".") || entry.Type()&os.ModeSymlink != 0 {
			return filepath.SkipDir
		}
		if _, skip := excludeSet[name]; skip {
			return filepath.SkipDir
		}
		rel, relErr := filepath.Rel(musicDir, p)
		if relErr == nil {
			dirs = append(dirs, filepath.ToSlash(rel))
		}
		if len(dirs) >= 500 {
			return filepath.SkipAll
		}
		return nil
	})
	if err != nil {
		return nil, err
	}
	sort.Strings(dirs)
	// Keep the default directory first and always available even before it exists.
	ordered := make([]string, 0, len(dirs)+1)
	ordered = append(ordered, defaultDownloadDir)
	for _, dir := range dirs {
		if dir != defaultDownloadDir {
			ordered = append(ordered, dir)
		}
	}
	return ordered, nil
}

// handleDownloadDirs lists subdirectories under the music directory that can
// be picked as download targets.
func (s *Server) handleDownloadDirs(w http.ResponseWriter, _ *http.Request) {
	lib := s.getLibrary()
	if lib == nil {
		writeError(w, http.StatusServiceUnavailable, "曲库不可用")
		return
	}
	dirs, err := listDownloadDirs(lib.MusicDir(), s.cfg.Get().ExcludeDirs)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "读取下载目录失败: "+err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"dirs":        dirs,
		"default_dir": defaultDownloadDir,
	})
}

// handleDownload downloads a search result (built-in NetEase or MusicFree
// plugin) into a directory under the music library, then indexes it locally.
func (s *Server) handleDownload(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Track *model.Track `json:"track"`
		Dir   string       `json:"dir"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	if body.Track == nil {
		writeError(w, http.StatusBadRequest, "缺少要下载的歌曲")
		return
	}
	if strings.TrimSpace(body.Track.Type) == "local" {
		writeError(w, http.StatusBadRequest, "本地歌曲已在曲库中，无需下载")
		return
	}
	clean, err := s.sanitizeTrack(*body.Track)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	if clean.Type != "online" {
		writeError(w, http.StatusBadRequest, "只支持下载在线歌曲")
		return
	}
	lib := s.getLibrary()
	if lib == nil {
		writeError(w, http.StatusServiceUnavailable, "曲库不可用")
		return
	}
	destDir, dirLabel, err := resolveDownloadDir(lib.MusicDir(), body.Dir)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	baseName := safeDownloadBaseName(clean)
	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Minute)
	defer cancel()

	var path string
	if pluginID, _ := pluginTrackRef(clean); pluginID != "" {
		mgr := s.getPlugins()
		if mgr == nil {
			writeError(w, http.StatusServiceUnavailable, "插件系统不可用")
			return
		}
		path, err = mgr.DownloadTrack(ctx, clean, destDir, baseName)
	} else if clean.Source == online.SourceNetease || clean.Source == "" {
		svc := s.getOnline()
		if svc == nil {
			writeError(w, http.StatusServiceUnavailable, "在线音乐服务不可用")
			return
		}
		path, err = svc.DownloadTrack(ctx, clean.Source, clean.RemoteID, destDir, baseName)
	} else {
		err = errors.New("不支持的在线音源: " + clean.Source)
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	if err != nil {
		s.logger.Warn("在线歌曲下载失败",
			"title", clean.Title,
			"artist", clean.Artist,
			"source", clean.Provider,
			"plugin_id", clean.PluginID,
			"remote_id", clean.RemoteID,
			"dir", dirLabel,
			"error", err.Error(),
		)
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeSystem,
			Action:  "download",
			Status:  auditlog.StatusFailure,
			Message: "下载歌曲失败：" + auditTrackLabel(&clean) + "（" + err.Error() + "）",
			Meta: map[string]any{
				"title":     clean.Title,
				"artist":    clean.Artist,
				"track_id":  clean.ID,
				"source":    clean.Provider,
				"plugin_id": clean.PluginID,
				"remote_id": clean.RemoteID,
				"dir":       dirLabel,
				"error":     err.Error(),
			},
		})
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	track, err := lib.RefreshFile(path)
	if err != nil {
		s.logger.Warn("下载歌曲加入曲库失败", "path", path, "error", err.Error())
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeSystem,
			Action:  "download",
			Status:  auditlog.StatusFailure,
			Message: "下载完成但加入曲库失败：" + auditTrackLabel(&clean),
			Meta: map[string]any{
				"title":    clean.Title,
				"artist":   clean.Artist,
				"track_id": clean.ID,
				"dir":      dirLabel,
				"error":    err.Error(),
			},
		})
		writeError(w, http.StatusInternalServerError, "歌曲已下载，但加入曲库失败: "+err.Error())
		return
	}
	relPath, relErr := filepath.Rel(lib.MusicDir(), path)
	if relErr != nil {
		relPath = path
	}
	relPath = filepath.ToSlash(relPath)
	actualDir := filepath.ToSlash(filepath.Dir(relPath))
	if actualDir == "." {
		actualDir = ""
	}
	s.logger.Info("在线歌曲下载完成",
		"title", clean.Title,
		"artist", clean.Artist,
		"source", clean.Provider,
		"plugin_id", clean.PluginID,
		"remote_id", clean.RemoteID,
		"track_id", track.ID,
		"dir", actualDir,
		"path", path,
	)
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypeSystem,
		Action:  "download",
		Status:  auditlog.StatusSuccess,
		Message: "下载歌曲：" + auditTrackLabel(&clean),
		Meta: map[string]any{
			"title":      track.Title,
			"artist":     track.Artist,
			"track_id":   track.ID,
			"source":     clean.Provider,
			"plugin_id":  clean.PluginID,
			"remote_id":  clean.RemoteID,
			"dir":        actualDir,
			"filename":   filepath.Base(path),
			"local_path": relPath,
		},
	})
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":            true,
		"directory":     actualDir,
		"filename":      filepath.Base(path),
		"relative_path": relPath,
		"track":         track,
	})
}
