package server

import (
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"strings"
)

type dirListingEntry struct {
	Name string `json:"name"`
	Path string `json:"path"`
}

// systemBlockedDirRoots lists directories that should not be used for a music
// library. On Unix they are absolute paths; on Windows they are top-level
// directory names under a drive root.
var systemBlockedDirRoots = defaultBlockedDirRoots()

func defaultBlockedDirRoots() []string {
	if runtime.GOOS == "windows" {
		return []string{
			"windows", "program files", "program files (x86)", "programdata",
			"$recycle.bin", "system volume information", "recovery", "perflogs",
		}
	}
	roots := []string{
		"/bin", "/boot", "/dev", "/etc", "/lib", "/lib32", "/lib64", "/libx32",
		"/lost+found", "/proc", "/run", "/sbin", "/snap", "/sys", "/tmp", "/usr",
		"/var",
	}
	if runtime.GOOS == "darwin" {
		roots = append(roots, "/System", "/Library", "/private", "/Applications", "/cores")
	}
	return roots
}

func filesystemRootPath() string {
	if runtime.GOOS == "windows" {
		if wd, err := os.Getwd(); err == nil {
			if vol := filepath.VolumeName(wd); vol != "" {
				return vol + string(filepath.Separator)
			}
		}
	}
	return string(filepath.Separator)
}

func isFilesystemRoot(path string) bool {
	clean := filepath.Clean(path)
	if runtime.GOOS == "windows" {
		vol := filepath.VolumeName(clean)
		if vol == "" {
			return false
		}
		return clean == filepath.Clean(vol+string(filepath.Separator))
	}
	return clean == filepath.Clean(filesystemRootPath())
}

func isBlockedDirectoryPath(path string) bool {
	abs, err := filepath.Abs(path)
	if err != nil {
		return true
	}
	clean := filepath.Clean(abs)
	if runtime.GOOS == "windows" {
		vol := filepath.VolumeName(clean)
		rel := strings.Trim(strings.TrimPrefix(clean, vol), string(filepath.Separator))
		if rel == "" {
			return false
		}
		first := strings.ToLower(strings.Split(rel, string(filepath.Separator))[0])
		for _, root := range systemBlockedDirRoots {
			if first == strings.ToLower(strings.TrimSpace(root)) {
				return true
			}
		}
		return false
	}
	for _, root := range systemBlockedDirRoots {
		rootClean := filepath.Clean(root)
		if clean == rootClean || strings.HasPrefix(clean, rootClean+string(filepath.Separator)) {
			return true
		}
	}
	return false
}

func validateMusicDirectoryRules(path string) error {
	if isFilesystemRoot(path) {
		return errors.New("不能直接选择系统根目录作为音乐目录")
	}
	if isBlockedDirectoryPath(path) {
		return errors.New("该目录是系统或不适合存放音乐的目录，请选择其他目录")
	}
	return nil
}

func checkDirectoryReadWrite(dir string) error {
	info, err := os.Stat(dir)
	if err != nil {
		return fmt.Errorf("无法访问目录: %w", err)
	}
	if !info.IsDir() {
		return errors.New("所选路径不是文件夹")
	}
	if _, err := os.ReadDir(dir); err != nil {
		return errors.New("目录没有读取权限，请选择其他目录")
	}
	probe, err := os.CreateTemp(dir, ".minihomemusic-write-check-*")
	if err != nil {
		return errors.New("目录没有写入权限，请选择其他目录")
	}
	probeName := probe.Name()
	_ = probe.Close()
	_ = os.Remove(probeName)
	return nil
}

