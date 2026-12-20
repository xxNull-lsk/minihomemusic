# --- Frontend build (runs on the build host architecture) ---
FROM --platform=$BUILDPLATFORM node:24-alpine AS web-builder
WORKDIR /src/web
COPY web/package.json web/package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY web/ ./
RUN npm run build

# --- Single static Go binary (cross-compiled for the target platform) ---
FROM --platform=$BUILDPLATFORM golang:1.24-alpine AS go-builder
ARG TARGETOS=linux
ARG TARGETARCH
ARG TARGETVARIANT
ARG VERSION=1.0.0
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
COPY --from=web-builder /src/web/dist ./web/dist
RUN set -eux; \
    target_os="${TARGETOS:-linux}"; \
    target_arch="${TARGETARCH:-$(go env GOARCH)}"; \
    target_arm="${TARGETVARIANT#v}"; \
    if [ -n "$target_arm" ]; then \
      CGO_ENABLED=0 GOOS="$target_os" GOARCH="$target_arch" GOARM="$target_arm" \
        go build -trimpath \
        -ldflags="-s -w -X main.version=${VERSION}" \
        -o /out/minihomemusic .; \
    else \
      CGO_ENABLED=0 GOOS="$target_os" GOARCH="$target_arch" \
        go build -trimpath \
        -ldflags="-s -w -X main.version=${VERSION}" \
        -o /out/minihomemusic .; \
    fi

# --- Minimal runtime: only the binary, CA certs and timezone data ---
FROM alpine:3.22
RUN apk add --no-cache ca-certificates tzdata
WORKDIR /data
COPY --from=go-builder /out/minihomemusic /usr/local/bin/minihomemusic
ENV MINIHOMEMUSIC_CONFIG=/data/conf/setting.json
ENV TZ=Asia/Shanghai
VOLUME ["/data"]
EXPOSE 8090
ENTRYPOINT ["/usr/local/bin/minihomemusic"]
