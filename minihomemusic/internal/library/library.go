package library

import (
	"context"
	"crypto/sha1"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"net/url"
	"os"
	"path"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/dhowden/tag"

	"minihomemusic/internal/model"
)

var (
	ErrScanInProgress = errors.New("音乐库正在扫描中")
	ErrNoCover        = errors.New("没有封面")
	ErrNotFound       = errors.New("歌曲不存在")
)

var supportedAudioExt = map[string]struct{}{
	".mp3":  {},
	".flac": {},
	".m4a":  {},
	".mp4":  {},
	".m4b":  {},
	".aac":  {},
	".wav":  {},
	".ogg":  {},
	".oga":  {},
	".opus": {},
}

var trackNumberPrefix = regexp.MustCompile(`^\s*\d{1,3}\s*[.\-_、)\]]\s*`)

// Status reports the current scan state.
type Status struct {
	Scanning bool      `json:"scanning"`
	Tracks   int       `json:"tracks"`
	LastScan time.Time `json:"last_scan"`
	Error    string    `json:"error,omitempty"`
}

type coverEntry struct {
	data []byte
	mime string
}

// Library owns the scanned local music snapshot and persistent favourites.
type Library struct {
	mu            sync.RWMutex
	scanMu        sync.Mutex
	favMu         sync.Mutex
	coverMu       sync.Mutex
	musicDir      string
	favoritesPath string
	excludes      map[string]struct{}

	tracks     []model.Track
	byID       map[string]int
	folders    []model.Playlist
	recentIDs  []string
	favorites  []model.Track
	status     Status
	onChange   func()
	covers     map[string]coverEntry
	scanCancel context.CancelFunc
}

// New builds a library for musicDir. favoritesPath may be empty to disable
// favourites persistence.
func New(musicDir, favoritesPath string, excludes []string) *Library {
	abs, err := filepath.Abs(musicDir)
	if err == nil {
		musicDir = abs
	}
	l := &Library{
		musicDir:      musicDir,
		favoritesPath: favoritesPath,
		excludes:      make(map[string]struct{}),
		byID:          make(map[string]int),
		covers:        make(map[string]coverEntry),
	}
	for _, name := range excludes {
		name = strings.TrimSpace(name)
		if name != "" {
			l.excludes[name] = struct{}{}
		}
	}
	l.loadFavorites()
	return l
}

func (l *Library) SetOnChange(fn func()) {
	l.mu.Lock()
	l.onChange = fn
	l.mu.Unlock()
}

func (l *Library) notify() {
	l.mu.RLock()
	cb := l.onChange
	l.mu.RUnlock()
	if cb != nil {
		cb()
	}
}

func (l *Library) MusicDir() string { return l.musicDir }

func (l *Library) Status() Status {
	l.mu.RLock()
	defer l.mu.RUnlock()
	return l.status
}

type scanJob struct {
	abs string
	rel string
	mod time.Time
}

type scanResult struct {
	track model.Track
	mod   time.Time
	err   error
}

