package server

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"minihomemusic/internal/auditlog"
	"minihomemusic/internal/config"
	"minihomemusic/internal/library"
	"minihomemusic/internal/model"
	"minihomemusic/internal/online"
	"minihomemusic/internal/player"
	"minihomemusic/internal/speaker"
	"minihomemusic/internal/updater"
)

type settingsDTO struct {
	Account                string                    `json:"account"`
	PasswordSet            bool                      `json:"password_set"`
	CookieSet              bool                      `json:"cookie_set"`
	Hostname               string                    `json:"hostname"`
	Port                   int                       `json:"port"`
	MusicPath              string                    `json:"music_path"`
	DeviceDID              string                    `json:"device_did"`
	Proxy                  string                    `json:"proxy"`
	ExcludeDirs            []string                  `json:"exclude_dirs"`
	OnlineSource           string                    `json:"online_source"`
	PluginListURL          string                    `json:"plugin_list_url"`
	UpgradeURL             string                    `json:"upgrade_url"`
	VoiceEnabled           bool                      `json:"voice_enabled"`
	VoicePluginAutoUpgrade bool                      `json:"voice_plugin_auto_upgrade"`
	FadeEnabled            bool                      `json:"fade_enabled"`
	PlaylistStartMode      string                    `json:"playlist_start_mode"`
	PlaylistPlayMode       string                    `json:"playlist_play_mode"`
	AISelectEnabled        bool                      `json:"ai_select_enabled"`
	AIAPIURL               string                    `json:"ai_api_url"`
	AIAPIKeySet            bool                      `json:"ai_api_key_set"`
	AIModel                string                    `json:"ai_model"`
	AIRecommendThemes      []config.AIRecommendTheme `json:"ai_recommend_themes"`
	LogArchiveEnabled      bool                      `json:"log_archive_enabled"`
	LogArchiveIntervalDays int                       `json:"log_archive_interval_days"`
	LogArchiveLastRun      string                    `json:"log_archive_last_run"`
}

type systemInfoDTO struct {
	Version         string    `json:"version"`
	Port            int       `json:"port"`
	Bind            string    `json:"bind"`
	ConfigPath      string    `json:"config_path"`
	MusicPath       string    `json:"music_path"`
	LANURLs         []string  `json:"lan_urls"`
	StartedAt       time.Time `json:"started_at"`
	UptimeSeconds   int64     `json:"uptime_seconds"`
	LocalMode       bool      `json:"local_mode"`
	UpdateSupported bool      `json:"update_supported"`
}

type libraryEvent struct {
	Status    library.Status   `json:"status"`
	Playlists []model.Playlist `json:"playlists"`
}

type devicesPayload struct {
	Devices     []model.Device `json:"devices"`
	SelectedDID string         `json:"selected_did"`
	Error       string         `json:"error,omitempty"`
}

type settingsEnvelope struct {
	Settings settingsDTO   `json:"settings"`
	System   systemInfoDTO `json:"system"`
	Bound    bool          `json:"bound"`
}

func settingsFromConfig(c config.Config) settingsDTO {
	excludes := []string(c.ExcludeDirs)
	if excludes == nil {
		excludes = []string{}
	}
	return settingsDTO{
		Account:                c.Account,
		PasswordSet:            c.Password != "",
		CookieSet:              c.Cookie != "",
		Hostname:               c.Hostname,
		Port:                   c.Port,
		MusicPath:              c.MusicPath,
		DeviceDID:              c.DeviceDID,
		Proxy:                  c.Proxy,
		ExcludeDirs:            excludes,
		OnlineSource:           c.OnlineSource,
		PluginListURL:          c.PluginListURL,
		UpgradeURL:             c.UpgradeURL,
		VoiceEnabled:           c.VoiceEnabled,
		VoicePluginAutoUpgrade: c.VoicePluginAutoUpgrade,
		FadeEnabled:            c.FadeEnabled,
		PlaylistStartMode:      c.PlaylistStartMode,
		PlaylistPlayMode:       c.PlaylistPlayMode,
		AISelectEnabled:        c.AISelectEnabled,
		AIAPIURL:               c.AIAPIURL,
		AIAPIKeySet:            c.AIAPIKey != "",
		AIModel:                c.AIModel,
		AIRecommendThemes:      append([]config.AIRecommendTheme(nil), c.AIRecommendThemes...),
		LogArchiveEnabled:      c.LogArchiveEnabled,
		LogArchiveIntervalDays: c.LogArchiveIntervalDays,
		LogArchiveLastRun:      c.LogArchiveLastRun,
	}
}

func (s *Server) systemInfo() systemInfoDTO {
	c := s.cfg.Get()
	urls := []string{}
	if !isLoopbackBind(c.Bind) {
		urls = lanURLs(c.Port)
	}
	return systemInfoDTO{
		Version:         s.version,
		Port:            c.Port,
		Bind:            c.Bind,
		ConfigPath:      s.cfg.Path(),
		MusicPath:       s.cfg.MusicDir(),
		LANURLs:         urls,
		StartedAt:       s.started,
		UptimeSeconds:   int64(time.Since(s.started).Seconds()),
		LocalMode:       s.localMode,
		UpdateSupported: s.updateMgr != nil,
	}
}

func isLoopbackBind(bind string) bool {
	host := strings.TrimSpace(bind)
	if host == "" {
		return false
	}
	if parsed := net.ParseIP(strings.Trim(host, "[]")); parsed != nil {
		return parsed.IsLoopback()
	}
	return strings.EqualFold(host, "localhost")
}

func (s *Server) setDeviceError(message string) {
	s.deviceErrMu.Lock()
	s.deviceError = message
	s.deviceErrMu.Unlock()
}

func (s *Server) getDeviceError() string {
	s.deviceErrMu.RLock()
	defer s.deviceErrMu.RUnlock()
	return s.deviceError
}

func (s *Server) devicesPayload() devicesPayload {
	devices := s.getDeviceService().Devices()
	if devices == nil {
		devices = []model.Device{}
	}
	return devicesPayload{
		Devices:     devices,
		SelectedDID: s.cfg.Get().DeviceDID,
		Error:       s.getDeviceError(),
	}
}

func (s *Server) refreshDevices(ctx context.Context) (devicesPayload, error) {
	s.deviceMu.Lock()
	defer s.deviceMu.Unlock()
	wasConfigured := s.getDeviceService().Configured()
	devices, err := s.getDeviceService().RefreshDevices(ctx)
	if err != nil {
		s.setDeviceError(err.Error())
		payload := s.devicesPayload()
		s.broker.Publish("devices", payload)
		return payload, err
	}
	s.setDeviceError("")
	selected := s.cfg.Get().DeviceDID
	found := false
	for _, device := range devices {
		if device.DID == selected {
			found = true
			break
		}
	}
	if len(devices) > 0 && !found {
		selected = devices[0].DID
		_, _ = s.cfg.Update(func(c *config.Config) error {
			c.DeviceDID = selected
			return nil
		})
	}
	s.player.SetDefaultDevice(selected)
	if !wasConfigured && s.getDeviceService().Configured() {
		s.syncDefaultOutputTarget()
	}
	payload := devicesPayload{Devices: devices, SelectedDID: selected}
	s.broker.Publish("devices", payload)
	return payload, nil
}

