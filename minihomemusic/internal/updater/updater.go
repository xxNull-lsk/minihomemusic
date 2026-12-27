// Package updater implements release checking and self-upgrade support for
// MiniHomeMusic. It understands GitHub Releases pages (queried through the
// GitHub API) as well as a simple JSON version manifest hosted on a custom
// update server.
package updater

import (
	"archive/tar"
	"archive/zip"
	"bytes"
	"compress/gzip"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"time"
)

const (
	// MaxManifestBytes bounds version metadata fetched from an upgrade server.
	MaxManifestBytes = 4 << 20
	// MaxDownloadBytes bounds an update package download.
	MaxDownloadBytes = 512 << 20
	// MaxBinaryBytes bounds the extracted executable.
	MaxBinaryBytes = 256 << 20
)

// Asset describes one downloadable file attached to a release.
type Asset struct {
	Name   string `json:"name"`
	URL    string `json:"url"`
	Size   int64  `json:"size,omitempty"`
	SHA256 string `json:"sha256,omitempty"`
}

// Release describes a published version of MiniHomeMusic.
type Release struct {
	Version     string  `json:"version"`
	TagName     string  `json:"tag_name,omitempty"`
	Name        string  `json:"name,omitempty"`
	Notes       string  `json:"notes,omitempty"`
	PageURL     string  `json:"page_url,omitempty"`
	PublishedAt string  `json:"published_at,omitempty"`
	Assets      []Asset `json:"assets,omitempty"`
}

// CheckResult is returned by a version check.
type CheckResult struct {
	CurrentVersion  string   `json:"current_version"`
	LatestVersion   string   `json:"latest_version"`
	UpdateAvailable bool     `json:"update_available"`
	Platform        string   `json:"platform,omitempty"`
	Asset           *Asset   `json:"asset,omitempty"`
	Release         Release  `json:"release"`
	CurrentRelease  *Release `json:"current_release,omitempty"`
	CurrentNotes    string   `json:"current_notes,omitempty"`
}

// Client fetches release metadata and downloads update packages.
type Client struct {
	mu         sync.RWMutex
	httpClient *http.Client
	UserAgent  string
}

// NewHTTPClient builds the HTTP client used by the updater. When proxy is
// empty, the standard proxy environment variables are honored.
func NewHTTPClient(proxy string) (*http.Client, error) {
	transport := &http.Transport{
		Proxy:                 http.ProxyFromEnvironment,
		MaxIdleConns:          16,
		MaxIdleConnsPerHost:   4,
		IdleConnTimeout:       60 * time.Second,
		TLSHandshakeTimeout:   10 * time.Second,
		ResponseHeaderTimeout: 20 * time.Second,
		ExpectContinueTimeout: time.Second,
		ForceAttemptHTTP2:     true,
	}
	if trimmed := strings.TrimSpace(proxy); trimmed != "" {
		u, err := url.Parse(trimmed)
		if err != nil || u.Scheme == "" || u.Host == "" {
			return nil, errors.New("代理地址格式无效（示例：http://127.0.0.1:7890）")
		}
		transport.Proxy = http.ProxyURL(u)
	}
	return &http.Client{Transport: transport}, nil
}

// NewClient constructs an updater client with the given HTTP client.
func NewClient(httpClient *http.Client, userAgent string) *Client {
	if httpClient == nil {
		httpClient, _ = NewHTTPClient("")
	}
	userAgent = strings.TrimSpace(userAgent)
	if userAgent == "" {
		userAgent = "MiniHomeMusic"
	}
	return &Client{httpClient: httpClient, UserAgent: userAgent}
}

// SetHTTPClient swaps the HTTP client, used when the proxy setting changes.
func (c *Client) SetHTTPClient(httpClient *http.Client) {
	if c == nil || httpClient == nil {
		return
	}
	c.mu.Lock()
	c.httpClient = httpClient
	c.mu.Unlock()
}

func (c *Client) http() *http.Client {
	c.mu.RLock()
	hc := c.httpClient
	c.mu.RUnlock()
	if hc == nil {
		hc = http.DefaultClient
	}
	return hc
}

// ValidateSourceURL checks that raw is an absolute http(s) URL.
func ValidateSourceURL(raw string) error {
	_, err := parseSourceURL(raw)
	return err
}

func parseSourceURL(raw string) (*url.URL, error) {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return nil, errors.New("升级服务器地址不能为空")
	}
	u, err := url.Parse(trimmed)
	if err != nil || u.Host == "" {
		return nil, errors.New("升级服务器地址格式无效")
	}
	if u.Scheme != "http" && u.Scheme != "https" {
		return nil, errors.New("升级服务器地址需以 http:// 或 https:// 开头")
	}
	return u, nil
}

