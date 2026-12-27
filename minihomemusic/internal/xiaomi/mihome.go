package xiaomi

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"
)

// MiHomeDevice is a device returned by the Mi Home cloud device list.
type MiHomeDevice struct {
	DID      string `json:"did"`
	Name     string `json:"name"`
	Model    string `json:"model"`
	Online   bool   `json:"online"`
	LocalIP  string `json:"local_ip,omitempty"`
	MAC      string `json:"mac,omitempty"`
	HomeName string `json:"home_name,omitempty"`
	RoomName string `json:"room_name,omitempty"`
}

// MiHomeProp identifies a MIoT property (siid/piid) and optionally its value.
type MiHomeProp struct {
	SIID  int `json:"siid"`
	PIID  int `json:"piid"`
	Value any `json:"value,omitempty"`
}

// MiHomePropResult is the per-property outcome returned by MIoT prop get/set.
type MiHomePropResult struct {
	DID   string `json:"did,omitempty"`
	SIID  int    `json:"siid"`
	PIID  int    `json:"piid"`
	Code  int    `json:"code"`
	Value any    `json:"value,omitempty"`
}

const (
	miHomeDeviceChunkSize = 50
	miHomeSetChunkSize    = 20
	miotSpecCacheTTL      = 7 * 24 * time.Hour
	miotSpecUA            = "MiniHomeMusic/1.0"
)

var defaultMiotSpecBases = []string{"https://miot-spec.org", "https://spec.miot-spec.com"}

type miotModelCacheEntry struct {
	Type    string
	Expires time.Time
}

type miotSpecCacheEntry struct {
	Spec    map[string]any
	Expires time.Time
}

// MiHomeDevices lists devices bound to the signed-in Mi Home account.
func (c *Client) MiHomeDevices(ctx context.Context) ([]MiHomeDevice, error) {
	reqCtx, cancel := context.WithTimeout(ctx, 25*time.Second)
	defer cancel()
	raw, err := c.miioCall(reqCtx, "/home/device_list", map[string]any{
		"getVirtualModel":    true,
		"getHuamiDevices":    1,
		"get_split_device":   false,
		"support_smart_home": true,
	})
	if err != nil {
		return nil, fmt.Errorf("获取米家设备列表失败: %w", err)
	}
	trimmed := bytes.TrimSpace(raw)
	if len(trimmed) == 0 || bytes.Equal(trimmed, []byte("null")) {
		return []MiHomeDevice{}, nil
	}
	var resp struct {
		List []struct {
			DID      string `json:"did"`
			Name     string `json:"name"`
			Model    string `json:"model"`
			IsOnline any    `json:"isOnline"`
			LocalIP  string `json:"localip"`
			MAC      string `json:"mac"`
			HomeName string `json:"home_name"`
			RoomName string `json:"room_name"`
		} `json:"list"`
	}
	if err := json.Unmarshal(trimmed, &resp); err != nil {
		return nil, fmt.Errorf("解析米家设备列表失败: %w", err)
	}
	devices := make([]MiHomeDevice, 0, len(resp.List))
	index := make(map[string]int, len(resp.List))
	for _, item := range resp.List {
		did := strings.TrimSpace(item.DID)
		if did == "" {
			continue
		}
		name := strings.TrimSpace(item.Name)
		if name == "" {
			name = did
		}
		devices = append(devices, MiHomeDevice{
			DID:      did,
			Name:     name,
			Model:    strings.TrimSpace(item.Model),
			Online:   parseMiHomeOnline(item.IsOnline),
			LocalIP:  strings.TrimSpace(item.LocalIP),
			MAC:      strings.TrimSpace(item.MAC),
			HomeName: strings.TrimSpace(item.HomeName),
			RoomName: strings.TrimSpace(item.RoomName),
		})
		index[did] = len(devices) - 1
	}
	needsEnrich := false
	for _, device := range devices {
		if device.HomeName == "" || device.RoomName == "" {
			needsEnrich = true
			break
		}
	}
	if needsEnrich {
		c.enrichMiHomeRooms(reqCtx, devices, index)
	}
	return devices, nil
}

