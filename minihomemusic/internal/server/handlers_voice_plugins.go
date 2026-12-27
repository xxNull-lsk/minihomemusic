package server

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"path/filepath"
	"sort"
	"strings"
	"time"

	"minihomemusic/internal/auditlog"
	"minihomemusic/internal/model"
	"minihomemusic/internal/redact"
	"minihomemusic/internal/voiceplugins"
)

func voiceDeviceInfo(device model.Device) voiceplugins.DeviceInfo {
	return voiceplugins.DeviceInfo{
		DID:      device.DID,
		DeviceID: device.DeviceID,
		Name:     device.Name,
		Hardware: device.Hardware,
	}
}

func voicePluginLabel(info voiceplugins.PluginInfo) string {
	name := strings.TrimSpace(info.Name)
	if name == "" {
		name = info.ID
	}
	version := strings.TrimSpace(info.Version)
	if version == "" {
		return name
	}
	if !strings.HasPrefix(version, "v") && !strings.HasPrefix(version, "V") {
		version = "v" + version
	}
	return name + "（" + version + "）"
}

// voicePluginAuditMeta returns identifying metadata for an audit entry. It
// deliberately omits script content and configured variable values.
func voicePluginAuditMeta(info voiceplugins.PluginInfo) map[string]any {
	meta := map[string]any{
		"plugin_id": info.ID,
		"enabled":   info.Enabled,
		"commands":  len(info.Commands),
	}
	if info.Name != "" {
		meta["name"] = info.Name
	}
	if info.Version != "" {
		meta["version"] = info.Version
	}
	if info.Builtin {
		meta["builtin"] = true
		if info.BuiltinVersion != "" {
			meta["builtin_version"] = info.BuiltinVersion
		}
	}
	if info.UpdateAvailable && info.LatestVersion != "" {
		meta["update_available_version"] = info.LatestVersion
	}
	if info.UpdateCheckURL != "" {
		meta["update_check_url"] = redact.URL(info.UpdateCheckURL)
	}
	if info.Author != "" {
		meta["author"] = info.Author
	}
	if info.Description != "" {
		meta["description"] = info.Description
	}
	if info.FileName != "" {
		meta["file_name"] = info.FileName
	}
	if len(info.Commands) > 0 {
		ids := make([]string, 0, len(info.Commands))
		for _, command := range info.Commands {
			if id := strings.TrimSpace(command.ID); id != "" {
				ids = append(ids, id)
			}
		}
		if len(ids) > 0 {
			meta["command_ids"] = ids
		}
	}
	if len(info.Variables) > 0 {
		keys := make([]string, 0, len(info.Variables))
		for _, variable := range info.Variables {
			if key := strings.TrimSpace(variable.Key); key != "" {
				keys = append(keys, key)
			}
		}
		if len(keys) > 0 {
			meta["variable_keys"] = keys
		}
	}
	if len(info.VariableValues) > 0 {
		meta["configured_variables"] = len(info.VariableValues)
	}
	if len(info.ConfigActions) > 0 {
		meta["config_actions"] = append([]string(nil), info.ConfigActions...)
	}
	if !info.InstalledAt.IsZero() {
		meta["installed_at"] = info.InstalledAt.Format(time.RFC3339)
	}
	if !info.UpdatedAt.IsZero() {
		meta["updated_at"] = info.UpdatedAt.Format(time.RFC3339)
	}
	if info.Error != "" {
		meta["plugin_error"] = info.Error
	}
	return meta
}

func (s *Server) handleVoicePluginsList(w http.ResponseWriter, _ *http.Request) {
	if s.voicePlugins == nil {
		writeError(w, http.StatusServiceUnavailable, "语音插件系统不可用")
		return
	}
	payload := map[string]any{"plugins": s.voicePlugins.List()}
	if missing := s.voicePlugins.MissingBuiltins(); len(missing) > 0 {
		payload["missing_builtins"] = missing
	}
	writeJSON(w, http.StatusOK, payload)
}

func (s *Server) handleVoicePluginSharedGet(w http.ResponseWriter, _ *http.Request) {
	if s.voicePlugins == nil {
		writeError(w, http.StatusServiceUnavailable, "语音插件系统不可用")
		return
	}
	writeJSON(w, http.StatusOK, s.voicePlugins.SharedConfig())
}

