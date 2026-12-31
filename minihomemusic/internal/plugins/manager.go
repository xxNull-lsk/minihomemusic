package plugins

import (
	"context"
	"crypto/sha1"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"minihomemusic/internal/model"
)

const (
	// DefaultListURL is the public MusicFree plugin subscription list.
	DefaultListURL = "https://raw.gitcode.com/maotoumao/MusicFreePlugins/raw/master/plugins.json"

	maxPluginScriptBytes = 4 << 20
	maxPluginDownload    = 256 << 20
	defaultPluginUA      = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Safari/537.36 MiniHomeMusic"
	pluginCallTimeout    = 20 * time.Second
	pluginMediaTTL       = 90 * time.Second
	pluginItemCacheLimit = 1500

	defaultPluginSearchPageSize = 24
	maxPluginSearchPageSize     = 50
	maxPluginSearchFetchPages   = 100
)

var audioExts = []string{".mp3", ".flac", ".m4a", ".wav", ".ogg", ".opus", ".aac"}

// UserVariable describes a plugin-defined variable that can be configured by
// the user (for example WebDAV or Navidrome credentials).
type UserVariable struct {
	Key  string `json:"key"`
	Name string `json:"name,omitempty"`
	Hint string `json:"hint,omitempty"`
	Type string `json:"type,omitempty"`
}

// PluginInfo is the public metadata returned by the plugin management API.
type PluginInfo struct {
	ID                   string            `json:"id"`
	Name                 string            `json:"name"`
	Platform             string            `json:"platform"`
	Version              string            `json:"version,omitempty"`
	Author               string            `json:"author,omitempty"`
	Description          string            `json:"description,omitempty"`
	URL                  string            `json:"url"`
	UploadName           string            `json:"upload_name,omitempty"`
	Enabled              bool              `json:"enabled"`
	Methods              []string          `json:"methods"`
	SupportedSearchTypes []string          `json:"supported_search_types,omitempty"`
	Variables            []UserVariable    `json:"variables,omitempty"`
	VariableValues       map[string]string `json:"variable_values,omitempty"`
	Error                string            `json:"error,omitempty"`
	InstalledAt          time.Time         `json:"installed_at"`
	UpdatedAt            time.Time         `json:"updated_at"`
}

// StorePlugin is one entry from a MusicFree plugins.json subscription list.
type StorePlugin struct {
	Name      string `json:"name"`
	URL       string `json:"url"`
	Version   string `json:"version,omitempty"`
	Installed bool   `json:"installed"`
	PluginID  string `json:"plugin_id,omitempty"`
}

// MediaSource is the playable media returned by a plugin's getMediaSource.
type MediaSource struct {
	URL       string
	Headers   map[string]string
	UserAgent string
	Quality   string
}

// PluginSearchError records a non-fatal error from one plugin during a
// multi-plugin search.
type PluginSearchError struct {
	PluginID   string `json:"plugin_id"`
	PluginName string `json:"plugin_name"`
	Error      string `json:"error"`
}

type pluginRecord struct {
	ID                   string            `json:"id"`
	URL                  string            `json:"url"`
	UploadName           string            `json:"upload_name,omitempty"`
	File                 string            `json:"file"`
	Name                 string            `json:"name"`
	Platform             string            `json:"platform"`
	Version              string            `json:"version,omitempty"`
	Author               string            `json:"author,omitempty"`
	Description          string            `json:"description,omitempty"`
	Enabled              bool              `json:"enabled"`
	Methods              []string          `json:"methods"`
	SupportedSearchTypes []string          `json:"supported_search_types,omitempty"`
	Variables            []UserVariable    `json:"variables,omitempty"`
	VariableValues       map[string]string `json:"variable_values,omitempty"`
	InstalledAt          time.Time         `json:"installed_at"`
	UpdatedAt            time.Time         `json:"updated_at"`
}

type pluginsFile struct {
	Plugins []*pluginRecord `json:"plugins"`
}

type mediaCacheEntry struct {
	source  MediaSource
	expires time.Time
}

// Manager owns installed MusicFree plugins, their scripts and JS runtimes.
type Manager struct {
	dir      string
	logger   *slog.Logger
	metaPath string

	mu         sync.RWMutex
	records    []*pluginRecord
	loadErrors map[string]string

	runnerMu sync.Mutex
	runners  map[string]*Runner

	clientMu sync.RWMutex
	client   *http.Client

	itemMu    sync.Mutex
	items     map[string]map[string]any
	itemOrder []string

	mediaMu    sync.Mutex
	mediaCache map[string]mediaCacheEntry

	now func() time.Time
}

// New creates a plugin manager rooted at dir. proxy is the same optional HTTP
// proxy used by the online music service.
func New(dir, proxy string, logger *slog.Logger) (*Manager, error) {
	if logger == nil {
		logger = slog.New(slog.NewTextHandler(io.Discard, nil))
	}
	abs, err := filepath.Abs(dir)
	if err != nil {
		return nil, err
	}
	m := &Manager{
		dir:        abs,
		logger:     logger,
		metaPath:   filepath.Join(abs, "plugins.json"),
		loadErrors: make(map[string]string),
		runners:    make(map[string]*Runner),
		items:      make(map[string]map[string]any),
		mediaCache: make(map[string]mediaCacheEntry),
		now:        time.Now,
	}
	if err := os.MkdirAll(abs, 0o755); err != nil {
		return nil, fmt.Errorf("创建插件目录失败: %w", err)
	}
	_ = os.Chmod(abs, 0o700)
	if err := m.SetProxy(proxy); err != nil {
		return nil, err
	}
	if err := m.load(); err != nil {
		return nil, err
	}
	return m, nil
}

// Dir returns the plugin data directory.
func (m *Manager) Dir() string { return m.dir }

// SetProxy rebuilds the HTTP client used by plugins and downloads.
func (m *Manager) SetProxy(proxy string) error {
	transport := &http.Transport{
		Proxy:                 http.ProxyFromEnvironment,
		MaxIdleConns:          32,
		MaxIdleConnsPerHost:   8,
		IdleConnTimeout:       90 * time.Second,
		TLSHandshakeTimeout:   10 * time.Second,
		ResponseHeaderTimeout: 20 * time.Second,
		ForceAttemptHTTP2:     true,
	}
	proxy = strings.TrimSpace(proxy)
	if proxy != "" {
		u, err := url.Parse(proxy)
		if err != nil || u.Scheme == "" || u.Host == "" {
			return errors.New("代理地址格式无效（示例：http://127.0.0.1:7890）")
		}
		transport.Proxy = http.ProxyURL(u)
	}
	m.clientMu.Lock()
	m.client = &http.Client{Transport: transport}
	m.clientMu.Unlock()
	return nil
}

func (m *Manager) httpClient() *http.Client {
	m.clientMu.RLock()
	client := m.client
	m.clientMu.RUnlock()
	return client
}

