// Package xiaomiadapter adapts the concrete Xiaomi/MiNA client to the
// vendor-neutral ports in internal/speaker.
package xiaomiadapter

import (
	"context"
	"errors"
	"log/slog"

	"minihomemusic/internal/model"
	"minihomemusic/internal/speaker"
	"minihomemusic/internal/xiaomi"
)

// Adapter implements speaker.DeviceService and speaker.SpeakerController on
// top of *xiaomi.Client. Concrete Xiaomi types and errors never leave this
// package.
type Adapter struct {
	client *xiaomi.Client
}

var (
	_ speaker.DeviceService     = (*Adapter)(nil)
	_ speaker.SpeakerController = (*Adapter)(nil)
	_ speaker.FadeSpeaker       = (*Adapter)(nil)
)

// New wraps an existing Xiaomi client.
func New(client *xiaomi.Client) *Adapter {
	return &Adapter{client: client}
}

// NewClient creates a configured Xiaomi client and returns the adapter, so
// callers outside this package do not import the concrete implementation.
func NewClient(tokenPath string, logger *slog.Logger) *Adapter {
	client := xiaomi.New(tokenPath)
	client.SetLogger(logger)
	return New(client)
}

// portError preserves the original error message while matching a neutral
// port sentinel with errors.Is.
type portError struct {
	cause    error
	sentinel error
}

func (e *portError) Error() string { return e.cause.Error() }

func (e *portError) Unwrap() []error { return []error{e.cause, e.sentinel} }

func mapError(err error) error {
	if err == nil {
		return nil
	}
	switch {
	case errors.Is(err, xiaomi.ErrNotConfigured):
		return &portError{cause: err, sentinel: speaker.ErrNotConfigured}
	case errors.Is(err, xiaomi.ErrNeedVerify):
		return &portError{cause: err, sentinel: speaker.ErrNeedVerify}
	default:
		return err
	}
}

func convertQRStart(in xiaomi.QRStart) speaker.QRStart {
	return speaker.QRStart{ID: in.ID, QRURL: in.QRURL, ExpiresIn: in.ExpiresIn}
}

func convertQRStatus(in xiaomi.QRStatus) speaker.QRStatus {
	return speaker.QRStatus{Status: in.Status, Message: in.Message}
}

func convertConversation(in []xiaomi.ConversationRecord) []speaker.ConversationRecord {
	out := make([]speaker.ConversationRecord, len(in))
	for i, record := range in {
		converted := speaker.ConversationRecord{
			Time:   record.Time,
			Query:  record.Query,
			Answer: record.Answer,
		}
		if len(record.Answers) > 0 {
			converted.Answers = make([]speaker.ConversationAnswer, len(record.Answers))
			for j, answer := range record.Answers {
				converted.Answers[j].TTS.Text = answer.TTS.Text
			}
		}
		out[i] = converted
	}
	return out
}

func (a *Adapter) Configured() bool { return a.client.Configured() }

func (a *Adapter) Devices() []model.Device { return a.client.Devices() }

func (a *Adapter) RefreshDevices(ctx context.Context) ([]model.Device, error) {
	devices, err := a.client.RefreshDevices(ctx)
	return devices, mapError(err)
}

func (a *Adapter) SetCredentials(account, password, cookie string) {
	a.client.SetCredentials(account, password, cookie)
}

func (a *Adapter) SetFadeEnabled(enabled bool) {
	a.client.SetFadeEnabled(enabled)
}

func (a *Adapter) StartQRLogin(ctx context.Context) (speaker.QRStart, error) {
	result, err := a.client.StartQRLogin(ctx)
	if err != nil {
		return speaker.QRStart{}, mapError(err)
	}
	return convertQRStart(result), nil
}

func (a *Adapter) QRStatus(id string) (speaker.QRStatus, error) {
	status, err := a.client.QRStatus(id)
	if err != nil {
		return speaker.QRStatus{}, mapError(err)
	}
	return convertQRStatus(status), nil
}

func (a *Adapter) TTS(ctx context.Context, did, text string) error {
	return mapError(a.client.TTS(ctx, did, text))
}

func (a *Adapter) TTSInterruptsNativeReply(hardware string) bool {
	return xiaomi.TTSInterruptsNativeReply(hardware)
}

func (a *Adapter) PauseNativeVoice(ctx context.Context, did string) (bool, error) {
	supported, err := a.client.PauseNativeVoice(ctx, did)
	return supported, mapError(err)
}

func (a *Adapter) NativeVoicePauseSupported(hardware string) bool {
	return xiaomi.NativeVoicePauseSupported(hardware)
}

func (a *Adapter) WarmupTTS(ctx context.Context, did string) error {
	return mapError(a.client.WarmupTTS(ctx, did))
}

func (a *Adapter) StopNativeVoice(ctx context.Context, did string, allowMedia bool) (bool, error) {
	stopped, err := a.client.StopNativeVoice(ctx, did, allowMedia)
	return stopped, mapError(err)
}

func (a *Adapter) PlayerStatus(ctx context.Context, did string) (map[string]any, error) {
	status, err := a.client.PlayerStatus(ctx, did)
	return status, mapError(err)
}

func (a *Adapter) LatestConversation(ctx context.Context, deviceID, hardware string) ([]speaker.ConversationRecord, error) {
	records, err := a.client.LatestConversation(ctx, deviceID, hardware)
	if err != nil {
		return nil, mapError(err)
	}
	return convertConversation(records), nil
}

func (a *Adapter) PlayURL(ctx context.Context, did, streamURL string) error {
	return mapError(a.client.PlayURL(ctx, did, streamURL))
}

func (a *Adapter) PlayURLFade(ctx context.Context, did, streamURL string, fade bool) error {
	return mapError(a.client.PlayURLFade(ctx, did, streamURL, fade))
}

func (a *Adapter) Stop(ctx context.Context, did string) error {
	return mapError(a.client.Stop(ctx, did))
}

func (a *Adapter) Pause(ctx context.Context, did string) error {
	return mapError(a.client.Pause(ctx, did))
}

func (a *Adapter) Resume(ctx context.Context, did string) error {
	return mapError(a.client.Resume(ctx, did))
}

func (a *Adapter) SetVolume(ctx context.Context, did string, volume int) error {
	return mapError(a.client.SetVolume(ctx, did, volume))
}