func (s *Server) handleVoicePluginSharedSave(w http.ResponseWriter, r *http.Request) {
	if s.voicePlugins == nil {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "voice_shared_save",
			Status:  auditlog.StatusFailure,
			Message: "保存跨插件语音配置失败：语音插件系统不可用",
			Meta:    map[string]any{"reason": "plugins_unavailable"},
		})
		writeError(w, http.StatusServiceUnavailable, "语音插件系统不可用")
		return
	}
	var body voiceplugins.SharedConfig
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	saved, err := s.voicePlugins.SetSharedConfig(body)
	if err != nil {
		redactedErr := redact.Text(err.Error())
		s.logger.Warn("保存跨插件语音配置失败", "error", redactedErr)
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "voice_shared_save",
			Status:  auditlog.StatusFailure,
			Message: "保存跨插件语音配置失败：" + redactedErr,
			Meta: map[string]any{
				"groups": len(body.Groups), "scenes": len(body.Scenes), "error": redactedErr,
			},
		})
		writeError(w, http.StatusBadRequest, redactedErr)
		return
	}
	groupNames := make([]string, 0, len(saved.Groups))
	for _, group := range saved.Groups {
		groupNames = append(groupNames, group.Name)
	}
	sceneNames := make([]string, 0, len(saved.Scenes))
	for _, scene := range saved.Scenes {
		sceneNames = append(sceneNames, scene.Name)
	}
	s.logger.Info("跨插件语音配置已保存", "groups", len(saved.Groups), "scenes", len(saved.Scenes))
	s.recordAudit(r, auditlog.Entry{
		Type:   auditlog.TypePlugin,
		Action: "voice_shared_save",
		Status: auditlog.StatusSuccess,
		Message: fmt.Sprintf("保存跨插件语音配置：%d 个设备组，%d 个情景模式",
			len(saved.Groups), len(saved.Scenes)),
		Meta: map[string]any{
			"groups":      len(saved.Groups),
			"scenes":      len(saved.Scenes),
			"group_names": groupNames,
			"scene_names": sceneNames,
		},
	})
	writeJSON(w, http.StatusOK, saved)
}

