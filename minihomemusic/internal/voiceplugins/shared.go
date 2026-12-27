package voiceplugins

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"strings"
	"unicode/utf8"
)

const (
	// SharedScenePluginID is the pseudo plugin ID reported when a cross-plugin
	// scene executes. SharedGroupPluginID is used for cross-plugin groups.
	SharedScenePluginID = "shared-scenes"
	SharedGroupPluginID = "shared-groups"

	sharedSceneName = "跨插件情景模式"
	sharedGroupName = "跨插件设备组"

	maxSharedGroups       = 100
	maxSharedGroupDevices = 100
	maxSharedScenes       = 100
	maxSharedSceneSteps   = 50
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

// SharedScene runs a list of voice commands that may target different plugins.
type SharedScene struct {
	Name  string   `json:"name"`
	Steps []string `json:"steps"`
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
		sceneNames[key] = struct{}{}
		if len(scene.Steps) == 0 {
			return fmt.Errorf("情景模式「%s」没有配置步骤", name)
		}
		if len(scene.Steps) > maxSharedSceneSteps {
			return fmt.Errorf("情景模式「%s」步骤过多（最多 %d 步）", name, maxSharedSceneSteps)
		}
		for _, step := range scene.Steps {
			if strings.TrimSpace(step) == "" {
				return fmt.Errorf("情景模式「%s」存在空白步骤", name)
			}
			if utf8.RuneCountInString(strings.TrimSpace(step)) > maxSharedStepRunes {
				return fmt.Errorf("情景模式「%s」存在过长的步骤", name)
			}
		}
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
	for _, scene := range cfg.Scenes {
		name := strings.TrimSpace(scene.Name)
		if name == "" || utf8.RuneCountInString(name) > maxSharedNameRunes {
			continue
		}
		key := normalizeSharedName(name)
		if _, dup := seenScenes[key]; dup {
			continue
		}
		steps := make([]string, 0, len(scene.Steps))
		seenSteps := make(map[string]struct{}, len(scene.Steps))
		for _, step := range scene.Steps {
			text := strings.TrimSpace(step)
			if text == "" || utf8.RuneCountInString(text) > maxSharedStepRunes {
				continue
			}
			if _, dup := seenSteps[text]; dup {
				continue
			}
			seenSteps[text] = struct{}{}
			steps = append(steps, text)
			if len(steps) >= maxSharedSceneSteps {
				break
			}
		}
		if len(steps) == 0 {
			continue
		}
		seenScenes[key] = struct{}{}
		out.Scenes = append(out.Scenes, SharedScene{Name: name, Steps: steps})
		if len(out.Scenes) >= maxSharedScenes {
			break
		}
	}
	return out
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
		steps := make([]string, len(scene.Steps))
		copy(steps, scene.Steps)
		out.Scenes = append(out.Scenes, SharedScene{Name: scene.Name, Steps: steps})
	}
	return out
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
	keys := make([]string, 0, len(candidates))
	for _, candidate := range candidates {
		key := normalizeSharedName(cleanSharedSceneTarget(candidate))
		if key != "" {
			keys = append(keys, key)
		}
	}
	for _, scene := range scenes {
		sceneKey := normalizeSharedName(scene.Name)
		if sceneKey == "" {
			continue
		}
		for _, key := range keys {
			if sceneKey == key ||
				sceneKey == normalizeSharedName(key+"模式") ||
				normalizeSharedName(sceneKey+"模式") == key {
				return scene, true
			}
		}
	}
	return SharedScene{}, false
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
	scene, ok := matchSharedScene(cfg.Scenes, normalized)
	if !ok {
		return ExecResult{}, false
	}
	if onMatched != nil {
		onMatched()
	}
	results := make([]string, 0, len(scene.Steps))
	failedSteps := 0
	for _, step := range scene.Steps {
		stepRes, err := m.run(ctx, step, device, RunOptions{}, runFlags{allowSharedGroups: true})
		if err != nil {
			failedSteps++
			m.logSharedStepFailure(scene.Name, step, err.Error())
			continue
		}
		if !stepRes.Matched {
			failedSteps++
			m.logSharedStepFailure(scene.Name, step, "没有匹配到可执行的语音指令")
			continue
		}
		if stepRes.Error != "" {
			failedSteps++
			m.logSharedStepFailure(scene.Name, step, stepRes.Error)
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
	if len(results) > 0 {
		res.Result = fmt.Sprintf("已执行情景模式“%s”：%s", scene.Name, strings.Join(results, "；"))
		if failedSteps > 0 {
			res.Result += fmt.Sprintf("，存在%d个步骤没有执行成功", failedSteps)
		}
		return res, true
	}
	if failedSteps > 0 {
		res.Result = fmt.Sprintf("情景模式“%s”执行失败，存在%d个步骤没有执行成功", scene.Name, failedSteps)
		return res, true
	}
	// Every step was silently skipped (for example devices offline); keep the
	// scene matched with an empty result so no error is reported.
	return res, true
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
