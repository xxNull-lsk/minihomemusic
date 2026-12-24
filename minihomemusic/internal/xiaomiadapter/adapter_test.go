package xiaomiadapter

import (
	"context"
	"errors"
	"strings"
	"testing"

	"minihomemusic/internal/speaker"
	"minihomemusic/internal/xiaomi"
)

func TestMapErrorPreservesMessageAndPortSentinel(t *testing.T) {
	client := xiaomi.New("")
	adapter := New(client)

	_, err := adapter.RefreshDevices(context.Background())
	if err == nil {
		t.Fatal("RefreshDevices without credentials should fail")
	}
	if !errors.Is(err, speaker.ErrNotConfigured) {
		t.Fatalf("error %v does not match speaker.ErrNotConfigured", err)
	}
	if !strings.Contains(err.Error(), "尚未配置") {
		t.Fatalf("error message changed: %q", err.Error())
	}
}
