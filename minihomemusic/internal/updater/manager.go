package updater

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"time"
)

// Update states reported by Manager.Status.
const (
	StateIdle        = "idle"
	StateChecking    = "checking"
	StateDownloading = "downloading"
	StateInstalling  = "installing"
	StateRestarting  = "restarting"
	StateDone        = "done"
	StateError       = "error"
)

// ErrBusy is returned when an upgrade is already in progress.
var ErrBusy = errors.New("正在升级中，请稍候")

const (
	defaultRestartDelay = 800 * time.Millisecond
	upgradeRunTimeout   = 30 * time.Minute
	progressInterval    = 150 * time.Millisecond
)

// Status describes the current upgrade job state.
type Status struct {
	State           string   `json:"state"`
	CurrentVersion  string   `json:"current_version"`
	LatestVersion   string   `json:"latest_version,omitempty"`
	UpdateAvailable bool     `json:"update_available,omitempty"`
	Release         *Release `json:"release,omitempty"`
	Downloaded      int64    `json:"downloaded,omitempty"`
	Total           int64    `json:"total,omitempty"`
	Percent         int      `json:"percent,omitempty"`
	Message         string   `json:"message,omitempty"`
	Error           string   `json:"error,omitempty"`
	UpdatedAt       string   `json:"updated_at,omitempty"`
}

// Options configures a Manager. Zero values pick sensible defaults.
type Options struct {
	Client         *Client
	CurrentVersion string
	Logger         *slog.Logger
	ExePath        func() (string, error)
	Restart        func(exePath string) error
	GOOS           string
	GOARCH         string
	RestartDelay   time.Duration
}

// Manager serialises release checks and self-upgrade jobs.
type Manager struct {
	mu             sync.Mutex
	client         *Client
	currentVersion string
	logger         *slog.Logger
	exePath        func() (string, error)
	restart        func(string) error
	goos           string
	goarch         string
	restartDelay   time.Duration
	status         Status
	busy           bool
	lastProgress   time.Time
}

// NewManager creates an upgrade manager.
func NewManager(opts Options) *Manager {
	client := opts.Client
	if client == nil {
		client = NewClient(nil, "MiniHomeMusic")
	}
	logger := opts.Logger
	if logger == nil {
		logger = slog.Default()
	}
	exePath := opts.ExePath
	if exePath == nil {
		exePath = os.Executable
	}
	restart := opts.Restart
	if restart == nil {
		restart = DefaultRestart
	}
	goos := opts.GOOS
	if goos == "" {
		goos = runtime.GOOS
	}
	goarch := opts.GOARCH
	if goarch == "" {
		goarch = runtime.GOARCH
	}
	delay := opts.RestartDelay
	if delay < 0 {
		delay = 0
	} else if delay == 0 {
		delay = defaultRestartDelay
	}
	current := NormalizeVersion(opts.CurrentVersion)
	return &Manager{
		client:         client,
		currentVersion: current,
		logger:         logger,
		exePath:        exePath,
		restart:        restart,
		goos:           goos,
		goarch:         goarch,
		restartDelay:   delay,
		status: Status{
			State:          StateIdle,
			CurrentVersion: current,
			UpdatedAt:      nowText(),
		},
	}
}

func nowText() string {
	return time.Now().UTC().Format(time.RFC3339)
}

// SetClient replaces the updater client used for future checks/downloads.
func (m *Manager) SetClient(client *Client) {
	if m == nil || client == nil {
		return
	}
	m.mu.Lock()
	m.client = client
	m.mu.Unlock()
}

// CurrentVersion returns the version this manager was created with.
func (m *Manager) CurrentVersion() string {
	return m.currentVersion
}

// Status returns a copy of the latest job status.
func (m *Manager) Status() Status {
	m.mu.Lock()
	defer m.mu.Unlock()
	status := m.status
	if status.Release != nil {
		release := *status.Release
		release.Assets = append([]Asset(nil), status.Release.Assets...)
		status.Release = &release
	}
	return status
}