func (m *Manager) load() error {
	data, err := os.ReadFile(m.metaPath)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return fmt.Errorf("读取插件元数据失败: %w", err)
	}
	var file pluginsFile
	if err := json.Unmarshal(data, &file); err != nil {
		return fmt.Errorf("解析插件元数据失败: %w", err)
	}
	_ = os.Chmod(m.metaPath, 0o600)
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, rec := range file.Plugins {
		if rec == nil || strings.TrimSpace(rec.ID) == "" || (strings.TrimSpace(rec.URL) == "" && strings.TrimSpace(rec.UploadName) == "") {
			continue
		}
		if rec.File == "" {
			rec.File = rec.ID + ".js"
		}
		_ = os.Chmod(filepath.Join(m.dir, rec.File), 0o600)
		if rec.Name == "" {
			rec.Name = firstNonEmptyLocal(rec.Platform, rec.ID)
		}
		if rec.VariableValues == nil {
			rec.VariableValues = map[string]string{}
		}
		if rec.Methods == nil {
			rec.Methods = []string{}
		}
		m.records = append(m.records, rec)
	}
	return nil
}

func (m *Manager) saveLocked() error {
	file := pluginsFile{Plugins: m.records}
	data, err := json.MarshalIndent(file, "", "  ")
	if err != nil {
		return err
	}
	data = append(data, '\n')
	if err := os.MkdirAll(m.dir, 0o755); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(m.dir, ".plugins-*.tmp")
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
	return os.Rename(name, m.metaPath)
}

func (m *Manager) save() error {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.saveLocked()
}

func firstNonEmptyLocal(values ...string) string {
	for _, value := range values {
		if strings.TrimSpace(value) != "" {
			return strings.TrimSpace(value)
		}
	}
	return ""
}

func pluginIDForURL(raw string) string {
	sum := sha1.Sum([]byte(strings.TrimSpace(raw)))
	return "mf-" + hex.EncodeToString(sum[:6])
}

func pluginIDForUpload(filename string) string {
	sum := sha1.Sum([]byte("upload:" + strings.ToLower(strings.TrimSpace(filename))))
	return "mf-up-" + hex.EncodeToString(sum[:6])
}

func normalizePluginURL(raw string) (string, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return "", errors.New("缺少插件地址")
	}
	u, err := url.Parse(raw)
	if err != nil || u.Host == "" || (u.Scheme != "http" && u.Scheme != "https") {
		return "", errors.New("插件地址必须是 http:// 或 https:// 链接")
	}
	return u.String(), nil
}

func (m *Manager) recordByID(id string) (pluginRecord, bool) {
	m.mu.RLock()
	defer m.mu.RUnlock()
	for _, rec := range m.records {
		if rec.ID == id {
			return cloneRecord(rec), true
		}
	}
	return pluginRecord{}, false
}

func cloneRecord(rec *pluginRecord) pluginRecord {
	out := *rec
	out.Methods = append([]string(nil), rec.Methods...)
	out.SupportedSearchTypes = append([]string(nil), rec.SupportedSearchTypes...)
	out.Variables = append([]UserVariable(nil), rec.Variables...)
	out.VariableValues = make(map[string]string, len(rec.VariableValues))
	for key, value := range rec.VariableValues {
		out.VariableValues[key] = value
	}
	return out
}

func (m *Manager) loadError(id string) string {
	m.mu.RLock()
	defer m.mu.RUnlock()
	return m.loadErrors[id]
}

func (m *Manager) setLoadError(id, message string) {
	m.mu.Lock()
	if message == "" {
		delete(m.loadErrors, id)
	} else {
		m.loadErrors[id] = message
	}
	m.mu.Unlock()
}

func (m *Manager) infoFromRecord(rec pluginRecord) PluginInfo {
	m.mu.RLock()
	loadErr := m.loadErrors[rec.ID]
	m.mu.RUnlock()
	return PluginInfo{
		ID:                   rec.ID,
		Name:                 firstNonEmptyLocal(rec.Name, rec.Platform, rec.ID),
		Platform:             rec.Platform,
		Version:              rec.Version,
		Author:               rec.Author,
		Description:          rec.Description,
		URL:                  rec.URL,
		UploadName:           rec.UploadName,
		Enabled:              rec.Enabled,
		Methods:              append([]string{}, rec.Methods...),
		SupportedSearchTypes: append([]string{}, rec.SupportedSearchTypes...),
		Variables:            append([]UserVariable{}, rec.Variables...),
		VariableValues:       cloneStringMap(rec.VariableValues),
		Error:                loadErr,
		InstalledAt:          rec.InstalledAt,
		UpdatedAt:            rec.UpdatedAt,
	}
}

func cloneStringMap(in map[string]string) map[string]string {
	out := make(map[string]string, len(in))
	for key, value := range in {
		out[key] = value
	}
	return out
}

// List returns all installed plugins in install order.
func (m *Manager) List() []PluginInfo {
	m.mu.RLock()
	recs := make([]pluginRecord, 0, len(m.records))
	for _, rec := range m.records {
		recs = append(recs, cloneRecord(rec))
	}
	m.mu.RUnlock()
	out := make([]PluginInfo, 0, len(recs))
	for _, rec := range recs {
		out = append(out, m.infoFromRecord(rec))
	}
	return out
}

func (m *Manager) fetchBytes(ctx context.Context, rawURL string, maxBytes int64) ([]byte, string, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, rawURL, nil)
	if err != nil {
		return nil, "", err
	}
	req.Header.Set("User-Agent", defaultPluginUA)
	req.Header.Set("Accept", "*/*")
	resp, err := m.httpClient().Do(req)
	if err != nil {
		return nil, "", fmt.Errorf("请求失败: %w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return nil, "", fmt.Errorf("返回 HTTP %d", resp.StatusCode)
	}
	data, err := io.ReadAll(io.LimitReader(resp.Body, maxBytes+1))
	if err != nil {
		return nil, "", err
	}
	if int64(len(data)) > maxBytes {
		return nil, "", fmt.Errorf("文件超过大小限制（%d MB）", maxBytes>>20)
	}
	return data, strings.ToLower(resp.Header.Get("Content-Type")), nil
}

// FetchStore downloads a MusicFree plugins.json list.
func (m *Manager) FetchStore(ctx context.Context, listURL string) ([]StorePlugin, error) {
	if strings.TrimSpace(listURL) == "" {
		listURL = DefaultListURL
	}
	normalized, err := normalizePluginURL(listURL)
	if err != nil {
		return nil, err
	}
	ctx, cancel := context.WithTimeout(ctx, 20*time.Second)
	defer cancel()
	data, _, err := m.fetchBytes(ctx, normalized, 2<<20)
	if err != nil {
		return nil, fmt.Errorf("获取插件列表失败: %w", err)
	}
	trimmed := strings.TrimSpace(string(data))
	var entries []struct {
		Name    string `json:"name"`
		URL     string `json:"url"`
		Version string `json:"version"`
	}
	if strings.HasPrefix(trimmed, "[") {
		if err := json.Unmarshal(data, &entries); err != nil {
			return nil, fmt.Errorf("解析插件列表失败: %w", err)
		}
	} else {
		var envelope struct {
			Plugins []struct {
				Name    string `json:"name"`
				URL     string `json:"url"`
				Version string `json:"version"`
			} `json:"plugins"`
		}
		if err := json.Unmarshal(data, &envelope); err != nil {
			return nil, fmt.Errorf("解析插件列表失败: %w", err)
		}
		entries = envelope.Plugins
	}
	base, _ := url.Parse(normalized)
	installed := make(map[string]string)
	m.mu.RLock()
	for _, rec := range m.records {
		installed[rec.URL] = rec.ID
	}
	m.mu.RUnlock()
	out := make([]StorePlugin, 0, len(entries))
	for _, entry := range entries {
		raw := strings.TrimSpace(entry.URL)
		if raw == "" {
			continue
		}
		if base != nil {
			if ref, parseErr := url.Parse(raw); parseErr == nil {
				raw = base.ResolveReference(ref).String()
			}
		}
		normalizedURL, normErr := normalizePluginURL(raw)
		if normErr != nil {
			continue
		}
		item := StorePlugin{
			Name:    strings.TrimSpace(entry.Name),
			URL:     normalizedURL,
			Version: strings.TrimSpace(entry.Version),
		}
		if item.Name == "" {
			item.Name = pluginIDForURL(normalizedURL)
		}
		if id, ok := installed[normalizedURL]; ok {
			item.Installed = true
			item.PluginID = id
		}
		out = append(out, item)
	}
	return out, nil
}

