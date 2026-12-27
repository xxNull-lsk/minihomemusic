package voiceplugins

import (
	"os"
	"regexp"
	"strings"
)

// BuiltinHomeAssistantID is the fixed plugin ID of the bundled Home Assistant
// voice plugin. It is seeded on first startup in a disabled state.
const BuiltinHomeAssistantID = "builtin-home-assistant"

// BuiltinNexhomeID is the fixed plugin ID of the bundled NEXHOME voice plugin.
// It is seeded on first startup in a disabled state.
const BuiltinNexhomeID = "builtin-nexhome"

// BuiltinMijiaID is the fixed plugin ID of the bundled Mi Home (MIoT) voice
// plugin. It is seeded on first startup in a disabled state.
const BuiltinMijiaID = "builtin-mijia"

type builtinPlugin struct {
	ID       string
	FileName string
	Version  string
	Script   string
}

var builtinVersionPattern = regexp.MustCompile(`(?m)^[ \t]*version[ \t]*:[ \t]*["']([^"']+)["']`)

func extractPluginVersion(script string) string {
	match := builtinVersionPattern.FindStringSubmatch(script)
	if len(match) < 2 {
		return ""
	}
	return strings.TrimSpace(match[1])
}

func builtinPlugins() []builtinPlugin {
	homeAssistant := string(HomeAssistantVoicePlugin())
	nexhome := string(NexhomeVoicePlugin())
	mijia := string(MijiaVoicePlugin())
	return []builtinPlugin{
		{
			ID:       BuiltinHomeAssistantID,
			FileName: "home-assistant.js",
			Version:  extractPluginVersion(homeAssistant),
			Script:   homeAssistant,
		},
		{
			ID:       BuiltinNexhomeID,
			FileName: "nexhome.js",
			Version:  extractPluginVersion(nexhome),
			Script:   nexhome,
		},
		{
			ID:       BuiltinMijiaID,
			FileName: "mijia.js",
			Version:  extractPluginVersion(mijia),
			Script:   mijia,
		},
	}
}

func builtinByID(id string) (builtinPlugin, bool) {
	for _, builtin := range builtinPlugins() {
		if builtin.ID == id {
			return builtin, true
		}
	}
	return builtinPlugin{}, false
}

func builtinOrder(id string) (int, bool) {
	for i, builtin := range builtinPlugins() {
		if builtin.ID == id {
			return i, true
		}
	}
	return -1, false
}

// BuiltinPluginInfo describes a bundled plugin that is not currently installed.
type BuiltinPluginInfo struct {
	ID          string `json:"id"`
	Name        string `json:"name"`
	Version     string `json:"version,omitempty"`
	Description string `json:"description,omitempty"`
	FileName    string `json:"file_name,omitempty"`
}

// MissingBuiltins returns bundled plugins that have been removed or are not
// installed yet, in the bundled plugin order.
func (m *Manager) MissingBuiltins() []BuiltinPluginInfo {
	m.mu.RLock()
	installed := make(map[string]struct{}, len(m.records))
	for _, rec := range m.records {
		installed[rec.ID] = struct{}{}
	}
	m.mu.RUnlock()

	out := make([]BuiltinPluginInfo, 0, len(builtinPlugins()))
	for _, builtin := range builtinPlugins() {
		if _, ok := installed[builtin.ID]; ok {
			continue
		}
		item := BuiltinPluginInfo{
			ID:       builtin.ID,
			Name:     fallbackPluginName(builtin.FileName, builtin.ID),
			Version:  builtin.Version,
			FileName: builtin.FileName,
		}
		rt, err := compilePluginRuntime(builtin.ID, item.Name, builtin.Script, m.logger, nil)
		if err == nil && rt != nil {
			if rt.meta.Name != "" {
				item.Name = rt.meta.Name
			}
			if rt.meta.Version != "" {
				item.Version = rt.meta.Version
			}
			if rt.meta.Description != "" {
				item.Description = rt.meta.Description
			}
		}
		out = append(out, item)
	}
	return out
}

