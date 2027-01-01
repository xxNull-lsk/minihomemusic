package server

import (
	"context"
	"errors"
	"fmt"
	"io/fs"
	"log/slog"
	"net"
	"net/http"
	"os"
	"path"
	"path/filepath"
	"runtime/debug"
	"sort"
	"strings"
	"sync"
	"time"

	"minihomemusic/internal/auditlog"
	"minihomemusic/internal/auth"
	"minihomemusic/internal/config"
	"minihomemusic/internal/library"
	"minihomemusic/internal/model"
	"minihomemusic/internal/online"
	"minihomemusic/internal/player"
	"minihomemusic/internal/plugins"
	"minihomemusic/internal/speaker"
	"minihomemusic/internal/updater"
	"minihomemusic/internal/voiceplugins"
	"minihomemusic/internal/xiaomiadapter"
	"minihomemusic/web"
)

// onlineService is the subset of the online music client used by the HTTP
// layer. Keeping it as an interface also lets tests inject a deterministic
// downloader.
type onlineService interface {
	Search(ctx context.Context, query string, limit int) ([]model.Track, error)
	SearchPage(ctx context.Context, query string, offset, limit int) ([]model.Track, int, error)
	Resolve(ctx context.Context, source, id string) (string, error)
	Stream(w http.ResponseWriter, r *http.Request, source, id string)
	DownloadTrack(ctx context.Context, source, id, destDir, baseName string) (string, error)
}

// Server wires the library, online search, speaker ports, player and HTTP API.
type Server struct {
	cfg     *config.Store
	version string
	logger  *slog.Logger
	started time.Time
	broker  *Broker

	mu     sync.RWMutex
	lib    *library.Library
	online onlineService

	// Device and speaker integrations are accessed only through neutral ports
	// so application services never depend on the concrete Xiaomi client.
	devices speaker.DeviceService
	speaker speaker.SpeakerController

	player        *player.Player
	plugins       *plugins.Manager
	voicePlugins  *voiceplugins.Manager
	updateMgr     *updater.Manager
	localMode     bool
	audit         *auditlog.Store
	auditArchives *auditlog.ArchiveManager
	logArchiveMu  sync.Mutex

	autoMetaMu        sync.Mutex
	autoMetaAttempted map[string]bool
	autoMetaRunning   map[string]bool

	playbackAuditMu        sync.Mutex
	lastPlaybackToken      int64
	playbackTriggerMu      sync.Mutex
	playbackTrigger        string
	playbackTriggerRequest *http.Request
	qrAudit                sync.Map

	sessions     *auth.Manager
	loginLimiter *auth.Limiter
	streamSecret []byte

	deviceMu            sync.Mutex
	deviceErrMu         sync.RWMutex
	deviceError         string
	scanMu              sync.Mutex
	scanCancel          context.CancelFunc
	voiceDownloadMu     sync.Mutex
	recommendMu         sync.Mutex
	scheduledRecommends sync.Map
	staticFS            fs.FS
	fileServer          http.Handler
	handler             http.Handler
	logSource           func() string
}

// SetLogSource registers the provider used by GET /api/logs.
func (s *Server) SetLogSource(source func() string) {
	s.mu.Lock()
	s.logSource = source
	s.mu.Unlock()
}

// Options tweaks server behaviour for embedded / local standalone mode.
type Options struct {
	LocalMode      bool
	DisableUpdater bool
}

// New constructs the server and its dependencies.
func New(cfg *config.Store, version string, logger *slog.Logger) (*Server, error) {
	return NewWithOptions(cfg, version, logger, Options{})
}

