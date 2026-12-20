package applog

import (
	"bytes"
	"strings"
	"testing"
)

func TestRingWriterTeesAndTrims(t *testing.T) {
	var out bytes.Buffer
	ring := NewRingWriter(&out, 32)
	for _, line := range []string{"first line\n", "second line\n", "third line\n"} {
		if n, err := ring.Write([]byte(line)); err != nil || n != len(line) {
			t.Fatalf("Write = %d, %v", n, err)
		}
	}
	if got := out.String(); got != "first line\nsecond line\nthird line\n" {
		t.Fatalf("tee output = %q", got)
	}
	text := ring.String()
	if len(text) > 32 {
		t.Fatalf("ring kept %d bytes, want <= 32", len(text))
	}
	if !strings.HasSuffix(text, "third line\n") || strings.Contains(text, "first line") {
		t.Fatalf("ring text = %q", text)
	}
}

func TestRingWriterDefaultsAndNilOutput(t *testing.T) {
	ring := NewRingWriter(nil, 0)
	if _, err := ring.Write([]byte("hello\n")); err != nil {
		t.Fatalf("Write: %v", err)
	}
	if ring.String() != "hello\n" {
		t.Fatalf("text = %q", ring.String())
	}
}