// githubAPIEndpoint translates a GitHub Releases page URL (or an explicit
// GitHub API release URL) into the API endpoint that returns release metadata.
func githubAPIEndpoint(u *url.URL) (string, bool) {
	host := strings.ToLower(u.Hostname())
	trimmedPath := strings.Trim(u.Path, "/")
	parts := strings.Split(trimmedPath, "/")
	if host == "api.github.com" {
		if len(parts) >= 5 && parts[0] == "repos" && parts[3] == "releases" {
			switch {
			case len(parts) == 5 && parts[4] == "latest":
				return u.String(), true
			case len(parts) == 6 && parts[4] == "tags":
				return u.String(), true
			}
		}
		return "", false
	}
	if host != "github.com" && host != "www.github.com" {
		return "", false
	}
	if len(parts) < 3 || parts[2] != "releases" {
		return "", false
	}
	owner, repo := parts[0], parts[1]
	if owner == "" || repo == "" {
		return "", false
	}
	apiPath := "/repos/" + owner + "/" + repo + "/releases/"
	switch len(parts) {
	case 3:
		apiPath += "latest"
	case 4:
		if parts[3] != "latest" {
			return "", false
		}
		apiPath += "latest"
	case 5:
		if parts[3] != "tag" {
			return "", false
		}
		apiPath += "tags/" + url.PathEscape(parts[4])
	default:
		return "", false
	}
	return (&url.URL{Scheme: "https", Host: "api.github.com", Path: apiPath}).String(), true
}

// NormalizeVersion strips a leading "v" and surrounding whitespace.
func NormalizeVersion(raw string) string {
	value := strings.TrimSpace(raw)
	if len(value) > 0 && (value[0] == 'v' || value[0] == 'V') {
		value = value[1:]
	}
	return strings.TrimSpace(value)
}

// CompareVersions compares two dotted version strings. It returns a negative
// number when a < b, zero when equal and a positive number when a > b. The
// special version "dev" is treated as older than any numeric version.
func CompareVersions(a, b string) int {
	pa := parseVersion(a)
	pb := parseVersion(b)
	if !pa.valid && !pb.valid {
		return 0
	}
	if !pa.valid {
		return -1
	}
	if !pb.valid {
		return 1
	}
	maxLen := len(pa.parts)
	if len(pb.parts) > maxLen {
		maxLen = len(pb.parts)
	}
	for i := 0; i < maxLen; i++ {
		var av, bv int
		if i < len(pa.parts) {
			av = pa.parts[i]
		}
		if i < len(pb.parts) {
			bv = pb.parts[i]
		}
		if av < bv {
			return -1
		}
		if av > bv {
			return 1
		}
	}
	switch {
	case pa.pre == "" && pb.pre != "":
		return 1
	case pa.pre != "" && pb.pre == "":
		return -1
	case pa.pre < pb.pre:
		return -1
	case pa.pre > pb.pre:
		return 1
	default:
		return 0
	}
}

type parsedVersion struct {
	parts []int
	pre   string
	valid bool
}

func parseVersion(raw string) parsedVersion {
	value := NormalizeVersion(raw)
	if value == "" {
		return parsedVersion{}
	}
	if idx := strings.IndexAny(value, "-+"); idx >= 0 {
		pre := ""
		if value[idx] == '-' {
			pre = value[idx+1:]
			if plus := strings.IndexByte(pre, '+'); plus >= 0 {
				pre = pre[:plus]
			}
		}
		value = value[:idx]
		if value == "" {
			return parsedVersion{}
		}
		parts, ok := parseVersionParts(value)
		if !ok {
			return parsedVersion{}
		}
		return parsedVersion{parts: parts, pre: pre, valid: true}
	}
	parts, ok := parseVersionParts(value)
	if !ok {
		return parsedVersion{}
	}
	return parsedVersion{parts: parts, valid: true}
}

func parseVersionParts(value string) ([]int, bool) {
	fields := strings.Split(value, ".")
	parts := make([]int, 0, len(fields))
	for _, field := range fields {
		if field == "" {
			return nil, false
		}
		n := 0
		for i := 0; i < len(field); i++ {
			c := field[i]
			if c < '0' || c > '9' {
				return nil, false
			}
			n = n*10 + int(c-'0')
		}
		parts = append(parts, n)
	}
	return parts, len(parts) > 0
}