// InstallUpload validates and saves a MusicFree plugin script uploaded from a
// local file. Uploading the same filename again updates the existing plugin.
func (m *Manager) InstallUpload(filename string, data []byte) (PluginInfo, error) {
	filename = filepath.Base(strings.TrimSpace(filename))
	if filename == "" || filename == "." || filename == string(filepath.Separator) {
		filename = "plugin.js"
	}
	ext := strings.ToLower(filepath.Ext(filename))
	if ext != ".js" && ext != ".cjs" {
		return PluginInfo{}, errors.New("请选择 .js 或 .cjs 插件脚本文件")
	}
	if len(data) == 0 {
		return PluginInfo{}, errors.New("插件文件为空")
	}
	if len(data) > maxPluginScriptBytes {
		return PluginInfo{}, fmt.Errorf("插件文件超过大小限制（%d MB）", maxPluginScriptBytes>>20)
	}
	if bytesLookHTML(data) {
		return PluginInfo{}, errors.New("上传的文件不是有效的插件脚本")
	}
	source := string(data)
	id := pluginIDForUpload(filename)
	meta, err := compilePluginMeta(m, id, source)
	if err != nil {
		return PluginInfo{}, fmt.Errorf("插件校验失败: %w", err)
	}
	file := id + ".js"
	if err := writePluginFile(filepath.Join(m.dir, file), data); err != nil {
		return PluginInfo{}, err
	}
	m.mu.Lock()
	now := m.now()
	var existing *pluginRecord
	for _, rec := range m.records {
		if rec.ID == id {
			existing = rec
			break
		}
	}
	var rec *pluginRecord
	if existing != nil {
		rec = existing
		rec.URL = ""
		rec.UploadName = filename
		rec.File = file
		rec.Name = firstNonEmptyLocal(meta.Platform, existing.Name)
		rec.Platform = meta.Platform
		rec.Version = meta.Version
		rec.Author = meta.Author
		rec.Description = meta.Description
		rec.Methods = meta.Methods
		rec.SupportedSearchTypes = meta.SupportedSearchTypes
		rec.Variables = meta.Variables
		if rec.VariableValues == nil {
			rec.VariableValues = map[string]string{}
		}
		rec.UpdatedAt = now
	} else {
		rec = &pluginRecord{
			ID:                   id,
			URL:                  "",
			UploadName:           filename,
			File:                 file,
			Name:                 firstNonEmptyLocal(meta.Platform, id),
			Platform:             meta.Platform,
			Version:              meta.Version,
			Author:               meta.Author,
			Description:          meta.Description,
			Enabled:              true,
			Methods:              meta.Methods,
			SupportedSearchTypes: meta.SupportedSearchTypes,
			Variables:            meta.Variables,
			VariableValues:       map[string]string{},
			InstalledAt:          now,
			UpdatedAt:            now,
		}
		m.records = append(m.records, rec)
	}
	delete(m.loadErrors, id)
	info := cloneRecord(rec)
	err = m.saveLocked()
	m.mu.Unlock()
	if err != nil {
		return PluginInfo{}, err
	}
	m.dropRunner(info.ID)
	m.clearMediaCache(info.ID)
	return m.infoFromRecord(info), nil
}

// Install downloads, validates and saves a MusicFree plugin script.
func (m *Manager) Install(ctx context.Context, rawURL string) (PluginInfo, error) {
	normalized, err := normalizePluginURL(rawURL)
	if err != nil {
		return PluginInfo{}, err
	}
	ctx, cancel := context.WithTimeout(ctx, 30*time.Second)
	defer cancel()
	data, contentType, err := m.fetchBytes(ctx, normalized, maxPluginScriptBytes)
	if err != nil {
		return PluginInfo{}, fmt.Errorf("下载插件脚本失败: %w", err)
	}
	if strings.Contains(contentType, "text/html") || bytesLookHTML(data) {
		return PluginInfo{}, errors.New("下载到的内容不是有效的插件脚本")
	}
	source := string(data)
	id := pluginIDForURL(normalized)
	meta, err := compilePluginMeta(m, id, source)
	if err != nil {
		return PluginInfo{}, fmt.Errorf("插件校验失败: %w", err)
	}

	file := id + ".js"
	if err := writePluginFile(filepath.Join(m.dir, file), data); err != nil {
		return PluginInfo{}, err
	}

	m.mu.Lock()
	now := m.now()
	var existing *pluginRecord
	for _, rec := range m.records {
		if rec.ID == id || rec.URL == normalized {
			existing = rec
			break
		}
	}
	var rec *pluginRecord
	if existing != nil {
		rec = existing
		rec.URL = normalized
		rec.File = file
		rec.Name = firstNonEmptyLocal(meta.Platform, existing.Name)
		rec.Platform = meta.Platform
		rec.Version = meta.Version
		rec.Author = meta.Author
		rec.Description = meta.Description
		rec.Methods = meta.Methods
		rec.SupportedSearchTypes = meta.SupportedSearchTypes
		rec.Variables = meta.Variables
		if rec.VariableValues == nil {
			rec.VariableValues = map[string]string{}
		}
		rec.UpdatedAt = now
	} else {
		rec = &pluginRecord{
			ID:                   id,
			URL:                  normalized,
			File:                 file,
			Name:                 firstNonEmptyLocal(meta.Platform, id),
			Platform:             meta.Platform,
			Version:              meta.Version,
			Author:               meta.Author,
			Description:          meta.Description,
			Enabled:              true,
			Methods:              meta.Methods,
			SupportedSearchTypes: meta.SupportedSearchTypes,
			Variables:            meta.Variables,
			VariableValues:       map[string]string{},
			InstalledAt:          now,
			UpdatedAt:            now,
		}
		m.records = append(m.records, rec)
	}
	delete(m.loadErrors, id)
	info := cloneRecord(rec)
	err = m.saveLocked()
	m.mu.Unlock()
	if err != nil {
		return PluginInfo{}, err
	}
	m.dropRunner(info.ID)
	m.clearMediaCache(info.ID)
	return m.infoFromRecord(info), nil
}

