// Package applog keeps a bounded in-memory copy of the application log so it
// can be downloaded from the web UI for troubleshooting.
package applog

import (
	"bytes"
	"io"
	"sync"
)

// RingWriter tees log output to an optional writer (normally stdout) and keeps
// the most recent maxBytes in memory.
type RingWriter struct {
	mu  sync.Mutex
	out io.Writer
	max int
	buf []byte
}

// NewRingWriter creates a bounded log writer. A non-positive maxBytes defaults
// to 512 KiB.
func NewRingWriter(out io.Writer, maxBytes int) *RingWriter {
	if maxBytes <= 0 {
		maxBytes = 512 << 10
	}
	return &RingWriter{out: out, max: maxBytes}
}

func (w *RingWriter) Write(p []byte) (int, error) {
	var writeErr error
	if w.out != nil {
		if _, err := w.out.Write(p); err != nil {
			writeErr = err
		}
	}
	w.mu.Lock()
	w.buf = append(w.buf, p...)
	if len(w.buf) > w.max {
		cut := len(w.buf) - w.max
		if idx := bytes.IndexByte(w.buf[cut:], '\n'); idx >= 0 {
			cut += idx + 1
		}
		w.buf = append(w.buf[:0], w.buf[cut:]...)
	}
	w.mu.Unlock()
	if writeErr != nil {
		return 0, writeErr
	}
	return len(p), nil
}

// String returns a copy of the retained log text.
func (w *RingWriter) String() string {
	w.mu.Lock()
	defer w.mu.Unlock()
	return string(append([]byte(nil), w.buf...))
}
