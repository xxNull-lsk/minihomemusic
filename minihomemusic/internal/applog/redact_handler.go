package applog

import (
	"context"
	"log/slog"

	"minihomemusic/internal/redact"
)

// RedactingHandler wraps a slog.Handler and masks secrets in messages and
// attributes before they are written to stdout or retained in memory.
type RedactingHandler struct {
	next slog.Handler
}

// NewRedactingHandler returns a handler that redacts secrets before delegating
// to next.
func NewRedactingHandler(next slog.Handler) slog.Handler {
	if next == nil {
		return nil
	}
	return &RedactingHandler{next: next}
}

func (h *RedactingHandler) Enabled(ctx context.Context, level slog.Level) bool {
	return h.next.Enabled(ctx, level)
}

func (h *RedactingHandler) Handle(ctx context.Context, record slog.Record) error {
	clean := slog.NewRecord(record.Time, record.Level, redact.Text(record.Message), record.PC)
	record.Attrs(func(attr slog.Attr) bool {
		clean.AddAttrs(redactAttr(attr))
		return true
	})
	return h.next.Handle(ctx, clean)
}

func (h *RedactingHandler) WithAttrs(attrs []slog.Attr) slog.Handler {
	clean := make([]slog.Attr, len(attrs))
	for i, attr := range attrs {
		clean[i] = redactAttr(attr)
	}
	return &RedactingHandler{next: h.next.WithAttrs(clean)}
}

func (h *RedactingHandler) WithGroup(name string) slog.Handler {
	return &RedactingHandler{next: h.next.WithGroup(name)}
}

func redactAttr(attr slog.Attr) slog.Attr {
	attr.Value = attr.Value.Resolve()
	if attr.Value.Kind() == slog.KindGroup {
		attrs := attr.Value.Group()
		clean := make([]slog.Attr, len(attrs))
		for i, item := range attrs {
			clean[i] = redactAttr(item)
		}
		return slog.Attr{Key: attr.Key, Value: slog.GroupValue(clean...)}
	}
	if redact.IsSensitiveKey(attr.Key) && !isPresenceAttr(attr.Value) {
		return slog.String(attr.Key, redact.Mask)
	}
	switch attr.Value.Kind() {
	case slog.KindString:
		return slog.String(attr.Key, redact.Text(attr.Value.String()))
	case slog.KindAny:
		switch value := attr.Value.Any().(type) {
		case error:
			return slog.String(attr.Key, redact.Text(value.Error()))
		case string:
			return slog.String(attr.Key, redact.Text(value))
		}
	}
	return attr
}

func isPresenceAttr(value slog.Value) bool {
	switch value.Kind() {
	case slog.KindBool, slog.KindInt64, slog.KindUint64, slog.KindFloat64:
		return true
	}
	return false
}