// Check queries sourceURL and compares the latest release against
// currentVersion. When the source is a version index and contains an entry for
// currentVersion, its notes are returned as CurrentNotes/CurrentRelease.
func (c *Client) Check(ctx context.Context, sourceURL, currentVersion string) (CheckResult, error) {
	selected, versions, err := c.fetchReleaseVersions(ctx, sourceURL)
	if err != nil {
		return CheckResult{}, err
	}
	current := NormalizeVersion(currentVersion)
	result := CheckResult{
		CurrentVersion:  current,
		LatestVersion:   selected.Version,
		UpdateAvailable: CompareVersions(selected.Version, current) > 0,
		Release:         selected,
	}
	for _, release := range versions {
		if CompareVersions(release.Version, current) == 0 {
			releaseCopy := release
			result.CurrentRelease = &releaseCopy
			result.CurrentNotes = release.Notes
			break
		}
	}
	if result.CurrentRelease == nil && CompareVersions(selected.Version, current) == 0 {
		releaseCopy := selected
		result.CurrentRelease = &releaseCopy
		result.CurrentNotes = selected.Notes
	}
	return result, nil
}

// FetchRelease loads release metadata from a GitHub Releases URL or a custom
// JSON manifest endpoint, selecting the latest (or latest_version) release.
func (c *Client) FetchRelease(ctx context.Context, sourceURL string) (Release, error) {
	selected, _, err := c.fetchReleaseVersions(ctx, sourceURL)
	return selected, err
}

func (c *Client) fetchReleaseVersions(ctx context.Context, sourceURL string) (Release, []Release, error) {
	source, err := parseSourceURL(sourceURL)
	if err != nil {
		return Release{}, nil, err
	}
	endpoint := source.String()
	isGitHubAPI := false
	if apiURL, ok := githubAPIEndpoint(source); ok {
		endpoint = apiURL
		isGitHubAPI = true
	}
	body, finalURL, err := c.fetch(ctx, endpoint, MaxManifestBytes, isGitHubAPI)
	if err != nil {
		return Release{}, nil, err
	}
	selected, versions, err := parseReleaseManifestWithVersions(body, finalURL)
	if err != nil {
		return Release{}, nil, err
	}
	return selected, versions, nil
}

func (c *Client) fetch(ctx context.Context, endpoint string, limit int64, isGitHubAPI bool) ([]byte, *url.URL, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return nil, nil, fmt.Errorf("构造升级请求失败: %w", err)
	}
	req.Header.Set("User-Agent", c.UserAgent)
	if isGitHubAPI {
		req.Header.Set("Accept", "application/vnd.github+json")
	} else {
		req.Header.Set("Accept", "application/json")
	}
	resp, err := c.http().Do(req)
	if err != nil {
		return nil, nil, fmt.Errorf("请求升级服务器失败: %w", err)
	}
	defer resp.Body.Close()
	data, err := io.ReadAll(io.LimitReader(resp.Body, limit+1))
	if err != nil {
		return nil, nil, fmt.Errorf("读取升级信息失败: %w", err)
	}
	if int64(len(data)) > limit {
		return nil, nil, errors.New("升级信息内容过大")
	}
	if resp.StatusCode != http.StatusOK {
		var apiErr struct {
			Message string `json:"message"`
		}
		if json.Unmarshal(data, &apiErr) == nil && strings.TrimSpace(apiErr.Message) != "" {
			return nil, nil, fmt.Errorf("升级服务器返回 %d: %s", resp.StatusCode, strings.TrimSpace(apiErr.Message))
		}
		return nil, nil, fmt.Errorf("升级服务器返回状态 %d", resp.StatusCode)
	}
	final := resp.Request.URL
	if final == nil {
		final = req.URL
	}
	return data, final, nil
}

type manifestAsset struct {
	Name               string `json:"name"`
	File               string `json:"file"`
	Path               string `json:"path"`
	URL                string `json:"url"`
	DownloadURL        string `json:"download_url"`
	BrowserDownloadURL string `json:"browser_download_url"`
	Size               int64  `json:"size"`
	SHA256             string `json:"sha256"`
	Digest             string `json:"digest"`
}

type manifestRelease struct {
	Version       string          `json:"version"`
	LatestVersion string          `json:"latest_version"`
	TagName       string          `json:"tag_name"`
	Name          string          `json:"name"`
	Notes         string          `json:"notes"`
	Changelog     string          `json:"changelog"`
	Body          string          `json:"body"`
	Description   string          `json:"description"`
	Content       string          `json:"content"`
	PageURL       string          `json:"page_url"`
	HTMLURL       string          `json:"html_url"`
	PublishedAt   string          `json:"published_at"`
	URL           string          `json:"url"`
	DownloadURL   string          `json:"download_url"`
	Size          int64           `json:"size"`
	SHA256        string          `json:"sha256"`
	Digest        string          `json:"digest"`
	Assets        []manifestAsset `json:"assets"`
	Files         []manifestAsset `json:"files"`
}

type manifestPayload struct {
	manifestRelease
	Versions []manifestRelease `json:"versions"`
	Releases []manifestRelease `json:"releases"`
}

func parseReleaseManifest(body []byte, base *url.URL) (Release, error) {
	selected, _, err := parseReleaseManifestWithVersions(body, base)
	return selected, err
}

