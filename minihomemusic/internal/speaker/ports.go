// Package speaker defines the domain ports between application services and
// physical speaker/device integrations. It contains no vendor-specific protocol
// details so services can be tested with fakes and backends can be replaced.
package speaker

import (
	"context"
	"errors"

	"minihomemusic/internal/model"
)

var (
	// ErrNotConfigured means no verified account/cookie session exists.
	ErrNotConfigured = errors.New("尚未配置小米账号或登录 Cookie")
	// ErrNeedVerify means login is blocked by a secondary verification gate.
	ErrNeedVerify = errors.New("小米账号登录需要安全验证，请使用米家 App 扫码登录或 Cookie 登录")
)

// QRStart is a neutral QR login session descriptor returned by DeviceService.
type QRStart struct {
	ID        string `json:"id"`
	QRURL     string `json:"qr_url"`
	ExpiresIn int    `json:"expires_in"`
}

// QRStatus is the state of a QR login session.
type QRStatus struct {
	Status  string `json:"status"`
	Message string `json:"message,omitempty"`
}

// ConversationTTS contains the spoken reply attached to a conversation answer.
type ConversationTTS struct {
	Text string `json:"text"`
}

// ConversationAnswer is one answer returned by the speaker cloud.
type ConversationAnswer struct {
	TTS ConversationTTS `json:"tts"`
}

// ConversationRecord is one utterance/answer pair from the speaker conversation
// history.
type ConversationRecord struct {
	Time    int64                `json:"time"`
	Query   string               `json:"query"`
	Answer  string               `json:"answer,omitempty"`
	Answers []ConversationAnswer `json:"answers,omitempty"`
}

// DeviceService is the port for speaker discovery, account/session setup,
// status, TTS, and voice conversation polling. Application services depend on
// this interface rather than a concrete vendor client.
type DeviceService interface {
	Configured() bool
	Devices() []model.Device
	RefreshDevices(ctx context.Context) ([]model.Device, error)
	SetCredentials(account, password, cookie string)
	SetFadeEnabled(enabled bool)
	StartQRLogin(ctx context.Context) (QRStart, error)
	QRStatus(id string) (QRStatus, error)
	TTS(ctx context.Context, did, text string) error
	// TTSInterruptsNativeReply reports whether a TTS request itself replaces
	// or interrupts the speaker's own assistant reply (for example MIoT
	// play-text on OH2/OH2P), so callers can speak feedback without waiting to
	// stop a native reply first.
	TTSInterruptsNativeReply(hardware string) bool
	// PauseNativeVoice silently pauses the speaker's current native assistant
	// output when the device exposes a MIoT play-control pause action. It
	// reports whether the device supports that action.
	PauseNativeVoice(ctx context.Context, did string) (bool, error)
	// NativeVoicePauseSupported reports whether the hardware has a MIoT
	// play-control pause action that can silently stop a native reply.
	NativeVoicePauseSupported(hardware string) bool
	// WarmupTTS prepares the TTS/native-interrupt channel (tokens and network
	// connections) so the first spoken command does not pay connection setup
	// latency while a native reply is starting.
	WarmupTTS(ctx context.Context, did string) error
	// StopNativeVoice stops a native XiaoAi voice reply that is currently
	// playing and reports whether one was found and stopped. When allowMedia
	// is true, implementations may fall back to stopping mediaplayer playback
	// on firmware that does not support mibrain stop_tts.
	StopNativeVoice(ctx context.Context, did string, allowMedia bool) (bool, error)
	PlayerStatus(ctx context.Context, did string) (map[string]any, error)
	LatestConversation(ctx context.Context, deviceID, hardware string) ([]ConversationRecord, error)
}

// SpeakerController is the port for playback control on a physical speaker.
type SpeakerController interface {
	PlayURL(ctx context.Context, did, streamURL string) error
	Stop(ctx context.Context, did string) error
	Pause(ctx context.Context, did string) error
	Resume(ctx context.Context, did string) error
	SetVolume(ctx context.Context, did string, volume int) error
}

// FadeSpeaker is an optional extension for speakers that support fading volume
// while switching tracks.
type FadeSpeaker interface {
	PlayURLFade(ctx context.Context, did, streamURL string, fade bool) error
}
