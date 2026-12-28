package library

import (
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"

	"minihomemusic/internal/model"
)

const MaxTrackUploadBytes int64 = 512 << 20

var (
	ErrUploadTooLarge = errors.New("歌曲文件过大（最大 512 MB）")
	ErrEmptyUpload    = errors.New("歌曲文件为空")
)

func sanitiseUploadFilename(raw string) (string, error) {
	name := strings.TrimSpace(strings.ReplaceAll(raw, `\`, "/"))
	if idx := strings.LastIndex(name, "/"); idx >= 0 {
		name = strings.TrimSpace(name[idx+1:])
	}
	replacer := strings.NewReplacer(
		"<", "-", ">", "-", ":", "-", `"`, "-", "|", "-", "?", "-", "*", "-",
		"\r", "", "\n", "", "\t", " ",
	)
	name = strings.TrimSpace(replacer.Replace(name))
	for _, r := range name {
		if r < 0x20 || r == 0x7f {
			return "", errors.New("上传的歌曲文件名无效")
		}
	}
	if name == "" || name == "." || name == ".." || strings.HasPrefix(name, ".") {
		return "", errors.New("上传的歌曲文件名无效")
	}
	ext := strings.ToLower(filepath.Ext(name))
	if _, ok := supportedAudioExt[ext]; !ok {
		return "", errors.New("仅支持上传 mp3、flac、m4a、mp4、m4b、aac、wav、ogg、oga、opus 音频文件")
	}
	if len([]rune(name)) > 180 {
		return "", errors.New("歌曲文件名过长")
	}
	return name, nil
}

// ImportUploadedTrack streams an uploaded audio file into a folder playlist
// (or the music root when destFolder is empty), indexes it immediately and
// returns the new track. Existing files are never overwritten; a numbered
// filename is generated instead.
func (l *Library) ImportUploadedTrack(
	rawFilename, rawDestFolder string,
	reader io.Reader,
	maxBytes int64,
) (model.Track, error) {
	filename, err := sanitiseUploadFilename(rawFilename)
	if err != nil {
		return model.Track{}, err
	}
	destFolder := strings.TrimSpace(rawDestFolder)
	if destFolder != "" {
		validated, err := validateFolderName(destFolder)
		if err != nil {
			return model.Track{}, err
		}
		destFolder = validated
		l.mu.RLock()
		_, excluded := l.excludes[destFolder]
		l.mu.RUnlock()
		if excluded {
			return model.Track{}, errors.New("目标文件夹被忽略目录规则排除，无法上传")
		}
	}
	if maxBytes <= 0 || maxBytes > MaxTrackUploadBytes {
		maxBytes = MaxTrackUploadBytes
	}
	if reader == nil {
		return model.Track{}, errors.New("缺少上传文件内容")
	}
	if err := os.MkdirAll(l.musicDir, 0o755); err != nil {
		return model.Track{}, fmt.Errorf("创建音乐目录失败: %w", err)
	}
	destDir := l.musicDir
	if destFolder != "" {
		destDir = filepath.Join(l.musicDir, destFolder)
	}
	destInfo, err := os.Stat(destDir)
	if err != nil || !destInfo.IsDir() {
		return model.Track{}, errors.New("目标文件夹歌单不存在")
	}

	temp, err := os.CreateTemp(destDir, ".mhm-upload-*.part")
	if err != nil {
		return model.Track{}, fmt.Errorf("创建上传临时文件失败: %w", err)
	}
	tempPath := temp.Name()
	cleanupTemp := true
	defer func() {
		if cleanupTemp {
			_ = os.Remove(tempPath)
		}
	}()
	written, copyErr := io.Copy(temp, io.LimitReader(reader, maxBytes+1))
	if copyErr != nil {
		_ = temp.Close()
		return model.Track{}, fmt.Errorf("读取上传文件失败: %w", copyErr)
	}
	if written == 0 {
		_ = temp.Close()
		return model.Track{}, ErrEmptyUpload
	}
	if written > maxBytes {
		_ = temp.Close()
		return model.Track{}, ErrUploadTooLarge
	}
	if err := temp.Sync(); err != nil {
		_ = temp.Close()
		return model.Track{}, fmt.Errorf("保存上传文件失败: %w", err)
	}
	if err := temp.Close(); err != nil {
		return model.Track{}, fmt.Errorf("保存上传文件失败: %w", err)
	}
	if err := os.Chmod(tempPath, 0o644); err != nil {
		return model.Track{}, fmt.Errorf("设置上传文件权限失败: %w", err)
	}

	l.scanMu.Lock()
	finalPath, nameErr := uniqueDestinationPath(destDir, filename)
	if nameErr == nil {
		nameErr = os.Rename(tempPath, finalPath)
	}
	l.scanMu.Unlock()
	if nameErr != nil {
		return model.Track{}, fmt.Errorf("保存上传文件失败: %w", nameErr)
	}
	cleanupTemp = false
	track, err := l.RefreshFile(finalPath)
	if err != nil {
		_ = os.Remove(finalPath)
		return model.Track{}, fmt.Errorf("导入上传歌曲失败: %w", err)
	}
	return track, nil
}

func validateFolderName(raw string) (string, error) {
	name := strings.TrimSpace(raw)
	if name == "" {
		return "", errors.New("文件夹歌单名称不能为空")
	}
	if name == "." || name == ".." || strings.HasPrefix(name, ".") {
		return "", errors.New("文件夹歌单名称不能以点开头")
	}
	if strings.ContainsAny(name, `/\`) || strings.ContainsRune(name, '\x00') {
		return "", errors.New("文件夹歌单名称不能包含路径分隔符")
	}
	if len([]rune(name)) > 100 {
		return "", errors.New("文件夹歌单名称过长（最多 100 个字符）")
	}
	return name, nil
}

func (l *Library) folderNameForPlaylist(playlistID string, allowRoot bool) (string, error) {
	l.mu.RLock()
	defer l.mu.RUnlock()
	for _, folder := range l.folders {
		if folder.ID == playlistID && folder.Kind == "folder" {
			if folder.ID == "uncategorized" {
				if allowRoot {
					return "", nil
				}
				return "", errors.New("不能删除未分类歌单")
			}
			return folder.Name, nil
		}
	}
	return "", errors.New("文件夹歌单不存在")
}

// CreateFolder creates a top-level folder playlist under the music directory.
func (l *Library) CreateFolder(rawName string) (model.Playlist, error) {
	name, err := validateFolderName(rawName)
	if err != nil {
		return model.Playlist{}, err
	}
	l.mu.RLock()
	_, excluded := l.excludes[name]
	l.mu.RUnlock()
	if excluded {
		return model.Playlist{}, errors.New("该名称被忽略目录规则排除，无法创建")
	}
	l.scanMu.Lock()
	defer l.scanMu.Unlock()
	if err := os.MkdirAll(l.musicDir, 0o755); err != nil {
		return model.Playlist{}, fmt.Errorf("创建音乐目录失败: %w", err)
	}
	dir := filepath.Join(l.musicDir, name)
	if info, statErr := os.Stat(dir); statErr == nil {
		if !info.IsDir() {
			return model.Playlist{}, errors.New("已存在同名文件，无法创建文件夹歌单")
		}
		return model.Playlist{}, errors.New("文件夹歌单已存在")
	} else if !os.IsNotExist(statErr) {
		return model.Playlist{}, statErr
	}
	if err := os.Mkdir(dir, 0o755); err != nil {
		return model.Playlist{}, fmt.Errorf("创建文件夹歌单失败: %w", err)
	}
	id := "folder:" + shortHash(name)
	l.mu.Lock()
	l.folders = l.foldersForTracks(l.tracks)
	l.status.LastScan = time.Now()
	playlist := model.Playlist{ID: id, Name: name, Kind: "folder", Count: 0}
	for _, folder := range l.folders {
		if folder.ID == id {
			playlist = folder
			break
		}
	}
	l.mu.Unlock()
	l.notify()
	return playlist, nil
}

// DeleteFolder removes a top-level folder playlist and its files.
func (l *Library) DeleteFolder(playlistID string) error {
	if playlistID == "uncategorized" {
		return errors.New("不能删除未分类歌单")
	}
	name, err := l.folderNameForPlaylist(playlistID, false)
	if err != nil {
		return err
	}
	validated, err := validateFolderName(name)
	if err != nil {
		return err
	}
	dir := filepath.Join(l.musicDir, validated)
	rel, relErr := filepath.Rel(l.musicDir, dir)
	if relErr != nil || rel == "." || rel == ".." || strings.HasPrefix(rel, ".."+string(filepath.Separator)) || strings.Contains(rel, string(filepath.Separator)) {
		return errors.New("无效的文件夹歌单路径")
	}
	l.scanMu.Lock()
	defer l.scanMu.Unlock()
	if err := os.RemoveAll(dir); err != nil {
		return fmt.Errorf("删除文件夹失败: %w", err)
	}
	l.mu.Lock()
	removed := make(map[string]struct{})
	nextTracks := make([]model.Track, 0, len(l.tracks))
	for _, track := range l.tracks {
		if track.PlaylistID == playlistID {
			removed[track.ID] = struct{}{}
			continue
		}
		nextTracks = append(nextTracks, track)
	}
	l.tracks = nextTracks
	l.rebuildIndexesLocked()
	validIDs := make(map[string]struct{}, len(l.tracks))
	for _, track := range l.tracks {
		validIDs[track.ID] = struct{}{}
	}
	recent := l.recentIDs[:0]
	for _, id := range l.recentIDs {
		if _, ok := validIDs[id]; ok {
			recent = append(recent, id)
		}
	}
	l.recentIDs = recent
	favoritesChanged := false
	nextFavorites := make([]model.Track, 0, len(l.favorites))
	for _, fav := range l.favorites {
		if fav.Type == "local" {
			if _, gone := removed[fav.ID]; gone {
				favoritesChanged = true
				continue
			}
		}
		nextFavorites = append(nextFavorites, fav)
	}
	if favoritesChanged {
		l.favorites = nextFavorites
	}
	favorites := append([]model.Track(nil), l.favorites...)
	l.mu.Unlock()
	l.coverMu.Lock()
	for id := range removed {
		delete(l.covers, id)
	}
	l.coverMu.Unlock()
	if favoritesChanged {
		_ = l.saveFavorites(favorites)
	}
	l.notify()
	return nil
}

func (l *Library) rebuildIndexesLocked() {
	sort.Slice(l.tracks, func(i, j int) bool { return trackLess(l.tracks[i], l.tracks[j]) })
	byID := make(map[string]int, len(l.tracks))
	for i := range l.tracks {
		byID[l.tracks[i].ID] = i
	}
	l.byID = byID
	l.folders = l.foldersForTracks(l.tracks)
	l.status.Tracks = len(l.tracks)
	l.status.LastScan = time.Now()
}

func ensureLocalTrackPath(musicDir, filePath string) error {
	abs, err := filepath.Abs(filePath)
	if err != nil {
		return err
	}
	rel, err := filepath.Rel(musicDir, abs)
	if err != nil {
		return err
	}
	if rel == ".." || strings.HasPrefix(rel, ".."+string(filepath.Separator)) || filepath.IsAbs(rel) {
		return errors.New("歌曲文件不在音乐目录内")
	}
	return nil
}

func uniqueDestinationPath(dir, filename string) (string, error) {
	ext := filepath.Ext(filename)
	stem := strings.TrimSuffix(filename, ext)
	candidate := filepath.Join(dir, filename)
	if _, err := os.Lstat(candidate); os.IsNotExist(err) {
		return candidate, nil
	} else if err != nil && !os.IsNotExist(err) {
		return "", err
	}
	for i := 2; i < 10000; i++ {
		candidate = filepath.Join(dir, fmt.Sprintf("%s (%d)%s", stem, i, ext))
		if _, err := os.Lstat(candidate); os.IsNotExist(err) {
			return candidate, nil
		} else if err != nil && !os.IsNotExist(err) {
			return "", err
		}
	}
	return "", errors.New("目标目录中同名文件过多，无法生成新文件名")
}

func copyFileContents(src, dst string, mode os.FileMode) error {
	in, err := os.Open(src)
	if err != nil {
		return err
	}
	defer in.Close()
	out, err := os.OpenFile(dst, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, mode.Perm())
	if err != nil {
		return err
	}
	if _, err := io.Copy(out, in); err != nil {
		_ = out.Close()
		_ = os.Remove(dst)
		return err
	}
	if err := out.Close(); err != nil {
		_ = os.Remove(dst)
		return err
	}
	return nil
}

func moveFileContents(src, dst string, mode os.FileMode) error {
	if err := os.Rename(src, dst); err == nil {
		return nil
	}
	if err := copyFileContents(src, dst, mode); err != nil {
		return err
	}
	if err := os.Remove(src); err != nil {
		_ = os.Remove(dst)
		return err
	}
	return nil
}

func sidecarLyricsPath(audioPath string) string {
	return strings.TrimSuffix(audioPath, filepath.Ext(audioPath)) + ".lrc"
}

func (l *Library) transferTrack(id, rawDestFolder string, move bool) (model.Track, error) {
	destFolder := strings.TrimSpace(rawDestFolder)
	if destFolder != "" {
		validated, err := validateFolderName(destFolder)
		if err != nil {
			return model.Track{}, err
		}
		destFolder = validated
	}
	l.scanMu.Lock()
	defer l.scanMu.Unlock()

	l.mu.RLock()
	index, ok := l.byID[id]
	if !ok {
		l.mu.RUnlock()
		return model.Track{}, errors.New("歌曲不存在")
	}
	source := l.tracks[index]
	l.mu.RUnlock()
	if source.Type != "local" {
		return model.Track{}, errors.New("只能操作本地歌曲")
	}
	if err := ensureLocalTrackPath(l.musicDir, source.Path); err != nil {
		return model.Track{}, err
	}
	info, err := os.Stat(source.Path)
	if err != nil || info.IsDir() {
		return model.Track{}, errors.New("源歌曲文件不存在")
	}
	destDir := l.musicDir
	if destFolder != "" {
		destDir = filepath.Join(l.musicDir, destFolder)
	}
	destInfo, err := os.Stat(destDir)
	if err != nil || !destInfo.IsDir() {
		return model.Track{}, errors.New("目标文件夹歌单不存在")
	}
	if filepath.Clean(filepath.Dir(source.Path)) == filepath.Clean(destDir) && move {
		return model.Track{}, errors.New("歌曲已在该歌单中")
	}
	destPath, err := uniqueDestinationPath(destDir, filepath.Base(source.Path))
	if err != nil {
		return model.Track{}, err
	}
	sourceLyrics := sidecarLyricsPath(source.Path)
	destLyrics := sidecarLyricsPath(destPath)
	hasLyrics := false
	if lyricInfo, lyricErr := os.Stat(sourceLyrics); lyricErr == nil && !lyricInfo.IsDir() {
		hasLyrics = true
	}
	if move {
		if err := moveFileContents(source.Path, destPath, info.Mode()); err != nil {
			return model.Track{}, fmt.Errorf("移动歌曲文件失败: %w", err)
		}
		if hasLyrics {
			if err := moveFileContents(sourceLyrics, destLyrics, 0o644); err != nil {
				_ = err
			}
		}
	} else {
		if err := copyFileContents(source.Path, destPath, info.Mode()); err != nil {
			return model.Track{}, fmt.Errorf("复制歌曲文件失败: %w", err)
		}
		if hasLyrics {
			if err := copyFileContents(sourceLyrics, destLyrics, 0o644); err != nil {
				_ = err
			}
		}
	}
	rel, err := filepath.Rel(l.musicDir, destPath)
	if err != nil {
		return model.Track{}, err
	}
	newTrack := l.readTrack(destPath, rel)
	if newTrack.ID == "" {
		return model.Track{}, errors.New("无法识别目标音频文件")
	}

	oldID := source.ID
	l.mu.Lock()
	if move {
		next := make([]model.Track, 0, len(l.tracks))
		for _, track := range l.tracks {
			if track.ID == oldID {
				continue
			}
			next = append(next, track)
		}
		l.tracks = next
	}
	replaced := false
	for i := range l.tracks {
		if l.tracks[i].ID == newTrack.ID {
			l.tracks[i] = newTrack
			replaced = true
			break
		}
	}
	if !replaced {
		l.tracks = append(l.tracks, newTrack)
	}
	l.rebuildIndexesLocked()
	recent := make([]string, 0, len(l.recentIDs)+1)
	recent = append(recent, newTrack.ID)
	for _, recentID := range l.recentIDs {
		if recentID == newTrack.ID || (move && recentID == oldID) {
			continue
		}
		recent = append(recent, recentID)
	}
	if len(recent) > 50 {
		recent = recent[:50]
	}
	l.recentIDs = recent
	favoritesChanged := false
	if move {
		for i := range l.favorites {
			if l.favorites[i].Type == "local" && l.favorites[i].ID == oldID {
				l.favorites[i] = newTrack
				favoritesChanged = true
			}
		}
	}
	favorites := append([]model.Track(nil), l.favorites...)
	l.mu.Unlock()

	l.coverMu.Lock()
	delete(l.covers, oldID)
	delete(l.covers, newTrack.ID)
	l.coverMu.Unlock()
	if favoritesChanged {
		_ = l.saveFavorites(favorites)
	}
	l.notify()
	return newTrack, nil
}

// MoveTrack moves a local track into another folder playlist (or the music
// root when destFolder is empty).
func (l *Library) MoveTrack(id, destFolder string) (model.Track, error) {
	return l.transferTrack(id, destFolder, true)
}

// CopyTrack copies a local track into another folder playlist (or the music
// root when destFolder is empty).
func (l *Library) CopyTrack(id, destFolder string) (model.Track, error) {
	return l.transferTrack(id, destFolder, false)
}

// DeleteTrack removes a local audio file from disk and from the library.
func (l *Library) DeleteTrack(id string) (model.Track, error) {
	l.scanMu.Lock()
	defer l.scanMu.Unlock()
	l.mu.RLock()
	index, ok := l.byID[id]
	if !ok {
		l.mu.RUnlock()
		return model.Track{}, errors.New("歌曲不存在")
	}
	track := l.tracks[index]
	l.mu.RUnlock()
	if track.Type != "local" {
		return model.Track{}, errors.New("只能删除本地歌曲")
	}
	if err := ensureLocalTrackPath(l.musicDir, track.Path); err != nil {
		return model.Track{}, err
	}
	if err := os.Remove(track.Path); err != nil && !os.IsNotExist(err) {
		return model.Track{}, fmt.Errorf("删除歌曲文件失败: %w", err)
	}
	_ = os.Remove(sidecarLyricsPath(track.Path))
	l.mu.Lock()
	next := make([]model.Track, 0, len(l.tracks))
	for _, item := range l.tracks {
		if item.ID == id {
			continue
		}
		next = append(next, item)
	}
	l.tracks = next
	l.rebuildIndexesLocked()
	recent := l.recentIDs[:0]
	for _, recentID := range l.recentIDs {
		if recentID != id {
			recent = append(recent, recentID)
		}
	}
	l.recentIDs = recent
	favoritesChanged := false
	nextFavorites := make([]model.Track, 0, len(l.favorites))
	for _, fav := range l.favorites {
		if fav.Type == "local" && fav.ID == id {
			favoritesChanged = true
			continue
		}
		nextFavorites = append(nextFavorites, fav)
	}
	if favoritesChanged {
		l.favorites = nextFavorites
	}
	favorites := append([]model.Track(nil), l.favorites...)
	l.mu.Unlock()
	l.coverMu.Lock()
	delete(l.covers, id)
	l.coverMu.Unlock()
	if favoritesChanged {
		_ = l.saveFavorites(favorites)
	}
	l.notify()
	return track, nil
}

// EnsureFolder creates a top-level folder playlist if needed and returns it.
func (l *Library) EnsureFolder(rawName string) (model.Playlist, error) {
	name, err := validateFolderName(rawName)
	if err != nil {
		return model.Playlist{}, err
	}
	l.mu.RLock()
	_, excluded := l.excludes[name]
	l.mu.RUnlock()
	if excluded {
		return model.Playlist{}, errors.New("该名称被忽略目录规则排除，无法创建")
	}
	l.scanMu.Lock()
	defer l.scanMu.Unlock()
	if err := os.MkdirAll(l.musicDir, 0o755); err != nil {
		return model.Playlist{}, fmt.Errorf("创建音乐目录失败: %w", err)
	}
	dir := filepath.Join(l.musicDir, name)
	info, statErr := os.Stat(dir)
	if statErr == nil && !info.IsDir() {
		return model.Playlist{}, errors.New("已存在同名文件，无法创建文件夹歌单")
	}
	if os.IsNotExist(statErr) {
		if err := os.Mkdir(dir, 0o755); err != nil {
			return model.Playlist{}, fmt.Errorf("创建文件夹歌单失败: %w", err)
		}
	} else if statErr != nil && !os.IsNotExist(statErr) {
		return model.Playlist{}, statErr
	}
	id := "folder:" + shortHash(name)
	l.mu.Lock()
	l.folders = l.foldersForTracks(l.tracks)
	l.status.LastScan = time.Now()
	playlist := model.Playlist{ID: id, Name: name, Kind: "folder", Count: 0}
	for _, folder := range l.folders {
		if folder.ID == id {
			playlist = folder
			break
		}
	}
	l.mu.Unlock()
	l.notify()
	return playlist, nil
}

// EnsureDirectory creates a nested directory under the music root (for example
// "智能推荐/轻音乐") and refreshes the folder playlist list.
func (l *Library) EnsureDirectory(rawDir string) error {
	rawDir = strings.TrimSpace(strings.ReplaceAll(rawDir, `\`, "/"))
	if rawDir == "" {
		return errors.New("下载目录不能为空")
	}
	cleaned := filepath.Clean(filepath.FromSlash(rawDir))
	if cleaned == "." || cleaned == ".." || filepath.IsAbs(cleaned) || strings.HasPrefix(cleaned, ".."+string(filepath.Separator)) {
		return errors.New("下载目录不能越出音乐目录")
	}
	dir := filepath.Join(l.musicDir, cleaned)
	rel, err := filepath.Rel(l.musicDir, dir)
	if err != nil || rel == ".." || strings.HasPrefix(rel, ".."+string(filepath.Separator)) || filepath.IsAbs(rel) {
		return errors.New("下载目录不能越出音乐目录")
	}
	l.scanMu.Lock()
	defer l.scanMu.Unlock()
	if err := os.MkdirAll(l.musicDir, 0o755); err != nil {
		return fmt.Errorf("创建音乐目录失败: %w", err)
	}
	if info, statErr := os.Stat(dir); statErr == nil && !info.IsDir() {
		return errors.New("下载目录路径已被同名文件占用")
	}
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return fmt.Errorf("创建下载目录失败: %w", err)
	}
	l.mu.Lock()
	l.folders = l.foldersForTracks(l.tracks)
	l.status.LastScan = time.Now()
	l.mu.Unlock()
	l.notify()
	return nil
}

// FolderInfo describes a top-level local folder playlist and its basic stats.
type FolderInfo struct {
	ID            string    `json:"id"`
	Name          string    `json:"name"`
	TrackCount    int       `json:"track_count"`
	TotalSize     int64     `json:"total_size"`
	TotalDuration float64   `json:"total_duration"`
	CreatedAt     time.Time `json:"created_at"`
}

// Folders returns metadata for all top-level folder playlists.
func (l *Library) Folders() ([]FolderInfo, error) {
	l.mu.RLock()
	folders := append([]model.Playlist(nil), l.folders...)
	tracks := append([]model.Track(nil), l.tracks...)
	l.mu.RUnlock()
	out := make([]FolderInfo, 0, len(folders))
	for _, folder := range folders {
		if folder.Kind != "folder" || folder.ID == "uncategorized" {
			continue
		}
		dir := filepath.Join(l.musicDir, folder.Name)
		info, err := os.Stat(dir)
		if err != nil || !info.IsDir() {
			continue
		}
		item := FolderInfo{ID: folder.ID, Name: folder.Name, CreatedAt: info.ModTime()}
		for _, track := range tracks {
			if track.PlaylistID != folder.ID || track.Type != "local" {
				continue
			}
			item.TrackCount++
			item.TotalDuration += track.Duration
			if stat, statErr := os.Stat(track.Path); statErr == nil && !stat.IsDir() {
				item.TotalSize += stat.Size()
			}
		}
		out = append(out, item)
	}
	return out, nil
}

// RenameFolder renames a top-level folder playlist and updates every affected
// track, playlist assignment, favourite and recent entry.
func (l *Library) RenameFolder(playlistID, rawNewName string) (model.Playlist, error) {
	if playlistID == "uncategorized" {
		return model.Playlist{}, errors.New("不能重命名未分类歌单")
	}
	oldName, err := l.folderNameForPlaylist(playlistID, false)
	if err != nil {
		return model.Playlist{}, err
	}
	newName, err := validateFolderName(rawNewName)
	if err != nil {
		return model.Playlist{}, err
	}
	if oldName == newName {
		return model.Playlist{}, errors.New("新名称与原名称相同")
	}
	l.mu.RLock()
	_, excluded := l.excludes[newName]
	l.mu.RUnlock()
	if excluded {
		return model.Playlist{}, errors.New("该名称被忽略目录规则排除，无法使用")
	}
	l.scanMu.Lock()
	defer l.scanMu.Unlock()
	oldDir := filepath.Join(l.musicDir, oldName)
	newDir := filepath.Join(l.musicDir, newName)
	if info, statErr := os.Stat(oldDir); statErr != nil || !info.IsDir() {
		return model.Playlist{}, errors.New("原文件夹歌单不存在")
	}
	if _, statErr := os.Stat(newDir); statErr == nil {
		return model.Playlist{}, errors.New("目标名称已存在")
	} else if !os.IsNotExist(statErr) {
		return model.Playlist{}, statErr
	}
	if err := os.Rename(oldDir, newDir); err != nil {
		return model.Playlist{}, fmt.Errorf("重命名文件夹失败: %w", err)
	}

	l.mu.RLock()
	affected := make([]model.Track, 0)
	for _, track := range l.tracks {
		if track.Type == "local" && track.PlaylistID == playlistID {
			affected = append(affected, track)
		}
	}
	l.mu.RUnlock()
	replacements := make(map[string]model.Track, len(affected))
	for _, track := range affected {
		inside, relErr := filepath.Rel(oldDir, track.Path)
		if relErr != nil || strings.HasPrefix(inside, "..") {
			continue
		}
		newPath := filepath.Join(newDir, inside)
		relNew, relErr := filepath.Rel(l.musicDir, newPath)
		if relErr != nil {
			continue
		}
		newTrack := l.readTrack(newPath, relNew)
		if newTrack.ID != "" {
			replacements[track.ID] = newTrack
		}
	}

	l.mu.Lock()
	nextTracks := make([]model.Track, 0, len(l.tracks))
	for _, track := range l.tracks {
		if replacement, ok := replacements[track.ID]; ok {
			nextTracks = append(nextTracks, replacement)
		} else {
			nextTracks = append(nextTracks, track)
		}
	}
	l.tracks = nextTracks
	l.rebuildIndexesLocked()
	recent := make([]string, 0, len(l.recentIDs))
	for _, id := range l.recentIDs {
		if replacement, ok := replacements[id]; ok {
			recent = append(recent, replacement.ID)
		} else {
			recent = append(recent, id)
		}
	}
	l.recentIDs = recent
	favoritesChanged := false
	for i := range l.favorites {
		if l.favorites[i].Type != "local" {
			continue
		}
		if replacement, ok := replacements[l.favorites[i].ID]; ok {
			l.favorites[i] = replacement
			favoritesChanged = true
		}
	}
	favorites := append([]model.Track(nil), l.favorites...)
	newID := "folder:" + shortHash(newName)
	playlist := model.Playlist{ID: newID, Name: newName, Kind: "folder", Count: 0}
	for _, folder := range l.folders {
		if folder.ID == newID {
			playlist = folder
			break
		}
	}
	l.mu.Unlock()

	l.coverMu.Lock()
	for oldID := range replacements {
		delete(l.covers, oldID)
	}
	l.coverMu.Unlock()
	if favoritesChanged {
		_ = l.saveFavorites(favorites)
	}
	l.notify()
	return playlist, nil
}
