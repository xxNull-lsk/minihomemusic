package voiceplugins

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
	Script   string
}

func builtinPlugins() []builtinPlugin {
	return []builtinPlugin{
		{
			ID:       BuiltinHomeAssistantID,
			FileName: "home-assistant.js",
			Script:   string(HomeAssistantVoicePlugin()),
		},
		{
			ID:       BuiltinNexhomeID,
			FileName: "nexhome.js",
			Script:   string(NexhomeVoicePlugin()),
		},
		{
			ID:       BuiltinMijiaID,
			FileName: "mijia.js",
			Script:   string(MijiaVoicePlugin()),
		},
	}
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
