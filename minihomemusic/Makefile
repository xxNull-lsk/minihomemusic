SHELL := /bin/bash
VERSION ?= $(shell cat ../VERSION 2>/dev/null || cat VERSION 2>/dev/null || echo 1.0.0)
GO ?= go
NPM ?= npm
BIN := bin/minihomemusic
LDFLAGS := -s -w -X main.version=$(VERSION)

.PHONY: all web build build-go package package-all package-host test test-race vet run dev-backend clean

all: build

# Build the React/Vite frontend into web/dist (embedded by the Go binary).
web:
	cd web && $(NPM) ci --no-audit --no-fund && $(NPM) run build

# Full single-binary build: Node build + Go build with embedded assets.
build: web
	$(GO) build -trimpath -ldflags "$(LDFLAGS)" -o $(BIN) .

# Fast Go-only build using the committed web/dist assets.
build-go:
	$(GO) build -trimpath -ldflags "$(LDFLAGS)" -o $(BIN) .

test:
	$(GO) test ./...

test-race:
	$(GO) test -race ./...

vet:
	$(GO) vet ./...

run: build-go
	./$(BIN)

dev-backend:
	$(GO) run . -listen 127.0.0.1 -port 8090

package:
	../package.sh $(TARGETS)

package-all:
	../package.sh --all

package-host:
	../package.sh host

clean:
	rm -rf bin web/dist