func writeJSON(w http.ResponseWriter, status int, payload any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(payload)
}

func writeError(w http.ResponseWriter, status int, message string) {
	writeJSON(w, status, map[string]string{"error": message})
}

func decodeJSON(r *http.Request, dst any) error {
	decoder := json.NewDecoder(io.LimitReader(r.Body, 4<<20))
	if err := decoder.Decode(dst); err != nil {
		return err
	}
	var trailing json.RawMessage
	if err := decoder.Decode(&trailing); !errors.Is(err, io.EOF) {
		if err == nil {
			return errors.New("请求体包含多余内容")
		}
		return err
	}
	return nil
}

func (s *Server) handleHealth(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"status":         "ok",
		"version":        s.version,
		"uptime_seconds": int64(time.Since(s.started).Seconds()),
	})
}

func (s *Server) handleBootstrap(w http.ResponseWriter, r *http.Request) {
	c := s.cfg.Get()
	lib := s.getLibrary()
	favorites := lib.Favorites()
	if favorites == nil {
		favorites = []model.Track{}
	}
	lan := s.isLANRequest(r)
	settings := settingsFromConfig(c)
	devices := s.devicesPayload()
	if !lan {
		// Device information and identifiers are only exposed on the LAN.
		settings.DeviceDID = ""
		devices = devicesPayload{Devices: []model.Device{}, SelectedDID: ""}
	}
	playerState := s.player.State()
	if !lan {
		playerState.DeviceDID = ""
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"version":             s.version,
		"bound":               s.getDeviceService().Configured(),
		"binding_prompt_seen": c.BindingPromptSeen,
		"settings":            settings,
		"system":              s.systemInfo(),
		"devices":             devices,
		"access":              map[string]any{"lan": lan},
		"library":             libraryEvent{Status: lib.Status(), Playlists: lib.Playlists()},
		"favorites":           favorites,
		"player":              playerState,
		"local_mode":          s.localMode,
		"capabilities": map[string]any{
			"online_sources":    []string{online.SourceNetease},
			"musicfree_plugins": true,
			"server_update":     s.updateMgr != nil,
			"local_mode":        s.localMode,
		},
	})
}

func (s *Server) handleSystemInfo(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, s.systemInfo())
}

func (s *Server) handleLogs(w http.ResponseWriter, r *http.Request) {
	action := "view"
	if strings.TrimSpace(r.URL.Query().Get("download")) != "" {
		action = "download"
	}
	if status, message := s.validateRawLogLink(r, action); status != 0 {
		writeError(w, status, message)
		return
	}
	s.mu.RLock()
	source := s.logSource
	s.mu.RUnlock()
	text := "日志缓冲尚未启用\n"
	if source != nil {
		if value := source(); strings.TrimSpace(value) != "" {
			text = value
		}
	}
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	if action == "download" {
		w.Header().Set("Content-Disposition", `attachment; filename="minihomemusic.log"`)
	}
	w.WriteHeader(http.StatusOK)
	_, _ = io.WriteString(w, text)
}

func (s *Server) handleSettingsGet(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, settingsEnvelope{
		Settings: settingsFromConfig(s.cfg.Get()),
		System:   s.systemInfo(),
		Bound:    s.getDeviceService().Configured(),
	})
}

