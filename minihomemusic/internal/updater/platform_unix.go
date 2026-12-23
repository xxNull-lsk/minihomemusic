//go:build !windows

package updater

import (
	"fmt"
	"os"
	"syscall"
)

// replaceExecutablePlatform atomically replaces the running executable on
// Unix-like systems. The old inode stays alive for the current process until
// the process is replaced by exec.
func replaceExecutablePlatform(exePath, newPath string) error {
	if err := os.Rename(newPath, exePath); err != nil {
		return fmt.Errorf("替换程序文件失败（请确认运行服务的用户对程序目录有写入权限）: %w", err)
	}
	return nil
}

// DefaultRestart replaces the current process image with the newly installed
// executable while keeping the same PID and environment.
func DefaultRestart(exePath string) error {
	args := make([]string, len(os.Args))
	copy(args, os.Args)
	if len(args) == 0 {
		args = []string{exePath}
	} else {
		args[0] = exePath
	}
	if err := syscall.Exec(exePath, args, os.Environ()); err != nil {
		return fmt.Errorf("执行新版本程序失败: %w", err)
	}
	return nil
}
