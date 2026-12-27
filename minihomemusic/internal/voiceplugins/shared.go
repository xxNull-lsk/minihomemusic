package voiceplugins

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"
)

const (
	// SharedScenePluginID is the pseudo plugin ID reported when a cross-plugin
	// scene executes. SharedGroupPluginID is used for cross-plugin groups.
	SharedScenePluginID = "shared-scenes"
	SharedGroupPluginID = "shared-groups"

	sharedSceneName = "跨插件情景模式"
	sharedGroupName = "跨插件设备组"

	// SharedSceneConditionTimeRange restricts a step to a daily HH:MM time
	// window. When Start is later than End the window crosses midnight.
	SharedSceneConditionTimeRange = "time_range"

	maxSharedGroups       = 100
	maxSharedGroupDevices = 100
	maxSharedScenes       = 100
	maxSharedSceneSteps   = 50
	maxSharedSceneAliases = 20
	maxSharedNameRunes    = 120
	maxSharedStepRunes    = 500
)

// SharedDevice references a device owned by an installed voice plugin. Target
// is the spoken name used to rewrite group commands (normally the plugin alias
// or device name); EntityID is the plugin-specific identifier.
type SharedDevice struct {
	PluginID   string `json:"plugin_id"`
	PluginName string `json:"plugin_name,omitempty"`
	EntityID   string `json:"entity_id"`
	Name       string `json:"name,omitempty"`
	Target     string `json:"target,omitempty"`
	Domain     string `json:"domain,omitempty"`
}

// SharedGroup groups devices from one or more voice plugins under one name.
type SharedGroup struct {
	Name    string         `json:"name"`
	Devices []SharedDevice `json:"devices"`
}

// SharedSceneCondition gates a scene step. Only time_range ("HH:MM" start and
// end, inclusive, crossing midnight when start > end) is supported currently.
type SharedSceneCondition struct {
	Type  string `json:"type"`
	Start string `json:"start,omitempty"`
	End   string `json:"end,omitempty"`
}

// SharedSceneStep is one voice command in a cross-plugin scene. Condition is
// optional; when present the step only runs while the condition is met.
type SharedSceneStep struct {
	Command   string                `json:"command"`
	Condition *SharedSceneCondition `json:"condition,omitempty"`
}

// UnmarshalJSON accepts both the legacy string form ("打开客厅灯") and the
// object form {"command":"打开客厅灯","condition":{...}}.
func (s *SharedSceneStep) UnmarshalJSON(data []byte) error {
	trimmed := bytes.TrimSpace(data)
	if len(trimmed) > 0 && trimmed[0] == '"' {
		var command string
		if err := json.Unmarshal(trimmed, &command); err != nil {
			return err
		}
		s.Command = command
		s.Condition = nil
		return nil
	}
	type stepAlias SharedSceneStep
	var obj stepAlias
	if err := json.Unmarshal(trimmed, &obj); err != nil {
		return err
	}
	*s = SharedSceneStep(obj)
	return nil
}

// SharedScene runs a list of voice commands that may target different plugins.
// Aliases are optional additional trigger names for the scene. ExitSteps are
// optional actions executed when the user exits the scene (for example by
// saying "退出观影模式"); they are empty by default.
type SharedScene struct {
	Name      string            `json:"name"`
	Aliases   []string          `json:"aliases,omitempty"`
	Steps     []SharedSceneStep `json:"steps"`
	ExitSteps []SharedSceneStep `json:"exit_steps,omitempty"`
}

// SharedConfig is the persisted cross-plugin configuration.
type SharedConfig struct {
	Groups []SharedGroup `json:"groups"`
	Scenes []SharedScene `json:"scenes"`
}

// SharedConfig returns a deep copy of the configured cross-plugin groups and
// scenes.
func (m *Manager) SharedConfig() SharedConfig {
	m.sharedMu.RLock()
	defer m.sharedMu.RUnlock()
	return cloneSharedConfig(m.shared)
}

