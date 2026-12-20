package player

import (
	"context"
	"testing"

	"minihomemusic/internal/model"
)

func TestSpeakerResumeAfterStopRestartsWithPlayURL(t *testing.T) {
	ctx := context.Background()
	speaker := &fakeSpeaker{}
	p := New(speaker)
	track := model.Track{
		ID: "t1", Title: "Title t1", StreamURL: "/api/stream/local?id=t1", Duration: 120,
	}
	if _, err := p.Play(ctx, PlayRequest{
		Track: &track, Target: TargetSpeaker, DeviceDID: "did1", BaseURL: "http://host:8090",
	}); err != nil {
		t.Fatalf("Play: %v", err)
	}
	if _, err := p.Stop(ctx); err != nil {
		t.Fatalf("Stop: %v", err)
	}
	playsBefore := speaker.count("PlayURL")
	resumesBefore := speaker.count("Resume")
	state, err := p.Resume(ctx)
	if err != nil || !state.Playing {
		t.Fatalf("Resume after stop = %+v, %v", state, err)
	}
	if speaker.count("PlayURL") != playsBefore+1 {
		t.Fatalf("expected PlayURL restart after stop, plays=%d", speaker.count("PlayURL"))
	}
	if speaker.count("Resume") != resumesBefore {
		t.Fatalf("unexpected speaker Resume call after stop")
	}
	if state.Position > 0.2 {
		t.Fatalf("position after restart = %v", state.Position)
	}
}

func TestSpeakerResumeAfterPauseUsesResume(t *testing.T) {
	ctx := context.Background()
	speaker := &fakeSpeaker{}
	p := New(speaker)
	track := model.Track{
		ID: "t1", Title: "Title t1", StreamURL: "/api/stream/local?id=t1", Duration: 120,
	}
	if _, err := p.Play(ctx, PlayRequest{
		Track: &track, Target: TargetSpeaker, DeviceDID: "did1", BaseURL: "http://host:8090",
	}); err != nil {
		t.Fatalf("Play: %v", err)
	}
	if _, err := p.Pause(ctx); err != nil {
		t.Fatalf("Pause: %v", err)
	}
	playsBefore := speaker.count("PlayURL")
	state, err := p.Resume(ctx)
	if err != nil || !state.Playing {
		t.Fatalf("Resume after pause = %+v, %v", state, err)
	}
	if speaker.count("Resume") != 1 {
		t.Fatalf("Resume calls = %d, want 1", speaker.count("Resume"))
	}
	if speaker.count("PlayURL") != playsBefore {
		t.Fatalf("unexpected PlayURL after pause Resume")
	}
}
