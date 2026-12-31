package server

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"net/http"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"minihomemusic/internal/auditlog"
	"minihomemusic/internal/model"
	"minihomemusic/internal/plugins"
	"minihomemusic/internal/redact"
)

func sortedVariableKeys(values map[string]string) []string {
	keys := make([]string, 0, len(values))
	for key := range values {
		keys = append(keys, key)
	}
	sort.Strings(keys)
	return keys
}

// musicFreePluginAuditMeta returns identifying metadata for a MusicFree
// plugin audit entry. Variable values are intentionally omitted.
func musicFreePluginAuditMeta(info plugins.PluginInfo, filename string) map[string]any {
	meta := map[string]any{
		"plugin_id": info.ID,
		"name":      info.Name,
		"platform":  info.Platform,
		"url":       redact.URL(info.URL),
		"enabled":   info.Enabled,
	}
	if info.Version != "" {
		meta["version"] = info.Version
	}
	if info.Author != "" {
		meta["author"] = info.Author
	}
	if info.Description != "" {
		meta["description"] = info.Description
	}
	if filename != "" {
		meta["filename"] = filename
	}
	if info.UploadName != "" {
		meta["upload_name"] = info.UploadName
	}
	if len(info.Methods) > 0 {
		meta["methods"] = append([]string(nil), info.Methods...)
	}
	if len(info.SupportedSearchTypes) > 0 {
		meta["supported_search_types"] = append([]string(nil), info.SupportedSearchTypes...)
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

func musicFreePluginLabel(info plugins.PluginInfo) string {
	name := strings.TrimSpace(info.Name)
	if name == "" {
		name = info.ID
	}
	parts := make([]string, 0, 2)
	if platform := strings.TrimSpace(info.Platform); platform != "" {
		parts = append(parts, platform)
	}
	if version := strings.TrimSpace(info.Version); version != "" {
		if !strings.HasPrefix(version, "v") && !strings.HasPrefix(version, "V") {
			version = "v" + version
		}
		parts = append(parts, version)
	}
	if len(parts) == 0 {
		return name
	}
	return name + "（" + strings.Join(parts, " / ") + "）"
}

func (s *Server) getPlugins() *plugins.Manager {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.plugins
}

func (s *Server) handlePluginsList(w http.ResponseWriter, _ *http.Request) {
	mgr := s.getPlugins()
	items := []plugins.PluginInfo{}
	if mgr != nil {
		items = mgr.List()
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"plugins":  items,
		"list_url": s.cfg.Get().PluginListURL,
	})
}

func (s *Server) handlePluginsStore(w http.ResponseWriter, r *http.Request) {
	mgr := s.getPlugins()
	if mgr == nil {
		writeError(w, http.StatusServiceUnavailable, "插件系统不可用")
		return
	}
	listURL := strings.TrimSpace(r.URL.Query().Get("url"))
	if listURL == "" {
		listURL = s.cfg.Get().PluginListURL
	}
	items, err := mgr.FetchStore(r.Context(), listURL)
	if err != nil {
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"url":     listURL,
		"plugins": items,
	})
}