// SetSharedConfig validates, normalizes, persists and applies cross-plugin
// groups and scenes.
func (m *Manager) SetSharedConfig(cfg SharedConfig) (SharedConfig, error) {
	if err := validateSharedConfig(cfg); err != nil {
		return SharedConfig{}, err
	}
	normalized := normalizeSharedConfig(cfg)
	data, err := json.MarshalIndent(normalized, "", "  ")
	if err != nil {
		return SharedConfig{}, fmt.Errorf("编码跨插件配置失败: %w", err)
	}
	data = append(data, '\n')
	m.sharedMu.Lock()
	defer m.sharedMu.Unlock()
	if err := writeFileAtomic(m.sharedPath, data, 0o600); err != nil {
		return SharedConfig{}, err
	}
	m.shared = cloneSharedConfig(normalized)
	return cloneSharedConfig(normalized), nil
}

func (m *Manager) loadShared() {
	raw, err := os.ReadFile(m.sharedPath)
	if errors.Is(err, os.ErrNotExist) {
		return
	}
	if err != nil {
		m.logger.Warn("读取跨插件语音配置失败", "path", m.sharedPath, "error", err.Error())
		return
	}
	_ = os.Chmod(m.sharedPath, 0o600)
	var cfg SharedConfig
	if err := json.Unmarshal(raw, &cfg); err != nil {
		m.logger.Warn("解析跨插件语音配置失败", "path", m.sharedPath, "error", err.Error())
		return
	}
	m.sharedMu.Lock()
	m.shared = cloneSharedConfig(normalizeSharedConfig(cfg))
	m.sharedMu.Unlock()
}

func validateSharedConfig(cfg SharedConfig) error {
	if len(cfg.Groups) > maxSharedGroups {
		return fmt.Errorf("跨插件设备组数量过多（最多 %d 个）", maxSharedGroups)
	}
	groupNames := make(map[string]struct{}, len(cfg.Groups))
	for _, group := range cfg.Groups {
		name := strings.TrimSpace(group.Name)
		if name == "" {
			return errors.New("跨插件设备组名称不能为空")
		}
		if utf8.RuneCountInString(name) > maxSharedNameRunes {
			return fmt.Errorf("设备组名称过长：%s", name)
		}
		key := normalizeSharedName(name)
		if _, dup := groupNames[key]; dup {
			return fmt.Errorf("跨插件设备组名称重复：%s", name)
		}
		groupNames[key] = struct{}{}
		if len(group.Devices) == 0 {
			return fmt.Errorf("设备组「%s」没有选择设备", name)
		}
		if len(group.Devices) > maxSharedGroupDevices {
			return fmt.Errorf("设备组「%s」设备数量过多（最多 %d 个）", name, maxSharedGroupDevices)
		}
		for _, device := range group.Devices {
			if strings.TrimSpace(device.PluginID) == "" || strings.TrimSpace(device.EntityID) == "" {
				return fmt.Errorf("设备组「%s」包含无效设备", name)
			}
		}
	}
	if len(cfg.Scenes) > maxSharedScenes {
		return fmt.Errorf("跨插件情景模式数量过多（最多 %d 个）", maxSharedScenes)
	}
	sceneNames := make(map[string]struct{}, len(cfg.Scenes))
	sceneKeys := make(map[string]string, len(cfg.Scenes))
	for _, scene := range cfg.Scenes {
		name := strings.TrimSpace(scene.Name)
		if name == "" {
			return errors.New("跨插件情景模式名称不能为空")
		}
		if utf8.RuneCountInString(name) > maxSharedNameRunes {
			return fmt.Errorf("情景模式名称过长：%s", name)
		}
		key := normalizeSharedName(name)
		if _, dup := sceneNames[key]; dup {
			return fmt.Errorf("跨插件情景模式名称重复：%s", name)
		}
		if owner, dup := sceneKeys[key]; dup {
			return fmt.Errorf("跨插件情景模式名称「%s」与%s重复", name, owner)
		}
		sceneNames[key] = struct{}{}
		sceneKeys[key] = fmt.Sprintf("情景模式「%s」", name)
		if err := validateSharedSceneAliases(name, scene.Aliases, sceneKeys); err != nil {
			return err
		}
		if len(scene.Steps) == 0 {
			return fmt.Errorf("情景模式「%s」没有配置步骤", name)
		}
		if len(scene.Steps) > maxSharedSceneSteps {
			return fmt.Errorf("情景模式「%s」步骤过多（最多 %d 步）", name, maxSharedSceneSteps)
		}
		for _, step := range scene.Steps {
			if strings.TrimSpace(step.Command) == "" {
				return fmt.Errorf("情景模式「%s」存在空白步骤", name)
			}
			if utf8.RuneCountInString(strings.TrimSpace(step.Command)) > maxSharedStepRunes {
				return fmt.Errorf("情景模式「%s」存在过长的步骤", name)
			}
			if _, err := normalizeSharedCondition(step.Condition); err != nil {
				return fmt.Errorf("情景模式「%s」存在无效的前置条件：%w", name, err)
			}
		}
		if len(scene.ExitSteps) > maxSharedSceneSteps {
			return fmt.Errorf("情景模式「%s」退出动作过多（最多 %d 步）", name, maxSharedSceneSteps)
		}
		for _, step := range scene.ExitSteps {
			if strings.TrimSpace(step.Command) == "" {
				return fmt.Errorf("情景模式「%s」退出动作存在空白步骤", name)
			}
			if utf8.RuneCountInString(strings.TrimSpace(step.Command)) > maxSharedStepRunes {
				return fmt.Errorf("情景模式「%s」退出动作存在过长的步骤", name)
			}
			if _, err := normalizeSharedCondition(step.Condition); err != nil {
				return fmt.Errorf("情景模式「%s」退出动作存在无效的前置条件：%w", name, err)
			}
		}
	}
	return nil
}

