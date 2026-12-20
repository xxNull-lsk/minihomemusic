package player

import (
	"context"
	"errors"
	"math"
	"strings"
	"sync"
	"testing"
	"time"

	"minihomemusic/internal/model"
)

type speakerCall struct {
	Method string
	DID    string
	URL    string
	Volume int
}

type fakeSpeaker struct {
	mu        sync.Mutex
	calls     []speakerCall
	playErr   error
	stopErr   error
	pauseErr  error
	resumeErr error
	volErr    error
}

func (f *fakeSpeaker) record(c speakerCall) {
	f.mu.Lock()
	f.calls = append(f.calls, c)
	f.mu.Unlock()
}

func (f *fakeSpeaker) PlayURL(_ context.Context, did, streamURL string) error {
	f.record(speakerCall{Method: "PlayURL", DID: did, URL: streamURL})
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.playErr
}

func (f *fakeSpeaker) Stop(_ context.Context, did string) error {
	f.record(speakerCall{Method: "Stop", DID: did})
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.stopErr
}

func (f *fakeSpeaker) Pause(_ context.Context, did string) error {
	f.record(speakerCall{Method: "Pause", DID: did})
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.pauseErr
}

func (f *fakeSpeaker) Resume(_ context.Context, did string) error {
	f.record(speakerCall{Method: "Resume", DID: did})
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.resumeErr
}

func (f *fakeSpeaker) SetVolume(_ context.Context, did string, volume int) error {
	f.record(speakerCall{Method: "SetVolume", DID: did, Volume: volume})
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.volErr
}

func (f *fakeSpeaker) snapshot() []speakerCall {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]speakerCall(nil), f.calls...)
}

func (f *fakeSpeaker) count(method string) int {
	n := 0
	for _, call := range f.snapshot() {
		if call.Method == method {
			n++
		}
	}
	return n
}

func (f *fakeSpeaker) last(method string) (speakerCall, bool) {
	calls := f.snapshot()
	for i := len(calls) - 1; i >= 0; i-- {
		if calls[i].Method == method {
			return calls[i], true
		}
	}
	return speakerCall{}, false
}

func (f *fakeSpeaker) ops() []string {
	calls := f.snapshot()
	out := make([]string, len(calls))
	for i, call := range calls {
		out[i] = call.Method + ":" + call.DID
	}
	return out
}

func testTrack(id string, duration float64) model.Track {
	return model.Track{
		ID:        id,
		Type:      "local",
		Title:     "Title " + id,
		Artist:    "Artist",
		Duration:  duration,
		StreamURL: "/api/stream/local?id=" + id,
	}
}

func intPtr(v int) *int { return &v }

func TestNormalizeQueue(t *testing.T) {
	in := []model.Track{
		{ID: "", StreamURL: "/x"},
		{ID: "a", StreamURL: ""},
		{ID: "keep", StreamURL: "/y"},
	}
	out := normalizeQueue(in)
	if len(out) != 1 || out[0].ID != "keep" {
		t.Fatalf("normalizeQueue = %+v", out)
	}
	big := make([]model.Track, maxQueueLength+10)
	for i := range big {
		big[i] = model.Track{ID: "id", StreamURL: "/x"}
	}
	if got := normalizeQueue(big); len(got) != maxQueueLength {
		t.Fatalf("normalizeQueue max = %d, want %d", len(got), maxQueueLength)
	}
}

func TestPlayBrowserDefaultsAndValidation(t *testing.T) {
	p := New(nil)
	state := p.State()
	if state.Target != TargetBrowser || state.Mode != ModeSequence || state.Volume != 70 ||
		state.Playing || state.Track != nil || len(state.Queue) != 0 {
		t.Fatalf("unexpected default state: %+v", state)
	}

	var updates []State
	p.SetOnUpdate(func(s State) { updates = append(updates, s) })

	// Invalid target.
	if _, err := p.Play(context.Background(), PlayRequest{
		Track:  ptrTrack(testTrack("a", 10)),
		Target: "tv",
	}); err == nil {
		t.Fatal("expected invalid target error")
	}
	// Missing queue.
	if _, err := p.Play(context.Background(), PlayRequest{}); err == nil {
		t.Fatal("expected missing track error")
	}
	// All queue entries invalid.
	if _, err := p.Play(context.Background(), PlayRequest{
		Queue: []model.Track{{ID: "", StreamURL: ""}},
	}); err == nil {
		t.Fatal("expected empty normalized queue error")
	}

	t1 := testTrack("t1", 30)
	t2 := testTrack("t2", 40)
	t3 := testTrack("t3", 50)
	state, err := p.Play(context.Background(), PlayRequest{
		Queue: []model.Track{t1, t2, t3},
		Index: intPtr(1),
	})
	if err != nil {
		t.Fatalf("Play: %v", err)
	}
	if !state.Playing || state.Track == nil || state.Track.ID != "t2" || state.Index != 1 ||
		len(state.Queue) != 3 || state.Duration != 40 || state.PlayToken != 1 || state.Target != TargetBrowser {
		t.Fatalf("unexpected state after Play: %+v", state)
	}
	if len(updates) == 0 {
		t.Fatal("onUpdate was not called")
	}

	// Providing both queue and track selects the matching ID.
	state, err = p.Play(context.Background(), PlayRequest{
		Queue: []model.Track{t1, t2, t3},
		Track: ptrTrack(t3),
	})
	if err != nil || state.Track.ID != "t3" || state.Index != 2 {
		t.Fatalf("Play with matching track = %+v, %v", state, err)
	}

	// Out-of-range index falls back to the first item.
	state, err = p.Play(context.Background(), PlayRequest{
		Queue: []model.Track{t1, t2},
		Index: intPtr(99),
	})
	if err != nil || state.Track.ID != "t1" || state.Index != 0 {
		t.Fatalf("Play with invalid index = %+v, %v", state, err)
	}

	// A lone Track builds a one-item queue.
	state, err = p.Play(context.Background(), PlayRequest{Track: ptrTrack(t2)})
	if err != nil || state.Track.ID != "t2" || len(state.Queue) != 1 || state.PlayToken != 4 {
		t.Fatalf("Play lone track = %+v, %v", state, err)
	}

	// Snapshot isolation.
	snap := p.State()
	snap.Queue[0].Title = "mutated"
	snap.Track.Title = "mutated"
	again := p.State()
	if again.Queue[0].Title == "mutated" || again.Track.Title == "mutated" {
		t.Fatal("State exposed internal track/queue storage")
	}
}