// Scan walks the music directory and atomically replaces the in-memory index.
func (l *Library) Scan(ctx context.Context) error {
	if !l.scanMu.TryLock() {
		return ErrScanInProgress
	}
	defer l.scanMu.Unlock()

	if err := os.MkdirAll(l.musicDir, 0o755); err != nil {
		l.setStatus(Status{Scanning: false, Error: fmt.Sprintf("创建音乐目录失败: %v", err)})
		l.notify()
		return err
	}

	l.mu.Lock()
	l.status.Scanning = true
	l.status.Error = ""
	l.mu.Unlock()
	l.notify()

	jobs := make(chan scanJob)
	results := make(chan scanResult, 64)
	workerCtx, cancel := context.WithCancel(ctx)
	defer cancel()

	var wg sync.WaitGroup
	workers := 4
	for i := 0; i < workers; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for job := range jobs {
				select {
				case <-workerCtx.Done():
					return
				default:
				}
				track := l.readTrack(job.abs, job.rel)
				results <- scanResult{track: track, mod: job.mod}
			}
		}()
	}
	go func() {
		wg.Wait()
		close(results)
	}()

	var collected []scanResult
	var feedErr error
	go func() {
		defer close(jobs)
		feedErr = filepath.WalkDir(l.musicDir, func(p string, d fs.DirEntry, err error) error {
			if err != nil {
				if p == l.musicDir {
					return err
				}
				return nil
			}
			if ctx.Err() != nil {
				return ctx.Err()
			}
			name := d.Name()
			if d.IsDir() {
				if p == l.musicDir {
					return nil
				}
				if strings.HasPrefix(name, ".") {
					return filepath.SkipDir
				}
				if _, skip := l.excludes[name]; skip {
					return filepath.SkipDir
				}
				return nil
			}
			if strings.HasPrefix(name, ".") || d.Type()&os.ModeSymlink != 0 {
				return nil
			}
			if _, ok := supportedAudioExt[strings.ToLower(filepath.Ext(name))]; !ok {
				return nil
			}
			info, infoErr := d.Info()
			if infoErr != nil {
				return nil
			}
			rel, relErr := filepath.Rel(l.musicDir, p)
			if relErr != nil {
				return nil
			}
			select {
			case jobs <- scanJob{abs: p, rel: rel, mod: info.ModTime()}:
			case <-ctx.Done():
				return ctx.Err()
			}
			return nil
		})
		if feedErr != nil {
			cancel()
		}
	}()

	for res := range results {
		if res.track.ID != "" {
			collected = append(collected, res)
		}
	}

	if ctx.Err() != nil {
		l.mu.Lock()
		l.status.Scanning = false
		l.status.Error = "扫描已取消"
		l.mu.Unlock()
		l.notify()
		return ctx.Err()
	}
	if feedErr != nil {
		l.mu.Lock()
		l.status.Scanning = false
		l.status.Error = feedErr.Error()
		l.mu.Unlock()
		l.notify()
		return feedErr
	}

	tracks := make([]model.Track, 0, len(collected))
	modTimes := make(map[string]time.Time, len(collected))
	for _, res := range collected {
		tracks = append(tracks, res.track)
		modTimes[res.track.ID] = res.mod
	}
	sort.Slice(tracks, func(i, j int) bool {
		return trackLess(tracks[i], tracks[j])
	})

	byID := make(map[string]int, len(tracks))
	for i := range tracks {
		byID[tracks[i].ID] = i
	}

	folders := l.foldersForTracks(tracks)

	recent := make([]string, 0, len(tracks))
	for i := range tracks {
		recent = append(recent, tracks[i].ID)
	}
	sort.Slice(recent, func(i, j int) bool {
		return modTimes[recent[i]].After(modTimes[recent[j]])
	})
	if len(recent) > 50 {
		recent = recent[:50]
	}

	l.mu.Lock()
	oldFavorites := l.favorites
	l.tracks = tracks
	l.byID = byID
	l.folders = folders
	l.recentIDs = recent
	// Refresh local favourites against the new snapshot and drop stale files.
	nextFavorites := make([]model.Track, 0, len(oldFavorites))
	dirtyFavorites := false
	for _, fav := range oldFavorites {
		if fav.Type == "local" {
			if idx, ok := byID[fav.ID]; ok {
				nextFavorites = append(nextFavorites, tracks[idx])
			} else {
				dirtyFavorites = true
			}
		} else {
			nextFavorites = append(nextFavorites, fav)
		}
	}
	l.favorites = nextFavorites
	l.status = Status{Scanning: false, Tracks: len(tracks), LastScan: time.Now()}
	savedFavs := append([]model.Track(nil), nextFavorites...)
	l.mu.Unlock()

	l.coverMu.Lock()
	l.covers = make(map[string]coverEntry)
	l.coverMu.Unlock()

	if dirtyFavorites {
		_ = l.saveFavorites(savedFavs)
	}
	l.notify()
	return nil
}

func (l *Library) setStatus(status Status) {
	l.mu.Lock()
	l.status = status
	l.mu.Unlock()
}

