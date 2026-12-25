package server

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	"minihomemusic/internal/config"
	"minihomemusic/internal/model"
	"minihomemusic/internal/redact"
)

const aiSelectionCandidateLimit = 10

func resolveAIEndpoint(raw string) (string, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return "", errors.New("尚未配置 AI 接口地址")
	}
	u, err := url.Parse(raw)
	if err != nil || u.Host == "" || (u.Scheme != "http" && u.Scheme != "https") {
		return "", errors.New("AI 接口地址必须是 http:// 或 https:// 链接")
	}
	path := strings.TrimRight(u.Path, "/")
	if path == "" {
		path = "/chat/completions"
	} else if path == "/v1" {
		path = "/v1/chat/completions"
	}
	u.Path = path
	return u.String(), nil
}

func aiSessionID(cfg config.Config) string {
	sum := sha256.Sum256([]byte(cfg.AIAPIURL + "\x00" + cfg.AIModel + "\x00" + cfg.AIAPIKey))
	return "minihomemusic-" + hex.EncodeToString(sum[:16])
}

func aiHTTPClient(cfg config.Config) (*http.Client, error) {
	transport := &http.Transport{
		Proxy:                 http.ProxyFromEnvironment,
		MaxIdleConns:          4,
		MaxIdleConnsPerHost:   2,
		IdleConnTimeout:       60 * time.Second,
		TLSHandshakeTimeout:   10 * time.Second,
		ResponseHeaderTimeout: 20 * time.Second,
		ForceAttemptHTTP2:     true,
	}
	if proxy := strings.TrimSpace(cfg.Proxy); proxy != "" {
		u, err := url.Parse(proxy)
		if err != nil || u.Scheme == "" || u.Host == "" {
			return nil, errors.New("代理地址格式无效（示例：http://127.0.0.1:7890）")
		}
		transport.Proxy = http.ProxyURL(u)
	}
	return &http.Client{Transport: transport}, nil
}

func buildAISelectionPrompt(query string, candidates []model.Track) (systemPrompt, userPrompt string) {
	systemPrompt = "你是音乐选歌助手。请根据用户想听的歌曲，从候选列表中选出最匹配的一首。" +
		"只返回一个 JSON 对象，不要输出其它内容，格式为：{\"index\": 数字, \"reason\": \"不超过30字的简短理由\"}。" +
		"index 必须是从 1 开始的候选编号；如果候选中没有合适的歌曲，返回 {\"index\": -1, \"reason\": \"原因\"}。"
	var b strings.Builder
	fmt.Fprintf(&b, "用户想听的歌曲：%s\n\n候选列表：\n", query)
	for i, candidate := range candidates {
		fmt.Fprintf(&b, "%d. 《%s》", i+1, candidate.Title)
		if strings.TrimSpace(candidate.Artist) != "" {
			fmt.Fprintf(&b, " - %s", candidate.Artist)
		}
		if strings.TrimSpace(candidate.Album) != "" {
			fmt.Fprintf(&b, " / 专辑：%s", candidate.Album)
		}
		provider := strings.TrimSpace(candidate.Provider)
		if provider == "" {
			provider = candidate.Source
		}
		if provider != "" {
			fmt.Fprintf(&b, " / 来源：%s", provider)
		}
		b.WriteString("\n")
	}
	userPrompt = b.String()
	return systemPrompt, userPrompt
}

func aiMessageText(raw json.RawMessage) string {
	if len(raw) == 0 {
		return ""
	}
	var text string
	if err := json.Unmarshal(raw, &text); err == nil {
		return strings.TrimSpace(text)
	}
	var parts []struct {
		Type string `json:"type"`
		Text string `json:"text"`
	}
	if err := json.Unmarshal(raw, &parts); err == nil {
		var b strings.Builder
		for _, part := range parts {
			if strings.TrimSpace(part.Text) != "" {
				b.WriteString(part.Text)
			}
		}
		return strings.TrimSpace(b.String())
	}
	var wrapped struct {
		Text string `json:"text"`
	}
	if err := json.Unmarshal(raw, &wrapped); err == nil {
		return strings.TrimSpace(wrapped.Text)
	}
	return ""
}

func parseJSONInt(value any) (int, bool) {
	switch v := value.(type) {
	case float64:
		if v != float64(int(v)) {
			return 0, false
		}
		return int(v), true
	case int:
		return v, true
	case string:
		trimmed := strings.TrimSpace(v)
		trimmed = strings.TrimSuffix(trimmed, ".")
		parsed, err := strconv.Atoi(trimmed)
		if err != nil {
			return 0, false
		}
		return parsed, true
	case json.Number:
		parsed, err := v.Int64()
		if err != nil {
			return 0, false
		}
		return int(parsed), true
	}
	return 0, false
}