func parseReleaseManifestWithVersions(body []byte, base *url.URL) (Release, []Release, error) {
	trimmed := bytes.TrimSpace(body)
	if len(trimmed) > 0 && trimmed[0] == '[' {
		var entries []manifestRelease
		if err := json.Unmarshal(trimmed, &entries); err != nil {
			return Release{}, nil, fmt.Errorf("升级索引不是有效 JSON 版本列表: %w", err)
		}
		releases, err := parseReleaseEntries(entries, base)
		if err != nil {
			return Release{}, nil, err
		}
		selected := selectRelease(releases, "")
		return selected, releases, nil
	}
	var payload manifestPayload
	if err := json.Unmarshal(trimmed, &payload); err != nil {
		return Release{}, nil, fmt.Errorf("升级服务器返回的不是有效 JSON 版本信息: %w", err)
	}
	entries := make([]manifestRelease, 0, len(payload.Versions)+len(payload.Releases))
	entries = append(entries, payload.Versions...)
	entries = append(entries, payload.Releases...)
	if len(entries) > 0 {
		releases, err := parseReleaseEntries(entries, base)
		if err != nil {
			return Release{}, nil, err
		}
		selected := selectRelease(releases, NormalizeVersion(payload.LatestVersion))
		return selected, releases, nil
	}
	release, err := parseReleaseEntry(payload.manifestRelease, base)
	if err != nil {
		return Release{}, nil, err
	}
	return release, []Release{release}, nil
}

func parseReleaseEntries(entries []manifestRelease, base *url.URL) ([]Release, error) {
	releases := make([]Release, 0, len(entries))
	for _, entry := range entries {
		release, err := parseReleaseEntry(entry, base)
		if err != nil {
			return nil, err
		}
		if release.Version != "" {
			releases = append(releases, release)
		}
	}
	if len(releases) == 0 {
		return nil, errors.New("升级索引中没有有效的版本条目")
	}
	return releases, nil
}

func selectRelease(releases []Release, preferred string) Release {
	if preferred != "" {
		for _, release := range releases {
			if CompareVersions(release.Version, preferred) == 0 {
				return release
			}
		}
	}
	best := releases[0]
	for _, release := range releases[1:] {
		if CompareVersions(release.Version, best.Version) > 0 {
			best = release
		}
	}
	return best
}

func parseReleaseEntry(entry manifestRelease, base *url.URL) (Release, error) {
	rawVersion := firstNonEmpty(entry.Version, entry.LatestVersion, entry.TagName)
	version := NormalizeVersion(rawVersion)
	if version == "" {
		return Release{}, errors.New("升级服务器未返回版本号")
	}
	release := Release{
		Version:     version,
		TagName:     strings.TrimSpace(entry.TagName),
		Name:        strings.TrimSpace(entry.Name),
		Notes:       firstNonEmpty(entry.Notes, entry.Changelog, entry.Body, entry.Description, entry.Content),
		PageURL:     sanitizePageURL(firstNonEmpty(entry.PageURL, entry.HTMLURL), base),
		PublishedAt: strings.TrimSpace(entry.PublishedAt),
	}
	items := make([]manifestAsset, 0, len(entry.Assets)+len(entry.Files))
	items = append(items, entry.Assets...)
	items = append(items, entry.Files...)
	for _, item := range items {
		name := firstNonEmpty(item.Name, item.File, item.Path)
		rawURL := firstNonEmpty(item.URL, item.BrowserDownloadURL, item.DownloadURL)
		if rawURL == "" {
			// Version indexes store upgrade files in the same directory as the
			// index JSON, so a bare file name resolves relative to the index URL.
			rawURL = name
		}
		if rawURL == "" {
			continue
		}
		resolved, err := resolveAssetURL(rawURL, base)
		if err != nil {
			if name == "" {
				name = rawURL
			}
			return Release{}, fmt.Errorf("升级包 %s 下载地址无效: %w", name, err)
		}
		if name == "" {
			if parsed, parseErr := url.Parse(resolved); parseErr == nil {
				name = path.Base(parsed.Path)
			}
		}
		if name == "" || name == "." || name == "/" {
			continue
		}
		sha := normalizeSHA256Field(item.SHA256)
		if sha == "" {
			sha = sha256FromDigest(item.Digest)
		}
		release.Assets = append(release.Assets, Asset{
			Name:   name,
			URL:    resolved,
			Size:   item.Size,
			SHA256: sha,
		})
	}
	// Allow a compact single-file manifest with a top-level download URL.
	if len(release.Assets) == 0 {
		rawURL := firstNonEmpty(entry.DownloadURL, entry.URL)
		if rawURL != "" {
			resolved, err := resolveAssetURL(rawURL, base)
			if err != nil {
				return Release{}, fmt.Errorf("升级包下载地址无效: %w", err)
			}
			name := ""
			if parsed, err := url.Parse(resolved); err == nil {
				name = path.Base(parsed.Path)
			}
			if name == "" || name == "." || name == "/" {
				name = "minihomemusic-" + version
			}
			if entry.Name != "" && strings.Contains(entry.Name, ".") && strings.Contains(entry.Name, "minihomemusic") {
				name = strings.TrimSpace(entry.Name)
			}
			sha := normalizeSHA256Field(entry.SHA256)
			if sha == "" {
				sha = sha256FromDigest(entry.Digest)
			}
			release.Assets = append(release.Assets, Asset{
				Name:   name,
				URL:    resolved,
				Size:   entry.Size,
				SHA256: sha,
			})
		}
	}
	return release, nil
}

