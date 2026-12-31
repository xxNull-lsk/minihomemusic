package server

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"minihomemusic/internal/auditlog"
	"minihomemusic/internal/config"
	"minihomemusic/internal/library"
	"minihomemusic/internal/model"
)

const smartRecommendDir = "智能推荐"

type AISongSuggestion struct {
	Title  string
	Artist string
	Reason string
}

type SmartRecommendResult struct {
	Directory string                 `json:"directory"`
	ThemeID   string                 `json:"theme_id,omitempty"`
	ThemeName string                 `json:"theme_name,omitempty"`
	Total     int                    `json:"total"`
	Added     int                    `json:"added"`
	Skipped   int                    `json:"skipped"`
	Failed    int                    `json:"failed"`
	Tracks    []model.Track          `json:"tracks"`
	Errors    []string               `json:"errors,omitempty"`
	Message   string                 `json:"message"`
	Themes    []SmartRecommendResult `json:"themes,omitempty"`
}

func weekdayCN(day time.Weekday) string {
	names := [...]string{"周日", "周一", "周二", "周三", "周四", "周五", "周六"}
	if int(day) >= 0 && int(day) < len(names) {
		return names[day]
	}
	return ""
}

func buildAIRecommendPrompt(theme config.AIRecommendTheme, count int, now time.Time) (string, string) {
	systemPrompt := "你是音乐推荐助手。请根据当前时间、热门趋势和用户偏好推荐歌曲，供用户下载到本地歌单。" +
		"只返回一个 JSON 对象，不要输出其它内容，格式为：{\"songs\":[{\"title\":\"歌名\",\"artist\":\"歌手\",\"reason\":\"不超过20字的推荐理由\"}]}。"
	var b strings.Builder
	fmt.Fprintf(&b, "今天是 %s（%s）。请围绕主题「%s」推荐 %d 首近期热门或优质歌曲。\n",
		now.Format("2006-01-02"), weekdayCN(now.Weekday()), theme.Name, count)
	keywords := strings.TrimSpace(theme.Keywords)
	if keywords != "" {
		fmt.Fprintf(&b, "用户在该主题下的个人喜好信息：%s。请结合这些偏好推荐，但保持歌单多样性，避免同一歌手出现超过 2 首。\n", keywords)
	} else {
		b.WriteString("用户没有指定额外偏好，请推荐不同风格的热门歌曲，避免同一歌手出现超过 2 首。\n")
	}
	b.WriteString("请确保歌名和歌手名称准确，推荐大众熟知、近期热门或经典耐听的歌曲。")
	return systemPrompt, b.String()
}

func parseJSONIndexFromMap(item map[string]any, keys ...string) string {
	for _, key := range keys {
		if value, ok := item[key].(string); ok && strings.TrimSpace(value) != "" {
			return strings.TrimSpace(value)
		}
	}
	return ""
}

func cleanSuggestionText(value string) string {
	value = strings.TrimSpace(value)
	value = strings.Trim(value, "《》\"“”'‘’ ")
	return strings.Join(strings.Fields(value), " ")
}

func parseAISongSuggestions(content string, maxCount int) ([]AISongSuggestion, error) {
	text := strings.TrimSpace(content)
	if text == "" {
		return nil, errors.New("AI 返回内容为空")
	}
	start := strings.IndexAny(text, "{[")
	if start < 0 {
		return nil, errors.New("AI 返回内容不是有效的 JSON")
	}
	var end int
	if text[start] == '{' {
		end = strings.LastIndex(text, "}")
	} else {
		end = strings.LastIndex(text, "]")
	}
	if end <= start {
		return nil, errors.New("AI 返回内容不是有效的 JSON")
	}
	var raw any
	if err := json.Unmarshal([]byte(text[start:end+1]), &raw); err != nil {
		return nil, fmt.Errorf("解析 AI 推荐结果失败: %w", err)
	}
	var items []any
	switch value := raw.(type) {
	case map[string]any:
		for _, key := range []string{"songs", "recommendations", "recommend", "data", "list", "items"} {
			if list, ok := value[key].([]any); ok {
				items = list
				break
			}
		}
		if items == nil {
			if _, ok := value["title"]; ok {
				items = []any{value}
			}
		}
	case []any:
		items = value
	}
	if len(items) == 0 {
		return nil, errors.New("AI 未返回推荐歌曲")
	}
	if maxCount <= 0 {
		maxCount = 8
	}
	seen := make(map[string]struct{}, len(items))
	out := make([]AISongSuggestion, 0, maxCount)
	for _, rawItem := range items {
		var suggestion AISongSuggestion
		switch item := rawItem.(type) {
		case string:
			text := cleanSuggestionText(item)
			if text == "" {
				continue
			}
			if left, right, ok := strings.Cut(text, " - "); ok && strings.TrimSpace(left) != "" && strings.TrimSpace(right) != "" {
				suggestion.Title = cleanSuggestionText(left)
				suggestion.Artist = cleanSuggestionText(right)
			} else {
				suggestion.Title = text
			}
		case map[string]any:
			suggestion.Title = cleanSuggestionText(parseJSONIndexFromMap(item, "title", "name", "song", "song_name"))
			suggestion.Artist = cleanSuggestionText(parseJSONIndexFromMap(item, "artist", "singer", "author", "artists"))
			suggestion.Reason = cleanSuggestionText(parseJSONIndexFromMap(item, "reason", "desc", "description", "why"))
		default:
			continue
		}
		if suggestion.Title == "" {
			continue
		}
		key := normalizeRecommendKey(suggestion.Title, suggestion.Artist)
		if _, ok := seen[key]; ok {
			continue
		}
		seen[key] = struct{}{}
		out = append(out, suggestion)
		if len(out) >= maxCount {
			break
		}
	}
	if len(out) == 0 {
		return nil, errors.New("AI 未返回可用的推荐歌曲")
	}
	return out, nil
}

