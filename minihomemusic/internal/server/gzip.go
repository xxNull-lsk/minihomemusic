package server

import (
	"compress/gzip"
	"net/http"
	"strings"
)

// gzipResponseWriter compresses JSON API responses and server-sent events when
// the client advertises gzip support. Responses with other content types
// (audio streams, covers, static assets) pass through untouched.
type gzipResponseWriter struct {
	http.ResponseWriter
	writer  *gzip.Writer
	decided bool
	enabled bool
}

func acceptsGzip(r *http.Request) bool {
	for _, part := range strings.Split(r.Header.Get("Accept-Encoding"), ",") {
		token := strings.ToLower(strings.TrimSpace(part))
		if token == "gzip" || strings.HasPrefix(token, "gzip;") {
			return true
		}
	}
	return false
}

func newGzipResponseWriter(w http.ResponseWriter) *gzipResponseWriter {
	return &gzipResponseWriter{ResponseWriter: w}
}

func (w *gzipResponseWriter) decide(status int) {
	if w.decided {
		return
	}
	w.decided = true
	if status == http.StatusNoContent || status == http.StatusNotModified {
		return
	}
	contentType := strings.ToLower(w.Header().Get("Content-Type"))
	compressible := strings.Contains(contentType, "application/json") ||
		strings.HasPrefix(contentType, "text/event-stream")
	if !compressible {
		return
	}
	w.Header().Set("Content-Encoding", "gzip")
	w.Header().Add("Vary", "Accept-Encoding")
	w.Header().Del("Content-Length")
	w.writer = gzip.NewWriter(w.ResponseWriter)
	w.enabled = true
}

func (w *gzipResponseWriter) WriteHeader(status int) {
	w.decide(status)
	w.ResponseWriter.WriteHeader(status)
}

func (w *gzipResponseWriter) Write(data []byte) (int, error) {
	if !w.decided {
		w.decide(http.StatusOK)
	}
	if w.enabled {
		return w.writer.Write(data)
	}
	return w.ResponseWriter.Write(data)
}

func (w *gzipResponseWriter) Flush() {
	if !w.decided {
		w.decide(http.StatusOK)
	}
	if w.enabled {
		_ = w.writer.Flush()
	}
	if flusher, ok := w.ResponseWriter.(http.Flusher); ok {
		flusher.Flush()
	}
}

func (w *gzipResponseWriter) Close() error {
	if w.enabled && w.writer != nil {
		return w.writer.Close()
	}
	return nil
}

func (w *gzipResponseWriter) Unwrap() http.ResponseWriter {
	return w.ResponseWriter
}