func (s *Server) handleVoicePluginSave(w http.ResponseWriter, r *http.Request) {
	if s.voicePlugins == nil {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "voice_save",
			Status:  auditlog.StatusFailure,
			Message: "保存语音插件失败：语音插件系统不可用",
			Meta:    map[string]any{"reason": "plugins_unavailable"},
		})
		writeError(w, http.StatusServiceUnavailable, "语音插件系统不可用")
		return
	}
	var body struct {
		ID             string  `json:"id"`
		FileName       string  `json:"file_name"`
		Script         string  `json:"script"`
		Enabled        *bool   `json:"enabled"`
		UpdateCheckURL *string `json:"update_check_url"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	id := strings.TrimSpace(body.ID)
	previous, hasPrevious := voiceplugins.PluginInfo{}, false
	if id != "" {
		previous, hasPrevious = s.voicePlugins.Get(id)
	}
	info, err := s.voicePlugins.SavePlugin(id, body.FileName, body.Script, body.Enabled, body.UpdateCheckURL)
	if err != nil {
		redactedErr := redact.Text(err.Error())
		s.logger.Warn("保存语音插件失败", "id", id, "file", body.FileName, "error", redactedErr)
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "voice_save",
			Status:  auditlog.StatusFailure,
			Message: "保存语音插件失败：" + redactedErr,
			Meta:    map[string]any{"plugin_id": id, "file_name": body.FileName, "error": redactedErr},
		})
		writeError(w, http.StatusBadRequest, redactedErr)
		return
	}
	s.logger.Info("语音插件已保存", "id", info.ID, "name", info.Name, "enabled", info.Enabled, "commands", len(info.Commands))
	saveMeta := voicePluginAuditMeta(info)
	saveMeta["script_bytes"] = len(body.Script)
	if hasPrevious {
		saveMeta["mode"] = "update"
		saveMeta["previous_version"] = previous.Version
	} else {
		saveMeta["mode"] = "create"
	}
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypePlugin,
		Action:  "voice_save",
		Status:  auditlog.StatusSuccess,
		Message: "保存语音插件：" + voicePluginLabel(info),
		Meta:    saveMeta,
	})
	writeJSON(w, http.StatusOK, map[string]any{"plugin": info})
}

func (s *Server) handleVoicePluginUpload(w http.ResponseWriter, r *http.Request) {
	if s.voicePlugins == nil {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "voice_upload",
			Status:  auditlog.StatusFailure,
			Message: "上传语音插件失败：语音插件系统不可用",
			Meta:    map[string]any{"reason": "plugins_unavailable"},
		})
		writeError(w, http.StatusServiceUnavailable, "语音插件系统不可用")
		return
	}
	r.Body = http.MaxBytesReader(w, r.Body, 2<<20)
	if err := r.ParseMultipartForm(1 << 20); err != nil {
		writeError(w, http.StatusBadRequest, "解析上传文件失败: "+err.Error())
		return
	}
	file, header, err := r.FormFile("file")
	if err != nil {
		writeError(w, http.StatusBadRequest, "请选择要上传的语音插件脚本文件")
		return
	}
	defer file.Close()
	ext := strings.ToLower(filepath.Ext(header.Filename))
	if ext != ".js" && ext != ".cjs" {
		writeError(w, http.StatusBadRequest, "仅支持上传 .js 或 .cjs 语音插件脚本")
		return
	}
	data, err := io.ReadAll(io.LimitReader(file, voiceplugins.MaxScriptBytes+1))
	if err != nil {
		writeError(w, http.StatusBadRequest, "读取上传脚本失败: "+err.Error())
		return
	}
	if len(data) > voiceplugins.MaxScriptBytes {
		writeError(w, http.StatusBadRequest, "语音插件脚本过大（最多 256 KB）")
		return
	}
	info, err := s.voicePlugins.Save("", header.Filename, string(data), nil)
	if err != nil {
		redactedErr := redact.Text(err.Error())
		s.logger.Warn("上传语音插件失败", "filename", header.Filename, "error", redactedErr)
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "voice_upload",
			Status:  auditlog.StatusFailure,
			Message: "上传语音插件失败：" + redactedErr,
			Meta:    map[string]any{"file_name": header.Filename, "error": redactedErr},
		})
		writeError(w, http.StatusBadRequest, redactedErr)
		return
	}
	s.logger.Info("已上传语音插件", "id", info.ID, "name", info.Name, "filename", info.FileName, "commands", len(info.Commands))
	uploadMeta := voicePluginAuditMeta(info)
	uploadMeta["script_bytes"] = len(data)
	if header.Filename != "" {
		uploadMeta["filename"] = header.Filename
	}
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypePlugin,
		Action:  "voice_upload",
		Status:  auditlog.StatusSuccess,
		Message: "上传语音插件：" + voicePluginLabel(info),
		Meta:    uploadMeta,
	})
	writeJSON(w, http.StatusOK, map[string]any{"plugin": info})
}

func (s *Server) handleVoicePluginRestore(w http.ResponseWriter, r *http.Request) {
	if s.voicePlugins == nil {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "voice_restore",
			Status:  auditlog.StatusFailure,
			Message: "恢复内置语音插件失败：语音插件系统不可用",
			Meta:    map[string]any{"reason": "plugins_unavailable"},
		})
		writeError(w, http.StatusServiceUnavailable, "语音插件系统不可用")
		return
	}
	var body struct {
		ID string `json:"id"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	id := strings.TrimSpace(body.ID)
	if id == "" {
		restored := s.voicePlugins.RestoreMissingBuiltins()
		names := make([]string, 0, len(restored))
		for _, info := range restored {
			names = append(names, info.Name)
		}
		s.logger.Info("已恢复缺失的内置语音插件", "count", len(restored), "names", names)
		message := "恢复内置语音插件：没有缺失的内置插件"
		if len(restored) > 0 {
			message = fmt.Sprintf("恢复内置语音插件：%d 个（%s）", len(restored), strings.Join(names, "、"))
		}
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "voice_restore",
			Status:  auditlog.StatusSuccess,
			Message: message,
			Meta:    map[string]any{"count": len(restored), "names": names},
		})
		writeJSON(w, http.StatusOK, map[string]any{"plugins": restored})
		return
	}

	info, err := s.voicePlugins.RestoreBuiltin(id)
	if err != nil {
		redactedErr := redact.Text(err.Error())
		status := http.StatusBadRequest
		reason := "error"
		if errors.Is(err, voiceplugins.ErrNotBuiltinPlugin) {
			reason = "not_builtin"
		}
		s.logger.Warn("恢复内置语音插件失败", "id", id, "error", redactedErr)
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "voice_restore",
			Status:  auditlog.StatusFailure,
			Message: "恢复内置语音插件失败：" + redactedErr,
			Meta:    map[string]any{"plugin_id": id, "reason": reason, "error": redactedErr},
		})
		writeError(w, status, redactedErr)
		return
	}
	s.logger.Info("已恢复内置语音插件", "id", info.ID, "name", info.Name, "version", info.Version)
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypePlugin,
		Action:  "voice_restore",
		Status:  auditlog.StatusSuccess,
		Message: "恢复内置语音插件：" + voicePluginLabel(info),
		Meta:    voicePluginAuditMeta(info),
	})
	writeJSON(w, http.StatusOK, map[string]any{"plugin": info})
}

