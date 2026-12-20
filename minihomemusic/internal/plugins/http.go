package plugins

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"
)

type jsHTTPRequest struct {
	URL       string            `json:"url"`
	Method    string            `json:"method"`
	Headers   map[string]string `json:"headers"`
	Data      string            `json:"data"`
	TimeoutMs int               `json:"timeoutMs"`
}

type jsHTTPResponse struct {
	Status     int            `json:"status"`
	StatusText string         `json:"statusText"`
	Headers    map[string]any `json:"headers"`
	Data       string         `json:"data"`
}

const maxPluginHTTPResponse = 16 << 20

func (m *Manager) pluginHTTP(ctx context.Context, req jsHTTPRequest) (jsHTTPResponse, error) {
	rawURL := strings.TrimSpace(req.URL)
	if rawURL == "" {
		return jsHTTPResponse{}, errors.New("插件请求缺少 URL")
	}
	method := strings.ToUpper(strings.TrimSpace(req.Method))
	if method == "" {
		method = http.MethodGet
	}
	var body io.Reader
	if req.Data != "" {
		body = strings.NewReader(req.Data)
	}
	reqCtx := ctx
	var cancel context.CancelFunc
	timeout := req.TimeoutMs
	if timeout <= 0 {
		timeout = 15000
	}
	if timeout > 60000 {
		timeout = 60000
	}
	reqCtx, cancel = context.WithTimeout(ctx, time.Duration(timeout)*time.Millisecond)
	defer cancel()

	httpReq, err := http.NewRequestWithContext(reqCtx, method, rawURL, body)
	if err != nil {
		return jsHTTPResponse{}, fmt.Errorf("插件请求地址无效: %w", err)
	}
	for key, value := range req.Headers {
		key = strings.TrimSpace(key)
		if key == "" {
			continue
		}
		// Let Go's transport negotiate and transparently decompress responses.
		if strings.EqualFold(key, "accept-encoding") || strings.EqualFold(key, "content-length") {
			continue
		}
		if strings.EqualFold(key, "host") {
			httpReq.Host = value
			continue
		}
		httpReq.Header.Set(key, value)
	}
	if httpReq.Header.Get("User-Agent") == "" {
		httpReq.Header.Set("User-Agent", defaultPluginUA)
	}
	if httpReq.Header.Get("Accept") == "" {
		httpReq.Header.Set("Accept", "*/*")
	}
	resp, err := m.httpClient().Do(httpReq)
	if err != nil {
		if errors.Is(err, context.Canceled) || errors.Is(err, context.DeadlineExceeded) {
			return jsHTTPResponse{}, err
		}
		return jsHTTPResponse{}, fmt.Errorf("插件网络请求失败: %w", err)
	}
	defer resp.Body.Close()
	data, err := io.ReadAll(io.LimitReader(resp.Body, maxPluginHTTPResponse+1))
	if err != nil {
		return jsHTTPResponse{}, fmt.Errorf("读取插件响应失败: %w", err)
	}
	if len(data) > maxPluginHTTPResponse {
		return jsHTTPResponse{}, fmt.Errorf("插件响应超过大小限制（%d MB）", maxPluginHTTPResponse>>20)
	}
	headers := make(map[string]any, len(resp.Header))
	for key, values := range resp.Header {
		lower := strings.ToLower(key)
		if len(values) == 1 {
			headers[lower] = values[0]
		} else if len(values) > 1 {
			if lower == "set-cookie" {
				headers[lower] = values
			} else {
				headers[lower] = strings.Join(values, ", ")
			}
		}
	}
	return jsHTTPResponse{
		Status:     resp.StatusCode,
		StatusText: resp.Status,
		Headers:    headers,
		Data:       string(data),
	}, nil
}