// NewWithOptions constructs the server with optional embedded-mode behaviour.
func NewWithOptions(cfg *config.Store, version string, logger *slog.Logger, opts Options) (*Server, error) {
	if logger == nil {
		logger = slog.Default()
	}
	if version == "" {
		version = "dev"
	}
	c := cfg.Get()
	if err := os.MkdirAll(cfg.MusicDir(), 0o755); err != nil {
		logger.Warn("创建音乐目录失败", "path", cfg.MusicDir(), "err", err)
	}
	onlineSvc, err := online.New(c.Proxy)
	if err != nil {
		return nil, err
	}
	pluginMgr, err := plugins.New(filepath.Join(cfg.Dir(), "plugins"), c.Proxy, logger)
	if err != nil {
		return nil, err
	}
	voicePluginMgr, err := voiceplugins.New(filepath.Join(cfg.Dir(), "voice_plugins"), c.Proxy, logger)
	if err != nil {
		return nil, err
	}
	if c.VoicePluginAutoUpgrade {
		for _, info := range voicePluginMgr.AutoUpgradeBuiltins() {
			logger.Info("启动时已自动升级内置语音插件", "id", info.ID, "name", info.Name, "version", info.Version)
		}
	}
	var updateMgr *updater.Manager
	if !opts.DisableUpdater {
		updateHTTP, err := updater.NewHTTPClient(c.Proxy)
		if err != nil {
			return nil, err
		}
		updateMgr = updater.NewManager(updater.Options{
			Client:         updater.NewClient(updateHTTP, "MiniHomeMusic/"+version),
			CurrentVersion: version,
			Logger:         logger,
			ConfigPath:     cfg.Path(),
		})
	}

	deviceAdapter := xiaomiadapter.NewClient(filepath.Join(cfg.Dir(), ".mi.token"), logger)
	deviceAdapter.SetCredentials(c.Account, c.Password, c.Cookie)
	deviceAdapter.SetFadeEnabled(c.FadeEnabled)
	voicePluginMgr.SetMiHome(deviceAdapter.MiHomeService())

	lib := library.New(cfg.MusicDir(), filepath.Join(cfg.Dir(), "favorites.json"), c.ExcludeDirs)
	p := player.New(deviceAdapter)
	defaultTarget := player.TargetBrowser
	if deviceAdapter.Configured() {
		defaultTarget = player.TargetSpeaker
	}
	p.ConfigureDefault(defaultTarget, c.DeviceDID)
	if c.Hostname != "" {
		p.SetBaseURL(c.Hostname)
	}
	broker := NewBroker()
	auditStore, err := auditlog.NewStore(filepath.Join(cfg.Dir(), "logs", "audit.jsonl"), 5000)
	if err != nil {
		logger.Warn("初始化系统日志存储失败，改用内存模式", "err", err)
		auditStore, _ = auditlog.NewStore("", 5000)
	}
	auditArchives := auditlog.NewArchiveManager(filepath.Join(cfg.Dir(), "logs", "archives"))
	streamSecret, err := newStreamSecret()
	if err != nil {
		return nil, err
	}

	s := &Server{
		cfg:           cfg,
		version:       version,
		logger:        logger,
		started:       time.Now(),
		broker:        broker,
		lib:           lib,
		online:        onlineSvc,
		devices:       deviceAdapter,
		speaker:       deviceAdapter,
		player:        p,
		plugins:       pluginMgr,
		voicePlugins:  voicePluginMgr,
		updateMgr:     updateMgr,
		localMode:     opts.LocalMode,
		audit:         auditStore,
		auditArchives: auditArchives,
		staticFS:      web.DistFS(),

		sessions:     auth.NewManager(),
		loginLimiter: auth.NewLimiter(),
		streamSecret: streamSecret,
	}
	lib.SetOnChange(s.publishLibrary)
	if updateMgr != nil {
		updateMgr.SetEventHook(func(event string, status updater.Status) {
			s.recordUpdateEvent(event, status)
		})
	}
	p.SetOnUpdate(func(state player.State) {
		s.broker.Publish("player", state)
		s.auditPlaybackState(state)
		if state.Playing && state.Track != nil && state.Track.Type == "local" {
			s.triggerAutoMetadata(state.Track.ID)
		}
	})
	p.SetStreamURLDecorator(s.decorateSpeakerStreamURL)
	s.fileServer = http.FileServer(http.FS(s.staticFS))
	s.handler = s.wrap(s.routes())
	return s, nil
}

func (s *Server) Handler() http.Handler { return s.handler }

// Close releases the player's automatic playback resources without stopping the device.
func (s *Server) Close() {
	s.player.Close()
}

func (s *Server) getLibrary() *library.Library {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.lib
}