func (l *Library) readTrack(abs, rel string) model.Track {
	relSlash := filepath.ToSlash(rel)
	ext := strings.ToLower(filepath.Ext(abs))
	base := filepath.Base(abs)
	title := strings.TrimSuffix(base, filepath.Ext(base))
	title = strings.TrimSpace(trackNumberPrefix.ReplaceAllString(title, ""))
	if title == "" {
		title = strings.TrimSuffix(base, filepath.Ext(base))
	}
	artist, album := "", ""
	if left, right, ok := strings.Cut(title, " - "); ok && strings.TrimSpace(left) != "" && strings.TrimSpace(right) != "" {
		artist = strings.TrimSpace(left)
		title = strings.TrimSpace(right)
	} else if idx := strings.LastIndex(title, "-"); idx > 0 && idx < len(title)-1 {
		// Auto-downloaded files use "歌名-歌手"; existing local files such as
		// "卡农-Pachelbel.mp3" follow the same title-artist convention.
		left := strings.TrimSpace(title[:idx])
		right := strings.TrimSpace(title[idx+1:])
		if left != "" && right != "" {
			title = left
			artist = right
		}
	}

	f, err := os.Open(abs)
	duration := 0.0
	if err == nil {
		if meta, tagErr := tag.ReadFrom(f); tagErr == nil && meta != nil {
			if value := strings.TrimSpace(meta.Title()); value != "" {
				title = value
			}
			if value := strings.TrimSpace(meta.Artist()); value != "" {
				artist = value
			} else if value := strings.TrimSpace(meta.AlbumArtist()); value != "" {
				artist = value
			}
			if value := strings.TrimSpace(meta.Album()); value != "" {
				album = value
			}
		}
		_, _ = f.Seek(0, 0)
		duration = durationForFile(f, ext)
		_ = f.Close()
	}
	if title == "" {
		title = base
	}

	dir := path.Dir(relSlash)
	playlistID, playlistName := "uncategorized", "未分类"
	if dir != "." && dir != "" {
		top := strings.Split(dir, "/")[0]
		if top != "" {
			playlistID = "folder:" + shortHash(top)
			playlistName = top
		}
	}

	id := "local:" + shortHash(relSlash)
	return model.Track{
		ID:           id,
		Type:         "local",
		Title:        title,
		Artist:       artist,
		Album:        album,
		Duration:     duration,
		Cover:        "/api/library/cover?id=" + url.QueryEscape(id),
		StreamURL:    "/api/stream/local?id=" + url.QueryEscape(id),
		PlaylistID:   playlistID,
		PlaylistName: playlistName,
		Filename:     base,
		Path:         abs,
	}
}

func shortHash(value string) string {
	sum := sha1.Sum([]byte(value))
	return hex.EncodeToString(sum[:8])
}

func trackLess(a, b model.Track) bool {
	pa, pb := strings.ToLower(a.PlaylistName), strings.ToLower(b.PlaylistName)
	if pa != pb {
		return pa < pb
	}
	ta, tb := strings.ToLower(a.Title), strings.ToLower(b.Title)
	if ta != tb {
		return ta < tb
	}
	return strings.ToLower(a.Filename) < strings.ToLower(b.Filename)
}

func buildFolders(tracks []model.Track) []model.Playlist {
	folderCounts := make(map[string]int)
	folderNames := make(map[string]string)
	for _, track := range tracks {
		if track.PlaylistID != "" {
			folderCounts[track.PlaylistID]++
			folderNames[track.PlaylistID] = track.PlaylistName
		}
	}
	folders := make([]model.Playlist, 0, len(folderCounts))
	for id, count := range folderCounts {
		folders = append(folders, model.Playlist{ID: id, Name: folderNames[id], Kind: "folder", Count: count})
	}
	sortFolderPlaylists(folders)
	return folders
}

func sortFolderPlaylists(folders []model.Playlist) {
	sort.Slice(folders, func(i, j int) bool {
		if (folders[i].Kind == "folder") && folders[i].ID == "uncategorized" {
			return false
		}
		if folders[j].ID == "uncategorized" {
			return true
		}
		return folders[i].Name < folders[j].Name
	})
}

