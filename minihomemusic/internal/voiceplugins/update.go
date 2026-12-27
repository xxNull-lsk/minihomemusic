package voiceplugins

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"path"
	"strings"
	"time"

	"minihomemusic/internal/updater"
)

var (
	// ErrUpdateCheckURLMissing is returned when a plugin script does not
	// declare update_check_url.
	ErrUpdateCheckURLMissing = errors.New("插件脚本未声明 update_check_url")
	// ErrNoUpdateAvailable is returned when a plugin is already up to date.
	ErrNoUpdateAvailable = errors.New("语音插件已是最新版本")
)

const (
	updateCheckTimeout = 30 * time.Second
	maxUpdateManifest  = 1 << 20
	maxUpdateURLRunes  = 2048
)

// UpdateCheckResult describes whether a newer voice plugin version exists.
type UpdateCheckResult struct {
	PluginID        string `json:"plugin_id"`
	CurrentVersion  string `json:"current_version,omitempty"`
	LatestVersion   string `json:"latest_version,omitempty"`
	UpdateAvailable bool   `json:"update_available"`
	Builtin         bool   `json:"builtin,omitempty"`
	UpdateCheckURL  string `json:"update_check_url,omitempty"`
	Notes           string `json:"notes,omitempty"`
}

type pluginUpdate struct {
	result   UpdateCheckResult
	script   string
	fileName string
}

func comparePluginVersions(latest, current string) int {
	return updater.CompareVersions(updater.NormalizeVersion(latest), updater.NormalizeVersion(current))
}

func normalizeUpdateCheckURL(raw string) (string, error) {
	value := strings.TrimSpace(raw)
	if value == "" {
		return "", nil
	}
	if len([]rune(value)) > maxUpdateURLRunes {
		return "", errors.New("版本检查 URL 过长")
	}
	u, err := url.Parse(value)
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
		return "", errors.New("版本检查 URL 需以 http:// 或 https:// 开头")
	}
	return value, nil
}

func resolveUpdateURL(baseURL, ref string) (string, error) {
	ref = strings.TrimSpace(ref)
	if ref == "" {
		return "", errors.New("版本信息缺少新版本脚本地址")
	}
	refURL, err := url.Parse(ref)
	if err != nil {
		return "", errors.New("版本信息中的下载地址无效")
	}
	if !refURL.IsAbs() {
		base, err := url.Parse(baseURL)
		if err != nil {
			return "", errors.New("版本检查 URL 无效")
		}
		refURL = base.ResolveReference(refURL)
	}
	if (refURL.Scheme != "http" && refURL.Scheme != "https") || refURL.Host == "" {
		return "", errors.New("版本脚本下载地址需以 http:// 或 https:// 开头")
	}
	return refURL.String(), nil
}

func withUpdateTimeout(ctx context.Context) (context.Context, context.CancelFunc) {
	if ctx == nil {
		ctx = context.Background()
	}
	if _, ok := ctx.Deadline(); ok {
		return context.WithCancel(ctx)
	}
	return context.WithTimeout(ctx, updateCheckTimeout)
}

func (m *Manager) fetchUpdateResource(ctx context.Context, rawURL string, limit int64) ([]byte, string, error) {
	u, err := url.Parse(rawURL)
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
		return nil, "", errors.New("地址需以 http:// 或 https:// 开头")
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, rawURL, nil)
	if err != nil {
		return nil, "", errors.New("地址无效")
	}
	req.Header.Set("User-Agent", "MiniHomeMusic-VoicePlugin")
	req.Header.Set("Accept", "application/json, application/javascript, text/javascript, */*")
	resp, err := m.httpClient().Do(req)
	if err != nil {
		return nil, "", err
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return nil, "", fmt.Errorf("服务器返回 HTTP %d", resp.StatusCode)
	}
	data, err := io.ReadAll(io.LimitReader(resp.Body, limit+1))
	if err != nil {
		return nil, "", err
	}
	if int64(len(data)) > limit {
		if limit == MaxScriptBytes {
			return nil, "", fmt.Errorf("语音插件脚本过大（最多 %d KB）", MaxScriptBytes/1024)
		}
		return nil, "", errors.New("响应内容过大")
	}
	return data, resp.Header.Get("Content-Type"), nil
}

