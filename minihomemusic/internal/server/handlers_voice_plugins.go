package server

import (
	"context"
	"errors"
	"io"
	"net/http"
	"path/filepath"
	"strings"
	"time"

	"minihomemusic/internal/auditlog"
	"minihomemusic/internal/model"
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

func (s *Server) handleVoicePluginsList(w http.ResponseWriter, _ *http.Request) {
	if s.voicePlugins == nil {
		writeError(w, http.StatusServiceUnavailable, "语音插件系统不可用")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"plugins": s.voicePlugins.List()})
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
		ID       string `json:"id"`
		FileName string `json:"file_name"`
		Script   string `json:"script"`
		Enabled  *bool  `json:"enabled"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	info, err := s.voicePlugins.Save(body.ID, body.FileName, body.Script, body.Enabled)
	if err != nil {
		s.logger.Warn("保存语音插件失败", "id", body.ID, "file", body.FileName, "error", err.Error())
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "voice_save",
			Status:  auditlog.StatusFailure,
			Message: "保存语音插件失败：" + err.Error(),
			Meta:    map[string]any{"plugin_id": strings.TrimSpace(body.ID), "file_name": body.FileName, "error": err.Error()},
		})
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	s.logger.Info("语音插件已保存", "id", info.ID, "name", info.Name, "enabled", info.Enabled, "commands", len(info.Commands))
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypePlugin,
		Action:  "voice_save",
		Status:  auditlog.StatusSuccess,
		Message: "保存语音插件：" + info.Name,
		Meta:    map[string]any{"plugin_id": info.ID, "name": info.Name, "file_name": info.FileName, "commands": len(info.Commands), "enabled": info.Enabled},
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
		s.logger.Warn("上传语音插件失败", "filename", header.Filename, "error", err.Error())
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "voice_upload",
			Status:  auditlog.StatusFailure,
			Message: "上传语音插件失败：" + err.Error(),
			Meta:    map[string]any{"file_name": header.Filename, "error": err.Error()},
		})
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	s.logger.Info("已上传语音插件", "id", info.ID, "name", info.Name, "filename", info.FileName, "commands", len(info.Commands))
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypePlugin,
		Action:  "voice_upload",
		Status:  auditlog.StatusSuccess,
		Message: "上传语音插件：" + info.Name,
		Meta:    map[string]any{"plugin_id": info.ID, "name": info.Name, "file_name": info.FileName, "commands": len(info.Commands)},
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
	info, err := s.voicePlugins.Toggle(id, body.Enabled)
	if err != nil {
		reason := "error"
		if errors.Is(err, voiceplugins.ErrPluginNotFound) {
			reason = "plugin_not_found"
			s.recordAudit(r, auditlog.Entry{
				Type:    auditlog.TypePlugin,
				Action:  "voice_toggle",
				Status:  auditlog.StatusFailure,
				Message: "启用/停用语音插件失败：" + err.Error(),
				Meta:    map[string]any{"plugin_id": id, "enabled": body.Enabled, "reason": reason, "error": err.Error()},
			})
			writeError(w, http.StatusNotFound, err.Error())
			return
		}
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "voice_toggle",
			Status:  auditlog.StatusFailure,
			Message: "启用/停用语音插件失败：" + err.Error(),
			Meta:    map[string]any{"plugin_id": id, "enabled": body.Enabled, "reason": reason, "error": err.Error()},
		})
		writeError(w, http.StatusBadRequest, err.Error())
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
		Message: verb + "语音插件：" + info.Name,
		Meta:    map[string]any{"plugin_id": info.ID, "name": info.Name, "enabled": info.Enabled},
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
	info, err := s.voicePlugins.SetVariables(id, body.Variables)
	if err != nil {
		reason := "error"
		if errors.Is(err, voiceplugins.ErrPluginNotFound) {
			reason = "plugin_not_found"
		}
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "voice_variables",
			Status:  auditlog.StatusFailure,
			Message: "更新语音插件配置失败：" + err.Error(),
			Meta:    map[string]any{"plugin_id": id, "keys": keys, "reason": reason, "error": err.Error()},
		})
		if errors.Is(err, voiceplugins.ErrPluginNotFound) {
			writeError(w, http.StatusNotFound, err.Error())
			return
		}
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	s.logger.Info("语音插件配置已更新", "id", info.ID, "name", info.Name, "variables", len(body.Variables))
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypePlugin,
		Action:  "voice_variables",
		Status:  auditlog.StatusSuccess,
		Message: "更新语音插件配置：" + info.Name,
		Meta:    map[string]any{"plugin_id": info.ID, "name": info.Name, "keys": keys},
	})
	writeJSON(w, http.StatusOK, map[string]any{"plugin": info})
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
	ctx, cancel := context.WithTimeout(r.Context(), 60*time.Second)
	defer cancel()
	result, err := s.voicePlugins.RunConfigAction(ctx, body.ID, body.Action, body.Params)
	if err != nil {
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
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "voice_action",
			Status:  auditlog.StatusFailure,
			Message: "执行语音插件操作失败：" + id + "/" + action,
			Meta:    map[string]any{"plugin_id": id, "action": action, "reason": reason, "error": err.Error()},
		})
		writeError(w, status, err.Error())
		return
	}
	name := id
	if info, ok := s.voicePlugins.Get(id); ok && strings.TrimSpace(info.Name) != "" {
		name = info.Name
	}
	s.logger.Info("执行语音插件配置操作", "id", id, "action", action)
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypePlugin,
		Action:  "voice_action",
		Status:  auditlog.StatusSuccess,
		Message: "执行语音插件操作：" + name + "/" + action,
		Meta:    map[string]any{"plugin_id": id, "name": name, "action": action},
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
	if err := s.voicePlugins.Remove(id); err != nil {
		reason := "error"
		if errors.Is(err, voiceplugins.ErrPluginNotFound) {
			reason = "plugin_not_found"
			s.recordAudit(r, auditlog.Entry{
				Type:    auditlog.TypePlugin,
				Action:  "voice_remove",
				Status:  auditlog.StatusFailure,
				Message: "移除语音插件失败：" + err.Error(),
				Meta:    map[string]any{"plugin_id": id, "reason": reason, "error": err.Error()},
			})
			writeError(w, http.StatusNotFound, err.Error())
			return
		}
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "voice_remove",
			Status:  auditlog.StatusFailure,
			Message: "移除语音插件失败：" + err.Error(),
			Meta:    map[string]any{"plugin_id": id, "reason": reason, "error": err.Error()},
		})
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	s.logger.Info("已移除语音插件", "id", id)
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypePlugin,
		Action:  "voice_remove",
		Status:  auditlog.StatusSuccess,
		Message: "移除语音插件：" + id,
		Meta:    map[string]any{"plugin_id": id},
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
	s.logger.Info("测试语音插件指令", "query", query, "matched", res.Matched, "plugin_id", res.PluginID, "command_id", res.CommandID, "error", res.Error)
	writeJSON(w, http.StatusOK, res)
}

func (s *Server) runVoicePluginQuery(ctx context.Context, device model.Device, query string) (result string, err error, matched bool) {
	if s.voicePlugins == nil {
		return "", nil, false
	}
	res, runErr := s.voicePlugins.Run(ctx, query, voiceDeviceInfo(device), voiceplugins.RunOptions{})
	if runErr != nil {
		s.logger.Warn("执行语音插件失败", "did", device.DID, "error", runErr.Error())
		return "", runErr, true
	}
	if !res.Matched {
		return "", nil, false
	}
	s.logger.Info("语音插件指令匹配",
		"did", device.DID,
		"plugin_id", res.PluginID,
		"plugin", res.PluginName,
		"command_id", res.CommandID,
	)
	if res.Error != "" {
		return "", errors.New(res.Error), true
	}
	return res.Result, nil, true
}