func bytesLookHTML(data []byte) bool {
	trimmed := strings.TrimSpace(string(data))
	lower := strings.ToLower(trimmed)
	return strings.HasPrefix(lower, "<!doctype html") || strings.HasPrefix(lower, "<html")
}

func writePluginFile(path string, data []byte) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(filepath.Dir(path), ".plugin-*.tmp")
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
	if err := os.Rename(name, path); err != nil {
		return err
	}
	_ = os.Chmod(path, 0o600)
	return nil
}

// Update re-downloads an installed plugin from its source URL.
func (m *Manager) Update(ctx context.Context, id string) (PluginInfo, error) {
	rec, ok := m.recordByID(id)
	if !ok {
		return PluginInfo{}, errors.New("插件不存在")
	}
	if strings.TrimSpace(rec.URL) == "" {
		return PluginInfo{}, errors.New("该插件通过本地上传添加，请重新上传文件更新")
	}
	return m.Install(ctx, rec.URL)
}

// Remove deletes a plugin and its script.
func (m *Manager) Remove(id string) error {
	m.mu.Lock()
	idx := -1
	var rec pluginRecord
	for i, item := range m.records {
		if item.ID == id {
			idx = i
			rec = cloneRecord(item)
			break
		}
	}
	if idx < 0 {
		m.mu.Unlock()
		return errors.New("插件不存在")
	}
	m.records = append(m.records[:idx], m.records[idx+1:]...)
	delete(m.loadErrors, id)
	err := m.saveLocked()
	m.mu.Unlock()
	if rec.File != "" {
		_ = os.Remove(filepath.Join(m.dir, rec.File))
	}
	m.dropRunner(id)
	m.clearMediaCache(id)
	m.clearItems(id)
	return err
}

// SetEnabled toggles whether a plugin participates in searches.
func (m *Manager) SetEnabled(id string, enabled bool) (PluginInfo, error) {
	m.mu.Lock()
	var rec *pluginRecord
	for _, item := range m.records {
		if item.ID == id {
			rec = item
			break
		}
	}
	if rec == nil {
		m.mu.Unlock()
		return PluginInfo{}, errors.New("插件不存在")
	}
	rec.Enabled = enabled
	rec.UpdatedAt = m.now()
	info := cloneRecord(rec)
	err := m.saveLocked()
	m.mu.Unlock()
	if err != nil {
		return PluginInfo{}, err
	}
	return m.infoFromRecord(info), nil
}

// SetOrder replaces the plugin priority order. ids must contain every
// installed plugin exactly once; earlier plugins are searched (and therefore
// used for downloads) before later ones.
func (m *Manager) SetOrder(ids []string) ([]PluginInfo, error) {
	cleaned := make([]string, 0, len(ids))
	seen := make(map[string]struct{}, len(ids))
	for _, raw := range ids {
		id := strings.TrimSpace(raw)
		if id == "" {
			continue
		}
		if _, ok := seen[id]; ok {
			return nil, fmt.Errorf("插件顺序中包含重复项: %s", id)
		}
		seen[id] = struct{}{}
		cleaned = append(cleaned, id)
	}
	m.mu.Lock()
	if len(cleaned) != len(m.records) {
		m.mu.Unlock()
		return nil, errors.New("插件顺序列表与已安装插件数量不一致")
	}
	byID := make(map[string]*pluginRecord, len(m.records))
	for _, rec := range m.records {
		byID[rec.ID] = rec
	}
	ordered := make([]*pluginRecord, 0, len(cleaned))
	for _, id := range cleaned {
		rec, ok := byID[id]
		if !ok {
			m.mu.Unlock()
			return nil, fmt.Errorf("插件不存在: %s", id)
		}
		ordered = append(ordered, rec)
	}
	previous := m.records
	m.records = ordered
	err := m.saveLocked()
	if err != nil {
		m.records = previous
		m.mu.Unlock()
		return nil, err
	}
	m.mu.Unlock()
	return m.List(), nil
}

// SetVariables stores user variables for a plugin (exposed through
// env.getUserVariables()).
func (m *Manager) SetVariables(id string, values map[string]string) (PluginInfo, error) {
	m.mu.Lock()
	var rec *pluginRecord
	for _, item := range m.records {
		if item.ID == id {
			rec = item
			break
		}
	}
	if rec == nil {
		m.mu.Unlock()
		return PluginInfo{}, errors.New("插件不存在")
	}
	clean := make(map[string]string, len(values))
	for key, value := range values {
		key = strings.TrimSpace(key)
		if key == "" {
			continue
		}
		clean[key] = value
	}
	rec.VariableValues = clean
	rec.UpdatedAt = m.now()
	info := cloneRecord(rec)
	err := m.saveLocked()
	m.mu.Unlock()
	if err != nil {
		return PluginInfo{}, err
	}
	return m.infoFromRecord(info), nil
}

func (m *Manager) variablesFor(id string) map[string]string {
	m.mu.RLock()
	defer m.mu.RUnlock()
	for _, rec := range m.records {
		if rec.ID == id {
			return cloneStringMap(rec.VariableValues)
		}
	}
	return map[string]string{}
}

func (m *Manager) dropRunner(id string) {
	m.runnerMu.Lock()
	delete(m.runners, id)
	m.runnerMu.Unlock()
}

func (m *Manager) runnerFor(id string) (*Runner, error) {
	m.runnerMu.Lock()
	defer m.runnerMu.Unlock()
	if runner := m.runners[id]; runner != nil {
		return runner, nil
	}
	rec, ok := m.recordByID(id)
	if !ok {
		return nil, errors.New("插件不存在")
	}
	source, err := os.ReadFile(filepath.Join(m.dir, rec.File))
	if err != nil {
		message := "读取插件脚本失败: " + err.Error()
		m.setLoadError(id, message)
		return nil, errors.New(message)
	}
	runner, err := newRunner(m, id, string(source))
	if err != nil {
		message := "加载插件失败: " + err.Error()
		m.setLoadError(id, message)
		return nil, errors.New(message)
	}
	m.setLoadError(id, "")
	m.runners[id] = runner
	return runner, nil
}

// Search queries the first page of one enabled plugin for music items.
func (m *Manager) Search(ctx context.Context, pluginID, query string, limit int) ([]model.Track, error) {
	tracks, _, err := m.SearchPage(ctx, pluginID, query, 1, limit)
	return tracks, err
}

// SearchPage queries one page of a plugin's search results. The MusicFree
// search API is page based, so several plugin pages are collected when needed
// to preserve an exact offset/limit window for mixed page sizes.
func (m *Manager) SearchPage(ctx context.Context, pluginID, query string, page, limit int) ([]model.Track, bool, error) {
	rec, ok := m.recordByID(pluginID)
	if !ok {
		return nil, false, errors.New("插件不存在")
	}
	if !rec.Enabled {
		return nil, false, fmt.Errorf("插件「%s」已停用", rec.Name)
	}
	if page <= 0 {
		page = 1
	}
	if page > 1000 {
		page = 1000
	}
	if limit <= 0 {
		limit = defaultPluginSearchPageSize
	}
	if limit > maxPluginSearchPageSize {
		limit = maxPluginSearchPageSize
	}
	offset := (page - 1) * limit
	return m.collectPluginWindow(ctx, rec, query, offset, limit)
}