// Check queries sourceURL without starting an upgrade.
func (m *Manager) Check(ctx context.Context, sourceURL string) (CheckResult, error) {
	m.mu.Lock()
	client := m.client
	m.mu.Unlock()
	return client.Check(ctx, sourceURL, m.currentVersion)
}

// Start begins an asynchronous upgrade from sourceURL.
func (m *Manager) Start(sourceURL string) error {
	if err := ValidateSourceURL(sourceURL); err != nil {
		return err
	}
	m.mu.Lock()
	if m.busy {
		m.mu.Unlock()
		return ErrBusy
	}
	m.busy = true
	m.status = Status{
		State:          StateChecking,
		CurrentVersion: m.currentVersion,
		Message:        "正在检查更新…",
		UpdatedAt:      nowText(),
	}
	m.lastProgress = time.Time{}
	m.mu.Unlock()

	ctx, cancel := context.WithTimeout(context.Background(), upgradeRunTimeout)
	go func() {
		defer cancel()
		m.run(ctx, sourceURL)
	}()
	return nil
}

func (m *Manager) setStatus(mutate func(*Status)) {
	m.mu.Lock()
	if mutate != nil {
		mutate(&m.status)
	}
	m.status.UpdatedAt = nowText()
	m.mu.Unlock()
}

func (m *Manager) fail(err error) {
	m.mu.Lock()
	m.busy = false
	m.status.State = StateError
	m.status.Error = err.Error()
	m.status.Message = err.Error()
	m.status.UpdatedAt = nowText()
	m.mu.Unlock()
}

func (m *Manager) run(ctx context.Context, sourceURL string) {
	m.mu.Lock()
	client := m.client
	m.mu.Unlock()

	result, err := client.Check(ctx, sourceURL, m.currentVersion)
	if err != nil {
		m.fail(err)
		return
	}
	if !result.UpdateAvailable {
		m.fail(errors.New("当前已是最新版本，无需升级"))
		return
	}
	asset, err := SelectAsset(result.Release.Assets, m.goos, m.goarch)
	if err != nil {
		m.fail(err)
		return
	}
	m.setStatus(func(status *Status) {
		status.State = StateDownloading
		status.LatestVersion = result.LatestVersion
		status.UpdateAvailable = true
		releaseCopy := result.Release
		releaseCopy.Assets = append([]Asset(nil), result.Release.Assets...)
		status.Release = &releaseCopy
		status.Message = "正在下载新版本…"
		status.Downloaded = 0
		status.Total = 0
		status.Percent = 0
		status.Error = ""
	})

	rawExePath, err := m.exePath()
	if err != nil {
		m.fail(fmt.Errorf("无法定位当前程序文件: %w", err))
		return
	}
	exePath, err := resolveExecutablePath(rawExePath)
	if err != nil {
		m.fail(err)
		return
	}
	exeDir := filepath.Dir(exePath)

	tempDir, err := os.MkdirTemp("", "minihomemusic-update-*")
	if err != nil {
		m.fail(fmt.Errorf("创建升级临时目录失败: %w", err))
		return
	}
	defer os.RemoveAll(tempDir)
	archivePath := filepath.Join(tempDir, "package")

	digest, _, err := client.Download(ctx, asset, archivePath, m.reportProgress)
	if err != nil {
		m.fail(err)
		return
	}
	expected, err := m.expectedChecksum(ctx, client, asset, result.Release.Assets)
	if err != nil {
		m.fail(err)
		return
	}
	if expected != "" && !strings.EqualFold(expected, digest) {
		m.fail(fmt.Errorf("升级包校验失败：期望 %s，实际 %s", expected, digest))
		return
	}

	m.setStatus(func(status *Status) {
		status.State = StateInstalling
		status.Percent = 100
		status.Message = "正在安装新版本…"
	})

	exeTempFile, err := os.CreateTemp(exeDir, ".minihomemusic-update-*")
	if err != nil {
		m.fail(fmt.Errorf("无法在程序目录创建升级临时文件（请确认运行服务的用户对 %s 有写入权限）: %w", exeDir, err))
		return
	}
	exeTempPath := exeTempFile.Name()
	_ = exeTempFile.Close()
	defer os.Remove(exeTempPath)

	if err := ExtractExecutable(archivePath, asset.Name, exeTempPath, m.goos); err != nil {
		m.fail(err)
		return
	}
	if err := VerifyExecutable(exeTempPath, m.goos); err != nil {
		m.fail(err)
		return
	}
	copyPermissionsForReplacement(exePath, exeTempPath)
	if err := replaceExecutable(exePath, exeTempPath); err != nil {
		m.fail(err)
		return
	}

	m.setStatus(func(status *Status) {
		status.State = StateRestarting
		status.Percent = 100
		status.Message = "新版本已安装，正在重启服务…"
	})
	m.logger.Info("升级包已安装，准备重启服务",
		"from", m.currentVersion,
		"to", result.LatestVersion,
		"asset", asset.Name,
		"path", exePath,
	)

	if m.restartDelay > 0 {
		timer := time.NewTimer(m.restartDelay)
		select {
		case <-ctx.Done():
			timer.Stop()
			m.fail(errors.New("升级超时，已取消重启"))
			return
		case <-timer.C:
		}
	}
	if err := m.restart(exePath); err != nil {
		m.mu.Lock()
		m.busy = false
		m.status.State = StateError
		m.status.Error = fmt.Sprintf("新版本已安装，但自动重启失败：%v，请手动重启服务", err)
		m.status.Message = m.status.Error
		m.status.UpdatedAt = nowText()
		m.mu.Unlock()
		return
	}
	m.mu.Lock()
	m.busy = false
	m.status.State = StateDone
	m.status.Message = "升级完成"
	m.status.UpdatedAt = nowText()
	m.mu.Unlock()
}

