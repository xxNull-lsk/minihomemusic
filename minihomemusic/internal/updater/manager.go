package updater

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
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
	downloadAttempts    = 3
	downloadRetryDelay  = 300 * time.Millisecond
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
	ConfigPath     string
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
	configPath     string
	goos           string
	goarch         string
	restartDelay   time.Duration
	status         Status
	busy           bool
	lastProgress   time.Time
	eventHook      func(event string, status Status)
	lastLogPercent int
	lastCheck      *CheckResult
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
		configPath:     strings.TrimSpace(opts.ConfigPath),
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

// safeLogURL removes credentials, query strings and fragments so signed
// download links or tokens are never written to application logs.
func safeLogURL(raw string) string {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return ""
	}
	u, err := url.Parse(trimmed)
	if err != nil {
		if i := strings.IndexAny(trimmed, "?#"); i >= 0 {
			return trimmed[:i]
		}
		return trimmed
	}
	u.User = nil
	u.RawQuery = ""
	u.Fragment = ""
	return u.String()
}

func sleepWithContext(ctx context.Context, d time.Duration) error {
	timer := time.NewTimer(d)
	defer timer.Stop()
	select {
	case <-ctx.Done():
		return ctx.Err()
	case <-timer.C:
		return nil
	}
}

func downloadInfoLogArgs(info DownloadInfo) []any {
	return []any{
		"status_code", info.StatusCode,
		"http_content_length", info.ContentLength,
		"content_type", info.ContentType,
		"content_encoding", info.ContentEncoding,
		"etag", info.ETag,
		"last_modified", info.LastModified,
		"response_url", safeLogURL(info.FinalURL),
		"downloaded", info.Size,
	}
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

// SetEventHook registers a callback for terminal background upgrade events
// ("completed", "failed", "skipped" or "rolled_back") so callers can persist
// an audit entry. The callback runs without the manager lock held.
func (m *Manager) SetEventHook(hook func(event string, status Status)) {
	if m == nil {
		return
	}
	m.mu.Lock()
	m.eventHook = hook
	m.mu.Unlock()
}

func (m *Manager) emitEvent(event string) {
	m.mu.Lock()
	hook := m.eventHook
	status := m.status
	if status.Release != nil {
		release := *status.Release
		release.Assets = append([]Asset(nil), status.Release.Assets...)
		status.Release = &release
	}
	m.mu.Unlock()
	if hook != nil {
		hook(event, status)
	}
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

// Busy reports whether an upgrade job is currently running.
func (m *Manager) Busy() bool {
	if m == nil {
		return false
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.busy
}

// Check queries sourceURL without starting an upgrade.
func (m *Manager) Check(ctx context.Context, sourceURL string) (CheckResult, error) {
	m.mu.Lock()
	client := m.client
	m.mu.Unlock()
	source := safeLogURL(sourceURL)
	m.logger.Info("检查更新",
		"source", source,
		"current_version", m.currentVersion,
		"platform", m.goos+"/"+m.goarch,
	)
	result, err := client.Check(ctx, sourceURL, m.currentVersion)
	if err != nil {
		m.logger.Warn("检查更新失败",
			"source", source,
			"current_version", m.currentVersion,
			"err", err.Error(),
		)
		return result, err
	}
	if label, labelErr := PlatformLabel(m.goos, m.goarch); labelErr == nil {
		result.Platform = label
		if asset, assetErr := SelectAsset(result.Release.Assets, m.goos, m.goarch); assetErr == nil {
			selected := asset
			result.Asset = &selected
		}
	}
	if m != nil {
		m.mu.Lock()
		cached := cloneCheckResult(result)
		m.lastCheck = &cached
		m.mu.Unlock()
	}
	m.logger.Info("检查更新结果",
		"source", source,
		"current_version", result.CurrentVersion,
		"latest_version", result.LatestVersion,
		"update_available", result.UpdateAvailable,
		"assets", len(result.Release.Assets),
	)
	return result, nil
}

func cloneCheckResult(src CheckResult) CheckResult {
	dst := src
	release := src.Release
	release.Assets = append([]Asset(nil), src.Release.Assets...)
	dst.Release = release
	if src.Asset != nil {
		asset := *src.Asset
		dst.Asset = &asset
	}
	if src.CurrentRelease != nil {
		current := *src.CurrentRelease
		current.Assets = append([]Asset(nil), src.CurrentRelease.Assets...)
		dst.CurrentRelease = &current
	}
	return dst
}

// Start begins an asynchronous upgrade from sourceURL.
func (m *Manager) Start(sourceURL string) error {
	if err := ValidateSourceURL(sourceURL); err != nil {
		m.logger.Warn("启动升级失败：升级源地址无效", "source", safeLogURL(sourceURL), "err", err.Error())
		return err
	}
	m.mu.Lock()
	if m.busy {
		m.mu.Unlock()
		m.logger.Warn("启动升级失败：已有升级任务正在进行", "source", safeLogURL(sourceURL))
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
	m.lastLogPercent = 0
	m.mu.Unlock()
	m.logger.Info("开始升级任务",
		"current_version", m.currentVersion,
		"source", safeLogURL(sourceURL),
		"platform", m.goos+"/"+m.goarch,
		"config_path", m.configPath,
	)

	ctx, cancel := context.WithTimeout(context.Background(), upgradeRunTimeout)
	go func() {
		defer cancel()
		m.run(ctx, sourceURL)
	}()
	return nil
}

// UploadInfo describes an upgrade package supplied manually through the web
// interface. All fields except FileName/AssetName are optional.
type UploadInfo struct {
	FileName       string
	AssetName      string
	Version        string
	ExpectedSHA256 string
	ExpectedSize   int64
}

type uploadJob struct {
	FileName       string
	AssetName      string
	Version        string
	ExpectedSHA256 string
	ExpectedSize   int64
}

// StartUpload begins an asynchronous upgrade from a package file uploaded by
// the user. The manager takes ownership of uploadPath by moving or copying it
// into its own temporary directory; callers may remove the original path once
// this method returns.
func (m *Manager) StartUpload(uploadPath string, info UploadInfo) error {
	uploadPath = strings.TrimSpace(uploadPath)
	if uploadPath == "" {
		return errors.New("缺少上传的升级包文件")
	}
	expected := normalizeSHA256Field(info.ExpectedSHA256)
	if expected != "" {
		if err := ValidateSHA256(expected); err != nil {
			return fmt.Errorf("升级包 SHA-256 校验值无效: %w", err)
		}
	}
	if info.ExpectedSize < 0 {
		return errors.New("升级包大小无效")
	}

	m.mu.Lock()
	if m.busy {
		m.mu.Unlock()
		m.logger.Warn("启动上传升级失败：已有升级任务正在进行")
		return ErrBusy
	}
	fileName := sanitizeUploadFileName(info.FileName)
	assetName := sanitizeUploadFileName(info.AssetName)
	version := NormalizeVersion(info.Version)
	var cached *CheckResult
	if m.lastCheck != nil {
		copied := cloneCheckResult(*m.lastCheck)
		cached = &copied
	}
	if cached != nil {
		if version == "" {
			version = NormalizeVersion(cached.LatestVersion)
			if version == "" {
				version = NormalizeVersion(cached.Release.Version)
			}
		}
		if assetName == "" && cached.Asset != nil {
			cachedAssetName := sanitizeUploadFileName(cached.Asset.Name)
			if cachedAssetName != "" {
				assetName = cachedAssetName
				if fileName == "" {
					fileName = cachedAssetName
				}
			}
		}
		if cached.Asset != nil && strings.EqualFold(sanitizeUploadFileName(cached.Asset.Name), assetName) {
			if expected == "" {
				if sha := normalizeSHA256Field(cached.Asset.SHA256); ValidateSHA256(sha) == nil {
					expected = sha
				}
			}
			if info.ExpectedSize <= 0 {
				info.ExpectedSize = cached.Asset.Size
			}
		}
	}
	if fileName == "" {
		fileName = filepath.Base(uploadPath)
	}
	if assetName == "" {
		assetName = fileName
	}
	latest := version
	updateAvailable := latest != "" && CompareVersions(latest, m.currentVersion) > 0
	var releaseCopy *Release
	if cached != nil && (version == "" || CompareVersions(version, cached.Release.Version) == 0) {
		release := cached.Release
		release.Assets = append([]Asset(nil), cached.Release.Assets...)
		releaseCopy = &release
	}
	m.busy = true
	m.status = Status{
		State:           StateChecking,
		CurrentVersion:  m.currentVersion,
		LatestVersion:   latest,
		UpdateAvailable: updateAvailable,
		Release:         releaseCopy,
		Message:         "正在准备上传的升级包…",
		UpdatedAt:       nowText(),
	}
	m.lastProgress = time.Time{}
	m.lastLogPercent = 0
	m.mu.Unlock()

	tempDir, err := os.MkdirTemp("", "minihomemusic-upload-*")
	if err != nil {
		wrapped := fmt.Errorf("创建上传升级临时目录失败: %w", err)
		m.abortStart(wrapped)
		return wrapped
	}
	ownedPath := filepath.Join(tempDir, "package")
	if err := adoptUploadFile(uploadPath, ownedPath); err != nil {
		_ = os.RemoveAll(tempDir)
		wrapped := fmt.Errorf("准备上传的升级包失败: %w", err)
		m.abortStart(wrapped)
		return wrapped
	}
	job := uploadJob{
		FileName:       fileName,
		AssetName:      assetName,
		Version:        version,
		ExpectedSHA256: expected,
		ExpectedSize:   info.ExpectedSize,
	}
	m.logger.Info("开始上传升级任务",
		"current_version", m.currentVersion,
		"latest_version", version,
		"file", fileName,
		"asset", assetName,
		"expected_size", job.ExpectedSize,
		"expected_sha256", expected,
		"platform", m.goos+"/"+m.goarch,
	)
	ctx, cancel := context.WithTimeout(context.Background(), upgradeRunTimeout)
	go func() {
		defer cancel()
		defer os.RemoveAll(tempDir)
		m.runUpload(ctx, ownedPath, job)
	}()
	return nil
}

func (m *Manager) abortStart(err error) {
	m.mu.Lock()
	m.busy = false
	m.status.State = StateError
	m.status.Error = err.Error()
	m.status.Message = err.Error()
	m.status.UpdatedAt = nowText()
	m.mu.Unlock()
	m.logger.Warn("启动上传升级失败", "err", err.Error())
}

func adoptUploadFile(srcPath, destPath string) error {
	if err := os.Rename(srcPath, destPath); err == nil {
		return nil
	}
	src, err := os.Open(srcPath)
	if err != nil {
		return fmt.Errorf("打开上传的升级包失败: %w", err)
	}
	defer src.Close()
	dst, err := os.OpenFile(destPath, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0o600)
	if err != nil {
		return fmt.Errorf("创建上传升级临时文件失败: %w", err)
	}
	written, copyErr := io.Copy(dst, io.LimitReader(src, MaxDownloadBytes+1))
	if copyErr == nil && written > MaxDownloadBytes {
		copyErr = fmt.Errorf("升级包过大（最大 %d MB）", MaxDownloadBytes>>20)
	}
	if copyErr == nil {
		copyErr = dst.Sync()
	}
	closeErr := dst.Close()
	if copyErr != nil {
		return copyErr
	}
	if closeErr != nil {
		return fmt.Errorf("保存上传的升级包失败: %w", closeErr)
	}
	return nil
}

func (m *Manager) runUpload(ctx context.Context, uploadPath string, job uploadJob) {
	m.setStatus(func(status *Status) {
		status.State = StateChecking
		status.Message = "正在校验上传的升级包…"
		status.Percent = 0
		status.Error = ""
	})
	m.logger.Info("正在校验上传的升级包",
		"asset", job.AssetName,
		"expected_size", job.ExpectedSize,
		"expected_sha256", job.ExpectedSHA256,
	)
	digest, size, err := hashFileLimited(uploadPath, MaxDownloadBytes)
	if err != nil {
		m.failStage("校验上传的升级包", err)
		return
	}
	if job.ExpectedSize > 0 && size != job.ExpectedSize {
		m.failStage("校验升级包大小", fmt.Errorf("升级包大小校验失败：期望 %d 字节，实际 %d 字节", job.ExpectedSize, size))
		return
	}
	if job.ExpectedSHA256 != "" && !strings.EqualFold(job.ExpectedSHA256, digest) {
		m.failStage("校验上传的升级包", fmt.Errorf("升级包校验失败：期望 %s，实际 %s（已上传 %d 字节）", job.ExpectedSHA256, digest, size))
		return
	}
	if job.ExpectedSHA256 == "" && job.ExpectedSize <= 0 {
		m.logger.Warn("上传的升级包未提供校验值，无法校验内容完整性", "asset", job.AssetName)
	}
	m.logger.Info("上传的升级包完整性校验通过",
		"asset", job.AssetName,
		"size", size,
		"sha256", digest,
	)

	label, err := PlatformLabel(m.goos, m.goarch)
	if err != nil {
		m.failStage("校验升级包平台", err)
		return
	}
	name := job.AssetName
	if name == "" {
		name = job.FileName
	}
	if name == "" {
		name = filepath.Base(uploadPath)
	}
	name = sanitizeUploadFileName(name)
	if name == "" {
		m.failStage("校验升级包平台", errors.New("升级包文件名无效"))
		return
	}
	if detected := detectAssetPlatformLabel(name); detected != "" && detected != label {
		m.failStage("校验升级包平台", fmt.Errorf("上传的升级包与当前平台（%s）不匹配：%s", label, name))
		return
	}
	extractName := sniffArchiveAssetName(uploadPath, name)
	version := NormalizeVersion(job.Version)
	if version == "" {
		if detected := versionFromAssetName(name); detected != "" {
			version = detected
			m.setStatus(func(status *Status) {
				status.LatestVersion = version
				status.UpdateAvailable = CompareVersions(version, m.currentVersion) > 0
			})
		}
	}
	m.installPackage(ctx, installRequest{
		ArchivePath:   uploadPath,
		AssetName:     extractName,
		TargetVersion: version,
	})
}

func hashFileLimited(filePath string, limit int64) (string, int64, error) {
	file, err := os.Open(filePath)
	if err != nil {
		return "", 0, fmt.Errorf("打开上传的升级包失败: %w", err)
	}
	defer file.Close()
	hasher := sha256.New()
	written, err := io.Copy(hasher, io.LimitReader(file, limit+1))
	if err != nil {
		return "", written, fmt.Errorf("读取上传的升级包失败: %w", err)
	}
	if written > limit {
		return "", written, fmt.Errorf("升级包过大（最大 %d MB）", limit>>20)
	}
	return hex.EncodeToString(hasher.Sum(nil)), written, nil
}

func sanitizeUploadFileName(raw string) string {
	value := strings.TrimSpace(raw)
	if value == "" {
		return ""
	}
	value = strings.ReplaceAll(value, "\\", "/")
	value = filepath.Base(value)
	if value == "." || value == "/" || value == "" {
		return ""
	}
	return value
}

var assetPlatformLabels = []string{
	"linux-amd64",
	"linux-arm64",
	"linux-arm",
	"darwin-amd64",
	"darwin-arm64",
	"windows-amd64",
	"windows-arm64",
}

func detectAssetPlatformLabel(name string) string {
	lower := strings.ToLower(name)
	for _, label := range assetPlatformLabels {
		if assetMatchesPlatform(lower, label) {
			return label
		}
	}
	return ""
}

func sniffArchiveAssetName(path, original string) string {
	lower := strings.ToLower(original)
	if strings.HasSuffix(lower, ".tar.gz") || strings.HasSuffix(lower, ".tgz") || strings.HasSuffix(lower, ".zip") {
		return original
	}
	file, err := os.Open(path)
	if err != nil {
		return original
	}
	defer file.Close()
	var header [4]byte
	n, _ := io.ReadFull(file, header[:])
	if n >= 2 && header[0] == 0x1f && header[1] == 0x8b {
		return original + ".tar.gz"
	}
	if n >= 4 && header[0] == 'P' && header[1] == 'K' && (header[2] == 3 || header[2] == 5) && (header[3] == 4 || header[3] == 6) {
		return original + ".zip"
	}
	return original
}

var assetVersionPattern = regexp.MustCompile(`(?i)v?([0-9]+\.[0-9]+(\.[0-9]+)*(-[0-9A-Za-z.]+)?)`)

func versionFromAssetName(name string) string {
	matches := assetVersionPattern.FindStringSubmatch(name)
	if len(matches) < 2 {
		return ""
	}
	return NormalizeVersion(matches[1])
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
	m.failStage("升级", err)
}

func (m *Manager) failStage(stage string, err error) {
	m.failEvent(stage, "failed", err)
}

func (m *Manager) failEvent(stage, event string, err error) {
	m.logger.Error("升级失败", "stage", stage, "err", err.Error())
	m.mu.Lock()
	m.busy = false
	m.status.State = StateError
	m.status.Error = err.Error()
	m.status.Message = err.Error()
	m.status.UpdatedAt = nowText()
	m.mu.Unlock()
	m.emitEvent(event)
}

func (m *Manager) markDownloadAttempt(asset Asset, attempt int) {
	m.mu.Lock()
	m.lastProgress = time.Time{}
	m.lastLogPercent = 0
	m.status.State = StateDownloading
	m.status.Downloaded = 0
	if asset.Size > 0 {
		m.status.Total = asset.Size
	} else {
		m.status.Total = 0
	}
	m.status.Percent = 0
	if attempt > 1 {
		m.status.Message = fmt.Sprintf("正在重新下载新版本（第 %d/%d 次）…", attempt, downloadAttempts)
	} else {
		m.status.Message = "正在下载新版本…"
	}
	m.status.UpdatedAt = nowText()
	m.mu.Unlock()
}

func (m *Manager) run(ctx context.Context, sourceURL string) {
	m.mu.Lock()
	client := m.client
	m.mu.Unlock()

	result, err := m.Check(ctx, sourceURL)
	if err != nil {
		m.failStage("检查更新", fmt.Errorf("检查更新失败: %w", err))
		return
	}
	if !result.UpdateAvailable {
		m.failEvent("检查更新", "skipped", errors.New("当前已是最新版本，无需升级"))
		return
	}
	m.setStatus(func(status *Status) {
		status.State = StateChecking
		status.LatestVersion = result.LatestVersion
		status.UpdateAvailable = true
		releaseCopy := result.Release
		releaseCopy.Assets = append([]Asset(nil), result.Release.Assets...)
		status.Release = &releaseCopy
		status.Message = "正在准备升级…"
		status.Downloaded = 0
		status.Total = 0
		status.Percent = 0
		status.Error = ""
	})

	asset, err := SelectAsset(result.Release.Assets, m.goos, m.goarch)
	if err != nil {
		m.failStage("选择升级包", err)
		return
	}
	m.logger.Info("已选择升级包",
		"asset", asset.Name,
		"size", asset.Size,
		"sha256", asset.SHA256,
		"url", safeLogURL(asset.URL),
		"platform", m.goos+"/"+m.goarch,
	)

	expected, err := m.expectedChecksum(ctx, client, asset, result.Release.Assets)
	if err != nil {
		m.failStage("获取校验信息", err)
		return
	}
	if expected != "" {
		m.logger.Info("已获取升级包校验信息",
			"asset", asset.Name,
			"expected_size", asset.Size,
			"expected_sha256", expected,
		)
	} else {
		m.logger.Warn("升级源未提供升级包校验值，无法校验下载内容完整性",
			"asset", asset.Name,
			"source", safeLogURL(sourceURL),
		)
	}

	tempDir, err := os.MkdirTemp("", "minihomemusic-update-*")
	if err != nil {
		m.failStage("创建升级临时目录", fmt.Errorf("创建升级临时目录失败: %w", err))
		return
	}
	defer os.RemoveAll(tempDir)
	archivePath := filepath.Join(tempDir, "package")
	m.logger.Info("已创建升级临时目录", "path", tempDir)

	var (
		digest  string
		written int64
	)
	for attempt := 1; attempt <= downloadAttempts; attempt++ {
		if attempt > 1 {
			m.logger.Warn("准备重新下载升级包",
				"attempt", attempt,
				"max_attempts", downloadAttempts,
				"asset", asset.Name,
			)
			if err := sleepWithContext(ctx, downloadRetryDelay); err != nil {
				m.failStage("下载升级包", fmt.Errorf("升级已超时或取消: %w", err))
				return
			}
		}
		m.markDownloadAttempt(asset, attempt)
		m.logger.Info("开始下载升级包",
			"attempt", attempt,
			"max_attempts", downloadAttempts,
			"asset", asset.Name,
			"url", safeLogURL(asset.URL),
			"expected_size", asset.Size,
			"expected_sha256", expected,
		)
		started := time.Now()
		var info DownloadInfo
		var downloadErr error
		info, downloadErr = client.DownloadWithInfo(ctx, asset, archivePath, m.reportProgress)
		digest, written = info.Digest, info.Size
		elapsed := time.Since(started).Round(time.Millisecond)
		if downloadErr != nil {
			args := []any{
				"attempt", attempt,
				"max_attempts", downloadAttempts,
				"asset", asset.Name,
				"url", safeLogURL(asset.URL),
				"expected_size", asset.Size,
				"elapsed", elapsed.String(),
				"err", downloadErr.Error(),
			}
			args = append(args, downloadInfoLogArgs(info)...)
			m.logger.Error("升级包下载失败", args...)
			if ctx.Err() != nil || attempt == downloadAttempts {
				m.failStage("下载升级包", fmt.Errorf("升级包下载失败（第 %d/%d 次，已下载 %d 字节）: %w", attempt, downloadAttempts, written, downloadErr))
				return
			}
			continue
		}
		completeArgs := append([]any{
			"attempt", attempt,
			"asset", asset.Name,
			"expected_size", asset.Size,
			"elapsed", elapsed.String(),
			"actual_sha256", digest,
		}, downloadInfoLogArgs(info)...)
		m.logger.Info("升级包下载完成", completeArgs...)
		if asset.Size > 0 && written != asset.Size {
			sizeErr := fmt.Errorf("升级包大小校验失败：期望 %d 字节，实际 %d 字节", asset.Size, written)
			args := []any{
				"attempt", attempt,
				"asset", asset.Name,
				"url", safeLogURL(asset.URL),
				"expected_size", asset.Size,
				"actual_size", written,
			}
			args = append(args, downloadInfoLogArgs(info)...)
			m.logger.Error("升级包大小校验失败", args...)
			if attempt == downloadAttempts {
				m.failStage("校验升级包大小", sizeErr)
				return
			}
			continue
		}
		if expected != "" && !strings.EqualFold(expected, digest) {
			checksumErr := fmt.Errorf("升级包校验失败：期望 %s，实际 %s（已下载 %d 字节）", expected, digest, written)
			args := []any{
				"attempt", attempt,
				"max_attempts", downloadAttempts,
				"asset", asset.Name,
				"url", safeLogURL(asset.URL),
				"expected_sha256", expected,
				"actual_sha256", digest,
				"expected_size", asset.Size,
			}
			args = append(args, downloadInfoLogArgs(info)...)
			m.logger.Error("升级包 SHA-256 校验失败", args...)
			if attempt == downloadAttempts {
				m.failStage("校验升级包", checksumErr)
				return
			}
			continue
		}
		m.logger.Info("升级包完整性校验通过",
			"asset", asset.Name,
			"size", written,
			"sha256", digest,
		)
		break
	}

	m.installPackage(ctx, installRequest{
		ArchivePath:   archivePath,
		AssetName:     asset.Name,
		TargetVersion: result.LatestVersion,
	})
}

type installRequest struct {
	ArchivePath   string
	AssetName     string
	TargetVersion string
}

// installPackage extracts and verifies a downloaded or uploaded upgrade
// package, replaces the running executable and requests a restart. Any failure
// after replacing the executable rolls back to the previous version.
func (m *Manager) installPackage(ctx context.Context, req installRequest) {
	rawExePath, err := m.exePath()
	if err != nil {
		m.failStage("定位当前程序", fmt.Errorf("无法定位当前程序文件: %w", err))
		return
	}
	exePath, err := resolveExecutablePath(rawExePath)
	if err != nil {
		m.failStage("定位当前程序", err)
		return
	}
	exeDir := filepath.Dir(exePath)
	backupPath := exePath + ".bak"
	m.logger.Info("已确定升级目标",
		"path", exePath,
		"backup", backupPath,
		"dir", exeDir,
	)
	m.setStatus(func(status *Status) {
		status.State = StateChecking
		status.Message = "正在备份当前版本…"
		status.Percent = 100
	})
	m.logger.Info("正在备份当前程序", "path", exePath, "backup", backupPath)
	if err := backupCurrentExecutable(exePath, backupPath); err != nil {
		m.failStage("备份当前程序", fmt.Errorf("备份当前版本失败，已取消升级: %w", err))
		return
	}
	m.logger.Info("已备份当前程序", "backup", backupPath, "version", m.currentVersion)

	m.setStatus(func(status *Status) {
		status.State = StateInstalling
		status.Percent = 100
		status.Message = "正在安装新版本…"
	})
	m.logger.Info("开始安装升级包", "asset", req.AssetName, "target", exePath)

	exeTempFile, err := os.CreateTemp(exeDir, ".minihomemusic-update-*")
	if err != nil {
		m.failStage("创建升级临时文件", fmt.Errorf("无法在程序目录创建升级临时文件（请确认运行服务的用户对 %s 有写入权限）: %w", exeDir, err))
		return
	}
	exeTempPath := exeTempFile.Name()
	_ = exeTempFile.Close()
	defer os.Remove(exeTempPath)
	m.logger.Info("正在解压升级包", "asset", req.AssetName, "temp", exeTempPath)
	if err := ExtractExecutable(req.ArchivePath, req.AssetName, exeTempPath, m.goos); err != nil {
		m.failStage("解压升级包", err)
		return
	}
	if info, statErr := os.Stat(exeTempPath); statErr == nil {
		m.logger.Info("升级包解压完成", "path", exeTempPath, "size", info.Size())
	}
	m.logger.Info("正在校验新版本程序文件", "path", exeTempPath)
	if err := VerifyExecutable(exeTempPath, m.goos); err != nil {
		m.failStage("校验新版本程序文件", err)
		return
	}
	m.logger.Info("新版本程序文件校验通过", "path", exeTempPath)
	copyPermissionsForReplacement(exePath, exeTempPath)

	configPath := strings.TrimSpace(m.configPath)
	if configPath != "" {
		m.logger.Info("正在备份配置文件", "path", configPath)
	}
	if err := m.backupConfigBeforeUpgrade(); err != nil {
		m.failStage("备份配置文件", err)
		return
	}
	configBackupPath := ""
	if configPath != "" {
		configBackupPath = configPath + ".bak"
		m.logger.Info("配置文件备份完成", "backup", configBackupPath)
	}
	m.logger.Info("正在写入升级回退标记", "from", m.currentVersion, "to", req.TargetVersion)
	if err := WritePendingUpgrade(PendingUpgrade{
		ExePath:          exePath,
		BackupPath:       backupPath,
		ConfigPath:       configPath,
		ConfigBackupPath: configBackupPath,
		FromVersion:      m.currentVersion,
		ToVersion:        req.TargetVersion,
	}); err != nil {
		m.failStage("写入升级回退信息", fmt.Errorf("写入升级回退信息失败，已取消升级: %w", err))
		return
	}
	m.logger.Info("正在替换程序文件", "path", exePath, "backup", backupPath)
	if err := replaceExecutable(exePath, exeTempPath); err != nil {
		m.logger.Error("替换程序文件失败，正在恢复旧版本", "err", err.Error(), "backup", backupPath)
		_ = ConfirmPendingUpgrade(exePath)
		restoreErr := restoreExecutableFromBackup(exePath, backupPath)
		if restoreErr != nil {
			m.logger.Error("恢复旧版本失败", "err", restoreErr.Error(), "backup", backupPath)
			m.failStage("替换程序文件", fmt.Errorf("替换程序文件失败：%v；恢复旧版本失败：%v，请手动处理备份 %s", err, restoreErr, backupPath))
			return
		}
		m.logger.Warn("替换程序文件失败，已恢复旧版本", "err", err.Error(), "backup", backupPath)
		m.failStage("替换程序文件", err)
		return
	}
	m.logger.Info("程序文件替换完成",
		"path", exePath,
		"from", m.currentVersion,
		"to", req.TargetVersion,
	)

	m.setStatus(func(status *Status) {
		status.State = StateRestarting
		status.Percent = 100
		status.Message = "新版本已安装，正在重启服务…"
	})
	m.logger.Info("升级包已安装，准备重启服务",
		"from", m.currentVersion,
		"to", req.TargetVersion,
		"asset", req.AssetName,
		"path", exePath,
	)

	if m.restartDelay > 0 {
		timer := time.NewTimer(m.restartDelay)
		select {
		case <-ctx.Done():
			timer.Stop()
			m.logger.Warn("等待重启超时，正在恢复旧版本", "err", ctx.Err().Error(), "backup", backupPath)
			_ = ConfirmPendingUpgrade(exePath)
			restoreErr := restoreExecutableFromBackup(exePath, backupPath)
			if restoreErr != nil {
				m.logger.Error("升级超时后恢复旧版本失败", "err", restoreErr.Error(), "backup", backupPath)
				m.failStage("等待重启", fmt.Errorf("升级超时，恢复旧版本失败：%v，请手动处理备份 %s", restoreErr, backupPath))
				return
			}
			m.failStage("等待重启", errors.New("升级超时，已恢复旧版本，请手动重启服务"))
			return
		case <-timer.C:
		}
	}
	m.logger.Info("正在请求重启服务", "path", exePath)
	if err := m.restart(exePath); err != nil {
		m.logger.Error("重启新版本失败，开始恢复旧版本", "err", err.Error(), "backup", backupPath)
		_ = ConfirmPendingUpgrade(exePath)
		rollbackErr := restoreExecutableFromBackup(exePath, backupPath)
		if rollbackErr != nil {
			m.logger.Error("重启失败后恢复旧版本失败", "err", rollbackErr.Error(), "backup", backupPath)
			m.failStage("重启新版本", fmt.Errorf("新版本已安装，但自动重启失败：%v；恢复旧版本失败：%v，请手动处理备份 %s", err, rollbackErr, backupPath))
			return
		}
		message := fmt.Sprintf("升级失败，自动重启新版本失败：%v；已恢复旧版本并准备重启", err)
		m.logger.Warn("新版本重启失败，已回退旧版本", "err", err.Error(), "backup", backupPath)
		if restartErr := m.restart(exePath); restartErr != nil {
			message += fmt.Sprintf("，但重启旧版本失败：%v，请手动重启服务", restartErr)
			m.logger.Error("重启旧版本失败", "err", restartErr.Error(), "path", exePath)
		} else {
			m.logger.Info("已请求重启旧版本", "path", exePath)
		}
		m.failEvent("重启新版本", "rolled_back", errors.New(message))
		return
	}
	m.mu.Lock()
	m.busy = false
	m.status.State = StateDone
	m.status.Message = "升级完成"
	m.status.UpdatedAt = nowText()
	m.mu.Unlock()
	m.emitEvent("completed")
	m.logger.Info("升级完成，重启请求已发送",
		"from", m.currentVersion,
		"to", req.TargetVersion,
		"asset", req.AssetName,
		"path", exePath,
	)
}

// backupConfigBeforeUpgrade validates the current setting.json and keeps a
// copy as setting.json.bak so an incompatible configuration can be recovered
// even if the upgraded binary cannot start. Older or newer configuration
// fields are preserved by the config loader on the next start.
func (m *Manager) backupConfigBeforeUpgrade() error {
	path := strings.TrimSpace(m.configPath)
	if path == "" {
		return nil
	}
	data, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return fmt.Errorf("读取配置文件失败，已取消升级: %w", err)
	}
	if !json.Valid(data) {
		return fmt.Errorf("配置文件不是有效的 JSON，已取消升级，请先修复 %s", path)
	}
	dir := filepath.Dir(path)
	tmp, err := os.CreateTemp(dir, ".setting-backup-*.tmp")
	if err != nil {
		return fmt.Errorf("备份配置文件失败，已取消升级: %w", err)
	}
	tmpName := tmp.Name()
	defer func() {
		_ = tmp.Close()
		_ = os.Remove(tmpName)
	}()
	if err := tmp.Chmod(0o600); err != nil {
		return fmt.Errorf("备份配置文件失败，已取消升级: %w", err)
	}
	if _, err := tmp.Write(data); err != nil {
		return fmt.Errorf("备份配置文件失败，已取消升级: %w", err)
	}
	if err := tmp.Sync(); err != nil {
		return fmt.Errorf("备份配置文件失败，已取消升级: %w", err)
	}
	if err := tmp.Close(); err != nil {
		return fmt.Errorf("备份配置文件失败，已取消升级: %w", err)
	}
	if err := os.Rename(tmpName, path+".bak"); err != nil {
		return fmt.Errorf("保存配置备份失败，已取消升级: %w", err)
	}
	return nil
}

func (m *Manager) reportProgress(downloaded, total int64) {
	now := time.Now()
	logPercent := -1
	m.mu.Lock()
	if m.status.State != StateDownloading {
		m.mu.Unlock()
		return
	}
	if !m.lastProgress.IsZero() && now.Sub(m.lastProgress) < progressInterval {
		// Always report the final byte and known-total percentage changes so the
		// UI does not stall on small packages.
		if total <= 0 || downloaded < total {
			percent := 0
			if total > 0 {
				percent = int(downloaded * 100 / total)
			}
			if percent == m.status.Percent {
				m.mu.Unlock()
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
		if percent >= m.lastLogPercent+10 || downloaded >= total {
			if percent > m.lastLogPercent {
				m.lastLogPercent = percent
				logPercent = percent
			}
		}
	}
	m.status.UpdatedAt = nowText()
	m.mu.Unlock()
	if logPercent >= 0 {
		m.logger.Info("升级包下载进度",
			"downloaded", downloaded,
			"total", total,
			"percent", logPercent,
		)
	}
}

func (m *Manager) expectedChecksum(ctx context.Context, client *Client, asset Asset, assets []Asset) (string, error) {
	if raw := strings.TrimSpace(strings.ToLower(asset.SHA256)); raw != "" {
		expected := normalizeSHA256Field(raw)
		if err := ValidateSHA256(expected); err != nil {
			return "", fmt.Errorf("升级包 %s 的校验值无效: %w", asset.Name, err)
		}
		m.logger.Info("使用升级包内置 SHA-256 校验值", "asset", asset.Name, "sha256", expected)
		return expected, nil
	}
	checksumAsset, ok := findChecksumAsset(assets)
	if !ok {
		return "", nil
	}
	m.logger.Info("正在下载校验文件",
		"asset", checksumAsset.Name,
		"url", safeLogURL(checksumAsset.URL),
	)
	checksums, err := client.DownloadChecksums(ctx, checksumAsset)
	if err != nil {
		return "", fmt.Errorf("获取升级包校验文件失败: %w", err)
	}
	expected, ok := checksums[strings.ToLower(filepath.Base(asset.Name))]
	if !ok {
		m.logger.Error("校验文件中未找到升级包条目",
			"asset", asset.Name,
			"checksum_asset", checksumAsset.Name,
			"entries", len(checksums),
		)
		return "", fmt.Errorf("校验文件中未找到 %s", filepath.Base(asset.Name))
	}
	m.logger.Info("已从校验文件读取升级包 SHA-256",
		"asset", asset.Name,
		"checksum_asset", checksumAsset.Name,
		"sha256", expected,
	)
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