func (m *Manager) searchPluginPage(ctx context.Context, rec pluginRecord, query string, page, limit int) ([]model.Track, bool, error) {
	runner, err := m.runnerFor(rec.ID)
	if err != nil {
		return nil, false, err
	}
	callCtx, cancel := context.WithTimeout(ctx, pluginCallTimeout)
	defer cancel()
	raw, err := runner.Call(callCtx, "search", query, page, "music", limit)
	if err != nil {
		return nil, false, fmt.Errorf("插件「%s」搜索失败: %w", rec.Name, err)
	}
	tracks := m.tracksFromSearch(rec, raw)
	return tracks, pluginSearchIsEnd(raw, len(tracks), limit), nil
}

func pluginSearchIsEnd(raw any, returned, limit int) bool {
	if payload, ok := raw.(map[string]any); ok {
		switch value := payload["isEnd"].(type) {
		case bool:
			return value
		case float64:
			return value != 0
		case int:
			return value != 0
		}
	}
	if limit <= 0 {
		limit = defaultPluginSearchPageSize
	}
	return returned < limit
}

func (m *Manager) collectPluginWindow(ctx context.Context, rec pluginRecord, query string, offset, limit int) ([]model.Track, bool, error) {
	if offset < 0 {
		offset = 0
	}
	if limit <= 0 {
		limit = defaultPluginSearchPageSize
	}
	pageSize := limit
	if pageSize > maxPluginSearchPageSize {
		pageSize = maxPluginSearchPageSize
	}
	windowEnd := offset + limit
	accumulated := make([]model.Track, 0, windowEnd)
	seen := make(map[string]struct{}, windowEnd)
	isEnd := false
	for page := 1; page <= maxPluginSearchFetchPages && len(accumulated) < windowEnd; page++ {
		tracks, pageIsEnd, err := m.searchPluginPage(ctx, rec, query, page, pageSize)
		if err != nil {
			return nil, false, err
		}
		added := 0
		for _, track := range tracks {
			if _, ok := seen[track.ID]; ok {
				continue
			}
			seen[track.ID] = struct{}{}
			accumulated = append(accumulated, track)
			added++
		}
		if pageIsEnd || len(tracks) == 0 || added == 0 {
			isEnd = true
			break
		}
	}
	if offset >= len(accumulated) {
		return []model.Track{}, false, nil
	}
	end := offset + limit
	if end > len(accumulated) {
		end = len(accumulated)
	}
	tracks := append([]model.Track(nil), accumulated[offset:end]...)
	hasMore := end < len(accumulated) || !isEnd
	return tracks, hasMore, nil
}

func extractPluginLyricText(raw any) string {
	switch value := raw.(type) {
	case string:
		return strings.TrimSpace(value)
	case map[string]any:
		for _, key := range []string{"rawLrc", "lrc", "lyric", "lyrics", "content", "text", "data"} {
			if nested, ok := value[key]; ok {
				if text := extractPluginLyricText(nested); text != "" {
					return text
				}
			}
		}
	}
	return ""
}

// GetLyric calls a MusicFree plugin's getLyric method for a cached music item.
func (m *Manager) GetLyric(ctx context.Context, pluginID, itemID string) (string, error) {
	pluginID = strings.TrimSpace(pluginID)
	itemID = strings.TrimSpace(itemID)
	if pluginID == "" || itemID == "" {
		return "", errors.New("缺少插件或歌曲 ID")
	}
	rec, ok := m.recordByID(pluginID)
	if !ok {
		return "", errors.New("插件不存在或已移除")
	}
	if !rec.Enabled {
		return "", fmt.Errorf("插件「%s」已停用", rec.Name)
	}
	item := m.cachedItem(pluginID, itemID)
	if item == nil {
		item = map[string]any{"id": itemID, "platform": firstNonEmptyLocal(rec.Platform, rec.Name)}
		if runner, err := m.runnerFor(pluginID); err == nil {
			if res, callErr := runner.Call(ctx, "getMusicInfo", item); callErr == nil {
				if info, ok := res.(map[string]any); ok {
					for key, value := range info {
						item[key] = value
					}
				}
			}
		}
		item["id"] = itemID
		m.cacheItem(pluginID, itemID, item)
	}
	runner, err := m.runnerFor(pluginID)
	if err != nil {
		return "", err
	}
	callCtx, cancel := context.WithTimeout(ctx, pluginCallTimeout)
	defer cancel()
	raw, err := runner.Call(callCtx, "getLyric", item)
	if err != nil {
		return "", fmt.Errorf("插件「%s」获取歌词失败: %w", rec.Name, err)
	}
	text := extractPluginLyricText(raw)
	if text == "" {
		return "", fmt.Errorf("插件「%s」未返回歌词", rec.Name)
	}
	return text, nil
}

// SearchEnabled searches all enabled plugins in parallel and interleaves their
// results so every source is represented.
func (m *Manager) SearchEnabled(ctx context.Context, query string, limit int) ([]model.Track, []PluginSearchError) {
	if limit <= 0 {
		limit = 20
	}
	tracks, errs, _ := m.SearchEnabledCumulative(ctx, query, limit)
	return tracks, errs
}

// SearchEnabledCumulative collects up to maxResults results from every enabled
// plugin and interleaves them in plugin priority order. It also reports whether
// any plugin may have more results beyond the collected window.
func (m *Manager) SearchEnabledCumulative(ctx context.Context, query string, maxResults int) ([]model.Track, []PluginSearchError, bool) {
	if maxResults <= 0 {
		maxResults = defaultPluginSearchPageSize
	}
	m.mu.RLock()
	recs := make([]pluginRecord, 0, len(m.records))
	for _, rec := range m.records {
		if rec.Enabled {
			recs = append(recs, cloneRecord(rec))
		}
	}
	m.mu.RUnlock()
	if len(recs) == 0 {
		return nil, nil, false
	}
	type result struct {
		index   int
		tracks  []model.Track
		hasMore bool
		err     error
		rec     pluginRecord
	}
	ch := make(chan result, len(recs))
	for i, rec := range recs {
		go func(index int, record pluginRecord) {
			tracks, hasMore, err := m.collectPluginWindow(ctx, record, query, 0, maxResults)
			ch <- result{index: index, tracks: tracks, hasMore: hasMore, err: err, rec: record}
		}(i, rec)
	}
	results := make([]result, 0, len(recs))
	for range recs {
		results = append(results, <-ch)
	}
	sort.SliceStable(results, func(i, j int) bool { return results[i].index < results[j].index })
	lists := make([][]model.Track, 0, len(results))
	var errs []PluginSearchError
	anyMore := false
	totalListLen := 0
	for _, res := range results {
		if res.err != nil {
			errs = append(errs, PluginSearchError{PluginID: res.rec.ID, PluginName: res.rec.Name, Error: res.err.Error()})
			continue
		}
		if res.hasMore {
			anyMore = true
		}
		if len(res.tracks) > 0 {
			lists = append(lists, res.tracks)
			totalListLen += len(res.tracks)
		}
	}
	if totalListLen > maxResults {
		anyMore = true
	}
	out := make([]model.Track, 0, maxResults)
	for pos := 0; len(out) < maxResults; pos++ {
		added := false
		for _, list := range lists {
			if pos < len(list) {
				out = append(out, list[pos])
				added = true
				if len(out) >= maxResults {
					break
				}
			}
		}
		if !added {
			break
		}
	}
	return out, errs, anyMore
}