func ptrTrack(t model.Track) *model.Track { return &t }

func TestBrowserTransportPauseResumeStopSeekModesVolume(t *testing.T) {
	p := New(nil)
	ctx := context.Background()

	// Pause/resume when idle are no-ops.
	if state, err := p.Pause(ctx); err != nil || state.Playing {
		t.Fatalf("idle Pause = %+v, %v", state, err)
	}
	if state, err := p.Resume(ctx); err != nil || state.Playing {
		t.Fatalf("idle Resume = %+v, %v", state, err)
	}

	t1 := testTrack("t1", 100)
	t2 := testTrack("t2", 80)
	if _, err := p.Play(ctx, PlayRequest{Queue: []model.Track{t1, t2}}); err != nil {
		t.Fatal(err)
	}
	if _, err := p.Seek(12.5); err != nil {
		t.Fatal(err)
	}
	if state := p.State(); math.Abs(state.Position-12.5) > 0.05 {
		t.Fatalf("position after seek = %v", state.Position)
	}
	state, err := p.Pause(ctx)
	if err != nil || state.Playing || state.Position < 12.5 {
		t.Fatalf("Pause = %+v, %v", state, err)
	}
	pausedPos := state.Position
	state, err = p.Resume(ctx)
	if err != nil || !state.Playing || state.Position < pausedPos-0.01 {
		t.Fatalf("Resume = %+v, %v", state, err)
	}

	// Seek clamps bounds.
	if state, err := p.Seek(-5); err != nil || state.Position > 0.05 {
		t.Fatalf("Seek(-5) = %+v, %v", state, err)
	}
	if state, err := p.Seek(999); err != nil || state.Position != 100 {
		t.Fatalf("Seek(999) = %+v, %v", state, err)
	}
	p.SyncPosition(33)
	if state := p.State(); math.Abs(state.Position-33) > 0.05 {
		t.Fatalf("SyncPosition position = %v", state.Position)
	}

	state, err = p.Stop(ctx)
	if err != nil || state.Playing || state.Position != 0 || state.Track == nil || len(state.Queue) != 2 {
		t.Fatalf("Stop = %+v, %v", state, err)
	}

	for _, mode := range []string{ModeSequence, ModeRepeatAll, ModeRepeatOne, ModeShuffle} {
		state, err := p.SetMode(mode)
		if err != nil || state.Mode != mode {
			t.Fatalf("SetMode(%s) = %+v, %v", mode, state, err)
		}
	}
	if _, err := p.SetMode("bogus"); err == nil {
		t.Fatal("expected invalid mode error")
	}
	if p.State().Mode != ModeShuffle {
		t.Fatal("invalid mode changed state")
	}

	state, err = p.SetVolume(ctx, 150)
	if err != nil || state.Volume != 100 {
		t.Fatalf("SetVolume(150) = %+v, %v", state, err)
	}
	state, err = p.SetVolume(ctx, -10)
	if err != nil || state.Volume != 0 {
		t.Fatalf("SetVolume(-10) = %+v, %v", state, err)
	}
	state, err = p.SetVolume(ctx, 42)
	if err != nil || state.Volume != 42 {
		t.Fatalf("SetVolume(42) = %+v, %v", state, err)
	}
}

