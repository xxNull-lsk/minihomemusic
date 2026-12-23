package updater

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"time"
)

const pendingUpgradeSuffix = ".upgrade.json"

// PendingUpgrade records the files needed to roll back a freshly installed
// version if the new process fails during startup.
type PendingUpgrade struct {
	ExePath          string `json:"exe_path"`
	BackupPath       string `json:"backup_path"`
	ConfigPath       string `json:"config_path,omitempty"`
	ConfigBackupPath string `json:"config_backup_path,omitempty"`
	FromVersion      string `json:"from_version,omitempty"`
	ToVersion        string `json:"to_version,omitempty"`
	CreatedAt        string `json:"created_at"`
}

// PendingUpgradePath is the marker written next to the executable before it is
// replaced. The new process removes it after a successful startup, or uses it
// to restore the previous version when startup fails.
func PendingUpgradePath(exePath string) string {
	return exePath + pendingUpgradeSuffix
}

// CurrentExecutablePath resolves the running executable path, following
// symlinks when possible.
func CurrentExecutablePath() (string, error) {
	return resolveExecutablePath("")
}

// WritePendingUpgrade atomically persists the rollback marker.
func WritePendingUpgrade(record PendingUpgrade) error {
	exePath := strings.TrimSpace(record.ExePath)
	if exePath == "" {
		return errors.New("升级回退记录缺少程序路径")
	}
	if strings.TrimSpace(record.BackupPath) == "" {
		return errors.New("升级回退记录缺少旧版本备份路径")
	}
	if strings.TrimSpace(record.CreatedAt) == "" {
		record.CreatedAt = time.Now().UTC().Format(time.RFC3339)
	}
	data, err := json.MarshalIndent(record, "", "  ")
	if err != nil {
		return fmt.Errorf("编码升级回退记录失败: %w", err)
	}
	data = append(data, '\n')
	if err := writeFileAtomic(PendingUpgradePath(exePath), data, 0o600); err != nil {
		return fmt.Errorf("写入升级回退记录失败: %w", err)
	}
	return nil
}

// ReadPendingUpgrade loads the rollback marker for exePath.
func ReadPendingUpgrade(exePath string) (PendingUpgrade, error) {
	var record PendingUpgrade
	data, err := os.ReadFile(PendingUpgradePath(exePath))
	if err != nil {
		return record, err
	}
	if err := json.Unmarshal(data, &record); err != nil {
		return record, fmt.Errorf("解析升级回退记录失败: %w", err)
	}
	if strings.TrimSpace(record.BackupPath) == "" {
		return record, errors.New("升级回退记录缺少旧版本备份路径")
	}
	return record, nil
}

// ConfirmPendingUpgrade removes the rollback marker after a new version has
// started successfully. The old version backup is intentionally kept.
func ConfirmPendingUpgrade(exePath string) error {
	if strings.TrimSpace(exePath) == "" {
		return nil
	}
	err := os.Remove(PendingUpgradePath(exePath))
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	return err
}

// RestorePendingUpgrade restores the previous executable (and its config
// backup when present) if a pending upgrade marker exists. It returns true
// when the old version was restored and the caller should restart it.
func RestorePendingUpgrade(exePath string) (bool, error) {
	exePath = strings.TrimSpace(exePath)
	if exePath == "" {
		return false, errors.New("缺少当前程序路径")
	}
	record, err := ReadPendingUpgrade(exePath)
	if errors.Is(err, os.ErrNotExist) {
		return false, nil
	}
	if err != nil {
		_ = os.Remove(PendingUpgradePath(exePath))
		return false, err
	}
	backupPath := strings.TrimSpace(record.BackupPath)
	if _, err := os.Stat(backupPath); err != nil {
		_ = os.Remove(PendingUpgradePath(exePath))
		return false, fmt.Errorf("未找到旧版本备份 %s: %w", backupPath, err)
	}
	if strings.TrimSpace(record.ConfigPath) != "" && strings.TrimSpace(record.ConfigBackupPath) != "" {
		if data, readErr := os.ReadFile(record.ConfigBackupPath); readErr == nil {
			if writeErr := writeFileAtomic(record.ConfigPath, data, 0o600); writeErr != nil {
				return false, fmt.Errorf("恢复旧版本配置失败: %w", writeErr)
			}
		} else if !errors.Is(readErr, os.ErrNotExist) {
			return false, fmt.Errorf("读取旧版本配置备份失败: %w", readErr)
		}
	}
	if err := restoreExecutableFromBackup(exePath, backupPath); err != nil {
		return false, err
	}
	_ = os.Remove(PendingUpgradePath(exePath))
	return true, nil
}

