package player

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"math/rand/v2"
	"strings"
	"sync"
	"time"

	"minihomemusic/internal/model"
)

const (
	TargetBrowser = "browser"
	TargetSpeaker = "speaker"

	ModeSequence  = "sequence"
	ModeRepeatAll = "repeat_all"
	ModeRepeatOne = "repeat_one"
	ModeShuffle   = "shuffle"

	maxQueueLength = 5000
)

// Speaker is the subset of the Xiaomi client needed for playback control.
type Speaker interface {
	PlayURL(ctx context.Context, did, streamURL string) error
	Stop(ctx context.Context, did string) error
	Pause(ctx context.Context, did string) error
	Resume(ctx context.Context, did string) error
	SetVolume(ctx context.Context, did string, volume int) error
}

// fadeSpeaker is an optional extension for speakers that can fade device
// volume while switching tracks. Speakers without it fall back to PlayURL.
type fadeSpeaker interface {
	PlayURLFade(ctx context.Context, did, streamURL string, fade bool) error
}

// State is broadcast to clients through /api/player and SSE.
type State struct {
	Target        string        `json:"target"`
	DeviceDID     string        `json:"device_did,omitempty"`
	Playing       bool          `json:"playing"`
	Track         *model.Track  `json:"track"`
	Queue         []model.Track `json:"queue"`
	Index         int           `json:"index"`
	Mode          string        `json:"mode"`
	Volume        int           `json:"volume"`
	Position      float64       `json:"position"`
	Duration      float64       `json:"duration"`
	PlayToken     int64         `json:"play_token"`
	QueueRevision int64         `json:"queue_revision"`
	UpdatedAt     time.Time     `json:"updated_at"`

	omitQueue bool
}

// WithoutQueue returns a copy of the state that omits the queue from JSON.
// Clients that requested compact updates keep their existing queue and merge it
// with this state. This keeps control responses and SSE events small when a
// queue holds hundreds or thousands of tracks.
func (s State) WithoutQueue() State {
	s.Queue = nil
	s.omitQueue = true
	return s
}

func (s State) MarshalJSON() ([]byte, error) {
	if !s.omitQueue {
		type alias State
		return json.Marshal(alias(s))
	}
	return json.Marshal(struct {
		Target        string       `json:"target"`
		DeviceDID     string       `json:"device_did,omitempty"`
		Playing       bool         `json:"playing"`
		Track         *model.Track `json:"track"`
		Index         int          `json:"index"`
		Mode          string       `json:"mode"`
		Volume        int          `json:"volume"`
		Position      float64      `json:"position"`
		Duration      float64      `json:"duration"`
		PlayToken     int64        `json:"play_token"`
		QueueRevision int64        `json:"queue_revision"`
		UpdatedAt     time.Time    `json:"updated_at"`
	}{
		Target:        s.Target,
		DeviceDID:     s.DeviceDID,
		Playing:       s.Playing,
		Track:         s.Track,
		Index:         s.Index,
		Mode:          s.Mode,
		Volume:        s.Volume,
		Position:      s.Position,
		Duration:      s.Duration,
		PlayToken:     s.PlayToken,
		QueueRevision: s.QueueRevision,
		UpdatedAt:     s.UpdatedAt,
	})
}

// PlayRequest starts playback of a track or a queue position.
type PlayRequest struct {
	Track     *model.Track  `json:"track,omitempty"`
	Queue     []model.Track `json:"queue,omitempty"`
	Index     *int          `json:"index,omitempty"`
	Target    string        `json:"target,omitempty"`
	DeviceDID string        `json:"device_did,omitempty"`
	BaseURL   string        `json:"-"`
}

// Player owns playback state for both the browser <audio> element and Xiaomi
// speakers. Browser playback is driven by state updates on the client, while
// speaker playback is pushed over MiNA and advanced with a duration timer.
type Player struct {
	mu    sync.RWMutex
	opMu  sync.Mutex
	state State

	posBase    float64
	resumedAt  time.Time
	stopped    bool
	generation uint64
	timer      *time.Timer
	timerCtx   context.Context
	cancelAuto context.CancelFunc
	baseURL    string

	speaker           Speaker
	onUpdate          func(State)
	decorateStreamURL func(string) string
}

