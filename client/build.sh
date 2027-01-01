#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
VERSION_FILE="$ROOT_DIR/VERSION"
DIST_ROOT="$ROOT_DIR/dist"
DIST_DIR=""
TARGETS=()
BUILD_MODE="release"
SKIP_PUB=0
VERSION_OVERRIDE="${CLIENT_VERSION:-}"

usage() {
  cat <<'EOF'
用法: ./build.sh [选项] [目标...]

目标:
  host      当前宿主平台（Linux / macOS / Windows），默认目标
  android   Android APK（需要 Android SDK 与 JDK 17+）
  linux     Linux 桌面（仅 Linux 宿主）
  windows   Windows 桌面（仅 Windows 宿主）
  macos     macOS 桌面（仅 macOS 宿主）
  all       当前宿主平台 + Android

选项:
  --debug            生成 debug 构建（默认 release）
  --skip-pub         跳过 flutter pub get
  --version X.Y.Z    指定客户端版本号（默认读取仓库根目录 VERSION）
  -h, --help         显示帮助

环境变量:
  FLUTTER=...                指定 flutter 可执行文件
  CLIENT_VERSION=...         指定客户端版本号（等同 --version）
  JAVA_HOME=...              Android 构建使用的 JDK（推荐 JDK 17/21）
  ANDROID_HOME=...           Android SDK 路径
  PUB_HOSTED_URL=...         默认 https://pub.flutter-io.cn
  FLUTTER_STORAGE_BASE_URL=... 默认 https://storage.flutter-io.cn

构建产物会按版本输出到仓库根目录 dist/v<版本>/，同时打印原始 Flutter 输出路径。
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --debug) BUILD_MODE="debug"; shift ;;
    --skip-pub) SKIP_PUB=1; shift ;;
    --version)
      if [ $# -lt 2 ]; then
        echo "--version 需要一个版本号（如 1.0.36）" >&2
        exit 2
      fi
      VERSION_OVERRIDE="$2"
      shift 2
      ;;
    --version=*) VERSION_OVERRIDE="${1#*=}"; shift ;;
    -h|--help) usage; exit 0 ;;
    host|android|linux|windows|macos|all) TARGETS+=("$1"); shift ;;
    *)
      echo "未知参数: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

detect_host() {
  case "$(uname -s)" in
    Linux*) printf 'linux\n' ;;
    Darwin*) printf 'macos\n' ;;
    MINGW*|MSYS*|CYGWIN*) printf 'windows\n' ;;
    *) printf 'unknown\n' ;;
  esac
}

HOST="$(detect_host)"
if [ "${#TARGETS[@]}" -eq 0 ]; then
  TARGETS=("host")
fi

if [ -z "$VERSION_OVERRIDE" ]; then
  if [ ! -f "$VERSION_FILE" ]; then
    echo "未找到版本文件：$VERSION_FILE" >&2
    exit 1
  fi
  VERSION_OVERRIDE="$(tr -d '[:space:]' < "$VERSION_FILE")"
fi
VERSION="${VERSION_OVERRIDE#v}"
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "版本号格式错误: $VERSION_OVERRIDE（应为 x.y.z）" >&2
  exit 1
fi
IFS='.' read -r VERSION_MAJOR VERSION_MINOR VERSION_PATCH <<< "$VERSION"
# Keep the build number within Windows VERSIONINFO's 16-bit field limit (<= 65535)
# while staying monotonic for x.y.z (minor/patch < 100).
BUILD_NUMBER=$((10#$VERSION_MAJOR * 10000 + 10#$VERSION_MINOR * 100 + 10#$VERSION_PATCH))
DIST_DIR="$DIST_ROOT/v${VERSION}"

EXPANDED=()
for target in "${TARGETS[@]}"; do
  case "$target" in
    host) EXPANDED+=("$HOST") ;;
    all)
      EXPANDED+=("$HOST")
      EXPANDED+=("android")
      ;;
    *) EXPANDED+=("$target") ;;
  esac
done