func (s *Server) getOnline() onlineService {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.online
}

func (s *Server) setLibrary(lib *library.Library) {
	s.mu.Lock()
	s.lib = lib
	s.mu.Unlock()
}

func (s *Server) setOnline(svc onlineService) {
	s.mu.Lock()
	s.online = svc
	s.mu.Unlock()
}

func (s *Server) getDeviceService() speaker.DeviceService {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.devices
}

// syncDefaultOutputTarget aligns the idle default output with Xiaomi binding:
// an unbound instance defaults to browser playback; a verified Xiaomi account
// defaults to the speaker. Active playback is never interrupted.
func (s *Server) syncDefaultOutputTarget() {
	if s == nil || s.player == nil {
		return
	}
	target := player.TargetBrowser
	did := ""
	if svc := s.getDeviceService(); svc != nil && svc.Configured() {
		target = player.TargetSpeaker
		if s.cfg != nil {
			did = s.cfg.Get().DeviceDID
		}
	}
	s.player.ConfigureDefault(target, did)
}

func (s *Server) setDeviceService(svc speaker.DeviceService) {
	s.mu.Lock()
	s.devices = svc
	s.mu.Unlock()
}

func (s *Server) getSpeakerController() speaker.SpeakerController {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.speaker
}

// setSpeakerController swaps the speaker output port and keeps the player
// pointing at the same controller. Tests use this to avoid real devices.
func (s *Server) setSpeakerController(ctrl speaker.SpeakerController) {
	s.mu.Lock()
	s.speaker = ctrl
	s.mu.Unlock()
	if s.player != nil {
		s.player.SetSpeaker(ctrl)
	}
}

// StartBackground kicks off the initial library scan and, when credentials or
// a saved token exist, a single device refresh.
func (s *Server) StartBackground(ctx context.Context) {
	s.startScan(s.getLibrary(), "startup")
	go s.voiceLoop(ctx)
	go s.aiRecommendLoop(ctx)
	go s.logArchiveLoop(ctx)
	c := s.cfg.Get()
	tokenExists := false
	if _, err := os.Stat(filepath.Join(s.cfg.Dir(), ".mi.token")); err == nil {
		tokenExists = true
	}
	if c.Account == "" && c.Password == "" && c.Cookie == "" && !tokenExists {
		return
	}
	go func() {
		refreshCtx, cancel := context.WithTimeout(ctx, 25*time.Second)
		defer cancel()
		previousDID := s.cfg.Get().DeviceDID
		payload, err := s.refreshDevices(refreshCtx)
		if err != nil && ctx.Err() == nil {
			s.logger.Info("启动时刷新小米设备未成功", "err", err)
			s.recordAudit(nil, auditlog.Entry{
				Type:    auditlog.TypeSettings,
				Action:  "device_refresh",
				Status:  auditlog.StatusFailure,
				Message: "启动时刷新小米设备失败：" + err.Error(),
				Meta:    map[string]any{"trigger": "startup", "error": err.Error()},
			})
			return
		}
		if err == nil && ctx.Err() == nil {
			s.recordAudit(nil, auditlog.Entry{
				Type:    auditlog.TypeSettings,
				Action:  "device_refresh",
				Status:  auditlog.StatusSuccess,
				Message: fmt.Sprintf("启动时刷新小米设备：发现 %d 台", len(payload.Devices)),
				Meta: map[string]any{
					"trigger":               "startup",
					"count":                 len(payload.Devices),
					"selected_did":          payload.SelectedDID,
					"previous_selected_did": previousDID,
					"auto_selected":         previousDID != payload.SelectedDID,
				},
			})
		}
	}()
}