func TestNextPreviousModes(t *testing.T) {
	ctx := context.Background()
	queue := []model.Track{testTrack("a", 100), testTrack("b", 100), testTrack("c", 100)}

	t.Run("sequence", func(t *testing.T) {
		p := New(nil)
		if _, err := p.Play(ctx, PlayRequest{Queue: queue}); err != nil {
			t.Fatal(err)
		}
		if s, err := p.Next(ctx, false); err != nil || s.Index != 1 || s.Track.ID != "b" {
			t.Fatalf("Next = %+v, %v", s, err)
		}
		if s, err := p.Next(ctx, false); err != nil || s.Index != 2 || s.Track.ID != "c" {
			t.Fatalf("Next2 = %+v, %v", s, err)
		}
		before := p.State().PlayToken
		if s, err := p.Next(ctx, false); err != nil || s.Playing || s.Index != 2 || s.PlayToken != before || s.Position != 100 {
			t.Fatalf("Next at end = %+v, %v", s, err)
		}
		// Previous restarts the current track because position > 3s.
		if s, err := p.Previous(ctx); err != nil || !s.Playing || s.Index != 2 || s.Position > 0.1 || s.PlayToken != before+1 {
			t.Fatalf("Previous restart = %+v, %v", s, err)
		}
		// With position reset, Previous moves back.
		if _, err := p.Seek(0); err != nil {
			t.Fatal(err)
		}
		if s, err := p.Previous(ctx); err != nil || s.Index != 1 || s.Track.ID != "b" {
			t.Fatalf("Previous = %+v, %v", s, err)
		}
		// At index 0 sequence stays on the first track.
		if _, err := p.Play(ctx, PlayRequest{Queue: queue, Index: intPtr(0)}); err != nil {
			t.Fatal(err)
		}
		if s, err := p.Previous(ctx); err != nil || s.Index != 0 || s.Track.ID != "a" {
			t.Fatalf("Previous at start = %+v, %v", s, err)
		}
	})

	t.Run("repeat all", func(t *testing.T) {
		p := New(nil)
		p.SetMode(ModeRepeatAll)
		if _, err := p.Play(ctx, PlayRequest{Queue: queue, Index: intPtr(2)}); err != nil {
			t.Fatal(err)
		}
		if s, err := p.Next(ctx, false); err != nil || s.Index != 0 || s.Track.ID != "a" {
			t.Fatalf("repeat_all Next wrap = %+v, %v", s, err)
		}
		if s, err := p.Previous(ctx); err != nil || s.Index != 2 || s.Track.ID != "c" {
			t.Fatalf("repeat_all Previous wrap = %+v, %v", s, err)
		}
	})

	t.Run("repeat one", func(t *testing.T) {
		p := New(nil)
		p.SetMode(ModeRepeatOne)
		if _, err := p.Play(ctx, PlayRequest{Queue: queue, Index: intPtr(0)}); err != nil {
			t.Fatal(err)
		}
		before := p.State().PlayToken
		if s, err := p.Next(ctx, true); err != nil || s.Index != 0 || s.Track.ID != "a" || s.PlayToken != before+1 || !s.Playing {
			t.Fatalf("repeat_one auto = %+v, %v", s, err)
		}
		if s, err := p.Next(ctx, false); err != nil || s.Index != 1 || s.Track.ID != "b" {
			t.Fatalf("repeat_one manual = %+v, %v", s, err)
		}
		if _, err := p.Play(ctx, PlayRequest{Queue: queue, Index: intPtr(2)}); err != nil {
			t.Fatal(err)
		}
		if s, err := p.Next(ctx, false); err != nil || s.Index != 0 {
			t.Fatalf("repeat_one manual wrap = %+v, %v", s, err)
		}
	})

	t.Run("shuffle", func(t *testing.T) {
		p := New(nil)
		p.SetMode(ModeShuffle)
		if _, err := p.Play(ctx, PlayRequest{Queue: queue, Index: intPtr(1)}); err != nil {
			t.Fatal(err)
		}
		for i := 0; i < 20; i++ {
			prev := p.State().Index
			s, err := p.Next(ctx, false)
			if err != nil || s.Index == prev || s.Index < 0 || s.Index >= len(queue) || !s.Playing {
				t.Fatalf("shuffle Next = %+v, %v (prev %d)", s, err, prev)
			}
		}
		// Single-item queue stays on the same index.
		if _, err := p.Play(ctx, PlayRequest{Queue: []model.Track{queue[0]}}); err != nil {
			t.Fatal(err)
		}
		if s, err := p.Next(ctx, false); err != nil || s.Index != 0 || s.Track.ID != "a" {
			t.Fatalf("shuffle single = %+v, %v", s, err)
		}
		// Previous wraps to last in shuffle mode.
		if _, err := p.Play(ctx, PlayRequest{Queue: queue, Index: intPtr(0)}); err != nil {
			t.Fatal(err)
		}
		if s, err := p.Previous(ctx); err != nil || s.Index != len(queue)-1 {
			t.Fatalf("shuffle Previous at start = %+v, %v", s, err)
		}
	})

	t.Run("empty queue", func(t *testing.T) {
		p := New(nil)
		if s, err := p.Next(ctx, false); err != nil || s.Playing {
			t.Fatalf("Next empty = %+v, %v", s, err)
		}
		if s, err := p.Previous(ctx); err != nil || s.Playing {
			t.Fatalf("Previous empty = %+v, %v", s, err)
		}
	})
}