func New(speaker Speaker) *Player {
	timerCtx, cancelAuto := context.WithCancel(context.Background())
	p := &Player{
		speaker:    speaker,
		timerCtx:   timerCtx,
		cancelAuto: cancelAuto,
		state: State{
			Target:    TargetBrowser,
			Mode:      ModeSequence,
			Volume:    70,
			Queue:     []model.Track{},
			UpdatedAt: time.Now(),
		},
	}
	return p
}

func (p *Player) SetOnUpdate(fn func(State)) {
	p.mu.Lock()
	p.onUpdate = fn
	p.mu.Unlock()
}

// SetStreamURLDecorator optionally transforms absolute stream URLs before they
// are pushed to a speaker (for example to append a signed access token).
func (p *Player) SetStreamURLDecorator(fn func(string) string) {
	p.mu.Lock()
	p.decorateStreamURL = fn
	p.mu.Unlock()
}

// SetSpeaker swaps the speaker output port while keeping player state.
func (p *Player) SetSpeaker(sp Speaker) {
	p.mu.Lock()
	p.speaker = sp
	p.mu.Unlock()
}

func (p *Player) SetBaseURL(base string) {
	if base != "" {
		p.mu.Lock()
		p.baseURL = strings.TrimRight(base, "/")
		p.mu.Unlock()
	}
}

// ConfigureDefault sets the initial output target/device before playback starts.
func (p *Player) ConfigureDefault(target, deviceDID string) {
	if !validTarget(target) {
		return
	}
	changed := false
	p.mu.Lock()
	if p.state.Track == nil && !p.state.Playing {
		if p.state.Target != target {
			p.state.Target = target
			changed = true
		}
		if did := strings.TrimSpace(deviceDID); did != "" && p.state.DeviceDID != did {
			p.state.DeviceDID = did
			changed = true
		}
		if changed {
			p.state.UpdatedAt = time.Now()
		}
	}
	p.mu.Unlock()
	if changed {
		p.broadcast()
	}
}

// SetDefaultDevice updates the default speaker while no track is loaded.
func (p *Player) SetDefaultDevice(deviceDID string) {
	deviceDID = strings.TrimSpace(deviceDID)
	if deviceDID == "" {
		return
	}
	p.mu.Lock()
	if p.state.Track == nil && !p.state.Playing {
		p.state.DeviceDID = deviceDID
		p.state.UpdatedAt = time.Now()
	}
	p.mu.Unlock()
}

func validTarget(target string) bool {
	return target == TargetBrowser || target == TargetSpeaker
}

func validMode(mode string) bool {
	switch mode {
	case ModeSequence, ModeRepeatAll, ModeRepeatOne, ModeShuffle:
		return true
	}
	return false
}

func (p *Player) currentPositionLocked() float64 {
	pos := p.posBase
	if p.state.Playing && !p.resumedAt.IsZero() {
		pos += time.Since(p.resumedAt).Seconds()
	}
	if pos < 0 {
		pos = 0
	}
	if p.state.Duration > 0 && pos > p.state.Duration {
		pos = p.state.Duration
	}
	return pos
}

func (p *Player) snapshotLocked() State {
	s := p.state
	if s.Queue == nil {
		s.Queue = []model.Track{}
	} else {
		queue := make([]model.Track, len(p.state.Queue))
		copy(queue, p.state.Queue)
		s.Queue = queue
	}
	if p.state.Track != nil {
		track := *p.state.Track
		s.Track = &track
	}
	s.Position = p.currentPositionLocked()
	return s
}

// State returns a consistent snapshot of the player.
func (p *Player) State() State {
	p.mu.RLock()
	defer p.mu.RUnlock()
	return p.snapshotLocked()
}

func (p *Player) broadcast() {
	p.mu.RLock()
	cb := p.onUpdate
	snapshot := p.snapshotLocked()
	p.mu.RUnlock()
	if cb != nil {
		cb(snapshot)
	}
}

// Close permanently disables auto-advance, including callbacks already in flight.
// Do not wait on opMu: a speaker request may be waiting for cancellation.
func (p *Player) Close() {
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.timerCtx.Err() != nil {
		return
	}
	p.generation++
	p.cancelAuto()
	p.stopTimerLocked()
}

func (p *Player) stopTimerLocked() {
	if p.timer != nil {
		p.timer.Stop()
		p.timer = nil
	}
}

