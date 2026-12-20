#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="$ROOT_DIR/minihomemusic"
DIST_DIR="$ROOT_DIR/dist"
VERSION_FILE="$ROOT_DIR/VERSION"
ALL_TARGETS="linux/amd64 linux/arm64 linux/arm darwin/amd64 darwin/arm64 windows/amd64 windows/arm64"

usage() {
  cat <<'EOF'
用法: ./package.sh [选项] [目标 ...]

目标平台（省略时默认打包全部平台）:
  all                 全部支持平台
  host                当前宿主平台
  linux/amd64         Linux x86_64
  linux/arm64         Linux ARM64 (aarch64)
  linux/arm           Linux ARMv7 32 位（默认 GOARM=7，可用 GOARM 覆盖）
  darwin/amd64        macOS Intel
  darwin/arm64        macOS Apple Silicon
  windows/amd64       Windows x86_64
  windows/arm64       Windows ARM64

也可以用 TARGETS 环境变量（逗号或空格分隔）指定目标，
或用 GOOS/GOARCH 覆盖单一目标，例如:
  TARGETS="linux/arm64,darwin/arm64" ./package.sh
  GOOS=windows GOARCH=amd64 ./package.sh

示例:
  ./package.sh                                  # 打包全部平台
  ./package.sh --all                            # 同上
  ./package.sh linux/arm64 windows/amd64        # 只打包指定平台
  ./package.sh host                             # 只打包当前平台
EOF
}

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

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  elif command -v openssl >/dev/null 2>&1; then
    openssl dgst -sha256 "$1" | awk '{print $NF}'
  else
    return 1
  fi
}

make_zip() {
  local parent_dir="$1"
  local entry_name="$2"
  local archive_path="$3"
  if command -v zip >/dev/null 2>&1; then
    (cd "$parent_dir" && zip -qr "$archive_path" "$entry_name")
    return
  fi
  if command -v python3 >/dev/null 2>&1; then
    python3 - "$parent_dir" "$entry_name" "$archive_path" <<'PY'
import os
import sys
import zipfile

parent_dir, entry_name, archive_path = sys.argv[1:4]
source_dir = os.path.join(parent_dir, entry_name)
with zipfile.ZipFile(archive_path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
    for root, dirs, files in os.walk(source_dir):
        dirs.sort()
        files.sort()
        for name in files:
            full_path = os.path.join(root, name)
            rel_path = os.path.relpath(full_path, parent_dir)
            zf.write(full_path, rel_path.replace(os.sep, "/"))
PY
    return
  fi
  echo "无法创建 Windows 压缩包：需要 zip 或 python3 命令" >&2
  exit 1
}

TARGET_INPUTS=()
if [ $# -gt 0 ]; then
  for arg in "$@"; do
    case "$arg" in
      -h|--help) usage; exit 0 ;;
      --all) TARGET_INPUTS+=("all") ;;
      --host) TARGET_INPUTS+=("host") ;;
      *) TARGET_INPUTS+=("$arg") ;;
    esac
  done
elif [ -n "${TARGETS:-}" ]; then
  TARGETS_NORMALIZED="${TARGETS//,/ }"
  set -f
  for item in $TARGETS_NORMALIZED; do
    [ -n "$item" ] && TARGET_INPUTS+=("$item")
  done
  set +f
elif [ -n "${GOOS:-}" ] || [ -n "${GOARCH:-}" ]; then
  GO_BIN="$(find_go)"
  HOST_GOOS_FOR_ENV="$(env -u GOOS -u GOARCH "$GO_BIN" env GOOS)"
  HOST_GOARCH_FOR_ENV="$(env -u GOOS -u GOARCH "$GO_BIN" env GOARCH)"
  TARGET_INPUTS+=("${GOOS:-$HOST_GOOS_FOR_ENV}/${GOARCH:-$HOST_GOARCH_FOR_ENV}")
else
  TARGET_INPUTS=("all")
fi

GO_BIN="$(find_go)"
NPM_BIN="$(find_npm)"
HOST_GOOS="$(env -u GOOS -u GOARCH "$GO_BIN" env GOOS)"
HOST_GOARCH="$(env -u GOOS -u GOARCH "$GO_BIN" env GOARCH)"

if [ ! -f "$VERSION_FILE" ]; then
  printf '1.0.0\n' > "$VERSION_FILE"