func parseMiHomeOnline(value any) bool {
	switch v := value.(type) {
	case bool:
		return v
	case float64:
		return v != 0
	case int:
		return v != 0
	case int64:
		return v != 0
	case json.Number:
		parsed, err := v.Float64()
		return err == nil && parsed != 0
	case string:
		switch strings.ToLower(strings.TrimSpace(v)) {
		case "true", "1", "yes", "on":
			return true
		default:
			return false
		}
	default:
		return false
	}
}

// enrichMiHomeRooms fills missing home/room names from the merged home list.
// Failures are ignored so the device list still works.
func (c *Client) enrichMiHomeRooms(ctx context.Context, devices []MiHomeDevice, index map[string]int) {
	roomCtx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	raw, err := c.miioCall(roomCtx, "/v2/homeroom/gethome_merged", map[string]any{
		"fg":              true,
		"fetch_share":     true,
		"fetch_share_dev": true,
		"fetch_cariot":    true,
		"limit":           300,
		"app_ver":         7,
		"plat_form":       0,
	})
	if err != nil {
		c.log().Debug("获取米家房间信息失败，跳过房间补齐", "error", shortText(safeErrorText(err)))
		return
	}
	trimmed := bytes.TrimSpace(raw)
	if len(trimmed) == 0 || bytes.Equal(trimmed, []byte("null")) {
		return
	}
	var resp struct {
		Devices map[string]struct {
			HomeName string `json:"home_name"`
			RoomName string `json:"room_name"`
		} `json:"devices"`
		HomeList []struct {
			Name     string `json:"name"`
			HomeName string `json:"home_name"`
			RoomList []struct {
				Name     string   `json:"name"`
				RoomName string   `json:"room_name"`
				DIDs     []string `json:"dids"`
			} `json:"roomlist"`
		} `json:"homelist"`
	}
	if err := json.Unmarshal(trimmed, &resp); err != nil {
		c.log().Debug("解析米家房间信息失败", "error", shortText(err.Error()))
		return
	}
	fill := func(did, home, room string) {
		idx, ok := index[strings.TrimSpace(did)]
		if !ok {
			return
		}
		home = strings.TrimSpace(home)
		room = strings.TrimSpace(room)
		if devices[idx].HomeName == "" && home != "" {
			devices[idx].HomeName = home
		}
		if devices[idx].RoomName == "" && room != "" {
			devices[idx].RoomName = room
		}
	}
	for did, info := range resp.Devices {
		fill(did, info.HomeName, info.RoomName)
	}
	for _, home := range resp.HomeList {
		homeName := firstNonEmpty(home.HomeName, home.Name)
		for _, room := range home.RoomList {
			roomName := firstNonEmpty(room.RoomName, room.Name)
			for _, did := range room.DIDs {
				fill(did, homeName, roomName)
			}
		}
	}
}

// MiHomeGetProps reads MIoT properties for a device, splitting requests into
// chunks of 50. Per-property non-zero codes are returned in the results.
func (c *Client) MiHomeGetProps(ctx context.Context, did string, props []MiHomeProp) ([]MiHomePropResult, error) {
	did = strings.TrimSpace(did)
	if did == "" {
		return nil, errors.New("设备 DID 不能为空")
	}
	if len(props) == 0 {
		return nil, errors.New("属性列表不能为空")
	}
	reqCtx, cancel := context.WithTimeout(ctx, 25*time.Second)
	defer cancel()
	results := make([]MiHomePropResult, 0, len(props))
	for start := 0; start < len(props); start += miHomeDeviceChunkSize {
		end := start + miHomeDeviceChunkSize
		if end > len(props) {
			end = len(props)
		}
		params := make([]map[string]any, 0, end-start)
		for _, prop := range props[start:end] {
			params = append(params, map[string]any{
				"did":  did,
				"siid": prop.SIID,
				"piid": prop.PIID,
			})
		}
		raw, err := c.miioCall(reqCtx, "/miotspec/prop/get", map[string]any{"params": params})
		if err != nil {
			return nil, fmt.Errorf("读取米家设备属性失败: %w", err)
		}
		entries, err := parseMiHomePropResults(raw, did)
		if err != nil {
			return nil, err
		}
		results = append(results, entries...)
	}
	return results, nil
}

