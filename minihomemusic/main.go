package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"log/slog"
	"net"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"syscall"
	"time"

	"minihomemusic/internal/applog"
	"minihomemusic/internal/config"
	"minihomemusic/internal/server"
)

var version = "dev"

func main() {
	os.Exit(run())
}

func run() int {
	flags := flag.NewFlagSet("MiniHomeMusic", flag.ContinueOnError)
	flags.SetOutput(os.Stderr)
	configPath := flags.String("config", config.DefaultPath(), "配置文件路径 (setting.json)")
	musicPath := flags.String("music", "", "音乐目录（运行时覆盖配置）")
	listen := flags.String("listen", "", "监听地址（运行时覆盖配置，如 0.0.0.0 或 127.0.0.1）")
	portFlag := flags.Int("port", 0, "监听端口（运行时覆盖配置）")
	showVersion := flags.Bool("version", false, "显示版本并退出")
	flags.Usage = func() {
		fmt.Fprintf(os.Stderr, "MiniHomeMusic（小家音乐台）- 本地音乐库 + 在线搜歌 + 小爱音箱控制\n\n用法:\n  minihomemusic [选项]\n\n选项:\n")
		flags.PrintDefaults()
	}
	if err := flags.Parse(os.Args[1:]); err != nil {
		return 2
	}
	if *showVersion {
		fmt.Printf("MiniHomeMusic %s\n", version)
		return 0
	}

	cfg, err := config.Load(*configPath)
	if err != nil {
		fmt.Fprintln(os.Stderr, "加载配置失败:", err)
		return 1
	}
	applyRuntimeOverrides(cfg, *musicPath, *listen, *portFlag, flags)

	level := slog.LevelInfo
	if strings.EqualFold(envFirst("MINIHOMEMUSIC_LOG_LEVEL", "MIMUSIC_LOG_LEVEL"), "debug") {
		level = slog.LevelDebug
	}
	logRing := applog.NewRingWriter(os.Stdout, 512<<10)
	logger := slog.New(slog.NewTextHandler(logRing, &slog.HandlerOptions{Level: level}))

	srv, err := server.New(cfg, version, logger)
	if err != nil {
		logger.Error("初始化服务失败", "err", err)
		return 1
	}
	srv.SetLogSource(logRing.String)

	c := cfg.Get()
	addr := net.JoinHostPort(c.Bind, strconv.Itoa(c.Port))
	listener, err := listenWithRestartRetry(addr)
	if err != nil {
		logger.Error("监听端口失败", "addr", addr, "err", err)
		return 1
	}
	httpServer := &http.Server{
		Handler:           srv.Handler(),
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       120 * time.Second,
		MaxHeaderBytes:    1 << 20,
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	srv.StartBackground(ctx)

	shutdownDone := make(chan struct{})
	go func() {
		<-ctx.Done()
		shutdownCtx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
		defer cancel()
		_ = httpServer.Shutdown(shutdownCtx)
		close(shutdownDone)
	}()

	logger.Info("MiniHomeMusic 已启动",
		"version", version,
		"addr", listener.Addr().String(),
		"web", fmt.Sprintf("http://localhost:%d", c.Port),
		"config", cfg.Path(),
		"music", cfg.MusicDir(),
	)
	err = httpServer.Serve(listener)
	if err != nil && !errors.Is(err, http.ErrServerClosed) {
		logger.Error("HTTP 服务异常退出", "err", err)
		return 1
	}
	<-shutdownDone
	logger.Info("MiniHomeMusic 已停止")
	return 0
}

// listenWithRestartRetry retries briefly when the process was restarted by the
// web updater, giving the old process time to release the listening address.
func listenWithRestartRetry(addr string) (net.Listener, error) {
	listener, err := net.Listen("tcp", addr)
	if err == nil || os.Getenv("MINIHOMEMUSIC_RESTARTED") != "1" {
		return listener, err
	}
	deadline := time.Now().Add(8 * time.Second)
	for time.Now().Before(deadline) {
		time.Sleep(200 * time.Millisecond)
		if listener, err = net.Listen("tcp", addr); err == nil {
			return listener, nil
		}
	}
	return nil, err
}

func applyRuntimeOverrides(cfg *config.Store, musicFlag, listenFlag string, portFlag int, flags *flag.FlagSet) {
	music := musicFlag
	if music == "" {
		music = envFirst("MINIHOMEMUSIC_MUSIC_PATH", "MIMUSIC_MUSIC_PATH")
	}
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
	if music == "" && bind == "" && port == 0 {
		return
	}
	cfg.Override(func(c *config.Config) {
		if music != "" {
			c.MusicPath = music
		}
		if bind != "" {
			c.Bind = bind
		}
		if port != 0 {
			c.Port = port
		}
	})
	_ = flags
}

func envFirst(names ...string) string {
	for _, name := range names {
		if value := strings.TrimSpace(os.Getenv(name)); value != "" {
			return value
		}
	}
	return ""
}
