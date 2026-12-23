//go:build windows

package updater

import (
	"fmt"
	"os"
	"os/exec"
	"time"
)

// replaceExecutablePlatform moves the running executable aside, places the new
// executable in its place and leaves the old file for deletion on a future
// run if Windows still holds it open.
func replaceExecutablePlatform(exePath, newPath string) error {
	backupPath := exePath + ".old"
	_ = os.Remove(backupPath)
	if err := os.Rename(exePath, backupPath); err != nil {
		return fmt.Errorf("替换程序文件失败（请确认运行服务的用户对程序目录有写入权限，或先停止服务后手动更新）: %w", err)
	}
	if err := os.Rename(newPath, exePath); err != nil {
		_ = os.Rename(backupPath, exePath)
		return fmt.Errorf("替换程序文件失败: %w", err)
	}
	_ = os.Remove(backupPath)
	return nil
}

// DefaultRestart launches the newly installed executable in a detached process
// and exits the current one. main.go retries binding the listening port briefly
// when MINIHOMEMUSIC_RESTARTED=1 so the new process can take over the address.
func DefaultRestart(exePath string) error {
	cmd := exec.Command(exePath, os.Args[1:]...)
	if wd, err := os.Getwd(); err == nil {
		cmd.Dir = wd
	}
	cmd.Env = append(os.Environ(), "MINIHOMEMUSIC_RESTARTED=1")
	cmd.Stdin = os.Stdin
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	if err := cmd.Start(); err != nil {
		return fmt.Errorf("启动新版本程序失败: %w", err)
	}
	go func() {
		time.Sleep(500 * time.Millisecond)
		os.Exit(0)
	}()
	return nil
}