func (m *Manager) fetchPluginUpdate(ctx context.Context, info PluginInfo) (pluginUpdate, error) {
	checkURL := strings.TrimSpace(info.UpdateCheckURL)
	if checkURL == "" {
		return pluginUpdate{}, ErrUpdateCheckURLMissing
	}
	data, _, err := m.fetchUpdateResource(ctx, checkURL, maxUpdateManifest)
	if err != nil {
		return pluginUpdate{}, fmt.Errorf("检查更新失败: %w", err)
	}
	trimmed := bytes.TrimSpace(data)
	script := ""
	fileName := ""
	manifestVersion := ""
	notes := ""

	if len(trimmed) > 0 && trimmed[0] == '{' {
		var manifest struct {
			Version     string `json:"version"`
			URL         string `json:"url"`
			DownloadURL string `json:"download_url"`
			ScriptURL   string `json:"script_url"`
			Script      string `json:"script"`
			FileName    string `json:"file_name"`
			Notes       string `json:"notes"`
			Changelog   string `json:"changelog"`
		}
		if json.Unmarshal(trimmed, &manifest) == nil {
			downloadURL := firstNonEmpty(manifest.URL, manifest.DownloadURL, manifest.ScriptURL)
			if strings.TrimSpace(manifest.Version) != "" ||
				strings.TrimSpace(manifest.Script) != "" ||
				strings.TrimSpace(downloadURL) != "" {
				manifestVersion = strings.TrimSpace(manifest.Version)
				fileName = sanitizeFileName(manifest.FileName, "")
				notes = firstNonEmpty(strings.TrimSpace(manifest.Notes), strings.TrimSpace(manifest.Changelog))
				if strings.TrimSpace(manifest.Script) != "" {
					script = manifest.Script
				} else {
					resolved, err := resolveUpdateURL(checkURL, downloadURL)
					if err != nil {
						return pluginUpdate{}, err
					}
					scriptBytes, _, err := m.fetchUpdateResource(ctx, resolved, MaxScriptBytes)
					if err != nil {
						return pluginUpdate{}, fmt.Errorf("下载新版本失败: %w", err)
					}
					script = string(scriptBytes)
					if fileName == "" {
						if u, err := url.Parse(resolved); err == nil {
							base := path.Base(u.Path)
							lower := strings.ToLower(base)
							if strings.HasSuffix(lower, ".js") || strings.HasSuffix(lower, ".cjs") {
								fileName = base
							}
						}
					}
				}
			}
		}
	}
	if script == "" {
		script = string(trimmed)
	}
	if strings.TrimSpace(script) == "" {
		return pluginUpdate{}, errors.New("版本检查地址返回内容为空")
	}
	if len(script) > MaxScriptBytes {
		return pluginUpdate{}, fmt.Errorf("语音插件脚本过大（最多 %d KB）", MaxScriptBytes/1024)
	}
	fallback := fallbackPluginName(firstNonEmpty(fileName, info.FileName), info.ID)
	rt, compileErr := compilePluginRuntime(info.ID, fallback, script, m.logger, cloneStringMap(info.VariableValues))
	if compileErr != nil {
		return pluginUpdate{}, fmt.Errorf("新版本插件脚本无法加载: %w", compileErr)
	}
	latestVersion := strings.TrimSpace(rt.meta.Version)
	if latestVersion == "" {
		latestVersion = manifestVersion
	}
	if latestVersion == "" {
		return pluginUpdate{}, errors.New("无法从新版本脚本中读取版本号")
	}
	return pluginUpdate{
		result: UpdateCheckResult{
			PluginID:        info.ID,
			CurrentVersion:  info.Version,
			LatestVersion:   latestVersion,
			UpdateAvailable: comparePluginVersions(latestVersion, info.Version) > 0,
			UpdateCheckURL:  checkURL,
			Notes:           notes,
		},
		script:   script,
		fileName: fileName,
	}, nil
}

// CheckUpdate reports whether a newer version is available for a plugin.
// Built-in plugins are compared against the bundled script version; user
// plugins fetch the update_check_url declared in their script.
func (m *Manager) CheckUpdate(ctx context.Context, id string) (UpdateCheckResult, error) {
	id = strings.TrimSpace(id)
	info, ok := m.Get(id)
	if !ok {
		return UpdateCheckResult{}, ErrPluginNotFound
	}
	if builtin, ok := builtinByID(id); ok {
		return UpdateCheckResult{
			PluginID:        id,
			CurrentVersion:  info.Version,
			LatestVersion:   builtin.Version,
			UpdateAvailable: comparePluginVersions(builtin.Version, info.Version) > 0,
			Builtin:         true,
		}, nil
	}
	if strings.TrimSpace(info.UpdateCheckURL) == "" {
		return UpdateCheckResult{}, ErrUpdateCheckURLMissing
	}
	ctx, cancel := withUpdateTimeout(ctx)
	defer cancel()
	upd, err := m.fetchPluginUpdate(ctx, info)
	if err != nil {
		return UpdateCheckResult{}, err
	}
	return upd.result, nil
}