func pluginStreamURL(pluginID, itemID string) string {
	return "/api/stream/plugin?plugin=" + url.QueryEscape(pluginID) + "&id=" + url.QueryEscape(itemID)
}

// PluginStreamURL builds the local proxied stream URL for a plugin track.
func PluginStreamURL(pluginID, itemID string) string {
	return pluginStreamURL(pluginID, itemID)
}

// Plugin returns metadata for one installed plugin.
func (m *Manager) Plugin(id string) (PluginInfo, bool) {
	rec, ok := m.recordByID(id)
	if !ok {
		return PluginInfo{}, false
	}
	return m.infoFromRecord(rec), true
}

func idValue(value any) string {
	switch v := value.(type) {
	case string:
		return strings.TrimSpace(v)
	case float64:
		if v == float64(int64(v)) {
			return strconv.FormatInt(int64(v), 10)
		}
		return strconv.FormatFloat(v, 'f', -1, 64)
	case int:
		return strconv.Itoa(v)
	case int64:
		return strconv.FormatInt(v, 10)
	case json.Number:
		return v.String()
	}
	return ""
}

func stringValue(value any) string {
	if s, ok := value.(string); ok {
		return strings.TrimSpace(s)
	}
	return ""
}

func cleanDisplayText(value string) string {
	return strings.Join(strings.Fields(strings.TrimSpace(value)), " ")
}

func numberValue(value any) float64 {
	switch v := value.(type) {
	case float64:
		return v
	case int:
		return float64(v)
	case int64:
		return float64(v)
	case json.Number:
		f, _ := v.Float64()
		return f
	case string:
		f, _ := strconv.ParseFloat(strings.TrimSpace(v), 64)
		return f
	}
	return 0
}

func (m *Manager) tracksFromSearch(rec pluginRecord, raw any) []model.Track {
	var items []any
	switch value := raw.(type) {
	case map[string]any:
		switch data := value["data"].(type) {
		case []any:
			items = data
		case map[string]any: // some plugins accidentally double-wrap
			if inner, ok := data["data"].([]any); ok {
				items = inner
			}
		}
	case []any:
		items = value
	}
	out := make([]model.Track, 0, len(items))
	for _, rawItem := range items {
		item, ok := rawItem.(map[string]any)
		if !ok {
			continue
		}
		itemCopy := cloneAnyMap(item)
		itemID := idValue(itemCopy["id"])
		if itemID == "" {
			continue
		}
		itemCopy["id"] = itemID
		title := cleanDisplayText(firstNonEmptyLocal(stringValue(itemCopy["title"]), stringValue(itemCopy["name"]), itemID))
		artist := cleanDisplayText(firstNonEmptyLocal(stringValue(itemCopy["artist"]), stringValue(itemCopy["singer"]), stringValue(itemCopy["author"])))
		album := cleanDisplayText(stringValue(itemCopy["album"]))
		duration := numberValue(itemCopy["duration"])
		cover := strings.TrimSpace(firstNonEmptyLocal(stringValue(itemCopy["artwork"]), stringValue(itemCopy["cover"]), stringValue(itemCopy["pic"])))
		track := model.Track{
			ID:         "plugin:" + rec.ID + ":" + itemID,
			Type:       "online",
			Source:     "plugin:" + rec.ID,
			PluginID:   rec.ID,
			RemoteID:   itemID,
			Provider:   firstNonEmptyLocal(rec.Name, rec.Platform),
			Title:      title,
			Artist:     artist,
			Album:      album,
			Duration:   duration,
			Cover:      cover,
			StreamURL:  pluginStreamURL(rec.ID, itemID),
			PluginItem: itemCopy,
		}
		m.cacheItem(rec.ID, itemID, itemCopy)
		out = append(out, track)
	}
	return out
}

func cloneAnyMap(in map[string]any) map[string]any {
	out := make(map[string]any, len(in))
	for key, value := range in {
		out[key] = cloneAny(value)
	}
	return out
}

func cloneAny(value any) any {
	switch v := value.(type) {
	case map[string]any:
		return cloneAnyMap(v)
	case []any:
		out := make([]any, len(v))
		for i := range v {
			out[i] = cloneAny(v[i])
		}
		return out
	default:
		return v
	}
}

func (m *Manager) cacheItem(pluginID, itemID string, item map[string]any) {
	if pluginID == "" || itemID == "" {
		return
	}
	key := pluginID + "\x00" + itemID
	m.itemMu.Lock()
	defer m.itemMu.Unlock()
	if _, exists := m.items[key]; !exists {
		m.itemOrder = append(m.itemOrder, key)
		if len(m.itemOrder) > pluginItemCacheLimit {
			oldest := m.itemOrder[0]
			m.itemOrder = m.itemOrder[1:]
			delete(m.items, oldest)
		}
	}
	m.items[key] = cloneAnyMap(item)
}

func (m *Manager) cachedItem(pluginID, itemID string) map[string]any {
	key := pluginID + "\x00" + itemID
	m.itemMu.Lock()
	defer m.itemMu.Unlock()
	if item := m.items[key]; item != nil {
		return cloneAnyMap(item)
	}
	return nil
}

func (m *Manager) clearItems(pluginID string) {
	prefix := pluginID + "\x00"
	m.itemMu.Lock()
	defer m.itemMu.Unlock()
	for key := range m.items {
		if strings.HasPrefix(key, prefix) {
			delete(m.items, key)
		}
	}
	order := m.itemOrder[:0]
	for _, key := range m.itemOrder {
		if !strings.HasPrefix(key, prefix) {
			order = append(order, key)
		}
	}
	m.itemOrder = order
}

// CacheItem remembers a plugin music item so stream requests can recover extra
// plugin-specific fields.
func (m *Manager) CacheItem(pluginID, itemID string, item map[string]any) {
	m.cacheItem(pluginID, itemID, item)
}

func (m *Manager) clearMediaCache(pluginID string) {
	prefix := pluginID + "\x00"
	m.mediaMu.Lock()
	for key := range m.mediaCache {
		if strings.HasPrefix(key, prefix) {
			delete(m.mediaCache, key)
		}
	}
	m.mediaMu.Unlock()
}

func (m *Manager) trackItem(track model.Track, rec pluginRecord) map[string]any {
	if len(track.PluginItem) > 0 {
		item := cloneAnyMap(track.PluginItem)
		ensureItemFields(item, track, rec)
		m.cacheItem(rec.ID, track.RemoteID, item)
		return item
	}
	if item := m.cachedItem(rec.ID, track.RemoteID); item != nil {
		ensureItemFields(item, track, rec)
		return item
	}
	item := map[string]any{}
	ensureItemFields(item, track, rec)
	m.cacheItem(rec.ID, track.RemoteID, item)
	return item
}