func TestRemoveFromQueueAndClear(t *testing.T) {
	ctx := context.Background()
	tracks := []model.Track{
		testTrack("a", 10), testTrack("b", 20), testTrack("c", 30),
	}

	t.Run("remove before and after current", func(t *testing.T) {
		p := New(nil)
		if _, err := p.Play(ctx, PlayRequest{Queue: tracks, Index: intPtr(1)}); err != nil {
			t.Fatal(err)
		}
		state, err := p.RemoveFromQueue(ctx, 0)
		if err != nil || len(state.Queue) != 2 || state.Index != 0 || state.Track.ID != "b" || !state.Playing {
			t.Fatalf("remove before = %+v, %v", state, err)
		}
		state, err = p.RemoveFromQueue(ctx, 1)
		if err != nil || len(state.Queue) != 1 || state.Index != 0 || state.Track.ID != "b" {
			t.Fatalf("remove after = %+v, %v", state, err)
		}
		if _, err := p.RemoveFromQueue(ctx, 5); err == nil {
			t.Fatal("expected invalid index error")
		}
		if _, err := p.RemoveFromQueue(ctx, -1); err == nil {
			t.Fatal("expected negative index error")
		}
	})

	t.Run("remove current middle and last", func(t *testing.T) {
		p := New(nil)
		if _, err := p.Play(ctx, PlayRequest{Queue: tracks, Index: intPtr(1)}); err != nil {
			t.Fatal(err)
		}
		before := p.State().PlayToken
		state, err := p.RemoveFromQueue(ctx, 1)
		if err != nil || len(state.Queue) != 2 || state.Index != 1 || state.Track.ID != "c" ||
			state.PlayToken != before+1 || !state.Playing || state.Duration != 30 {
			t.Fatalf("remove current middle = %+v, %v", state, err)
		}

		p2 := New(nil)
		if _, err := p2.Play(ctx, PlayRequest{Queue: tracks, Index: intPtr(2)}); err != nil {
			t.Fatal(err)
		}
		state, err = p2.RemoveFromQueue(ctx, 2)
		if err != nil || len(state.Queue) != 2 || state.Index != 1 || state.Track.ID != "b" ||
			!state.Playing || state.Duration != 20 {
			t.Fatalf("remove current last = %+v, %v", state, err)
		}
	})

	t.Run("remove only item and clear", func(t *testing.T) {
		p := New(nil)
		if _, err := p.Play(ctx, PlayRequest{Queue: tracks[:1]}); err != nil {
			t.Fatal(err)
		}
		state, err := p.RemoveFromQueue(ctx, 0)
		if err != nil || len(state.Queue) != 0 || state.Track != nil || state.Playing || state.Index != 0 {
			t.Fatalf("remove only = %+v, %v", state, err)
		}

		if _, err := p.Play(ctx, PlayRequest{Queue: tracks, Index: intPtr(1)}); err != nil {
			t.Fatal(err)
		}
		beforeToken := p.State().PlayToken
		state = p.ClearQueue(ctx)
		if len(state.Queue) != 0 || state.Track != nil || state.Playing || state.Duration != 0 ||
			state.PlayToken != beforeToken+1 || state.Position != 0 {
			t.Fatalf("ClearQueue = %+v", state)
		}
	})
}