func (s *Server) handlePluginInstall(w http.ResponseWriter, r *http.Request) {
	mgr := s.getPlugins()
	if mgr == nil {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "install",
			Status:  auditlog.StatusFailure,
			Message: "安装 MusicFree 插件失败：插件系统不可用",
			Meta:    map[string]any{"reason": "plugins_unavailable"},
		})
		writeError(w, http.StatusServiceUnavailable, "插件系统不可用")
		return
	}
	var body struct {
		URL string `json:"url"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 45*time.Second)
	defer cancel()
	info, err := mgr.Install(ctx, body.URL)
	if err != nil {
		redactedErr := redact.Text(err.Error())
		s.logger.Warn("安装 MusicFree 插件失败", "url", redact.URL(body.URL), "error", redactedErr)
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "install",
			Status:  auditlog.StatusFailure,
			Message: "安装 MusicFree 插件失败：" + redactedErr,
			Meta:    map[string]any{"url": redact.URL(body.URL), "error": redactedErr},
		})
		writeError(w, http.StatusBadRequest, redact.Text(err.Error()))
		return
	}
	s.logger.Info("已安装 MusicFree 插件", "id", info.ID, "name", info.Name, "platform", info.Platform, "version", info.Version, "url", redact.URL(info.URL))
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypePlugin,
		Action:  "install",
		Status:  auditlog.StatusSuccess,
		Message: "安装 MusicFree 插件：" + musicFreePluginLabel(info),
		Meta:    musicFreePluginAuditMeta(info, ""),
	})
	writeJSON(w, http.StatusOK, map[string]any{"plugin": info})
}

func (s *Server) handlePluginUpload(w http.ResponseWriter, r *http.Request) {
	mgr := s.getPlugins()
	if mgr == nil {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "upload",
			Status:  auditlog.StatusFailure,
			Message: "上传 MusicFree 插件失败：插件系统不可用",
			Meta:    map[string]any{"reason": "plugins_unavailable"},
		})
		writeError(w, http.StatusServiceUnavailable, "插件系统不可用")
		return
	}
	r.Body = http.MaxBytesReader(w, r.Body, 6<<20)
	if err := r.ParseMultipartForm(1 << 20); err != nil {
		writeError(w, http.StatusBadRequest, "解析上传文件失败: "+err.Error())
		return
	}
	file, header, err := r.FormFile("file")
	if err != nil {
		writeError(w, http.StatusBadRequest, "请选择要上传的插件文件")
		return
	}
	defer file.Close()
	data, err := io.ReadAll(io.LimitReader(file, 5<<20))
	if err != nil {
		writeError(w, http.StatusBadRequest, "读取上传文件失败: "+err.Error())
		return
	}
	info, err := mgr.InstallUpload(header.Filename, data)
	if err != nil {
		redactedErr := redact.Text(err.Error())
		s.logger.Warn("上传 MusicFree 插件失败", "filename", header.Filename, "error", redactedErr)
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "upload",
			Status:  auditlog.StatusFailure,
			Message: "上传 MusicFree 插件失败：" + redactedErr,
			Meta:    map[string]any{"filename": header.Filename, "error": redactedErr},
		})
		writeError(w, http.StatusBadRequest, redactedErr)
		return
	}
	s.logger.Info("已上传 MusicFree 插件", "id", info.ID, "name", info.Name, "platform", info.Platform, "version", info.Version, "filename", info.UploadName)
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypePlugin,
		Action:  "upload",
		Status:  auditlog.StatusSuccess,
		Message: "上传 MusicFree 插件：" + musicFreePluginLabel(info),
		Meta:    musicFreePluginAuditMeta(info, header.Filename),
	})
	writeJSON(w, http.StatusOK, map[string]any{"plugin": info})
}

func (s *Server) handlePluginUpdate(w http.ResponseWriter, r *http.Request) {
	mgr := s.getPlugins()
	if mgr == nil {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "update",
			Status:  auditlog.StatusFailure,
			Message: "更新 MusicFree 插件失败：插件系统不可用",
			Meta:    map[string]any{"reason": "plugins_unavailable"},
		})
		writeError(w, http.StatusServiceUnavailable, "插件系统不可用")
		return
	}
	var body struct {
		ID string `json:"id"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 45*time.Second)
	defer cancel()
	id := strings.TrimSpace(body.ID)
	previous, hasPrevious := mgr.Plugin(id)
	info, err := mgr.Update(ctx, id)
	if err != nil {
		redactedErr := redact.Text(err.Error())
		s.logger.Warn("更新 MusicFree 插件失败", "id", id, "error", redactedErr)
		failureMeta := map[string]any{"plugin_id": id, "error": redactedErr}
		if hasPrevious {
			failureMeta["name"] = previous.Name
			failureMeta["platform"] = previous.Platform
			failureMeta["version"] = previous.Version
			failureMeta["url"] = redact.URL(previous.URL)
		}
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "update",
			Status:  auditlog.StatusFailure,
			Message: "更新 MusicFree 插件失败：" + redactedErr,
			Meta:    failureMeta,
		})
		writeError(w, http.StatusBadRequest, redactedErr)
		return
	}
	s.logger.Info("已更新 MusicFree 插件", "id", info.ID, "name", info.Name, "version", info.Version)
	updateMeta := musicFreePluginAuditMeta(info, "")
	if hasPrevious {
		updateMeta["previous_version"] = previous.Version
	}
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypePlugin,
		Action:  "update",
		Status:  auditlog.StatusSuccess,
		Message: "更新 MusicFree 插件：" + musicFreePluginLabel(info),
		Meta:    updateMeta,
	})
	writeJSON(w, http.StatusOK, map[string]any{"plugin": info})
}