// Upgrade installs the newer version of a built-in or user plugin while
// preserving its enabled state, configuration values and installation time.
func (m *Manager) Upgrade(ctx context.Context, id string) (PluginInfo, error) {
	id = strings.TrimSpace(id)
	info, ok := m.Get(id)
	if !ok {
		return PluginInfo{}, ErrPluginNotFound
	}
	if builtin, ok := builtinByID(id); ok {
		if comparePluginVersions(builtin.Version, info.Version) <= 0 {
			return PluginInfo{}, ErrNoUpdateAvailable
		}
		return m.applyPluginScript(id, "", builtin.Script)
	}
	if strings.TrimSpace(info.UpdateCheckURL) == "" {
		return PluginInfo{}, ErrUpdateCheckURLMissing
	}
	ctx, cancel := withUpdateTimeout(ctx)
	defer cancel()
	upd, err := m.fetchPluginUpdate(ctx, info)
	if err != nil {
		return PluginInfo{}, err
	}
	if !upd.result.UpdateAvailable {
		return PluginInfo{}, ErrNoUpdateAvailable
	}
	return m.applyPluginScript(id, upd.fileName, upd.script)
}

// AutoUpgradeBuiltins upgrades installed built-in plugins whose bundled version
// is newer than the installed script. Removed built-in plugins are not
// resurrected.
func (m *Manager) AutoUpgradeBuiltins() []PluginInfo {
	type target struct {
		id       string
		previous string
		builtin  builtinPlugin
	}
	m.mu.RLock()
	targets := make([]target, 0)
	for _, rec := range m.records {
		builtin, ok := builtinByID(rec.ID)
		if !ok {
			continue
		}
		installed := ""
		if rt := m.runtimes[rec.ID]; rt != nil {
			installed = rt.meta.Version
		}
		if comparePluginVersions(builtin.Version, installed) <= 0 {
			continue
		}
		targets = append(targets, target{id: rec.ID, previous: installed, builtin: builtin})
	}
	m.mu.RUnlock()

	upgraded := make([]PluginInfo, 0, len(targets))
	for _, item := range targets {
		info, err := m.applyPluginScript(item.id, "", item.builtin.Script)
		if err != nil {
			m.logger.Warn("自动升级内置语音插件失败", "id", item.id, "error", err.Error())
			continue
		}
		m.logger.Info("已自动升级内置语音插件",
			"id", info.ID, "name", info.Name, "from", item.previous, "to", info.Version)
		upgraded = append(upgraded, info)
	}
	return upgraded
}

func (m *Manager) applyPluginScript(id, fileName, script string) (PluginInfo, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	index := -1
	for i, rec := range m.records {
		if rec.ID == id {
			index = i
			break
		}
	}
	if index < 0 {
		return PluginInfo{}, ErrPluginNotFound
	}
	rec := m.records[index]
	previousRuntime := m.runtimes[id]
	previousScript := ""
	if previousRuntime != nil {
		previousScript = previousRuntime.script
	}
	previousUpdated := rec.UpdatedAt
	previousFileName := rec.FileName
	nextFileName := previousFileName
	if name := strings.TrimSpace(fileName); name != "" {
		nextFileName = sanitizeFileName(name, previousFileName)
	}
	fallback := fallbackPluginName(nextFileName, id)
	rt, compileErr := compilePluginRuntime(id, fallback, script, m.logger, cloneStringMap(rec.VariableValues))
	if compileErr != nil {
		return PluginInfo{}, compileErr
	}
	if err := writeFileAtomic(m.scriptPath(id), []byte(script), 0o600); err != nil {
		return PluginInfo{}, err
	}
	rec.FileName = nextFileName
	rec.UpdatedAt = m.now()
	m.runtimes[id] = rt
	if err := m.saveIndexLocked(); err != nil {
		rec.FileName = previousFileName
		rec.UpdatedAt = previousUpdated
		m.runtimes[id] = previousRuntime
		if previousScript != "" {
			_ = writeFileAtomic(m.scriptPath(id), []byte(previousScript), 0o600)
		}
		return PluginInfo{}, err
	}
	return m.infoLocked(rec, rt), nil
}