func (s *Server) suggestSongsWithAI(ctx context.Context, cfg config.Config, theme config.AIRecommendTheme) ([]AISongSuggestion, error) {
	count := theme.Count
	if count <= 0 {
		count = 8
	}
	if count > 30 {
		count = 30
	}
	systemPrompt, userPrompt := buildAIRecommendPrompt(theme, count, time.Now())
	content, err := s.callAIChat(ctx, cfg, systemPrompt, userPrompt, 0.7)
	if err != nil {
		return nil, fmt.Errorf("AI 推荐歌曲失败: %w", err)
	}
	suggestions, err := parseAISongSuggestions(content, count)
	if err != nil {
		return nil, err
	}
	return suggestions, nil
}

func normalizeRecommendKey(title, artist string) string {
	clean := func(value string) string {
		value = strings.ToLower(strings.TrimSpace(value))
		return strings.Join(strings.Fields(value), "")
	}
	return clean(title) + "\x00" + clean(artist)
}

func (s *Server) downloadRecommendedSong(ctx context.Context, lib *library.Library, destDir string, suggestion AISongSuggestion) (model.Track, error) {
	query := strings.TrimSpace(strings.TrimSpace(suggestion.Title) + " " + strings.TrimSpace(suggestion.Artist))
	svc := s.getOnline()
	mgr := s.getPlugins()
	if svc == nil && mgr == nil {
		return model.Track{}, errors.New("在线音乐服务不可用")
	}
	var (
		builtin      []model.Track
		builtinErr   error
		pluginTracks []model.Track
		pluginErrs   []struct{ PluginName, Error string }
		wg           sync.WaitGroup
	)
	if svc != nil {
		wg.Add(1)
		go func() {
			defer wg.Done()
			builtin, builtinErr = svc.Search(ctx, query, 5)
		}()
	}
	if mgr != nil {
		wg.Add(1)
		go func() {
			defer wg.Done()
			var errs []struct{ PluginName, Error string }
			tracks, pluginSearchErrs := mgr.SearchEnabled(ctx, query, 5)
			pluginTracks = tracks
			for _, item := range pluginSearchErrs {
				errs = append(errs, struct{ PluginName, Error string }{item.PluginName, item.Error})
			}
			pluginErrs = errs
		}()
	}
	wg.Wait()
	if builtinErr != nil {
		s.logger.Warn("智能推荐：内置音源搜索失败", "query", query, "error", builtinErr.Error())
	}
	for _, item := range pluginErrs {
		s.logger.Warn("智能推荐：插件搜索失败", "plugin", item.PluginName, "error", item.Error)
	}
	for i := range builtin {
		if builtin[i].Provider == "" {
			builtin[i].Provider = "网易云"
		}
	}
	lists := make([][]model.Track, 0, 2)
	if len(builtin) > 0 {
		lists = append(lists, builtin)
	}
	if len(pluginTracks) > 0 {
		lists = append(lists, pluginTracks)
	}
	merged := interleaveTracks(lists, 10)
	candidates := rankVoiceOnlineTracks(query, merged)
	if len(candidates) == 0 {
		if builtinErr != nil {
			return model.Track{}, fmt.Errorf("没有搜索到可下载的音源: %w", builtinErr)
		}
		return model.Track{}, errors.New("没有搜索到可下载的音源")
	}
	var lastErr error
	attempts := 0
	for _, candidate := range candidates {
		if attempts >= 3 || ctx.Err() != nil {
			break
		}
		attempts++
		baseName := safeDownloadBaseName(candidate)
		var path string
		var err error
		if pluginID, _ := pluginTrackRef(candidate); pluginID != "" {
			if mgr == nil {
				err = errors.New("插件系统不可用")
			} else {
				path, err = mgr.DownloadTrack(ctx, candidate, destDir, baseName)
			}
		} else if svc != nil {
			path, err = svc.DownloadTrack(ctx, candidate.Source, candidate.RemoteID, destDir, baseName)
		} else {
			err = errors.New("在线音乐服务不可用")
		}
		if err != nil {
			lastErr = err
			s.logger.Warn("智能推荐歌曲下载失败",
				"title", suggestion.Title,
				"artist", suggestion.Artist,
				"candidate", candidate.Title,
				"provider", candidate.Provider,
				"error", err.Error(),
			)
			continue
		}
		track, refreshErr := lib.RefreshFile(path)
		if refreshErr != nil {
			lastErr = refreshErr
			s.logger.Warn("智能推荐歌曲加入曲库失败", "path", path, "error", refreshErr.Error())
			continue
		}
		return track, nil
	}
	if ctx.Err() != nil {
		return model.Track{}, ctx.Err()
	}
	if lastErr != nil {
		return model.Track{}, fmt.Errorf("下载失败: %w", lastErr)
	}
	return model.Track{}, errors.New("没有找到可下载的音源")
}

