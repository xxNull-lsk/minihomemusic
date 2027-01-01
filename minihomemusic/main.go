package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"log/slog"
	"net"
	"os"
	"os/signal"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"

	"minihomemusic/internal/applog"
	"minihomemusic/internal/auditlog"
	"minihomemusic/internal/config"
	"minihomemusic/internal/runtime"
	"minihomemusic/internal/updater"
)

var version = "dev"

func main() {
	os.Exit(run())
}

func run() int {
	flags := flag.NewFlagSet("MiniHomeMusic", flag.ContinueOnError)
	flags.SetOutput(os.Stderr)
	configPath := flags.String("config", config.DefaultPath(), "配置文件路径 (setting.json)")
	listen := flags.String("listen", "", "监听地址（运行时覆盖配置，如 0.0.0.0 或 127.0.0.1）")
	portFlag := flags.Int("port", 0, "监听端口（运行时覆盖配置）")
	showVersion := flags.Bool("version", false, "显示版本并退出")
	flags.Usage = func() {
		fmt.Fprintf(os.Stderr, "MiniHomeMusic（小家音乐台）- 本地音乐库 + 在线搜歌 + 小爱音箱控制\n\n用法:\n  minihomemusic [选项]\n\n选项:\n")
		flags.PrintDefaults()
	}
	if err := flags.Parse(stripLegacyMusicFlag(os.Args[1:])); err != nil {
		return 2
	}
	if *showVersion {
		fmt.Printf("MiniHomeMusic %s\n", version)
		return 0
	}

	level := slog.LevelInfo
	if strings.EqualFold(envFirst("MINIHOMEMUSIC_LOG_LEVEL", "MIMUSIC_LOG_LEVEL"), "debug") {
		level = slog.LevelDebug
	}
	logRing := applog.NewRingWriter(os.Stdout, 512<<10)
	handler := applog.NewRedactingHandler(slog.NewTextHandler(logRing, &slog.HandlerOptions{Level: level}))
	logger := slog.New(handler)

	cfg, err := runtime.LoadConfig(*configPath, false, "")
	if err != nil {
		logger.Error("加载配置失败", "err", err)
		if tryRollbackPendingUpgrade(logger, "加载配置失败: "+err.Error()) {
			return 1
		}
		fmt.Fprintln(os.Stderr, "加载配置失败:", err)
		return 1
	}
	applyRuntimeOverrides(cfg, *listen, *portFlag, flags)

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	startedAt := time.Now()
	rt, err := runtime.Start(ctx, cfg, runtime.Options{
		Version:     version,
		Logger:      logger,
		LogSource:   logRing.String,
		RetryListen: true,
	})
	if err != nil {
		c := cfg.Get()
		addr := net.JoinHostPort(c.Bind, strconv.Itoa(c.Port))
		logger.Error("启动服务失败", "addr", addr, "err", err)
		var op *net.OpError
		if errors.As(err, &op) && op.Op == "listen" {
			recordListenFailure(logger, cfg, addr, err)
		}
		if tryRollbackPendingUpgrade(logger, "启动服务失败: "+err.Error()) {
			return 1
		}
		return 1
	}
	srv := rt.Server
	webURL := fmt.Sprintf("http://localhost:%d", rt.Port)
	confirmUpgradeStartup(logger)
	logger.Info("MiniHomeMusic 已启动",
		"version", version,
		"addr", rt.Addr,
		"web", webURL,
		"config", cfg.Path(),
		"music", cfg.MusicDir(),
	)
	srv.RecordSystemEvent("startup", auditlog.StatusSuccess,
		fmt.Sprintf("MiniHomeMusic 已启动（v%s，监听 %s）", version, rt.Addr),
		map[string]any{
			"version":     version,
			"addr":        rt.Addr,
			"web":         webURL,
			"config_path": cfg.Path(),
			"music_path":  cfg.MusicDir(),
			"pid":         os.Getpid(),
			"started_at":  startedAt.Format(time.RFC3339),
		})

	shutdownDone := make(chan struct{})
	go func() {
		<-ctx.Done()
		shutdownCtx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
		defer cancel()
		_ = rt.Shutdown(shutdownCtx)
		close(shutdownDone)
	}()

	err = rt.Wait()
	if err != nil {
		logger.Error("HTTP 服务异常退出", "err", err)
		srv.RecordSystemEvent("shutdown", auditlog.StatusFailure,
			"HTTP 服务异常退出："+err.Error(),
			map[string]any{
				"version": version,
				"addr":    rt.Addr,
				"error":   err.Error(),
			})
		return 1
	}
	if ctx.Err() != nil {
		<-shutdownDone
	}
	logger.Info("MiniHomeMusic 已停止")
	srv.RecordSystemEvent("shutdown", auditlog.StatusInfo, "MiniHomeMusic 已停止",
		map[string]any{
			"version":        version,
			"addr":           rt.Addr,
			"uptime_seconds": int64(time.Since(startedAt).Seconds()),
		})
	return 0
}

