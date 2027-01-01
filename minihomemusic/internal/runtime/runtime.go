// Package runtime wires the HTTP server, configuration and background tasks in
// one place so both the CLI binary and the embedded Flutter core share the same
// startup and shutdown behaviour.
package runtime

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"minihomemusic/internal/config"
	"minihomemusic/internal/server"
)

// Options controls how the runtime starts.
type Options struct {
	Version string
	Logger  *slog.Logger
	// ListenAddr optionally overrides the configured bind address and port.
	// It supports an ephemeral port such as "127.0.0.1:0".
	ListenAddr     string
	LocalMode      bool
	DisableUpdater bool
	LogSource      func() string
	// RetryListen waits briefly for a freshly restarted process to take over
	// the listening address.
	RetryListen bool
}

// Runtime owns a running server instance and its listener.
type Runtime struct {
	Config     *config.Store
	Server     *server.Server
	Listener   net.Listener
	httpServer *http.Server
	cancel     context.CancelFunc
	errCh      chan error
	Addr       string
	Port       int
}

// LoadConfig loads the configuration file. In local mode relative music paths
// are resolved against dataDir (or the config directory when dataDir is empty)
// so the embedded core never depends on the process working directory.
func LoadConfig(path string, localMode bool, dataDir string) (*config.Store, error) {
	cfg, err := config.Load(path)
	if err != nil {
		return nil, err
	}
	if localMode {
		music := strings.TrimSpace(cfg.Get().MusicPath)
		if music != "" && !filepath.IsAbs(music) {
			base := strings.TrimSpace(dataDir)
			if base == "" {
				base = cfg.Dir()
			}
			abs, absErr := filepath.Abs(filepath.Join(base, music))
			if absErr == nil {
				cfg.Override(func(c *config.Config) {
					c.MusicPath = abs
				})
			}
		}
	}
	return cfg, nil
}

// Start listens, constructs the server and starts background tasks and serving.
func Start(ctx context.Context, cfg *config.Store, opts Options) (*Runtime, error) {
	if cfg == nil {
		return nil, errors.New("配置未初始化")
	}
	logger := opts.Logger
	if logger == nil {
		logger = slog.Default()
	}
	version := opts.Version
	if version == "" {
		version = "dev"
	}
	listenAddr := strings.TrimSpace(opts.ListenAddr)
	if listenAddr == "" {
		c := cfg.Get()
		listenAddr = net.JoinHostPort(c.Bind, strconv.Itoa(c.Port))
	}
	host, _, err := net.SplitHostPort(listenAddr)
	if err != nil {
		return nil, fmt.Errorf("解析监听地址 %q: %w", listenAddr, err)
	}
	// Keep an explicit wildcard host in the configuration snapshot so
	// system info / LAN URLs match what is actually exposed.
	bindHost := host
	if bindHost == "" {
		bindHost = "0.0.0.0"
	}
	listener, err := listenWithRetry(listenAddr, opts.RetryListen)
	if err != nil {
		return nil, err
	}
	port := 0
	if tcpAddr, ok := listener.Addr().(*net.TCPAddr); ok {
		port = tcpAddr.Port
	}
	cfg.Override(func(c *config.Config) {
		c.Bind = bindHost
		c.Port = port
	})
	srv, err := server.NewWithOptions(cfg, version, logger, server.Options{
		LocalMode:      opts.LocalMode,
		DisableUpdater: opts.DisableUpdater,
	})
	if err != nil {
		_ = listener.Close()
		return nil, err
	}
	if opts.LogSource != nil {
		srv.SetLogSource(opts.LogSource)
	}
	runCtx, cancel := context.WithCancel(ctx)
	httpServer := &http.Server{
		Handler:           srv.Handler(),
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       120 * time.Second,
		MaxHeaderBytes:    1 << 20,
	}
	srv.StartBackground(runCtx)
	r := &Runtime{
		Config:     cfg,
		Server:     srv,
		Listener:   listener,
		httpServer: httpServer,
		cancel:     cancel,
		errCh:      make(chan error, 1),
		Addr:       listener.Addr().String(),
		Port:       port,
	}
	go func() {
		err := httpServer.Serve(listener)
		if errors.Is(err, http.ErrServerClosed) {
			err = nil
		}
		r.errCh <- err
	}()
	return r, nil
}

// Wait blocks until the HTTP server stops and returns any unexpected error.
func (r *Runtime) Wait() error {
	if r == nil {
		return nil
	}
	return <-r.errCh
}

// Shutdown gracefully stops HTTP serving and background tasks.
func (r *Runtime) Shutdown(ctx context.Context) error {
	if r == nil {
		return nil
	}
	if r.cancel != nil {
		r.cancel()
	}
	return r.httpServer.Shutdown(ctx)
}

// Close forcefully closes the listener and cancels background tasks.
func (r *Runtime) Close() error {
	if r == nil {
		return nil
	}
	if r.cancel != nil {
		r.cancel()
	}
	return r.httpServer.Close()
}

func listenWithRetry(addr string, retry bool) (net.Listener, error) {
	listener, err := net.Listen("tcp", addr)
	if err == nil || !retry || os.Getenv("MINIHOMEMUSIC_RESTARTED") != "1" {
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