func (p *Player) scheduleNextLocked(gen uint64) {
	p.stopTimerLocked()
	if p.timerCtx.Err() != nil || p.state.Target != TargetSpeaker || !p.state.Playing || p.state.Duration <= 0 {
		return
	}
	remaining := p.state.Duration - p.currentPositionLocked()
	if remaining < 0.2 {
		remaining = 0.2
	}
	p.timer = time.AfterFunc(time.Duration(remaining*float64(time.Second)), func() {
		p.handleTimer(gen)
	})
}

func (p *Player) handleTimer(gen uint64) {
	p.opMu.Lock()
	defer p.opMu.Unlock()
	p.mu.RLock()
	active := p.timerCtx.Err() == nil && p.generation == gen && p.state.Playing && p.state.Target == TargetSpeaker
	p.mu.RUnlock()
	if !active {
		return
	}
	ctx, cancel := context.WithTimeout(p.timerCtx, 16*time.Second)
	defer cancel()
	_, _ = p.advance(ctx, 1, true)
}

func absoluteStreamURL(baseURL string, track model.Track) (string, error) {
	stream := strings.TrimSpace(track.StreamURL)
	if stream == "" {
		return "", errors.New("歌曲缺少播放地址")
	}
	if strings.HasPrefix(stream, "http://") || strings.HasPrefix(stream, "https://") {
		return stream, nil
	}
	if baseURL == "" {
		return "", errors.New("请先在系统设置中填写主机地址（音箱可访问的局域网地址）")
	}
	return strings.TrimRight(baseURL, "/") + stream, nil
}

func (p *Player) speakerStreamURL(baseURL string, track model.Track) (string, error) {
	resolved, err := absoluteStreamURL(baseURL, track)
	if err != nil {
		return "", err
	}
	if p.decorateStreamURL != nil {
		return p.decorateStreamURL(resolved), nil
	}
	return resolved, nil
}

func normalizeQueue(queue []model.Track) []model.Track {
	out := make([]model.Track, 0, len(queue))
	for _, track := range queue {
		if strings.TrimSpace(track.ID) == "" || strings.TrimSpace(track.StreamURL) == "" {
			continue
		}
		out = append(out, track)
	}
	if len(out) > maxQueueLength {
		out = out[:maxQueueLength]
	}
	return out
}

func (p *Player) playSpeakerURL(ctx context.Context, did, streamURL string, fade bool) error {
	if fade {
		if fs, ok := p.speaker.(fadeSpeaker); ok {
			return fs.PlayURLFade(ctx, did, streamURL, true)
		}
	}
	return p.speaker.PlayURL(ctx, did, streamURL)
}