// backupCurrentExecutable copies exePath to backupPath atomically while
// preserving its permission bits.
func backupCurrentExecutable(exePath, backupPath string) error {
	info, err := os.Stat(exePath)
	if err != nil {
		return err
	}
	mode := info.Mode().Perm()
	if mode == 0 {
		mode = 0o755
	}
	if mode&0o111 == 0 {
		mode |= 0o755
	}
	return copyFileAtomic(exePath, backupPath, mode)
}

// restoreExecutableFromBackup copies backupPath over exePath using the
// platform executable replacement path so a currently running executable can
// be restored safely.
func restoreExecutableFromBackup(exePath, backupPath string) error {
	info, err := os.Stat(backupPath)
	if err != nil {
		return fmt.Errorf("读取旧版本备份失败: %w", err)
	}
	mode := info.Mode().Perm()
	if mode == 0 {
		mode = 0o755
	}
	if mode&0o111 == 0 {
		mode |= 0o755
	}
	src, err := os.Open(backupPath)
	if err != nil {
		return fmt.Errorf("打开旧版本备份失败: %w", err)
	}
	defer src.Close()
	tmp, err := os.CreateTemp(filepath.Dir(exePath), ".minihomemusic-rollback-*")
	if err != nil {
		return fmt.Errorf("创建回退临时文件失败（请确认程序目录可写）: %w", err)
	}
	tmpName := tmp.Name()
	defer func() {
		_ = tmp.Close()
		_ = os.Remove(tmpName)
	}()
	if _, err := io.Copy(tmp, io.LimitReader(src, MaxBinaryBytes+1)); err != nil {
		return fmt.Errorf("复制旧版本程序失败: %w", err)
	}
	if info, statErr := tmp.Stat(); statErr == nil && info.Size() > MaxBinaryBytes {
		return errors.New("旧版本程序备份超过大小限制")
	}
	if err := tmp.Chmod(mode); err != nil {
		return fmt.Errorf("设置旧版本程序权限失败: %w", err)
	}
	if err := tmp.Sync(); err != nil {
		return fmt.Errorf("同步旧版本程序失败: %w", err)
	}
	if err := tmp.Close(); err != nil {
		return fmt.Errorf("保存旧版本程序失败: %w", err)
	}
	if err := replaceExecutablePlatform(exePath, tmpName); err != nil {
		return fmt.Errorf("恢复旧版本程序失败: %w", err)
	}
	return nil
}

func copyFileAtomic(srcPath, dstPath string, mode os.FileMode) error {
	src, err := os.Open(srcPath)
	if err != nil {
		return err
	}
	defer src.Close()
	dir := filepath.Dir(dstPath)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(dir, "."+filepath.Base(dstPath)+"-*.tmp")
	if err != nil {
		return err
	}
	tmpName := tmp.Name()
	defer func() {
		_ = tmp.Close()
		_ = os.Remove(tmpName)
	}()
	written, err := io.Copy(tmp, io.LimitReader(src, MaxBinaryBytes+1))
	if err != nil {
		return err
	}
	if written > MaxBinaryBytes {
		return errors.New("文件超过大小限制")
	}
	if err := tmp.Chmod(mode); err != nil {
		return err
	}
	if err := tmp.Sync(); err != nil {
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	return replaceFile(tmpName, dstPath)
}

func writeFileAtomic(path string, data []byte, mode os.FileMode) error {
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(dir, "."+filepath.Base(path)+"-*.tmp")
	if err != nil {
		return err
	}
	tmpName := tmp.Name()
	defer func() {
		_ = tmp.Close()
		_ = os.Remove(tmpName)
	}()
	if err := tmp.Chmod(mode); err != nil {
		return err
	}
	if _, err := tmp.Write(data); err != nil {
		return err
	}
	if err := tmp.Sync(); err != nil {
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	return replaceFile(tmpName, path)
}

func replaceFile(tmpName, dstPath string) error {
	if err := os.Rename(tmpName, dstPath); err == nil {
		return nil
	} else if runtime.GOOS != "windows" {
		return err
	}
	if err := os.Remove(dstPath); err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	return os.Rename(tmpName, dstPath)
}
