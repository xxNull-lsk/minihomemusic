#!/usr/bin/env bash
# Build the embedded Go core (c-shared) for the MiniHomeMusic Flutter client.
#
# Usage:
#   build_go_core.sh web
#   build_go_core.sh desktop <output-path>
#   build_go_core.sh android <jniLibs-root>
#   build_go_core.sh android-abi <abi> <output-so>
#
# The core reuses minihomemusic/ unchanged except for the thin cmd/mhmcore
# adapter, so all server features stay in one codebase.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLIENT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
REPO_ROOT="$(cd "$CLIENT_DIR/.." && pwd)"
APP_DIR="$REPO_ROOT/minihomemusic"

# Common tool locations for GUI builds (Xcode / IDE) where PATH is minimal.
export PATH="$PATH:/usr/local/bin:/opt/homebrew/bin:$HOME/go/bin:/usr/local/go/bin"
if [ -n "${GOPATH:-}" ]; then
  export PATH="$PATH:$GOPATH/bin"
fi

find_go() {
  if [ -n "${GO:-}" ] && [ -x "${GO}" ]; then
    printf '%s\n' "${GO}"
    return 0
  fi
  if command -v go >/dev/null 2>&1; then
    command -v go
    return 0
  fi
  local candidate
  for candidate in /usr/local/go/bin/go /opt/homebrew/bin/go /usr/local/bin/go /c/Program\ Files/Go/bin/go.exe /c/Go/bin/go.exe; do
    if [ -x "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  echo "未找到 go，请安装 Go 1.24+ 或设置 GO 环境变量" >&2
  return 1
}

find_npm() {
  if command -v "${NPM:-npm}" >/dev/null 2>&1; then
    command -v "${NPM:-npm}"
    return 0
  fi
  local candidate
  for candidate in "$HOME"/apps/nvm/versions/node/*/bin/npm "$HOME"/.nvm/versions/node/*/bin/npm /opt/homebrew/bin/npm /usr/local/bin/npm; do
    if [ -x "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

web_digest() {
  local hash=(sha256sum)
  if ! command -v sha256sum >/dev/null 2>&1; then
    hash=(shasum -a 256)
  fi
  find "$1" \( -path ./node_modules -o -path ./dist \) -prune -o \
    -type f ! -path ./embed.go -exec "${hash[@]}" {} + | LC_ALL=C sort | "${hash[@]}"
}

ensure_web_dist() (
  cd "$APP_DIR/web"
  # Track names and contents (including deletions). Keep the stamp outside all:dist.
  local stamp=node_modules/.mhm-web.sha256 inputs outputs
  inputs="$(web_digest .)"
  if [ -f dist/index.html ] && [ -f "$stamp" ]; then
    outputs="$(web_digest dist)"
    if [ "$(<"$stamp")" = "$inputs $outputs" ]; then
      return 0
    fi
  fi
  local npm_bin
  npm_bin="$(find_npm || true)"
  if [ -z "$npm_bin" ]; then
    echo "内嵌网页资源缺失或过期，未找到 npm，请安装 Node.js 或设置 NPM" >&2
    return 1
  fi
  echo "==> 构建内嵌网页资源（npm ci + build）" >&2
  export PATH="$(dirname "$npm_bin"):$PATH"
  "$npm_bin" ci --no-audit --no-fund >&2
  "$npm_bin" run build >&2
  test -f dist/index.html
  outputs="$(web_digest dist)"
  printf '%s %s\n' "$inputs" "$outputs" > "$stamp"
)

find_ndk() {
  local sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
  if [ -z "$sdk" ] && [ -f "$CLIENT_DIR/android/local.properties" ]; then
    sdk="$(sed -n 's/^sdk\.dir=//p' "$CLIENT_DIR/android/local.properties" | head -n 1)"
  fi
  if [ -z "$sdk" ]; then
    local candidate
    for candidate in "$HOME/Library/Android/sdk" "$HOME/Android/Sdk" "$HOME/apps/Android/Sdk" /opt/android-sdk /usr/lib/android-sdk; do
      if [ -d "$candidate" ]; then
        sdk="$candidate"
        break
      fi
    done
  fi
  if [ -n "${ANDROID_NDK_HOME:-}" ] && [ -d "${ANDROID_NDK_HOME}" ]; then
    printf '%s\n' "$ANDROID_NDK_HOME"
    return 0
  fi
  if [ -n "$sdk" ] && [ -d "$sdk/ndk" ]; then
    local latest
    latest="$(ls -1 "$sdk/ndk" 2>/dev/null | sort -V | tail -n 1)"
    if [ -n "$latest" ] && [ -d "$sdk/ndk/$latest" ]; then
      printf '%s\n' "$sdk/ndk/$latest"
      return 0
    fi
  fi
  echo "未找到 Android NDK，请安装 NDK 或设置 ANDROID_NDK_HOME" >&2
  return 1
}

ndk_toolchain() {
  local ndk="$1"
  local host_tag
  case "$(uname -s)" in
    Darwin*) host_tag="darwin-x86_64" ;;
    Linux*) host_tag="linux-x86_64" ;;
    MINGW*|MSYS*|CYGWIN*) host_tag="windows-x86_64" ;;
    *) host_tag="linux-x86_64" ;;
  esac
  local toolchain="$ndk/toolchains/llvm/prebuilt/$host_tag/bin"
  if [ ! -d "$toolchain" ]; then
    echo "未找到 NDK 工具链: $toolchain" >&2
    return 1
  fi
  printf '%s\n' "$toolchain"
}