fi
CURRENT_VERSION="$(tr -d '[:space:]' < "$VERSION_FILE")"
if [[ ! "$CURRENT_VERSION" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
  echo "版本文件 $VERSION_FILE 格式错误: $CURRENT_VERSION（应为 x.y.z）" >&2
  exit 1
fi
NEXT_VERSION="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.$((10#${BASH_REMATCH[3]} + 1))"

T_GOOS=()
T_GOARCH=()
T_GOARM=()
T_LABEL=()

add_target() {
  local goos="$1"
  local goarch="$2"
  local goarm="$3"
  local label="$4"
  local i
  for ((i = 0; i < ${#T_LABEL[@]}; i++)); do
    if [ "${T_GOOS[$i]}/${T_GOARCH[$i]}/${T_GOARM[$i]}" = "${goos}/${goarch}/${goarm}" ]; then
      return 0
    fi
  done
  T_GOOS+=("$goos")
  T_GOARCH+=("$goarch")
  T_GOARM+=("$goarm")
  T_LABEL+=("$label")
}

resolve_target() {
  local spec="$1"
  case "$spec" in
    all)
      local item
      for item in $ALL_TARGETS; do
        resolve_target "$item"
      done
      ;;
    host) resolve_target "${HOST_GOOS}/${HOST_GOARCH}" ;;
    linux/amd64) add_target linux amd64 "" linux-amd64 ;;
    linux/arm64|linux/arm64/v8) add_target linux arm64 "" linux-arm64 ;;
    linux/arm|linux/arm/v7|linux-armv7) add_target linux arm "${GOARM:-7}" linux-arm ;;
    darwin/amd64) add_target darwin amd64 "" darwin-amd64 ;;
    darwin/arm64) add_target darwin arm64 "" darwin-arm64 ;;
    windows/amd64) add_target windows amd64 "" windows-amd64 ;;
    windows/arm64) add_target windows arm64 "" windows-arm64 ;;
    *)
      echo "不支持的打包目标: $spec（运行 ./package.sh --help 查看支持列表）" >&2
      exit 1
      ;;
  esac
}

for spec in "${TARGET_INPUTS[@]}"; do
  resolve_target "$spec"
done
if [ "${#T_LABEL[@]}" -eq 0 ]; then
  echo "未指定任何打包目标" >&2
  exit 1
fi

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

mkdir -p "$DIST_DIR"
BUILD_ROOT="$WORK_DIR/build"
PKG_ROOT_BASE="$WORK_DIR/pkg"
mkdir -p "$BUILD_ROOT" "$PKG_ROOT_BASE"

PKG_NAME="minihomemusic"
SHA_FILES=()
HOST_LINK_TARGET=""
BUILT_RAW=()
BUILT_ARCHIVES=()