// foldersForTracks combines folder playlists inferred from tracks with empty
// top-level directories under the music root, so newly created empty folders
// remain visible and can receive moved/copied songs.
func (l *Library) foldersForTracks(tracks []model.Track) []model.Playlist {
	folders := buildFolders(tracks)
	existing := make(map[string]struct{}, len(folders))
	for _, folder := range folders {
		existing[folder.ID] = struct{}{}
	}
	entries, err := os.ReadDir(l.musicDir)
	if err == nil {
		for _, entry := range entries {
			if !entry.IsDir() {
				continue
			}
			name := entry.Name()
			if strings.HasPrefix(name, ".") || entry.Type()&os.ModeSymlink != 0 {
				continue
			}
			if _, skip := l.excludes[name]; skip {
				continue
			}
			id := "folder:" + shortHash(name)
			if _, ok := existing[id]; ok {
				continue
			}
			existing[id] = struct{}{}
			folders = append(folders, model.Playlist{ID: id, Name: name, Kind: "folder", Count: 0})
		}
	}
	sortFolderPlaylists(folders)
	return folders
}

// Playlists returns system playlists followed by folder playlists.
func (l *Library) Playlists() []model.Playlist {
	l.mu.RLock()
	defer l.mu.RUnlock()
	playlists := []model.Playlist{
		{ID: "all", Name: "全部歌曲", Kind: "system", Count: len(l.tracks)},
		{ID: "favorites", Name: "我的收藏", Kind: "favorites", Count: len(l.favorites)},
		{ID: "recent", Name: "最近添加", Kind: "system", Count: len(l.recentIDs)},
	}
	playlists = append(playlists, l.folders...)
	return playlists
}

// Tracks returns a copy of the tracks in a playlist, optionally filtered by a
// case-insensitive multi-term query.
func (l *Library) Tracks(playlistID, query string) ([]model.Track, int) {
	l.mu.RLock()
	defer l.mu.RUnlock()
	var source []model.Track
	switch playlistID {
	case "", "all":
		source = l.tracks
	case "favorites":
		source = l.favorites
	case "recent":
		source = make([]model.Track, 0, len(l.recentIDs))
		for _, id := range l.recentIDs {
			if idx, ok := l.byID[id]; ok {
				source = append(source, l.tracks[idx])
			}
		}
	default:
		source = make([]model.Track, 0)
		for _, track := range l.tracks {
			if track.PlaylistID == playlistID {
				source = append(source, track)
			}
		}
	}

	tokens := strings.Fields(strings.ToLower(strings.TrimSpace(query)))
	out := make([]model.Track, 0, len(source))
	for _, track := range source {
		if len(tokens) > 0 {
			haystack := strings.ToLower(strings.Join([]string{track.Title, track.Artist, track.Album, track.Filename, track.PlaylistName}, "\n"))
			matched := true
			for _, token := range tokens {
				if !strings.Contains(haystack, token) {
					matched = false
					break
				}
			}
			if !matched {
				continue
			}
		}
		out = append(out, track)
	}
	return out, len(out)
}

// Track returns a canonical copy of a local track.
func (l *Library) Track(id string) (model.Track, bool) {
	l.mu.RLock()
	defer l.mu.RUnlock()
	idx, ok := l.byID[id]
	if !ok {
		return model.Track{}, false
	}
	return l.tracks[idx], true
}

// FilePath returns the absolute path for a local track id.
func (l *Library) FilePath(id string) (string, bool) {
	track, ok := l.Track(id)
	if !ok {
		return "", false
	}
	return track.Path, true
}