// Play starts a track/queue on the chosen output.
func (p *Player) Play(ctx context.Context, req PlayRequest) (State, error) {
	p.opMu.Lock()
	defer p.opMu.Unlock()

	p.mu.Lock()
	target := req.Target
	if target == "" {
		target = p.state.Target
	}
	if !validTarget(target) {
		p.mu.Unlock()
		return p.State(), fmt.Errorf("未知播放目标 %q", target)
	}
	did := strings.TrimSpace(req.DeviceDID)
	if did == "" {
		did = p.state.DeviceDID
	}
	if target == TargetSpeaker {
		if did == "" {
			p.mu.Unlock()
			return p.State(), errors.New("请先选择小爱音箱")
		}
		if p.speaker == nil {
			p.mu.Unlock()
			return p.State(), errors.New("小爱音箱控制不可用")
		}
	}

	queue := normalizeQueue(req.Queue)
	if len(queue) == 0 && req.Track != nil {
		queue = normalizeQueue([]model.Track{*req.Track})
	}
	if len(queue) == 0 {
		p.mu.Unlock()
		return p.State(), errors.New("缺少要播放的歌曲")
	}
	index := 0
	if req.Index != nil && *req.Index >= 0 && *req.Index < len(queue) {
		index = *req.Index
	} else if req.Track != nil {
		for i := range queue {
			if queue[i].ID == req.Track.ID {
				index = i
				break
			}
		}
	}
	if req.Track != nil {
		queue[index] = *req.Track
	}
	track := queue[index]
	base := p.baseURL
	if req.BaseURL != "" {
		base = strings.TrimRight(req.BaseURL, "/")
	}
	streamURL := ""
	var urlErr error
	if target == TargetSpeaker {
		streamURL, urlErr = p.speakerStreamURL(base, track)
		if urlErr != nil {
			p.mu.Unlock()
			return p.State(), urlErr
		}
	}

	p.generation++
	gen := p.generation
	p.stopTimerLocked()
	oldTarget, oldDID := p.state.Target, p.state.DeviceDID
	wasPlaying := p.state.Playing
	p.baseURL = base
	p.stopped = false
	p.state.Target = target
	p.state.DeviceDID = did
	p.state.Playing = true
	p.state.Queue = queue
	p.state.QueueRevision++
	p.state.Index = index
	p.state.Track = &track
	p.state.Duration = track.Duration
	p.state.PlayToken++
	p.state.UpdatedAt = time.Now()
	p.posBase = 0
	p.resumedAt = time.Now()
	p.mu.Unlock()

	if target == TargetBrowser && oldTarget == TargetSpeaker && p.speaker != nil && oldDID != "" {
		_ = p.speaker.Stop(ctx, oldDID)
	}
	if target == TargetSpeaker {
		if oldTarget == TargetSpeaker && oldDID != "" && oldDID != did && len(oldDID) > 0 {
			_ = p.speaker.Stop(ctx, oldDID)
		}
		fade := oldTarget == TargetSpeaker && oldDID == did && wasPlaying
		if err := p.playSpeakerURL(ctx, did, streamURL, fade); err != nil {
			return p.failCurrent(gen, fmt.Errorf("小爱音箱播放失败: %w", err))
		}
	}
	p.mu.Lock()
	if p.generation == gen {
		p.scheduleNextLocked(gen)
	}
	p.mu.Unlock()
	p.broadcast()
	return p.State(), nil
}

func (p *Player) failCurrent(gen uint64, err error) (State, error) {
	p.mu.Lock()
	if p.generation == gen {
		p.state.Playing = false
		p.stopped = true
		p.resumedAt = time.Time{}
		p.state.UpdatedAt = time.Now()
		p.stopTimerLocked()
	}
	p.mu.Unlock()
	p.broadcast()
	return p.State(), err
}

// Pause pauses the current track.
func (p *Player) Pause(ctx context.Context) (State, error) {
	p.opMu.Lock()
	defer p.opMu.Unlock()

	p.mu.RLock()
	if !p.state.Playing || p.state.Track == nil {
		s := p.snapshotLocked()
		p.mu.RUnlock()
		return s, nil
	}
	target, did := p.state.Target, p.state.DeviceDID
	p.mu.RUnlock()

	if target == TargetSpeaker && p.speaker != nil && did != "" {
		if err := p.speaker.Pause(ctx, did); err != nil {
			return p.State(), fmt.Errorf("暂停小爱音箱失败: %w", err)
		}
	}

	p.mu.Lock()
	pos := p.currentPositionLocked()
	p.posBase = pos
	p.resumedAt = time.Time{}
	p.stopped = false
	p.state.Playing = false
	p.state.UpdatedAt = time.Now()
	p.generation++
	p.stopTimerLocked()
	p.mu.Unlock()
	p.broadcast()
	return p.State(), nil
}

