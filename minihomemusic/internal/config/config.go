package config

import (
	"crypto/sha1"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	DefaultPort          = 8090
	DefaultBind          = "0.0.0.0"
	DefaultPluginListURL = "https://raw.gitcode.com/maotoumao/MusicFreePlugins/raw/master/plugins.json"
	DefaultUpgradeURL    = "https://github.com/xxNull-lsk/minihomemusic/releases"

	DefaultAIRecommendMaxSongs  = 50
	MaxAIRecommendMaxSongsLimit = 9999
)

// CSVList accepts either a JSON array of strings or a comma separated string.
// The flexible decoding also lets the new binary import the legacy setting.json.
type CSVList []string

func (l *CSVList) UnmarshalJSON(data []byte) error {
	trimmed := strings.TrimSpace(string(data))
	if trimmed == "" || trimmed == "null" {
		*l = nil
		return nil
	}
	if strings.HasPrefix(trimmed, "[") {
		var values []string
		if err := json.Unmarshal(data, &values); err != nil {
			return err
		}
		*l = values
		return nil
	}
	var raw string
	if err := json.Unmarshal(data, &raw); err != nil {
		return err
	}
	*l = splitList(raw)
	return nil
}

func (l CSVList) MarshalJSON() ([]byte, error) {
	if l == nil {
		return []byte("[]"), nil
	}
	return json.Marshal([]string(l))
}

func splitList(raw string) []string {
	parts := strings.FieldsFunc(raw, func(r rune) bool {
		return r == ',' || r == '\n' || r == '\r'
	})
	out := make([]string, 0, len(parts))
	for _, part := range parts {
		if value := strings.TrimSpace(part); value != "" {
			out = append(out, value)
		}
	}
	return out
}

func cleanList(entries CSVList) CSVList {
	cleaned := make(CSVList, 0, len(entries))
	seen := make(map[string]struct{}, len(entries))
	for _, entry := range entries {
		value := strings.TrimSpace(entry)
		if value == "" {
			continue
		}
		if _, ok := seen[value]; ok {
			continue
		}
		seen[value] = struct{}{}
		cleaned = append(cleaned, value)
	}
	return cleaned
}

// AIRecommendTheme describes one user-managed smart recommendation theme.
type AIRecommendTheme struct {
	ID                   string `json:"id"`
	Name                 string `json:"name"`
	Keywords             string `json:"keywords"`
	Directory            string `json:"directory"`
	ScheduleTime         string `json:"schedule_time"`
	ScheduleMode         string `json:"schedule_mode"`
	ScheduleWeekdays     []int  `json:"schedule_weekdays"`
	ScheduleIntervalDays int    `json:"schedule_interval_days"`
	ScheduleStartDate    string `json:"schedule_start_date"`
	VoiceCommand         string `json:"voice_command"`
	Count                int    `json:"count"`
	MaxSongs             int    `json:"max_songs"`
	ScheduleEnabled      bool   `json:"schedule_enabled"`
	CreatedAt            string `json:"created_at,omitempty"`
	LastRefreshedAt      string `json:"last_refreshed_at,omitempty"`

	scheduleEnabledSet bool
}

// UnmarshalJSON remembers whether schedule_enabled was present so old theme
// entries can inherit the legacy global ai_recommend_enabled switch on load.
func (t *AIRecommendTheme) UnmarshalJSON(data []byte) error {
	type themeAlias AIRecommendTheme
	var decoded themeAlias
	if err := json.Unmarshal(data, &decoded); err != nil {
		return err
	}
	*t = AIRecommendTheme(decoded)
	var fields map[string]json.RawMessage
	if err := json.Unmarshal(data, &fields); err == nil {
		if _, ok := fields["schedule_enabled"]; ok {
			t.scheduleEnabledSet = true
		}
	}
	return nil
}

func defaultAIRecommendTheme() AIRecommendTheme {
	return AIRecommendTheme{
		ID:                 "theme-hot",
		Name:               "热门歌曲",
		Keywords:           "",
		Directory:          "热门歌曲",
		ScheduleTime:       "08:00",
		ScheduleMode:       "daily",
		ScheduleWeekdays:   []int{},
		VoiceCommand:       "刷新本地热门歌曲",
		Count:              8,
		MaxSongs:           DefaultAIRecommendMaxSongs,
		ScheduleEnabled:    false,
		scheduleEnabledSet: true,
	}
}