func validateSharedSceneAliases(sceneName string, aliases []string, used map[string]string) error {
	if len(aliases) > maxSharedSceneAliases {
		return fmt.Errorf("情景模式「%s」别名过多（最多 %d 个）", sceneName, maxSharedSceneAliases)
	}
	nameKey := normalizeSharedName(sceneName)
	localKeys := make(map[string]string, len(aliases))
	for _, raw := range aliases {
		alias := strings.TrimSpace(raw)
		if alias == "" {
			return fmt.Errorf("情景模式「%s」存在空白别名", sceneName)
		}
		if utf8.RuneCountInString(alias) > maxSharedNameRunes {
			return fmt.Errorf("情景模式「%s」存在过长的别名：%s", sceneName, alias)
		}
		key := normalizeSharedName(alias)
		if key == "" || key == nameKey {
			return fmt.Errorf("情景模式「%s」的别名无效：%s", sceneName, alias)
		}
		if _, dup := localKeys[key]; dup {
			return fmt.Errorf("情景模式「%s」的别名重复：%s", sceneName, alias)
		}
		if owner, dup := used[key]; dup {
			return fmt.Errorf("情景模式「%s」的别名「%s」与%s重复", sceneName, alias, owner)
		}
		localKeys[key] = fmt.Sprintf("情景模式「%s」的别名「%s」", sceneName, alias)
	}
	for key, label := range localKeys {
		used[key] = label
	}
	return nil
}

func normalizeSharedConfig(cfg SharedConfig) SharedConfig {
	out := SharedConfig{
		Groups: make([]SharedGroup, 0, len(cfg.Groups)),
		Scenes: make([]SharedScene, 0, len(cfg.Scenes)),
	}
	seenGroups := make(map[string]struct{}, len(cfg.Groups))
	for _, group := range cfg.Groups {
		name := strings.TrimSpace(group.Name)
		if name == "" || utf8.RuneCountInString(name) > maxSharedNameRunes {
			continue
		}
		key := normalizeSharedName(name)
		if _, dup := seenGroups[key]; dup {
			continue
		}
		devices := make([]SharedDevice, 0, len(group.Devices))
		seenDevices := make(map[string]struct{}, len(group.Devices))
		for _, device := range group.Devices {
			device = normalizeSharedDevice(device)
			if device.PluginID == "" || device.EntityID == "" {
				continue
			}
			devKey := device.PluginID + "\x00" + device.EntityID
			if _, dup := seenDevices[devKey]; dup {
				continue
			}
			seenDevices[devKey] = struct{}{}
			devices = append(devices, device)
			if len(devices) >= maxSharedGroupDevices {
				break
			}
		}
		if len(devices) == 0 {
			continue
		}
		seenGroups[key] = struct{}{}
		out.Groups = append(out.Groups, SharedGroup{Name: name, Devices: devices})
		if len(out.Groups) >= maxSharedGroups {
			break
		}
	}
	seenScenes := make(map[string]struct{}, len(cfg.Scenes))
	usedSceneKeys := make(map[string]struct{}, len(cfg.Scenes))
	for _, scene := range cfg.Scenes {
		name := strings.TrimSpace(scene.Name)
		if name == "" || utf8.RuneCountInString(name) > maxSharedNameRunes {
			continue
		}
		key := normalizeSharedName(name)
		if _, dup := seenScenes[key]; dup {
			continue
		}
		steps := normalizeSharedSceneSteps(scene.Steps)
		if len(steps) == 0 {
			continue
		}
		if _, dup := usedSceneKeys[key]; dup {
			continue
		}
		seenScenes[key] = struct{}{}
		usedSceneKeys[key] = struct{}{}
		out.Scenes = append(out.Scenes, SharedScene{
			Name:      name,
			Aliases:   normalizeSharedSceneAliases(scene.Aliases, name, usedSceneKeys),
			Steps:     steps,
			ExitSteps: normalizeSharedSceneSteps(scene.ExitSteps),
		})
		if len(out.Scenes) >= maxSharedScenes {
			break
		}
	}
	return out
}

