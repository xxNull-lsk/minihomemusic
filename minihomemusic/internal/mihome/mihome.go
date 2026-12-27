// Package mihome defines the neutral port used by voice plugins to inspect
// and control Mi Home (MIoT) devices through the signed-in Xiaomi account.
package mihome

import "context"

// Device is one device returned by the Xiaomi cloud device list.
type Device struct {
	DID      string `json:"did"`
	Name     string `json:"name"`
	Model    string `json:"model"`
	Online   bool   `json:"online"`
	LocalIP  string `json:"local_ip,omitempty"`
	MAC      string `json:"mac,omitempty"`
	HomeName string `json:"home_name,omitempty"`
	RoomName string `json:"room_name,omitempty"`
}

// Prop identifies one MIoT property (and an optional value to write).
type Prop struct {
	SIID  int `json:"siid"`
	PIID  int `json:"piid"`
	Value any `json:"value,omitempty"`
}

// PropResult is one MIoT property read/write result. Code 0 means success;
// non-zero per-property codes are returned to the plugin verbatim.
type PropResult struct {
	DID   string `json:"did,omitempty"`
	SIID  int    `json:"siid"`
	PIID  int    `json:"piid"`
	Code  int    `json:"code"`
	Value any    `json:"value,omitempty"`
}

// Service exposes Xiaomi cloud Mi Home operations to the voice plugin runtime.
type Service interface {
	ListDevices(ctx context.Context) ([]Device, error)
	Spec(ctx context.Context, model string) (map[string]any, error)
	GetProps(ctx context.Context, did string, props []Prop) ([]PropResult, error)
	SetProps(ctx context.Context, did string, props []Prop) ([]PropResult, error)
	Action(ctx context.Context, did string, siid, aiid int, args []any) error
}
