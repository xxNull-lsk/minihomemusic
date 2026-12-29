package online

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"strings"
	"time"
)

type lyricResponse struct {
	Lrc struct {
		Lyric string `json:"lyric"`
	} `json:"lrc"`
}

// SongLyrics fetches LRC lyrics for an online track.
func (s *Service) SongLyrics(ctx context.Context, source, id string) (string, error) {
	if source == "" {
		source = SourceNetease
	}
	if err := validateSourceID(source, id); err != nil {
		return "", err
	}
	ctx, cancel := context.WithTimeout(ctx, 12*time.Second)
	defer cancel()
	endpoint := "https://music.163.com/api/song/lyric?id=" + url.QueryEscape(strings.TrimSpace(id)) + "&lv=1&kv=1&tv=-1"
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return "", err
	}
	s.setBrowserHeaders(req, false)
	resp, err := s.client.Do(req)
	if err != nil {
		return "", fmt.Errorf("在线歌词请求失败: %w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return "", fmt.Errorf("在线歌词返回 HTTP %d", resp.StatusCode)
	}
	body, err := io.ReadAll(io.LimitReader(resp.Body, 2<<20))
	if err != nil {
		return "", fmt.Errorf("读取在线歌词失败: %w", err)
	}
	var parsed lyricResponse
	if err := json.Unmarshal(body, &parsed); err != nil {
		return "", fmt.Errorf("解析在线歌词失败: %w", err)
	}
	lyrics := strings.TrimSpace(parsed.Lrc.Lyric)
	if lyrics == "" {
		return "", errors.New("该歌曲暂无歌词")
	}
	return lyrics, nil
}

// DownloadImage downloads a cover image from a trusted music cover host.
func (s *Service) DownloadImage(ctx context.Context, rawURL string, maxBytes int64) ([]byte, string, error) {
	rawURL = strings.TrimSpace(rawURL)
	if rawURL == "" {
		return nil, "", errors.New("缺少封面地址")
	}
	parsed, err := url.Parse(rawURL)
	if err != nil || (parsed.Scheme != "https" && parsed.Scheme != "http") || parsed.Host == "" {
		return nil, "", errors.New("封面地址无效")
	}
	host := strings.ToLower(parsed.Hostname())
	if host == "" || host == "localhost" || strings.HasSuffix(host, ".localhost") {
		return nil, "", errors.New("不支持的封面来源地址")
	}
	if ip := net.ParseIP(host); ip != nil &&
		(ip.IsLoopback() || ip.IsPrivate() || ip.IsLinkLocalUnicast() || ip.IsUnspecified()) {
		return nil, "", errors.New("不支持的封面来源地址")
	}
	if maxBytes <= 0 || maxBytes > 12<<20 {
		maxBytes = 12 << 20
	}
	ctx, cancel := context.WithTimeout(ctx, 12*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, rawURL, nil)
	if err != nil {
		return nil, "", err
	}
	req.Header.Set("User-Agent", userAgent)
	req.Header.Set("Referer", "https://music.163.com/")
	req.Header.Set("Accept", "image/*,*/*")
	resp, err := s.client.Do(req)
	if err != nil {
		return nil, "", fmt.Errorf("下载封面失败: %w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, "", fmt.Errorf("下载封面返回 HTTP %d", resp.StatusCode)
	}
	data, err := io.ReadAll(io.LimitReader(resp.Body, maxBytes+1))
	if err != nil {
		return nil, "", fmt.Errorf("读取封面失败: %w", err)
	}
	if int64(len(data)) > maxBytes {
		return nil, "", errors.New("封面文件过大")
	}
	if len(data) == 0 {
		return nil, "", errors.New("封面文件为空")
	}
	contentType := strings.ToLower(strings.TrimSpace(strings.Split(resp.Header.Get("Content-Type"), ";")[0]))
	if contentType == "" || contentType == "application/octet-stream" {
		contentType = strings.ToLower(http.DetectContentType(data))
	}
	switch contentType {
	case "image/jpeg", "image/jpg":
		contentType = "image/jpeg"
	case "image/png", "image/webp":
	default:
		return nil, "", errors.New("不支持的封面图片格式")
	}
	return data, contentType, nil
}
