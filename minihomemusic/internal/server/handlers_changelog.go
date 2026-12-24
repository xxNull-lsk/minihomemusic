package server

import (
	"net/http"
	"os"
	"path/filepath"
	"time"
)

const maxChangelogBytes = 2 << 20

type changelogResponse struct {
	Found     bool      `json:"found"`
	Content   string    `json:"content,omitempty"`
	Path      string    `json:"path,omitempty"`
	UpdatedAt time.Time `json:"updated_at,omitempty"`
}

func (s *Server) changelogCandidates() []string {
	seen := make(map[string]struct{})
	out := make([]string, 0, 6)
	add := func(candidate string) {
		if candidate == "" {
			return
		}
		abs, err := filepath.Abs(candidate)
		if err != nil {
			abs = candidate
		}
		if _, ok := seen[abs]; ok {
			return
		}
		seen[abs] = struct{}{}
		out = append(out, abs)
	}
	if s.cfg != nil {
		cfgDir := filepath.Dir(s.cfg.Path())
		add(filepath.Join(filepath.Dir(cfgDir), "update.md"))
		add(filepath.Join(cfgDir, "update.md"))
	}
	if exe, err := os.Executable(); err == nil {
		exeDir := filepath.Dir(exe)
		add(filepath.Join(exeDir, "update.md"))
		add(filepath.Join(filepath.Dir(exeDir), "update.md"))
	}
	if wd, err := os.Getwd(); err == nil {
		add(filepath.Join(wd, "update.md"))
		add(filepath.Join(filepath.Dir(wd), "update.md"))
	}
	return out
}

func (s *Server) handleSystemChangelog(w http.ResponseWriter, _ *http.Request) {
	for _, path := range s.changelogCandidates() {
		info, err := os.Stat(path)
		if err != nil || info.IsDir() {
			continue
		}
		data, err := os.ReadFile(path)
		if err != nil {
			continue
		}
		if len(data) > maxChangelogBytes {
			data = data[:maxChangelogBytes]
		}
		writeJSON(w, http.StatusOK, changelogResponse{
			Found:     true,
			Content:   string(data),
			Path:      path,
			UpdatedAt: info.ModTime(),
		})
		return
	}
	writeJSON(w, http.StatusOK, changelogResponse{Found: false})
}