// Config is the complete persisted configuration of MiniHomeMusic. It intentionally
// stays small: only options that are useful in the single-binary deployment.
type Config struct {
	Account                string             `json:"account"`
	Password               string             `json:"password"`
	Cookie                 string             `json:"cookie"`
	Hostname               string             `json:"hostname"`
	Bind                   string             `json:"bind"`
	Port                   int                `json:"port"`
	MusicPath              string             `json:"music_path"`
	DeviceDID              string             `json:"device_did"`
	Proxy                  string             `json:"proxy"`
	ExcludeDirs            CSVList            `json:"exclude_dirs"`
	OnlineSource           string             `json:"online_source"`
	PluginListURL          string             `json:"plugin_list_url"`
	UpgradeURL             string             `json:"upgrade_url"`
	VoiceEnabled           bool               `json:"voice_enabled"`
	VoicePluginAutoUpgrade bool               `json:"voice_plugin_auto_upgrade"`
	FadeEnabled            bool               `json:"fade_enabled"`
	PlaylistStartMode      string             `json:"playlist_start_mode"`
	PlaylistPlayMode       string             `json:"playlist_play_mode"`
	AISelectEnabled        bool               `json:"ai_select_enabled"`
	AIAPIURL               string             `json:"ai_api_url"`
	AIAPIKey               string             `json:"ai_api_key"`
	AIModel                string             `json:"ai_model"`
	AIRecommendEnabled     bool               `json:"ai_recommend_enabled"`
	AIRecommendTime        string             `json:"ai_recommend_time"`
	AIRecommendKeywords    string             `json:"ai_recommend_keywords"`
	AIRecommendCount       int                `json:"ai_recommend_count"`
	AIRecommendThemes      []AIRecommendTheme `json:"ai_recommend_themes"`

	// Audit log archiving. LogArchiveLastRun remembers the last manual or
	// automatic archive time so the interval survives restarts.
	LogArchiveEnabled      bool   `json:"log_archive_enabled"`
	LogArchiveIntervalDays int    `json:"log_archive_interval_days"`
	LogArchiveLastRun      string `json:"log_archive_last_run,omitempty"`

	// Web access account. The password is stored as an encoded PBKDF2 hash
	// and is never returned by the API.
	WebUsername     string  `json:"web_username,omitempty"`
	WebPasswordHash string  `json:"web_password_hash,omitempty"`
	TrustedProxies  CSVList `json:"trusted_proxies,omitempty"`
	// BindingPromptSeen remembers that the first-run Xiaomi binding prompt was
	// shown and dismissed (or completed), so later logins are not prompted again.
	BindingPromptSeen bool `json:"binding_prompt_seen"`

	// LegacyMiDID is only read while importing an old xiaomusic setting.json.
	LegacyMiDID string `json:"mi_did,omitempty"`
}

// Store owns the configuration file and serialises updates.
type Store struct {
	mu        sync.RWMutex
	path      string
	musicBase string
	cfg       Config
	extra     map[string]json.RawMessage
}

func Default() Config {
	return Config{
		Bind:                   DefaultBind,
		Port:                   DefaultPort,
		MusicPath:              "./music",
		OnlineSource:           "netease",
		PluginListURL:          DefaultPluginListURL,
		UpgradeURL:             DefaultUpgradeURL,
		VoiceEnabled:           true,
		VoicePluginAutoUpgrade: true,
		FadeEnabled:            true,
		PlaylistStartMode:      "random",
		PlaylistPlayMode:       "shuffle",
		AIRecommendTime:        "08:00",
		AIRecommendCount:       8,
		AIRecommendThemes:      []AIRecommendTheme{defaultAIRecommendTheme()},
		LogArchiveEnabled:      true,
		LogArchiveIntervalDays: 7,
		ExcludeDirs:            CSVList{"tmp", "cache", "@eaDir", ".git"},
	}
}

// knownConfigJSONKeys lists every top-level setting.json key understood by the
// current version. Unknown fields from other versions are preserved verbatim
// when the configuration is rewritten so upgrades and rollbacks do not lose
// settings.
var knownConfigJSONKeys = func() map[string]struct{} {
	keys := map[string]struct{}{"mi_did": {}}
	t := reflect.TypeOf(Config{})
	for i := 0; i < t.NumField(); i++ {
		tag := t.Field(i).Tag.Get("json")
		name := strings.Split(tag, ",")[0]
		if name == "" || name == "-" {
			continue
		}
		keys[name] = struct{}{}
	}
	return keys
}()

func extractUnknownConfigFields(raw map[string]json.RawMessage) map[string]json.RawMessage {
	extras := make(map[string]json.RawMessage)
	for key, value := range raw {
		if _, known := knownConfigJSONKeys[key]; known {
			continue
		}
		extras[key] = append(json.RawMessage(nil), value...)
	}
	if len(extras) == 0 {
		return nil
	}
	return extras
}