func sanitizePageURL(raw string, base *url.URL) string {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return ""
	}
	resolved, err := resolveAssetURL(raw, base)
	if err != nil {
		return ""
	}
	return resolved
}

func resolveAssetURL(raw string, base *url.URL) (string, error) {
	u, err := url.Parse(strings.TrimSpace(raw))
	if err != nil {
		return "", err
	}
	if base != nil {
		u = base.ResolveReference(u)
	}
	if u.Scheme != "http" && u.Scheme != "https" {
		return "", errors.New("仅支持 http:// 或 https:// 地址")
	}
	if u.Host == "" {
		return "", errors.New("缺少主机名")
	}
	return u.String(), nil
}

func normalizeSHA256Field(raw string) string {
	value := strings.TrimSpace(strings.ToLower(raw))
	value = strings.TrimPrefix(value, "sha256:")
	return strings.TrimSpace(value)
}

func sha256FromDigest(raw string) string {
	value := strings.TrimSpace(strings.ToLower(raw))
	if !strings.HasPrefix(value, "sha256:") {
		return ""
	}
	return strings.TrimSpace(strings.TrimPrefix(value, "sha256:"))
}

func firstNonEmpty(values ...string) string {
	for _, value := range values {
		if trimmed := strings.TrimSpace(value); trimmed != "" {
			return trimmed
		}
	}
	return ""
}

// PlatformLabel returns the release platform label for goos/goarch, matching
// the names produced by package.sh (for example linux-amd64).
func PlatformLabel(goos, goarch string) (string, error) {
	goos = strings.ToLower(strings.TrimSpace(goos))
	goarch = strings.ToLower(strings.TrimSpace(goarch))
	switch goos {
	case "linux", "darwin", "windows":
	default:
		return "", fmt.Errorf("当前系统暂不支持自动升级: %s/%s", goos, goarch)
	}
	switch goarch {
	case "amd64", "arm64", "arm":
	default:
		return "", fmt.Errorf("当前架构暂不支持自动升级: %s/%s", goos, goarch)
	}
	if goos != "linux" && goarch == "arm" {
		return "", fmt.Errorf("当前架构暂不支持自动升级: %s/%s", goos, goarch)
	}
	return goos + "-" + goarch, nil
}

// SelectAsset picks the best match for the current platform from a release's
// assets. Archives are preferred over raw executables because they are smaller.
func SelectAsset(assets []Asset, goos, goarch string) (Asset, error) {
	label, err := PlatformLabel(goos, goarch)
	if err != nil {
		return Asset{}, err
	}
	isWindows := strings.EqualFold(goos, "windows")
	bestScore := -1
	var best Asset
	for _, asset := range assets {
		name := strings.TrimSpace(asset.Name)
		if name == "" || strings.TrimSpace(asset.URL) == "" {
			continue
		}
		lower := strings.ToLower(name)
		if lower == "sha256sums" || lower == "sha256sums.txt" || strings.Contains(lower, "checksums") {
			continue
		}
		if !assetMatchesPlatform(lower, label) {
			continue
		}
		score := 1
		switch {
		case strings.HasSuffix(lower, ".tar.gz") || strings.HasSuffix(lower, ".tgz"):
			if isWindows {
				continue
			}
			score = 3
		case strings.HasSuffix(lower, ".zip"):
			if !isWindows {
				continue
			}
			score = 3
		case isWindows && strings.HasSuffix(lower, ".exe"):
			score = 2
		case !isWindows && !strings.Contains(lower, ".zip") && !strings.Contains(lower, ".tar"):
			score = 2
		default:
			continue
		}
		if strings.HasPrefix(lower, "minihomemusic-") || lower == "minihomemusic" {
			score++
		}
		if score > bestScore {
			bestScore = score
			best = asset
		}
	}
	if bestScore < 0 {
		return Asset{}, fmt.Errorf("未找到当前平台（%s）的升级包", label)
	}
	return best, nil
}