func (s *Server) handleSettingsPut(w http.ResponseWriter, r *http.Request) {
	var patch struct {
		Account                *string                    `json:"account"`
		Password               *string                    `json:"password"`
		Cookie                 *string                    `json:"cookie"`
		Hostname               *string                    `json:"hostname"`
		MusicPath              *string                    `json:"music_path"`
		DeviceDID              *string                    `json:"device_did"`
		Proxy                  *string                    `json:"proxy"`
		ExcludeDirs            *[]string                  `json:"exclude_dirs"`
		PluginListURL          *string                    `json:"plugin_list_url"`
		UpgradeURL             *string                    `json:"upgrade_url"`
		MigrateMusicFiles      *bool                      `json:"migrate_music_files"`
		VoiceEnabled           *bool                      `json:"voice_enabled"`
		VoicePluginAutoUpgrade *bool                      `json:"voice_plugin_auto_upgrade"`
		FadeEnabled            *bool                      `json:"fade_enabled"`
		PlaylistStartMode      *string                    `json:"playlist_start_mode"`
		PlaylistPlayMode       *string                    `json:"playlist_play_mode"`
		AISelectEnabled        *bool                      `json:"ai_select_enabled"`
		AIAPIURL               *string                    `json:"ai_api_url"`
		AIAPIKey               *string                    `json:"ai_api_key"`
		AIModel                *string                    `json:"ai_model"`
		AIRecommendThemes      *[]config.AIRecommendTheme `json:"ai_recommend_themes"`
		LogArchiveEnabled      *bool                      `json:"log_archive_enabled"`
		LogArchiveIntervalDays *int                       `json:"log_archive_interval_days"`
	}
	if err := decodeJSON(r, &patch); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	before := s.cfg.Get()
	var migrationOldDir, migrationNewDir string
	if patch.MusicPath != nil {
		value := strings.TrimSpace(*patch.MusicPath)
		if value == "" {
			writeError(w, http.StatusBadRequest, "音乐目录不能为空")
			return
		}
		newAbs, absErr := filepath.Abs(s.cfg.ResolveMusicPath(value))
		if absErr != nil {
			writeError(w, http.StatusBadRequest, "解析音乐目录失败: "+absErr.Error())
			return
		}
		if !sameMusicDirectory(before.MusicPath, newAbs) {
			if err := validateMusicDirectoryTarget(newAbs); err != nil {
				writeError(w, http.StatusBadRequest, err.Error())
				return
			}
			if patch.MigrateMusicFiles != nil && *patch.MigrateMusicFiles {
				oldAbs, oldErr := filepath.Abs(before.MusicPath)
				if oldErr != nil {
					writeError(w, http.StatusBadRequest, "解析原音乐目录失败: "+oldErr.Error())
					return
				}
				if err := validateMusicMigrationPaths(oldAbs, newAbs); err != nil {
					writeError(w, http.StatusBadRequest, err.Error())
					return
				}
				migrationOldDir, migrationNewDir = oldAbs, newAbs
			}
		}
	}
	if patch.Proxy != nil {
		if _, err := online.New(strings.TrimSpace(*patch.Proxy)); err != nil {
			writeError(w, http.StatusBadRequest, err.Error())
			return
		}
	}
	updated, err := s.cfg.Update(func(c *config.Config) error {
		if patch.Account != nil {
			c.Account = strings.TrimSpace(*patch.Account)
		}
		if patch.Password != nil && *patch.Password != "" {
			c.Password = *patch.Password
		}
		if patch.Cookie != nil && strings.TrimSpace(*patch.Cookie) != "" {
			c.Cookie = strings.TrimSpace(*patch.Cookie)
		}
		if patch.Hostname != nil {
			c.Hostname = strings.TrimSpace(*patch.Hostname)
		}
		if patch.MusicPath != nil {
			value := strings.TrimSpace(*patch.MusicPath)
			if value == "" {
				return errors.New("音乐目录不能为空")
			}
			c.MusicPath = value
		}
		if patch.DeviceDID != nil {
			c.DeviceDID = strings.TrimSpace(*patch.DeviceDID)
		}
		if patch.Proxy != nil {
			c.Proxy = strings.TrimSpace(*patch.Proxy)
		}
		if patch.ExcludeDirs != nil {
			c.ExcludeDirs = config.CSVList(*patch.ExcludeDirs)
		}
		if patch.PluginListURL != nil {
			value := strings.TrimSpace(*patch.PluginListURL)
			if value != "" && !strings.HasPrefix(value, "http://") && !strings.HasPrefix(value, "https://") {
				return errors.New("插件列表地址需以 http:// 或 https:// 开头")
			}
			c.PluginListURL = value
		}
		if patch.UpgradeURL != nil {
			value := strings.TrimSpace(*patch.UpgradeURL)
			if value != "" && !strings.HasPrefix(value, "http://") && !strings.HasPrefix(value, "https://") {
				return errors.New("升级服务器地址需以 http:// 或 https:// 开头")
			}
			c.UpgradeURL = value
		}
		if patch.VoiceEnabled != nil {
			c.VoiceEnabled = *patch.VoiceEnabled
		}
		if patch.VoicePluginAutoUpgrade != nil {
			c.VoicePluginAutoUpgrade = *patch.VoicePluginAutoUpgrade
		}
		if patch.FadeEnabled != nil {
			c.FadeEnabled = *patch.FadeEnabled
		}
		if patch.PlaylistStartMode != nil {
			c.PlaylistStartMode = strings.TrimSpace(*patch.PlaylistStartMode)
		}
		if patch.PlaylistPlayMode != nil {
			c.PlaylistPlayMode = strings.TrimSpace(*patch.PlaylistPlayMode)
		}
		if patch.AISelectEnabled != nil {
			c.AISelectEnabled = *patch.AISelectEnabled
		}
		if patch.AIAPIURL != nil {
			c.AIAPIURL = strings.TrimSpace(*patch.AIAPIURL)
		}
		if patch.AIAPIKey != nil {
			if value := strings.TrimSpace(*patch.AIAPIKey); value != "" {
				c.AIAPIKey = value
			}
		}
		if patch.AIModel != nil {
			c.AIModel = strings.TrimSpace(*patch.AIModel)
		}
		if patch.LogArchiveEnabled != nil {
			if !c.LogArchiveEnabled && *patch.LogArchiveEnabled {
				c.LogArchiveLastRun = time.Now().Format(time.RFC3339)
			}
			c.LogArchiveEnabled = *patch.LogArchiveEnabled
		}
		if patch.LogArchiveIntervalDays != nil {
			value := *patch.LogArchiveIntervalDays
			if value < 1 || value > 365 {
				return errors.New("日志归档周期需在 1-365 天之间")
			}
			c.LogArchiveIntervalDays = value
		}
		if patch.AIRecommendThemes != nil {
			existing := make(map[string]config.AIRecommendTheme, len(c.AIRecommendThemes))
			for _, theme := range c.AIRecommendThemes {
				existing[theme.ID] = theme
			}
			nowText := time.Now().Format(time.RFC3339)
			next := make([]config.AIRecommendTheme, 0, len(*patch.AIRecommendThemes))
			for _, incoming := range *patch.AIRecommendThemes {
				incoming.ID = strings.TrimSpace(incoming.ID)
				if prev, ok := existing[incoming.ID]; ok && incoming.ID != "" {
					// Creation and last-refresh timestamps are owned by the
					// server; keep them when an existing theme is edited.
					incoming.CreatedAt = prev.CreatedAt
					if incoming.CreatedAt == "" {
						incoming.CreatedAt = nowText
					}
					incoming.LastRefreshedAt = prev.LastRefreshedAt
				} else {
					incoming.CreatedAt = nowText
					incoming.LastRefreshedAt = ""
				}
				next = append(next, incoming)
			}
			c.AIRecommendThemes = next
		}
		return nil
	})
	if err != nil {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeSettings,
			Action:  "settings_update",
			Status:  auditlog.StatusFailure,
			Message: "修改系统设置失败：" + err.Error(),
			Meta:    map[string]any{"error": err.Error()},
		})
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	if migrationOldDir != "" {
		migration, migrateErr := migrateMusicDirectory(migrationOldDir, migrationNewDir)
		if migrateErr != nil {
			_ = s.applyConfigChange(before, updated)
			s.recordAudit(r, auditlog.Entry{
				Type:    auditlog.TypeSettings,
				Action:  "music_migrate",
				Status:  auditlog.StatusFailure,
				Message: "迁移音乐目录文件失败：" + migrateErr.Error(),
				Meta: map[string]any{
					"from":  migrationOldDir,
					"to":    migrationNewDir,
					"error": migrateErr.Error(),
				},
			})
			s.auditSettingsChanges(r, before, updated)
			writeError(w, http.StatusInternalServerError, "配置已保存，但迁移旧音乐目录文件失败: "+migrateErr.Error())
			return
		}
		s.logger.Info("已迁移音乐目录文件",
			"from", migrationOldDir,
			"to", migrationNewDir,
			"moved", migration.Moved,
			"skipped", migration.Skipped,
		)
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeSettings,
			Action:  "music_migrate",
			Status:  auditlog.StatusSuccess,
			Message: fmt.Sprintf("迁移音乐目录文件：移动 %d 个，跳过 %d 个", migration.Moved, migration.Skipped),
			Meta: map[string]any{
				"from":    migrationOldDir,
				"to":      migrationNewDir,
				"moved":   migration.Moved,
				"skipped": migration.Skipped,
			},
		})
	}
	if err := s.applyConfigChange(before, updated); err != nil {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeSettings,
			Action:  "settings_update",
			Status:  auditlog.StatusFailure,
			Message: "配置已保存但应用设置失败：" + err.Error(),
			Meta:    map[string]any{"error": err.Error()},
		})
		s.auditSettingsChanges(r, before, updated)
		writeError(w, http.StatusInternalServerError, "配置已保存，但应用部分设置失败: "+err.Error())
		return
	}
	s.syncAIThemeFolders(before, updated)
	s.auditSettingsChanges(r, before, updated)
	writeJSON(w, http.StatusOK, settingsEnvelope{
		Settings: settingsFromConfig(s.cfg.Get()),
		System:   s.systemInfo(),
		Bound:    s.getDeviceService().Configured(),
	})
}