func findAIRecommendTheme(cfg config.Config, themeID string) (config.AIRecommendTheme, bool) {
	themeID = strings.TrimSpace(themeID)
	for _, theme := range cfg.AIRecommendThemes {
		if theme.ID == themeID {
			return theme, true
		}
	}
	return config.AIRecommendTheme{}, false
}

func requireAIConfig(cfg config.Config) error {
	if strings.TrimSpace(cfg.AIAPIURL) == "" || strings.TrimSpace(cfg.AIModel) == "" {
		return errors.New("请先在系统设置中配置 AI 接口地址和模型名称")
	}
	return nil
}

// recordThemeRefreshed persists the last successful refresh time for a theme.
func (s *Server) recordThemeRefreshed(themeID string) {
	nowText := time.Now().Format(time.RFC3339)
	if _, err := s.cfg.Update(func(c *config.Config) error {
		for i := range c.AIRecommendThemes {
			if c.AIRecommendThemes[i].ID == themeID {
				c.AIRecommendThemes[i].LastRefreshedAt = nowText
				break
			}
		}
		return nil
	}); err != nil {
		s.logger.Warn("记录 AI 推荐主题最后刷新时间失败", "theme_id", themeID, "error", err.Error())
	}
}

func (s *Server) refreshSmartRecommendationThemeLocked(ctx context.Context, cfg config.Config, theme config.AIRecommendTheme, trigger string) (SmartRecommendResult, error) {
	lib := s.getLibrary()
	if lib == nil {
		return SmartRecommendResult{}, errors.New("曲库不可用")
	}
	destDir, dirLabel, err := resolveDownloadDir(lib.MusicDir(), theme.Directory)
	if err != nil {
		return SmartRecommendResult{}, fmt.Errorf("主题「%s」下载目录无效: %w", theme.Name, err)
	}
	maxSongs := theme.MaxSongs
	if maxSongs <= 0 {
		maxSongs = config.DefaultAIRecommendMaxSongs
	}
	result := SmartRecommendResult{
		Directory: dirLabel,
		ThemeID:   theme.ID,
		ThemeName: theme.Name,
		Tracks:    []model.Track{},
	}
	allTracks, _ := lib.Tracks("all", "")
	existingKeys := make(map[string]model.Track)
	cleanDest := filepath.Clean(destDir)
	existingCount := 0
	for _, track := range allTracks {
		if track.Type != "local" || track.Path == "" {
			continue
		}
		if filepath.Clean(filepath.Dir(track.Path)) != cleanDest {
			continue
		}
		existingCount++
		existingKeys[normalizeRecommendKey(track.Title, track.Artist)] = track
	}
	if existingCount >= maxSongs {
		result.Message = fmt.Sprintf("歌单已有 %d 首，达到最大歌曲数量（%d 首），不再推荐新歌", existingCount, maxSongs)
		s.logger.Info("智能推荐主题已达最大歌曲数量，跳过推荐",
			"trigger", trigger,
			"theme_id", theme.ID,
			"theme", theme.Name,
			"existing", existingCount,
			"max_songs", maxSongs,
		)
		return result, nil
	}
	s.logger.Info("开始刷新智能推荐主题",
		"trigger", trigger,
		"theme_id", theme.ID,
		"theme", theme.Name,
		"count", theme.Count,
		"max_songs", maxSongs,
		"existing", existingCount,
		"keywords", theme.Keywords,
		"directory", dirLabel,
		"model", cfg.AIModel,
	)
	suggestions, err := s.suggestSongsWithAI(ctx, cfg, theme)
	if err != nil {
		s.logger.Warn("AI 推荐热门歌曲失败", "trigger", trigger, "theme", theme.Name, "error", err.Error())
		return SmartRecommendResult{}, err
	}
	if err := lib.EnsureDirectory(dirLabel); err != nil {
		return SmartRecommendResult{}, fmt.Errorf("创建主题下载目录失败: %w", err)
	}
	result.Total = len(suggestions)
	remaining := maxSongs - existingCount
	for _, suggestion := range suggestions {
		if ctx.Err() != nil {
			return result, ctx.Err()
		}
		if result.Added >= remaining {
			s.logger.Info("智能推荐歌单已达最大歌曲数量，停止继续添加",
				"theme", theme.Name,
				"max_songs", maxSongs,
			)
			break
		}
		key := normalizeRecommendKey(suggestion.Title, suggestion.Artist)
		if cached, ok := existingKeys[key]; ok {
			result.Skipped++
			result.Tracks = append(result.Tracks, cached)
			s.logger.Info("智能推荐歌曲已缓存，跳过下载", "theme", theme.Name, "title", suggestion.Title, "artist", suggestion.Artist)
			continue
		}
		track, downloadErr := s.downloadRecommendedSong(ctx, lib, destDir, suggestion)
		if downloadErr != nil {
			result.Failed++
			message := fmt.Sprintf("《%s》%s: %v", suggestion.Title, suggestion.Artist, downloadErr)
			result.Errors = append(result.Errors, message)
			s.logger.Warn("智能推荐歌曲处理失败", "theme", theme.Name, "title", suggestion.Title, "artist", suggestion.Artist, "error", downloadErr.Error())
			continue
		}
		result.Added++
		result.Tracks = append(result.Tracks, track)
		existingKeys[key] = track
		existingKeys[normalizeRecommendKey(track.Title, track.Artist)] = track
		s.logger.Info("智能推荐歌曲已下载",
			"theme", theme.Name,
			"title", track.Title,
			"artist", track.Artist,
			"filename", track.Filename,
			"reason", suggestion.Reason,
		)
	}
	result.Message = fmt.Sprintf("智能推荐已刷新：新增 %d 首，已缓存 %d 首", result.Added, result.Skipped)
	if result.Failed > 0 {
		result.Message += fmt.Sprintf("，失败 %d 首", result.Failed)
	}
	if existingCount+result.Added >= maxSongs {
		result.Message += fmt.Sprintf("，歌单达到最大歌曲数量（%d 首）", maxSongs)
	}
	s.logger.Info("智能推荐主题刷新完成",
		"trigger", trigger,
		"theme_id", theme.ID,
		"theme", theme.Name,
		"directory", dirLabel,
		"total", result.Total,
		"added", result.Added,
		"skipped", result.Skipped,
		"failed", result.Failed,
		"max_songs", maxSongs,
	)
	if result.Added == 0 && result.Skipped == 0 && result.Failed > 0 {
		return result, fmt.Errorf("智能推荐下载失败: %s", result.Errors[0])
	}
	s.recordThemeRefreshed(theme.ID)
	return result, nil
}