func assetMatchesPlatform(lowerName, label string) bool {
	start := 0
	for {
		idx := strings.Index(lowerName[start:], label)
		if idx < 0 {
			return false
		}
		pos := start + idx
		beforeOK := pos == 0 || isAssetSeparator(lowerName[pos-1])
		after := pos + len(label)
		afterOK := after == len(lowerName) || isAssetSeparator(lowerName[after]) || lowerName[after] == '.'
		if beforeOK && afterOK {
			return true
		}
		start = pos + len(label)
		if start >= len(lowerName) {
			return false
		}
	}
}

func isAssetSeparator(c byte) bool {
	return c == '-' || c == '_'
}

// ValidateSHA256 verifies that value looks like a hex SHA-256 digest.
func ValidateSHA256(value string) error {
	value = strings.TrimSpace(strings.ToLower(value))
	if len(value) != 64 {
		return errors.New("校验值格式无效（应为 64 位十六进制 SHA-256）")
	}
	if _, err := hex.DecodeString(value); err != nil {
		return errors.New("校验值格式无效（应为 64 位十六进制 SHA-256）")
	}
	return nil
}

// DownloadInfo describes the HTTP response and digest of a downloaded asset.
type DownloadInfo struct {
	Digest          string
	Size            int64
	StatusCode      int
	ContentLength   int64
	ContentType     string
	ContentEncoding string
	ETag            string
	LastModified    string
	FinalURL        string
}

// Download streams asset to destPath and returns its SHA-256 digest and size.
func (c *Client) Download(ctx context.Context, asset Asset, destPath string, progress func(downloaded, total int64)) (string, int64, error) {
	info, err := c.DownloadWithInfo(ctx, asset, destPath, progress)
	return info.Digest, info.Size, err
}

// DownloadWithInfo streams asset to destPath and returns digest plus HTTP
// response metadata used for upgrade diagnostics and logs.
func (c *Client) DownloadWithInfo(ctx context.Context, asset Asset, destPath string, progress func(downloaded, total int64)) (DownloadInfo, error) {
	var info DownloadInfo
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, strings.TrimSpace(asset.URL), nil)
	if err != nil {
		return info, fmt.Errorf("构造升级包下载请求失败: %w", err)
	}
	req.Header.Set("User-Agent", c.UserAgent)
	// GitHub's release asset API returns JSON metadata unless the client asks
	// for the raw binary with application/octet-stream, which then redirects to
	// the actual asset. Other upgrade servers ignore this header.
	req.Header.Set("Accept", "application/octet-stream")
	// Binary archives must be hashed byte-for-byte as stored on the server.
	// Disable transparent decompression and discourage stale proxy caches.
	req.Header.Set("Accept-Encoding", "identity")
	req.Header.Set("Cache-Control", "no-cache")
	resp, err := c.http().Do(req)
	if err != nil {
		return info, fmt.Errorf("下载升级包失败: %w", err)
	}
	defer resp.Body.Close()
	info.StatusCode = resp.StatusCode
	info.ContentLength = resp.ContentLength
	info.ContentType = strings.TrimSpace(resp.Header.Get("Content-Type"))
	info.ContentEncoding = strings.TrimSpace(resp.Header.Get("Content-Encoding"))
	info.ETag = strings.TrimSpace(resp.Header.Get("ETag"))
	info.LastModified = strings.TrimSpace(resp.Header.Get("Last-Modified"))
	if resp.Request != nil && resp.Request.URL != nil {
		info.FinalURL = resp.Request.URL.String()
	}
	if resp.StatusCode != http.StatusOK {
		return info, fmt.Errorf("下载升级包失败: 服务器返回状态 %d", resp.StatusCode)
	}
	if info.ContentEncoding != "" && !strings.EqualFold(info.ContentEncoding, "identity") {
		return info, fmt.Errorf("下载升级包失败: 服务器返回了不支持的传输编码 %q", info.ContentEncoding)
	}
	total := resp.ContentLength
	if total <= 0 && asset.Size > 0 {
		total = asset.Size
	}
	if total > MaxDownloadBytes {
		return info, fmt.Errorf("升级包过大（%d 字节）", total)
	}
	file, err := os.OpenFile(destPath, os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0o600)
	if err != nil {
		return info, fmt.Errorf("创建临时升级文件失败: %w", err)
	}
	hasher := sha256.New()
	buf := make([]byte, 64*1024)
	var written int64
	for {
		n, readErr := resp.Body.Read(buf)
		if n > 0 {
			written += int64(n)
			if written > MaxDownloadBytes {
				file.Close()
				info.Size = written
				return info, errors.New("升级包超过大小限制")
			}
			if _, writeErr := file.Write(buf[:n]); writeErr != nil {
				file.Close()
				info.Size = written
				return info, fmt.Errorf("写入升级包失败: %w", writeErr)
			}
			_, _ = hasher.Write(buf[:n])
			if progress != nil {
				progress(written, total)
			}
		}
		if readErr != nil {
			if errors.Is(readErr, io.EOF) {
				break
			}
			file.Close()
			info.Size = written
			return info, fmt.Errorf("下载升级包中断（已下载 %d 字节）: %w", written, readErr)
		}
	}
	info.Digest = hex.EncodeToString(hasher.Sum(nil))
	info.Size = written
	if err := file.Sync(); err != nil {
		file.Close()
		return info, fmt.Errorf("写入升级包失败: %w", err)
	}
	if err := file.Close(); err != nil {
		return info, fmt.Errorf("保存升级包失败: %w", err)
	}
	return info, nil
}