func equalStrings(a, b []string) bool {
	if len(a) != len(b) {
		return false
	}
	for i := range a {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}

func (s *Server) applyConfigChange(before, after config.Config) error {
	if before.MusicPath != after.MusicPath || !equalStrings(before.ExcludeDirs, after.ExcludeDirs) {
		if err := os.MkdirAll(s.cfg.MusicDir(), 0o755); err != nil {
			return fmt.Errorf("创建音乐目录失败: %w", err)
		}
		newLib := library.New(s.cfg.MusicDir(), filepath.Join(s.cfg.Dir(), "favorites.json"), after.ExcludeDirs)
		newLib.SetOnChange(s.publishLibrary)
		s.setLibrary(newLib)
		s.startScan(newLib, "config_change")
	}
	if before.Proxy != after.Proxy {
		svc, err := online.New(after.Proxy)
		if err != nil {
			return err
		}
		s.setOnline(svc)
		if s.plugins != nil {
			if err := s.plugins.SetProxy(after.Proxy); err != nil {
				return err
			}
		}
		if s.voicePlugins != nil {
			if err := s.voicePlugins.SetProxy(after.Proxy); err != nil {
				return err
			}
		}
		if s.updateMgr != nil {
			hc, err := updater.NewHTTPClient(after.Proxy)
			if err != nil {
				return err
			}
			s.updateMgr.SetClient(updater.NewClient(hc, "MiniHomeMusic/"+s.version))
		}
	}
	if before.Account != after.Account || before.Password != after.Password || before.Cookie != after.Cookie {
		wasConfigured := s.getDeviceService().Configured()
		s.getDeviceService().SetCredentials(after.Account, after.Password, after.Cookie)
		s.setDeviceError("")
		if wasConfigured != s.getDeviceService().Configured() {
			s.syncDefaultOutputTarget()
		}
		s.broker.Publish("devices", s.devicesPayload())
	}
	if before.Hostname != after.Hostname && after.Hostname != "" {
		s.player.SetBaseURL(after.Hostname)
	}
	if before.DeviceDID != after.DeviceDID {
		s.player.SetDefaultDevice(after.DeviceDID)
	}
	if before.FadeEnabled != after.FadeEnabled {
		s.getDeviceService().SetFadeEnabled(after.FadeEnabled)
	}
	if !before.VoicePluginAutoUpgrade && after.VoicePluginAutoUpgrade && s.voicePlugins != nil {
		for _, info := range s.voicePlugins.AutoUpgradeBuiltins() {
			s.logger.Info("已自动升级内置语音插件", "id", info.ID, "name", info.Name, "version", info.Version)
		}
	}
	return nil
}

func (s *Server) handleDevicesGet(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, s.devicesPayload())
}

func (s *Server) handleDevicesRefresh(w http.ResponseWriter, r *http.Request) {
	previousDID := s.cfg.Get().DeviceDID
	ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
	defer cancel()
	payload, err := s.refreshDevices(ctx)
	if err != nil {
		status := http.StatusBadGateway
		if errors.Is(err, speaker.ErrNotConfigured) || errors.Is(err, speaker.ErrNeedVerify) {
			status = http.StatusBadRequest
		}
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeSettings,
			Action:  "device_refresh",
			Status:  auditlog.StatusFailure,
			Message: "刷新小米设备失败：" + err.Error(),
			Meta:    map[string]any{"error": err.Error()},
		})
		writeError(w, status, err.Error())
		return
	}
	devicesMeta := make([]map[string]any, 0, len(payload.Devices))
	for _, device := range payload.Devices {
		devicesMeta = append(devicesMeta, map[string]any{
			"did":      device.DID,
			"name":     device.Name,
			"hardware": device.Hardware,
			"online":   device.Online,
		})
	}
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypeSettings,
		Action:  "device_refresh",
		Status:  auditlog.StatusSuccess,
		Message: fmt.Sprintf("刷新小米设备：发现 %d 台", len(payload.Devices)),
		Meta: map[string]any{
			"count":                 len(payload.Devices),
			"selected_did":          payload.SelectedDID,
			"previous_selected_did": previousDID,
			"auto_selected":         previousDID != payload.SelectedDID,
			"devices":               devicesMeta,
		},
	})
	writeJSON(w, http.StatusOK, payload)
}

func (s *Server) selectedDeviceDID() string {
	if did := s.cfg.Get().DeviceDID; did != "" {
		return did
	}
	if devices := s.getDeviceService().Devices(); len(devices) > 0 {
		return devices[0].DID
	}
	return ""
}

func (s *Server) handleDeviceStatus(w http.ResponseWriter, r *http.Request) {
	did := strings.TrimSpace(r.URL.Query().Get("did"))
	if did == "" {
		did = s.selectedDeviceDID()
	}
	if did == "" {
		writeError(w, http.StatusBadRequest, "请先选择或刷新小爱音箱")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 15*time.Second)
	defer cancel()
	status, err := s.getDeviceService().PlayerStatus(ctx, did)
	if err != nil {
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"did": did, "status": status})
}

func (s *Server) handleQRStart(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 25*time.Second)
	defer cancel()
	result, err := s.getDeviceService().StartQRLogin(ctx)
	if err != nil {
		s.logger.Warn("生成米家登录二维码失败", "error", err.Error())
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeSettings,
			Action:  "xiaomi_qr_start",
			Status:  auditlog.StatusFailure,
			Message: "生成米家登录二维码失败：" + err.Error(),
			Meta:    map[string]any{"error": err.Error()},
		})
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	s.logger.Info("已生成米家登录二维码", "expires_in", result.ExpiresIn)
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypeSettings,
		Action:  "xiaomi_qr_start",
		Status:  auditlog.StatusSuccess,
		Message: "生成米家登录二维码",
		Meta: map[string]any{
			"session_id": result.ID,
			"expires_in": result.ExpiresIn,
		},
	})
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) handleQRStatus(w http.ResponseWriter, r *http.Request) {
	id := strings.TrimSpace(r.URL.Query().Get("id"))
	wasConfigured := s.getDeviceService().Configured()
	status, err := s.getDeviceService().QRStatus(id)
	if err != nil {
		writeError(w, http.StatusNotFound, err.Error())
		return
	}
	if !wasConfigured && s.getDeviceService().Configured() {
		s.syncDefaultOutputTarget()
	}
	s.recordQRAudit(r, id, status)
	writeJSON(w, http.StatusOK, status)
}

func (s *Server) recordQRAudit(r *http.Request, id string, status speaker.QRStatus) {
	if status.Status != "authenticated" && status.Status != "error" && status.Status != "expired" {
		return
	}
	key := id + "|" + status.Status
	if _, loaded := s.qrAudit.LoadOrStore(key, struct{}{}); loaded {
		return
	}
	entry := auditlog.Entry{
		Type:   auditlog.TypeSettings,
		Action: "xiaomi_qr_login",
		Meta: map[string]any{
			"session_id": id,
			"status":     status.Status,
		},
	}
	if status.Message != "" {
		entry.Meta["detail"] = status.Message
	}
	switch status.Status {
	case "authenticated":
		entry.Status = auditlog.StatusSuccess
		entry.Message = "米家扫码登录成功，已绑定小米账号"
		if account := strings.TrimSpace(s.cfg.Get().Account); account != "" {
			entry.Meta["account"] = account
		}
	case "expired":
		entry.Status = auditlog.StatusInfo
		entry.Message = "米家登录二维码已过期"
	default:
		entry.Status = auditlog.StatusFailure
		entry.Message = "米家扫码登录失败：" + status.Message
	}
	s.recordAudit(r, entry)
}