build_android_abi() {
  local abi="$1"
  local out="$2"
  local go_bin="$3"
  local ndk toolchain goarch goarm cc
  ndk="$(find_ndk)"
  toolchain="$(ndk_toolchain "$ndk")"
  case "$abi" in
    arm64-v8a)
      goarch="arm64"; goarm=""; cc="$toolchain/aarch64-linux-android24-clang"
      ;;
    armeabi-v7a)
      goarch="arm"; goarm="7"; cc="$toolchain/armv7a-linux-androideabi24-clang"
      ;;
    x86_64)
      goarch="amd64"; goarm=""; cc="$toolchain/x86_64-linux-android24-clang"
      ;;
    *)
      echo "不支持的 Android ABI: $abi" >&2
      return 1
      ;;
  esac
  if [ ! -x "$cc" ]; then
    echo "未找到 NDK 编译器: $cc" >&2
    return 1
  fi
  mkdir -p "$(dirname "$out")"
  echo "==> 编译内嵌 Go 核心（android/${abi}）"
  (
    cd "$APP_DIR"
    if [ -n "$goarm" ]; then
      CGO_ENABLED=1 GOOS=android GOARCH="$goarch" GOARM="$goarm" CC="$cc" \
        "$go_bin" build -buildvcs=false -buildmode=c-shared -trimpath \
        -ldflags "-s -w -extldflags=-Wl,-z,max-page-size=16384" \
        -o "$out" ./cmd/mhmcore
    else
      CGO_ENABLED=1 GOOS=android GOARCH="$goarch" CC="$cc" \
        "$go_bin" build -buildvcs=false -buildmode=c-shared -trimpath \
        -ldflags "-s -w -extldflags=-Wl,-z,max-page-size=16384" \
        -o "$out" ./cmd/mhmcore
    fi
  )
  rm -f "${out%.*}.h"
}

build_desktop_slice() (
  local out="$1" go_bin="$2" goos="$3" goarch="$4"
  echo "==> 编译内嵌 Go 核心（${goos}/${goarch}）"
  cd "$APP_DIR"
  CGO_ENABLED=1 GOOS="$goos" GOARCH="$goarch" \
    "$go_bin" build -buildvcs=false -buildmode=c-shared -trimpath \
    -ldflags "-s -w" -o "$out" ./cmd/mhmcore
)