func TestSpeakerPlaybackPauseResumeNextAndErrors(t *testing.T) {
	ctx := context.Background()
	speaker := &fakeSpeaker{}
	p := New(speaker)
	p.SetBaseURL("http://192.168.1.5:8090/")
	t.Cleanup(func() { p.ClearQueue(ctx) })

	t1 := testTrack("t1", 100)
	t2 := testTrack("t2", 120)

	// Speaker validation errors.
	if _, err := p.Play(ctx, PlayRequest{Track: ptrTrack(t1), Target: TargetSpeaker}); err == nil ||
		!strings.Contains(err.Error(), "选择小爱音箱") {
		t.Fatalf("Play speaker without DID err = %v", err)
	}
	pNoBase := New(&fakeSpeaker{})
	if _, err := pNoBase.Play(ctx, PlayRequest{
		Track: ptrTrack(t1), Target: TargetSpeaker, DeviceDID: "did1",
	}); err == nil || !strings.Contains(err.Error(), "主机地址") {
		t.Fatalf("Play speaker without base URL err = %v", err)
	}
	pNoSpeaker := New(nil)
	if _, err := pNoSpeaker.Play(ctx, PlayRequest{
		Track: ptrTrack(t1), Target: TargetSpeaker, DeviceDID: "did1", BaseURL: "http://h/",
	}); err == nil || !strings.Contains(err.Error(), "控制不可用") {
		t.Fatalf("Play speaker without speaker err = %v", err)
	}

	// Relative URL is joined with the base URL.
	state, err := p.Play(ctx, PlayRequest{
		Queue:     []model.Track{t1, t2},
		Target:    TargetSpeaker,
		DeviceDID: "did1",
	})
	if err != nil {
		t.Fatalf("Play speaker: %v", err)
	}
	if !state.Playing || state.Target != TargetSpeaker || state.DeviceDID != "did1" || state.Track.ID != "t1" {
		t.Fatalf("unexpected speaker state: %+v", state)
	}
	call, ok := speaker.last("PlayURL")
	if !ok || call.DID != "did1" || call.URL != "http://192.168.1.5:8090/api/stream/local?id=t1" {
		t.Fatalf("PlayURL call = %+v, %v", call, ok)
	}

	// Pause calls the speaker and updates state.
	state, err = p.Pause(ctx)
	if err != nil || state.Playing {
		t.Fatalf("speaker Pause = %+v, %v", state, err)
	}
	if c, ok := speaker.last("Pause"); !ok || c.DID != "did1" {
		t.Fatalf("Pause call = %+v, %v", c, ok)
	}

	// Resume success uses Resume, not PlayURL.
	playCount := speaker.count("PlayURL")
	state, err = p.Resume(ctx)
	if err != nil || !state.Playing {
		t.Fatalf("speaker Resume = %+v, %v", state, err)
	}
	if c, ok := speaker.last("Resume"); !ok || c.DID != "did1" {
		t.Fatalf("Resume call = %+v, %v", c, ok)
	}
	if speaker.count("PlayURL") != playCount {
		t.Fatal("Resume unexpectedly re-pushed URL on success")
	}

	// Resume failure falls back to PlayURL and resets position.
	speaker.mu.Lock()
	speaker.resumeErr = errors.New("resume failed")
	speaker.mu.Unlock()
	if _, err := p.Pause(ctx); err != nil {
		t.Fatal(err)
	}
	state, err = p.Resume(ctx)
	if err != nil || !state.Playing {
		t.Fatalf("speaker Resume fallback = %+v, %v", state, err)
	}
	if speaker.count("PlayURL") != playCount+1 {
		t.Fatalf("expected fallback PlayURL, count=%d", speaker.count("PlayURL"))
	}
	if state.Position > 0.2 {
		t.Fatalf("fallback did not reset position: %v", state.Position)
	}

	// Both Resume and fallback PlayURL failing leaves state paused.
	if _, err := p.Pause(ctx); err != nil {
		t.Fatal(err)
	}
	speaker.mu.Lock()
	speaker.playErr = errors.New("play failed")
	speaker.mu.Unlock()
	if _, err := p.Resume(ctx); err == nil || !strings.Contains(err.Error(), "恢复小爱音箱播放失败") {
		t.Fatalf("Resume total failure err = %v", err)
	}
	if p.State().Playing {
		t.Fatal("failed Resume should leave state paused")
	}
	speaker.mu.Lock()
	speaker.playErr = nil
	speaker.resumeErr = nil
	speaker.mu.Unlock()
	if _, err := p.Resume(ctx); err != nil {
		t.Fatal(err)
	}

	// Next pushes the next URL to the active speaker.
	state, err = p.Next(ctx, false)
	if err != nil || state.Index != 1 || state.Track.ID != "t2" || !state.Playing {
		t.Fatalf("speaker Next = %+v, %v", state, err)
	}
	if c, ok := speaker.last("PlayURL"); !ok || c.URL != "http://192.168.1.5:8090/api/stream/local?id=t2" || c.DID != "did1" {
		t.Fatalf("Next PlayURL = %+v, %v", c, ok)
	}

	// Previous with position > 3 restarts the current track on the speaker.
	p.mu.Lock()
	p.posBase = 5
	p.resumedAt = time.Now()
	p.mu.Unlock()
	beforeToken := p.State().PlayToken
	state, err = p.Previous(ctx)
	if err != nil || state.Index != 1 || state.Track.ID != "t2" || state.PlayToken != beforeToken+1 || state.Position > 0.2 {
		t.Fatalf("speaker Previous restart = %+v, %v", state, err)
	}
	if c, ok := speaker.last("PlayURL"); !ok || !strings.HasSuffix(c.URL, "id=t2") {
		t.Fatalf("restart PlayURL = %+v, %v", c, ok)
	}

	// Pause failure leaves state playing and reports wrapped error.
	speaker.mu.Lock()
	speaker.pauseErr = errors.New("pause boom")
	speaker.mu.Unlock()
	if _, err := p.Pause(ctx); err == nil || !strings.Contains(err.Error(), "暂停小爱音箱失败") {
		t.Fatalf("Pause error = %v", err)
	}
	if !p.State().Playing {
		t.Fatal("failed speaker Pause changed playing state")
	}
	speaker.mu.Lock()
	speaker.pauseErr = nil
	speaker.mu.Unlock()

	// Stop error is returned but state is stopped.
	speaker.mu.Lock()
	speaker.stopErr = errors.New("stop boom")
	speaker.mu.Unlock()
	if _, err := p.Stop(ctx); err == nil || !strings.Contains(err.Error(), "停止小爱音箱失败") {
		t.Fatalf("Stop error = %v", err)
	}
	if p.State().Playing || p.State().Position != 0 {
		t.Fatalf("Stop failure state = %+v", p.State())
	}
	speaker.mu.Lock()
	speaker.stopErr = nil
	speaker.mu.Unlock()

	// PlayURL failure on Play fails the current state.
	speaker.mu.Lock()
	speaker.playErr = errors.New("cannot play")
	speaker.mu.Unlock()
	if _, err := p.Play(ctx, PlayRequest{
		Track: ptrTrack(t1), Target: TargetSpeaker, DeviceDID: "did1",
	}); err == nil || !strings.Contains(err.Error(), "小爱音箱播放失败") {
		t.Fatalf("Play failure err = %v", err)
	}
	if p.State().Playing {
		t.Fatal("failed Play should leave Playing false")
	}
}