// validateMusicDirectoryTarget checks that a path may be used as the music
// library. Non-existent paths are allowed when their nearest existing parent is
// writable (the directory itself is created when the setting is applied).
func validateMusicDirectoryTarget(path string) error {
	abs, err := filepath.Abs(path)
	if err != nil {
		return fmt.Errorf("解析音乐目录失败: %w", err)
	}
	abs = filepath.Clean(abs)
	if err := validateMusicDirectoryRules(abs); err != nil {
		return err
	}
	info, statErr := os.Stat(abs)
	if statErr == nil {
		if !info.IsDir() {
			return errors.New("音乐目录路径已被同名文件占用")
		}
		return checkDirectoryReadWrite(abs)
	}
	if !os.IsNotExist(statErr) {
		return fmt.Errorf("无法访问音乐目录: %w", statErr)
	}
	parent := filepath.Dir(abs)
	for {
		info, parentErr := os.Stat(parent)
		if parentErr == nil {
			if !info.IsDir() {
				return fmt.Errorf("上级路径不是文件夹: %s", parent)
			}
			if err := checkDirectoryReadWrite(parent); err != nil {
				return fmt.Errorf("无法在该位置创建音乐目录: %w", err)
			}
			return nil
		}
		if !os.IsNotExist(parentErr) {
			return fmt.Errorf("无法访问上级目录: %w", parentErr)
		}
		next := filepath.Dir(parent)
		if next == parent {
			return errors.New("找不到可用的上级目录")
		}
		parent = next
	}
}

// handleSystemDirs lists subdirectories of an absolute path so the web UI can
// offer a folder picker that starts from the filesystem root.
func (s *Server) handleSystemDirs(w http.ResponseWriter, r *http.Request) {
	root := filesystemRootPath()
	raw := strings.TrimSpace(r.URL.Query().Get("path"))
	target := root
	if raw != "" {
		if !filepath.IsAbs(raw) {
			writeError(w, http.StatusBadRequest, "目录路径必须是绝对路径")
			return
		}
		target = filepath.Clean(raw)
	}
	if isBlockedDirectoryPath(target) {
		writeError(w, http.StatusBadRequest, "该目录已被屏蔽，不适合作为音乐目录")
		return
	}
	info, err := os.Stat(target)
	if err != nil {
		writeError(w, http.StatusBadRequest, "无法打开目录: "+err.Error())
		return
	}
	if !info.IsDir() {
		writeError(w, http.StatusBadRequest, "所选路径不是文件夹")
		return
	}
	entries, err := os.ReadDir(target)
	if err != nil {
		writeError(w, http.StatusBadRequest, "无法读取目录: "+err.Error())
		return
	}
	dirs := make([]dirListingEntry, 0)
	for _, entry := range entries {
		if entry.Type()&os.ModeSymlink != 0 || !entry.IsDir() {
			continue
		}
		childPath := filepath.Join(target, entry.Name())
		if isBlockedDirectoryPath(childPath) {
			continue
		}
		dirs = append(dirs, dirListingEntry{
			Name: entry.Name(),
			Path: childPath,
		})
	}
	sort.Slice(dirs, func(i, j int) bool {
		left, right := strings.ToLower(dirs[i].Name), strings.ToLower(dirs[j].Name)
		if left == right {
			return dirs[i].Name < dirs[j].Name
		}
		return left < right
	})
	writable := true
	if probe, probeErr := os.CreateTemp(target, ".minihomemusic-write-check-*"); probeErr != nil {
		writable = false
	} else {
		probeName := probe.Name()
		_ = probe.Close()
		_ = os.Remove(probeName)
	}
	parent := ""
	if filepath.Clean(target) != filepath.Clean(root) {
		if candidate := filepath.Dir(target); candidate != target {
			parent = candidate
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"path":     target,
		"parent":   parent,
		"root":     root,
		"dirs":     dirs,
		"writable": writable,
	})
}

type musicMigrationResult struct {
	Moved   int
	Skipped int
}

func sameMusicDirectory(a, b string) bool {
	absA, errA := filepath.Abs(a)
	if errA == nil {
		a = absA
	}
	absB, errB := filepath.Abs(b)
	if errB == nil {
		b = absB
	}
	return filepath.Clean(a) == filepath.Clean(b)
}

func validateMusicMigrationPaths(oldDir, newDir string) error {
	oldAbs, err := filepath.Abs(oldDir)
	if err != nil {
		return fmt.Errorf("解析原音乐目录失败: %w", err)
	}
	newAbs, err := filepath.Abs(newDir)
	if err != nil {
		return fmt.Errorf("解析新音乐目录失败: %w", err)
	}
	if rel, err := filepath.Rel(oldAbs, newAbs); err == nil && rel != "." && rel != ".." &&
		!strings.HasPrefix(rel, ".."+string(filepath.Separator)) && !filepath.IsAbs(rel) {
		return errors.New("新音乐目录不能位于原音乐目录内")
	}
	if rel, err := filepath.Rel(newAbs, oldAbs); err == nil && rel != "." && rel != ".." &&
		!strings.HasPrefix(rel, ".."+string(filepath.Separator)) && !filepath.IsAbs(rel) {
		return errors.New("原音乐目录不能位于新音乐目录内")
	}
	return nil
}