// refreshSmartRecommendationTheme refreshes one theme by ID.
func (s *Server) refreshSmartRecommendationTheme(ctx context.Context, themeID, trigger string) (SmartRecommendResult, error) {
	s.recommendMu.Lock()
	defer s.recommendMu.Unlock()
	cfg := s.cfg.Get()
	if err := requireAIConfig(cfg); err != nil {
		return SmartRecommendResult{}, err
	}
	theme, ok := findAIRecommendTheme(cfg, themeID)
	if !ok {
		return SmartRecommendResult{}, errors.New("智能推荐主题不存在")
	}
	return s.refreshSmartRecommendationThemeLocked(ctx, cfg, theme, trigger)
}

// refreshAllSmartRecommendations refreshes every configured theme. When there
// is only one theme, its own result is returned directly.
func (s *Server) refreshAllSmartRecommendations(ctx context.Context, trigger string) (SmartRecommendResult, error) {
	s.recommendMu.Lock()
	defer s.recommendMu.Unlock()
	cfg := s.cfg.Get()
	if err := requireAIConfig(cfg); err != nil {
		return SmartRecommendResult{}, err
	}
	if len(cfg.AIRecommendThemes) == 0 {
		return SmartRecommendResult{}, errors.New("请先在系统设置中添加 AI 智能推荐主题")
	}
	if len(cfg.AIRecommendThemes) == 1 {
		return s.refreshSmartRecommendationThemeLocked(ctx, cfg, cfg.AIRecommendThemes[0], trigger)
	}
	aggregate := SmartRecommendResult{Tracks: []model.Track{}}
	parts := make([]string, 0, len(cfg.AIRecommendThemes))
	failedThemes := 0
	var firstErr error
	for _, theme := range cfg.AIRecommendThemes {
		if ctx.Err() != nil {
			return aggregate, ctx.Err()
		}
		result, err := s.refreshSmartRecommendationThemeLocked(ctx, cfg, theme, trigger)
		if err != nil {
			failedThemes++
			if firstErr == nil {
				firstErr = err
			}
			aggregate.Errors = append(aggregate.Errors, fmt.Sprintf("主题「%s」: %v", theme.Name, err))
			parts = append(parts, fmt.Sprintf("%s：刷新失败", theme.Name))
			continue
		}
		aggregate.Themes = append(aggregate.Themes, result)
		aggregate.Total += result.Total
		aggregate.Added += result.Added
		aggregate.Skipped += result.Skipped
		aggregate.Failed += result.Failed
		aggregate.Tracks = append(aggregate.Tracks, result.Tracks...)
		aggregate.Errors = append(aggregate.Errors, result.Errors...)
		if result.Total == 0 && result.Added == 0 && result.Skipped == 0 && result.Failed == 0 && result.Message != "" {
			parts = append(parts, fmt.Sprintf("%s：%s", theme.Name, result.Message))
			continue
		}
		part := fmt.Sprintf("%s：新增 %d 首，已缓存 %d 首", theme.Name, result.Added, result.Skipped)
		if result.Failed > 0 {
			part += fmt.Sprintf("，失败 %d 首", result.Failed)
		}
		if strings.Contains(result.Message, "达到最大歌曲数量") {
			part += "，达到最大歌曲数量"
		}
		parts = append(parts, part)
	}
	aggregate.Message = "智能推荐已刷新：" + strings.Join(parts, "；")
	if len(aggregate.Themes) == 0 && failedThemes > 0 {
		if firstErr != nil {
			return aggregate, fmt.Errorf("智能推荐刷新失败: %w", firstErr)
		}
		return aggregate, errors.New("智能推荐刷新失败")
	}
	return aggregate, nil
}