func (m *Manager) reportProgress(downloaded, total int64) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.status.State != StateDownloading {
		return
	}
	now := time.Now()
	if !m.lastProgress.IsZero() && now.Sub(m.lastProgress) < progressInterval {
		// Always report the final byte and known-total percentage changes so the
		// UI does not stall on small packages.
		if total <= 0 || downloaded < total {
			percent := 0
			if total > 0 {
				percent = int(downloaded * 100 / total)
			}
			if percent == m.status.Percent {
				return
			}
		}
	}
	m.lastProgress = now
	m.status.Downloaded = downloaded
	if total > 0 {
		m.status.Total = total
		percent := int(downloaded * 100 / total)
		if percent > 100 {
			percent = 100
		}
		m.status.Percent = percent
	}
	m.status.UpdatedAt = nowText()
}

func (m *Manager) expectedChecksum(ctx context.Context, client *Client, asset Asset, assets []Asset) (string, error) {
	if raw := strings.TrimSpace(strings.ToLower(asset.SHA256)); raw != "" {
		expected := normalizeSHA256Field(raw)
		if err := ValidateSHA256(expected); err != nil {
			return "", fmt.Errorf("升级包 %s 的校验值无效: %w", asset.Name, err)
		}
		return expected, nil
	}
	checksumAsset, ok := findChecksumAsset(assets)
	if !ok {
		return "", nil
	}
	checksums, err := client.DownloadChecksums(ctx, checksumAsset)
	if err != nil {
		return "", fmt.Errorf("获取升级包校验文件失败: %w", err)
	}
	expected, ok := checksums[strings.ToLower(filepath.Base(asset.Name))]
	if !ok {
		return "", fmt.Errorf("校验文件中未找到 %s", filepath.Base(asset.Name))
	}
	return expected, nil
}

func findChecksumAsset(assets []Asset) (Asset, bool) {
	for _, asset := range assets {
		name := strings.ToLower(strings.TrimSpace(asset.Name))
		if name == "sha256sums" || name == "sha256sums.txt" || name == "checksums.txt" || name == "sha256sum.txt" {
			return asset, true
		}
	}
	return Asset{}, false
}
