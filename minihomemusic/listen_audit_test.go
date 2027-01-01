package main

import (
	"net"
	"os"
	"path/filepath"
	"strconv"
	"testing"

	"minihomemusic/internal/auditlog"
)

func TestCLIListenFailurePersistsAudit(t *testing.T) {
	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	port := ln.Addr().(*net.TCPAddr).Port
	dir := t.TempDir()
	path := filepath.Join(dir, "setting.json")
	t.Setenv("MINIHOMEMUSIC_RESTARTED", "")
	original := os.Args
	defer func() { os.Args = original }()
	os.Args = []string{original[0], "-config", path, "-listen", "127.0.0.1", "-port", strconv.Itoa(port)}
	if code := run(); code != 1 {
		t.Fatalf("exit code = %d", code)
	}
	store, err := auditlog.NewStore(filepath.Join(dir, "logs", "audit.jsonl"), 5000)
	if err != nil {
		t.Fatal(err)
	}
	entries := store.Export(auditlog.Filter{})
	if len(entries) != 1 {
		t.Fatalf("expected one startup failure, got %d", len(entries))
	}
	e := entries[0]
	if e.Type != auditlog.TypeSystem || e.Action != "startup" || e.Status != auditlog.StatusFailure ||
		e.Meta["addr"] != ln.Addr().String() || e.Meta["bind"] != "127.0.0.1" || e.Meta["port"] != float64(port) ||
		e.Meta["config_path"] != path || e.Meta["version"] != version || e.Meta["error"] == nil || e.Meta["error"] == "" {
		t.Fatalf("unexpected startup audit: %+v", e)
	}
}
