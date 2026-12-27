package xiaomiadapter

import (
	"context"

	"minihomemusic/internal/mihome"
	"minihomemusic/internal/xiaomi"
)

// MiHomeAdapter adapts the concrete Xiaomi client to the neutral mihome.Service
// port consumed by voice plugins.
type MiHomeAdapter struct {
	client *xiaomi.Client
}

var _ mihome.Service = (*MiHomeAdapter)(nil)

// MiHomeService returns a Mi Home adapter sharing this adapter's Xiaomi client
// (and therefore its persisted login session and proxy transport).
func (a *Adapter) MiHomeService() *MiHomeAdapter {
	return &MiHomeAdapter{client: a.client}
}

func (a *MiHomeAdapter) ListDevices(ctx context.Context) ([]mihome.Device, error) {
	devices, err := a.client.MiHomeDevices(ctx)
	if err != nil {
		return nil, mapError(err)
	}
	out := make([]mihome.Device, len(devices))
	for i, device := range devices {
		out[i] = mihome.Device{
			DID:      device.DID,
			Name:     device.Name,
			Model:    device.Model,
			Online:   device.Online,
			LocalIP:  device.LocalIP,
			MAC:      device.MAC,
			HomeName: device.HomeName,
			RoomName: device.RoomName,
		}
	}
	return out, nil
}

func (a *MiHomeAdapter) Spec(ctx context.Context, model string) (map[string]any, error) {
	spec, err := a.client.MiHomeSpec(ctx, model)
	if err != nil {
		return nil, mapError(err)
	}
	return spec, nil
}

func convertMiHomeProps(props []mihome.Prop) []xiaomi.MiHomeProp {
	out := make([]xiaomi.MiHomeProp, len(props))
	for i, prop := range props {
		out[i] = xiaomi.MiHomeProp{
			SIID:  prop.SIID,
			PIID:  prop.PIID,
			Value: prop.Value,
		}
	}
	return out
}

func convertMiHomePropResults(results []xiaomi.MiHomePropResult) []mihome.PropResult {
	out := make([]mihome.PropResult, len(results))
	for i, result := range results {
		out[i] = mihome.PropResult{
			DID:   result.DID,
			SIID:  result.SIID,
			PIID:  result.PIID,
			Code:  result.Code,
			Value: result.Value,
		}
	}
	return out
}

func (a *MiHomeAdapter) GetProps(ctx context.Context, did string, props []mihome.Prop) ([]mihome.PropResult, error) {
	results, err := a.client.MiHomeGetProps(ctx, did, convertMiHomeProps(props))
	if err != nil {
		return nil, mapError(err)
	}
	return convertMiHomePropResults(results), nil
}

func (a *MiHomeAdapter) SetProps(ctx context.Context, did string, props []mihome.Prop) ([]mihome.PropResult, error) {
	results, err := a.client.MiHomeSetProps(ctx, did, convertMiHomeProps(props))
	if err != nil {
		return nil, mapError(err)
	}
	return convertMiHomePropResults(results), nil
}

func (a *MiHomeAdapter) Action(ctx context.Context, did string, siid, aiid int, args []any) error {
	return mapError(a.client.MiHomeAction(ctx, did, siid, aiid, args))
}