func normalizeSharedSceneAliases(input []string, sceneName string, used map[string]struct{}) []string {
	if len(input) == 0 {
		return nil
	}
	nameKey := normalizeSharedName(sceneName)
	out := make([]string, 0, len(input))
	for _, raw := range input {
		alias := strings.TrimSpace(raw)
		if alias == "" || utf8.RuneCountInString(alias) > maxSharedNameRunes {
			continue
		}
		key := normalizeSharedName(alias)
		if key == "" || key == nameKey {
			continue
		}
		if _, dup := used[key]; dup {
			continue
		}
		used[key] = struct{}{}
		out = append(out, alias)
		if len(out) >= maxSharedSceneAliases {
			break
		}
	}
	if len(out) == 0 {
		return nil
	}
	return out
}

func normalizeSharedSceneSteps(input []SharedSceneStep) []SharedSceneStep {
	steps := make([]SharedSceneStep, 0, len(input))
	seenSteps := make(map[string]struct{}, len(input))
	for _, step := range input {
		text := strings.TrimSpace(step.Command)
		if text == "" || utf8.RuneCountInString(text) > maxSharedStepRunes {
			continue
		}
		condition, err := normalizeSharedCondition(step.Condition)
		if err != nil {
			continue
		}
		stepKey := text
		if condition != nil {
			stepKey += "\x00" + condition.Type + "|" + condition.Start + "|" + condition.End
		}
		if _, dup := seenSteps[stepKey]; dup {
			continue
		}
		seenSteps[stepKey] = struct{}{}
		steps = append(steps, SharedSceneStep{Command: text, Condition: condition})
		if len(steps) >= maxSharedSceneSteps {
			break
		}
	}
	return steps
}

func normalizeSharedDevice(device SharedDevice) SharedDevice {
	return SharedDevice{
		PluginID:   strings.TrimSpace(device.PluginID),
		PluginName: strings.TrimSpace(device.PluginName),
		EntityID:   strings.TrimSpace(device.EntityID),
		Name:       strings.TrimSpace(device.Name),
		Target:     strings.TrimSpace(device.Target),
		Domain:     strings.TrimSpace(device.Domain),
	}
}

func cloneSharedConfig(cfg SharedConfig) SharedConfig {
	out := SharedConfig{
		Groups: make([]SharedGroup, 0, len(cfg.Groups)),
		Scenes: make([]SharedScene, 0, len(cfg.Scenes)),
	}
	for _, group := range cfg.Groups {
		devices := make([]SharedDevice, len(group.Devices))
		copy(devices, group.Devices)
		out.Groups = append(out.Groups, SharedGroup{Name: group.Name, Devices: devices})
	}
	for _, scene := range cfg.Scenes {
		aliases := append([]string(nil), scene.Aliases...)
		if len(aliases) == 0 {
			aliases = nil
		}
		out.Scenes = append(out.Scenes, SharedScene{
			Name:      scene.Name,
			Aliases:   aliases,
			Steps:     cloneSharedSceneSteps(scene.Steps),
			ExitSteps: cloneSharedSceneSteps(scene.ExitSteps),
		})
	}
	return out
}