build_macos() (
  local out="$1" go_bin="$2" tmp arch goarch
  local arches slices=()
  read -r -a arches <<< "${ARCHS:-$3}"
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/mhmcore.XXXXXXXX")"
  trap 'rm -rf "$tmp"' EXIT
  for arch in "${arches[@]}"; do
    case "$arch" in
      arm64) goarch=arm64 ;;
      x86_64|amd64) goarch=amd64; arch=x86_64 ;;
      *) echo "不支持的 macOS 架构: $arch" >&2; return 1 ;;
    esac
    local slice="$tmp/$arch/libmhmcore.dylib"
    mkdir -p "$(dirname "$slice")"
    # Go supplies clang's -arch flag from GOARCH for Darwin cgo and linking.
    build_desktop_slice "$slice" "$go_bin" darwin "$goarch"
    slices+=("$slice")
  done
  if [ "${#slices[@]}" -eq 1 ]; then
    mv -f "${slices[0]}" "$out"
  else
    xcrun lipo -create "${slices[@]}" -output "$out"
  fi
)

build_desktop() {
  local out="$1"
  local go_bin="$2"
  local goos goarch
  local uname_s
  uname_s="$(uname -s)"
  goos="$(cd "$APP_DIR" && env -u GOOS -u GOARCH "$go_bin" env GOOS)"
  goarch="${GOARCH:-$(cd "$APP_DIR" && env -u GOOS -u GOARCH "$go_bin" env GOARCH)}"
  case "$uname_s" in
    MINGW*|MSYS*|CYGWIN*) goos="windows" ;;
  esac
  if [ "$goos" != "windows" ] && [ "$goos" != "darwin" ] && [ "$goos" != "linux" ]; then
    echo "不支持的桌面平台: $goos" >&2
    return 1
  fi
  if [ "$goos" = "windows" ]; then
    local cc="${CC:-}"
    if [ -z "$cc" ]; then
      if command -v x86_64-w64-mingw32-gcc >/dev/null 2>&1; then
        cc="x86_64-w64-mingw32-gcc"
      elif command -v gcc >/dev/null 2>&1; then
        cc="gcc"
      else
        echo "Windows 构建内嵌 Go 核心需要 gcc（推荐 MSYS2 mingw-w64 的 x86_64-w64-mingw32-gcc）" >&2
        return 1
      fi
    fi
    export CC="$cc"
  fi
  mkdir -p "$(dirname "$out")"
  if [ "$goos" = darwin ]; then
    build_macos "$out" "$go_bin" "$goarch"
    return
  fi
  build_desktop_slice "$out" "$go_bin" "$goos" "$goarch"
  rm -f "${out%.*}.h"
}

MODE="${1:-}"
case "$MODE" in
  web)
    ensure_web_dist
    ;;
  desktop)
    OUT="${2:?缺少输出路径}"
    GO_BIN="$(find_go)"
    ensure_web_dist
    build_desktop "$OUT" "$GO_BIN"
    ;;
  android)
    OUT_DIR="${2:?缺少 jniLibs 目录}"
    GO_BIN="$(find_go)"
    ensure_web_dist
    for abi in arm64-v8a armeabi-v7a x86_64; do
      build_android_abi "$abi" "$OUT_DIR/$abi/libmhmcore.so" "$GO_BIN"
    done
    ;;
  android-abi)
    ABI="${2:?缺少 ABI}"
    OUT="${3:?缺少输出文件}"
    GO_BIN="$(find_go)"
    ensure_web_dist
    build_android_abi "$ABI" "$OUT" "$GO_BIN"
    ;;
  *)
    echo "用法: $0 web | desktop <output> | android <jniLibs-dir> | android-abi <abi> <output>" >&2
    exit 2
    ;;
esac