// The listener is opened before the server and its audit store exist.
func recordListenFailure(logger *slog.Logger, cfg *config.Store, addr string, listenErr error) {
	store, err := auditlog.NewStore(filepath.Join(cfg.Dir(), "logs", "audit.jsonl"), 5000)
	if err != nil {
		logger.Warn("初始化启动失败审计日志失败", "err", err)
		return
	}
	c := cfg.Get()
	store.Add(auditlog.Entry{
		Type:    auditlog.TypeSystem,
		Action:  "startup",
		Status:  auditlog.StatusFailure,
		Message: fmt.Sprintf("程序启动失败：监听端口 %s 失败（%v）", addr, listenErr),
		Meta: map[string]any{
			"version": version, "addr": addr, "bind": c.Bind, "port": c.Port,
			"error": listenErr.Error(), "config_path": cfg.Path(),
		},
	})
}

// tryRollbackPendingUpgrade restores the previous executable and config when a
// freshly upgraded version fails during startup, then restarts the old binary.
func tryRollbackPendingUpgrade(logger *slog.Logger, reason string) bool {
	exePath, err := updater.CurrentExecutablePath()
	if err != nil {
		logger.Warn("无法定位当前程序，跳过升级回退", "err", err)
		return false
	}
	restored, err := updater.RestorePendingUpgrade(exePath)
	if err != nil {
		logger.Error("自动回退旧版本失败", "reason", reason, "err", err)
		return false
	}
	if !restored {
		return false
	}
	logger.Warn("新版本启动失败，已恢复旧版本并重启", "reason", reason, "path", exePath)
	if err := updater.DefaultRestart(exePath); err != nil {
		logger.Error("重启旧版本失败", "err", err)
		return false
	}
	return true
}

func confirmUpgradeStartup(logger *slog.Logger) {
	exePath, err := updater.CurrentExecutablePath()
	if err != nil {
		logger.Warn("无法定位当前程序，跳过升级确认", "err", err)
		return
	}
	if err := updater.ConfirmPendingUpgrade(exePath); err != nil {
		logger.Warn("清理升级回退标记失败", "err", err)
	}
}

func applyRuntimeOverrides(cfg *config.Store, listenFlag string, portFlag int, flags *flag.FlagSet) {
	bind := listenFlag
	if bind == "" {
		bind = envFirst("MINIHOMEMUSIC_BIND", "MIMUSIC_BIND")
	}
	port := portFlag
	if port == 0 {
		if raw := envFirst("MINIHOMEMUSIC_PORT", "MIMUSIC_PORT"); raw != "" {
			if parsed, err := strconv.Atoi(raw); err == nil && parsed > 0 && parsed <= 65535 {
				port = parsed
			}
		}
	}
	if bind == "" && port == 0 {
		return
	}
	cfg.Override(func(c *config.Config) {
		if bind != "" {
			c.Bind = bind
		}
		if port != 0 {
			c.Port = port
		}
	})
	_ = flags
}

// stripLegacyMusicFlag drops the removed -music argument so existing service
// units that still pass it keep starting; the music directory now comes only
// from setting.json / the settings API.
func stripLegacyMusicFlag(args []string) []string {
	out := make([]string, 0, len(args))
	for i := 0; i < len(args); i++ {
		arg := args[i]
		if arg == "-music" || arg == "--music" {
			if i+1 < len(args) {
				i++
			}
			continue
		}
		if strings.HasPrefix(arg, "-music=") || strings.HasPrefix(arg, "--music=") {
			continue
		}
		out = append(out, arg)
	}
	return out
}

func envFirst(names ...string) string {
	for _, name := range names {
		if value := strings.TrimSpace(os.Getenv(name)); value != "" {
			return value
		}
	}
	return ""
}