func (s *Server) handleDeviceTTS(w http.ResponseWriter, r *http.Request) {
	var body struct {
		DID  string `json:"did"`
		Text string `json:"text"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	did := strings.TrimSpace(body.DID)
	if did == "" {
		did = s.selectedDeviceDID()
	}
	text := strings.TrimSpace(body.Text)
	if text == "" {
		text = "小爱同学，MiniHomeMusic 已经连接"
	}
	if len([]rune(text)) > 120 {
		writeError(w, http.StatusBadRequest, "语音内容过长（最多 120 字）")
		return
	}
	if did == "" {
		writeError(w, http.StatusBadRequest, "请先选择或刷新小爱音箱")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 15*time.Second)
	defer cancel()
	if err := s.getDeviceService().TTS(ctx, did, text); err != nil {
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

func (s *Server) handleLibraryStatus(w http.ResponseWriter, r *http.Request) {
	lib := s.getLibrary()
	writeJSON(w, http.StatusOK, libraryEvent{Status: lib.Status(), Playlists: lib.Playlists()})
}

func (s *Server) handlePlaylists(w http.ResponseWriter, r *http.Request) {
	playlists := s.getLibrary().Playlists()
	if playlists == nil {
		playlists = []model.Playlist{}
	}
	writeJSON(w, http.StatusOK, map[string]any{"playlists": playlists})
}

func (s *Server) handleLibraryTracks(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	playlistID := q.Get("id")
	if playlistID == "" {
		playlistID = q.Get("playlist")
	}
	if playlistID == "" {
		playlistID = "all"
	}
	query := q.Get("q")
	tracks, total := s.getLibrary().Tracks(playlistID, query)
	if tracks == nil {
		tracks = []model.Track{}
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"playlist": playlistID,
		"query":    query,
		"total":    total,
		"tracks":   tracks,
	})
}

func (s *Server) handleLibraryRefresh(w http.ResponseWriter, r *http.Request) {
	lib := s.getLibrary()
	if lib.Status().Scanning {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeSystem,
			Action:  "library_refresh",
			Status:  auditlog.StatusInfo,
			Message: "曲库正在扫描中，已忽略重复刷新请求",
			Meta:    map[string]any{"scanning": true, "tracks": lib.Status().Tracks},
		})
		writeJSON(w, http.StatusAccepted, map[string]any{"started": true, "status": lib.Status()})
		return
	}
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypeSystem,
		Action:  "library_refresh",
		Status:  auditlog.StatusInfo,
		Message: "请求刷新音乐库",
		Meta:    map[string]any{"music_path": lib.MusicDir()},
	})
	s.startScan(lib, "manual")
	writeJSON(w, http.StatusAccepted, map[string]any{"started": true})
}

func (s *Server) handleCover(w http.ResponseWriter, r *http.Request) {
	id := r.URL.Query().Get("id")
	data, mime, err := s.getLibrary().Cover(id)
	if err != nil {
		http.NotFound(w, r)
		return
	}
	w.Header().Set("Content-Type", mime)
	w.Header().Set("Content-Length", strconv.Itoa(len(data)))
	w.Header().Set("Cache-Control", "public, max-age=3600")
	if r.Method == http.MethodHead {
		return
	}
	_, _ = w.Write(data)
}

func (s *Server) handleLyrics(w http.ResponseWriter, r *http.Request) {
	id := r.URL.Query().Get("id")
	lyrics, err := s.getLibrary().Lyrics(id)
	if err != nil {
		if errors.Is(err, library.ErrNotFound) {
			writeError(w, http.StatusNotFound, "歌曲不存在")
			return
		}
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"lyrics": lyrics})
}

func (s *Server) handleFavoritesGet(w http.ResponseWriter, r *http.Request) {
	favorites := s.getLibrary().Favorites()
	if favorites == nil {
		favorites = []model.Track{}
	}
	writeJSON(w, http.StatusOK, map[string]any{"favorites": favorites})
}

func (s *Server) handleFavoriteToggle(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Track    model.Track `json:"track"`
		Favorite bool        `json:"favorite"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	track, err := s.sanitizeTrack(body.Track)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	favorites, err := s.getLibrary().SetFavorite(track, body.Favorite)
	if err != nil {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeSystem,
			Action:  "favorite",
			Status:  auditlog.StatusFailure,
			Message: "更新收藏失败：" + auditTrackLabel(&track),
			Meta: map[string]any{
				"track_id": track.ID,
				"title":    track.Title,
				"artist":   track.Artist,
				"favorite": body.Favorite,
				"error":    err.Error(),
			},
		})
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	action := "取消收藏"
	if body.Favorite {
		action = "加入收藏"
	}
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypeSystem,
		Action:  "favorite",
		Status:  auditlog.StatusSuccess,
		Message: action + "：" + auditTrackLabel(&track),
		Meta: map[string]any{
			"track_id": track.ID,
			"title":    track.Title,
			"artist":   track.Artist,
			"source":   track.Source,
			"favorite": body.Favorite,
		},
	})
	if favorites == nil {
		favorites = []model.Track{}
	}
	writeJSON(w, http.StatusOK, map[string]any{"favorites": favorites})
}

func (s *Server) sanitizeTrack(track model.Track) (model.Track, error) {
	switch track.Type {
	case "local":
		canonical, ok := s.getLibrary().Track(track.ID)
		if !ok {
			return model.Track{}, errors.New("本地歌曲不存在或已移出曲库")
		}
		return canonical, nil
	case "online":
		if pluginID, itemID := pluginTrackRef(track); pluginID != "" {
			return s.sanitizePluginTrack(track, pluginID, itemID)
		}
		source := strings.ToLower(strings.TrimSpace(track.Source))
		if source == "" {
			source = online.SourceNetease
		}
		if source != online.SourceNetease {
			return model.Track{}, errors.New("不支持的在线音源")
		}
		remoteID := strings.TrimSpace(track.RemoteID)
		if remoteID == "" {
			parts := strings.Split(track.ID, ":")
			if len(parts) >= 3 {
				remoteID = parts[2]
			}
		}
		if remoteID == "" {
			return model.Track{}, errors.New("缺少在线歌曲 ID")
		}
		for _, char := range remoteID {
			if char < '0' || char > '9' {
				return model.Track{}, errors.New("无效的在线歌曲 ID")
			}
		}
		clean := track
		clean.ID = "online:" + online.SourceNetease + ":" + remoteID
		clean.Type = "online"
		clean.Source = online.SourceNetease
		clean.RemoteID = remoteID
		clean.StreamURL = "/api/stream/online?source=" + online.SourceNetease + "&id=" + remoteID
		clean.Title = strings.TrimSpace(clean.Title)
		if clean.Title == "" {
			clean.Title = "未知歌曲"
		}
		clean.Artist = strings.TrimSpace(clean.Artist)
		clean.Album = strings.TrimSpace(clean.Album)
		if clean.Duration < 0 || clean.Duration > 24*3600 {
			clean.Duration = 0
		}
		if strings.HasPrefix(clean.Cover, "http://") {
			clean.Cover = "https://" + strings.TrimPrefix(clean.Cover, "http://")
		}
		if !strings.HasPrefix(clean.Cover, "https://") {
			clean.Cover = ""
		}
		clean.Path = ""
		clean.PlaylistID = ""
		clean.PlaylistName = ""
		clean.Filename = ""
		return clean, nil
	default:
		return model.Track{}, errors.New("未知歌曲类型")
	}
}