// Resume resumes a paused track.
func (p *Player) Resume(ctx context.Context) (State, error) {
	p.opMu.Lock()
	defer p.opMu.Unlock()

	p.mu.RLock()
	if p.state.Playing || p.state.Track == nil {
		s := p.snapshotLocked()
		p.mu.RUnlock()
		return s, nil
	}
	target, did := p.state.Target, p.state.DeviceDID
	base := p.baseURL
	track := *p.state.Track
	wasStopped := p.stopped
	p.mu.RUnlock()
	streamURL := ""
	var urlErr error
	if target == TargetSpeaker {
		streamURL, urlErr = p.speakerStreamURL(base, track)
	}
	if urlErr != nil {
		return p.State(), urlErr
	}

	if target == TargetSpeaker && p.speaker != nil && did != "" {
		if streamURL == "" {
			return p.State(), errors.New("歌曲缺少播放地址")
		}
		if wasStopped {
			// Stopped playback resets the logical position to 0; start the
			// speaker track again from the beginning instead of resuming an
			// internal paused position.
			if playErr := p.speaker.PlayURL(ctx, did, streamURL); playErr != nil {
				return p.State(), fmt.Errorf("恢复小爱音箱播放失败: %w", playErr)
			}
			p.mu.Lock()
			p.posBase = 0
			p.mu.Unlock()
		} else if err := p.speaker.Resume(ctx, did); err != nil {
			// Fall back to re-pushing the URL; the speaker continues from start.
			if playErr := p.speaker.PlayURL(ctx, did, streamURL); playErr != nil {
				return p.State(), fmt.Errorf("恢复小爱音箱播放失败: %w", playErr)
			}
			p.mu.Lock()
			p.posBase = 0
			p.mu.Unlock()
		}
	}

	p.mu.Lock()
	p.generation++
	gen := p.generation
	p.stopped = false
	p.state.Playing = true
	p.state.UpdatedAt = time.Now()
	p.resumedAt = time.Now()
	if p.state.Duration > 0 && p.posBase >= p.state.Duration {
		p.posBase = 0
	}
	p.scheduleNextLocked(gen)
	p.mu.Unlock()
	p.broadcast()
	return p.State(), nil
}

// Stop halts playback. The queue is kept so Play can resume or the user can
// pick another track.
func (p *Player) Stop(ctx context.Context) (State, error) {
	p.opMu.Lock()
	defer p.opMu.Unlock()

	p.mu.Lock()
	target, did := p.state.Target, p.state.DeviceDID
	p.stopped = true
	p.state.Playing = false
	p.state.UpdatedAt = time.Now()
	p.posBase = 0
	p.resumedAt = time.Time{}
	p.generation++
	p.stopTimerLocked()
	p.mu.Unlock()

	var err error
	if target == TargetSpeaker && p.speaker != nil && did != "" {
		err = p.speaker.Stop(ctx, did)
	}
	p.broadcast()
	if err != nil {
		return p.State(), fmt.Errorf("停止小爱音箱失败: %w", err)
	}
	return p.State(), nil
}

// Next advances the queue. auto is true when the current track ended.
func (p *Player) Next(ctx context.Context, auto bool) (State, error) {
	p.opMu.Lock()
	defer p.opMu.Unlock()
	return p.advance(ctx, 1, auto)
}

// Previous goes back one track (or restarts the current track after 3s).
func (p *Player) Previous(ctx context.Context) (State, error) {
	p.opMu.Lock()
	defer p.opMu.Unlock()

	p.mu.Lock()
	if len(p.state.Queue) == 0 {
		s := p.snapshotLocked()
		p.mu.Unlock()
		return s, nil
	}
	if p.currentPositionLocked() > 3 && p.state.Track != nil {
		p.mu.Unlock()
		return p.restartCurrentLockedOp(ctx)
	}
	p.mu.Unlock()
	return p.advance(ctx, -1, false)
}

func (p *Player) restartCurrentLockedOp(ctx context.Context) (State, error) {
	p.mu.Lock()
	if p.state.Track == nil {
		s := p.snapshotLocked()
		p.mu.Unlock()
		return s, nil
	}
	target, did := p.state.Target, p.state.DeviceDID
	wasPlaying := p.state.Playing
	track := *p.state.Track
	p.generation++
	gen := p.generation
	p.stopTimerLocked()
	p.state.Playing = true
	p.state.PlayToken++
	p.stopped = false
	p.state.UpdatedAt = time.Now()
	p.posBase = 0
	p.resumedAt = time.Now()
	base := p.baseURL
	p.mu.Unlock()
	var urlErr error
	streamURL := ""
	if target == TargetSpeaker {
		streamURL, urlErr = p.speakerStreamURL(base, track)
	}
	if urlErr != nil {
		return p.failCurrent(gen, urlErr)
	}
	if target == TargetSpeaker && p.speaker != nil && did != "" {
		if err := p.playSpeakerURL(ctx, did, streamURL, wasPlaying); err != nil {
			return p.failCurrent(gen, fmt.Errorf("小爱音箱播放失败: %w", err))
		}
	}
	p.mu.Lock()
	if p.generation == gen {
		p.scheduleNextLocked(gen)
	}
	p.mu.Unlock()
	p.broadcast()
	return p.State(), nil
}

