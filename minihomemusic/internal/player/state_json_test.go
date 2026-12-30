package player

import (
	"context"
	"encoding/json"
	"reflect"
	"testing"

	"minihomemusic/internal/model"
)

func TestStateWithoutQueueOmitsQueueOnly(t *testing.T) {
	state := State{
		Target:        TargetBrowser,
		Playing:       true,
		Track:         &model.Track{ID: "t1", Title: "Song"},
		Queue:         []model.Track{{ID: "t1", Title: "Song"}, {ID: "t2", Title: "Next"}},
		Index:         0,
		Mode:          ModeSequence,
		Volume:        70,
		Position:      1.5,
		Duration:      120,
		PlayToken:     3,
		QueueRevision: 4,
	}
	fullJSON, err := json.Marshal(state)
	if err != nil {
		t.Fatal(err)
	}
	var full map[string]any
	if err := json.Unmarshal(fullJSON, &full); err != nil {
		t.Fatal(err)
	}
	if _, ok := full["queue"]; !ok {
		t.Fatalf("full state should include queue: %s", fullJSON)
	}
	if full["queue_revision"] != float64(4) {
		t.Fatalf("queue_revision = %v", full["queue_revision"])
	}

	compactJSON, err := json.Marshal(state.WithoutQueue())
	if err != nil {
		t.Fatal(err)
	}
	var compact map[string]any
	if err := json.Unmarshal(compactJSON, &compact); err != nil {
		t.Fatal(err)
	}
	if _, ok := compact["queue"]; ok {
		t.Fatalf("compact state should omit queue: %s", compactJSON)
	}
	for key, want := range full {
		if key == "queue" {
			continue
		}
		if got := compact[key]; !reflect.DeepEqual(got, want) {
			t.Fatalf("compact field %q = %v, want %v", key, got, want)
		}
	}
	if len(compact) != len(full)-1 {
		t.Fatalf("compact fields = %v, full fields = %v", compact, full)
	}
}

func TestQueueRevisionTracksQueueChanges(t *testing.T) {
	p := New(nil)
	tracks := []model.Track{
		{ID: "t1", Title: "One", StreamURL: "/api/stream/local?id=t1"},
		{ID: "t2", Title: "Two", StreamURL: "/api/stream/local?id=t2"},
	}
	if _, err := p.Play(context.Background(), PlayRequest{Queue: tracks, Target: TargetBrowser}); err != nil {
		t.Fatal(err)
	}
	if p.State().QueueRevision != 1 {
		t.Fatalf("revision after Play = %d, want 1", p.State().QueueRevision)
	}
	if _, err := p.RemoveFromQueue(context.Background(), 0); err != nil {
		t.Fatal(err)
	}
	if p.State().QueueRevision != 2 {
		t.Fatalf("revision after RemoveFromQueue = %d, want 2", p.State().QueueRevision)
	}
	if s := p.ClearQueue(context.Background()); s.QueueRevision != 3 {
		t.Fatalf("revision after ClearQueue = %d, want 3", s.QueueRevision)
	}
}