func (s *Server) handleVoicePluginCheckUpdate(w http.ResponseWriter, r *http.Request) {
	if s.voicePlugins == nil {
		writeError(w, http.StatusServiceUnavailable, "语音插件系统不可用")
		return
	}
	var body struct {
		ID string `json:"id"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	id := strings.TrimSpace(body.ID)
	if id == "" {
		writeError(w, http.StatusBadRequest, "缺少语音插件 ID")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 35*time.Second)
	defer cancel()
	result, err := s.voicePlugins.CheckUpdate(ctx, id)
	if err != nil {
		redactedErr := redact.Text(err.Error())
		switch {
		case errors.Is(err, voiceplugins.ErrPluginNotFound):
			writeError(w, http.StatusNotFound, redactedErr)
		case errors.Is(err, voiceplugins.ErrUpdateCheckURLMissing):
			writeError(w, http.StatusBadRequest, redactedErr)
		default:
			writeError(w, http.StatusBadGateway, redactedErr)
		}
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (s *Server) handleVoicePluginUpgrade(w http.ResponseWriter, r *http.Request) {
	if s.voicePlugins == nil {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "voice_upgrade",
			Status:  auditlog.StatusFailure,
			Message: "升级语音插件失败：语音插件系统不可用",
			Meta:    map[string]any{"reason": "plugins_unavailable"},
		})
		writeError(w, http.StatusServiceUnavailable, "语音插件系统不可用")
		return
	}
	var body struct {
		ID string `json:"id"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	id := strings.TrimSpace(body.ID)
	previous, hasPrevious := s.voicePlugins.Get(id)
	ctx, cancel := context.WithTimeout(r.Context(), 45*time.Second)
	defer cancel()
	info, err := s.voicePlugins.Upgrade(ctx, id)
	if err != nil {
		redactedErr := redact.Text(err.Error())
		status := http.StatusBadGateway
		reason := "error"
		switch {
		case errors.Is(err, voiceplugins.ErrPluginNotFound):
			reason = "plugin_not_found"
			status = http.StatusNotFound
		case errors.Is(err, voiceplugins.ErrUpdateCheckURLMissing):
			reason = "update_check_url_missing"
			status = http.StatusBadRequest
		case errors.Is(err, voiceplugins.ErrNoUpdateAvailable):
			reason = "no_update"
			status = http.StatusBadRequest
		}
		failureMeta := map[string]any{"plugin_id": id, "reason": reason, "error": redactedErr}
		if hasPrevious {
			failureMeta["name"] = previous.Name
			failureMeta["version"] = previous.Version
		}
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "voice_upgrade",
			Status:  auditlog.StatusFailure,
			Message: "升级语音插件失败：" + redactedErr,
			Meta:    failureMeta,
		})
		writeError(w, status, redactedErr)
		return
	}
	s.logger.Info("已升级语音插件", "id", info.ID, "name", info.Name, "from", previous.Version, "to", info.Version)
	upgradeMeta := voicePluginAuditMeta(info)
	if hasPrevious {
		upgradeMeta["previous_version"] = previous.Version
	}
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypePlugin,
		Action:  "voice_upgrade",
		Status:  auditlog.StatusSuccess,
		Message: "升级语音插件：" + voicePluginLabel(info),
		Meta:    upgradeMeta,
	})
	writeJSON(w, http.StatusOK, map[string]any{"plugin": info})
}