type miotSetPropParam struct {
	DID   string `json:"did"`
	SIID  int    `json:"siid"`
	PIID  int    `json:"piid"`
	Value any    `json:"value,omitempty"`
}

// MiHomeSetProps writes MIoT properties for a device, splitting requests into
// chunks of 20. Per-property non-zero codes are returned in the results.
func (c *Client) MiHomeSetProps(ctx context.Context, did string, props []MiHomeProp) ([]MiHomePropResult, error) {
	did = strings.TrimSpace(did)
	if did == "" {
		return nil, errors.New("设备 DID 不能为空")
	}
	if len(props) == 0 {
		return nil, errors.New("属性列表不能为空")
	}
	reqCtx, cancel := context.WithTimeout(ctx, 25*time.Second)
	defer cancel()
	var results []MiHomePropResult
	for start := 0; start < len(props); start += miHomeSetChunkSize {
		end := start + miHomeSetChunkSize
		if end > len(props) {
			end = len(props)
		}
		params := make([]miotSetPropParam, 0, end-start)
		for _, prop := range props[start:end] {
			params = append(params, miotSetPropParam{
				DID:   did,
				SIID:  prop.SIID,
				PIID:  prop.PIID,
				Value: prop.Value,
			})
		}
		raw, err := c.miioCall(reqCtx, "/miotspec/prop/set", map[string]any{"params": params})
		if err != nil {
			return nil, fmt.Errorf("设置米家设备属性失败: %w", err)
		}
		entries, err := parseMiHomePropResults(raw, did)
		if err != nil {
			return nil, err
		}
		results = append(results, entries...)
	}
	if len(results) == 0 {
		return nil, nil
	}
	return results, nil
}

func parseMiHomePropResults(raw json.RawMessage, did string) ([]MiHomePropResult, error) {
	trimmed := bytes.TrimSpace(raw)
	if len(trimmed) == 0 || bytes.Equal(trimmed, []byte("null")) {
		return nil, nil
	}
	if trimmed[0] == '{' {
		if err := miioResultObjectError(trimmed); err != nil {
			return nil, err
		}
		return nil, nil
	}
	var out []MiHomePropResult
	if err := json.Unmarshal(trimmed, &out); err != nil {
		return nil, fmt.Errorf("解析米家属性响应失败: %w", err)
	}
	for i := range out {
		if strings.TrimSpace(out[i].DID) == "" {
			out[i].DID = did
		}
	}
	return out, nil
}

// MiHomeAction invokes a MIoT action (siid/aiid) on a device.
func (c *Client) MiHomeAction(ctx context.Context, did string, siid, aiid int, args []any) error {
	did = strings.TrimSpace(did)
	if did == "" {
		return errors.New("设备 DID 不能为空")
	}
	if args == nil {
		args = []any{}
	}
	reqCtx, cancel := context.WithTimeout(ctx, 20*time.Second)
	defer cancel()
	raw, err := c.miioCall(reqCtx, "/miotspec/action", map[string]any{
		"params": map[string]any{
			"did":  did,
			"siid": siid,
			"aiid": aiid,
			"in":   args,
		},
	})
	if err != nil {
		return fmt.Errorf("执行米家设备动作失败: %w", err)
	}
	return miioActionResultError(raw)
}

