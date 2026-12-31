package online

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"

	"minihomemusic/internal/model"
)

const (
	SourceNetease = "netease"
	userAgent     = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Safari/537.36"

	// DefaultSearchPageSize is the default number of results per search page.
	DefaultSearchPageSize = 24
	// MaxSearchPageSize bounds one upstream search request.
	MaxSearchPageSize = 50
)

const maxDownloadBytes = 256 << 20

var (
	ErrUnplayable = errors.New("该歌曲暂无可用在线音源，可能受版权限制")
	numericID     = regexp.MustCompile(`^[0-9]+$`)
)

type cachedURL struct {
	url     string
	expires time.Time
}

// Service provides built-in online search and streaming. Currently NetEase is
// used as the dependency-free search + preview/full-stream source.
type Service struct {
	client    *http.Client
	searchURL string
	detailURL string
	outerURL  string

	mu    sync.RWMutex
	cache map[string]cachedURL
	now   func() time.Time
}

func New(proxy string) (*Service, error) {
	transport := &http.Transport{
		Proxy:                 http.ProxyFromEnvironment,
		MaxIdleConns:          32,
		MaxIdleConnsPerHost:   8,
		IdleConnTimeout:       90 * time.Second,
		TLSHandshakeTimeout:   10 * time.Second,
		ResponseHeaderTimeout: 15 * time.Second,
		ExpectContinueTimeout: time.Second,
		ForceAttemptHTTP2:     true,
	}
	if strings.TrimSpace(proxy) != "" {
		u, err := url.Parse(strings.TrimSpace(proxy))
		if err != nil || u.Scheme == "" || u.Host == "" {
			return nil, errors.New("代理地址格式无效（示例：http://127.0.0.1:7890）")
		}
		transport.Proxy = http.ProxyURL(u)
	}
	return &Service{
		client:    &http.Client{Transport: transport},
		searchURL: defaultNeteaseSearchURL,
		detailURL: defaultNeteaseDetailURL,
		outerURL:  "https://music.163.com/song/media/outer/url",
		cache:     make(map[string]cachedURL),
		now:       time.Now,
	}, nil
}

type searchResponse struct {
	Code   int `json:"code"`
	Result struct {
		SongCount int `json:"songCount"`
		Songs     []struct {
			ID      int64  `json:"id"`
			Name    string `json:"name"`
			Fee     int    `json:"fee"`
			Artists []struct {
				Name   string `json:"name"`
				PicURL string `json:"img1v1Url"`
			} `json:"artists"`
			Album struct {
				Name   string `json:"name"`
				PicURL string `json:"picUrl"`
			} `json:"album"`
			Duration int64 `json:"duration"`
		} `json:"songs"`
	} `json:"result"`
}

// Search queries the built-in online catalogue and returns normalised tracks.
func (s *Service) Search(ctx context.Context, query string, limit int) ([]model.Track, error) {
	tracks, _, err := s.SearchPage(ctx, query, 0, limit)
	return tracks, err
}