// DefaultPath returns the default config file location relative to the working
// directory.
func DefaultPath() string {
	for _, name := range []string{"MINIHOMEMUSIC_CONFIG", "MIMUSIC_CONFIG"} {
		if value := strings.TrimSpace(os.Getenv(name)); value != "" {
			return value
		}
	}
	return filepath.Join("conf", "setting.json")
}

// Load reads the config file, creating a default one when missing.
func Load(path string) (*Store, error) {
	if strings.TrimSpace(path) == "" {
		path = DefaultPath()
	}
	abs, err := filepath.Abs(path)
	if err != nil {
		return nil, fmt.Errorf("解析配置文件路径: %w", err)
	}
	if err := os.MkdirAll(filepath.Dir(abs), 0o755); err != nil {
		return nil, fmt.Errorf("创建配置目录: %w", err)
	}

	cfg := Default()
	created := false
	needsSave := false
	var extraFields map[string]json.RawMessage
	raw, err := os.ReadFile(abs)
	switch {
	case errors.Is(err, os.ErrNotExist):
		created = true
		needsSave = true
	case err != nil:
		return nil, fmt.Errorf("读取配置: %w", err)
	default:
		type diskConfig struct {
			Config
			MiDID string `json:"mi_did,omitempty"`
		}
		decoded := diskConfig{Config: cfg}
		if err := json.Unmarshal(raw, &decoded); err != nil {
			return nil, fmt.Errorf("解析配置 %s: %w", abs, err)
		}
		cfg = decoded.Config
		var rawFields map[string]json.RawMessage
		_ = json.Unmarshal(raw, &rawFields)
		extraFields = extractUnknownConfigFields(rawFields)
		if _, hasPromptSeen := rawFields["binding_prompt_seen"]; !hasPromptSeen {
			// Configs created before the first-run reminder tracking already
			// belonged to an existing installation; do not start prompting
			// every login after upgrading.
			cfg.BindingPromptSeen = true
			needsSave = true
		}
		if _, hasThemes := rawFields["ai_recommend_themes"]; !hasThemes {
			legacy := defaultAIRecommendTheme()
			legacy.Keywords = cfg.AIRecommendKeywords
			legacy.ScheduleTime = cfg.AIRecommendTime
			legacy.Count = cfg.AIRecommendCount
			legacy.ScheduleEnabled = cfg.AIRecommendEnabled
			cfg.AIRecommendThemes = []AIRecommendTheme{legacy}
			needsSave = true
		} else if cfg.AIRecommendThemes == nil {
			cfg.AIRecommendThemes = []AIRecommendTheme{}
		} else {
			// Themes saved before per-theme scheduling inherited the global switch.
			for i := range cfg.AIRecommendThemes {
				if !cfg.AIRecommendThemes[i].scheduleEnabledSet {
					cfg.AIRecommendThemes[i].ScheduleEnabled = cfg.AIRecommendEnabled
					cfg.AIRecommendThemes[i].scheduleEnabledSet = true
				}
				if strings.TrimSpace(cfg.AIRecommendThemes[i].CreatedAt) == "" {
					// Backfill creation time once for themes saved before this
					// timestamp field existed.
					needsSave = true
				}
			}
		}
		if cfg.DeviceDID == "" && strings.TrimSpace(decoded.MiDID) != "" {
			first := strings.Split(decoded.MiDID, ",")[0]
			cfg.DeviceDID = strings.TrimSpace(first)
		}
	}

	normalise(&cfg)
	if !created && (needsSave || configMigrationNeeded(raw, cfg)) {
		// Keep the pre-upgrade file as setting.json.bak before writing the
		// migrated configuration. Both operations are best-effort so an older
		// read-only config directory does not prevent startup.
		_ = backupConfig(abs, raw)
		needsSave = true
	}
	store := &Store{path: abs, cfg: cfg, extra: extraFields}
	if created {
		if err := store.saveLocked(); err != nil {
			return nil, err
		}
	} else if needsSave {
		// Best-effort migration for older configs; keep running even if the
		// config directory became read-only.
		_ = store.saveLocked()
	}
	_ = os.Chmod(abs, 0o600)
	return store, nil
}

// configMigrationNeeded reports whether the persisted configuration differs
// from the current schema after defaults and legacy fields were applied. It is
// used to migrate setting.json written by older versions on first start and to
// preserve a backup before rewriting it.
func configMigrationNeeded(raw []byte, cfg Config) bool {
	var rawMap map[string]any
	if err := json.Unmarshal(raw, &rawMap); err != nil {
		return false
	}
	if _, legacy := rawMap["mi_did"]; legacy {
		return true
	}
	normalized, err := json.Marshal(cfg)
	if err != nil {
		return false
	}
	var normMap map[string]any
	if err := json.Unmarshal(normalized, &normMap); err != nil {
		return false
	}
	for key, want := range normMap {
		got, ok := rawMap[key]
		if !ok || !reflect.DeepEqual(got, want) {
			return true
		}
	}
	return false
}