func cloneSharedSceneSteps(input []SharedSceneStep) []SharedSceneStep {
	if len(input) == 0 {
		return nil
	}
	steps := make([]SharedSceneStep, len(input))
	for i, step := range input {
		steps[i] = step
		if step.Condition != nil {
			condition := *step.Condition
			steps[i].Condition = &condition
		}
	}
	return steps
}

// normalizeClockTime validates an HH:MM (24-hour) clock value and returns the
// canonical zero-padded form.
func normalizeClockTime(value string) (string, error) {
	raw := strings.TrimSpace(strings.ReplaceAll(value, "：", ":"))
	parts := strings.Split(raw, ":")
	if len(parts) != 2 {
		return "", fmt.Errorf("时间格式应为 24 小时制 HH:MM：%s", strings.TrimSpace(value))
	}
	hour, errHour := strconv.Atoi(strings.TrimSpace(parts[0]))
	minute, errMinute := strconv.Atoi(strings.TrimSpace(parts[1]))
	if errHour != nil || errMinute != nil || len(strings.TrimSpace(parts[1])) != 2 ||
		hour < 0 || hour > 23 || minute < 0 || minute > 59 {
		return "", fmt.Errorf("时间格式应为 24 小时制 HH:MM：%s", strings.TrimSpace(value))
	}
	return fmt.Sprintf("%02d:%02d", hour, minute), nil
}

func clockMinutes(value string) int {
	hour, _ := strconv.Atoi(value[:2])
	minute, _ := strconv.Atoi(value[3:])
	return hour*60 + minute
}

func normalizeSharedCondition(condition *SharedSceneCondition) (*SharedSceneCondition, error) {
	if condition == nil {
		return nil, nil
	}
	kind := strings.ToLower(strings.TrimSpace(condition.Type))
	if kind == "" {
		kind = SharedSceneConditionTimeRange
	}
	if kind != SharedSceneConditionTimeRange {
		return nil, fmt.Errorf("不支持的前置条件类型：%s", strings.TrimSpace(condition.Type))
	}
	start, err := normalizeClockTime(condition.Start)
	if err != nil {
		return nil, fmt.Errorf("时间段开始时间无效：%w", err)
	}
	end, err := normalizeClockTime(condition.End)
	if err != nil {
		return nil, fmt.Errorf("时间段结束时间无效：%w", err)
	}
	if start == end {
		return nil, errors.New("时间段的开始和结束时间不能相同")
	}
	return &SharedSceneCondition{Type: SharedSceneConditionTimeRange, Start: start, End: end}, nil
}

// sharedSceneNow is replaceable in tests.
var sharedSceneNow = time.Now

// sharedSceneConditionMet reports whether the step condition allows execution
// at now. Time ranges are inclusive at minute resolution and wrap around
// midnight when start is later than end.
func sharedSceneConditionMet(condition *SharedSceneCondition, now time.Time) bool {
	if condition == nil {
		return true
	}
	if condition.Type != SharedSceneConditionTimeRange {
		return false
	}
	start, err := normalizeClockTime(condition.Start)
	if err != nil {
		return false
	}
	end, err := normalizeClockTime(condition.End)
	if err != nil {
		return false
	}
	startMin := clockMinutes(start)
	endMin := clockMinutes(end)
	current := now.Hour()*60 + now.Minute()
	if startMin <= endMin {
		return current >= startMin && current <= endMin
	}
	return current >= startMin || current <= endMin
}

type runFlags struct {
	allowSharedScenes bool
	allowSharedGroups bool
}

func matchSharedScene(scenes []SharedScene, query string) (SharedScene, bool) {
	raw := strings.TrimSpace(query)
	if raw == "" {
		return SharedScene{}, false
	}
	candidates := []string{raw}
	for _, prefix := range []string{"切换到", "切换成", "切换至", "切换的", "切换", "切到", "进入", "启动", "执行", "运行", "打开", "开启"} {
		if strings.HasPrefix(raw, prefix) && len([]rune(raw)) > len([]rune(prefix)) {
			candidates = append(candidates, strings.TrimSpace(strings.TrimPrefix(raw, prefix)))
		}
	}
	return matchSharedSceneByName(scenes, sharedSceneNameKeys(candidates))
}