// advance moves through the queue in direction (+1 next, -1 prev) with the
// caller holding opMu.
func (p *Player) advance(ctx context.Context, direction int, auto bool) (State, error) {
	p.mu.Lock()
	if err := ctx.Err(); err != nil {
		p.mu.Unlock()
		return p.State(), err
	}
	queue := p.state.Queue
	if len(queue) == 0 {
		s := p.snapshotLocked()
		p.mu.Unlock()
		return s, nil
	}
	current := p.state.Index
	if current < 0 || current >= len(queue) {
		current = 0
	}
	mode := p.state.Mode
	nextIndex := current
	stop := false

	switch direction {
	case 1:
		if auto && mode == ModeRepeatOne {
			nextIndex = current
		} else if mode == ModeShuffle {
			if len(queue) == 1 {
				nextIndex = 0
			} else {
				nextIndex = rand.IntN(len(queue))
				if nextIndex == current {
					nextIndex = (nextIndex + 1) % len(queue)
				}
			}
		} else if current+1 < len(queue) {
			nextIndex = current + 1
		} else if mode == ModeRepeatAll || mode == ModeRepeatOne {
			nextIndex = 0
		} else {
			stop = true
		}
	case -1:
		if current-1 >= 0 {
			nextIndex = current - 1
		} else if mode == ModeRepeatAll || mode == ModeRepeatOne || mode == ModeShuffle {
			nextIndex = len(queue) - 1
		} else {
			nextIndex = 0
		}
	}

	if stop {
		p.state.Playing = false
		p.stopped = true
		p.state.UpdatedAt = time.Now()
		p.posBase = p.state.Duration
		p.resumedAt = time.Time{}
		p.generation++
		p.stopTimerLocked()
		p.mu.Unlock()
		p.broadcast()
		return p.State(), nil
	}

	track := queue[nextIndex]
	target, did := p.state.Target, p.state.DeviceDID
	wasPlaying := p.state.Playing
	p.generation++
	gen := p.generation
	p.stopTimerLocked()
	p.state.Index = nextIndex
	p.state.Track = &track
	p.state.Duration = track.Duration
	p.state.Playing = true
	p.stopped = false
	p.state.PlayToken++
	p.state.UpdatedAt = time.Now()
	p.posBase = 0
	p.resumedAt = time.Now()
	base := p.baseURL
	p.mu.Unlock()

	var urlErr error
	streamURL := ""
	if target == TargetSpeaker {
		streamURL, urlErr = p.speakerStreamURL(base, track)
	}
	if urlErr != nil {
		return p.failCurrent(gen, urlErr)
	}
	if target == TargetSpeaker && p.speaker != nil && did != "" {
		if err := p.playSpeakerURL(ctx, did, streamURL, wasPlaying); err != nil {
			return p.failCurrent(gen, fmt.Errorf("小爱音箱播放失败: %w", err))
		}
	}
	p.mu.Lock()
	if p.generation == gen {
		p.scheduleNextLocked(gen)
	}
	p.mu.Unlock()
	p.broadcast()
	return p.State(), nil
}

// SkipAuto is used by the browser when the audio element reaches its end.
func (p *Player) SkipAuto(ctx context.Context) (State, error) {
	return p.Next(ctx, true)
}

// SetMode changes sequence/repeat/shuffle behaviour.
func (p *Player) SetMode(mode string) (State, error) {
	if !validMode(mode) {
		return p.State(), fmt.Errorf("未知播放模式 %q", mode)
	}
	p.mu.Lock()
	p.state.Mode = mode
	p.state.UpdatedAt = time.Now()
	p.mu.Unlock()
	p.broadcast()
	return p.State(), nil
}

// SetVolume updates browser volume state and, for speaker output, the device
// volume.
func (p *Player) SetVolume(ctx context.Context, volume int) (State, error) {
	if volume < 0 {
		volume = 0
	}
	if volume > 100 {
		volume = 100
	}
	p.opMu.Lock()
	defer p.opMu.Unlock()
	p.mu.RLock()
	target, did := p.state.Target, p.state.DeviceDID
	p.mu.RUnlock()
	if target == TargetSpeaker && did != "" && p.speaker != nil {
		if err := p.speaker.SetVolume(ctx, did, volume); err != nil {
			return p.State(), fmt.Errorf("设置小爱音箱音量失败: %w", err)
		}
	}
	p.mu.Lock()
	p.state.Volume = volume
	p.state.UpdatedAt = time.Now()
	p.mu.Unlock()
	p.broadcast()
	return p.State(), nil
}