func (s *Server) handlePluginToggle(w http.ResponseWriter, r *http.Request) {
	mgr := s.getPlugins()
	if mgr == nil {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "toggle",
			Status:  auditlog.StatusFailure,
			Message: "启用/停用 MusicFree 插件失败：插件系统不可用",
			Meta:    map[string]any{"reason": "plugins_unavailable"},
		})
		writeError(w, http.StatusServiceUnavailable, "插件系统不可用")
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
	previous, hasPrevious := mgr.Plugin(id)
	info, err := mgr.SetEnabled(id, body.Enabled)
	if err != nil {
		redactedErr := redact.Text(err.Error())
		failureMeta := map[string]any{"plugin_id": id, "enabled": body.Enabled, "error": redactedErr}
		if hasPrevious {
			failureMeta["name"] = previous.Name
			failureMeta["platform"] = previous.Platform
			failureMeta["version"] = previous.Version
		}
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "toggle",
			Status:  auditlog.StatusFailure,
			Message: "启用/停用 MusicFree 插件失败：" + redactedErr,
			Meta:    failureMeta,
		})
		writeError(w, http.StatusBadRequest, redactedErr)
		return
	}
	s.logger.Info("MusicFree 插件状态已更新", "id", info.ID, "name", info.Name, "enabled", info.Enabled)
	verb := "停用"
	if info.Enabled {
		verb = "启用"
	}
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypePlugin,
		Action:  "toggle",
		Status:  auditlog.StatusSuccess,
		Message: verb + " MusicFree 插件：" + musicFreePluginLabel(info),
		Meta:    musicFreePluginAuditMeta(info, ""),
	})
	writeJSON(w, http.StatusOK, map[string]any{"plugin": info})
}

func (s *Server) handlePluginReorder(w http.ResponseWriter, r *http.Request) {
	mgr := s.getPlugins()
	if mgr == nil {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "reorder",
			Status:  auditlog.StatusFailure,
			Message: "调整 MusicFree 插件顺序失败：插件系统不可用",
			Meta:    map[string]any{"reason": "plugins_unavailable"},
		})
		writeError(w, http.StatusServiceUnavailable, "插件系统不可用")
		return
	}
	var body struct {
		IDs []string `json:"ids"`
	}
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	infos, err := mgr.SetOrder(body.IDs)
	if err != nil {
		redactedErr := redact.Text(err.Error())
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "reorder",
			Status:  auditlog.StatusFailure,
			Message: "调整 MusicFree 插件顺序失败：" + redactedErr,
			Meta:    map[string]any{"count": len(body.IDs), "requested_ids": body.IDs, "error": redactedErr},
		})
		writeError(w, http.StatusBadRequest, redactedErr)
		return
	}
	s.logger.Info("MusicFree 插件优先顺序已更新", "count", len(infos))
	orderedIDs := make([]string, 0, len(infos))
	orderedNames := make([]string, 0, len(infos))
	for _, info := range infos {
		orderedIDs = append(orderedIDs, info.ID)
		orderedNames = append(orderedNames, info.Name)
	}
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypePlugin,
		Action:  "reorder",
		Status:  auditlog.StatusSuccess,
		Message: fmt.Sprintf("调整 MusicFree 插件顺序（%d 个）", len(infos)),
		Meta: map[string]any{
			"count":         len(infos),
			"plugin_ids":    orderedIDs,
			"plugin_names":  orderedNames,
			"requested_ids": body.IDs,
		},
	})
	writeJSON(w, http.StatusOK, map[string]any{"plugins": infos})
}