func ensureItemFields(item map[string]any, track model.Track, rec pluginRecord) {
	if idValue(item["id"]) == "" && track.RemoteID != "" {
		item["id"] = track.RemoteID
	}
	if stringValue(item["title"]) == "" && track.Title != "" {
		item["title"] = track.Title
	}
	if stringValue(item["artist"]) == "" && track.Artist != "" {
		item["artist"] = track.Artist
	}
	if stringValue(item["album"]) == "" && track.Album != "" {
		item["album"] = track.Album
	}
	if stringValue(item["artwork"]) == "" && track.Cover != "" {
		item["artwork"] = track.Cover
	}
	if stringValue(item["platform"]) == "" {
		item["platform"] = firstNonEmptyLocal(rec.Platform, rec.Name)
	}
}

func parseMediaSource(raw any, rec pluginRecord) (MediaSource, error) {
	result, ok := raw.(map[string]any)
	if !ok || result == nil {
		return MediaSource{}, errors.New("插件未返回播放地址")
	}
	rawURL := strings.TrimSpace(stringValue(result["url"]))
	if rawURL == "" {
		return MediaSource{}, errors.New("插件未返回可用的播放地址")
	}
	if strings.HasPrefix(rawURL, "//") {
		if parsed, err := url.Parse(rec.URL); err == nil {
			rawURL = parsed.Scheme + ":" + rawURL
		}
	} else if strings.HasPrefix(rawURL, "/") {
		if base, err := url.Parse(rec.URL); err == nil {
			if ref, err := url.Parse(rawURL); err == nil {
				rawURL = base.ResolveReference(ref).String()
			}
		}
	}
	headers := make(map[string]string)
	if rawHeaders, ok := result["headers"].(map[string]any); ok {
		for key, value := range rawHeaders {
			if str := strings.TrimSpace(idValue(value)); str != "" {
				headers[key] = str
			} else if s, ok := value.(string); ok && strings.TrimSpace(s) != "" {
				headers[key] = strings.TrimSpace(s)
			}
		}
	}
	userAgent := strings.TrimSpace(stringValue(result["userAgent"]))
	if userAgent == "" {
		userAgent = headers["user-agent"]
		if userAgent == "" {
			userAgent = headers["User-Agent"]
		}
	}
	return MediaSource{
		URL:       rawURL,
		Headers:   headers,
		UserAgent: userAgent,
		Quality:   firstNonEmptyLocal(stringValue(result["quality"]), "standard"),
	}, nil
}

// Resolve asks a plugin for a playable URL for track.
func (m *Manager) Resolve(ctx context.Context, track model.Track, quality string) (MediaSource, error) {
	pluginID := strings.TrimSpace(track.PluginID)
	if pluginID == "" && strings.HasPrefix(track.Source, "plugin:") {
		pluginID = strings.TrimPrefix(track.Source, "plugin:")
	}
	if pluginID == "" {
		return MediaSource{}, errors.New("歌曲缺少插件来源")
	}
	rec, ok := m.recordByID(pluginID)
	if !ok {
		return MediaSource{}, errors.New("插件不存在或已移除")
	}
	if !rec.Enabled {
		return MediaSource{}, fmt.Errorf("插件「%s」已停用", rec.Name)
	}
	if strings.TrimSpace(quality) == "" {
		quality = "standard"
	}
	itemID := strings.TrimSpace(track.RemoteID)
	if itemID == "" {
		itemID = idValue(track.PluginItem["id"])
	}
	if itemID == "" {
		return MediaSource{}, errors.New("歌曲缺少插件歌曲 ID")
	}
	item := m.trackItem(track, rec)
	cacheKey := pluginID + "\x00" + itemID + "\x00" + quality
	m.mediaMu.Lock()
	if entry, ok := m.mediaCache[cacheKey]; ok && entry.source.URL != "" && entry.expires.After(m.now()) {
		source := entry.source
		source.Headers = cloneStringMap(entry.source.Headers)
		m.mediaMu.Unlock()
		return source, nil
	}
	m.mediaMu.Unlock()

	runner, err := m.runnerFor(pluginID)
	if err != nil {
		return MediaSource{}, err
	}
	callCtx, cancel := context.WithTimeout(ctx, pluginCallTimeout)
	defer cancel()
	raw, err := runner.Call(callCtx, "getMediaSource", item, quality)
	if err != nil {
		return MediaSource{}, fmt.Errorf("插件「%s」获取播放地址失败: %w", rec.Name, err)
	}
	source, err := parseMediaSource(raw, rec)
	if err != nil {
		return MediaSource{}, fmt.Errorf("插件「%s」: %w", rec.Name, err)
	}
	m.mediaMu.Lock()
	m.mediaCache[cacheKey] = mediaCacheEntry{source: source, expires: m.now().Add(pluginMediaTTL)}
	m.mediaMu.Unlock()
	return source, nil
}

func sourceHost(source MediaSource) string {
	for key, value := range source.Headers {
		if strings.EqualFold(strings.TrimSpace(key), "host") {
			return strings.TrimSpace(value)
		}
	}
	return ""
}

func pluginHeaders(source MediaSource) http.Header {
	headers := make(http.Header)
	for key, value := range source.Headers {
		if strings.EqualFold(key, "accept-encoding") || strings.EqualFold(key, "content-length") ||
			strings.EqualFold(key, "host") || strings.EqualFold(key, "range") {
			continue
		}
		if strings.TrimSpace(value) != "" {
			headers.Set(key, value)
		}
	}
	if source.UserAgent != "" {
		headers.Set("User-Agent", source.UserAgent)
	} else if headers.Get("User-Agent") == "" {
		headers.Set("User-Agent", defaultPluginUA)
	}
	headers.Set("Accept", "*/*")
	headers.Set("Accept-Encoding", "identity")
	return headers
}

func reusablePluginDownload(destDir, baseName string) string {
	for _, ext := range audioExts {
		candidate := filepath.Join(destDir, baseName+ext)
		if info, err := os.Stat(candidate); err == nil && info.Mode().IsRegular() && info.Size() > 0 {
			return candidate
		}
	}
	return ""
}

func audioExtForPlugin(contentType, rawURL string) string {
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
	}
	if u, err := url.Parse(rawURL); err == nil {
		switch strings.ToLower(filepath.Ext(u.Path)) {
		case ".flac":
			return ".flac"
		case ".m4a", ".m4s", ".mp4":
			return ".m4a"
		case ".wav":
			return ".wav"
		case ".ogg", ".oga", ".opus":
			return ".ogg"
		}
	}
	return ".mp3"
}