func migrateMusicDirectory(oldDir, newDir string) (musicMigrationResult, error) {
	var result musicMigrationResult
	oldAbs, err := filepath.Abs(oldDir)
	if err != nil {
		return result, fmt.Errorf("解析原音乐目录失败: %w", err)
	}
	newAbs, err := filepath.Abs(newDir)
	if err != nil {
		return result, fmt.Errorf("解析新音乐目录失败: %w", err)
	}
	if sameMusicDirectory(oldAbs, newAbs) {
		return result, nil
	}
	if err := validateMusicMigrationPaths(oldAbs, newAbs); err != nil {
		return result, err
	}
	if err := os.MkdirAll(newAbs, 0o755); err != nil {
		return result, fmt.Errorf("创建新音乐目录失败: %w", err)
	}
	info, err := os.Stat(oldAbs)
	if os.IsNotExist(err) {
		return result, nil
	}
	if err != nil {
		return result, fmt.Errorf("读取原音乐目录失败: %w", err)
	}
	if !info.IsDir() {
		return result, errors.New("原音乐目录不是文件夹")
	}
	if err := moveMusicDirContents(oldAbs, newAbs, &result); err != nil {
		return result, err
	}
	return result, nil
}

func moveMusicDirContents(srcDir, dstDir string, result *musicMigrationResult) error {
	entries, err := os.ReadDir(srcDir)
	if err != nil {
		return fmt.Errorf("读取目录 %s 失败: %w", srcDir, err)
	}
	for _, entry := range entries {
		src := filepath.Join(srcDir, entry.Name())
		dst := filepath.Join(dstDir, entry.Name())
		info, infoErr := entry.Info()
		if infoErr != nil {
			return fmt.Errorf("读取 %s 信息失败: %w", src, infoErr)
		}
		if entry.IsDir() {
			if existing, statErr := os.Stat(dst); statErr == nil {
				if !existing.IsDir() {
					return fmt.Errorf("目标路径已存在同名文件，无法迁移目录: %s", dst)
				}
			} else if !os.IsNotExist(statErr) {
				return statErr
			}
			if err := os.MkdirAll(dst, info.Mode().Perm()); err != nil {
				return fmt.Errorf("创建目录 %s 失败: %w", dst, err)
			}
			if err := moveMusicDirContents(src, dst, result); err != nil {
				return err
			}
			_ = os.Remove(src)
			continue
		}
		if _, statErr := os.Lstat(dst); statErr == nil {
			result.Skipped++
			continue
		} else if !os.IsNotExist(statErr) {
			return statErr
		}
		if err := moveMusicFile(src, dst, info.Mode()); err != nil {
			return err
		}
		result.Moved++
	}
	_ = os.Remove(srcDir)
	return nil
}

func moveMusicFile(src, dst string, mode os.FileMode) error {
	if err := os.Rename(src, dst); err == nil {
		return nil
	}
	in, err := os.Open(src)
	if err != nil {
		return fmt.Errorf("打开源文件 %s 失败: %w", src, err)
	}
	defer in.Close()
	out, err := os.OpenFile(dst, os.O_CREATE|os.O_WRONLY|os.O_EXCL, mode.Perm())
	if err != nil {
		return fmt.Errorf("创建目标文件 %s 失败: %w", dst, err)
	}
	if _, err := io.Copy(out, in); err != nil {
		_ = out.Close()
		_ = os.Remove(dst)
		return fmt.Errorf("复制文件到 %s 失败: %w", dst, err)
	}
	if err := out.Sync(); err != nil {
		_ = out.Close()
		_ = os.Remove(dst)
		return err
	}
	if err := out.Close(); err != nil {
		_ = os.Remove(dst)
		return err
	}
	if err := os.Remove(src); err != nil {
		_ = os.Remove(dst)
		return fmt.Errorf("移除源文件 %s 失败: %w", src, err)
	}
	return nil
}