for ((i = 0; i < ${#T_LABEL[@]}; i++)); do
  TARGET_OS="${T_GOOS[$i]}"
  TARGET_ARCH="${T_GOARCH[$i]}"
  TARGET_ARM="${T_GOARM[$i]}"
  TARGET_LABEL="${T_LABEL[$i]}"

  echo "==> 编译 MiniHomeMusic v${NEXT_VERSION}（${TARGET_OS}/${TARGET_ARCH}${TARGET_ARM:+ GOARM=$TARGET_ARM}）"
  BUILD_DIR="$BUILD_ROOT/$TARGET_LABEL"
  mkdir -p "$BUILD_DIR"
  BIN_NAME="$PKG_NAME"
  if [ "$TARGET_OS" = "windows" ]; then
    BIN_NAME="${PKG_NAME}.exe"
  fi
  BUILD_BIN="$BUILD_DIR/$BIN_NAME"
  (
    cd "$APP_DIR"
    if [ -n "$TARGET_ARM" ]; then
      CGO_ENABLED="${CGO_ENABLED:-0}" GOOS="$TARGET_OS" GOARCH="$TARGET_ARCH" GOARM="$TARGET_ARM" \
        "$GO_BIN" build -trimpath -ldflags "-s -w -X main.version=${NEXT_VERSION}" -o "$BUILD_BIN" .
    else
      CGO_ENABLED="${CGO_ENABLED:-0}" GOOS="$TARGET_OS" GOARCH="$TARGET_ARCH" \
        "$GO_BIN" build -trimpath -ldflags "-s -w -X main.version=${NEXT_VERSION}" -o "$BUILD_BIN" .
    fi
  )

  ARTIFACT_BASE="${PKG_NAME}-v${NEXT_VERSION}-${TARGET_LABEL}"
  if [ "$TARGET_OS" = "windows" ]; then
    BIN_ARTIFACT="$DIST_DIR/${ARTIFACT_BASE}.exe"
    ARCHIVE_ARTIFACT="$DIST_DIR/${ARTIFACT_BASE}.zip"
  else
    BIN_ARTIFACT="$DIST_DIR/${ARTIFACT_BASE}"
    ARCHIVE_ARTIFACT="$DIST_DIR/${ARTIFACT_BASE}.tar.gz"
  fi

  PKG_PARENT="$PKG_ROOT_BASE/$TARGET_LABEL"
  PKG_DIR="$PKG_PARENT/$PKG_NAME"
  rm -rf "$PKG_PARENT"
  mkdir -p "$PKG_DIR/deploy"
  cp "$BUILD_BIN" "$PKG_DIR/$BIN_NAME"
  chmod 0755 "$PKG_DIR/$BIN_NAME"
  cp "$APP_DIR/config.example.json" "$PKG_DIR/config.example.json"
  cp "$APP_DIR/README.md" "$PKG_DIR/README.md"
  cp "$ROOT_DIR/LICENSE" "$PKG_DIR/LICENSE"
  if [ -f "$ROOT_DIR/install.md" ]; then
    cp "$ROOT_DIR/install.md" "$PKG_DIR/install.md"
  fi
  if [ "$TARGET_OS" != "windows" ] && [ -f "$ROOT_DIR/install.sh" ]; then
    cp "$ROOT_DIR/install.sh" "$PKG_DIR/install.sh"
    chmod 0755 "$PKG_DIR/install.sh"
  fi
  printf '%s\n' "$NEXT_VERSION" > "$PKG_DIR/VERSION"

  case "$TARGET_OS" in
    linux)
      if [ -f "$APP_DIR/deploy/minihomemusic.service" ]; then
        cp "$APP_DIR/deploy/minihomemusic.service" "$PKG_DIR/deploy/minihomemusic.service"
      fi
      ;;
    darwin)
      if [ -f "$APP_DIR/deploy/com.minihomemusic.plist" ]; then
        cp "$APP_DIR/deploy/com.minihomemusic.plist" "$PKG_DIR/deploy/com.minihomemusic.plist"
      fi
      ;;
    windows)
      if [ -f "$APP_DIR/deploy/install-windows-task.ps1" ]; then
        cp "$APP_DIR/deploy/install-windows-task.ps1" "$PKG_DIR/deploy/install-windows-task.ps1"
      fi
      ;;
  esac
  if [ -z "$(ls -A "$PKG_DIR/deploy")" ]; then
    rmdir "$PKG_DIR/deploy"
  fi

  echo "==> 生成发布包（${TARGET_LABEL}）"
  ARCHIVE_PATH="$WORK_DIR/${ARTIFACT_BASE}$([ "$TARGET_OS" = "windows" ] && printf '.zip' || printf '.tar.gz')"
  if [ "$TARGET_OS" = "windows" ]; then
    make_zip "$PKG_PARENT" "$PKG_NAME" "$ARCHIVE_PATH"
  else
    tar -C "$PKG_PARENT" -czf "$ARCHIVE_PATH" "$PKG_NAME"
  fi

  cp "$BUILD_BIN" "$BIN_ARTIFACT"
  chmod 0755 "$BIN_ARTIFACT"
  cp "$ARCHIVE_PATH" "$ARCHIVE_ARTIFACT"
  SHA_FILES+=("$(basename "$BIN_ARTIFACT")" "$(basename "$ARCHIVE_ARTIFACT")")
  BUILT_RAW+=("$BIN_ARTIFACT")
  BUILT_ARCHIVES+=("$ARCHIVE_ARTIFACT")

  if [ "$TARGET_OS" = "$HOST_GOOS" ] && [ "$TARGET_ARCH" = "$HOST_GOARCH" ]; then
    HOST_LINK_TARGET="$(basename "$BIN_ARTIFACT")"
  fi
done

if command -v sha256sum >/dev/null 2>&1 || command -v shasum >/dev/null 2>&1 || command -v openssl >/dev/null 2>&1; then
  SHA_TMP="$DIST_DIR/SHA256SUMS.tmp"
  : > "$SHA_TMP"
  (
    cd "$DIST_DIR"
    for name in "${SHA_FILES[@]}"; do
      hash="$(sha256_of "$DIST_DIR/$name")"
      printf '%s  %s\n' "$hash" "$name" >> "$SHA_TMP"
    done
  )
  mv "$SHA_TMP" "$DIST_DIR/SHA256SUMS"
fi

if [ -n "$HOST_LINK_TARGET" ]; then
  ln -sfn "$HOST_LINK_TARGET" "$DIST_DIR/minihomemusic"
fi

printf '%s\n' "$NEXT_VERSION" > "$VERSION_FILE.tmp"
mv "$VERSION_FILE.tmp" "$VERSION_FILE"

echo "打包完成："
echo "  版本：${NEXT_VERSION}（下次打包将递增为最后一组数字 +1）"
for ((i = 0; i < ${#BUILT_RAW[@]}; i++)); do
  echo "  二进制：${BUILT_RAW[$i]}"
  echo "  压缩包：${BUILT_ARCHIVES[$i]}"
done
if [ -n "$HOST_LINK_TARGET" ]; then
  echo "  最新链接：${DIST_DIR}/minihomemusic -> ${HOST_LINK_TARGET}"
fi
echo "  校验值：${DIST_DIR}/SHA256SUMS"
echo "  版本文件：${VERSION_FILE}"