func TestSpeakerURLSelectionAndTargetSwitching(t *testing.T) {
	ctx := context.Background()
	speaker := &fakeSpeaker{}
	p := New(speaker)
	t.Cleanup(func() { p.ClearQueue(ctx) })

	t1 := testTrack("t1", 100)
	t2 := testTrack("t2", 100)
	absolute := testTrack("abs", 100)
	absolute.StreamURL = "https://cdn.example.com/song.mp3"

	// Absolute track URLs are passed through unchanged.
	pAbs := New(&fakeSpeaker{})
	if _, err := pAbs.Play(ctx, PlayRequest{
		Track: ptrTrack(absolute), Target: TargetSpeaker, DeviceDID: "did0", BaseURL: "http://host:8090",
	}); err != nil {
		t.Fatalf("absolute URL Play: %v", err)
	}
	absCall := pAbs.speaker.(*fakeSpeaker)
	if c, ok := absCall.last("PlayURL"); !ok || c.URL != absolute.StreamURL {
		t.Fatalf("absolute PlayURL = %+v, %v", c, ok)
	}
	pAbs.ClearQueue(ctx)

	// Per-request BaseURL overrides the configured base.
	state, err := p.Play(ctx, PlayRequest{
		Track: ptrTrack(t1), Target: TargetSpeaker, DeviceDID: "did1", BaseURL: "http://10.0.0.9:8090///",
	})
	if err != nil || !state.Playing {
		t.Fatalf("Play with request base = %+v, %v", state, err)
	}
	if c, _ := speaker.last("PlayURL"); c.URL != "http://10.0.0.9:8090/api/stream/local?id=t1" {
		t.Fatalf("request base URL not normalised: %q", c.URL)
	}

	// Switching speaker DID while playing stops the old DID first.
	state, err = p.Play(ctx, PlayRequest{
		Track: ptrTrack(t1), Target: TargetSpeaker, DeviceDID: "did2",
	})
	if err != nil || state.DeviceDID != "did2" {
		t.Fatalf("Play did2 = %+v, %v", state, err)
	}
	ops := speaker.ops()
	foundStop := false
	for _, op := range ops {
		if op == "Stop:did1" {
			foundStop = true
		}
	}
	if !foundStop {
		t.Fatalf("expected Stop for old DID, ops=%v", ops)
	}
	if c, _ := speaker.last("PlayURL"); c.DID != "did2" {
		t.Fatalf("last PlayURL DID = %q", c.DID)
	}

	// Switching from speaker to browser stops the speaker.
	beforePlays := speaker.count("PlayURL")
	state, err = p.Play(ctx, PlayRequest{Queue: []model.Track{t1, t2}, Target: TargetBrowser})
	if err != nil || state.Target != TargetBrowser || !state.Playing {
		t.Fatalf("Play browser from speaker = %+v, %v", state, err)
	}
	if c, ok := speaker.last("Stop"); !ok || c.DID != "did2" {
		t.Fatalf("expected Stop did2, got %+v, %v", c, ok)
	}
	if speaker.count("PlayURL") != beforePlays {
		t.Fatal("browser play unexpectedly called PlayURL")
	}

	// SetTarget validation.
	if _, err := p.SetTarget(ctx, "tv", "", "http://host"); err == nil {
		t.Fatal("expected invalid target error")
	}
	pValidate := New(&fakeSpeaker{})
	if _, err := pValidate.SetTarget(ctx, TargetSpeaker, "", "http://host"); err == nil ||
		!strings.Contains(err.Error(), "选择小爱音箱") {
		t.Fatalf("SetTarget missing DID err = %v", err)
	}
	pValidateBase := New(&fakeSpeaker{})
	if _, err := pValidateBase.SetTarget(ctx, TargetSpeaker, "did9", ""); err == nil ||
		!strings.Contains(err.Error(), "主机地址") {
		t.Fatalf("SetTarget missing base URL err = %v", err)
	}
	pNoSpeaker := New(nil)
	if _, err := pNoSpeaker.SetTarget(ctx, TargetSpeaker, "did9", "http://host"); err == nil ||
		!strings.Contains(err.Error(), "控制不可用") {
		t.Fatalf("SetTarget nil speaker err = %v", err)
	}

	// SetTarget when paused simply changes target/did.
	pIdle := New(&fakeSpeaker{})
	idleSpeaker := pIdle.speaker.(*fakeSpeaker)
	state, err = pIdle.SetTarget(ctx, TargetSpeaker, "did1", "http://host:8090")
	if err != nil || state.Target != TargetSpeaker || state.DeviceDID != "did1" {
		t.Fatalf("idle SetTarget = %+v, %v", state, err)
	}
	if idleSpeaker.count("PlayURL") != 0 {
		t.Fatal("idle SetTarget should not play")
	}
	state, err = pIdle.SetTarget(ctx, TargetBrowser, "", "")
	if err != nil || state.Target != TargetBrowser {
		t.Fatalf("idle SetTarget browser = %+v, %v", state, err)
	}

	// Playing browser -> target speaker pushes the URL and resets position.
	p2 := New(&fakeSpeaker{})
	s2 := p2.speaker.(*fakeSpeaker)
	if _, err := p2.Play(ctx, PlayRequest{Queue: []model.Track{t1, t2}, Index: intPtr(1)}); err != nil {
		t.Fatal(err)
	}
	state, err = p2.SetTarget(ctx, TargetSpeaker, "did1", "http://host:8090/")
	if err != nil || state.Target != TargetSpeaker || state.DeviceDID != "did1" || !state.Playing || state.Position > 0.2 {
		t.Fatalf("SetTarget speaker = %+v, %v", state, err)
	}
	if c, ok := s2.last("PlayURL"); !ok || c.DID != "did1" || c.URL != "http://host:8090/api/stream/local?id=t2" {
		t.Fatalf("SetTarget PlayURL = %+v, %v", c, ok)
	}
	if s2.count("Stop") != 0 {
		t.Fatal("browser->speaker should not Stop")
	}

	// Same DID speaker switch does not stop, but re-pushes URL.
	state, err = p2.SetTarget(ctx, TargetSpeaker, "did1", "http://host:8090")
	if err != nil || state.Target != TargetSpeaker {
		t.Fatalf("same did SetTarget = %+v, %v", state, err)
	}
	if s2.count("PlayURL") != 2 || s2.count("Stop") != 0 {
		t.Fatalf("same did counts: play=%d stop=%d", s2.count("PlayURL"), s2.count("Stop"))
	}

	// Different DID stops the old device.
	state, err = p2.SetTarget(ctx, TargetSpeaker, "did2", "http://host:8090")
	if err != nil || state.DeviceDID != "did2" {
		t.Fatalf("did switch SetTarget = %+v, %v", state, err)
	}
	if c, ok := s2.last("Stop"); !ok || c.DID != "did1" {
		t.Fatalf("expected Stop did1, got %+v, %v", c, ok)
	}
	if c, _ := s2.last("PlayURL"); c.DID != "did2" {
		t.Fatalf("expected PlayURL did2, got %+v", c)
	}

	// Switching back to browser stops the speaker and bumps the play token.
	beforeToken := p2.State().PlayToken
	playsBefore := s2.count("PlayURL")
	state, err = p2.SetTarget(ctx, TargetBrowser, "", "")
	if err != nil || state.Target != TargetBrowser || !state.Playing || state.PlayToken != beforeToken+1 || state.Position > 0.2 {
		t.Fatalf("SetTarget browser = %+v, %v", state, err)
	}
	if c, ok := s2.last("Stop"); !ok || c.DID != "did2" {
		t.Fatalf("expected Stop did2, got %+v, %v", c, ok)
	}
	if s2.count("PlayURL") != playsBefore {
		t.Fatal("browser target called PlayURL")
	}

	// SetTarget failure when the track has no stream URL leaves playing false.
	p3 := New(&fakeSpeaker{})
	s3 := p3.speaker.(*fakeSpeaker)
	if _, err := p3.Play(ctx, PlayRequest{Track: ptrTrack(t1)}); err != nil {
		t.Fatal(err)
	}
	p3.mu.Lock()
	p3.state.Track.StreamURL = ""
	p3.mu.Unlock()
	if _, err := p3.SetTarget(ctx, TargetSpeaker, "did1", "http://host:8090"); err == nil {
		t.Fatal("expected SetTarget URL error")
	}
	if p3.State().Playing || s3.count("PlayURL") != 0 {
		t.Fatalf("failed SetTarget state = %+v calls=%v", p3.State(), s3.ops())
	}

	// PlayURL failure during SetTarget marks playback stopped.
	p4 := New(&fakeSpeaker{})
	s4 := p4.speaker.(*fakeSpeaker)
	s4.playErr = errors.New("device offline")
	if _, err := p4.Play(ctx, PlayRequest{Track: ptrTrack(t1)}); err != nil {
		t.Fatal(err)
	}
	if _, err := p4.SetTarget(ctx, TargetSpeaker, "did1", "http://host:8090"); err == nil ||
		!strings.Contains(err.Error(), "小爱音箱播放失败") {
		t.Fatalf("SetTarget speaker failure err = %v", err)
	}
	if p4.State().Playing {
		t.Fatal("failed SetTarget should stop playback")
	}
}