// matchSharedSceneExit matches explicit scene exit phrases such as
// "退出观影模式" / "关闭观影模式". It only matches when the query carries an
// exit prefix, so plain scene names still enter the scene.
func matchSharedSceneExit(scenes []SharedScene, query string) (SharedScene, bool) {
	raw := strings.TrimSpace(query)
	if raw == "" {
		return SharedScene{}, false
	}
	candidates := make([]string, 0, 1)
	for _, prefix := range []string{"退出", "关闭", "关掉", "停止", "结束", "取消"} {
		if strings.HasPrefix(raw, prefix) && len([]rune(raw)) > len([]rune(prefix)) {
			candidates = append(candidates, strings.TrimSpace(strings.TrimPrefix(raw, prefix)))
		}
	}
	return matchSharedSceneByName(scenes, sharedSceneNameKeys(candidates))
}

func sharedSceneNameKeys(candidates []string) []string {
	keys := make([]string, 0, len(candidates))
	for _, candidate := range candidates {
		key := normalizeSharedName(cleanSharedSceneTarget(candidate))
		if key != "" {
			keys = append(keys, key)
		}
	}
	return keys
}

func matchSharedSceneByName(scenes []SharedScene, keys []string) (SharedScene, bool) {
	if len(keys) == 0 {
		return SharedScene{}, false
	}
	for _, scene := range scenes {
		if sharedSceneNameMatches(scene, keys) {
			return scene, true
		}
	}
	return SharedScene{}, false
}

func sharedSceneNameMatches(scene SharedScene, keys []string) bool {
	names := make([]string, 0, 1+len(scene.Aliases))
	names = append(names, scene.Name)
	names = append(names, scene.Aliases...)
	for _, name := range names {
		sceneKey := normalizeSharedName(name)
		if sceneKey == "" {
			continue
		}
		for _, key := range keys {
			if sceneKey == key ||
				sceneKey == normalizeSharedName(key+"模式") ||
				normalizeSharedName(sceneKey+"模式") == key {
				return true
			}
		}
	}
	return false
}

func cleanSharedSceneTarget(value string) string {
	s := strings.TrimSpace(value)
	s = strings.TrimPrefix(s, "把")
	s = strings.TrimPrefix(s, "将")
	s = strings.TrimPrefix(s, "一下")
	s = strings.Trim(s, "。！？!?，,.;；:：\"“”‘’ \u3000")
	s = strings.TrimRight(s, "吧啊呀呢嘛了吗哦呵")
	s = strings.TrimSuffix(s, "的")
	return strings.TrimSpace(s)
}

// matchSharedGroup finds the longest configured group name contained in the
// normalized query. It returns the byte range of the matched name.
func matchSharedGroup(groups []SharedGroup, query string) (SharedGroup, int, int, bool) {
	lowerQuery := strings.ToLower(strings.TrimSpace(query))
	if lowerQuery == "" {
		return SharedGroup{}, 0, 0, false
	}
	bestIndex := -1
	bestStart, bestEnd, bestLen := 0, 0, 0
	for i := range groups {
		name := strings.ToLower(strings.TrimSpace(groups[i].Name))
		if name == "" || name == lowerQuery {
			continue
		}
		start := strings.Index(lowerQuery, name)
		if start < 0 {
			continue
		}
		if !sharedGroupMatchAllowed(lowerQuery, start, start+len(name)) {
			continue
		}
		n := utf8.RuneCountInString(name)
		if n > bestLen {
			bestIndex = i
			bestStart = start
			bestEnd = start + len(name)
			bestLen = n
		}
	}
	if bestIndex < 0 {
		return SharedGroup{}, 0, 0, false
	}
	return groups[bestIndex], bestStart, bestEnd, true
}