func (s *Server) handlePluginRemove(w http.ResponseWriter, r *http.Request) {
	mgr := s.getPlugins()
	if mgr == nil {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "remove",
			Status:  auditlog.StatusFailure,
			Message: "移除 MusicFree 插件失败：插件系统不可用",
			Meta:    map[string]any{"reason": "plugins_unavailable"},
		})
		writeError(w, http.StatusServiceUnavailable, "插件系统不可用")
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
	pluginInfo, foundPlugin := mgr.Plugin(id)
	if err := mgr.Remove(id); err != nil {
		redactedErr := redact.Text(err.Error())
		failureMeta := map[string]any{"plugin_id": id, "error": redactedErr}
		if foundPlugin {
			for key, value := range musicFreePluginAuditMeta(pluginInfo, "") {
				failureMeta[key] = value
			}
		}
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "remove",
			Status:  auditlog.StatusFailure,
			Message: "移除 MusicFree 插件失败：" + redactedErr,
			Meta:    failureMeta,
		})
		writeError(w, http.StatusBadRequest, redactedErr)
		return
	}
	s.logger.Info("已移除 MusicFree 插件", "id", id)
	name := id
	removeMeta := map[string]any{"plugin_id": id}
	if foundPlugin {
		name = strings.TrimSpace(pluginInfo.Name)
		if name == "" {
			name = id
		}
		removeMeta = musicFreePluginAuditMeta(pluginInfo, "")
		removeMeta["removed_plugin"] = map[string]any{
			"plugin_id": id,
			"name":      name,
		}
	}
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypePlugin,
		Action:  "remove",
		Status:  auditlog.StatusSuccess,
		Message: "移除 MusicFree 插件：" + name + "（" + id + "）",
		Meta:    removeMeta,
	})
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

func (s *Server) handlePluginVariables(w http.ResponseWriter, r *http.Request) {
	mgr := s.getPlugins()
	if mgr == nil {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "variables",
			Status:  auditlog.StatusFailure,
			Message: "更新 MusicFree 插件变量失败：插件系统不可用",
			Meta:    map[string]any{"reason": "plugins_unavailable"},
		})
		writeError(w, http.StatusServiceUnavailable, "插件系统不可用")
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
	previous, hasPrevious := mgr.Plugin(id)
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
	info, err := mgr.SetVariables(id, body.Variables)
	if err != nil {
		redactedErr := redact.Text(err.Error())
		failureMeta := map[string]any{"plugin_id": id, "keys": keys, "error": redactedErr}
		if hasPrevious {
			failureMeta["name"] = previous.Name
			failureMeta["platform"] = previous.Platform
		}
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypePlugin,
			Action:  "variables",
			Status:  auditlog.StatusFailure,
			Message: "更新 MusicFree 插件变量失败：" + redactedErr,
			Meta:    failureMeta,
		})
		writeError(w, http.StatusBadRequest, redactedErr)
		return
	}
	s.logger.Info("MusicFree 插件变量已更新", "id", info.ID, "name", info.Name)
	variableMeta := musicFreePluginAuditMeta(info, "")
	variableMeta["keys"] = keys
	variableMeta["changed_keys"] = changedKeys
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypePlugin,
		Action:  "variables",
		Status:  auditlog.StatusSuccess,
		Message: "更新 MusicFree 插件变量：" + musicFreePluginLabel(info),
		Meta:    variableMeta,
	})
	writeJSON(w, http.StatusOK, map[string]any{"plugin": info})
}

func (s *Server) handlePluginStream(w http.ResponseWriter, r *http.Request) {
	mgr := s.getPlugins()
	if mgr == nil {
		http.Error(w, "插件系统不可用", http.StatusServiceUnavailable)
		return
	}
	pluginID := strings.TrimSpace(r.URL.Query().Get("plugin"))
	itemID := strings.TrimSpace(r.URL.Query().Get("id"))
	s.logger.Info("插件音频流请求", "plugin", pluginID, "id", itemID, "remote", r.RemoteAddr, "range", r.Header.Get("Range"))
	mgr.Stream(w, r, pluginID, itemID)
}