// refreshSmartRecommendations is kept for callers/tests that refresh all themes.
func (s *Server) refreshSmartRecommendations(ctx context.Context, trigger string) (SmartRecommendResult, error) {
	return s.refreshAllSmartRecommendations(ctx, trigger)
}

func (s *Server) handleRecommendRefresh(w http.ResponseWriter, r *http.Request) {
	var body struct {
		ThemeID string `json:"theme_id"`
	}
	if err := decodeJSON(r, &body); err != nil && !errors.Is(err, io.EOF) {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 10*time.Minute)
	defer cancel()
	var result SmartRecommendResult
	var err error
	if strings.TrimSpace(body.ThemeID) != "" {
		result, err = s.refreshSmartRecommendationTheme(ctx, body.ThemeID, "manual")
	} else {
		result, err = s.refreshAllSmartRecommendations(ctx, "manual")
	}
	if err != nil {
		s.recordAudit(r, auditlog.Entry{
			Type:    auditlog.TypeSystem,
			Action:  "recommend_refresh",
			Status:  auditlog.StatusFailure,
			Message: "刷新智能推荐失败：" + err.Error(),
			Meta: map[string]any{
				"trigger":  "manual",
				"theme_id": strings.TrimSpace(body.ThemeID),
				"error":    err.Error(),
			},
		})
		status := http.StatusBadGateway
		if strings.Contains(err.Error(), "请先在系统设置") || strings.Contains(err.Error(), "曲库不可用") || strings.Contains(err.Error(), "主题不存在") {
			status = http.StatusBadRequest
		}
		writeError(w, status, err.Error())
		return
	}
	meta := map[string]any{
		"trigger":  "manual",
		"theme_id": result.ThemeID,
		"name":     result.ThemeName,
		"total":    result.Total,
		"added":    result.Added,
		"skipped":  result.Skipped,
		"failed":   result.Failed,
		"message":  result.Message,
	}
	if strings.TrimSpace(body.ThemeID) == "" {
		names := make([]string, 0, len(result.Themes))
		for _, theme := range result.Themes {
			names = append(names, theme.ThemeName)
		}
		meta["themes"] = names
	}
	if len(result.Errors) > 0 {
		meta["errors"] = result.Errors
	}
	status := auditlog.StatusSuccess
	if result.Failed > 0 && result.Added == 0 && result.Total == 0 {
		status = auditlog.StatusFailure
	}
	message := fmt.Sprintf("刷新智能推荐完成：新增 %d 首，跳过 %d 首，失败 %d 首", result.Added, result.Skipped, result.Failed)
	if result.ThemeName != "" {
		message = fmt.Sprintf("刷新智能推荐主题「%s」完成：新增 %d 首，跳过 %d 首，失败 %d 首", result.ThemeName, result.Added, result.Skipped, result.Failed)
	}
	s.recordAudit(r, auditlog.Entry{
		Type:    auditlog.TypeSystem,
		Action:  "recommend_refresh",
		Status:  status,
		Message: message,
		Meta:    meta,
	})
	writeJSON(w, http.StatusOK, result)
}