// sharedGroupMatchAllowed prevents a group name from matching inside a longer
// device name: the group must either be the trailing target or be followed by a
// command attribute / action such as 状态、亮度、温度 or 打开 / 关闭.
func sharedGroupMatchAllowed(query string, start, end int) bool {
	before := strings.TrimSpace(query[:start])
	after := strings.TrimSpace(query[end:])
	after = strings.TrimRight(after, "吧啊呀呢嘛了吗哦呵")
	if after == "" {
		return before != ""
	}
	for _, prefix := range []string{
		"的", "亮度", "温度", "色温", "风速", "风量", "档位", "模式", "位置",
		"开合度", "开度", "状态", "情况", "怎么样了", "状态怎么样", "是多少",
		"多少", "几度", "打开", "开启", "启动", "关闭", "关掉", "关上", "停用",
		"开", "关", "暂停", "停止", "停下", "都", "全部", "全都", "全",
	} {
		if strings.HasPrefix(after, prefix) {
			return true
		}
	}
	return false
}

func normalizeSharedName(value string) string {
	s := strings.ToLower(strings.TrimSpace(value))
	var b strings.Builder
	for _, r := range s {
		switch r {
		case ' ', '\t', '\n', '\r', '\u3000', '_', '-', '－', '·', '•',
			',', '，', '。', '.', '、', ';', '；', ':', '：',
			'\'', '"', '“', '”', '‘', '’', '(', ')', '（', '）',
			'[', ']', '【', '】', '的':
			continue
		default:
			b.WriteRune(r)
		}
	}
	return b.String()
}

func (m *Manager) runSharedScene(ctx context.Context, device DeviceInfo, normalized string, onMatched func()) (ExecResult, bool) {
	cfg := m.SharedConfig()
	if scene, ok := matchSharedScene(cfg.Scenes, normalized); ok {
		if onMatched != nil {
			onMatched()
		}
		return m.executeSharedSceneSteps(ctx, device, scene, scene.Steps, false), true
	}
	if scene, ok := matchSharedSceneExit(cfg.Scenes, normalized); ok {
		if onMatched != nil {
			onMatched()
		}
		return m.executeSharedSceneSteps(ctx, device, scene, scene.ExitSteps, true), true
	}
	return ExecResult{}, false
}

func (m *Manager) executeSharedSceneSteps(ctx context.Context, device DeviceInfo, scene SharedScene, steps []SharedSceneStep, exiting bool) ExecResult {
	results := make([]string, 0, len(steps))
	failedSteps := 0
	conditionSkipped := 0
	logScene := scene.Name
	if exiting {
		logScene = scene.Name + "（退出）"
	}
	now := sharedSceneNow()
	for _, step := range steps {
		if !sharedSceneConditionMet(step.Condition, now) {
			conditionSkipped++
			m.logSharedStepSkipped(logScene, step, "不满足前置条件")
			continue
		}
		stepRes, err := m.run(ctx, step.Command, device, RunOptions{}, runFlags{allowSharedGroups: true})
		if err != nil {
			failedSteps++
			m.logSharedStepFailure(logScene, step.Command, err.Error())
			continue
		}
		if !stepRes.Matched {
			failedSteps++
			m.logSharedStepFailure(logScene, step.Command, "没有匹配到可执行的语音指令")
			continue
		}
		if stepRes.Error != "" {
			failedSteps++
			m.logSharedStepFailure(logScene, step.Command, stepRes.Error)
			continue
		}
		if text := strings.TrimSpace(stepRes.Result); text != "" {
			results = append(results, text)
		}
	}
	res := ExecResult{
		Matched:    true,
		PluginID:   SharedScenePluginID,
		PluginName: sharedSceneName,
		CommandID:  scene.Name,
	}
	stepNoun := "步骤"
	if exiting {
		stepNoun = "退出动作"
	}
	if len(results) > 0 {
		prefix := fmt.Sprintf("已执行情景模式“%s”", scene.Name)
		if exiting {
			prefix = fmt.Sprintf("已退出情景模式“%s”", scene.Name)
		}
		res.Result = fmt.Sprintf("%s：%s", prefix, strings.Join(results, "；"))
		if failedSteps > 0 {
			res.Result += fmt.Sprintf("，存在%d个%s没有执行成功", failedSteps, stepNoun)
		}
		if conditionSkipped > 0 {
			res.Result += fmt.Sprintf("，有%d个%s因不满足前置条件未执行", conditionSkipped, stepNoun)
		}
		return res
	}
	if failedSteps > 0 {
		action := "执行失败"
		if exiting {
			action = "退出失败"
		}
		res.Result = fmt.Sprintf("情景模式“%s”%s，存在%d个%s没有执行成功", scene.Name, action, failedSteps, stepNoun)
		if conditionSkipped > 0 {
			res.Result += fmt.Sprintf("，有%d个%s因不满足前置条件未执行", conditionSkipped, stepNoun)
		}
		return res
	}
	if conditionSkipped > 0 {
		if exiting {
			res.Result = fmt.Sprintf("情景模式“%s”未退出，有%d个退出动作因不满足前置条件跳过", scene.Name, conditionSkipped)
		} else {
			res.Result = fmt.Sprintf("情景模式“%s”未执行，有%d个步骤因不满足前置条件跳过", scene.Name, conditionSkipped)
		}
		return res
	}
	// Every step was silently skipped (for example devices offline) or the
	// scene has no exit actions; keep it matched with an empty result.
	return res
}