// SetTarget switches between browser and speaker output. Validation and URL
// construction happen before any state is mutated, so a failed switch leaves
// the player untouched.
func (p *Player) SetTarget(ctx context.Context, target, did, baseURL string) (State, error) {
	if !validTarget(target) {
		return p.State(), fmt.Errorf("未知播放目标 %q", target)
	}
	p.opMu.Lock()
	defer p.opMu.Unlock()

	p.mu.Lock()
	nextBase := p.baseURL
	if baseURL != "" {
		nextBase = strings.TrimRight(baseURL, "/")
	}
	if target == TargetSpeaker && strings.TrimSpace(did) == "" {
		did = p.state.DeviceDID
	}
	did = strings.TrimSpace(did)
	if target == TargetSpeaker && did == "" {
		p.mu.Unlock()
		return p.State(), errors.New("请先选择小爱音箱")
	}
	if target == TargetSpeaker && p.speaker == nil {
		p.mu.Unlock()
		return p.State(), errors.New("小爱音箱控制不可用")
	}
	if target == TargetSpeaker && nextBase == "" {
		p.mu.Unlock()
		return p.State(), errors.New("请先在系统设置中填写主机地址")
	}
	oldTarget, oldDID := p.state.Target, p.state.DeviceDID
	playing := p.state.Playing
	var track *model.Track
	if p.state.Track != nil {
		copyTrack := *p.state.Track
		track = &copyTrack
	}
	streamURL := ""
	if target == TargetSpeaker && playing && track != nil {
		resolved, err := p.speakerStreamURL(nextBase, *track)
		if err != nil {
			p.mu.Unlock()
			return p.failSwitch(err)
		}
		streamURL = resolved
	}
	p.baseURL = nextBase
	p.state.Target = target
	if did != "" {
		p.state.DeviceDID = did
	}
	p.state.UpdatedAt = time.Now()
	p.mu.Unlock()

	if oldTarget == TargetSpeaker && p.speaker != nil && oldDID != "" && (target != TargetSpeaker || oldDID != did) {
		_ = p.speaker.Stop(ctx, oldDID)
	}

	if !playing || track == nil {
		p.broadcast()
		return p.State(), nil
	}

	if target == TargetSpeaker {
		p.generation++
		gen := p.generation
		p.mu.Lock()
		p.stopped = false
		p.posBase = 0
		p.resumedAt = time.Now()
		p.stopTimerLocked()
		p.mu.Unlock()
		if err := p.speaker.PlayURL(ctx, did, streamURL); err != nil {
			return p.failSwitch(fmt.Errorf("小爱音箱播放失败: %w", err))
		}
		p.mu.Lock()
		if p.generation == gen {
			p.scheduleNextLocked(gen)
		}
		p.mu.Unlock()
		p.broadcast()
		return p.State(), nil
	}

	// Switching to the browser restarts the current track there.
	p.mu.Lock()
	p.generation++
	p.stopTimerLocked()
	p.state.Playing = true
	p.stopped = false
	p.state.PlayToken++
	p.posBase = 0
	p.resumedAt = time.Now()
	p.state.UpdatedAt = time.Now()
	p.mu.Unlock()
	p.broadcast()
	return p.State(), nil
}

func (p *Player) failSwitch(err error) (State, error) {
	p.mu.Lock()
	p.state.Playing = false
	p.stopped = true
	p.posBase = 0
	p.resumedAt = time.Time{}
	p.generation++
	p.stopTimerLocked()
	p.state.UpdatedAt = time.Now()
	p.mu.Unlock()
	p.broadcast()
	return p.State(), err
}

// SyncPosition updates the backend position for browser playback without
// broadcasting, so reloads and other clients see a useful progress value.
func (p *Player) SyncPosition(position float64) {
	if position < 0 {
		position = 0
	}
	p.mu.Lock()
	if p.state.Target == TargetBrowser {
		p.posBase = position
		p.resumedAt = time.Now()
	}
	p.mu.Unlock()
}