func (s *Server) startScan(lib *library.Library, trigger string) {
	s.scanMu.Lock()
	if s.scanCancel != nil {
		s.scanCancel()
	}
	ctx, cancel := context.WithCancel(context.Background())
	s.scanCancel = cancel
	s.scanMu.Unlock()

	go func() {
		defer cancel()
		started := time.Now()
		if err := lib.Scan(ctx); err != nil {
			if !errors.Is(err, context.Canceled) && !errors.Is(err, library.ErrScanInProgress) {
				s.logger.Warn("扫描音乐库失败", "err", err)
				s.recordAudit(nil, auditlog.Entry{
					Type:    auditlog.TypeSystem,
					Action:  "library_scan",
					Status:  auditlog.StatusFailure,
					Message: "扫描音乐库失败：" + err.Error(),
					Meta: map[string]any{
						"trigger":     trigger,
						"music_path":  lib.MusicDir(),
						"error":       err.Error(),
						"duration_ms": time.Since(started).Milliseconds(),
					},
				})
			}
			return
		}
		status := lib.Status()
		s.recordAudit(nil, auditlog.Entry{
			Type:    auditlog.TypeSystem,
			Action:  "library_scan",
			Status:  auditlog.StatusSuccess,
			Message: fmt.Sprintf("音乐库扫描完成，共 %d 首歌曲", status.Tracks),
			Meta: map[string]any{
				"trigger":     trigger,
				"music_path":  lib.MusicDir(),
				"tracks":      status.Tracks,
				"duration_ms": time.Since(started).Milliseconds(),
			},
		})
	}()
}

func (s *Server) publishLibrary() {
	lib := s.getLibrary()
	if lib == nil {
		return
	}
	s.broker.Publish("library", map[string]any{
		"status":    lib.Status(),
		"playlists": lib.Playlists(),
	})
}

const (
	ctxTimeoutShort = 15 * time.Second
)

func (s *Server) routes() http.Handler {
	mux := http.NewServeMux()
	s.registerWebRoutes(mux)
	s.registerPlayerRoutes(mux)
	s.registerSpeakerRoutes(mux)
	mux.HandleFunc("/", s.handleStatic)
	return mux
}

