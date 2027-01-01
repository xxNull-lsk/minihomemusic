package runtime

import (
	"path/filepath"
	"testing"

	"minihomemusic/internal/config"
)

func TestMusicBaseAcrossUpdates(t *testing.T) {
	cwd := t.TempDir()
	t.Chdir(cwd)
	for _, mode := range []string{"local", "fallback", "cli"} {
		t.Run(mode, func(t *testing.T) {
			path := filepath.Join(t.TempDir(), "setting.json")
			data := t.TempDir()
			base := data
			switch mode {
			case "fallback":
				data, base = "", filepath.Dir(path)
			case "cli":
				base = cwd
			}
			cfg, err := LoadConfig(path, mode != "cli", data)
			if err != nil {
				t.Fatal(err)
			}
			check := func(name string) {
				t.Helper()
				if got, want := cfg.MusicDir(), filepath.Join(base, name); got != want {
					t.Fatalf("music dir = %q, want %q", got, want)
				}
			}
			check("music")
			cfg.Override(func(c *config.Config) { c.MusicPath = "tmp" })
			check("tmp")
			_, err = cfg.Update(func(c *config.Config) error {
				c.MusicPath = " ./next "
				return nil
			})
			if err != nil {
				t.Fatal(err)
			}
			check("next")
			cfg, err = LoadConfig(path, mode != "cli", data)
			if err != nil {
				t.Fatal(err)
			}
			check("next")
			if mode == "cli" && cfg.Get().MusicPath != "./next" {
				t.Fatal("CLI should preserve relative settings")
			}
		})
	}
}
