package server

import (
	"context"
	"errors"
	"io"
	"net/http"
	"strings"
	"time"
)

func (s *Server) handleAITest(w http.ResponseWriter, r *http.Request) {
	var body struct {
		AIAPIURL string `json:"ai_api_url"`
		AIAPIKey string `json:"ai_api_key"`
		AIModel  string `json:"ai_model"`
	}
	if err := decodeJSON(r, &body); err != nil && !errors.Is(err, io.EOF) {
		writeError(w, http.StatusBadRequest, "请求格式错误: "+err.Error())
		return
	}
	cfg := s.cfg.Get()
	if value := strings.TrimSpace(body.AIAPIURL); value != "" {
		cfg.AIAPIURL = value
	}
	if value := strings.TrimSpace(body.AIModel); value != "" {
		cfg.AIModel = value
	}
	// 留空时复用已保存的 API Key，方便只修改地址或模型后直接检测。
	if value := strings.TrimSpace(body.AIAPIKey); value != "" {
		cfg.AIAPIKey = value
	}
	if strings.TrimSpace(cfg.AIAPIURL) == "" {
		writeError(w, http.StatusBadRequest, "请填写 AI 接口地址")
		return
	}
	if _, err := resolveAIEndpoint(cfg.AIAPIURL); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	if strings.TrimSpace(cfg.AIModel) == "" {
		writeError(w, http.StatusBadRequest, "请填写模型名称")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 30*time.Second)
	defer cancel()
	start := time.Now()
	reply, err := s.callAIChat(ctx, cfg, "你是配置检测助手。", "请只回复 OK，不要输出其它内容。", 0)
	if err != nil {
		s.logger.Warn("AI 配置检测失败", "model", cfg.AIModel, "error", err.Error())
		writeError(w, http.StatusBadGateway, "AI 配置检测失败: "+err.Error())
		return
	}
	latency := time.Since(start).Milliseconds()
	reply = strings.TrimSpace(reply)
	if len([]rune(reply)) > 100 {
		reply = string([]rune(reply)[:100]) + "…"
	}
	s.logger.Info("AI 配置检测成功", "model", cfg.AIModel, "latency_ms", latency)
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":         true,
		"message":    "连接成功，模型配置可用",
		"model":      cfg.AIModel,
		"reply":      reply,
		"latency_ms": latency,
	})
}