func (s *Server) handleVoicePluginToggle(w http.ResponseWriter, r *http.Request) {
	if s.voicePlugins == nil {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "voice_toggle",
			Status:  auditlog.StatusFailure,
			Message: "启用/停用语音插件失败：语音插件系统不可用",
			Meta:    map[string]any{"reason": "plugins_unavailable"},
		})
		writeError(w, http.StatusServiceUnavailable, "语音插件系统不可用")
		return
	}
	var body struct {
		ID      string `json:"id"`
		Enabled bool   `json:"enabled"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	id := strings.TrimSpace(body.ID)
	previous, hasPrevious := s.voicePlugins.Get(id)
	info, err := s.voicePlugins.Toggle(id, body.Enabled)
	if err != nil {
		redactedErr := redact.Text(err.Error())
		reason := "error"
		if errors.Is(err, voiceplugins.ErrPluginNotFound) {
			reason = "plugin_not_found"
			s.recordAudit(r, auditlog.Entry{
				Type:    auditlog.TypePlugin,
				Action:  "voice_toggle",
				Status:  auditlog.StatusFailure,
				Message: "启用/停用语音插件失败：" + redactedErr,
				Meta:    map[string]any{"plugin_id": id, "enabled": body.Enabled, "reason": reason, "error": redactedErr},
			})
			writeError(w, http.StatusNotFound, redactedErr)
			return
		}
		failureMeta := map[string]any{"plugin_id": id, "enabled": body.Enabled, "reason": reason, "error": redactedErr}
		if hasPrevious {
			failureMeta["name"] = previous.Name
			failureMeta["version"] = previous.Version
		}
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "voice_toggle",
			Status:  auditlog.StatusFailure,
			Message: "启用/停用语音插件失败：" + redactedErr,
			Meta:    failureMeta,
		})
		writeError(w, http.StatusBadRequest, redactedErr)
		return
	}
	s.logger.Info("语音插件状态已更新", "id", info.ID, "name", info.Name, "enabled", info.Enabled)
	verb := "停用"
	if info.Enabled {
		verb = "启用"
	}
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypePlugin,
		Action:  "voice_toggle",
		Status:  auditlog.StatusSuccess,
		Message: verb + "语音插件：" + voicePluginLabel(info),
		Meta:    voicePluginAuditMeta(info),
	})
	writeJSON(w, http.StatusOK, map[string]any{"plugin": info})
}

func (s *Server) handleVoicePluginVariables(w http.ResponseWriter, r *http.Request) {
	if s.voicePlugins == nil {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "voice_variables",
			Status:  auditlog.StatusFailure,
			Message: "更新语音插件配置失败：语音插件系统不可用",
			Meta:    map[string]any{"reason": "plugins_unavailable"},
		})
		writeError(w, http.StatusServiceUnavailable, "语音插件系统不可用")
		return
	}
	var body struct {
		ID        string            `json:"id"`
		Variables map[string]string `json:"variables"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	id := strings.TrimSpace(body.ID)
	keys := sortedVariableKeys(body.Variables)
	previous, hasPrevious := s.voicePlugins.Get(id)
	changedKeys := make([]string, 0, len(keys))
	if hasPrevious {
		for _, key := range keys {
			if previous.VariableValues[key] != body.Variables[key] {
				changedKeys = append(changedKeys, key)
			}
		}
	} else {
		changedKeys = append(changedKeys, keys...)
	}
	info, err := s.voicePlugins.SetVariables(id, body.Variables)
	if err != nil {
		redactedErr := redact.Text(err.Error())
		reason := "error"
		if errors.Is(err, voiceplugins.ErrPluginNotFound) {
			reason = "plugin_not_found"
		}
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "voice_variables",
			Status:  auditlog.StatusFailure,
			Message: "更新语音插件配置失败：" + redactedErr,
			Meta:    map[string]any{"plugin_id": id, "keys": keys, "reason": reason, "error": redactedErr},
		})
		if errors.Is(err, voiceplugins.ErrPluginNotFound) {
			writeError(w, http.StatusNotFound, redactedErr)
			return
		}
		writeError(w, http.StatusBadRequest, redactedErr)
		return
	}
	s.logger.Info("语音插件配置已更新", "id", info.ID, "name", info.Name, "variables", len(body.Variables))
	variableMeta := voicePluginAuditMeta(info)
	variableMeta["keys"] = keys
	variableMeta["changed_keys"] = changedKeys
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypePlugin,
		Action:  "voice_variables",
		Status:  auditlog.StatusSuccess,
		Message: "更新语音插件配置：" + voicePluginLabel(info),
		Meta:    variableMeta,
	})
	writeJSON(w, http.StatusOK, map[string]any{"plugin": info})
}