// RefreshFile indexes a single audio file under the music directory without
// rescanning the whole library. It is used after automatic downloads so the
// new track is immediately playable and visible in the folder playlists.
func (l *Library) RefreshFile(absPath string) (model.Track, error) {
	abs, err := filepath.Abs(absPath)
	if err != nil {
		return model.Track{}, err
	}
	rel, err := filepath.Rel(l.musicDir, abs)
	if err != nil {
		return model.Track{}, err
	}
	if rel == ".." || strings.HasPrefix(rel, ".."+string(filepath.Separator)) {
		return model.Track{}, fmt.Errorf("文件不在音乐目录内: %s", abs)
	}
	info, err := os.Stat(abs)
	if err != nil {
		return model.Track{}, err
	}
	if info.IsDir() {
		return model.Track{}, fmt.Errorf("不是音频文件: %s", abs)
	}
	if _, ok := supportedAudioExt[strings.ToLower(filepath.Ext(abs))]; !ok {
		return model.Track{}, fmt.Errorf("不支持的音频格式: %s", filepath.Ext(abs))
	}

	track := l.readTrack(abs, rel)
	if track.ID == "" {
		return model.Track{}, errors.New("无法识别音频文件")
	}

	l.scanMu.Lock()
	defer l.scanMu.Unlock()
	l.mu.Lock()
	replaced := false
	for i := range l.tracks {
		if l.tracks[i].ID == track.ID {
			l.tracks[i] = track
			replaced = true
			break
		}
	}
	if !replaced {
		l.tracks = append(l.tracks, track)
	}
	sort.Slice(l.tracks, func(i, j int) bool {
		return trackLess(l.tracks[i], l.tracks[j])
	})
	byID := make(map[string]int, len(l.tracks))
	for i := range l.tracks {
		byID[l.tracks[i].ID] = i
	}
	l.byID = byID
	l.folders = l.foldersForTracks(l.tracks)
	recent := make([]string, 0, len(l.recentIDs)+1)
	recent = append(recent, track.ID)
	for _, id := range l.recentIDs {
		if id == track.ID {
			continue
		}
		recent = append(recent, id)
	}
	if len(recent) > 50 {
		recent = recent[:50]
	}
	l.recentIDs = recent
	l.status.Tracks = len(l.tracks)
	l.status.LastScan = time.Now()

	favoritesChanged := false
	for i := range l.favorites {
		if l.favorites[i].Type == "local" && l.favorites[i].ID == track.ID {
			l.favorites[i] = track
			favoritesChanged = true
		}
	}
	favorites := append([]model.Track(nil), l.favorites...)
	l.mu.Unlock()

	l.coverMu.Lock()
	delete(l.covers, track.ID)
	l.coverMu.Unlock()
	if favoritesChanged {
		_ = l.saveFavorites(favorites)
	}
	l.notify()
	return track, nil
}

func sidecarCoverCandidates(audioPath string) []string {
	base := strings.TrimSuffix(audioPath, filepath.Ext(audioPath))
	return []string{base + ".jpg", base + ".jpeg", base + ".png", base + ".webp"}
}

func coverMimeForPath(path string) string {
	switch strings.ToLower(filepath.Ext(path)) {
	case ".png":
		return "image/png"
	case ".webp":
		return "image/webp"
	default:
		return "image/jpeg"
	}
}

// SaveCover stores a per-track sidecar cover image and refreshes the track
// cover URL so clients reload the new image immediately.
func (l *Library) SaveCover(id string, data []byte, mime string) (model.Track, error) {
	track, ok := l.Track(id)
	if !ok {
		return model.Track{}, ErrNotFound
	}
	if track.Type != "local" || strings.TrimSpace(track.Path) == "" {
		return model.Track{}, errors.New("仅支持本地歌曲修改封面")
	}
	if len(data) == 0 {
		return model.Track{}, errors.New("封面内容为空")
	}
	if len(data) > 12<<20 {
		return model.Track{}, errors.New("封面文件过大（最大 12 MB）")
	}
	mime = strings.ToLower(strings.TrimSpace(strings.Split(mime, ";")[0]))
	var ext string
	switch mime {
	case "image/jpeg", "image/jpg":
		mime, ext = "image/jpeg", ".jpg"
	case "image/png":
		ext = ".png"
	case "image/webp":
		ext = ".webp"
	default:
		return model.Track{}, errors.New("不支持的封面图片格式")
	}
	base := strings.TrimSuffix(track.Path, filepath.Ext(track.Path))
	target := base + ext
	tmp, err := os.CreateTemp(filepath.Dir(track.Path), ".mhm-cover-*.part")
	if err != nil {
		return model.Track{}, fmt.Errorf("写入封面失败: %w", err)
	}
	tmpPath := tmp.Name()
	if _, err := tmp.Write(data); err != nil {
		_ = tmp.Close()
		_ = os.Remove(tmpPath)
		return model.Track{}, fmt.Errorf("写入封面失败: %w", err)
	}
	_ = tmp.Sync()
	_ = tmp.Close()
	if err := os.Rename(tmpPath, target); err != nil {
		_ = os.Remove(tmpPath)
		return model.Track{}, fmt.Errorf("保存封面失败: %w", err)
	}
	_ = os.Chmod(target, 0o644)
	for _, sidecar := range sidecarCoverCandidates(track.Path) {
		if sidecar != target {
			_ = os.Remove(sidecar)
		}
	}
	coverURL := "/api/library/cover?id=" + url.QueryEscape(id) + "&v=" + strconv.FormatInt(time.Now().UnixNano(), 10)
	l.coverMu.Lock()
	delete(l.covers, id)
	l.covers[id] = coverEntry{data: append([]byte(nil), data...), mime: mime}
	l.coverMu.Unlock()
	track.Cover = coverURL
	l.mu.Lock()
	if idx, ok := l.byID[id]; ok {
		l.tracks[idx].Cover = coverURL
	}
	for i := range l.favorites {
		if l.favorites[i].Type == "local" && l.favorites[i].ID == id {
			l.favorites[i].Cover = coverURL
		}
	}
	l.mu.Unlock()
	l.notify()
	return track, nil
}