// DownloadChecksums fetches a small checksum listing and maps base file names
// to lowercase SHA-256 digests. Standard sha256sum output is supported.
func (c *Client) DownloadChecksums(ctx context.Context, asset Asset) (map[string]string, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, strings.TrimSpace(asset.URL), nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", c.UserAgent)
	req.Header.Set("Accept", "application/octet-stream")
	resp, err := c.http().Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("下载校验文件失败: 状态 %d", resp.StatusCode)
	}
	data, err := io.ReadAll(io.LimitReader(resp.Body, 2<<20))
	if err != nil {
		return nil, err
	}
	checksums := parseChecksums(string(data))
	if len(checksums) == 0 {
		return nil, errors.New("校验文件内容为空或格式无效")
	}
	return checksums, nil
}

func parseChecksums(text string) map[string]string {
	result := make(map[string]string)
	for _, line := range strings.Split(text, "\n") {
		line = strings.TrimSpace(line)
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		fields := strings.Fields(line)
		if len(fields) < 2 {
			continue
		}
		sum := strings.ToLower(strings.TrimSpace(fields[0]))
		if ValidateSHA256(sum) != nil {
			continue
		}
		name := strings.TrimLeft(strings.TrimSpace(fields[1]), "*")
		name = strings.TrimPrefix(name, "./")
		name = path.Base(strings.ReplaceAll(name, "\\", "/"))
		if name == "" || name == "." || name == "/" {
			continue
		}
		result[strings.ToLower(name)] = sum
	}
	return result
}

// ExtractExecutable writes the platform executable from archivePath to
// destPath. archivePath may be a .tar.gz/.tgz archive, a .zip archive or a raw
// executable download.
func ExtractExecutable(archivePath, assetName, destPath, goos string) error {
	lower := strings.ToLower(strings.TrimSpace(assetName))
	wantName := "minihomemusic"
	if strings.EqualFold(goos, "windows") {
		wantName = "minihomemusic.exe"
	}
	switch {
	case strings.HasSuffix(lower, ".tar.gz") || strings.HasSuffix(lower, ".tgz"):
		return extractTarGzExecutable(archivePath, destPath, wantName)
	case strings.HasSuffix(lower, ".zip"):
		return extractZipExecutable(archivePath, destPath, wantName)
	default:
		return copyFileLimited(archivePath, destPath, MaxBinaryBytes)
	}
}

func extractTarGzExecutable(archivePath, destPath, wantName string) error {
	file, err := os.Open(archivePath)
	if err != nil {
		return fmt.Errorf("打开升级包失败: %w", err)
	}
	defer file.Close()
	gz, err := gzip.NewReader(file)
	if err != nil {
		return fmt.Errorf("解析升级包失败: %w", err)
	}
	defer gz.Close()
	reader := tar.NewReader(gz)
	for {
		header, err := reader.Next()
		if errors.Is(err, io.EOF) {
			break
		}
		if err != nil {
			return fmt.Errorf("解压升级包失败: %w", err)
		}
		if header.Typeflag != tar.TypeReg && header.Typeflag != tar.TypeRegA {
			continue
		}
		entryBase := path.Base(strings.ReplaceAll(header.Name, "\\", "/"))
		if entryBase != wantName {
			continue
		}
		if header.Size > MaxBinaryBytes {
			return fmt.Errorf("升级包中的程序文件过大（%d 字节）", header.Size)
		}
		return writeLimited(destPath, reader, MaxBinaryBytes)
	}
	return fmt.Errorf("升级包中未找到 %s", wantName)
}