func (s *Server) handleSearch(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	query := strings.TrimSpace(q.Get("q"))
	if query == "" {
		query = strings.TrimSpace(q.Get("keyword"))
	}
	source := strings.TrimSpace(q.Get("source"))
	if source == "" {
		source = s.cfg.Get().OnlineSource
	}
	if source == "" {
		source = online.SourceNetease
	}
	if source != online.SourceNetease && source != "all" && !strings.HasPrefix(source, "plugin:") {
		if mgr := s.getPlugins(); mgr == nil {
			writeError(w, http.StatusBadRequest, "不支持的在线音源: "+source)
			return
		} else if _, ok := mgr.Plugin(source); !ok {
			writeError(w, http.StatusBadRequest, "不支持的在线音源: "+source)
			return
		}
	}
	limit := defaultSearchPageSize
	if raw := q.Get("limit"); raw != "" {
		if parsed, err := strconv.Atoi(raw); err == nil && parsed > 0 {
			limit = parsed
		}
	}
	if limit > maxSearchPageSize {
		limit = maxSearchPageSize
	}
	page := 1
	if raw := q.Get("page"); raw != "" {
		if parsed, err := strconv.Atoi(raw); err == nil && parsed > 0 {
			page = parsed
		}
	}
	if page > maxSearchPageNumber {
		page = maxSearchPageNumber
	}
	if query == "" {
		writeJSON(w, http.StatusOK, map[string]any{
			"query":    "",
			"source":   source,
			"page":     page,
			"limit":    limit,
			"total":    0,
			"has_more": false,
			"results":  []model.Track{},
		})
		return
	}
	outcome, err := s.searchTracks(r.Context(), source, query, page, limit)
	warnings := outcome.Warnings
	if err != nil {
		s.logger.Warn("在线搜索歌曲失败", "query", query, "source", source, "page", page, "limit", limit, "error", err.Error())
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeSystem,
			Action:  "online_search",
			Status:  auditlog.StatusFailure,
			Message: fmt.Sprintf("在线搜索“%s”（%s）失败：%s", query, source, err.Error()),
			Meta: map[string]any{
				"query":    query,
				"source":   source,
				"page":     page,
				"limit":    limit,
				"warnings": warnings,
				"error":    err.Error(),
			},
		})
		status := http.StatusBadGateway
		if strings.Contains(err.Error(), "不支持的在线音源") {
			status = http.StatusBadRequest
		} else if strings.Contains(err.Error(), "在线音乐服务不可用") {
			status = http.StatusServiceUnavailable
		}
		writeError(w, status, err.Error())
		return
	}
	results := outcome.Results
	if results == nil {
		results = []model.Track{}
	}
	s.logger.Info("在线搜索歌曲", "query", query, "source", source, "page", page, "limit", limit, "results", len(results), "warnings", len(warnings))
	message := fmt.Sprintf("在线搜索“%s”（%s）：找到 %d 首歌曲", query, source, len(results))
	if page > 1 {
		message += fmt.Sprintf("（第 %d 页）", page)
	}
	if len(warnings) > 0 {
		message += fmt.Sprintf("，%d 个来源失败", len(warnings))
	}
	meta := map[string]any{
		"query":         query,
		"source":        source,
		"page":          page,
		"limit":         limit,
		"total":         outcome.Total,
		"has_more":      outcome.HasMore,
		"result_count":  len(results),
		"warning_count": len(warnings),
	}
	if len(results) > 0 {
		meta["first_title"] = results[0].Title
		meta["first_artist"] = results[0].Artist
		meta["first_source"] = results[0].Provider
	}
	if len(warnings) > 0 {
		meta["warnings"] = warnings
	}
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypeSystem,
		Action:  "online_search",
		Status:  auditlog.StatusSuccess,
		Message: message,
		Meta:    meta,
	})
	payload := map[string]any{
		"query":    query,
		"source":   source,
		"page":     page,
		"limit":    limit,
		"total":    outcome.Total,
		"has_more": outcome.HasMore,
		"results":  results,
	}
	if len(warnings) > 0 {
		payload["warnings"] = warnings
	}
	writeJSON(w, http.StatusOK, payload)
}

func contentTypeForExt(ext string) string {
	switch strings.ToLower(ext) {
	case ".mp3":
		return "audio/mpeg"
	case ".flac":
		return "audio/flac"
	case ".m4a", ".mp4", ".m4b":
		return "audio/mp4"
	case ".aac":
		return "audio/aac"
	case ".wav":
		return "audio/wav"
	case ".ogg", ".oga", ".opus":
		return "audio/ogg"
	default:
		return "application/octet-stream"
	}
}

func (s *Server) handleLocalStream(w http.ResponseWriter, r *http.Request) {
	id := r.URL.Query().Get("id")
	s.logger.Info("本地音频流请求", "id", id, "remote", r.RemoteAddr, "range", r.Header.Get("Range"))
	filePath, ok := s.getLibrary().FilePath(id)
	if !ok {
		http.NotFound(w, r)
		return
	}
	f, err := os.Open(filePath)
	if err != nil {
		http.NotFound(w, r)
		return
	}
	defer f.Close()
	info, err := f.Stat()
	if err != nil || info.IsDir() {
		http.NotFound(w, r)
		return
	}
	w.Header().Set("Content-Type", contentTypeForExt(filepath.Ext(filePath)))
	w.Header().Set("Cache-Control", "private, max-age=0")
	http.ServeContent(w, r, filepath.Base(filePath), info.ModTime(), f)
}

func (s *Server) handleOnlineStream(w http.ResponseWriter, r *http.Request) {
	source := r.URL.Query().Get("source")
	if source == "" {
		source = online.SourceNetease
	}
	id := r.URL.Query().Get("id")
	s.logger.Info("在线音频流请求", "source", source, "id", id, "remote", r.RemoteAddr, "range", r.Header.Get("Range"))
	svc := s.getOnline()
	if svc == nil {
		http.Error(w, "在线音乐服务不可用", http.StatusServiceUnavailable)
		return
	}
	svc.Stream(w, r, source, id)
}

func compactPlayerResponse(r *http.Request, state player.State) player.State {
	switch strings.ToLower(strings.TrimSpace(r.URL.Query().Get("omit_queue"))) {
	case "1", "true", "yes":
		return state.WithoutQueue()
	}
	return state
}

func (s *Server) handlePlayerGet(w http.ResponseWriter, r *http.Request) {
	state := s.player.State()
	if !s.isLANRequest(r) {
		state.DeviceDID = ""
	}
	writeJSON(w, http.StatusOK, state)
}

