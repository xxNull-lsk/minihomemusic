#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="$ROOT_DIR/minihomemusic"
DIST_DIR="$ROOT_DIR/dist"
VERSION_FILE="$ROOT_DIR/VERSION"

find_go() {
  if command -v "${GO:-go}" >/dev/null 2>&1; then
    command -v "${GO:-go}"
    return
  fi
  if [ -x "$HOME/.local/go/bin/go" ]; then
    printf '%s\n' "$HOME/.local/go/bin/go"
    return
  fi
  echo "未找到 go，请先安装 Go 1.24+ 或设置 GO 环境变量" >&2
  exit 1
}

find_npm() {
  if command -v "${NPM:-npm}" >/dev/null 2>&1; then
    command -v "${NPM:-npm}"
    return
  fi
  local candidate
  for candidate in "$HOME"/apps/nvm/versions/node/*/bin/npm "$HOME"/.nvm/versions/node/*/bin/npm; do
    if [ -x "$candidate" ]; then
      printf '%s\n' "$candidate"
      return
    fi
  done
  echo "未找到 npm，请先安装 Node.js 20+ 或设置 NPM 环境变量" >&2
  exit 1
}

GO_BIN="$(find_go)"
NPM_BIN="$(find_npm)"

if [ ! -f "$VERSION_FILE" ]; then
  printf '1.0.0\n' > "$VERSION_FILE"
fi
CURRENT_VERSION="$(tr -d '[:space:]' < "$VERSION_FILE")"
if [[ ! "$CURRENT_VERSION" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
  echo "版本文件 $VERSION_FILE 格式错误: $CURRENT_VERSION（应为 x.y.z）" >&2
  exit 1
fi
NEXT_VERSION="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.$((10#${BASH_REMATCH[3]} + 1))"

GOOS_VALUE="${GOOS:-$("$GO_BIN" env GOOS)}"
GOARCH_VALUE="${GOARCH:-$("$GO_BIN" env GOARCH)}"
ARTIFACT_BASE="minihomemusic-v${NEXT_VERSION}-${GOOS_VALUE}-${GOARCH_VALUE}"

WORK_DIR="$(mktemp -d)"
cleanup() {
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

echo "==> 构建前端（npm ci + build）"
(
  cd "$APP_DIR/web"
  PATH="$(dirname "$NPM_BIN"):$PATH" "$NPM_BIN" ci --no-audit --no-fund
  PATH="$(dirname "$NPM_BIN"):$PATH" "$NPM_BIN" run build
)

echo "==> 编译 MiniHomeMusic v${NEXT_VERSION}（${GOOS_VALUE}/${GOARCH_VALUE}）"
BUILD_DIR="$WORK_DIR/build"
mkdir -p "$BUILD_DIR"
BUILD_BIN="$BUILD_DIR/minihomemusic"
(
  cd "$APP_DIR"
  CGO_ENABLED="${CGO_ENABLED:-0}" GOOS="$GOOS_VALUE" GOARCH="$GOARCH_VALUE" \
    "$GO_BIN" build -trimpath -ldflags "-s -w -X main.version=${NEXT_VERSION}" -o "$BUILD_BIN" .
)

echo "==> 生成发布包"
PKG_NAME="minihomemusic"
PKG_DIR="$WORK_DIR/pkg/$PKG_NAME"
mkdir -p "$PKG_DIR/deploy"
cp "$BUILD_BIN" "$PKG_DIR/$PKG_NAME"
chmod 0755 "$PKG_DIR/$PKG_NAME"
cp "$APP_DIR/config.example.json" "$PKG_DIR/config.example.json"
cp "$APP_DIR/README.md" "$PKG_DIR/README.md"
cp "$ROOT_DIR/LICENSE" "$PKG_DIR/LICENSE"
if [ -f "$APP_DIR/deploy/minihomemusic.service" ]; then
  cp "$APP_DIR/deploy/minihomemusic.service" "$PKG_DIR/deploy/minihomemusic.service"
fi
printf '%s\n' "$NEXT_VERSION" > "$PKG_DIR/VERSION"

ARCHIVE_PATH="$WORK_DIR/${ARTIFACT_BASE}.tar.gz"
tar -C "$WORK_DIR/pkg" -czf "$ARCHIVE_PATH" "$PKG_NAME"

mkdir -p "$DIST_DIR"
BIN_ARTIFACT="$DIST_DIR/$ARTIFACT_BASE"
ARCHIVE_ARTIFACT="$DIST_DIR/${ARTIFACT_BASE}.tar.gz"
cp "$BUILD_BIN" "$BIN_ARTIFACT"
chmod 0755 "$BIN_ARTIFACT"
cp "$ARCHIVE_PATH" "$ARCHIVE_ARTIFACT"
ln -sfn "$(basename "$BIN_ARTIFACT")" "$DIST_DIR/minihomemusic"

(
  cd "$DIST_DIR"
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$(basename "$BIN_ARTIFACT")" "$(basename "$ARCHIVE_ARTIFACT")" > SHA256SUMS
  fi
)

printf '%s\n' "$NEXT_VERSION" > "$VERSION_FILE.tmp"
mv "$VERSION_FILE.tmp" "$VERSION_FILE"

echo "打包完成："
echo "  版本：${NEXT_VERSION}（下次打包将递增为最后一组数字 +1）"
echo "  二进制：${BIN_ARTIFACT}"
echo "  压缩包：${ARCHIVE_ARTIFACT}"
echo "  最新链接：${DIST_DIR}/minihomemusic"
echo "  版本文件：${VERSION_FILE}"
