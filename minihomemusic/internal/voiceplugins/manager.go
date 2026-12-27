// Package voiceplugins implements native user-provided JavaScript voice
// command plugins. Scripts run in isolated goja VMs and receive explicit
// helpers for running external programs and calling HTTP APIs.
package voiceplugins

import (
	"context"
	"crypto/rand"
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
	"regexp"
	"sort"
	"strings"
	"sync"
	"time"

	"minihomemusic/internal/mihome"
	"minihomemusic/internal/redact"
)

const (
	MaxScriptBytes       = 256 << 10
	defaultTimeout       = 30 * time.Second
	maxTimeout           = 300 * time.Second
	maxInputTimeout      = 300 * time.Second
	maxOutputBytes       = 1 << 20
	maxHTTPResponseBytes = 4 << 20
)

var (
	ErrPluginNotFound       = errors.New("语音插件不存在")
	ErrConfigActionNotFound = errors.New("语音插件不支持该配置操作")
	ErrNotBuiltinPlugin     = errors.New("不是内置语音插件")
	validPluginID           = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$`)
)

// DeviceInfo is the safe device subset passed to voice plugin handlers.
type DeviceInfo struct {
	DID      string `json:"did"`
	DeviceID string `json:"device_id,omitempty"`
	Name     string `json:"name,omitempty"`
	Hardware string `json:"hardware,omitempty"`
}

// CommandInfo describes one voice command exported by a plugin.
type CommandInfo struct {
	ID          string   `json:"id"`
	Description string   `json:"description,omitempty"`
	Match       string   `json:"match,omitempty"`
	Examples    []string `json:"examples,omitempty"`
}

// UserVariable describes one plugin-defined configuration variable exposed
// through ctx.config when a command executes.
type UserVariable struct {
	Key   string `json:"key"`
	Name  string `json:"name,omitempty"`
	Hint  string `json:"hint,omitempty"`
	Type  string `json:"type,omitempty"`
	Group string `json:"group,omitempty"`
}

// HelpSection is one titled group of user-facing help items.
type HelpSection struct {
	Title string   `json:"title"`
	Items []string `json:"items,omitempty"`
}

// HelpInfo is optional user-facing documentation supplied by a plugin.
type HelpInfo struct {
	Intro    string        `json:"intro,omitempty"`
	Sections []HelpSection `json:"sections,omitempty"`
}

// PluginInfo is the public metadata of an installed voice plugin.
type PluginInfo struct {
	ID              string            `json:"id"`
	Name            string            `json:"name"`
	Version         string            `json:"version,omitempty"`
	Author          string            `json:"author,omitempty"`
	Description     string            `json:"description,omitempty"`
	Help            *HelpInfo         `json:"help,omitempty"`
	FileName        string            `json:"file_name,omitempty"`
	Enabled         bool              `json:"enabled"`
	Commands        []CommandInfo     `json:"commands"`
	Variables       []UserVariable    `json:"variables,omitempty"`
	VariableValues  map[string]string `json:"variable_values,omitempty"`
	ConfigActions   []string          `json:"config_actions,omitempty"`
	Script          string            `json:"script,omitempty"`
	Error           string            `json:"error,omitempty"`
	InstalledAt     time.Time         `json:"installed_at"`
	UpdatedAt       time.Time         `json:"updated_at"`
	Builtin         bool              `json:"builtin,omitempty"`
	BuiltinVersion  string            `json:"builtin_version,omitempty"`
	LatestVersion   string            `json:"latest_version,omitempty"`
	UpdateAvailable bool              `json:"update_available,omitempty"`
	UpdateCheckURL  string            `json:"update_check_url,omitempty"`
}

// ExecResult is the outcome of matching/executing a voice query.
type ExecResult struct {
	Matched    bool   `json:"matched"`
	PluginID   string `json:"plugin_id,omitempty"`
	PluginName string `json:"plugin_name,omitempty"`
	CommandID  string `json:"command_id,omitempty"`
	Result     string `json:"result,omitempty"`
	Error      string `json:"error,omitempty"`
	Hint       string `json:"hint,omitempty"`
}

// RunOptions controls plugin selection for Run.
type RunOptions struct {
	// OnlyPluginID restricts execution to one plugin (used by the test API).
	OnlyPluginID string
	// IncludeDisabled allows testing a disabled plugin when OnlyPluginID is set.
	IncludeDisabled bool
	// OnMatched is invoked after a plugin command matches but before its
	// handler executes. The voice server uses it to cancel the speaker's own
	// native reply before running the user command.
	OnMatched func()
}

type pluginRecord struct {
	ID             string            `json:"id"`
	FileName       string            `json:"file_name,omitempty"`
	Enabled        bool              `json:"enabled"`
	VariableValues map[string]string `json:"variable_values,omitempty"`
	UpdateCheckURL string            `json:"update_check_url,omitempty"`
	InstalledAt    time.Time         `json:"installed_at"`
	UpdatedAt      time.Time         `json:"updated_at"`
}

type indexFile struct {
	Plugins        []*pluginRecord `json:"plugins"`
	SeededBuiltins []string        `json:"seeded_builtins,omitempty"`
}

// Manager owns installed voice plugin scripts, metadata and JS runtimes.
type Manager struct {
	dir        string
	indexPath  string
	sharedPath string
	logger     *slog.Logger

	mu             sync.RWMutex
	records        []*pluginRecord
	runtimes       map[string]*pluginRuntime
	seededBuiltins map[string]struct{}

	sharedMu sync.RWMutex
	shared   SharedConfig

	clientMu sync.RWMutex
	client   *http.Client

	miHomeMu sync.RWMutex
	miHome   mihome.Service

	now func() time.Time
}

// New creates a voice plugin manager rooted at dir (usually <config>/voice_plugins).
func New(dir, proxy string, logger *slog.Logger) (*Manager, error) {
	if logger == nil {
		logger = slog.New(slog.NewTextHandler(io.Discard, nil))
	}
	abs, err := filepath.Abs(dir)
	if err != nil {
		return nil, err
	}
	if err := os.MkdirAll(abs, 0o755); err != nil {
		return nil, err
	}
	_ = os.Chmod(abs, 0o700)
	m := &Manager{
		dir:            abs,
		indexPath:      filepath.Join(abs, "voice_plugins.json"),
		sharedPath:     filepath.Join(abs, "shared.json"),
		logger:         logger,
		records:        []*pluginRecord{},
		runtimes:       make(map[string]*pluginRuntime),
		seededBuiltins: make(map[string]struct{}),
		now:            time.Now,
	}
	if err := m.SetProxy(proxy); err != nil {
		return nil, err
	}
	if err := m.load(); err != nil {
		return nil, err
	}
	m.loadShared()
	m.seedBuiltins()
	return m, nil
}

// SetMiHome registers the Mi Home (MIoT) service exposed to voice plugins as
// ctx.mihome. It is optional; plugins that do not use it are unaffected.
func (m *Manager) SetMiHome(svc mihome.Service) {
	m.miHomeMu.Lock()
	m.miHome = svc
	m.miHomeMu.Unlock()
}

func (m *Manager) miHomeService() mihome.Service {
	m.miHomeMu.RLock()
	svc := m.miHome
	m.miHomeMu.RUnlock()
	return svc
}

// SetProxy configures the HTTP client used by ctx.http helpers.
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
	defer m.clientMu.RUnlock()
	return m.client
}

func (m *Manager) scriptPath(id string) string {
	return filepath.Join(m.dir, id+".js")
}

func (m *Manager) load() error {
	raw, err := os.ReadFile(m.indexPath)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return fmt.Errorf("读取语音插件索引失败: %w", err)
	}
	_ = os.Chmod(m.indexPath, 0o600)
	var idx indexFile
	if err := json.Unmarshal(raw, &idx); err != nil {
		return fmt.Errorf("解析语音插件索引失败: %w", err)
	}
	for _, id := range idx.SeededBuiltins {
		if id = strings.TrimSpace(id); id != "" {
			m.seededBuiltins[id] = struct{}{}
		}
	}
	seen := make(map[string]struct{}, len(idx.Plugins))
	for _, rec := range idx.Plugins {
		if rec == nil {
			continue
		}
		rec.ID = strings.TrimSpace(rec.ID)
		if !validPluginID.MatchString(rec.ID) {
			m.logger.Warn("忽略无效的语音插件记录", "id", rec.ID)
			continue
		}
		if _, dup := seen[rec.ID]; dup {
			continue
		}
		seen[rec.ID] = struct{}{}
		if rec.FileName != "" {
			rec.FileName = sanitizeFileName(rec.FileName, rec.ID+".js")
		}
		if rec.VariableValues == nil {
			rec.VariableValues = map[string]string{}
		}
		m.records = append(m.records, rec)
		_ = os.Chmod(m.scriptPath(rec.ID), 0o600)
		rt := m.loadRuntime(rec)
		if rt.compileErr != nil {
			m.logger.Warn("加载语音插件脚本失败",
				"id", rec.ID, "name", rt.fallbackName, "error", rt.compileErr.Error())
		}
		m.runtimes[rec.ID] = rt
	}
	return nil
}

func (m *Manager) loadRuntime(rec *pluginRecord) *pluginRuntime {
	script, err := os.ReadFile(m.scriptPath(rec.ID))
	if err != nil {
		return &pluginRuntime{
			pluginID:     rec.ID,
			fallbackName: fallbackPluginName(rec.FileName, rec.ID),
			compileErr:   fmt.Errorf("读取语音插件脚本失败: %w", err),
		}
	}
	fallback := fallbackPluginName(rec.FileName, rec.ID)
	rt, compileErr := compilePluginRuntime(rec.ID, fallback, string(script), m.logger, cloneStringMap(rec.VariableValues))
	if compileErr != nil {
		return rt
	}
	return rt
}

func fallbackPluginName(fileName, id string) string {
	base := filepath.Base(strings.ReplaceAll(strings.TrimSpace(fileName), `\`, "/"))
	if base != "" && base != "." && base != "/" {
		ext := filepath.Ext(base)
		if name := strings.TrimSpace(strings.TrimSuffix(base, ext)); name != "" {
			return name
		}
	}
	return id
}

func sanitizeFileName(fileName, fallback string) string {
	fileName = strings.TrimSpace(strings.ReplaceAll(fileName, `\`, "/"))
	if fileName != "" {
		fileName = filepath.Base(fileName)
	}
	var b strings.Builder
	for _, r := range fileName {
		if r < 0x20 || r == 0x7f {
			continue
		}
		b.WriteRune(r)
	}
	out := strings.TrimSpace(b.String())
	if out == "" || out == "." || out == "/" {
		return fallback
	}
	if len([]rune(out)) > 128 {
		runes := []rune(out)
		out = string(runes[:128])
	}
	return out
}

func generatePluginID() (string, error) {
	buf := make([]byte, 4)
	if _, err := rand.Read(buf); err != nil {
		return "", fmt.Errorf("生成语音插件 ID 失败: %w", err)
	}
	return "vp-" + hex.EncodeToString(buf), nil
}

func (m *Manager) infoLocked(rec *pluginRecord, rt *pluginRuntime) PluginInfo {
	info := PluginInfo{
		ID:             rec.ID,
		Name:           fallbackPluginName(rec.FileName, rec.ID),
		FileName:       rec.FileName,
		Enabled:        rec.Enabled,
		Commands:       []CommandInfo{},
		InstalledAt:    rec.InstalledAt,
		UpdatedAt:      rec.UpdatedAt,
		UpdateCheckURL: rec.UpdateCheckURL,
	}
	if rt != nil {
		info.Script = rt.script
		if rt.fallbackName != "" {
			info.Name = rt.fallbackName
		}
		if rt.compileErr != nil {
			info.Error = rt.compileErr.Error()
		} else {
			if rt.meta.Name != "" {
				info.Name = rt.meta.Name
			}
			info.Version = rt.meta.Version
			info.Author = rt.meta.Author
			info.Description = rt.meta.Description
			info.Help = rt.meta.Help
			info.Commands = append(info.Commands, rt.meta.Commands...)
			if len(rt.meta.Variables) > 0 {
				info.Variables = append([]UserVariable(nil), rt.meta.Variables...)
			}
			if len(rt.meta.ConfigActions) > 0 {
				info.ConfigActions = append([]string(nil), rt.meta.ConfigActions...)
			}
		}
	}
	if len(rec.VariableValues) > 0 {
		info.VariableValues = cloneStringMap(rec.VariableValues)
	}
	if builtin, ok := builtinByID(rec.ID); ok {
		info.Builtin = true
		info.BuiltinVersion = builtin.Version
		if comparePluginVersions(builtin.Version, info.Version) > 0 {
			info.UpdateAvailable = true
			info.LatestVersion = builtin.Version
		}
	}
	return info
}

// List returns all installed voice plugins in installation order.
func (m *Manager) List() []PluginInfo {
	m.mu.RLock()
	defer m.mu.RUnlock()
	out := make([]PluginInfo, 0, len(m.records))
	for _, rec := range m.records {
		out = append(out, m.infoLocked(rec, m.runtimes[rec.ID]))
	}
	return out
}

// Get returns one plugin's metadata.
func (m *Manager) Get(id string) (PluginInfo, bool) {
	id = strings.TrimSpace(id)
	m.mu.RLock()
	defer m.mu.RUnlock()
	for _, rec := range m.records {
		if rec.ID == id {
			return m.infoLocked(rec, m.runtimes[rec.ID]), true
		}
	}
	return PluginInfo{}, false
}

// Save creates a new voice plugin or updates an existing one. The script is
// compiled in an isolated VM before anything is persisted.
func (m *Manager) Save(id, fileName, script string, enabled *bool) (PluginInfo, error) {
	return m.SavePlugin(id, fileName, script, enabled, nil)
}

// SavePlugin is Save with an optional version check URL. A nil updateCheckURL
// preserves the existing value; an empty string clears it.
func (m *Manager) SavePlugin(id, fileName, script string, enabled *bool, updateCheckURL *string) (PluginInfo, error) {
	var cleanCheckURL *string
	if updateCheckURL != nil {
		value, err := normalizeUpdateCheckURL(*updateCheckURL)
		if err != nil {
			return PluginInfo{}, err
		}
		cleanCheckURL = &value
	}
	if len(script) > MaxScriptBytes {
		return PluginInfo{}, fmt.Errorf("语音插件脚本过大（最多 %d KB）", MaxScriptBytes/1024)
	}
	if strings.TrimSpace(script) == "" {
		return PluginInfo{}, errors.New("语音插件脚本不能为空")
	}
	id = strings.TrimSpace(id)
	if id != "" && !validPluginID.MatchString(id) {
		return PluginInfo{}, errors.New("语音插件 ID 无效")
	}

	m.mu.Lock()
	defer m.mu.Unlock()

	existingIndex := -1
	for i, rec := range m.records {
		if rec.ID == id {
			existingIndex = i
			break
		}
	}
	if id == "" {
		for {
			generated, err := generatePluginID()
			if err != nil {
				return PluginInfo{}, err
			}
			exists := false
			for _, rec := range m.records {
				if rec.ID == generated {
					exists = true
					break
				}
			}
			if !exists {
				id = generated
				break
			}
		}
	}

	var previous *pluginRecord
	var previousRuntime *pluginRuntime
	var previousScript string
	if existingIndex >= 0 {
		copied := *m.records[existingIndex]
		previous = &copied
		previousRuntime = m.runtimes[id]
		if previousRuntime != nil {
			previousScript = previousRuntime.script
		}
	}

	nextFileName := sanitizeFileName(fileName, "")
	if nextFileName == "" {
		if previous != nil && previous.FileName != "" {
			nextFileName = previous.FileName
		} else {
			nextFileName = id + ".js"
		}
	}
	fallback := fallbackPluginName(nextFileName, id)
	values := map[string]string{}
	if previous != nil {
		values = cloneStringMap(previous.VariableValues)
	}
	rt, compileErr := compilePluginRuntime(id, fallback, script, m.logger, values)
	if compileErr != nil {
		return PluginInfo{}, compileErr
	}

	now := m.now()
	record := &pluginRecord{
		ID:             id,
		FileName:       nextFileName,
		Enabled:        true,
		VariableValues: map[string]string{},
		InstalledAt:    now,
		UpdatedAt:      now,
	}
	if previous != nil {
		record.Enabled = previous.Enabled
		record.InstalledAt = previous.InstalledAt
		record.VariableValues = cloneStringMap(previous.VariableValues)
		record.UpdateCheckURL = previous.UpdateCheckURL
	}
	if cleanCheckURL != nil {
		record.UpdateCheckURL = *cleanCheckURL
	}
	if enabled != nil {
		record.Enabled = *enabled
	}

	if err := writeFileAtomic(m.scriptPath(id), []byte(script), 0o600); err != nil {
		return PluginInfo{}, err
	}
	if existingIndex >= 0 {
		m.records[existingIndex] = record
	} else {
		m.records = append(m.records, record)
	}
	m.runtimes[id] = rt
	if err := m.saveIndexLocked(); err != nil {
		// Roll back in-memory state and script file on index failure.
		if existingIndex >= 0 && previous != nil {
			m.records[existingIndex] = previous
			m.runtimes[id] = previousRuntime
			if previousScript != "" {
				_ = writeFileAtomic(m.scriptPath(id), []byte(previousScript), 0o600)
			}
		} else {
			m.records = m.records[:len(m.records)-1]
			delete(m.runtimes, id)
			_ = os.Remove(m.scriptPath(id))
		}
		return PluginInfo{}, err
	}
	return m.infoLocked(record, rt), nil
}

// Toggle enables or disables a voice plugin.
func (m *Manager) Toggle(id string, enabled bool) (PluginInfo, error) {
	id = strings.TrimSpace(id)
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, rec := range m.records {
		if rec.ID != id {
			continue
		}
		oldEnabled := rec.Enabled
		oldUpdated := rec.UpdatedAt
		rec.Enabled = enabled
		rec.UpdatedAt = m.now()
		if err := m.saveIndexLocked(); err != nil {
			rec.Enabled = oldEnabled
			rec.UpdatedAt = oldUpdated
			return PluginInfo{}, err
		}
		return m.infoLocked(rec, m.runtimes[rec.ID]), nil
	}
	return PluginInfo{}, ErrPluginNotFound
}

// SetVariables stores user configuration values for a voice plugin. Values are
// exposed to command handlers through ctx.config.
func (m *Manager) SetVariables(id string, values map[string]string) (PluginInfo, error) {
	id = strings.TrimSpace(id)
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, rec := range m.records {
		if rec.ID != id {
			continue
		}
		clean := make(map[string]string, len(values))
		for key, value := range values {
			key = strings.TrimSpace(key)
			if key == "" {
				continue
			}
			clean[key] = value
		}
		oldValues := rec.VariableValues
		oldUpdated := rec.UpdatedAt
		rec.VariableValues = clean
		rec.UpdatedAt = m.now()
		if err := m.saveIndexLocked(); err != nil {
			rec.VariableValues = oldValues
			rec.UpdatedAt = oldUpdated
			return PluginInfo{}, err
		}
		return m.infoLocked(rec, m.runtimes[rec.ID]), nil
	}
	return PluginInfo{}, ErrPluginNotFound
}

// RunConfigAction invokes a plugin-declared configActions function (for
// example list_devices) with the plugin's saved configuration available
// through ctx.config. Disabled plugins are allowed so they can be configured
// before enabling.
func (m *Manager) RunConfigAction(ctx context.Context, id, action string, params map[string]any) (any, error) {
	id = strings.TrimSpace(id)
	action = strings.TrimSpace(action)
	if action == "" {
		return nil, ErrConfigActionNotFound
	}
	m.mu.RLock()
	var rt *pluginRuntime
	for _, rec := range m.records {
		if rec.ID == id {
			rt = m.runtimes[rec.ID]
			break
		}
	}
	m.mu.RUnlock()
	if rt == nil {
		return nil, ErrPluginNotFound
	}
	if rt.compileErr != nil {
		return nil, errors.New(m.sanitizePluginError(id, "语音插件加载失败: "+rt.compileErr.Error()))
	}
	if rt.vm == nil {
		return nil, errors.New("语音插件运行环境不可用")
	}
	timeout := rt.meta.Timeout
	if timeout <= 0 {
		timeout = defaultTimeout
	}
	rt.mu.Lock()
	defer rt.mu.Unlock()
	runCtx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	result, err := executeConfigAction(m, rt, action, runCtx, params)
	if err != nil {
		if errors.Is(err, ErrConfigActionNotFound) {
			return nil, ErrConfigActionNotFound
		}
		return nil, errors.New(m.sanitizePluginError(id, err.Error()))
	}
	return result, nil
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

func (m *Manager) sanitizePluginError(id, text string) string {
	return redact.Text(redact.ReplaceValues(text, m.variablesFor(id)))
}

func cloneStringMap(in map[string]string) map[string]string {
	out := make(map[string]string, len(in))
	for key, value := range in {
		out[key] = value
	}
	return out
}

// Remove deletes a voice plugin and its script file.
func (m *Manager) Remove(id string) error {
	id = strings.TrimSpace(id)
	m.mu.Lock()
	defer m.mu.Unlock()
	for i, rec := range m.records {
		if rec.ID != id {
			continue
		}
		oldRecords := append([]*pluginRecord(nil), m.records...)
		oldRuntime := m.runtimes[id]
		m.records = append(m.records[:i], m.records[i+1:]...)
		delete(m.runtimes, id)
		if err := m.saveIndexLocked(); err != nil {
			m.records = oldRecords
			m.runtimes[id] = oldRuntime
			return err
		}
		if err := os.Remove(m.scriptPath(id)); err != nil && !errors.Is(err, os.ErrNotExist) {
			m.logger.Warn("删除语音插件脚本文件失败", "id", id, "error", err.Error())
		}
		return nil
	}
	return ErrPluginNotFound
}

func (m *Manager) saveIndexLocked() error {
	if m.records == nil {
		m.records = []*pluginRecord{}
	}
	seeded := make([]string, 0, len(m.seededBuiltins))
	for id := range m.seededBuiltins {
		seeded = append(seeded, id)
	}
	sort.Strings(seeded)
	data, err := json.MarshalIndent(indexFile{Plugins: m.records, SeededBuiltins: seeded}, "", "  ")
	if err != nil {
		return fmt.Errorf("编码语音插件索引失败: %w", err)
	}
	data = append(data, '\n')
	if err := writeFileAtomic(m.indexPath, data, 0o600); err != nil {
		return fmt.Errorf("保存语音插件索引失败: %w", err)
	}
	return nil
}

func writeFileAtomic(path string, data []byte, mode os.FileMode) error {
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return fmt.Errorf("创建语音插件目录失败: %w", err)
	}
	tmp, err := os.CreateTemp(dir, ".voice-plugin-*.tmp")
	if err != nil {
		return fmt.Errorf("创建临时文件失败: %w", err)
	}
	tmpName := tmp.Name()
	defer func() {
		_ = tmp.Close()
		_ = os.Remove(tmpName)
	}()
	if err := tmp.Chmod(mode); err != nil {
		return fmt.Errorf("设置文件权限失败: %w", err)
	}
	if _, err := tmp.Write(data); err != nil {
		return fmt.Errorf("写入语音插件文件失败: %w", err)
	}
	if err := tmp.Sync(); err != nil {
		return fmt.Errorf("同步语音插件文件失败: %w", err)
	}
	if err := tmp.Close(); err != nil {
		return fmt.Errorf("关闭语音插件文件失败: %w", err)
	}
	if err := os.Rename(tmpName, path); err != nil {
		return fmt.Errorf("替换语音插件文件失败: %w", err)
	}
	return nil
}

// Run matches normalized voice query against configured cross-plugin scenes
// and groups first, then enabled voice plugins in installation order. It
// executes the first matching command that produces a non-empty result. A
// plugin that fails to match (dynamic matcher error), fails while executing,
// or returns an empty result does not stop the search: later plugins are still
// tried. If no plugin produces a non-empty result, the first failure is
// returned; otherwise the first silent match is returned.
func (m *Manager) Run(ctx context.Context, rawQuery string, device DeviceInfo, opts RunOptions) (ExecResult, error) {
	return m.run(ctx, rawQuery, device, opts, runFlags{
		allowSharedScenes: true,
		allowSharedGroups: true,
	})
}

func (m *Manager) run(ctx context.Context, rawQuery string, device DeviceInfo, opts RunOptions, flags runFlags) (ExecResult, error) {
	normalized := NormalizeQuery(rawQuery)
	if normalized == "" {
		return ExecResult{}, nil
	}

	onMatchedFired := false
	fireOnMatched := func() {
		if onMatchedFired || opts.OnMatched == nil {
			return
		}
		onMatchedFired = true
		opts.OnMatched()
	}

	if strings.TrimSpace(opts.OnlyPluginID) == "" {
		if flags.allowSharedScenes {
			if res, ok := m.runSharedScene(ctx, device, normalized, fireOnMatched); ok {
				return res, nil
			}
		}
		if flags.allowSharedGroups {
			if res, ok := m.runSharedGroup(ctx, device, normalized, fireOnMatched); ok {
				return res, nil
			}
		}
	}

	m.mu.RLock()
	candidates := make([]*pluginRuntime, 0, len(m.records))
	onlyID := strings.TrimSpace(opts.OnlyPluginID)
	if onlyID != "" {
		rt, ok := m.runtimes[onlyID]
		if !ok {
			m.mu.RUnlock()
			return ExecResult{}, ErrPluginNotFound
		}
		enabled := false
		for _, rec := range m.records {
			if rec.ID == onlyID {
				enabled = rec.Enabled
				break
			}
		}
		if !enabled && !opts.IncludeDisabled {
			m.mu.RUnlock()
			return ExecResult{}, nil
		}
		candidates = append(candidates, rt)
	} else {
		for _, rec := range m.records {
			if !rec.Enabled {
				continue
			}
			if rt := m.runtimes[rec.ID]; rt != nil {
				candidates = append(candidates, rt)
			}
		}
	}
	m.mu.RUnlock()

	var firstFailure *ExecResult
	var firstEmpty *ExecResult
	recordFailure := func(pluginID, pluginName, commandID, message string) {
		sanitized := m.sanitizePluginError(pluginID, message)
		if m.logger != nil {
			m.logger.Warn("语音插件失败，继续尝试其他插件",
				"plugin_id", pluginID,
				"plugin", pluginName,
				"command_id", commandID,
				"error", sanitized,
			)
		}
		if firstFailure != nil {
			return
		}
		firstFailure = &ExecResult{
			Matched:    true,
			PluginID:   pluginID,
			PluginName: pluginName,
			CommandID:  commandID,
			Error:      sanitized,
		}
	}
	recordEmpty := func(res *ExecResult) {
		if firstEmpty == nil {
			copy := *res
			firstEmpty = &copy
		}
	}

	for _, rt := range candidates {
		if rt == nil || rt.compileErr != nil || len(rt.commands) == 0 {
			continue
		}
		rt.mu.Lock()
		timeout := rt.meta.Timeout
		if timeout <= 0 {
			timeout = defaultTimeout
		}
		if rt.matcher != nil {
			execCtx, cancel := context.WithTimeout(ctx, timeout)
			cmdID, arg, matchArgs, matched, matchErr := matchDynamicQuery(m, rt, rt.matcher, execCtx, rawQuery, normalized, device)
			if matchErr != nil {
				cancel()
				rt.mu.Unlock()
				recordFailure(rt.pluginID, rt.meta.Name, "", fmt.Sprintf("语音插件「%s」匹配失败: %s", rt.meta.Name, matchErr.Error()))
				continue
			}
			if matched {
				fireOnMatched()
				var cmd *compiledCommand
				for i := range rt.commands {
					if rt.commands[i].ID == cmdID {
						cmd = &rt.commands[i]
						break
					}
				}
				if cmd == nil {
					cancel()
					rt.mu.Unlock()
					recordFailure(rt.pluginID, rt.meta.Name, "", fmt.Sprintf("语音插件「%s」匹配到未知指令: %s", rt.meta.Name, cmdID))
					continue
				}
				result, err := executeCommand(m, rt, cmd, execCtx, rawQuery, normalized, arg, matchArgs, device)
				cancel()
				rt.mu.Unlock()
				if err != nil {
					recordFailure(rt.pluginID, rt.meta.Name, cmd.ID, fmt.Sprintf("语音插件「%s」执行失败: %s", rt.meta.Name, err.Error()))
					continue
				}
				res := ExecResult{
					Matched:    true,
					PluginID:   rt.pluginID,
					PluginName: rt.meta.Name,
					CommandID:  cmd.ID,
					Result:     result,
				}
				if strings.TrimSpace(result) == "" {
					recordEmpty(&res)
					continue
				}
				return res, nil
			}
			cancel()
			rt.mu.Unlock()
			// Plugins with a dynamic matcher own their full matching logic.
			continue
		}
		unlocked := false
		for i := range rt.commands {
			cmd := &rt.commands[i]
			matched, arg, matchArgs := matchCommand(cmd, normalized)
			if !matched {
				continue
			}
			fireOnMatched()
			execCtx, cancel := context.WithTimeout(ctx, timeout)
			result, err := executeCommand(m, rt, cmd, execCtx, rawQuery, normalized, arg, matchArgs, device)
			cancel()
			rt.mu.Unlock()
			unlocked = true
			if err != nil {
				recordFailure(rt.pluginID, rt.meta.Name, cmd.ID, fmt.Sprintf("语音插件「%s」执行失败: %s", rt.meta.Name, err.Error()))
				break
			}
			res := ExecResult{
				Matched:    true,
				PluginID:   rt.pluginID,
				PluginName: rt.meta.Name,
				CommandID:  cmd.ID,
				Result:     result,
			}
			if strings.TrimSpace(result) == "" {
				recordEmpty(&res)
				break
			}
			return res, nil
		}
		if !unlocked {
			rt.mu.Unlock()
		}
	}
	if firstFailure != nil {
		return *firstFailure, nil
	}
	if firstEmpty != nil {
		return *firstEmpty, nil
	}
	return ExecResult{}, nil
}

func matchCommand(cmd *compiledCommand, normalized string) (bool, string, []string) {
	for _, exact := range cmd.exact {
		if normalized == exact {
			return true, "", nil
		}
	}
	for _, prefix := range cmd.prefixes {
		if strings.HasPrefix(normalized, prefix) {
			return true, strings.TrimSpace(strings.TrimPrefix(normalized, prefix)), nil
		}
	}
	for _, re := range cmd.regexps {
		if matches := re.FindStringSubmatch(normalized); matches != nil {
			return true, "", matches
		}
	}
	return false, "", nil
}