find_flutter() {
  if [ -n "${FLUTTER:-}" ]; then
    if [ -x "$FLUTTER" ] || command -v "$FLUTTER" >/dev/null 2>&1; then
      command -v "$FLUTTER" 2>/dev/null || printf '%s\n' "$FLUTTER"
      return 0
    fi
    echo "FLUTTER=$FLUTTER 不可执行" >&2
    return 1
  fi
  if command -v flutter >/dev/null 2>&1; then
    command -v flutter
    return 0
  fi
  local candidate
  for candidate in \
    "$HOME/apps/flutter/bin/flutter" \
    "$HOME/flutter/bin/flutter" \
    "$HOME/snap/flutter/common/flutter/bin/flutter" \
    /opt/flutter/bin/flutter \
    /usr/local/flutter/bin/flutter; do
    if [ -x "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  # Prefer the newest versioned SDK when several are installed side by side.
  while IFS= read -r candidate; do
    if [ -n "$candidate" ] && [ -x "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done < <(ls -d "$HOME"/apps/flutter_linux_*/flutter/bin/flutter 2>/dev/null | sort -Vr)
  echo "未找到 flutter，请安装 Flutter 3.35+ 或设置 FLUTTER 环境变量" >&2
  return 1
}

FLUTTER_BIN="$(find_flutter)"
export PATH="$(dirname "$FLUTTER_BIN"):$PATH"

# Use reachable mirrors by default for users in mainland China; override the
# environment variables to use the official hosts.
export PUB_HOSTED_URL="${PUB_HOSTED_URL:-https://pub.flutter-io.cn}"
export FLUTTER_STORAGE_BASE_URL="${FLUTTER_STORAGE_BASE_URL:-https://storage.flutter-io.cn}"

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

ensure_web_dist() {
  if [ -f "$ROOT_DIR/minihomemusic/web/dist/index.html" ]; then
    return 0
  fi
  local npm_bin
  npm_bin="$(find_npm || true)"
  if [ -z "$npm_bin" ]; then
    echo "缺少 minihomemusic/web/dist 且未找到 npm；请先运行 make -C minihomemusic web" >&2
    exit 1
  fi
  echo "==> 构建内嵌网页资源（npm ci + build）"
  (
    cd "$ROOT_DIR/minihomemusic/web"
    PATH="$(dirname "$npm_bin"):$PATH" "$npm_bin" ci --no-audit --no-fund
    PATH="$(dirname "$npm_bin"):$PATH" "$npm_bin" run build
  )
}

needs_linux_tools() {
  if ! command -v cmake >/dev/null 2>&1; then
    local candidate
    for candidate in "$HOME"/apps/cmake-*/bin "$HOME"/cmake/bin /opt/cmake/bin; do
      if [ -x "$candidate/cmake" ]; then
        export PATH="$candidate:$PATH"
        break
      fi
    done
  fi
  command -v cmake >/dev/null 2>&1 || {
    echo "未找到 cmake，请安装 CMake、Ninja、clang 以及 GTK/GStreamer 开发库" >&2
    exit 1
  }
  command -v ninja >/dev/null 2>&1 || {
    echo "未找到 ninja，请安装 ninja-build" >&2
    exit 1
  }
}

prepare_android_env() {
  if [ -z "${ANDROID_HOME:-}" ]; then
    local candidate
    for candidate in "$HOME/Android/Sdk" "$HOME/apps/Android/Sdk" /opt/android-sdk /usr/lib/android-sdk; do
      if [ -d "$candidate" ]; then
        export ANDROID_HOME="$candidate"
        break
      fi
    done
  fi
  if [ -n "${ANDROID_HOME:-}" ]; then
    export ANDROID_SDK_ROOT="${ANDROID_SDK_ROOT:-$ANDROID_HOME}"
    export PATH="$ANDROID_HOME/platform-tools:$PATH"
  fi

  if [ -z "${JAVA_HOME:-}" ]; then
    local candidate
    for candidate in \
      "$HOME"/apps/android-studio*/android-studio/jbr \
      "$HOME"/android-studio/jbr \
      /opt/android-studio/jbr \
      /usr/lib/jvm/java-17-openjdk* \
      /usr/lib/jvm/java-21-openjdk* \
      /usr/lib/jvm/java-17* \
      /usr/lib/jvm/java-21*; do
      if [ -x "$candidate/bin/java" ]; then
        export JAVA_HOME="$candidate"
        break
      fi
    done
  fi
  if [ -n "${JAVA_HOME:-}" ]; then
    export PATH="$JAVA_HOME/bin:$PATH"
  fi

  if [ -z "${ANDROID_HOME:-}" ] || [ ! -d "${ANDROID_HOME}" ]; then
    echo "未找到 Android SDK，请安装 Android SDK 并设置 ANDROID_HOME" >&2
    exit 1
  fi
  if ! command -v java >/dev/null 2>&1; then
    echo "未找到 java，请安装 JDK 17 或 21 并设置 JAVA_HOME" >&2
    exit 1
  fi
}

built_targets=()
for target in "${EXPANDED[@]}"; do
  case "$target" in
    linux|macos|windows)
      if [ "$target" != "$HOST" ]; then
        echo "目标 $target 只能在 $target 宿主上构建（当前宿主: $HOST）" >&2
        exit 1
      fi
      ;;
    android)
      prepare_android_env
      ;;
    unknown)
      echo "无法识别当前宿主系统，请显式指定目标" >&2
      exit 1
      ;;
  esac
  built_targets+=("$target")
done

ensure_web_dist

if [ "$SKIP_PUB" -eq 0 ]; then
  echo "==> flutter pub get"
  "$FLUTTER_BIN" --no-version-check pub get
fi

mkdir -p "$DIST_DIR"
build_flag="--$BUILD_MODE"

