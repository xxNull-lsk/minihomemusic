package xiaomi

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"
)

// ConversationRecord is one utterance/answer pair from the Xiaomi speaker
// conversation history.
type ConversationRecord struct {
	Time    int64  `json:"time"`
	Query   string `json:"query"`
	Answer  string `json:"answer,omitempty"`
	Answers []struct {
		TTS struct {
			Text string `json:"text"`
		} `json:"tts"`
	} `json:"answers,omitempty"`
}

// LatestConversation reads the most recent voice interactions for a speaker.
// It is intentionally read-only and is polled by the voice command listener.
func (c *Client) LatestConversation(ctx context.Context, deviceID, hardware string) ([]ConversationRecord, error) {
	deviceID = strings.TrimSpace(deviceID)
	hardware = strings.TrimSpace(hardware)
	if deviceID == "" || hardware == "" {
		return nil, errors.New("缺少设备 ID 或型号")
	}
	params := url.Values{}
	params.Set("source", "dialogu")
	params.Set("hardware", hardware)
	params.Set("timestamp", strconv.FormatInt(time.Now().UnixMilli(), 10))
	params.Set("limit", "2")
	endpoint := "https://userprofile.mina.mi.com/device_profile/v2/conversation?" + params.Encode()

	var lastErr error
	for attempt := 0; attempt < 2; attempt++ {
		tok, err := c.ensureSession(ctx)
		if err != nil {
			return nil, err
		}
		req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
		if err != nil {
			return nil, err
		}
		req.Header.Set("User-Agent", mihomeUA)
		req.Header.Set("Cookie", fmt.Sprintf("deviceId=%s; userId=%s; serviceToken=%s",
			deviceID, tok.UserID.String(), tok.serviceToken()))
		resp, err := c.transport.Do(req)
		if err != nil {
			return nil, fmt.Errorf("读取小爱对话记录失败: %s", safeErrorText(err))
		}
		body, readErr := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
		_ = resp.Body.Close()
		if readErr != nil {
			return nil, fmt.Errorf("读取小爱对话记录失败: %s", safeErrorText(readErr))
		}
		var env struct {
			Code    int             `json:"code"`
			Message string          `json:"message"`
			Data    json.RawMessage `json:"data"`
		}
		parseErr := json.Unmarshal(body, &env)
		if resp.StatusCode != http.StatusOK || parseErr != nil || env.Code != 0 {
			if attempt == 0 && (resp.StatusCode == http.StatusUnauthorized || resp.StatusCode == http.StatusForbidden ||
				(parseErr == nil && (env.Code == 401 || env.Code == 70016 || strings.Contains(strings.ToLower(env.Message), "auth") || strings.Contains(env.Message, "登录")))) {
				c.log().Warn("小爱对话记录接口登录态失效，刷新登录后重试",
					"http_status", resp.StatusCode, "api_code", env.Code, "message", shortText(env.Message))
				c.invalidateServiceToken()
				lastErr = fmt.Errorf("读取小爱对话记录失败: %s", shortText(env.Message))
				continue
			}
			if resp.StatusCode != http.StatusOK {
				return nil, fmt.Errorf("读取小爱对话记录返回 HTTP %d", resp.StatusCode)
			}
			if parseErr != nil {
				return nil, fmt.Errorf("解析小爱对话记录失败: %w", parseErr)
			}
			return nil, fmt.Errorf("读取小爱对话记录错误: %s", shortText(env.Message))
		}

		data := bytes.TrimSpace(env.Data)
		if len(data) > 0 && data[0] == '"' {
			var raw string
			if err := json.Unmarshal(data, &raw); err == nil {
				data = []byte(raw)
			}
		}
		var payload struct {
			Records []ConversationRecord `json:"records"`
		}
		if err := json.Unmarshal(data, &payload); err != nil {
			return nil, fmt.Errorf("解析小爱对话记录数据失败: %w", err)
		}
		records := payload.Records
		if records == nil {
			records = []ConversationRecord{}
		}
		for i := range records {
			if strings.TrimSpace(records[i].Answer) == "" && len(records[i].Answers) > 0 {
				records[i].Answer = strings.TrimSpace(records[i].Answers[0].TTS.Text)
			}
		}
		return records, nil
	}
	if lastErr != nil {
		return nil, lastErr
	}
	return nil, errors.New("读取小爱对话记录失败")
}
