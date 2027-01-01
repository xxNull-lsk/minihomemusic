package player

import (
	"context"
	"testing"
	"time"

	"minihomemusic/internal/model"
)

func startTimedPlayer(t *testing.T, sp Speaker) *Player {
	t.Helper()
	p := New(sp)
	t.Cleanup(p.Close)
	_, err := p.Play(t.Context(), PlayRequest{
		Target: TargetSpeaker, DeviceDID: "speaker", BaseURL: "http://localhost",
		Queue: []model.Track{testTrack("a", 3600), testTrack("b", 3600)},
	})
	if err != nil {
		t.Fatal(err)
	}
	if p.timer == nil {
		t.Fatal("missing auto-advance timer")
	}
	return p
}

func TestPlayerCloseStopsTimer(t *testing.T) {
	sp := &fakeSpeaker{}
	p := startTimedPlayer(t, sp)
	timer, gen := p.timer, p.generation
	p.Close()
	p.Close()
	if timer.Stop() || p.timer != nil {
		t.Fatal("timer still active after close")
	}
	p.handleTimer(gen) // Callback dispatched before Close but waiting on opMu.
	if len(sp.snapshot()) != 1 || p.State().Index != 0 {
		t.Fatal("close or stale callback controlled the speaker")
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	p.scheduleNextLocked(p.generation)
	if p.timer != nil {
		t.Fatal("late operation rearmed a closed player")
	}
}

type blockingNextSpeaker struct {
	fakeSpeaker
	started chan struct{}
}

func (s *blockingNextSpeaker) PlayURL(ctx context.Context, did, url string) error {
	if s.count("PlayURL") == 0 {
		return s.fakeSpeaker.PlayURL(ctx, did, url)
	}
	close(s.started)
	<-ctx.Done()
	return ctx.Err()
}

func TestPlayerCloseCancelsRunningTimer(t *testing.T) {
	sp := &blockingNextSpeaker{started: make(chan struct{})}
	p := startTimedPlayer(t, sp)
	done := make(chan struct{})
	go func(gen uint64) {
		p.handleTimer(gen)
		close(done)
	}(p.generation)
	select {
	case <-sp.started:
	case <-time.After(2 * time.Second):
		t.Fatal("auto-advance did not start")
	}
	p.Close()
	select {
	case <-done:
	case <-time.After(2 * time.Second):
		t.Fatal("close did not cancel speaker request")
	}
}