func backupConfig(path string, raw []byte) error {
	dir := filepath.Dir(path)
	tmp, err := os.CreateTemp(dir, ".setting-bak-*.tmp")
	if err != nil {
		return err
	}
	tmpName := tmp.Name()
	defer func() {
		_ = tmp.Close()
		_ = os.Remove(tmpName)
	}()
	if err := tmp.Chmod(0o600); err != nil {
		return err
	}
	if _, err := tmp.Write(raw); err != nil {
		return err
	}
	if err := tmp.Sync(); err != nil {
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	if err := os.Rename(tmpName, path+".bak"); err != nil {
		return err
	}
	return nil
}

func normalise(cfg *Config) {
	cfg.Account = strings.TrimSpace(cfg.Account)
	cfg.WebUsername = strings.TrimSpace(cfg.WebUsername)
	cfg.WebPasswordHash = strings.TrimSpace(cfg.WebPasswordHash)
	cfg.TrustedProxies = cleanList(cfg.TrustedProxies)
	cfg.Hostname = strings.TrimRight(strings.TrimSpace(cfg.Hostname), "/")
	cfg.Proxy = strings.TrimSpace(cfg.Proxy)
	cfg.MusicPath = strings.TrimSpace(cfg.MusicPath)
	cfg.DeviceDID = strings.TrimSpace(cfg.DeviceDID)
	cfg.Bind = strings.TrimSpace(cfg.Bind)
	if cfg.Bind == "" {
		cfg.Bind = DefaultBind
	}
	if cfg.Port <= 0 || cfg.Port > 65535 {
		cfg.Port = DefaultPort
	}
	if cfg.MusicPath == "" {
		cfg.MusicPath = "./music"
	}
	if cfg.OnlineSource == "" {
		cfg.OnlineSource = "netease"
	}
	cfg.PluginListURL = strings.TrimSpace(cfg.PluginListURL)
	if cfg.PluginListURL == "" {
		cfg.PluginListURL = DefaultPluginListURL
	}
	cfg.UpgradeURL = strings.TrimSpace(cfg.UpgradeURL)
	if cfg.UpgradeURL == "" {
		cfg.UpgradeURL = DefaultUpgradeURL
	}
	cfg.PlaylistStartMode = strings.ToLower(strings.TrimSpace(cfg.PlaylistStartMode))
	if cfg.PlaylistStartMode == "" {
		cfg.PlaylistStartMode = "random"
	}
	cfg.PlaylistPlayMode = strings.ToLower(strings.TrimSpace(cfg.PlaylistPlayMode))
	if cfg.PlaylistPlayMode == "" {
		cfg.PlaylistPlayMode = "shuffle"
	}
	cfg.AIAPIURL = strings.TrimSpace(cfg.AIAPIURL)
	cfg.AIAPIKey = strings.TrimSpace(cfg.AIAPIKey)
	cfg.AIModel = strings.TrimSpace(cfg.AIModel)
	cfg.AIRecommendTime = strings.TrimSpace(cfg.AIRecommendTime)
	if cfg.AIRecommendTime == "" {
		cfg.AIRecommendTime = "08:00"
	}
	cfg.AIRecommendKeywords = strings.TrimSpace(cfg.AIRecommendKeywords)
	if cfg.AIRecommendCount <= 0 {
		cfg.AIRecommendCount = 8
	}
	normaliseAIRecommendThemes(&cfg.AIRecommendThemes)
	cfg.LogArchiveLastRun = strings.TrimSpace(cfg.LogArchiveLastRun)
	if cfg.LogArchiveLastRun != "" {
		if parsed, err := time.Parse(time.RFC3339, cfg.LogArchiveLastRun); err == nil {
			cfg.LogArchiveLastRun = parsed.Format(time.RFC3339)
		} else {
			cfg.LogArchiveLastRun = ""
		}
	}
	if cfg.LogArchiveIntervalDays <= 0 {
		cfg.LogArchiveIntervalDays = 7
	}
	if len(cfg.ExcludeDirs) == 0 {
		cfg.ExcludeDirs = Default().ExcludeDirs
	}
	cfg.ExcludeDirs = cleanList(cfg.ExcludeDirs)
}

func (s *Store) Path() string { return s.path }

func (s *Store) Dir() string { return filepath.Dir(s.path) }

// Get returns a snapshot copy.
func (s *Store) Get() Config {
	s.mu.RLock()
	defer s.mu.RUnlock()
	cfg := s.cfg
	cfg.ExcludeDirs = append(CSVList(nil), s.cfg.ExcludeDirs...)
	cfg.TrustedProxies = append(CSVList(nil), s.cfg.TrustedProxies...)
	cfg.AIRecommendThemes = append([]AIRecommendTheme(nil), s.cfg.AIRecommendThemes...)
	return cfg
}

// SetMusicBase pins relative music paths to an absolute directory for local mode.
// It applies to the current snapshot and subsequent updates, without saving it.
func (s *Store) SetMusicBase(base string) error {
	abs, err := filepath.Abs(base)
	if err != nil {
		return fmt.Errorf("解析音乐根目录: %w", err)
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.musicBase = abs
	s.cfg.MusicPath = s.resolveMusicPathLocked(s.cfg.MusicPath)
	return nil
}

// ResolveMusicPath previews the path an update will use. CLI paths stay relative.
func (s *Store) ResolveMusicPath(path string) string {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.resolveMusicPathLocked(strings.TrimSpace(path))
}

func (s *Store) resolveMusicPathLocked(path string) string {
	if s.musicBase != "" && !filepath.IsAbs(path) {
		return filepath.Join(s.musicBase, path)
	}
	return path
}

// MusicDir returns the absolute music directory.
func (s *Store) MusicDir() string {
	dir := s.Get().MusicPath
	if abs, err := filepath.Abs(dir); err == nil {
		return abs
	}
	return dir
}

// Override applies in-memory overrides (for example CLI flags) without
// rewriting the persisted configuration file.
func (s *Store) Override(mutate func(*Config)) {
	s.mu.Lock()
	defer s.mu.Unlock()
	mutate(&s.cfg)
	normalise(&s.cfg)
	s.cfg.MusicPath = s.resolveMusicPathLocked(s.cfg.MusicPath)
}

// Update applies mutate to a copy, normalises it, persists it and swaps it in.
func (s *Store) Update(mutate func(*Config) error) (Config, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	next := s.cfg
	next.ExcludeDirs = append(CSVList(nil), s.cfg.ExcludeDirs...)
	next.TrustedProxies = append(CSVList(nil), s.cfg.TrustedProxies...)
	next.AIRecommendThemes = append([]AIRecommendTheme(nil), s.cfg.AIRecommendThemes...)
	if mutate != nil {
		if err := mutate(&next); err != nil {
			return Config{}, err
		}
	}
	normalise(&next)
	next.MusicPath = s.resolveMusicPathLocked(next.MusicPath)
	if err := validate(next); err != nil {
		return Config{}, err
	}
	previous := s.cfg
	s.cfg = next
	if err := s.saveLocked(); err != nil {
		s.cfg = previous
		return Config{}, err
	}
	return next, nil
}

func cleanThemeDirectoryPart(name string) string {
	replacer := strings.NewReplacer("/", "-", `\`, "-", ":", "-", "*", "-", "?", "-", `"`, "-", "<", "-", ">", "-", "|", "-")
	name = strings.TrimSpace(replacer.Replace(name))
	name = strings.Trim(name, ". ")
	if name == "" {
		return "主题"
	}
	return name
}

func normalizeThemeTimestamp(raw string) string {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return ""
	}
	parsed, err := time.Parse(time.RFC3339, raw)
	if err != nil {
		return ""
	}
	return parsed.Format(time.RFC3339)
}

func normaliseAIRecommendThemes(themes *[]AIRecommendTheme) {
	if *themes == nil {
		*themes = []AIRecommendTheme{defaultAIRecommendTheme()}
	}
	nowText := time.Now().Format(time.RFC3339)
	seenIDs := make(map[string]struct{}, len(*themes))
	for i := range *themes {
		theme := &(*themes)[i]
		theme.ID = strings.TrimSpace(theme.ID)
		theme.Name = strings.TrimSpace(theme.Name)
		theme.Keywords = strings.TrimSpace(theme.Keywords)
		theme.Directory = strings.TrimSpace(strings.ReplaceAll(theme.Directory, `\`, "/"))
		theme.Directory = strings.Trim(theme.Directory, "/")
		theme.ScheduleTime = strings.TrimSpace(theme.ScheduleTime)
		if theme.ScheduleTime == "" {
			theme.ScheduleTime = "08:00"
		}
		theme.ScheduleMode = normaliseScheduleMode(theme.ScheduleMode)
		theme.ScheduleStartDate = strings.TrimSpace(theme.ScheduleStartDate)
		theme.CreatedAt = normalizeThemeTimestamp(theme.CreatedAt)
		if theme.CreatedAt == "" {
			theme.CreatedAt = nowText
		}
		theme.LastRefreshedAt = normalizeThemeTimestamp(theme.LastRefreshedAt)
		if len(theme.ScheduleWeekdays) == 0 {
			theme.ScheduleWeekdays = []int{}
		} else {
			cleaned := make([]int, 0, len(theme.ScheduleWeekdays))
			seen := make(map[int]struct{}, len(theme.ScheduleWeekdays))
			for _, day := range theme.ScheduleWeekdays {
				if _, exists := seen[day]; exists {
					continue
				}
				seen[day] = struct{}{}
				cleaned = append(cleaned, day)
			}
			slices.Sort(cleaned)
			theme.ScheduleWeekdays = cleaned
		}
		if theme.Count <= 0 {
			theme.Count = 8
		}
		if theme.MaxSongs <= 0 {
			theme.MaxSongs = DefaultAIRecommendMaxSongs
		}
		theme.VoiceCommand = strings.TrimSpace(theme.VoiceCommand)
		if theme.Directory == "" && theme.Name != "" {
			// By default each theme caches into a top-level folder named after
			// the theme itself (e.g. 热门歌曲 / 轻音乐).
			theme.Directory = cleanThemeDirectoryPart(theme.Name)
		}
		if theme.VoiceCommand == "" && theme.Name != "" {
			theme.VoiceCommand = "刷新本地" + theme.Name
		}
		if theme.ID == "" {
			seed := theme.Name + "\x00" + theme.Directory + "\x00" + theme.VoiceCommand
			sum := sha1.Sum([]byte(seed))
			theme.ID = "theme-" + hex.EncodeToString(sum[:4])
		}
		base := theme.ID
		for n := 2; ; n++ {
			if _, exists := seenIDs[theme.ID]; !exists {
				break
			}
			theme.ID = fmt.Sprintf("%s-%d", base, n)
		}
		seenIDs[theme.ID] = struct{}{}
	}
}

func normaliseThemeVoice(value string) string {
	value = strings.ToLower(strings.TrimSpace(value))
	return strings.NewReplacer(" ", "", "　", "", "，", ",", "。", "", "！", "", "？", "").Replace(value)
}

func validateThemeDirectory(directory string) error {
	directory = strings.TrimSpace(strings.ReplaceAll(directory, `\`, "/"))
	if directory == "" {
		return errors.New("下载目录不能为空")
	}
	if strings.HasPrefix(directory, "/") {
		return errors.New("下载目录必须是音乐目录下的相对路径")
	}
	cleaned := filepath.Clean(filepath.FromSlash(directory))
	if cleaned == "." || cleaned == ".." || strings.HasPrefix(cleaned, ".."+string(filepath.Separator)) || filepath.IsAbs(cleaned) {
		return errors.New("下载目录不能越出音乐目录")
	}
	return nil
}

func validate(cfg Config) error {
	if cfg.Port < 1 || cfg.Port > 65535 {
		return fmt.Errorf("端口必须是 1-65535，当前为 %d", cfg.Port)
	}
	if cfg.PlaylistStartMode != "" && cfg.PlaylistStartMode != "first" && cfg.PlaylistStartMode != "random" {
		return fmt.Errorf("播放歌单起始方式无效: %s（应为 first 或 random）", cfg.PlaylistStartMode)
	}
	if cfg.PlaylistPlayMode != "" && cfg.PlaylistPlayMode != "repeat_all" && cfg.PlaylistPlayMode != "shuffle" {
		return fmt.Errorf("播放歌单播放方式无效: %s（应为 repeat_all 或 shuffle）", cfg.PlaylistPlayMode)
	}
	if cfg.Hostname != "" {
		if !strings.HasPrefix(cfg.Hostname, "http://") && !strings.HasPrefix(cfg.Hostname, "https://") {
			return errors.New("主机地址需以 http:// 或 https:// 开头")
		}
	}
	if cfg.Proxy != "" {
		if !strings.Contains(cfg.Proxy, "://") {
			return errors.New("网络代理格式应类似 http://127.0.0.1:7890")
		}
	}
	if cfg.AIAPIURL != "" && !strings.HasPrefix(cfg.AIAPIURL, "http://") && !strings.HasPrefix(cfg.AIAPIURL, "https://") {
		return errors.New("AI 接口地址需以 http:// 或 https:// 开头")
	}
	if cfg.UpgradeURL != "" && !strings.HasPrefix(cfg.UpgradeURL, "http://") && !strings.HasPrefix(cfg.UpgradeURL, "https://") {
		return errors.New("升级服务器地址需以 http:// 或 https:// 开头")
	}
	if cfg.LogArchiveIntervalDays < 0 || cfg.LogArchiveIntervalDays > 365 {
		return fmt.Errorf("日志归档周期需在 1-365 天之间，当前为 %d", cfg.LogArchiveIntervalDays)
	}
	anyThemeScheduled := false
	for _, theme := range cfg.AIRecommendThemes {
		if theme.ScheduleEnabled {
			anyThemeScheduled = true
			break
		}
	}
	if cfg.AISelectEnabled || anyThemeScheduled {
		if cfg.AIAPIURL == "" {
			if anyThemeScheduled && !cfg.AISelectEnabled {
				return errors.New("启用主题定时推荐时需填写 AI 接口地址")
			}
			return errors.New("启用 AI 自动选歌时需填写 AI 接口地址")
		}
		if cfg.AIModel == "" {
			if anyThemeScheduled && !cfg.AISelectEnabled {
				return errors.New("启用主题定时推荐时需填写模型名称")
			}
			return errors.New("启用 AI 自动选歌时需填写模型名称")
		}
	}
	seenNames := make(map[string]struct{}, len(cfg.AIRecommendThemes))
	seenDirs := make(map[string]struct{}, len(cfg.AIRecommendThemes))
	seenVoice := make(map[string]struct{}, len(cfg.AIRecommendThemes))
	for _, theme := range cfg.AIRecommendThemes {
		if theme.Name == "" {
			return errors.New("智能推荐主题名称不能为空")
		}
		nameKey := strings.ToLower(theme.Name)
		if _, exists := seenNames[nameKey]; exists {
			return fmt.Errorf("智能推荐主题名称不能重复: %s", theme.Name)
		}
		seenNames[nameKey] = struct{}{}
		if err := validateThemeDirectory(theme.Directory); err != nil {
			return fmt.Errorf("主题「%s」%w", theme.Name, err)
		}
		dirKey := strings.ToLower(filepath.ToSlash(filepath.Clean(theme.Directory)))
		if _, exists := seenDirs[dirKey]; exists {
			return fmt.Errorf("智能推荐主题下载目录不能重复: %s", theme.Directory)
		}
		seenDirs[dirKey] = struct{}{}
		if _, err := ParseClockTimes(theme.ScheduleTime); err != nil {
			return fmt.Errorf("主题「%s」定时时间格式错误: %w", theme.Name, err)
		}
		switch theme.ScheduleMode {
		case "daily":
		case "weekdays":
			if len(theme.ScheduleWeekdays) == 0 {
				return fmt.Errorf("主题「%s」请至少选择一个定时星期", theme.Name)
			}
			for _, day := range theme.ScheduleWeekdays {
				if day < 1 || day > 7 {
					return fmt.Errorf("主题「%s」定时星期无效: %d（应为 1-7，周一至周日）", theme.Name, day)
				}
			}
		case "interval":
			if theme.ScheduleIntervalDays < 1 || theme.ScheduleIntervalDays > 365 {
				return fmt.Errorf("主题「%s」定时间隔天数需在 1-365 之间", theme.Name)
			}
			if theme.ScheduleStartDate != "" {
				if _, err := time.Parse("2006-01-02", theme.ScheduleStartDate); err != nil {
					return fmt.Errorf("主题「%s」定时开始日期应为 YYYY-MM-DD", theme.Name)
				}
			}
		default:
			return fmt.Errorf("主题「%s」不支持的定时模式: %s", theme.Name, theme.ScheduleMode)
		}
		if theme.Count < 1 || theme.Count > 30 {
			return fmt.Errorf("主题「%s」推荐数量需在 1-30 之间", theme.Name)
		}
		if theme.MaxSongs < 1 || theme.MaxSongs > MaxAIRecommendMaxSongsLimit {
			return fmt.Errorf("主题「%s」最大歌曲数量需在 1-%d 之间", theme.Name, MaxAIRecommendMaxSongsLimit)
		}
		if strings.TrimSpace(theme.VoiceCommand) == "" {
			return fmt.Errorf("主题「%s」需要填写语音唤醒命令", theme.Name)
		}
		voiceKey := normaliseThemeVoice(theme.VoiceCommand)
		if _, exists := seenVoice[voiceKey]; exists {
			return fmt.Errorf("智能推荐主题语音唤醒命令不能重复: %s", theme.VoiceCommand)
		}
		seenVoice[voiceKey] = struct{}{}
	}
	return nil
}

func (s *Store) configPayloadLocked() (map[string]json.RawMessage, error) {
	base, err := json.Marshal(s.cfg)
	if err != nil {
		return nil, err
	}
	payload := make(map[string]json.RawMessage)
	if err := json.Unmarshal(base, &payload); err != nil {
		return nil, err
	}
	for key, value := range s.extra {
		if _, exists := payload[key]; exists {
			continue
		}
		payload[key] = append(json.RawMessage(nil), value...)
	}
	return payload, nil
}

func (s *Store) saveLocked() error {
	if err := os.MkdirAll(filepath.Dir(s.path), 0o755); err != nil {
		return fmt.Errorf("创建配置目录: %w", err)
	}
	payload, err := s.configPayloadLocked()
	if err != nil {
		return fmt.Errorf("编码配置: %w", err)
	}
	data, err := json.MarshalIndent(payload, "", "  ")
	if err != nil {
		return fmt.Errorf("编码配置: %w", err)
	}
	data = append(data, '\n')
	tmp, err := os.CreateTemp(filepath.Dir(s.path), ".setting-*.tmp")
	if err != nil {
		return fmt.Errorf("写入配置临时文件: %w", err)
	}
	tmpName := tmp.Name()
	defer func() {
		_ = tmp.Close()
		_ = os.Remove(tmpName)
	}()
	if err := tmp.Chmod(0o600); err != nil {
		return fmt.Errorf("设置配置权限: %w", err)
	}
	if _, err := tmp.Write(data); err != nil {
		return fmt.Errorf("写入配置: %w", err)
	}
	if err := tmp.Sync(); err != nil {
		return fmt.Errorf("同步配置: %w", err)
	}
	if err := tmp.Close(); err != nil {
		return fmt.Errorf("关闭配置临时文件: %w", err)
	}
	if err := os.Rename(tmpName, s.path); err != nil {
		return fmt.Errorf("替换配置文件: %w", err)
	}
	return nil
}

func normaliseScheduleMode(raw string) string {
	switch strings.ToLower(strings.TrimSpace(raw)) {
	case "", "daily":
		return "daily"
	case "weekdays", "weekly", "weekday":
		return "weekdays"
	case "interval", "days":
		return "interval"
	default:
		return strings.ToLower(strings.TrimSpace(raw))
	}
}

// ScheduleDayMatches reports whether a theme should run on the calendar day of
// now, ignoring the HH:MM time of day. Weekdays use 1=Monday ... 7=Sunday.
func ScheduleDayMatches(theme AIRecommendTheme, now time.Time) bool {
	switch normaliseScheduleMode(theme.ScheduleMode) {
	case "daily":
		return true
	case "weekdays":
		isoWeekday := int(now.Weekday())
		if isoWeekday == 0 {
			isoWeekday = 7
		}
		for _, day := range theme.ScheduleWeekdays {
			if day == isoWeekday {
				return true
			}
		}
		return false
	case "interval":
		days := theme.ScheduleIntervalDays
		if days < 1 {
			return false
		}
		anchor := time.Date(1970, 1, 1, 0, 0, 0, 0, time.UTC)
		if theme.ScheduleStartDate != "" {
			parsed, err := time.Parse("2006-01-02", theme.ScheduleStartDate)
			if err != nil {
				return false
			}
			anchor = parsed
		}
		current := time.Date(now.Year(), now.Month(), now.Day(), 0, 0, 0, 0, time.UTC)
		diff := int(current.Sub(anchor) / (24 * time.Hour))
		return diff >= 0 && diff%days == 0
	default:
		return false
	}
}

// ParseClockTimes parses one or more daily HH:MM times separated by commas,
// Chinese commas or spaces.
func ParseClockTimes(raw string) ([]string, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return []string{"08:00"}, nil
	}
	parts := strings.FieldsFunc(raw, func(r rune) bool {
		switch r {
		case ',', '，', ';', '；', ' ', '\t', '\n', '\r':
			return true
		}
		return false
	})
	if len(parts) == 0 {
		return nil, errors.New("应为 HH:MM，例如 08:00")
	}
	seen := make(map[string]struct{}, len(parts))
	out := make([]string, 0, len(parts))
	for _, part := range parts {
		pieces := strings.Split(part, ":")
		if len(pieces) != 2 {
			return nil, fmt.Errorf("%q 应为 HH:MM", part)
		}
		hour, errHour := strconv.Atoi(strings.TrimSpace(pieces[0]))
		minute, errMinute := strconv.Atoi(strings.TrimSpace(pieces[1]))
		if errHour != nil || errMinute != nil || hour < 0 || hour > 23 || minute < 0 || minute > 59 {
			return nil, fmt.Errorf("%q 不是有效时间（00:00-23:59）", part)
		}
		value := fmt.Sprintf("%02d:%02d", hour, minute)
		if _, ok := seen[value]; ok {
			continue
		}
		seen[value] = struct{}{}
		out = append(out, value)
	}
	return out, nil
}

// ParsePort parses a port string, returning 0 when empty.
func ParsePort(raw string) (int, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return 0, nil
	}
	value, err := strconv.Atoi(raw)
	if err != nil || value < 1 || value > 65535 {
		return 0, fmt.Errorf("无效端口 %q", raw)
	}
	return value, nil
}