// Seek updates position; speaker seeking is intentionally rejected because the
// MiNA protocol does not expose reliable seeking.
func (p *Player) Seek(position float64) (State, error) {
	if position < 0 {
		position = 0
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.state.Target == TargetSpeaker {
		return p.snapshotLocked(), errors.New("小爱音箱不支持拖动进度")
	}
	if p.state.Duration > 0 && position > p.state.Duration {
		position = p.state.Duration
	}
	p.posBase = position
	if p.state.Playing {
		p.resumedAt = time.Now()
	}
	p.state.UpdatedAt = time.Now()
	return p.snapshotLocked(), nil
}

// RemoveFromQueue removes an item and keeps playback coherent.
func (p *Player) RemoveFromQueue(ctx context.Context, index int) (State, error) {
	p.opMu.Lock()
	defer p.opMu.Unlock()

	p.mu.Lock()
	if index < 0 || index >= len(p.state.Queue) {
		s := p.snapshotLocked()
		p.mu.Unlock()
		return s, errors.New("队列索引无效")
	}
	current := p.state.Index
	playing := p.state.Playing
	target, did := p.state.Target, p.state.DeviceDID
	p.state.Queue = append(p.state.Queue[:index], p.state.Queue[index+1:]...)
	p.state.QueueRevision++
	p.state.UpdatedAt = time.Now()
	if len(p.state.Queue) == 0 {
		p.state.Playing = false
		p.stopped = true
		p.state.Track = nil
		p.state.Index = 0
		p.state.Duration = 0
		p.state.PlayToken++
		p.posBase = 0
		p.resumedAt = time.Time{}
		p.generation++
		p.stopTimerLocked()
		p.mu.Unlock()
		if target == TargetSpeaker && p.speaker != nil && did != "" {
			_ = p.speaker.Stop(ctx, did)
		}
		p.broadcast()
		return p.State(), nil
	}
	if index < current {
		p.state.Index = current - 1
		p.mu.Unlock()
		p.broadcast()
		return p.State(), nil
	}
	if index > current {
		p.mu.Unlock()
		p.broadcast()
		return p.State(), nil
	}
	// Removed the current track: play the item that slid into its place.
	if current >= len(p.state.Queue) {
		current = len(p.state.Queue) - 1
	}
	track := p.state.Queue[current]
	p.state.Index = current
	p.state.Track = &track
	p.state.Duration = track.Duration
	p.state.Playing = playing
	if playing {
		p.stopped = false
	}
	p.state.PlayToken++
	p.generation++
	gen := p.generation
	p.stopTimerLocked()
	p.posBase = 0
	p.resumedAt = time.Now()
	base := p.baseURL
	p.mu.Unlock()
	var urlErr error
	streamURL := ""
	if playing && target == TargetSpeaker {
		streamURL, urlErr = p.speakerStreamURL(base, track)
	}
	if urlErr != nil {
		return p.failCurrent(gen, urlErr)
	}
	if playing && target == TargetSpeaker && p.speaker != nil && did != "" {
		if err := p.playSpeakerURL(ctx, did, streamURL, playing); err != nil {
			return p.failCurrent(gen, fmt.Errorf("小爱音箱播放失败: %w", err))
		}
	}
	if playing {
		p.mu.Lock()
		if p.generation == gen {
			p.scheduleNextLocked(gen)
		}
		p.mu.Unlock()
	}
	p.broadcast()
	return p.State(), nil
}

// ClearQueue stops playback and empties the queue.
func (p *Player) ClearQueue(ctx context.Context) State {
	p.opMu.Lock()
	defer p.opMu.Unlock()
	p.mu.Lock()
	target, did := p.state.Target, p.state.DeviceDID
	wasPlaying := p.state.Playing
	p.state.Queue = []model.Track{}
	p.state.QueueRevision++
	p.state.Track = nil
	p.state.Index = 0
	p.state.Playing = false
	p.stopped = true
	p.state.Duration = 0
	p.posBase = 0
	p.resumedAt = time.Time{}
	p.state.PlayToken++
	p.generation++
	p.state.UpdatedAt = time.Now()
	p.stopTimerLocked()
	p.mu.Unlock()
	if wasPlaying && target == TargetSpeaker && p.speaker != nil && did != "" {
		_ = p.speaker.Stop(ctx, did)
	}
	p.broadcast()
	return p.State()
}