func extractZipExecutable(archivePath, destPath, wantName string) error {
	reader, err := zip.OpenReader(archivePath)
	if err != nil {
		return fmt.Errorf("解析升级包失败: %w", err)
	}
	defer reader.Close()
	for _, entry := range reader.File {
		if entry.FileInfo().IsDir() {
			continue
		}
		entryBase := path.Base(strings.ReplaceAll(entry.Name, "\\", "/"))
		if entryBase != wantName {
			continue
		}
		if entry.UncompressedSize64 > MaxBinaryBytes {
			return fmt.Errorf("升级包中的程序文件过大（%d 字节）", entry.UncompressedSize64)
		}
		rc, err := entry.Open()
		if err != nil {
			return fmt.Errorf("解压升级包失败: %w", err)
		}
		err = writeLimited(destPath, rc, MaxBinaryBytes)
		rc.Close()
		return err
	}
	return fmt.Errorf("升级包中未找到 %s", wantName)
}

func copyFileLimited(srcPath, destPath string, limit int64) error {
	src, err := os.Open(srcPath)
	if err != nil {
		return fmt.Errorf("打开升级文件失败: %w", err)
	}
	defer src.Close()
	return writeLimited(destPath, src, limit)
}

func writeLimited(destPath string, src io.Reader, limit int64) error {
	file, err := os.OpenFile(destPath, os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0o600)
	if err != nil {
		return fmt.Errorf("写入升级文件失败: %w", err)
	}
	written, copyErr := io.Copy(file, io.LimitReader(src, limit+1))
	if copyErr == nil && written > limit {
		copyErr = fmt.Errorf("升级文件超过大小限制（%d 字节）", limit)
	}
	if copyErr == nil {
		copyErr = file.Sync()
	}
	closeErr := file.Close()
	if copyErr != nil {
		return copyErr
	}
	if closeErr != nil {
		return fmt.Errorf("保存升级文件失败: %w", closeErr)
	}
	return nil
}

// VerifyExecutable performs a coarse magic-byte check so an HTML error page or
// an archive of the wrong platform is not installed as the executable.
func VerifyExecutable(filePath, goos string) error {
	file, err := os.Open(filePath)
	if err != nil {
		return fmt.Errorf("读取升级程序失败: %w", err)
	}
	defer file.Close()
	header := make([]byte, 4)
	n, err := io.ReadFull(file, header)
	if err != nil && !errors.Is(err, io.ErrUnexpectedEOF) {
		return fmt.Errorf("读取升级程序失败: %w", err)
	}
	header = header[:n]
	if len(header) < 2 {
		return errors.New("升级文件不是有效的可执行程序")
	}
	switch strings.ToLower(strings.TrimSpace(goos)) {
	case "linux":
		if len(header) < 4 || !(header[0] == 0x7f && header[1] == 'E' && header[2] == 'L' && header[3] == 'F') {
			return errors.New("下载的文件不是有效的 Linux 可执行程序")
		}
	case "windows":
		if !(header[0] == 'M' && header[1] == 'Z') {
			return errors.New("下载的文件不是有效的 Windows 可执行程序")
		}
	case "darwin":
		if !isMachOHeader(header) {
			return errors.New("下载的文件不是有效的 macOS 可执行程序")
		}
	}
	return nil
}

func isMachOHeader(header []byte) bool {
	if len(header) < 4 {
		return false
	}
	candidates := [][4]byte{
		{0xfe, 0xed, 0xfa, 0xce},
		{0xce, 0xfa, 0xed, 0xfe},
		{0xfe, 0xed, 0xfa, 0xcf},
		{0xcf, 0xfa, 0xed, 0xfe},
		{0xca, 0xfe, 0xba, 0xbe},
		{0xbe, 0xba, 0xfe, 0xca},
	}
	for _, candidate := range candidates {
		if header[0] == candidate[0] && header[1] == candidate[1] && header[2] == candidate[2] && header[3] == candidate[3] {
			return true
		}
	}
	return false
}

// CurrentPlatform returns the running platform's GOOS and GOARCH.
func CurrentPlatform() (string, string) {
	return runtime.GOOS, runtime.GOARCH
}

func replaceExecutable(exePath, newPath string) error {
	return replaceExecutablePlatform(exePath, newPath)
}

func copyPermissionsForReplacement(exePath, newPath string) {
	mode := os.FileMode(0o755)
	if info, err := os.Stat(exePath); err == nil {
		if perm := info.Mode().Perm(); perm != 0 {
			mode = perm
			if mode&0o111 == 0 {
				mode |= 0o755
			}
		}
	}
	_ = os.Chmod(newPath, mode)
}

func resolveExecutablePath(exePath string) (string, error) {
	if strings.TrimSpace(exePath) == "" {
		var err error
		exePath, err = os.Executable()
		if err != nil {
			return "", fmt.Errorf("无法定位当前程序文件: %w", err)
		}
	}
	abs, err := filepath.Abs(exePath)
	if err != nil {
		return "", fmt.Errorf("解析程序文件路径失败: %w", err)
	}
	if resolved, err := filepath.EvalSymlinks(abs); err == nil {
		return resolved, nil
	}
	return abs, nil
}