func pluginTrackRef(track model.Track) (string, string) {
	pluginID := strings.TrimSpace(track.PluginID)
	if pluginID == "" && strings.HasPrefix(track.Source, "plugin:") {
		pluginID = strings.TrimSpace(strings.TrimPrefix(track.Source, "plugin:"))
	}
	itemID := strings.TrimSpace(track.RemoteID)
	if pluginID == "" && strings.HasPrefix(track.ID, "plugin:") {
		rest := strings.TrimPrefix(track.ID, "plugin:")
		if idx := strings.Index(rest, ":"); idx > 0 {
			pluginID = strings.TrimSpace(rest[:idx])
			if itemID == "" {
				itemID = strings.TrimSpace(rest[idx+1:])
			}
		}
	}
	if itemID == "" && track.PluginItem != nil {
		itemID = itemString(track.PluginItem["id"])
	}
	if pluginID != "" && itemID == "" && strings.HasPrefix(track.ID, "plugin:") {
		rest := strings.TrimPrefix(track.ID, "plugin:")
		if idx := strings.Index(rest, ":"); idx > 0 {
			itemID = strings.TrimSpace(rest[idx+1:])
		}
	}
	return pluginID, itemID
}

func itemString(value any) string {
	switch v := value.(type) {
	case string:
		return strings.TrimSpace(v)
	case float64:
		if v == math.Trunc(v) {
			return strconv.FormatInt(int64(v), 10)
		}
		return strconv.FormatFloat(v, 'f', -1, 64)
	case int:
		return strconv.Itoa(v)
	case int64:
		return strconv.FormatInt(v, 10)
	case json.Number:
		return v.String()
	}
	return ""
}

func itemFloat(value any) float64 {
	switch v := value.(type) {
	case float64:
		return v
	case int:
		return float64(v)
	case int64:
		return float64(v)
	case json.Number:
		f, _ := v.Float64()
		return f
	case string:
		f, _ := strconv.ParseFloat(strings.TrimSpace(v), 64)
		return f
	}
	return 0
}

func cleanTrackText(value string) string {
	return strings.Join(strings.Fields(strings.TrimSpace(value)), " ")
}

func firstNonEmptyServer(values ...string) string {
	for _, value := range values {
		if strings.TrimSpace(value) != "" {
			return strings.TrimSpace(value)
		}
	}
	return ""
}

func (s *Server) sanitizePluginTrack(track model.Track, pluginID, itemID string) (model.Track, error) {
	mgr := s.getPlugins()
	if mgr == nil {
		return model.Track{}, errors.New("插件系统不可用")
	}
	info, ok := mgr.Plugin(pluginID)
	if !ok {
		return model.Track{}, errors.New("插件不存在或已移除")
	}
	if !info.Enabled {
		return model.Track{}, fmt.Errorf("插件「%s」已停用", info.Name)
	}
	if itemID == "" {
		return model.Track{}, errors.New("缺少插件歌曲 ID")
	}
	item := make(map[string]any)
	for key, value := range track.PluginItem {
		item[key] = value
	}
	item["id"] = itemID
	title := cleanTrackText(track.Title)
	if title == "" {
		title = cleanTrackText(itemString(item["title"]))
	}
	if title == "" {
		title = "未知歌曲"
	}
	artist := cleanTrackText(firstNonEmptyServer(track.Artist, itemString(item["artist"]), itemString(item["singer"])))
	album := cleanTrackText(firstNonEmptyServer(track.Album, itemString(item["album"])))
	cover := strings.TrimSpace(firstNonEmptyServer(track.Cover, itemString(item["artwork"]), itemString(item["cover"]), itemString(item["pic"])))
	if cover != "" && !strings.HasPrefix(cover, "http://") && !strings.HasPrefix(cover, "https://") {
		cover = ""
	}
	duration := track.Duration
	if duration < 0 || math.IsNaN(duration) || math.IsInf(duration, 0) {
		duration = 0
	}
	if duration == 0 {
		duration = itemFloat(item["duration"])
	}
	if itemString(item["title"]) == "" {
		item["title"] = title
	}
	if itemString(item["artist"]) == "" && artist != "" {
		item["artist"] = artist
	}
	if itemString(item["album"]) == "" && album != "" {
		item["album"] = album
	}
	if itemString(item["artwork"]) == "" && cover != "" {
		item["artwork"] = cover
	}
	clean := model.Track{
		ID:         "plugin:" + pluginID + ":" + itemID,
		Type:       "online",
		Source:     "plugin:" + pluginID,
		RemoteID:   itemID,
		PluginID:   pluginID,
		Provider:   firstNonEmptyServer(track.Provider, info.Name, info.Platform),
		Title:      title,
		Artist:     artist,
		Album:      album,
		Duration:   duration,
		Cover:      cover,
		StreamURL:  plugins.PluginStreamURL(pluginID, itemID),
		PluginItem: item,
	}
	mgr.CacheItem(pluginID, itemID, item)
	return clean, nil
}

