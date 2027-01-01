// Package localcore runs the MiniHomeMusic server inside the desktop/mobile
// client process. It owns the local data directory, bootstraps a random local
// admin account when requested and exposes the loopback HTTP API.
package localcore

import (
	"context"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net"
	"strconv"
	"strings"
	"sync"
	"time"

	"minihomemusic/internal/applog"
	"minihomemusic/internal/auth"
	"minihomemusic/internal/config"
	"minihomemusic/internal/runtime"
)

// Options are passed from the Flutter client as JSON.
type Options struct {
	ConfigPath    string `json:"config_path"`
	DataDir       string `json:"data_dir"`
	ListenHost    string `json:"listen_host"`
	ListenPort    int    `json:"listen_port"`
	Version       string `json:"version"`
	LocalUsername string `json:"local_username"`
	LocalPassword string `json:"local_password"`
}

// Manager owns the single embedded runtime instance.
type Manager struct {
	mu      sync.Mutex
	rt      *runtime.Runtime
	logRing *applog.RingWriter
	host    string
	port    int
}

// Start launches the embedded server. It returns the actual listening port.
func (m *Manager) Start(opts Options) (int, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.rt != nil {
		return m.port, nil
	}
	if strings.TrimSpace(opts.ConfigPath) == "" {
		return 0, errors.New("缺少配置路径")
	}
	if opts.ListenPort < 0 || opts.ListenPort > 65535 {
		return 0, fmt.Errorf("监听端口无效: %d", opts.ListenPort)
	}
	host := strings.TrimSpace(opts.ListenHost)
	if host == "" {
		host = "127.0.0.1"
	}
	if parsed := net.ParseIP(strings.Trim(host, "[]")); parsed == nil && !strings.EqualFold(host, "localhost") {
		return 0, fmt.Errorf("监听地址无效: %s", host)
	}

	cfg, err := runtime.LoadConfig(opts.ConfigPath, true, opts.DataDir)
	if err != nil {
		return 0, err
	}
	if err := ensureLocalAccount(cfg, opts.LocalUsername, opts.LocalPassword); err != nil {
		return 0, err
	}

	ring := applog.NewRingWriter(io.Discard, 512<<10)
	handler := applog.NewRedactingHandler(slog.NewTextHandler(ring, &slog.HandlerOptions{Level: slog.LevelInfo}))
	logger := slog.New(handler)
	listenAddr := net.JoinHostPort(host, strconv.Itoa(opts.ListenPort))
	rt, err := runtime.Start(context.Background(), cfg, runtime.Options{
		Version:        strings.TrimSpace(opts.Version),
		Logger:         logger,
		ListenAddr:     listenAddr,
		LocalMode:      true,
		DisableUpdater: true,
		LogSource:      ring.String,
	})
	if err != nil {
		return 0, err
	}
	m.rt = rt
	m.logRing = ring
	m.host = host
	m.port = rt.Port
	return rt.Port, nil
}

func ensureLocalAccount(cfg *config.Store, username, password string) error {
	c := cfg.Get()
	if authConfigured(c) {
		return nil
	}
	username = strings.TrimSpace(username)
	if username == "" {
		username = "admin"
	}
	if err := auth.ValidateUsername(username); err != nil {
		return fmt.Errorf("本机账号用户名无效: %w", err)
	}
	if err := auth.ValidatePassword(password); err != nil {
		return fmt.Errorf("本机账号密码无效: %w", err)
	}
	hash, err := auth.HashPassword(password)
	if err != nil {
		return fmt.Errorf("生成本机账号失败: %w", err)
	}
	_, err = cfg.Update(func(c *config.Config) error {
		if authConfigured(*c) {
			return nil
		}
		c.WebUsername = username
		c.WebPasswordHash = hash
		return nil
	})
	return err
}

func authConfigured(c config.Config) bool {
	return strings.TrimSpace(c.WebUsername) != "" && strings.TrimSpace(c.WebPasswordHash) != ""
}

// Stop gracefully stops the embedded server.
func (m *Manager) Stop() error {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.rt == nil {
		return nil
	}
	ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
	defer cancel()
	err := m.rt.Shutdown(ctx)
	_ = m.rt.Close()
	m.rt = nil
	m.port = 0
	return err
}

// Port returns the current listening port, or 0 when stopped.
func (m *Manager) Port() int {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.port
}

// Logs returns the retained embedded server log text.
func (m *Manager) Logs() string {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.logRing == nil {
		return ""
	}
	return m.logRing.String()
}