// registerWebRoutes is the browser management boundary: settings, library,
// plugins, devices, voice administration and system operations. It is served
// under /api/* with Session/CSRF and LAN checks.
func (s *Server) registerWebRoutes(mux *http.ServeMux) {
	// Auth & web account security
	mux.HandleFunc("GET /api/auth/status", s.handleAuthStatus)
	mux.HandleFunc("POST /api/auth/setup", s.handleAuthSetup)
	mux.HandleFunc("POST /api/auth/login", s.handleAuthLogin)
	mux.HandleFunc("POST /api/auth/logout", s.handleAuthLogout)
	mux.HandleFunc("POST /api/auth/logout-all", s.handleAuthLogoutAll)
	mux.HandleFunc("GET /api/auth/sessions", s.handleAuthSessions)
	mux.HandleFunc("POST /api/auth/sessions/revoke", s.handleAuthSessionRevoke)
	mux.HandleFunc("PUT /api/auth/account", s.handleAuthAccountUpdate)
	mux.HandleFunc("POST /api/onboarding/dismiss", s.handleOnboardingDismiss)

	// Meta & realtime
	mux.HandleFunc("GET /api/health", s.handleHealth)
	mux.HandleFunc("GET /api/bootstrap", s.handleBootstrap)
	mux.HandleFunc("GET /api/system/info", s.handleSystemInfo)
	mux.HandleFunc("GET /api/system/changelog", s.handleSystemChangelog)
	mux.HandleFunc("GET /api/system/dirs", s.handleSystemDirs)
	mux.HandleFunc("GET /api/system/update/check", s.handleUpdateCheck)
	mux.HandleFunc("POST /api/system/update/apply", s.handleUpdateApply)
	mux.HandleFunc("POST /api/system/update/upload", s.handleUpdateUpload)
	mux.HandleFunc("GET /api/system/update/status", s.handleUpdateStatus)
	mux.HandleFunc("GET /api/logs", s.handleLogs)
	mux.HandleFunc("POST /api/logs/raw-link", s.handleRawLogLink)
	mux.HandleFunc("GET /api/logs/audit", s.handleAuditLogs)
	mux.HandleFunc("GET /api/logs/audit/export", s.handleAuditLogsExport)
	mux.HandleFunc("GET /api/logs/archives", s.handleAuditArchivesList)
	mux.HandleFunc("POST /api/logs/archives", s.handleAuditArchiveCreate)
	mux.HandleFunc("GET /api/logs/archives/query", s.handleAuditArchiveQuery)
	mux.HandleFunc("GET /api/logs/archives/download", s.handleAuditArchiveDownload)

	// Settings
	mux.HandleFunc("GET /api/settings", s.handleSettingsGet)
	mux.HandleFunc("PUT /api/settings", s.handleSettingsPut)

	// Devices
	mux.HandleFunc("GET /api/devices", s.handleDevicesGet)
	mux.HandleFunc("POST /api/devices/refresh", s.handleDevicesRefresh)
	mux.HandleFunc("GET /api/devices/status", s.handleDeviceStatus)
	mux.HandleFunc("POST /api/devices/tts", s.handleDeviceTTS)
	mux.HandleFunc("POST /api/xiaomi/qr/start", s.handleQRStart)
	mux.HandleFunc("GET /api/xiaomi/qr/status", s.handleQRStatus)
	mux.HandleFunc("POST /api/voice/command", s.handleVoiceCommand)

	// Native voice plugins
	mux.HandleFunc("GET /api/voice/plugins", s.handleVoicePluginsList)
	mux.HandleFunc("GET /api/voice/plugins/shared", s.handleVoicePluginSharedGet)
	mux.HandleFunc("POST /api/voice/plugins/shared/save", s.handleVoicePluginSharedSave)
	mux.HandleFunc("POST /api/voice/plugins/save", s.handleVoicePluginSave)
	mux.HandleFunc("POST /api/voice/plugins/upload", s.handleVoicePluginUpload)
	mux.HandleFunc("POST /api/voice/plugins/check-update", s.handleVoicePluginCheckUpdate)
	mux.HandleFunc("POST /api/voice/plugins/upgrade", s.handleVoicePluginUpgrade)
	mux.HandleFunc("POST /api/voice/plugins/restore-builtin", s.handleVoicePluginRestore)
	mux.HandleFunc("POST /api/voice/plugins/toggle", s.handleVoicePluginToggle)
	mux.HandleFunc("POST /api/voice/plugins/variables", s.handleVoicePluginVariables)
	mux.HandleFunc("POST /api/voice/plugins/action", s.handleVoicePluginAction)
	mux.HandleFunc("POST /api/voice/plugins/remove", s.handleVoicePluginRemove)
	mux.HandleFunc("POST /api/voice/plugins/test", s.handleVoicePluginTest)
	mux.HandleFunc("POST /api/recommend/refresh", s.handleRecommendRefresh)
	mux.HandleFunc("POST /api/ai/test", s.handleAITest)

	// MusicFree plugin sources
	mux.HandleFunc("GET /api/plugins", s.handlePluginsList)
	mux.HandleFunc("GET /api/plugins/store", s.handlePluginsStore)
	mux.HandleFunc("POST /api/plugins/install", s.handlePluginInstall)
	mux.HandleFunc("POST /api/plugins/upload", s.handlePluginUpload)
	mux.HandleFunc("POST /api/plugins/update", s.handlePluginUpdate)
	mux.HandleFunc("POST /api/plugins/toggle", s.handlePluginToggle)
	mux.HandleFunc("POST /api/plugins/remove", s.handlePluginRemove)
	mux.HandleFunc("POST /api/plugins/reorder", s.handlePluginReorder)
	mux.HandleFunc("POST /api/plugins/variables", s.handlePluginVariables)

	// Library & favourites
	mux.HandleFunc("GET /api/library/status", s.handleLibraryStatus)
	mux.HandleFunc("GET /api/library/playlists", s.handlePlaylists)
	mux.HandleFunc("GET /api/library/tracks", s.handleLibraryTracks)
	mux.HandleFunc("GET /api/library/folders", s.handleFoldersList)
	mux.HandleFunc("POST /api/library/folders", s.handleFolderCreate)
	mux.HandleFunc("POST /api/library/folders/rename", s.handleFolderRename)
	mux.HandleFunc("POST /api/library/folders/delete", s.handleFolderDelete)
	mux.HandleFunc("POST /api/library/tracks/move", s.handleTrackMove)
	mux.HandleFunc("POST /api/library/tracks/copy", s.handleTrackCopy)
	mux.HandleFunc("POST /api/library/tracks/upload", s.handleTrackUpload)
	mux.HandleFunc("POST /api/library/tracks/delete", s.handleTrackDelete)
	mux.HandleFunc("POST /api/library/refresh", s.handleLibraryRefresh)
	mux.HandleFunc("GET /api/library/cover", s.handleCover)
	mux.HandleFunc("GET /api/library/cover/preview", s.handleLibraryCoverPreview)
	mux.HandleFunc("POST /api/library/cover", s.handleLibraryCoverUpdate)
	mux.HandleFunc("GET /api/library/lyrics", s.handleLyrics)
	mux.HandleFunc("POST /api/library/lyrics", s.handleLibraryLyricsDownload)
	mux.HandleFunc("POST /api/library/lyrics/preview", s.handleLibraryLyricsPreview)
	mux.HandleFunc("POST /api/library/tracks/auto-metadata", s.handleLibraryAutoMetadata)
	mux.HandleFunc("GET /api/favorites", s.handleFavoritesGet)
	mux.HandleFunc("POST /api/favorites", s.handleFavoriteToggle)

	// Online search & downloads (management/library boundary)
	mux.HandleFunc("GET /api/search", s.handleSearch)
	mux.HandleFunc("POST /api/download", s.handleDownload)
	mux.HandleFunc("GET /api/download/dirs", s.handleDownloadDirs)
}

