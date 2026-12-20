package player

import (
	"context"
	"sync"
	"testing"

	"minihomemusic/internal/model"
)

type fadePlayCall struct {
	DID  string
	URL  string
	Fade bool
}

type fadeSpeakerFake struct {
	*fakeSpeaker
	fadeMu    sync.Mutex
	fadeCalls []fadePlayCall
}

func newFadeSpeakerFake() *fadeSpeakerFake {
	return &fadeSpeakerFake{fakeSpeaker: &fakeSpeaker{}}
}

func (f *fadeSpeakerFake) PlayURLFade(_ context.Context, did, streamURL string, fade bool) error {
	f.record(speakerCall{Method: "PlayURLFade", DID: did, URL: streamURL})
	f.fadeMu.Lock()
	f.fadeCalls = append(f.fadeCalls, fadePlayCall{DID: did, URL: streamURL, Fade: fade})
	f.fadeMu.Unlock()
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.playErr
}

func (f *fadeSpeakerFake) lastFadeCall() (fadePlayCall, bool) {
	f.fadeMu.Lock()
	defer f.fadeMu.Unlock()
	if len(f.fadeCalls) == 0 {
		return fadePlayCall{}, false
	}
	return f.fadeCalls[len(f.fadeCalls)-1], true
}

func (f *fadeSpeakerFake) fadeCount() int {
	f.fadeMu.Lock()
	defer f.fadeMu.Unlock()
	return len(f.fadeCalls)
}

func TestSpeakerTrackSwitchUsesFadeOnlyWhenAlreadyPlaying(t *testing.T) {
	speaker := newFadeSpeakerFake()
	p := New(speaker)
	queue := []model.Track{testTrack("t1", 120), testTrack("t2", 120), testTrack("t3", 120)}

	if _, err := p.Play(context.Background(), PlayRequest{
		Queue: queue, Index: intPtr(0), Target: TargetSpeaker, DeviceDID: "did1", BaseURL: "http://host:8090",
	}); err != nil {
		t.Fatalf("Play: %v", err)
	}
	if speaker.fadeCount() != 0 || speaker.count("PlayURL") != 1 {
		t.Fatalf("first Play should call PlayURL without fade: plays=%d fades=%d", speaker.count("PlayURL"), speaker.fadeCount())
	}

	if _, err := p.Next(context.Background(), false); err != nil {
		t.Fatalf("Next: %v", err)
	}
	call, ok := speaker.lastFadeCall()
	if !ok || !call.Fade || call.DID != "did1" || call.URL != "http://host:8090/api/stream/local?id=t2" {
		t.Fatalf("Next fade call = %+v, %v", call, ok)
	}

	// Paused speaker: switching tracks starts fresh without a fade-out.
	if _, err := p.Pause(context.Background()); err != nil {
		t.Fatalf("Pause: %v", err)
	}
	beforeFades := speaker.fadeCount()
	beforePlays := speaker.count("PlayURL")
	if _, err := p.Next(context.Background(), false); err != nil {
		t.Fatalf("Next while paused: %v", err)
	}
	if speaker.fadeCount() != beforeFades || speaker.count("PlayURL") != beforePlays+1 {
		t.Fatalf("paused Next: fades=%d->%d plays=%d->%d", beforeFades, speaker.fadeCount(), beforePlays, speaker.count("PlayURL"))
	}

	// Restarting the current track after 3s while playing fades too.
	p.SyncPosition(10)
	if _, err := p.Previous(context.Background()); err != nil {
		t.Fatalf("Previous restart: %v", err)
	}
	if call, ok := speaker.lastFadeCall(); !ok || !call.Fade {
		t.Fatalf("restart fade call = %+v, %v", call, ok)
	}
}

func TestBrowserToSpeakerSwitchDoesNotFade(t *testing.T) {
	speaker := newFadeSpeakerFake()
	p := New(speaker)
	if _, err := p.Play(context.Background(), PlayRequest{
		Track: ptrTrack(testTrack("t1", 120)), Target: TargetBrowser, BaseURL: "http://host:8090",
	}); err != nil {
		t.Fatalf("Play browser: %v", err)
	}
	if _, err := p.SetTarget(context.Background(), TargetSpeaker, "did1", "http://host:8090"); err != nil {
		t.Fatalf("SetTarget: %v", err)
	}
	if speaker.fadeCount() != 0 || speaker.count("PlayURL") != 1 {
		t.Fatalf("browser->speaker: plays=%d fades=%d", speaker.count("PlayURL"), speaker.fadeCount())
	}
}

func TestRemoveCurrentSpeakerTrackFades(t *testing.T) {
	speaker := newFadeSpeakerFake()
	p := New(speaker)
	queue := []model.Track{testTrack("t1", 120), testTrack("t2", 120)}
	if _, err := p.Play(context.Background(), PlayRequest{
		Queue: queue, Index: intPtr(0), Target: TargetSpeaker, DeviceDID: "did1", BaseURL: "http://host:8090",
	}); err != nil {
		t.Fatalf("Play: %v", err)
	}
	if _, err := p.RemoveFromQueue(context.Background(), 0); err != nil {
		t.Fatalf("RemoveFromQueue: %v", err)
	}
	if call, ok := speaker.lastFadeCall(); !ok || !call.Fade || call.URL != "http://host:8090/api/stream/local?id=t2" {
		t.Fatalf("remove fade call = %+v, %v", call, ok)
	}
}

func TestSpeakerWithoutFadeSupportFallsBack(t *testing.T) {
	speaker := &fakeSpeaker{}
	p := New(speaker)
	queue := []model.Track{testTrack("t1", 120), testTrack("t2", 120)}
	if _, err := p.Play(context.Background(), PlayRequest{
		Queue: queue, Index: intPtr(0), Target: TargetSpeaker, DeviceDID: "did1", BaseURL: "http://host:8090",
	}); err != nil {
		t.Fatalf("Play: %v", err)
	}
	if _, err := p.Next(context.Background(), false); err != nil {
		t.Fatalf("Next: %v", err)
	}
	if speaker.count("PlayURL") != 2 {
		t.Fatalf("PlayURL count = %d, want 2", speaker.count("PlayURL"))
	}
}