func miioActionResultError(raw json.RawMessage) error {
	trimmed := bytes.TrimSpace(raw)
	if len(trimmed) == 0 || bytes.Equal(trimmed, []byte("null")) {
		return nil
	}
	type actionResult struct {
		Code    int    `json:"code"`
		Message string `json:"message"`
		Msg     string `json:"msg"`
	}
	switch trimmed[0] {
	case '{':
		var body actionResult
		if err := json.Unmarshal(trimmed, &body); err != nil {
			return fmt.Errorf("解析米家动作响应失败: %w", err)
		}
		if body.Code != 0 {
			msg := firstNonEmpty(body.Message, body.Msg, "unknown")
			return fmt.Errorf("米家动作执行失败 code=%d: %s", body.Code, shortText(msg))
		}
		return nil
	case '[':
		var entries []actionResult
		if err := json.Unmarshal(trimmed, &entries); err != nil {
			return fmt.Errorf("解析米家动作响应失败: %w", err)
		}
		for _, entry := range entries {
			if entry.Code != 0 {
				msg := firstNonEmpty(entry.Message, entry.Msg, "unknown")
				return fmt.Errorf("米家动作执行失败 code=%d: %s", entry.Code, shortText(msg))
			}
		}
		return nil
	default:
		return nil
	}
}

// MiHomeSpec returns the MIoT spec instance for a device model. The model to
// spec type mapping and the spec itself are cached in memory for 7 days.
func (c *Client) MiHomeSpec(ctx context.Context, model string) (map[string]any, error) {
	model = strings.TrimSpace(model)
	if model == "" {
		return nil, errors.New("设备型号不能为空")
	}
	now := time.Now()
	c.mihomeMu.Lock()
	typ := ""
	if entry, ok := c.miotModelCache[model]; ok && now.Before(entry.Expires) {
		if specEntry, ok := c.miotSpecCache[entry.Type+"\x00"+model]; ok && now.Before(specEntry.Expires) {
			spec := cloneStringAnyMap(specEntry.Spec)
			c.mihomeMu.Unlock()
			return spec, nil
		}
		typ = entry.Type
	}
	c.mihomeMu.Unlock()

	if typ == "" {
		resolved, err := c.resolveMiotType(ctx, model)
		if err != nil {
			return nil, err
		}
		typ = resolved
		c.mihomeMu.Lock()
		if c.miotModelCache == nil {
			c.miotModelCache = make(map[string]miotModelCacheEntry)
		}
		c.miotModelCache[model] = miotModelCacheEntry{Type: typ, Expires: time.Now().Add(miotSpecCacheTTL)}
		c.mihomeMu.Unlock()
	}

	spec, err := c.fetchMiotSpec(ctx, typ)
	if err != nil {
		return nil, err
	}
	c.mihomeMu.Lock()
	if c.miotSpecCache == nil {
		c.miotSpecCache = make(map[string]miotSpecCacheEntry)
	}
	c.miotSpecCache[typ+"\x00"+model] = miotSpecCacheEntry{
		Spec:    cloneStringAnyMap(spec),
		Expires: time.Now().Add(miotSpecCacheTTL),
	}
	c.mihomeMu.Unlock()
	return spec, nil
}

func (c *Client) miotSpecHosts() []string {
	if len(c.miotSpecBases) > 0 {
		return append([]string(nil), c.miotSpecBases...)
	}
	return append([]string(nil), defaultMiotSpecBases...)
}