func matchThemeVoiceCommand(cfg config.Config, query string) (config.AIRecommendTheme, bool) {
	target := normaliseThemeVoiceText(normalizeVoiceQuery(query))
	if target == "" {
		return config.AIRecommendTheme{}, false
	}
	for _, theme := range cfg.AIRecommendThemes {
		command := normaliseThemeVoiceText(theme.VoiceCommand)
		if command != "" && command == target {
			return theme, true
		}
	}
	return config.AIRecommendTheme{}, false
}

func normaliseThemeVoiceText(value string) string {
	value = strings.ToLower(strings.TrimSpace(value))
	return strings.ToLower(strings.NewReplacer(" ", "", "　", "", "，", ",", "。", "", "！", "", "？", "").Replace(value))
}

func (s *Server) aiRecommendLoop(ctx context.Context) {
	s.logger.Info("AI 智能推荐定时任务已启动")
	check := func() {
		cfg := s.cfg.Get()
		if strings.TrimSpace(cfg.AIAPIURL) == "" || strings.TrimSpace(cfg.AIModel) == "" {
			return
		}
		now := time.Now()
		date := now.Format("2006-01-02")
		hm := now.Format("15:04")
		for _, theme := range cfg.AIRecommendThemes {
			if !theme.ScheduleEnabled {
				continue
			}
			if !config.ScheduleDayMatches(theme, now) {
				continue
			}
			times, err := config.ParseClockTimes(theme.ScheduleTime)
			if err != nil {
				continue
			}
			for _, target := range times {
				if target != hm {
					continue
				}
				key := date + " " + target + " " + theme.ID
				if _, done := s.scheduledRecommends.LoadOrStore(key, struct{}{}); done {
					continue
				}
				s.logger.Info("到达 AI 智能推荐主题定时时间", "schedule", key, "theme", theme.Name)
				go func(themeID, themeName, scheduleKey string) {
					runCtx, cancel := context.WithTimeout(ctx, 10*time.Minute)
					defer cancel()
					if _, err := s.refreshSmartRecommendationTheme(runCtx, themeID, "schedule:"+scheduleKey); err != nil {
						s.logger.Warn("定时刷新智能推荐主题失败", "schedule", scheduleKey, "theme", themeName, "error", err.Error())
					} else {
						s.logger.Info("定时刷新智能推荐主题完成", "schedule", scheduleKey, "theme", themeName)
					}
				}(theme.ID, theme.Name, key)
			}
		}
		// Drop markers from previous days.
		s.scheduledRecommends.Range(func(key, _ any) bool {
			if text, ok := key.(string); ok && !strings.HasPrefix(text, date+" ") {
				s.scheduledRecommends.Delete(key)
			}
			return true
		})
	}
	check()
	ticker := time.NewTicker(15 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			check()
		}
	}
}