func parseAISelection(content string, candidates []model.Track) (int, string, error) {
	text := strings.TrimSpace(content)
	start := strings.Index(text, "{")
	end := strings.LastIndex(text, "}")
	if start < 0 || end <= start {
		return 0, "", errors.New("AI 返回内容不是有效的 JSON")
	}
	var parsed map[string]any
	if err := json.Unmarshal([]byte(text[start:end+1]), &parsed); err != nil {
		return 0, "", fmt.Errorf("解析 AI 选择结果失败: %w", err)
	}
	reason := ""
	for _, key := range []string{"reason", "explanation", "why", "message"} {
		if value, ok := parsed[key].(string); ok && strings.TrimSpace(value) != "" {
			reason = strings.TrimSpace(value)
			break
		}
	}
	if len([]rune(reason)) > 120 {
		reason = string([]rune(reason)[:120]) + "…"
	}
	index := 0
	found := false
	for _, key := range []string{"index", "selected", "choice", "song_index", "number"} {
		if value, ok := parsed[key]; ok {
			if parsedIndex, ok := parseJSONInt(value); ok {
				index = parsedIndex
				found = true
				break
			}
		}
	}
	if !found {
		// Some models echo a title/name instead of an index; accept that as a
		// best-effort fallback when it matches one candidate exactly.
		for _, key := range []string{"title", "song", "name"} {
			if title, ok := parsed[key].(string); ok {
				title = strings.TrimSpace(title)
				for i, candidate := range candidates {
					if strings.EqualFold(strings.TrimSpace(candidate.Title), title) {
						return i, reason, nil
					}
				}
			}
		}
		return 0, reason, errors.New("AI 返回结果缺少歌曲编号")
	}
	if index == -1 {
		return -1, reason, nil
	}
	if index < 1 || index > len(candidates) {
		return 0, reason, fmt.Errorf("AI 选择的歌曲编号 %d 超出候选范围（1-%d）", index, len(candidates))
	}
	return index - 1, reason, nil
}

// selectTrackWithAI asks an OpenAI-compatible chat completions endpoint to
// pick the best candidate. A returned index of -1 means the model explicitly
// found no matching candidate; a non-nil error means the call/parse failed.
func (s *Server) callAIChat(ctx context.Context, cfg config.Config, systemPrompt, userPrompt string, temperature float64) (string, error) {
	endpoint, err := resolveAIEndpoint(cfg.AIAPIURL)
	if err != nil {
		return "", err
	}
	if strings.TrimSpace(cfg.AIModel) == "" {
		return "", errors.New("尚未配置 AI 模型名称")
	}
	client, err := aiHTTPClient(cfg)
	if err != nil {
		return "", err
	}
	payload := map[string]any{
		"model": cfg.AIModel,
		"messages": []map[string]string{
			{"role": "system", "content": systemPrompt},
			{"role": "user", "content": userPrompt},
		},
		"temperature": temperature,
		"stream":      false,
	}
	body, err := json.Marshal(payload)
	if err != nil {
		return "", err
	}
	reqCtx, cancel := context.WithTimeout(ctx, 30*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(reqCtx, http.MethodPost, endpoint, bytes.NewReader(body))
	if err != nil {
		return "", err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Accept", "application/json")
	version := strings.TrimSpace(s.version)
	if version == "" {
		version = "dev"
	}
	req.Header.Set("User-Agent", "MiniHomeMusic/"+version)
	// OpenCode Go (and compatible gateways) require a stable session ID for
	// routing/prompt caching; other OpenAI-compatible providers ignore it.
	req.Header.Set("x-opencode-session", aiSessionID(cfg))
	if key := strings.TrimSpace(cfg.AIAPIKey); key != "" {
		req.Header.Set("Authorization", "Bearer "+key)
	}
	resp, err := client.Do(req)
	if err != nil {
		return "", fmt.Errorf("请求 AI 接口失败: %s", redact.Text(err.Error()))
	}
	defer resp.Body.Close()
	data, err := io.ReadAll(io.LimitReader(resp.Body, 2<<20))
	if err != nil {
		return "", fmt.Errorf("读取 AI 响应失败: %s", redact.Text(err.Error()))
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		// Do not copy the raw upstream body into logs or audit entries: it may
		// echo request details or provider-side credentials.
		return "", fmt.Errorf("AI 接口返回 HTTP %d（响应 %d 字节）", resp.StatusCode, len(data))
	}
	var parsed struct {
		Choices []struct {
			Message struct {
				Content json.RawMessage `json:"content"`
			} `json:"message"`
			Text string `json:"text"`
		} `json:"choices"`
		OutputText string `json:"output_text"`
	}
	if err := json.Unmarshal(data, &parsed); err != nil {
		return "", fmt.Errorf("解析 AI 接口响应失败: %w", err)
	}
	for _, choice := range parsed.Choices {
		if text := aiMessageText(choice.Message.Content); text != "" {
			return text, nil
		}
		if strings.TrimSpace(choice.Text) != "" {
			return strings.TrimSpace(choice.Text), nil
		}
	}
	if strings.TrimSpace(parsed.OutputText) != "" {
		return strings.TrimSpace(parsed.OutputText), nil
	}
	return "", errors.New("AI 接口返回内容为空")
}

func (s *Server) selectTrackWithAI(ctx context.Context, cfg config.Config, query string, candidates []model.Track) (int, string, error) {
	if len(candidates) == 0 {
		return -1, "", nil
	}
	if len(candidates) > aiSelectionCandidateLimit {
		candidates = candidates[:aiSelectionCandidateLimit]
	}
	systemPrompt, userPrompt := buildAISelectionPrompt(query, candidates)
	content, err := s.callAIChat(ctx, cfg, systemPrompt, userPrompt, 0)
	if err != nil {
		return 0, "", err
	}
	return parseAISelection(content, candidates)
}