func (m *Manager) logSharedStepSkipped(sceneName string, step SharedSceneStep, reason string) {
	if m.logger == nil {
		return
	}
	entry := []any{"scene", sceneName, "step", step.Command, "reason", reason}
	if step.Condition != nil {
		entry = append(entry, "condition", step.Condition.Type, "start", step.Condition.Start, "end", step.Condition.End)
	}
	m.logger.Info("跨插件情景模式步骤已跳过", entry...)
}

func (m *Manager) logSharedStepFailure(sceneName, step, reason string) {
	if m.logger == nil {
		return
	}
	m.logger.Warn("跨插件情景模式步骤失败",
		"scene", sceneName,
		"step", step,
		"error", reason,
	)
}

func (m *Manager) runSharedGroup(ctx context.Context, device DeviceInfo, normalized string, onMatched func()) (ExecResult, bool) {
	cfg := m.SharedConfig()
	group, start, end, ok := matchSharedGroup(cfg.Groups, normalized)
	if !ok {
		return ExecResult{}, false
	}
	if onMatched != nil {
		onMatched()
	}
	results := make([]string, 0, len(group.Devices))
	failures := make([]string, 0)
	for _, member := range group.Devices {
		target := member.Target
		if target == "" {
			target = member.Name
		}
		if target == "" {
			target = member.EntityID
		}
		if target == "" || member.PluginID == "" {
			continue
		}
		rewritten := normalized[:start] + target + normalized[end:]
		if strings.TrimSpace(rewritten) == strings.TrimSpace(normalized) {
			continue
		}
		res, err := m.run(ctx, rewritten, device, RunOptions{OnlyPluginID: member.PluginID}, runFlags{})
		if err != nil {
			if errors.Is(err, ErrPluginNotFound) {
				continue
			}
			reason := m.sanitizePluginError(member.PluginID, err.Error())
			failures = append(failures, reason)
			m.logSharedGroupFailure(group.Name, member, reason)
			continue
		}
		if !res.Matched {
			// Disabled/missing plugin or unsupported rewritten command.
			continue
		}
		if res.Error != "" {
			failures = append(failures, res.Error)
			m.logSharedGroupFailure(group.Name, member, res.Error)
			continue
		}
		if text := strings.TrimSpace(res.Result); text != "" {
			results = append(results, text)
		}
	}
	if len(results) == 0 && len(failures) == 0 {
		// No member produced a result or error; let regular plugin matching run.
		return ExecResult{}, false
	}
	res := ExecResult{
		Matched:    true,
		PluginID:   SharedGroupPluginID,
		PluginName: sharedGroupName,
		CommandID:  group.Name,
	}
	if len(results) == 0 {
		res.Error = fmt.Sprintf("跨插件设备组「%s」执行失败：%s", group.Name, strings.Join(failures, "；"))
		return res, true
	}
	res.Result = strings.Join(results, "，")
	if len(failures) > 0 {
		res.Result += fmt.Sprintf("，存在%d个设备执行失败", len(failures))
	}
	return res, true
}

func (m *Manager) logSharedGroupFailure(groupName string, member SharedDevice, reason string) {
	if m.logger == nil {
		return
	}
	m.logger.Warn("跨插件设备组设备执行失败",
		"group", groupName,
		"plugin_id", member.PluginID,
		"entity_id", member.EntityID,
		"error", reason,
	)
}