flutter_build() {
  local target="$1"
  "$FLUTTER_BIN" --no-version-check build "$target" "$build_flag" \
    --build-name="$VERSION" \
    --build-number="$BUILD_NUMBER" \
    --dart-define="CLIENT_VERSION=$VERSION"
}

update_sha256sums() {
  if ! command -v sha256sum >/dev/null 2>&1 &&
    ! command -v shasum >/dev/null 2>&1 &&
    ! command -v openssl >/dev/null 2>&1; then
    return 0
  fi
  local tmp="$DIST_DIR/SHA256SUMS.tmp"
  : > "$tmp"
  local path name hash
  for path in "$DIST_DIR"/*; do
    [ -f "$path" ] || continue
    name="${path##*/}"
    case "$name" in
      SHA256SUMS|SHA256SUMS.tmp|update.md) continue ;;
    esac
    if command -v sha256sum >/dev/null 2>&1; then
      hash="$(sha256sum "$path" | awk '{print $1}')"
    elif command -v shasum >/dev/null 2>&1; then
      hash="$(shasum -a 256 "$path" | awk '{print $1}')"
    else
      hash="$(openssl dgst -sha256 "$path" | awk '{print $NF}')"
    fi
    printf '%s  %s\n' "$hash" "$name" >> "$tmp"
  done
  mv "$tmp" "$DIST_DIR/SHA256SUMS"
}

echo "==> 客户端版本：v${VERSION}（build ${BUILD_NUMBER}）"

for target in "${built_targets[@]}"; do
  echo "==> 构建 $target ($BUILD_MODE)"
  case "$target" in
    linux)
      needs_linux_tools
      flutter_build linux
      artifact="build/linux/x64/$BUILD_MODE/bundle"
      printf '%s\n' "$VERSION" > "$SCRIPT_DIR/$artifact/VERSION"
      cp "$SCRIPT_DIR/linux/install.sh" "$SCRIPT_DIR/$artifact/install.sh"
      chmod 0755 "$SCRIPT_DIR/$artifact/install.sh"
      cp "$SCRIPT_DIR/linux/app_icon.png" "$SCRIPT_DIR/$artifact/app_icon.png"
      if [ "$BUILD_MODE" = "debug" ]; then
        archive="$DIST_DIR/minihomemusic-client-v${VERSION}-linux-x64-debug.tar.gz"
      else
        archive="$DIST_DIR/minihomemusic-client-v${VERSION}-linux-x64.tar.gz"
      fi
      tar -czf "$archive" -C "$SCRIPT_DIR/$artifact" .
      echo "    产物: $SCRIPT_DIR/$artifact"
      echo "    打包: $archive"
      ;;
    android)
      flutter_build apk
      apk_dir="build/app/outputs/flutter-apk"
      if [ "$BUILD_MODE" = "debug" ]; then
        source_apk="$apk_dir/app-debug.apk"
        dest_apk="$DIST_DIR/minihomemusic-client-v${VERSION}-android-debug.apk"
      else
        source_apk="$apk_dir/app-release.apk"
        dest_apk="$DIST_DIR/minihomemusic-client-v${VERSION}-android.apk"
      fi
      cp "$SCRIPT_DIR/$source_apk" "$dest_apk"
      echo "    产物: $SCRIPT_DIR/$source_apk"
      echo "    复制: $dest_apk"
      ;;
    windows)
      flutter_build windows
      artifact="build/windows/x64/runner/$([ "$BUILD_MODE" = "release" ] && printf 'Release' || printf 'Debug')"
      printf '%s\n' "$VERSION" > "$SCRIPT_DIR/$artifact/VERSION"
      if [ "$BUILD_MODE" = "debug" ]; then
        dest="$DIST_DIR/minihomemusic-client-v${VERSION}-windows-x64-debug"
      else
        dest="$DIST_DIR/minihomemusic-client-v${VERSION}-windows-x64"
      fi
      rm -rf "$dest"
      cp -R "$SCRIPT_DIR/$artifact" "$dest"
      echo "    产物: $SCRIPT_DIR/$artifact"
      echo "    复制: $dest"
      ;;
    macos)
      flutter_build macos
      artifact="build/macos/Build/Products/$([ "$BUILD_MODE" = "release" ] && printf 'Release' || printf 'Debug')/minihomemusic_client.app"
      if [ "$BUILD_MODE" = "debug" ]; then
        dest="$DIST_DIR/minihomemusic-client-v${VERSION}-macos-debug.zip"
      else
        dest="$DIST_DIR/minihomemusic-client-v${VERSION}-macos.zip"
      fi
      ditto -c -k --sequesterRsrc --keepParent "$SCRIPT_DIR/$artifact" "$dest"
      echo "    产物: $SCRIPT_DIR/$artifact"
      echo "    打包: $dest"
      ;;
  esac
done

update_sha256sums
echo "完成。"
echo "  版本目录: $DIST_DIR"