func (s *Server) handlePlayerPlay(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Track     *model.Track  `json:"track"`
		Queue     []model.Track `json:"queue"`
		Index     *int          `json:"index"`
		Target    string        `json:"target"`
		DeviceDID string        `json:"device_did"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	if strings.TrimSpace(body.Target) == player.TargetSpeaker && !s.isLANRequest(r) {
		writeAuthError(w, http.StatusForbidden, "lan_only", "小爱音箱播放仅支持局域网访问")
		return
	}
	if body.Track == nil && len(body.Queue) == 0 {
		writeError(w, http.StatusBadRequest, "缺少要播放的歌曲")
		return
	}

	var queue []model.Track
	var selected model.Track
	selectedIndex := 0
	if len(body.Queue) > 0 {
		indexMap := make(map[int]int, len(body.Queue))
		invalidSelected := false
		for i, item := range body.Queue {
			clean, err := s.sanitizeTrack(item)
			if err != nil {
				if body.Index != nil && *body.Index == i {
					invalidSelected = true
				}
				continue
			}
			indexMap[i] = len(queue)
			queue = append(queue, clean)
		}
		if invalidSelected {
			writeError(w, http.StatusBadRequest, "选中的歌曲无效")
			return
		}
		if len(queue) == 0 {
			writeError(w, http.StatusBadRequest, "播放队列中没有有效歌曲")
			return
		}
		found := -1
		if body.Index != nil {
			if mapped, ok := indexMap[*body.Index]; ok {
				found = mapped
			}
		}
		if found < 0 && body.Track != nil {
			clean, err := s.sanitizeTrack(*body.Track)
			if err != nil {
				writeError(w, http.StatusBadRequest, err.Error())
				return
			}
			for i := range queue {
				if queue[i].ID == clean.ID {
					found = i
					break
				}
			}
			if found < 0 {
				// The requested track was supplied separately; prepend it.
				queue = append([]model.Track{clean}, queue...)
				found = 0
			}
		}
		if found < 0 {
			found = 0
		}
		selectedIndex = found
		selected = queue[found]
	} else {
		clean, err := s.sanitizeTrack(*body.Track)
		if err != nil {
			writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		queue = []model.Track{clean}
		selected = clean
		selectedIndex = 0
	}

	state := s.player.State()
	target := body.Target
	if target == "" {
		target = state.Target
	}
	if target == "" {
		target = player.TargetBrowser
	}
	if target != player.TargetBrowser && target != player.TargetSpeaker {
		writeError(w, http.StatusBadRequest, "未知播放目标")
		return
	}
	if target == player.TargetSpeaker && !s.isLANRequest(r) {
		writeAuthError(w, http.StatusForbidden, "lan_only", "小爱音箱播放仅支持局域网访问")
		return
	}
	did := strings.TrimSpace(body.DeviceDID)
	if did == "" {
		did = state.DeviceDID
	}
	if did == "" {
		did = s.selectedDeviceDID()
	}
	if target == player.TargetSpeaker && did == "" {
		writeError(w, http.StatusBadRequest, "请先连接并选择小爱音箱")
		return
	}

	if selected.Type == "online" {
		ctx, cancel := context.WithTimeout(r.Context(), 20*time.Second)
		if selected.PluginID != "" || strings.HasPrefix(selected.Source, "plugin:") {
			mgr := s.getPlugins()
			if mgr == nil {
				cancel()
				s.auditPlaybackFailure(r, "play", "播放", errors.New("插件系统不可用"), &selected, target)
				writeError(w, http.StatusBadRequest, "插件系统不可用")
				return
			}
			_, err := mgr.Resolve(ctx, selected, "standard")
			cancel()
			if err != nil {
				s.auditPlaybackFailure(r, "play", "播放", err, &selected, target)
				writeError(w, http.StatusBadRequest, err.Error())
				return
			}
		} else {
			svc := s.getOnline()
			if svc == nil {
				cancel()
				s.auditPlaybackFailure(r, "play", "播放", errors.New("在线音乐服务不可用"), &selected, target)
				writeError(w, http.StatusServiceUnavailable, "在线音乐服务不可用")
				return
			}
			_, err := svc.Resolve(ctx, selected.Source, selected.RemoteID)
			cancel()
			if err != nil {
				s.auditPlaybackFailure(r, "play", "播放", err, &selected, target)
				writeError(w, http.StatusBadRequest, err.Error())
				return
			}
		}
	}

	result, err := s.withPlaybackAudit(r, "manual", func() (player.State, error) {
		return s.player.Play(r.Context(), player.PlayRequest{
			Track:     &selected,
			Queue:     queue,
			Index:     &selectedIndex,
			Target:    target,
			DeviceDID: did,
			BaseURL:   s.requestBaseURL(r),
		})
	})
	if err != nil {
		s.auditPlaybackFailure(r, "play", "播放", err, &selected, target)
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, compactPlayerResponse(r, result))
}

func (s *Server) handlePlayerPause(w http.ResponseWriter, r *http.Request) {
	if rejectSpeakerControlForRemote(s, w, r) {
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 20*time.Second)
	defer cancel()
	state, err := s.player.Pause(ctx)
	if err != nil {
		s.auditPlaybackFailure(r, "pause", "暂停播放", err, s.player.State().Track, s.player.State().Target)
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	s.auditPlaybackControl(r, "pause", "暂停播放", state)
	writeJSON(w, http.StatusOK, compactPlayerResponse(r, state))
}

func (s *Server) handlePlayerResume(w http.ResponseWriter, r *http.Request) {
	if rejectSpeakerControlForRemote(s, w, r) {
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 20*time.Second)
	defer cancel()
	state, err := s.player.Resume(ctx)
	if err != nil {
		s.auditPlaybackFailure(r, "resume", "继续播放", err, s.player.State().Track, s.player.State().Target)
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	s.auditPlaybackControl(r, "resume", "继续播放", state)
	writeJSON(w, http.StatusOK, compactPlayerResponse(r, state))
}

func (s *Server) handlePlayerStop(w http.ResponseWriter, r *http.Request) {
	if rejectSpeakerControlForRemote(s, w, r) {
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 20*time.Second)
	defer cancel()
	state, err := s.player.Stop(ctx)
	if err != nil {
		s.auditPlaybackFailure(r, "stop", "停止播放", err, s.player.State().Track, s.player.State().Target)
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	s.auditPlaybackControl(r, "stop", "停止播放", state)
	writeJSON(w, http.StatusOK, compactPlayerResponse(r, state))
}

func (s *Server) handlePlayerNext(w http.ResponseWriter, r *http.Request) {
	if rejectSpeakerControlForRemote(s, w, r) {
		return
	}
	var body struct {
		Auto bool `json:"auto"`
	}
	if err := decodeJSON(r, &body); err != nil && !errors.Is(err, io.EOF) {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 20*time.Second)
	defer cancel()
	state, err := s.withPlaybackAudit(r, func() string {
		if body.Auto {
			return "auto_next"
		}
		return "next"
	}(), func() (player.State, error) {
		return s.player.Next(ctx, body.Auto)
	})
	if err != nil {
		s.auditPlaybackFailure(r, "next", "下一首", err, s.player.State().Track, s.player.State().Target)
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, compactPlayerResponse(r, state))
}

func (s *Server) handlePlayerPrev(w http.ResponseWriter, r *http.Request) {
	if rejectSpeakerControlForRemote(s, w, r) {
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 20*time.Second)
	defer cancel()
	state, err := s.withPlaybackAudit(r, "prev", func() (player.State, error) {
		return s.player.Previous(ctx)
	})
	if err != nil {
		s.auditPlaybackFailure(r, "prev", "上一首", err, s.player.State().Track, s.player.State().Target)
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, compactPlayerResponse(r, state))
}

func (s *Server) handlePlayerMode(w http.ResponseWriter, r *http.Request) {
	if rejectSpeakerControlForRemote(s, w, r) {
		return
	}
	var body struct {
		Mode string `json:"mode"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	state, err := s.player.SetMode(body.Mode)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypePlayback,
		Action:  "mode",
		Status:  auditlog.StatusSuccess,
		Message: "切换播放模式：" + state.Mode,
		Meta: map[string]any{
			"mode":   state.Mode,
			"target": state.Target,
		},
	})
	writeJSON(w, http.StatusOK, compactPlayerResponse(r, state))
}

