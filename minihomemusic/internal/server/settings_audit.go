package server

import (
	"fmt"
	"net/http"
	"reflect"
	"strings"

	"minihomemusic/internal/auditlog"
	"minihomemusic/internal/config"
	"minihomemusic/internal/redact"
)

func (s *Server) auditSettingsChanges(r *http.Request, before, after config.Config) {
	record := func(label, oldValue, newValue string) {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeSettings,
			Action:  "settings_update",
			Status:  auditlog.StatusSuccess,
			Message: fmt.Sprintf("修改设置：%s = %s", label, newValue),
			Meta: map[string]any{
				"field": label,
				"old":   oldValue,
				"new":   newValue,
			},
		})
	}
	recordSensitive := func(label string, oldSet, newSet bool) {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeSettings,
			Action:  "settings_update",
			Status:  auditlog.StatusSuccess,
			Message: fmt.Sprintf("修改设置：%s（内容已隐藏）", label),
			Meta: map[string]any{
				"field":   label,
				"changed": true,
				"old_set": oldSet,
				"new_set": newSet,
			},
		})
	}
	recordIfChanged := func(label, oldValue, newValue string, transform func(string) string) {
		if oldValue == newValue {
			return
		}
		if transform != nil {
			oldValue = transform(oldValue)
			newValue = transform(newValue)
		}
		record(label, displaySettingValue(oldValue), displaySettingValue(newValue))
	}
	recordBool := func(label string, oldValue, newValue bool) {
		if oldValue == newValue {
			return
		}
		record(label, enabledLabel(oldValue), enabledLabel(newValue))
	}

	recordIfChanged("小米账号", before.Account, after.Account, nil)
	if before.Password != after.Password {
		recordSensitive("小米账号密码", before.Password != "", after.Password != "")
	}
	if before.Cookie != after.Cookie {
		recordSensitive("小米 Cookie", before.Cookie != "", after.Cookie != "")
	}
	recordIfChanged("主机地址", before.Hostname, after.Hostname, redact.URL)
	recordIfChanged("音乐目录", before.MusicPath, after.MusicPath, nil)
	recordIfChanged("默认小爱音箱", before.DeviceDID, after.DeviceDID, nil)
	recordIfChanged("代理地址", before.Proxy, after.Proxy, redact.URL)
	recordIfChanged("排除目录", strings.Join(before.ExcludeDirs, ", "), strings.Join(after.ExcludeDirs, ", "), nil)
	recordIfChanged("默认在线音源", before.OnlineSource, after.OnlineSource, nil)
	recordIfChanged("插件列表地址", before.PluginListURL, after.PluginListURL, redact.URL)
	recordIfChanged("升级服务器地址", before.UpgradeURL, after.UpgradeURL, redact.URL)
	recordBool("启用语音口令", before.VoiceEnabled, after.VoiceEnabled)
	recordBool("自动升级内置语音插件", before.VoicePluginAutoUpgrade, after.VoicePluginAutoUpgrade)
	recordBool("播放淡入淡出", before.FadeEnabled, after.FadeEnabled)
	recordIfChanged("歌单起始模式", before.PlaylistStartMode, after.PlaylistStartMode, nil)
	recordIfChanged("歌单播放模式", before.PlaylistPlayMode, after.PlaylistPlayMode, nil)
	recordBool("启用 AI 选歌", before.AISelectEnabled, after.AISelectEnabled)
	recordIfChanged("AI 服务地址", before.AIAPIURL, after.AIAPIURL, redact.URL)
	if before.AIAPIKey != after.AIAPIKey {
		recordSensitive("AI API Key", before.AIAPIKey != "", after.AIAPIKey != "")
	}
	recordIfChanged("AI 模型", before.AIModel, after.AIModel, nil)
	recordBool("启用系统日志定时归档", before.LogArchiveEnabled, after.LogArchiveEnabled)
	if before.LogArchiveIntervalDays != after.LogArchiveIntervalDays {
		record("日志归档周期（天）", fmt.Sprintf("%d", before.LogArchiveIntervalDays), fmt.Sprintf("%d", after.LogArchiveIntervalDays))
	}
	if !reflect.DeepEqual(before.AIRecommendThemes, after.AIRecommendThemes) {
		oldNames := make([]string, 0, len(before.AIRecommendThemes))
		oldIDs := make(map[string]config.AIRecommendTheme, len(before.AIRecommendThemes))
		for _, theme := range before.AIRecommendThemes {
			name := strings.TrimSpace(theme.Name)
			if name == "" {
				name = theme.ID
			}
			oldNames = append(oldNames, name)
			oldIDs[theme.ID] = theme
		}
		names := make([]string, 0, len(after.AIRecommendThemes))
		changedIDs := make([]string, 0)
		seenIDs := make(map[string]struct{}, len(after.AIRecommendThemes))
		for _, theme := range after.AIRecommendThemes {
			name := strings.TrimSpace(theme.Name)
			if name == "" {
				name = theme.ID
			}
			names = append(names, name)
			seenIDs[theme.ID] = struct{}{}
			if prev, ok := oldIDs[theme.ID]; !ok || !reflect.DeepEqual(prev, theme) {
				changedIDs = append(changedIDs, theme.ID)
			}
		}
		for id := range oldIDs {
			if _, ok := seenIDs[id]; !ok {
				changedIDs = append(changedIDs, id)
			}
		}
		summary := fmt.Sprintf("%d 个", len(after.AIRecommendThemes))
		if len(names) > 0 {
			summary += "（" + strings.Join(names, "、") + "）"
		}
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeSettings,
			Action:  "settings_update",
			Status:  auditlog.StatusSuccess,
			Message: "修改设置：AI 推荐主题 = " + summary,
			Meta: map[string]any{
				"field":       "AI 推荐主题",
				"old_count":   len(before.AIRecommendThemes),
				"new_count":   len(after.AIRecommendThemes),
				"old_themes":  oldNames,
				"themes":      names,
				"changed_ids": changedIDs,
			},
		})
	}

	accountChanged := before.Account != after.Account
	passwordChanged := before.Password != after.Password
	cookieChanged := before.Cookie != after.Cookie
	if accountChanged || passwordChanged || cookieChanged {
		actionWord := "更新小米账号凭据"
		if accountChanged {
			actionWord = "绑定/更换小米账号"
		}
		message := fmt.Sprintf("%s：%s", actionWord, displaySettingValue(after.Account))
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeSettings,
			Action:  "xiaomi_bind",
			Status:  auditlog.StatusSuccess,
			Message: message,
			Meta: map[string]any{
				"account":          after.Account,
				"account_changed":  accountChanged,
				"password_changed": passwordChanged,
				"cookie_changed":   cookieChanged,
			},
		})
	}
}

func enabledLabel(value bool) string {
	if value {
		return "开启"
	}
	return "关闭"
}

func displaySettingValue(value string) string {
	value = strings.TrimSpace(value)
	if value == "" {
		return "（空）"
	}
	runes := []rune(value)
	if len(runes) > 160 {
		return string(runes[:160]) + "…"
	}
	return value
}