func sortedParamKeys(values map[string]any) []string {
	keys := make([]string, 0, len(values))
	for key := range values {
		keys = append(keys, key)
	}
	sort.Strings(keys)
	return keys
}

func (s *Server) handleVoicePluginAction(w http.ResponseWriter, r *http.Request) {
	if s.voicePlugins == nil {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "voice_action",
			Status:  auditlog.StatusFailure,
			Message: "执行语音插件操作失败：语音插件系统不可用",
			Meta:    map[string]any{"reason": "plugins_unavailable"},
		})
		writeError(w, http.StatusServiceUnavailable, "语音插件系统不可用")
		return
	}
	var body struct {
		ID     string         `json:"id"`
		Action string         `json:"action"`
		Params map[string]any `json:"params"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	id := strings.TrimSpace(body.ID)
	action := strings.TrimSpace(body.Action)
	paramKeys := sortedParamKeys(body.Params)
	ctx, cancel := context.WithTimeout(r.Context(), 60*time.Second)
	defer cancel()
	result, err := s.voicePlugins.RunConfigAction(ctx, body.ID, body.Action, body.Params)
	if err != nil {
		redactedErr := redact.Text(err.Error())
		reason := "error"
		status := http.StatusBadGateway
		switch {
		case errors.Is(err, voiceplugins.ErrPluginNotFound):
			reason = "plugin_not_found"
			status = http.StatusNotFound
		case errors.Is(err, voiceplugins.ErrConfigActionNotFound):
			reason = "action_not_found"
			status = http.StatusBadRequest
		}
		failureMeta := map[string]any{
			"plugin_id": id, "action": action, "reason": reason,
			"param_keys": paramKeys, "error": redactedErr,
		}
		if info, ok := s.voicePlugins.Get(id); ok {
			failureMeta["name"] = info.Name
			failureMeta["version"] = info.Version
		}
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "voice_action",
			Status:  auditlog.StatusFailure,
			Message: "执行语音插件操作失败：" + id + "/" + action,
			Meta:    failureMeta,
		})
		writeError(w, status, redactedErr)
		return
	}
	name := id
	actionMeta := map[string]any{"plugin_id": id, "action": action, "param_keys": paramKeys}
	if info, ok := s.voicePlugins.Get(id); ok {
		if strings.TrimSpace(info.Name) != "" {
			name = info.Name
		}
		actionMeta = voicePluginAuditMeta(info)
		actionMeta["action"] = action
		actionMeta["param_keys"] = paramKeys
	} else {
		actionMeta["name"] = name
	}
	s.logger.Info("执行语音插件配置操作", "id", id, "action", action)
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypePlugin,
		Action:  "voice_action",
		Status:  auditlog.StatusSuccess,
		Message: "执行语音插件操作：" + name + "/" + action,
		Meta:    actionMeta,
	})
	writeJSON(w, http.StatusOK, map[string]any{"result": result})
}

func (s *Server) handleVoicePluginRemove(w http.ResponseWriter, r *http.Request) {
	if s.voicePlugins == nil {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "voice_remove",
			Status:  auditlog.StatusFailure,
			Message: "移除语音插件失败：语音插件系统不可用",
			Meta:    map[string]any{"reason": "plugins_unavailable"},
		})
		writeError(w, http.StatusServiceUnavailable, "语音插件系统不可用")
		return
	}
	var body struct {
		ID string `json:"id"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	id := strings.TrimSpace(body.ID)
	info, found := s.voicePlugins.Get(id)
	auditMeta := map[string]any{"plugin_id": id}
	if found {
		auditMeta = voicePluginAuditMeta(info)
	}
	if err := s.voicePlugins.Remove(id); err != nil {
		redactedErr := redact.Text(err.Error())
		reason := "error"
		if errors.Is(err, voiceplugins.ErrPluginNotFound) {
			reason = "plugin_not_found"
			failureMeta := map[string]any{"plugin_id": id, "reason": reason, "error": redactedErr}
			s.recordAudit(r, auditlog.Entry{
				Type:    auditlog.TypePlugin,
				Action:  "voice_remove",
				Status:  auditlog.StatusFailure,
				Message: "移除语音插件失败：" + redactedErr,
				Meta:    failureMeta,
			})
			writeError(w, http.StatusNotFound, redactedErr)
			return
		}
		failureMeta := map[string]any{"plugin_id": id, "reason": reason, "error": redactedErr}
		if found {
			for key, value := range auditMeta {
				failureMeta[key] = value
			}
		}
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "voice_remove",
			Status:  auditlog.StatusFailure,
			Message: "移除语音插件失败：" + redactedErr,
			Meta:    failureMeta,
		})
		writeError(w, http.StatusBadRequest, redactedErr)
		return
	}
	s.logger.Info("已移除语音插件", "id", id)
	name := strings.TrimSpace(info.Name)
	if name == "" {
		name = id
	}
	auditMeta["removed_plugin"] = map[string]any{
		"plugin_id": id,
		"name":      name,
	}
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypePlugin,
		Action:  "voice_remove",
		Status:  auditlog.StatusSuccess,
		Message: "移除语音插件：" + name + "（" + id + "）",
		Meta:    auditMeta,
	})
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

