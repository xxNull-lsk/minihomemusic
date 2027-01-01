package runtime

import (
	"bufio"
	"context"
	"io"
	"net/http"
	"net/http/cookiejar"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestShutdownCancelsActiveSSE(t *testing.T) {
	dir := t.TempDir()
	cfg, err := LoadConfig(filepath.Join(dir, "setting.json"), true, dir)
	if err != nil {
		t.Fatal(err)
	}
	rt, err := Start(t.Context(), cfg, Options{
		ListenAddr: "127.0.0.1:0", LocalMode: true, DisableUpdater: true,
	})
	if err != nil {
		t.Fatal(err)
	}
	defer rt.Close()
	jar, err := cookiejar.New(nil)
	if err != nil {
		t.Fatal(err)
	}
	client := &http.Client{Jar: jar, Timeout: 10 * time.Second}
	base := "http://" + rt.Addr
	setup, err := client.Post(base+"/api/auth/setup", "application/json",
		strings.NewReader(`{"username":"admin","password":"s3cure-pass!"}`))
	if err != nil {
		t.Fatal(err)
	}
	setup.Body.Close()
	if setup.StatusCode != http.StatusOK {
		t.Fatalf("setup: %s", setup.Status)
	}
	resp, err := client.Get(base + "/api/events")
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	reader := bufio.NewReader(resp.Body)
	if line, err := reader.ReadString('\n'); err != nil || line != "event: player\n" {
		t.Fatalf("expected active SSE, got %s %q: %v", resp.Status, line, err)
	}
	ctx, cancel := context.WithTimeout(t.Context(), 2*time.Second)
	defer cancel()
	if err := rt.Shutdown(ctx); err != nil {
		t.Fatalf("shutdown with active SSE: %v", err)
	}
	if _, err := io.Copy(io.Discard, reader); err != nil {
		t.Fatalf("SSE did not end cleanly: %v", err)
	}
	if err := rt.Wait(); err != nil {
		t.Fatal(err)
	}
}