type searchOutcome struct {
	Results  []model.Track
	Total    int
	HasMore  bool
	Warnings []string
}

const (
	defaultSearchPageSize = 24
	maxSearchPageSize     = 50
	maxSearchPageNumber   = 1000
)

func searchHasMore(total, page, limit, count int) bool {
	if total > 0 {
		return page*limit < total
	}
	return count >= limit
}

func (s *Server) searchBuiltinWindow(ctx context.Context, svc onlineService, query string, windowEnd int) ([]model.Track, int, bool, error) {
	if windowEnd <= 0 {
		return []model.Track{}, 0, false, nil
	}
	all := make([]model.Track, 0, windowEnd)
	total := 0
	offset := 0
	for len(all) < windowEnd {
		size := windowEnd - len(all)
		if size > maxSearchPageSize {
			size = maxSearchPageSize
		}
		chunk, chunkTotal, err := svc.SearchPage(ctx, query, offset, size)
		if err != nil {
			return nil, total, false, err
		}
		if chunkTotal > 0 {
			total = chunkTotal
		}
		if len(chunk) == 0 {
			break
		}
		all = append(all, chunk...)
		offset += len(chunk)
		if total > 0 && offset >= total {
			break
		}
		if len(chunk) < size {
			break
		}
	}
	if len(all) > windowEnd {
		all = all[:windowEnd]
	}
	hasMore := false
	if total > 0 {
		hasMore = windowEnd < total
	} else {
		hasMore = len(all) >= windowEnd
	}
	return all, total, hasMore, nil
}

func interleaveTracks(lists [][]model.Track, limit int) []model.Track {
	if limit <= 0 {
		limit = defaultSearchPageSize
	}
	out := make([]model.Track, 0, limit)
	for pos := 0; len(out) < limit; pos++ {
		added := false
		for _, list := range lists {
			if pos < len(list) {
				out = append(out, list[pos])
				added = true
				if len(out) >= limit {
					break
				}
			}
		}
		if !added {
			break
		}
	}
	if out == nil {
		out = []model.Track{}
	}
	return out
}