// RestoreBuiltin reinstalls a bundled plugin that was deleted. It starts
// disabled, matching the initial bundled plugin state, and keeps the built-in
// plugin order relative to other built-ins and user plugins. Restoring an
// already installed built-in plugin returns its current metadata unchanged.
func (m *Manager) RestoreBuiltin(id string) (PluginInfo, error) {
	id = strings.TrimSpace(id)
	builtin, ok := builtinByID(id)
	if !ok {
		return PluginInfo{}, ErrNotBuiltinPlugin
	}
	m.mu.Lock()
	defer m.mu.Unlock()

	for _, rec := range m.records {
		if rec.ID == id {
			return m.infoLocked(rec, m.runtimes[id]), nil
		}
	}

	fallback := fallbackPluginName(builtin.FileName, id)
	rt, compileErr := compilePluginRuntime(id, fallback, builtin.Script, m.logger, map[string]string{})
	if compileErr != nil {
		return PluginInfo{}, compileErr
	}
	if err := writeFileAtomic(m.scriptPath(id), []byte(builtin.Script), 0o600); err != nil {
		return PluginInfo{}, err
	}
	now := m.now()
	rec := &pluginRecord{
		ID:             id,
		FileName:       builtin.FileName,
		Enabled:        false,
		VariableValues: map[string]string{},
		InstalledAt:    now,
		UpdatedAt:      now,
	}

	oldRecords := append([]*pluginRecord(nil), m.records...)
	_, seededBefore := m.seededBuiltins[id]
	restoredOrder, _ := builtinOrder(id)
	insertAt := len(m.records)
	for i, existing := range m.records {
		if order, isBuiltin := builtinOrder(existing.ID); isBuiltin && order > restoredOrder {
			insertAt = i
			break
		}
	}
	if insertAt == len(m.records) {
		for i, existing := range m.records {
			if _, isBuiltin := builtinByID(existing.ID); !isBuiltin {
				insertAt = i
				break
			}
		}
	}
	next := make([]*pluginRecord, 0, len(m.records)+1)
	next = append(next, m.records[:insertAt]...)
	next = append(next, rec)
	next = append(next, m.records[insertAt:]...)
	m.records = next
	m.runtimes[id] = rt
	m.seededBuiltins[id] = struct{}{}

	if err := m.saveIndexLocked(); err != nil {
		m.records = oldRecords
		delete(m.runtimes, id)
		if !seededBefore {
			delete(m.seededBuiltins, id)
		}
		_ = os.Remove(m.scriptPath(id))
		return PluginInfo{}, err
	}
	m.logger.Info("已恢复内置语音插件（默认未启用）", "id", id, "name", rec.FileName)
	return m.infoLocked(rec, rt), nil
}

// RestoreMissingBuiltins restores every bundled plugin that is not currently
// installed and returns the newly restored plugins.
func (m *Manager) RestoreMissingBuiltins() []PluginInfo {
	missing := m.MissingBuiltins()
	restored := make([]PluginInfo, 0, len(missing))
	for _, item := range missing {
		info, err := m.RestoreBuiltin(item.ID)
		if err != nil {
			m.logger.Warn("恢复内置语音插件失败", "id", item.ID, "error", err.Error())
			continue
		}
		restored = append(restored, info)
	}
	return restored
}

// seedBuiltins installs any bundled plugin that has never been seeded into the
// current data directory. Built-in plugins start disabled and are only seeded
// once, so deleting one does not resurrect it on the next startup.
func (m *Manager) seedBuiltins() {
	m.mu.Lock()
	defer m.mu.Unlock()

	changed := false
	for _, builtin := range builtinPlugins() {
		if _, ok := m.seededBuiltins[builtin.ID]; ok {
			continue
		}
		exists := false
		for _, rec := range m.records {
			if rec.ID == builtin.ID {
				exists = true
				break
			}
		}
		if !exists {
			if err := writeFileAtomic(m.scriptPath(builtin.ID), []byte(builtin.Script), 0o600); err != nil {
				m.logger.Warn("写入内置语音插件脚本失败", "id", builtin.ID, "error", err.Error())
				continue
			}
			now := m.now()
			rec := &pluginRecord{
				ID:             builtin.ID,
				FileName:       builtin.FileName,
				Enabled:        false,
				VariableValues: map[string]string{},
				InstalledAt:    now,
				UpdatedAt:      now,
			}
			m.records = append(m.records, rec)
			m.runtimes[rec.ID] = m.loadRuntime(rec)
			m.logger.Info("已内置语音插件（默认未启用）", "id", builtin.ID, "name", builtin.FileName)
		}
		m.seededBuiltins[builtin.ID] = struct{}{}
		changed = true
	}
	if !changed {
		return
	}
	if err := m.saveIndexLocked(); err != nil {
		m.logger.Warn("保存内置语音插件索引失败", "error", err.Error())
	}
}