func TestSpeakerVolumeSyncAndQueueStop(t *testing.T) {
	ctx := context.Background()
	speaker := &fakeSpeaker{}
	p := New(speaker)
	t.Cleanup(func() { p.ClearQueue(ctx) })
	if _, err := p.Play(ctx, PlayRequest{
		Track: ptrTrack(testTrack("t1", 100)), Target: TargetSpeaker, DeviceDID: "did1", BaseURL: "http://host",
	}); err != nil {
		t.Fatal(err)
	}

	// SyncPosition is ignored for speaker output.
	p.SyncPosition(42)
	if state := p.State(); state.Position > 0.5 {
		t.Fatalf("speaker position changed by SyncPosition: %v", state.Position)
	}

	// Seek is rejected for speaker output.
	if _, err := p.Seek(10); err == nil || !strings.Contains(err.Error(), "不支持拖动进度") {
		t.Fatalf("speaker Seek err = %v", err)
	}

	// Volume clamps before calling the speaker.
	state, err := p.SetVolume(ctx, 150)
	if err != nil || state.Volume != 100 {
		t.Fatalf("speaker SetVolume(150) = %+v, %v", state, err)
	}
	if c, ok := speaker.last("SetVolume"); !ok || c.DID != "did1" || c.Volume != 100 {
		t.Fatalf("speaker SetVolume call = %+v, %v", c, ok)
	}
	state, err = p.SetVolume(ctx, -3)
	if err != nil || state.Volume != 0 {
		t.Fatalf("speaker SetVolume(-3) = %+v, %v", state, err)
	}

	// Volume failure does not update state.
	speaker.mu.Lock()
	speaker.volErr = errors.New("volume failed")
	speaker.mu.Unlock()
	if _, err := p.SetVolume(ctx, 33); err == nil || !strings.Contains(err.Error(), "设置小爱音箱音量失败") {
		t.Fatalf("speaker SetVolume error = %v", err)
	}
	if p.State().Volume != 0 {
		t.Fatalf("failed SetVolume updated volume: %+v", p.State())
	}
	speaker.mu.Lock()
	speaker.volErr = nil
	speaker.mu.Unlock()

	// Removing the only track stops the speaker.
	beforeStops := speaker.count("Stop")
	if _, err := p.RemoveFromQueue(ctx, 0); err != nil {
		t.Fatal(err)
	}
	if speaker.count("Stop") != beforeStops+1 {
		t.Fatalf("remove only track did not Stop speaker")
	}
	if c, ok := speaker.last("Stop"); !ok || c.DID != "did1" {
		t.Fatalf("Stop call = %+v, %v", c, ok)
	}

	// ClearQueue stops the speaker only when it was playing.
	if _, err := p.Play(ctx, PlayRequest{
		Queue:  []model.Track{testTrack("t1", 10), testTrack("t2", 10)},
		Target: TargetSpeaker, DeviceDID: "did1", BaseURL: "http://host",
	}); err != nil {
		t.Fatal(err)
	}
	stops := speaker.count("Stop")
	if _, err := p.Pause(ctx); err != nil {
		t.Fatal(err)
	}
	p.ClearQueue(ctx)
	if speaker.count("Stop") != stops {
		t.Fatal("ClearQueue stopped speaker while paused")
	}
	if _, err := p.Play(ctx, PlayRequest{
		Queue:  []model.Track{testTrack("t1", 10), testTrack("t2", 10)},
		Target: TargetSpeaker, DeviceDID: "did1", BaseURL: "http://host",
	}); err != nil {
		t.Fatal(err)
	}
	stops = speaker.count("Stop")
	p.ClearQueue(ctx)
	if speaker.count("Stop") != stops+1 {
		t.Fatal("ClearQueue did not stop playing speaker")
	}
}