func (s *Server) searchTracks(ctx context.Context, source, query string, page, limit int) (searchOutcome, error) {
	if page < 1 {
		page = 1
	}
	if page > maxSearchPageNumber {
		page = maxSearchPageNumber
	}
	if limit <= 0 {
		limit = defaultSearchPageSize
	}
	if limit > maxSearchPageSize {
		limit = maxSearchPageSize
	}
	offset := (page - 1) * limit

	switch {
	case source == "netease":
		svc := s.getOnline()
		if svc == nil {
			return searchOutcome{}, errors.New("在线音乐服务不可用")
		}
		results, total, err := svc.SearchPage(ctx, query, offset, limit)
		if err != nil {
			return searchOutcome{}, err
		}
		if results == nil {
			results = []model.Track{}
		}
		for i := range results {
			if results[i].Provider == "" {
				results[i].Provider = "网易云"
			}
		}
		return searchOutcome{
			Results: results,
			Total:   total,
			HasMore: searchHasMore(total, page, limit, len(results)),
		}, nil
	case source == "all":
		svc := s.getOnline()
		mgr := s.getPlugins()
		windowEnd := page * limit
		var (
			wg             sync.WaitGroup
			builtin        []model.Track
			builtinTotal   int
			builtinHasMore bool
			builtinErr     error
			pluginTracks   []model.Track
			pluginErrs     []plugins.PluginSearchError
			pluginHasMore  bool
		)
		if svc != nil {
			wg.Add(1)
			go func() {
				defer wg.Done()
				builtin, builtinTotal, builtinHasMore, builtinErr = s.searchBuiltinWindow(ctx, svc, query, windowEnd)
			}()
		}
		if mgr != nil {
			wg.Add(1)
			go func() {
				defer wg.Done()
				pluginTracks, pluginErrs, pluginHasMore = mgr.SearchEnabledCumulative(ctx, query, windowEnd)
			}()
		}
		wg.Wait()
		warnings := make([]string, 0, 1+len(pluginErrs))
		for i := range builtin {
			if builtin[i].Provider == "" {
				builtin[i].Provider = "网易云"
			}
		}
		if builtinErr != nil {
			s.logger.Warn("内置在线音源搜索失败", "query", query, "error", builtinErr.Error())
			warnings = append(warnings, "网易云: "+builtinErr.Error())
		}
		for _, item := range pluginErrs {
			s.logger.Warn("MusicFree 插件搜索失败", "plugin", item.PluginName, "error", item.Error)
			warnings = append(warnings, item.PluginName+": "+item.Error)
		}
		lists := make([][]model.Track, 0, 2)
		if len(builtin) > 0 {
			lists = append(lists, builtin)
		}
		if len(pluginTracks) > 0 {
			lists = append(lists, pluginTracks)
		}
		if len(lists) == 0 {
			if builtinErr != nil {
				return searchOutcome{Warnings: warnings}, builtinErr
			}
			if len(pluginErrs) > 0 {
				return searchOutcome{Warnings: warnings}, errors.New(pluginErrs[0].Error)
			}
			return searchOutcome{Results: []model.Track{}, Warnings: warnings}, nil
		}
		combinedLimit := 0
		for _, list := range lists {
			combinedLimit += len(list)
		}
		combined := interleaveTracks(lists, combinedLimit)
		results := []model.Track{}
		if offset < len(combined) {
			end := offset + limit
			if end > len(combined) {
				end = len(combined)
			}
			results = append(results, combined[offset:end]...)
		}
		hasEnabledPlugins := false
		if mgr != nil {
			for _, info := range mgr.List() {
				if info.Enabled {
					hasEnabledPlugins = true
					break
				}
			}
		}
		total := 0
		if !hasEnabledPlugins {
			total = builtinTotal
		}
		hasMore := builtinHasMore || pluginHasMore || offset+limit < len(combined)
		return searchOutcome{
			Results:  results,
			Total:    total,
			HasMore:  hasMore,
			Warnings: warnings,
		}, nil
	case strings.HasPrefix(source, "plugin:"):
		mgr := s.getPlugins()
		if mgr == nil {
			return searchOutcome{}, errors.New("插件系统不可用")
		}
		results, hasMore, err := mgr.SearchPage(ctx, strings.TrimPrefix(source, "plugin:"), query, page, limit)
		if err != nil {
			return searchOutcome{}, err
		}
		if results == nil {
			results = []model.Track{}
		}
		return searchOutcome{Results: results, HasMore: hasMore}, nil
	default:
		mgr := s.getPlugins()
		if mgr != nil {
			if _, ok := mgr.Plugin(source); ok {
				results, hasMore, err := mgr.SearchPage(ctx, source, query, page, limit)
				if err != nil {
					return searchOutcome{}, err
				}
				if results == nil {
					results = []model.Track{}
				}
				return searchOutcome{Results: results, HasMore: hasMore}, nil
			}
		}
		return searchOutcome{}, fmt.Errorf("不支持的在线音源: %s", source)
	}
}