type statusWriter struct {
	http.ResponseWriter
	status int
	wrote  bool
}

func (w *statusWriter) WriteHeader(code int) {
	if !w.wrote {
		w.status = code
		w.wrote = true
	}
	w.ResponseWriter.WriteHeader(code)
}

func (w *statusWriter) Write(data []byte) (int, error) {
	if !w.wrote {
		w.WriteHeader(http.StatusOK)
	}
	return w.ResponseWriter.Write(data)
}

func (w *statusWriter) Flush() {
	if !w.wrote {
		w.WriteHeader(http.StatusOK)
	}
	if f, ok := w.ResponseWriter.(http.Flusher); ok {
		f.Flush()
	}
}

func (w *statusWriter) Unwrap() http.ResponseWriter { return w.ResponseWriter }

func (s *Server) wrap(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		sw := &statusWriter{ResponseWriter: w, status: http.StatusOK}
		defer func() {
			if recovered := recover(); recovered != nil {
				s.logger.Error("请求处理异常", "panic", recovered, "path", r.URL.Path, "stack", string(debug.Stack()))
				if !sw.wrote {
					writeError(sw, http.StatusInternalServerError, "服务器内部错误")
				}
			}
			if !strings.HasPrefix(r.URL.Path, "/api/events") &&
				!strings.HasPrefix(r.URL.Path, webStreamPrefix) &&
				!strings.HasPrefix(r.URL.Path, speakerStreamPrefix) {
				s.logger.Info("http",
					"method", r.Method,
					"path", r.URL.Path,
					"status", sw.status,
					"ms", time.Since(start).Milliseconds(),
				)
			}
		}()
		sw.Header().Set("X-Content-Type-Options", "nosniff")
		sw.Header().Set("Referrer-Policy", "same-origin")
		cfg := s.cfg.Get()
		applySecurityHeaders(sw.Header(), isHTTPSRequest(r, cfg))
		if isSpeakerStreamPath(r.URL.Path) {
			// Physical speaker ingress boundary: signed stream token only.
			sw.Header().Set("Cache-Control", "no-store")
			if !s.validStreamToken(r) {
				writeAuthError(sw, http.StatusUnauthorized, "unauthorized", "音频流令牌无效或已过期")
				return
			}
		} else if strings.HasPrefix(r.URL.Path, "/api/") {
			// Browser Web API boundary: Session + CSRF (+ LAN checks for
			// device-control endpoints). Speaker stream tokens never bypass it.
			sw.Header().Set("Cache-Control", "no-store")
			if !s.isPublicRequest(r) {
				sess, token, ok := s.sessionForRequest(r)
				if !ok {
					writeAuthError(sw, http.StatusUnauthorized, "unauthorized", "请先登录")
					return
				}
				r = r.WithContext(context.WithValue(r.Context(), authContextKey{}, authContext{session: sess, token: token}))
				if isUnsafeMethod(r.Method) && !validCSRF(r, sess) {
					writeAuthError(sw, http.StatusForbidden, "csrf_failed", "安全校验失败，请刷新页面后重试")
					return
				}
				if !s.allowDeviceAccess(r) {
					writeAuthError(sw, http.StatusForbidden, "lan_only", "该功能仅支持局域网访问")
					return
				}
			}
		}
		if acceptsGzip(r) && strings.HasPrefix(r.URL.Path, "/api/") {
			gw := newGzipResponseWriter(sw)
			defer gw.Close()
			next.ServeHTTP(gw, r)
			return
		}
		next.ServeHTTP(sw, r)
	})
}