func TestRemoveCurrentSpeakerAndPlaybackFailure(t *testing.T) {
	ctx := context.Background()
	speaker := &fakeSpeaker{}
	p := New(speaker)
	t.Cleanup(func() { p.ClearQueue(ctx) })
	tracks := []model.Track{testTrack("t1", 20), testTrack("t2", 30), testTrack("t3", 40)}
	if _, err := p.Play(ctx, PlayRequest{
		Queue: tracks, Index: intPtr(0), Target: TargetSpeaker, DeviceDID: "did1", BaseURL: "http://host:8090",
	}); err != nil {
		t.Fatal(err)
	}
	// Removing the current item pushes the replacement to the speaker.
	state, err := p.RemoveFromQueue(ctx, 0)
	if err != nil || state.Track.ID != "t2" || !state.Playing {
		t.Fatalf("remove current speaker = %+v, %v", state, err)
	}
	if c, ok := speaker.last("PlayURL"); !ok || c.URL != "http://host:8090/api/stream/local?id=t2" {
		t.Fatalf("replacement PlayURL = %+v, %v", c, ok)
	}

	// Failure pushing the replacement stops playback.
	speaker.mu.Lock()
	speaker.playErr = errors.New("offline")
	speaker.mu.Unlock()
	if _, err := p.RemoveFromQueue(ctx, 0); err == nil || !strings.Contains(err.Error(), "小爱音箱播放失败") {
		t.Fatalf("remove current failure err = %v", err)
	}
	if p.State().Playing {
		t.Fatal("failed replacement should stop playback")
	}
}

func TestSpeakerTimerAdvancesAutomatically(t *testing.T) {
	ctx := context.Background()
	speaker := &fakeSpeaker{}
	p := New(speaker)
	t.Cleanup(func() { p.ClearQueue(ctx) })
	t1 := testTrack("t1", 0.01)
	t2 := testTrack("t2", 0.01)
	if _, err := p.Play(ctx, PlayRequest{
		Queue: []model.Track{t1, t2}, Target: TargetSpeaker, DeviceDID: "did1", BaseURL: "http://host",
	}); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		if speaker.count("PlayURL") >= 2 {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	if speaker.count("PlayURL") < 2 {
		t.Fatalf("timer did not advance playback: calls=%v", speaker.ops())
	}
	state := p.State()
	if state.Index != 1 || state.Track == nil || state.Track.ID != "t2" || !state.Playing {
		t.Fatalf("state after timer = %+v", state)
	}
	if c, ok := speaker.last("PlayURL"); !ok || !strings.HasSuffix(c.URL, "id=t2") {
		t.Fatalf("timer PlayURL = %+v, %v", c, ok)
	}
}