// SearchPage queries one offset/limit page of the built-in catalogue and
// returns the normalised tracks together with the upstream total count.
func (s *Service) SearchPage(ctx context.Context, query string, offset, limit int) ([]model.Track, int, error) {
	query = strings.TrimSpace(query)
	if query == "" {
		return []model.Track{}, 0, nil
	}
	if offset < 0 {
		offset = 0
	}
	if limit <= 0 {
		limit = DefaultSearchPageSize
	}
	if limit > MaxSearchPageSize {
		limit = MaxSearchPageSize
	}
	ctx, cancel := context.WithTimeout(ctx, 12*time.Second)
	defer cancel()

	params := url.Values{}
	params.Set("s", query)
	params.Set("type", "1")
	params.Set("offset", strconv.Itoa(offset))
	params.Set("limit", strconv.Itoa(limit))
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, s.searchURL+"?"+params.Encode(), nil)
	if err != nil {
		return nil, 0, err
	}
	s.setBrowserHeaders(req, false)
	resp, err := s.client.Do(req)
	if err != nil {
		return nil, 0, fmt.Errorf("在线搜索请求失败: %w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, 0, fmt.Errorf("在线搜索返回 HTTP %d", resp.StatusCode)
	}
	body, err := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	if err != nil {
		return nil, 0, fmt.Errorf("读取在线搜索结果失败: %w", err)
	}
	var parsed searchResponse
	if err := json.Unmarshal(body, &parsed); err != nil {
		return nil, 0, fmt.Errorf("解析在线搜索结果失败: %w", err)
	}
	if parsed.Code != 0 && parsed.Code != 200 {
		return nil, 0, fmt.Errorf("在线搜索服务返回错误码 %d", parsed.Code)
	}
	total := parsed.Result.SongCount
	if total < 0 {
		total = 0
	}

	out := make([]model.Track, 0, len(parsed.Result.Songs))
	seen := make(map[string]struct{}, len(parsed.Result.Songs))
	for _, song := range parsed.Result.Songs {
		if song.ID <= 0 || strings.TrimSpace(song.Name) == "" {
			continue
		}
		remoteID := strconv.FormatInt(song.ID, 10)
		if _, ok := seen[remoteID]; ok {
			continue
		}
		seen[remoteID] = struct{}{}
		artists := make([]string, 0, len(song.Artists))
		for _, artist := range song.Artists {
			if name := strings.TrimSpace(artist.Name); name != "" {
				artists = append(artists, name)
			}
		}
		cover := strings.TrimSpace(song.Album.PicURL)
		if cover == "" && len(song.Artists) > 0 {
			cover = strings.TrimSpace(song.Artists[0].PicURL)
		}
		if strings.HasPrefix(cover, "http://") {
			cover = "https://" + strings.TrimPrefix(cover, "http://")
		}
		out = append(out, model.Track{
			ID:        "online:" + SourceNetease + ":" + remoteID,
			Type:      "online",
			Source:    SourceNetease,
			RemoteID:  remoteID,
			Title:     strings.TrimSpace(song.Name),
			Artist:    strings.Join(artists, " / "),
			Album:     strings.TrimSpace(song.Album.Name),
			Duration:  float64(song.Duration) / 1000,
			Cover:     cover,
			StreamURL: "/api/stream/online?source=" + SourceNetease + "&id=" + url.QueryEscape(remoteID),
		})
		if len(out) >= limit {
			break
		}
	}
	s.enrichSongDetails(ctx, out)
	return out, total, nil
}

func (s *Service) setBrowserHeaders(req *http.Request, rangeProbe bool) {
	req.Header.Set("User-Agent", userAgent)
	req.Header.Set("Referer", "https://music.163.com/")
	if rangeProbe {
		req.Header.Set("Range", "bytes=0-1")
		req.Header.Set("Accept", "*/*")
	} else {
		req.Header.Set("Accept", "application/json, text/plain, */*")
	}
}

func cacheKey(source, id string) string { return source + ":" + id }

func (s *Service) cachedURL(source, id string) (string, bool) {
	s.mu.RLock()
	entry, ok := s.cache[cacheKey(source, id)]
	s.mu.RUnlock()
	if !ok || entry.url == "" || !entry.expires.After(s.now()) {
		return "", false
	}
	return entry.url, true
}

func (s *Service) invalidate(source, id string) {
	s.mu.Lock()
	delete(s.cache, cacheKey(source, id))
	s.mu.Unlock()
}

func validateSourceID(source, id string) error {
	if source == "" {
		source = SourceNetease
	}
	if source != SourceNetease {
		return fmt.Errorf("不支持的在线音源: %s", source)
	}
	if !numericID.MatchString(strings.TrimSpace(id)) {
		return errors.New("无效的歌曲 ID")
	}
	return nil
}

// Resolve returns a playable upstream URL for the given track.
func (s *Service) Resolve(ctx context.Context, source, id string) (string, error) {
	if source == "" {
		source = SourceNetease
	}
	if err := validateSourceID(source, id); err != nil {
		return "", err
	}
	if resolved, ok := s.cachedURL(source, id); ok {
		return resolved, nil
	}
	return s.resolve(ctx, source, id, false)
}

func (s *Service) resolve(ctx context.Context, source, id string, force bool) (string, error) {
	if !force {
		if resolved, ok := s.cachedURL(source, id); ok {
			return resolved, nil
		}
	}
	ctx, cancel := context.WithTimeout(ctx, 15*time.Second)
	defer cancel()

	target := s.outerURL + "?id=" + url.QueryEscape(id) + ".mp3"
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, target, nil)
	if err != nil {
		return "", err
	}
	s.setBrowserHeaders(req, true)
	resp, err := s.client.Do(req)
	if err != nil {
		return "", fmt.Errorf("解析在线音源失败: %w", err)
	}
	defer resp.Body.Close()
	contentType := strings.ToLower(resp.Header.Get("Content-Type"))
	if resp.StatusCode != http.StatusOK && resp.StatusCode != http.StatusPartialContent {
		return "", fmt.Errorf("%w (HTTP %d)", ErrUnplayable, resp.StatusCode)
	}
	if strings.Contains(contentType, "text/html") || strings.Contains(contentType, "application/json") {
		return "", ErrUnplayable
	}
	if !strings.Contains(contentType, "audio") && !strings.Contains(contentType, "video/") && !strings.Contains(contentType, "octet-stream") && contentType != "" {
		return "", ErrUnplayable
	}
	finalURL := ""
	if resp.Request != nil && resp.Request.URL != nil {
		finalURL = resp.Request.URL.String()
	}
	if finalURL == "" {
		finalURL = target
	}
	s.mu.Lock()
	s.cache[cacheKey(source, id)] = cachedURL{url: finalURL, expires: s.now().Add(4 * time.Minute)}
	s.mu.Unlock()
	return finalURL, nil
}

