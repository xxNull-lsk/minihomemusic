#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="$ROOT_DIR/minihomemusic"
WEB_DIR="$APP_DIR/web"
WEB_DIST="$WEB_DIR/dist"
OUT_DIR="$ROOT_DIR/bin"
VERSION_FILE="$ROOT_DIR/VERSION"

SKIP_WEB=0

usage() {
  cat <<'EOF'
用法: ./build.sh [选项]

默认全量编译当前宿主平台：先构建前端（npm ci + npm run build），再编译 Go 可执行文件到
仓库根目录 bin/。不打包、不生成压缩包、不更新版本号，也不提交 Git。

选项:
  --skip-web   跳过前端构建，复用已有 minihomemusic/web/dist 后只编译 Go
  --go-only    同 --skip-web
  -h, --help   显示帮助

环境变量:
  GO=...       指定 go 可执行文件
  NODE=...     指定 node 可执行文件
  NPM=...      指定 npm 可执行文件
EOF
}

for arg in "$@"; do
  case "$arg" in
    --skip-web|--go-only) SKIP_WEB=1 ;;
    -h|--help) usage; exit 0 ;;
    *)
      echo "未知参数: $arg" >&2
      usage >&2
      exit 2
      ;;
  esac
done

find_go() {
  if [ -n "${GO:-}" ]; then
    if [ -x "$GO" ]; then
      printf '%s\n' "$GO"
      return 0
    fi
    if command -v "$GO" >/dev/null 2>&1; then
      command -v "$GO"
      return 0
    fi
    echo "GO=${GO} 不可执行" >&2
    return 1
  fi
  if command -v go >/dev/null 2>&1; then
    command -v go
    return 0
  fi
  local candidate
  for candidate in "$HOME/.local/go/bin/go" "/usr/local/go/bin/go" "/usr/lib/go/bin/go"; do
    if [ -x "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  echo "未找到 go，请先安装 Go 1.24+ 或设置 GO 环境变量" >&2
  return 1
}

find_npm() {
  if [ -n "${NPM:-}" ]; then
    if [ -x "$NPM" ]; then
      printf '%s\n' "$NPM"
      return 0
    fi
    if command -v "$NPM" >/dev/null 2>&1; then
      command -v "$NPM"
      return 0
    fi
    echo "NPM=${NPM} 不可执行" >&2
    return 1
  fi
  if command -v npm >/dev/null 2>&1; then
    command -v npm
    return 0
  fi
  local candidate
  for candidate in "$HOME"/apps/nvm/versions/node/*/bin/npm "$HOME"/.nvm/versions/node/*/bin/npm; do
    if [ -x "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  echo "未找到 npm，请先安装 Node.js 20+ 或设置 NPM 环境变量" >&2
  return 1
}

find_node() {
  if [ -n "${NODE:-}" ]; then
    if [ -x "$NODE" ]; then
      printf '%s\n' "$NODE"
      return 0
    fi
    if command -v "$NODE" >/dev/null 2>&1; then
      command -v "$NODE"
      return 0
    fi
    echo "NODE=${NODE} 不可执行" >&2
    return 1
  fi
  if command -v node >/dev/null 2>&1; then
    command -v node
    return 0
  fi
  return 1
}

build_web() {
  local npm_bin node_bin node_dir
  npm_bin="$(find_npm)" || return 1
  node_dir="$(dirname "$npm_bin")"
  if node_bin="$(find_node)"; then
    node_dir="$(dirname "$node_bin"):$node_dir"
  fi
  echo "==> 构建前端（npm ci + npm run build）"
  (
    cd "$WEB_DIR"
    PATH="$node_dir:$PATH" "$npm_bin" ci --no-audit --no-fund
    PATH="$node_dir:$PATH" "$npm_bin" run build
  )
}

if [ "$SKIP_WEB" = 1 ]; then
  if [ ! -f "$WEB_DIST/index.html" ]; then
    echo "未找到 $WEB_DIST/index.html；请先完整执行 ./build.sh 构建前端，或提供已有 web/dist" >&2
    exit 1
  fi
  echo "==> 跳过前端构建，复用已有产物: $WEB_DIST"
else
  build_web
fi

GO_BIN="$(find_go)" || exit 1
if [ ! -f "$VERSION_FILE" ]; then
  VERSION="dev"
else
  VERSION="$(tr -d '[:space:]' < "$VERSION_FILE")"
  [ -n "$VERSION" ] || VERSION="dev"
fi

TARGET_OS="${GOOS:-$("$GO_BIN" env GOOS 2>/dev/null || true)}"
BIN_NAME="minihomemusic"
if [ "$TARGET_OS" = "windows" ]; then
  BIN_NAME="${BIN_NAME}.exe"
fi
OUT_BIN="$OUT_DIR/$BIN_NAME"

mkdir -p "$OUT_DIR"
echo "==> 编译 MiniHomeMusic v${VERSION} -> $OUT_BIN"
(
  cd "$APP_DIR"
  "$GO_BIN" build -trimpath -ldflags "-s -w -X main.version=${VERSION}" -o "$OUT_BIN" .
)
chmod +x "$OUT_BIN" 2>/dev/null || true
echo "==> 编译完成: $OUT_BIN"