// SaveLyrics writes a sidecar .lrc file for a local track.
func (l *Library) SaveLyrics(id, content string) error {
	track, ok := l.Track(id)
	if !ok {
		return ErrNotFound
	}
	if track.Type != "local" || strings.TrimSpace(track.Path) == "" {
		return errors.New("仅支持本地歌曲保存歌词")
	}
	content = strings.TrimSpace(content)
	if content == "" {
		return errors.New("歌词内容为空")
	}
	sidecar := strings.TrimSuffix(track.Path, filepath.Ext(track.Path)) + ".lrc"
	tmp, err := os.CreateTemp(filepath.Dir(track.Path), ".mhm-lyrics-*.part")
	if err != nil {
		return fmt.Errorf("写入歌词失败: %w", err)
	}
	tmpPath := tmp.Name()
	if _, err := tmp.WriteString(content); err != nil {
		_ = tmp.Close()
		_ = os.Remove(tmpPath)
		return fmt.Errorf("写入歌词失败: %w", err)
	}
	_ = tmp.Sync()
	_ = tmp.Close()
	if err := os.Rename(tmpPath, sidecar); err != nil {
		_ = os.Remove(tmpPath)
		return fmt.Errorf("保存歌词失败: %w", err)
	}
	_ = os.Chmod(sidecar, 0o644)
	l.notify()
	return nil
}

// Cover reads and caches embedded cover art.
func (l *Library) Cover(id string) ([]byte, string, error) {
	l.coverMu.Lock()
	if entry, ok := l.covers[id]; ok {
		l.coverMu.Unlock()
		return entry.data, entry.mime, nil
	}
	l.coverMu.Unlock()

	filePath, ok := l.FilePath(id)
	if !ok {
		return nil, "", ErrNotFound
	}
	for _, sidecar := range sidecarCoverCandidates(filePath) {
		data, err := os.ReadFile(sidecar)
		if err != nil || len(data) == 0 || len(data) > 12<<20 {
			continue
		}
		mime := coverMimeForPath(sidecar)
		copyData := append([]byte(nil), data...)
		l.coverMu.Lock()
		l.covers[id] = coverEntry{data: copyData, mime: mime}
		l.coverMu.Unlock()
		return copyData, mime, nil
	}
	f, err := os.Open(filePath)
	if err != nil {
		return nil, "", ErrNoCover
	}
	defer f.Close()
	meta, err := tag.ReadFrom(f)
	if err != nil || meta == nil {
		return nil, "", ErrNoCover
	}
	pic := meta.Picture()
	if pic == nil || len(pic.Data) == 0 || len(pic.Data) > 12<<20 {
		return nil, "", ErrNoCover
	}
	mime := pic.MIMEType
	if mime == "" {
		switch strings.ToLower(pic.Ext) {
		case "png":
			mime = "image/png"
		case "webp":
			mime = "image/webp"
		default:
			mime = "image/jpeg"
		}
	}
	data := append([]byte(nil), pic.Data...)
	l.coverMu.Lock()
	l.covers[id] = coverEntry{data: data, mime: mime}
	l.coverMu.Unlock()
	return data, mime, nil
}