func (s *Server) handleStatic(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	if strings.HasPrefix(r.URL.Path, "/api/") {
		writeError(w, http.StatusNotFound, "接口不存在")
		return
	}
	if strings.HasPrefix(r.URL.Path, "/speaker/") {
		http.NotFound(w, r)
		return
	}
	rel := strings.TrimPrefix(path.Clean("/"+r.URL.Path), "/")
	if rel == "" {
		rel = "index.html"
	}
	servePath := "/" + rel
	if rel == "index.html" {
		servePath = "/"
	}
	if info, err := fs.Stat(s.staticFS, rel); err == nil && !info.IsDir() {
		if strings.HasPrefix(rel, "assets/") {
			w.Header().Set("Cache-Control", "public, max-age=31536000, immutable")
		} else {
			w.Header().Set("Cache-Control", "no-cache")
		}
		r2 := r.Clone(r.Context())
		u := *r.URL
		u.Path = servePath
		r2.URL = &u
		s.fileServer.ServeHTTP(w, r2)
		return
	}
	if path.Ext(rel) != "" {
		http.NotFound(w, r)
		return
	}
	// SPA fallback for client-side navigation.
	w.Header().Set("Cache-Control", "no-cache")
	r2 := r.Clone(r.Context())
	u := *r.URL
	u.Path = "/"
	r2.URL = &u
	s.fileServer.ServeHTTP(w, r2)
}

func (s *Server) requestBaseURL(r *http.Request) string {
	cfg := s.cfg.Get()
	if cfg.Hostname != "" {
		return strings.TrimRight(cfg.Hostname, "/")
	}
	// Flutter calls the embedded server over loopback. Resolve the speaker's
	// address at playback time instead of persisting an ephemeral port or IP.
	if s.localMode && !isLoopbackBind(cfg.Bind) {
		if base := s.voiceBaseURL(cfg); base != "" {
			return base
		}
	}
	scheme := "http"
	if r.TLS != nil {
		scheme = "https"
	}
	if proto := strings.TrimSpace(r.Header.Get("X-Forwarded-Proto")); proto == "https" || proto == "http" {
		scheme = proto
	}
	host := r.Host
	if host == "" {
		host = fmt.Sprintf("localhost:%d", cfg.Port)
	}
	return scheme + "://" + host
}

func lanURLs(port int) []string {
	ifaces, err := net.Interfaces()
	if err != nil {
		return []string{}
	}
	seen := make(map[string]struct{})
	ips := make([]string, 0)
	for _, iface := range ifaces {
		if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagLoopback != 0 {
			continue
		}
		addrs, err := iface.Addrs()
		if err != nil {
			continue
		}
		for _, addr := range addrs {
			ipNet, ok := addr.(*net.IPNet)
			if !ok {
				continue
			}
			ip4 := ipNet.IP.To4()
			if ip4 == nil || ip4.IsLoopback() || ip4.IsLinkLocalUnicast() {
				continue
			}
			key := ip4.String()
			if _, ok := seen[key]; ok {
				continue
			}
			seen[key] = struct{}{}
			ips = append(ips, fmt.Sprintf("http://%s:%d", key, port))
		}
	}
	sort.Strings(ips)
	return ips
}

func fileExists(path string) bool {
	_, err := os.Stat(path)
	return err == nil
}
