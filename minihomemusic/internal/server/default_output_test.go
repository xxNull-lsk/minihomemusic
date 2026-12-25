package server

import (
	"testing"

	"minihomemusic/internal/player"
)

func TestDefaultOutputFollowsXiaomiBinding(t *testing.T) {
	env := newTestEnv(t)
	if got := env.srv.player.State().Target; got != player.TargetBrowser {
		t.Fatalf("unbound default target = %q, want %q", got, player.TargetBrowser)
	}

	fake := &fakeDeviceService{configured: true}
	env.srv.setDeviceService(fake)
	env.srv.syncDefaultOutputTarget()
	if got := env.srv.player.State().Target; got != player.TargetSpeaker {
		t.Fatalf("bound default target = %q, want %q", got, player.TargetSpeaker)
	}

	fake.configured = false
	env.srv.syncDefaultOutputTarget()
	if got := env.srv.player.State().Target; got != player.TargetBrowser {
		t.Fatalf("unbound target after clearing account = %q, want %q", got, player.TargetBrowser)
	}
}