func (s *Server) handleVoicePluginTest(w http.ResponseWriter, r *http.Request) {
	if s.voicePlugins == nil {
		writeError(w, http.StatusServiceUnavailable, "语音插件系统不可用")
		return
	}
	var body struct {
		ID    string `json:"id"`
		Query string `json:"query"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	query := strings.TrimSpace(body.Query)
	if query == "" {
		writeError(w, http.StatusBadRequest, "缺少语音文本 query")
		return
	}
	onlyID := strings.TrimSpace(body.ID)
	ctx, cancel := context.WithTimeout(r.Context(), 6*time.Minute)
	defer cancel()
	res, err := s.voicePlugins.Run(ctx, query, voiceplugins.DeviceInfo{
		DID:      "test",
		DeviceID: "test",
		Name:     "语音插件测试",
		Hardware: "test",
	}, voiceplugins.RunOptions{OnlyPluginID: onlyID, IncludeDisabled: onlyID != ""})
	if err != nil {
		if errors.Is(err, voiceplugins.ErrPluginNotFound) {
			writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	if !res.Matched {
		if onlyID != "" {
			if info, ok := s.voicePlugins.Get(onlyID); ok {
				res.PluginID = info.ID
				res.PluginName = info.Name
				if info.Error != "" {
					res.Error = info.Error
					res.Hint = "语音插件加载失败"
				} else {
					res.Hint = "该语音插件没有匹配该指令"
				}
			} else {
				writeError(w, http.StatusBadRequest, voiceplugins.ErrPluginNotFound.Error())
				return
			}
		} else {
			res.Hint = "没有匹配的已启用语音插件"
		}
	}
	s.logger.Info("测试语音插件指令", "query", redact.Text(query), "matched", res.Matched, "plugin_id", res.PluginID, "command_id", res.CommandID, "error", redact.Text(res.Error))
	writeJSON(w, http.StatusOK, res)
}

type voicePluginRunInfo struct {
	ID        string
	Name      string
	CommandID string
}

func (s *Server) runVoicePluginQuery(ctx context.Context, device model.Device, query string, onMatched func()) (result string, err error, matched bool, info voicePluginRunInfo) {
	if s.voicePlugins == nil {
		return "", nil, false, info
	}
	res, runErr := s.voicePlugins.Run(ctx, query, voiceDeviceInfo(device), voiceplugins.RunOptions{OnMatched: onMatched})
	if runErr != nil {
		redactedErr := redact.Text(runErr.Error())
		s.logger.Warn("执行语音插件失败", "did", device.DID, "error", redactedErr)
		return "", errors.New(redactedErr), true, info
	}
	if !res.Matched {
		return "", nil, false, info
	}
	info = voicePluginRunInfo{ID: res.PluginID, Name: res.PluginName, CommandID: res.CommandID}
	s.logger.Info("语音插件指令匹配",
		"did", device.DID,
		"plugin_id", res.PluginID,
		"plugin", res.PluginName,
		"command_id", res.CommandID,
	)
	if res.Error != "" {
		return "", errors.New(redact.Text(res.Error)), true, info
	}
	return res.Result, nil, true, info
}