// DownloadTrack resolves a plugin track and saves its audio bytes under
// destDir, returning the saved path.
func (m *Manager) DownloadTrack(ctx context.Context, track model.Track, destDir, baseName string) (string, error) {
	destDir = strings.TrimSpace(destDir)
	if destDir == "" {
		return "", errors.New("缺少下载目录")
	}
	baseName = strings.TrimSpace(baseName)
	if baseName == "" {
		baseName = "plugin-" + strings.TrimSpace(track.RemoteID)
	}
	if baseName == "." || baseName == ".." || strings.ContainsAny(baseName, `/\`) {
		return "", errors.New("无效的下载文件名")
	}
	if err := os.MkdirAll(destDir, 0o755); err != nil {
		return "", fmt.Errorf("创建下载目录失败: %w", err)
	}
	if existing := reusablePluginDownload(destDir, baseName); existing != "" {
		return existing, nil
	}
	client := m.httpClient()
	var lastErr error
	for attempt := 0; attempt < 2; attempt++ {
		if err := ctx.Err(); err != nil {
			return "", err
		}
		source, err := m.Resolve(ctx, track, "standard")
		if err != nil {
			return "", err
		}
		req, err := http.NewRequestWithContext(ctx, http.MethodGet, source.URL, nil)
		if err != nil {
			return "", err
		}
		req.Header = pluginHeaders(source)
		if host := sourceHost(source); host != "" {
			req.Host = host
		}
		resp, err := client.Do(req)
		if err != nil {
			lastErr = fmt.Errorf("下载插件音频失败: %w", err)
			if attempt == 0 {
				m.invalidateMedia(track)
				continue
			}
			return "", lastErr
		}
		if (resp.StatusCode == http.StatusForbidden || resp.StatusCode == http.StatusNotFound || resp.StatusCode == http.StatusGone) && attempt == 0 {
			_ = resp.Body.Close()
			m.invalidateMedia(track)
			lastErr = fmt.Errorf("下载插件音频失败: HTTP %d", resp.StatusCode)
			continue
		}
		if resp.StatusCode != http.StatusOK && resp.StatusCode != http.StatusPartialContent {
			_ = resp.Body.Close()
			return "", fmt.Errorf("下载插件音频失败: HTTP %d", resp.StatusCode)
		}
		contentType := strings.ToLower(resp.Header.Get("Content-Type"))
		if strings.Contains(contentType, "mpegurl") || strings.Contains(strings.ToLower(source.URL), ".m3u8") {
			_ = resp.Body.Close()
			return "", errors.New("插件返回的是流媒体播放列表，暂不支持直接下载")
		}
		if strings.Contains(contentType, "text/html") || strings.Contains(contentType, "application/json") {
			_ = resp.Body.Close()
			return "", errors.New("插件返回的不是可下载的音频")
		}
		ext := audioExtForPlugin(contentType, source.URL)
		target := filepath.Join(destDir, baseName+ext)
		tmp, err := os.CreateTemp(destDir, ".plugin-download-*.tmp")
		if err != nil {
			_ = resp.Body.Close()
			return "", fmt.Errorf("创建下载临时文件失败: %w", err)
		}
		tmpName := tmp.Name()
		written, copyErr := io.Copy(tmp, io.LimitReader(resp.Body, maxPluginDownload+1))
		_ = resp.Body.Close()
		if copyErr != nil {
			_ = tmp.Close()
			_ = os.Remove(tmpName)
			if ctx.Err() != nil {
				return "", ctx.Err()
			}
			lastErr = fmt.Errorf("下载插件音频失败: %w", copyErr)
			if attempt == 0 {
				m.invalidateMedia(track)
				continue
			}
			return "", lastErr
		}
		if err := tmp.Close(); err != nil {
			_ = os.Remove(tmpName)
			return "", fmt.Errorf("保存下载文件失败: %w", err)
		}
		if written <= 0 {
			_ = os.Remove(tmpName)
			return "", errors.New("下载到的音频为空")
		}
		if written > maxPluginDownload {
			_ = os.Remove(tmpName)
			return "", fmt.Errorf("下载文件超过大小限制（%d MB）", maxPluginDownload>>20)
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
	return "", errors.New("下载插件音频失败")
}

func (m *Manager) invalidateMedia(track model.Track) {
	pluginID := strings.TrimSpace(track.PluginID)
	if pluginID == "" && strings.HasPrefix(track.Source, "plugin:") {
		pluginID = strings.TrimPrefix(track.Source, "plugin:")
	}
	prefix := pluginID + "\x00" + strings.TrimSpace(track.RemoteID) + "\x00"
	m.mediaMu.Lock()
	for key := range m.mediaCache {
		if strings.HasPrefix(key, prefix) {
			delete(m.mediaCache, key)
		}
	}
	m.mediaMu.Unlock()
}

func (m *Manager) resolveTrackForStream(ctx context.Context, pluginID, itemID string) (model.Track, error) {
	rec, ok := m.recordByID(pluginID)
	if !ok {
		return model.Track{}, errors.New("插件不存在或已移除")
	}
	item := m.cachedItem(pluginID, itemID)
	if item == nil {
		item = map[string]any{"id": itemID, "platform": firstNonEmptyLocal(rec.Platform, rec.Name)}
		if runner, err := m.runnerFor(pluginID); err == nil {
			if res, callErr := runner.Call(ctx, "getMusicInfo", item); callErr == nil {
				if info, ok := res.(map[string]any); ok {
					for key, value := range info {
						item[key] = value
					}
				}
			}
		}
		item["id"] = itemID
		m.cacheItem(pluginID, itemID, item)
	}
	track := model.Track{
		PluginID:   pluginID,
		RemoteID:   itemID,
		PluginItem: item,
		Source:     "plugin:" + pluginID,
	}
	return track, nil
}

// Stream proxies a plugin audio source, forwarding Range requests so both the
// browser audio element and Xiaomi speakers can seek or start playback.
func (m *Manager) Stream(w http.ResponseWriter, r *http.Request, pluginID, itemID string) {
	pluginID = strings.TrimSpace(pluginID)
	itemID = strings.TrimSpace(itemID)
	if pluginID == "" || itemID == "" {
		http.Error(w, "缺少插件或歌曲 ID", http.StatusBadRequest)
		return
	}
	client := m.httpClient()
	for attempt := 0; attempt < 2; attempt++ {
		track, err := m.resolveTrackForStream(r.Context(), pluginID, itemID)
		if err != nil {
			http.Error(w, err.Error(), http.StatusBadGateway)
			return
		}
		if attempt > 0 {
			m.invalidateMedia(track)
		}
		source, err := m.Resolve(r.Context(), track, "standard")
		if err != nil {
			http.Error(w, err.Error(), http.StatusBadGateway)
			return
		}
		upReq, err := http.NewRequestWithContext(r.Context(), r.Method, source.URL, nil)
		if err != nil {
			http.Error(w, err.Error(), http.StatusBadGateway)
			return
		}
		upReq.Header = pluginHeaders(source)
		if host := sourceHost(source); host != "" {
			upReq.Host = host
		}
		if rangeHeader := r.Header.Get("Range"); rangeHeader != "" {
			upReq.Header.Set("Range", rangeHeader)
		}
		resp, err := client.Do(upReq)
		if err != nil {
			http.Error(w, "获取插件音频失败: "+err.Error(), http.StatusBadGateway)
			return
		}
		if (resp.StatusCode == http.StatusForbidden || resp.StatusCode == http.StatusNotFound || resp.StatusCode == http.StatusGone) && attempt == 0 {
			_ = resp.Body.Close()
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
	http.Error(w, "插件音频不可用", http.StatusBadGateway)
}