func audioExtForContentType(contentType string) string {
	if idx := strings.IndexByte(contentType, ';'); idx >= 0 {
		contentType = contentType[:idx]
	}
	contentType = strings.ToLower(strings.TrimSpace(contentType))
	switch {
	case strings.Contains(contentType, "flac"):
		return ".flac"
	case strings.Contains(contentType, "mp4"), strings.Contains(contentType, "m4a"), strings.Contains(contentType, "aac"):
		return ".m4a"
	case strings.Contains(contentType, "wav"):
		return ".wav"
	case strings.Contains(contentType, "ogg"), strings.Contains(contentType, "opus"):
		return ".ogg"
	default:
		return ".mp3"
	}
}

func reusableDownloadPath(destDir, baseName string) string {
	for _, ext := range []string{".mp3", ".flac", ".m4a", ".wav", ".ogg", ".opus", ".aac"} {
		candidate := filepath.Join(destDir, baseName+ext)
		if info, err := os.Stat(candidate); err == nil && info.Mode().IsRegular() && info.Size() > 0 {
			return candidate
		}
	}
	return ""
}

// DownloadTrack resolves an online track and saves the audio bytes under
// destDir. It returns the saved absolute path. An existing non-empty file with
// the same base name is reused instead of downloading it again.
func (s *Service) DownloadTrack(ctx context.Context, source, id, destDir, baseName string) (string, error) {
	if source == "" {
		source = SourceNetease
	}
	if err := validateSourceID(source, id); err != nil {
		return "", err
	}
	destDir = strings.TrimSpace(destDir)
	if destDir == "" {
		return "", errors.New("缺少下载目录")
	}
	baseName = strings.TrimSpace(baseName)
	if baseName == "" {
		baseName = "online-" + strings.TrimSpace(id)
	}
	if baseName == "." || baseName == ".." || strings.ContainsAny(baseName, `/\`) {
		return "", errors.New("无效的下载文件名")
	}
	if err := os.MkdirAll(destDir, 0o755); err != nil {
		return "", fmt.Errorf("创建下载目录失败: %w", err)
	}
	if existing := reusableDownloadPath(destDir, baseName); existing != "" {
		return existing, nil
	}

	var lastErr error
	for attempt := 0; attempt < 2; attempt++ {
		if err := ctx.Err(); err != nil {
			return "", err
		}
		finalURL, err := s.resolve(ctx, source, id, attempt > 0)
		if err != nil {
			return "", err
		}
		req, err := http.NewRequestWithContext(ctx, http.MethodGet, finalURL, nil)
		if err != nil {
			return "", err
		}
		req.Header.Set("User-Agent", userAgent)
		req.Header.Set("Referer", "https://music.163.com/")
		req.Header.Set("Accept", "*/*")
		req.Header.Set("Accept-Encoding", "identity")
		resp, err := s.client.Do(req)
		if err != nil {
			lastErr = fmt.Errorf("下载在线音频失败: %w", err)
			if attempt == 0 {
				continue
			}
			return "", lastErr
		}
		if (resp.StatusCode == http.StatusForbidden || resp.StatusCode == http.StatusNotFound || resp.StatusCode == http.StatusGone) && attempt == 0 {
			_ = resp.Body.Close()
			s.invalidate(source, id)
			lastErr = fmt.Errorf("%w (HTTP %d)", ErrUnplayable, resp.StatusCode)
			continue
		}
		if resp.StatusCode != http.StatusOK && resp.StatusCode != http.StatusPartialContent {
			_ = resp.Body.Close()
			return "", fmt.Errorf("%w (HTTP %d)", ErrUnplayable, resp.StatusCode)
		}
		contentType := strings.ToLower(resp.Header.Get("Content-Type"))
		if strings.Contains(contentType, "text/html") || strings.Contains(contentType, "application/json") ||
			(!strings.Contains(contentType, "audio") && !strings.Contains(contentType, "video/") &&
				!strings.Contains(contentType, "octet-stream") && !strings.Contains(contentType, "mpeg") &&
				!strings.Contains(contentType, "flac") && !strings.Contains(contentType, "ogg") && contentType != "") {
			_ = resp.Body.Close()
			return "", ErrUnplayable
		}
		ext := audioExtForContentType(contentType)
		target := filepath.Join(destDir, baseName+ext)
		tmp, err := os.CreateTemp(destDir, ".minihomemusic-download-*.tmp")
		if err != nil {
			_ = resp.Body.Close()
			return "", fmt.Errorf("创建下载临时文件失败: %w", err)
		}
		tmpName := tmp.Name()
		cleanup := func() {
			_ = tmp.Close()
			_ = os.Remove(tmpName)
		}
		written, copyErr := io.Copy(tmp, io.LimitReader(resp.Body, maxDownloadBytes+1))
		_ = resp.Body.Close()
		if copyErr != nil {
			cleanup()
			if ctx.Err() != nil {
				return "", ctx.Err()
			}
			lastErr = fmt.Errorf("下载在线音频失败: %w", copyErr)
			if attempt == 0 {
				s.invalidate(source, id)
				continue
			}
			return "", lastErr
		}
		if closeErr := tmp.Close(); closeErr != nil {
			_ = os.Remove(tmpName)
			return "", fmt.Errorf("保存下载文件失败: %w", closeErr)
		}
		if written <= 0 {
			_ = os.Remove(tmpName)
			return "", errors.New("下载到的音频为空")
		}
		if written > maxDownloadBytes {
			_ = os.Remove(tmpName)
			return "", fmt.Errorf("下载文件超过大小限制（%d MB）", maxDownloadBytes>>20)
		}
		if err := os.Chmod(tmpName, 0o644); err != nil {
			_ = os.Remove(tmpName)
			return "", fmt.Errorf("设置下载文件权限失败: %w", err)
		}
		if err := os.Rename(tmpName, target); err != nil {
			_ = os.Remove(tmpName)
			return "", fmt.Errorf("保存下载文件失败: %w", err)
		}
		return target, nil
	}
	if lastErr != nil {
		return "", lastErr
	}
	return "", ErrUnplayable
}

// Stream proxies the audio bytes, forwarding Range and metadata headers so
// both browser seeking and speaker playback work through MiniHomeMusic.
func (s *Service) Stream(w http.ResponseWriter, r *http.Request, source, id string) {
	if source == "" {
		source = SourceNetease
	}
	if err := validateSourceID(source, id); err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	if source != SourceNetease {
		http.Error(w, "不支持的在线音源", http.StatusBadRequest)
		return
	}

	for attempt := 0; attempt < 2; attempt++ {
		finalURL, err := s.resolve(r.Context(), source, id, attempt > 0)
		if err != nil {
			status := http.StatusBadGateway
			if errors.Is(err, ErrUnplayable) {
				status = http.StatusNotFound
			}
			http.Error(w, err.Error(), status)
			return
		}
		upReq, err := http.NewRequestWithContext(r.Context(), r.Method, finalURL, nil)
		if err != nil {
			http.Error(w, err.Error(), http.StatusBadGateway)
			return
		}
		upReq.Header.Set("User-Agent", userAgent)
		upReq.Header.Set("Referer", "https://music.163.com/")
		upReq.Header.Set("Accept", "*/*")
		upReq.Header.Set("Accept-Encoding", "identity")
		if rangeHeader := r.Header.Get("Range"); rangeHeader != "" {
			upReq.Header.Set("Range", rangeHeader)
		}
		resp, err := s.client.Do(upReq)
		if err != nil {
			http.Error(w, "获取在线音频失败: "+err.Error(), http.StatusBadGateway)
			return
		}
		if (resp.StatusCode == http.StatusForbidden || resp.StatusCode == http.StatusNotFound || resp.StatusCode == http.StatusGone) && attempt == 0 {
			_ = resp.Body.Close()
			s.invalidate(source, id)
			continue
		}
		defer resp.Body.Close()

		for _, name := range []string{"Content-Type", "Content-Length", "Content-Range", "Accept-Ranges", "Last-Modified", "ETag"} {
			if value := resp.Header.Get(name); value != "" {
				w.Header().Set(name, value)
			}
		}
		if w.Header().Get("Content-Type") == "" {
			w.Header().Set("Content-Type", "audio/mpeg")
		}
		w.Header().Set("Cache-Control", "private, max-age=0")
		w.WriteHeader(resp.StatusCode)
		if r.Method != http.MethodHead {
			_, _ = io.Copy(w, resp.Body)
		}
		return
	}
	http.Error(w, ErrUnplayable.Error(), http.StatusBadGateway)
}