func (s *Server) handlePlayerVolume(w http.ResponseWriter, r *http.Request) {
	if rejectSpeakerControlForRemote(s, w, r) {
		return
	}
	var body struct {
		Volume int `json:"volume"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 15*time.Second)
	defer cancel()
	state, err := s.player.SetVolume(ctx, body.Volume)
	if err != nil {
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, compactPlayerResponse(r, state))
}

func (s *Server) handlePlayerTarget(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Target    string `json:"target"`
		DeviceDID string `json:"device_did"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	if body.Target == player.TargetSpeaker && !s.isLANRequest(r) {
		writeAuthError(w, http.StatusForbidden, "lan_only", "小爱音箱播放仅支持局域网访问")
		return
	}
	did := strings.TrimSpace(body.DeviceDID)
	if did == "" {
		did = s.selectedDeviceDID()
	}
	previous := s.player.State()
	ctx, cancel := context.WithTimeout(r.Context(), 20*time.Second)
	defer cancel()
	state, err := s.withPlaybackAudit(r, "target_switch", func() (player.State, error) {
		return s.player.SetTarget(ctx, body.Target, did, s.requestBaseURL(r))
	})
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	if previous.Target != state.Target || previous.DeviceDID != state.DeviceDID {
		s.recordAudit(r, auditlog.Entry{
			Type:   auditlog.TypePlayback,
			Action: "target_switch",
			Status: auditlog.StatusSuccess,
			Message: fmt.Sprintf("切换播放输出：%s → %s",
				playbackOutputLabel(previous.Target), playbackOutputLabel(state.Target)),
			Meta: map[string]any{
				"old_target":     previous.Target,
				"target":         state.Target,
				"old_device_did": previous.DeviceDID,
				"device_did":     state.DeviceDID,
			},
		})
	}
	writeJSON(w, http.StatusOK, compactPlayerResponse(r, state))
}

func (s *Server) handlePlayerSeek(w http.ResponseWriter, r *http.Request) {
	if rejectSpeakerControlForRemote(s, w, r) {
		return
	}
	var body struct {
		Position float64 `json:"position"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	state, err := s.player.Seek(body.Position)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, compactPlayerResponse(r, state))
}

func (s *Server) handlePlayerSync(w http.ResponseWriter, r *http.Request) {
	if rejectSpeakerControlForRemote(s, w, r) {
		return
	}
	var body struct {
		Position float64 `json:"position"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	s.player.SyncPosition(body.Position)
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

func (s *Server) handleQueueRemove(w http.ResponseWriter, r *http.Request) {
	if rejectSpeakerControlForRemote(s, w, r) {
		return
	}
	var body struct {
		Index int `json:"index"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 20*time.Second)
	defer cancel()
	state, err := s.withPlaybackAudit(r, "queue_remove", func() (player.State, error) {
		return s.player.RemoveFromQueue(ctx, body.Index)
	})
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, state)
}

func (s *Server) handleQueueClear(w http.ResponseWriter, r *http.Request) {
	if rejectSpeakerControlForRemote(s, w, r) {
		return
	}
	before := s.player.State()
	ctx, cancel := context.WithTimeout(r.Context(), 20*time.Second)
	defer cancel()
	state := s.player.ClearQueue(ctx)
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypePlayback,
		Action:  "queue_clear",
		Status:  auditlog.StatusSuccess,
		Message: fmt.Sprintf("清空播放队列（%d 首）", len(before.Queue)),
		Meta: map[string]any{
			"queue_size": len(before.Queue),
			"target":     state.Target,
		},
	})
	writeJSON(w, http.StatusOK, state)
}

func (s *Server) handleEvents(w http.ResponseWriter, r *http.Request) {
	flusher, ok := w.(http.Flusher)
	if !ok {
		http.Error(w, "streaming unsupported", http.StatusInternalServerError)
		return
	}
	h := w.Header()
	h.Set("Content-Type", "text/event-stream; charset=utf-8")
	h.Set("Cache-Control", "no-cache, no-transform")
	h.Set("Connection", "keep-alive")
	h.Set("X-Accel-Buffering", "no")
	w.WriteHeader(http.StatusOK)
	flusher.Flush()

	events, unsubscribe := s.broker.Subscribe()
	defer unsubscribe()

	compact := strings.TrimSpace(r.URL.Query().Get("compact")) == "1"
	lan := s.isLANRequest(r)
	initialPlayer := scrubPlayerStateForRemote(s.player.State(), lan)
	lastQueueRevision := initialPlayer.QueueRevision
	compactPlayerEvent := func(data []byte) []byte {
		var state player.State
		if err := json.Unmarshal(data, &state); err != nil {
			return data
		}
		if !lan {
			state.DeviceDID = ""
		}
		if compact {
			if state.QueueRevision == lastQueueRevision {
				state = state.WithoutQueue()
			} else {
				lastQueueRevision = state.QueueRevision
			}
		}
		encoded, err := json.Marshal(state)
		if err != nil {
			return data
		}
		return encoded
	}

	sendInitial := func(name string, payload any) bool {
		data, err := json.Marshal(payload)
		if err != nil {
			return true
		}
		if _, err := fmt.Fprintf(w, "event: %s\ndata: %s\n\n", name, data); err != nil {
			return false
		}
		flusher.Flush()
		return true
	}
	if !sendInitial("player", initialPlayer) {
		return
	}
	lib := s.getLibrary()
	if lib != nil && !sendInitial("library", libraryEvent{Status: lib.Status(), Playlists: lib.Playlists()}) {
		return
	}
	if lan {
		if !sendInitial("devices", s.devicesPayload()) {
			return
		}
	}

	ticker := time.NewTicker(20 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-r.Context().Done():
			return
		case <-ticker.C:
			if _, err := io.WriteString(w, ": keepalive\n\n"); err != nil {
				return
			}
			flusher.Flush()
		case event, ok := <-events:
			if !ok {
				return
			}
			name := event.Name
			data := event.Data
			if name == "devices" && !lan {
				continue
			}
			if name == "player" && (compact || !lan) {
				data = compactPlayerEvent(data)
			}
			if _, err := fmt.Fprintf(w, "event: %s\ndata: %s\n\n", name, data); err != nil {
				return
			}
			flusher.Flush()
		}
	}
}

func scrubPlayerStateForRemote(state player.State, lan bool) player.State {
	if !lan {
		state.DeviceDID = ""
	}
	return state
}

func scrubPlayerEventData(data []byte) []byte {
	var payload map[string]any
	if err := json.Unmarshal(data, &payload); err != nil {
		return data
	}
	delete(payload, "device_did")
	scrubbed, err := json.Marshal(payload)
	if err != nil {
		return data
	}
	return scrubbed
}