// Lyrics returns sidecar .lrc content first and embedded lyrics as fallback.
func (l *Library) Lyrics(id string) (string, error) {
	filePath, ok := l.FilePath(id)
	if !ok {
		return "", ErrNotFound
	}
	sidecar := strings.TrimSuffix(filePath, filepath.Ext(filePath)) + ".lrc"
	if data, err := os.ReadFile(sidecar); err == nil && strings.TrimSpace(string(data)) != "" {
		return strings.TrimSpace(string(data)), nil
	}
	f, err := os.Open(filePath)
	if err != nil {
		return "", nil
	}
	defer f.Close()
	meta, err := tag.ReadFrom(f)
	if err != nil || meta == nil {
		return "", nil
	}
	return strings.TrimSpace(meta.Lyrics()), nil
}

// Favorites returns a copy of the favourite tracks in saved order.
func (l *Library) Favorites() []model.Track {
	l.mu.RLock()
	defer l.mu.RUnlock()
	return append([]model.Track(nil), l.favorites...)
}

// SetFavorite adds or removes a track from favourites and persists the list.
func (l *Library) SetFavorite(track model.Track, favorite bool) ([]model.Track, error) {
	if strings.TrimSpace(track.ID) == "" {
		return nil, errors.New("缺少歌曲 ID")
	}
	l.favMu.Lock()
	defer l.favMu.Unlock()

	l.mu.RLock()
	current := append([]model.Track(nil), l.favorites...)
	canonical, isLocal := l.Track(track.ID)
	l.mu.RUnlock()

	if isLocal {
		track = canonical
	}
	exists := -1
	for i := range current {
		if current[i].ID == track.ID {
			exists = i
			break
		}
	}
	if favorite && exists < 0 {
		current = append(current, track)
	} else if favorite && exists >= 0 {
		current[exists] = track
	} else if !favorite && exists >= 0 {
		current = append(current[:exists], current[exists+1:]...)
	} else {
		return append([]model.Track(nil), current...), nil
	}

	if err := l.saveFavorites(current); err != nil {
		return nil, err
	}
	l.mu.Lock()
	l.favorites = current
	l.mu.Unlock()
	l.notify()
	return append([]model.Track(nil), current...), nil
}

func (l *Library) loadFavorites() {
	if l.favoritesPath == "" {
		return
	}
	data, err := os.ReadFile(l.favoritesPath)
	if err != nil {
		return
	}
	var favorites []model.Track
	if err := json.Unmarshal(data, &favorites); err != nil {
		return
	}
	seen := make(map[string]struct{}, len(favorites))
	clean := make([]model.Track, 0, len(favorites))
	for _, fav := range favorites {
		if fav.ID == "" || fav.Type == "" {
			continue
		}
		if _, ok := seen[fav.ID]; ok {
			continue
		}
		seen[fav.ID] = struct{}{}
		if fav.Type == "online" {
			if fav.Source == "" {
				fav.Source = "netease"
			}
			fav.StreamURL = "/api/stream/online?source=" + url.QueryEscape(fav.Source) + "&id=" + url.QueryEscape(fav.RemoteID)
		}
		clean = append(clean, fav)
	}
	l.favorites = clean
}

func (l *Library) saveFavorites(favorites []model.Track) error {
	if l.favoritesPath == "" {
		return nil
	}
	if err := os.MkdirAll(filepath.Dir(l.favoritesPath), 0o755); err != nil {
		return err
	}
	data, err := json.MarshalIndent(favorites, "", "  ")
	if err != nil {
		return err
	}
	data = append(data, '\n')
	tmp, err := os.CreateTemp(filepath.Dir(l.favoritesPath), ".favorites-*.tmp")
	if err != nil {
		return err
	}
	name := tmp.Name()
	defer func() {
		_ = tmp.Close()
		_ = os.Remove(name)
	}()
	if err := tmp.Chmod(0o600); err != nil {
		return err
	}
	if _, err := tmp.Write(data); err != nil {
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	return os.Rename(name, l.favoritesPath)
}