func (c *Client) resolveMiotType(ctx context.Context, model string) (string, error) {
	reqCtx, cancel := context.WithTimeout(ctx, 25*time.Second)
	defer cancel()
	var lastErr error
	for _, host := range c.miotSpecHosts() {
		data, err := c.fetchMiotURL(reqCtx, strings.TrimRight(host, "/")+"/miot-spec-v2/instances?status=all", 32<<20)
		if err != nil {
			lastErr = err
			continue
		}
		var resp struct {
			Instances []struct {
				Status  string     `json:"status"`
				Model   string     `json:"model"`
				Version flexString `json:"version"`
				Type    string     `json:"type"`
			} `json:"instances"`
		}
		if err := json.Unmarshal(data, &resp); err != nil {
			lastErr = fmt.Errorf("解析米家规格索引失败: %w", err)
			continue
		}
		var (
			bestType     string
			bestReleased bool
			bestVersion  = -1
		)
		for _, inst := range resp.Instances {
			if !strings.EqualFold(strings.TrimSpace(inst.Model), model) {
				continue
			}
			released := strings.EqualFold(strings.TrimSpace(inst.Status), "released")
			version := parseMiotVersion(inst.Version)
			if bestType == "" || (released && !bestReleased) || (released == bestReleased && version > bestVersion) {
				bestType = strings.TrimSpace(inst.Type)
				bestReleased = released
				bestVersion = version
			}
		}
		if bestType == "" {
			lastErr = fmt.Errorf("未找到型号 %s 的米家设备规格", model)
			continue
		}
		return bestType, nil
	}
	if lastErr != nil {
		return "", fmt.Errorf("获取型号 %s 的米家设备规格失败: %w", model, lastErr)
	}
	return "", fmt.Errorf("获取型号 %s 的米家设备规格失败", model)
}

func parseMiotVersion(value flexString) int {
	text := strings.TrimSpace(string(value))
	if text == "" {
		return 0
	}
	if parsed, err := strconv.Atoi(text); err == nil {
		return parsed
	}
	return 0
}

func (c *Client) fetchMiotSpec(ctx context.Context, typ string) (map[string]any, error) {
	reqCtx, cancel := context.WithTimeout(ctx, 15*time.Second)
	defer cancel()
	path := "/miot-spec-v2/instance?type=" + url.QueryEscape(typ)
	var lastErr error
	for _, host := range c.miotSpecHosts() {
		data, err := c.fetchMiotURL(reqCtx, strings.TrimRight(host, "/")+path, 4<<20)
		if err != nil {
			lastErr = err
			continue
		}
		var spec map[string]any
		if err := json.Unmarshal(data, &spec); err != nil {
			lastErr = fmt.Errorf("解析米家设备规格失败: %w", err)
			continue
		}
		if spec == nil {
			lastErr = errors.New("米家设备规格为空")
			continue
		}
		return spec, nil
	}
	if lastErr != nil {
		return nil, fmt.Errorf("获取米家设备规格失败: %w", lastErr)
	}
	return nil, errors.New("获取米家设备规格失败")
}

func (c *Client) fetchMiotURL(ctx context.Context, rawURL string, maxBytes int64) ([]byte, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, rawURL, nil)
	if err != nil {
		return nil, fmt.Errorf("构建米家规格请求失败: %w", err)
	}
	req.Header.Set("User-Agent", miotSpecUA)
	req.Header.Set("Accept", "application/json")
	resp, err := c.transport.Do(req)
	if err != nil {
		return nil, fmt.Errorf("请求米家规格接口失败: %s", safeErrorText(err))
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 64<<10))
		return nil, fmt.Errorf("米家规格接口返回 HTTP %d", resp.StatusCode)
	}
	data, err := io.ReadAll(io.LimitReader(resp.Body, maxBytes+1))
	if err != nil {
		return nil, fmt.Errorf("读取米家规格响应失败: %s", safeErrorText(err))
	}
	if int64(len(data)) > maxBytes {
		return nil, errors.New("米家规格响应过大")
	}
	return data, nil
}

func cloneStringAnyMap(in map[string]any) map[string]any {
	if in == nil {
		return nil
	}
	out := make(map[string]any, len(in))
	for key, value := range in {
		out[key] = cloneJSONValue(value)
	}
	return out
}

func cloneJSONValue(value any) any {
	switch v := value.(type) {
	case map[string]any:
		return cloneStringAnyMap(v)
	case []any:
		out := make([]any, len(v))
		for i, item := range v {
			out[i] = cloneJSONValue(item)
		}
		return out
	default:
		return v
	}
}
