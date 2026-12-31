package plugins

import (
	"io"
	"log/slog"
	"os"
	"path/filepath"
	"testing"
)

func TestFlacMusicHiCnExamplePlugin(t *testing.T) {
	scriptBytes, err := os.ReadFile(filepath.Join("..", "..", "examples", "musicfree-plugins", "flac-music-hi-cn.js"))
	if err != nil {
		t.Fatalf("read flac.music.hi.cn example plugin: %v", err)
	}
	mgr, err := New(t.TempDir(), "", slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	info, err := mgr.InstallUpload("flac-music-hi-cn.js", scriptBytes)
	if err != nil {
		t.Fatalf("InstallUpload: %v", err)
	}
	if info.Name != "FLAC音乐下载" || info.Platform != "FLAC音乐下载" || info.Version != "1.0.0" {
		t.Fatalf("plugin info = %+v", info)
	}
	for _, method := range []string{"search", "getMediaSource", "getMusicInfo", "getLyric"} {
		if !containsString(info.Methods, method) {
			t.Fatalf("plugin methods = %v, missing %s", info.Methods, method)
		}
	}
	if len(info.SupportedSearchTypes) != 1 || info.SupportedSearchTypes[0] != "music" {
		t.Fatalf("supported search types = %v", info.SupportedSearchTypes)
	}
	if len(info.Variables) != 2 || info.Variables[0].Key != "source" || info.Variables[1].Key != "quality" {
		t.Fatalf("plugin variables = %+v", info.Variables)
	}
}
