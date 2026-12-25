package server

import (
	"fmt"
	"net/http"
	"net/url"
	"reflect"
	"strings"

	"minihomemusic/internal/auditlog"
	"minihomemusic/internal/config"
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
	recordSensitive := func(label string) {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeSettings,
			Action:  "settings_update",
			Status:  auditlog.StatusSuccess,
			Message: fmt.Sprintf("修改设置：%s（内容已隐藏）", label),
			Meta: map[string]any{
				"field":   label,
				"changed": true,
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
		recordSensitive("小米账号密码")
	}
	if before.Cookie != after.Cookie {
		recordSensitive("小米 Cookie")
	}
	recordIfChanged("主机地址", before.Hostname, after.Hostname, nil)
	recordIfChanged("音乐目录", before.MusicPath, after.MusicPath, nil)
	recordIfChanged("默认小爱音箱", before.DeviceDID, after.DeviceDID, nil)
	recordIfChanged("代理地址", before.Proxy, after.Proxy, redactURLPassword)
	recordIfChanged("排除目录", strings.Join(before.ExcludeDirs, ", "), strings.Join(after.ExcludeDirs, ", "), nil)
	recordIfChanged("默认在线音源", before.OnlineSource, after.OnlineSource, nil)
	recordIfChanged("插件列表地址", before.PluginListURL, after.PluginListURL, nil)
	recordIfChanged("升级服务器地址", before.UpgradeURL, after.UpgradeURL, nil)
	recordBool("启用语音口令", before.VoiceEnabled, after.VoiceEnabled)
	recordBool("播放淡入淡出", before.FadeEnabled, after.FadeEnabled)
	recordIfChanged("歌单起始模式", before.PlaylistStartMode, after.PlaylistStartMode, nil)
	recordIfChanged("歌单播放模式", before.PlaylistPlayMode, after.PlaylistPlayMode, nil)
	recordBool("启用 AI 选歌", before.AISelectEnabled, after.AISelectEnabled)
	recordIfChanged("AI 服务地址", before.AIAPIURL, after.AIAPIURL, nil)
	if before.AIAPIKey != after.AIAPIKey {
		recordSensitive("AI API Key")
	}
	recordIfChanged("AI 模型", before.AIModel, after.AIModel, nil)
	if !reflect.DeepEqual(before.AIRecommendThemes, after.AIRecommendThemes) {
		names := make([]string, 0, len(after.AIRecommendThemes))
		for _, theme := range after.AIRecommendThemes {
			name := strings.TrimSpace(theme.Name)
			if name == "" {
				name = theme.ID
			}
			names = append(names, name)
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
				"field":     "AI 推荐主题",
				"old_count": len(before.AIRecommendThemes),
				"new_count": len(after.AIRecommendThemes),
				"themes":    names,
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

// redactURLPassword hides credentials embedded in proxy URLs.
func redactURLPassword(raw string) string {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return raw
	}
	parsed, err := url.Parse(raw)
	if err != nil || parsed.User == nil {
		return raw
	}
	if _, hasPassword := parsed.User.Password(); hasPassword {
		parsed.User = url.UserPassword(parsed.User.Username(), "***")
		return parsed.String()
	}
	return raw
}
