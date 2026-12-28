#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DIST_DIR="$SCRIPT_DIR/dist"
TARGETS=()
BUILD_MODE="release"
SKIP_PUB=0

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
  --debug       生成 debug 构建（默认 release）
  --skip-pub    跳过 flutter pub get
  -h, --help    显示帮助

环境变量:
  FLUTTER=...                指定 flutter 可执行文件
  JAVA_HOME=...              Android 构建使用的 JDK（推荐 JDK 17/21）
  ANDROID_HOME=...           Android SDK 路径
  PUB_HOSTED_URL=...         默认 https://pub.flutter-io.cn
  FLUTTER_STORAGE_BASE_URL=... 默认 https://storage.flutter-io.cn

构建产物会复制到 client/dist/，同时打印原始 Flutter 输出路径。
EOF
}

for arg in "$@"; do
  case "$arg" in
    --debug) BUILD_MODE="debug" ;;
    --skip-pub) SKIP_PUB=1 ;;
    -h|--help) usage; exit 0 ;;
    host|android|linux|windows|macos|all) TARGETS+=("$arg") ;;
    *)
      echo "未知参数: $arg" >&2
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

if [ "$SKIP_PUB" -eq 0 ]; then
  echo "==> flutter pub get"
  "$FLUTTER_BIN" --no-version-check pub get
fi

mkdir -p "$DIST_DIR"
build_flag="--$BUILD_MODE"

for target in "${built_targets[@]}"; do
  echo "==> 构建 $target ($BUILD_MODE)"
  case "$target" in
    linux)
      needs_linux_tools
      "$FLUTTER_BIN" --no-version-check build linux "$build_flag"
      artifact="build/linux/x64/$BUILD_MODE/bundle"
      if [ "$BUILD_MODE" = "debug" ]; then
        archive="$DIST_DIR/minihomemusic-client-linux-x64-debug.tar.gz"
      else
        archive="$DIST_DIR/minihomemusic-client-linux-x64.tar.gz"
      fi
      tar -czf "$archive" -C "$SCRIPT_DIR/$artifact" .
      echo "    产物: $SCRIPT_DIR/$artifact"
      echo "    打包: $archive"
      ;;
    android)
      "$FLUTTER_BIN" --no-version-check build apk "$build_flag"
      apk_dir="build/app/outputs/flutter-apk"
      if [ "$BUILD_MODE" = "debug" ]; then
        source_apk="$apk_dir/app-debug.apk"
        dest_apk="$DIST_DIR/minihomemusic-client-android-debug.apk"
      else
        source_apk="$apk_dir/app-release.apk"
        dest_apk="$DIST_DIR/minihomemusic-client-android.apk"
      fi
      cp "$SCRIPT_DIR/$source_apk" "$dest_apk"
      echo "    产物: $SCRIPT_DIR/$source_apk"
      echo "    复制: $dest_apk"
      ;;
    windows)
      "$FLUTTER_BIN" --no-version-check build windows "$build_flag"
      artifact="build/windows/x64/runner/$([ "$BUILD_MODE" = "release" ] && printf 'Release' || printf 'Debug')"
      dest="$DIST_DIR/minihomemusic-client-windows-x64"
      rm -rf "$dest"
      cp -R "$SCRIPT_DIR/$artifact" "$dest"
      echo "    产物: $SCRIPT_DIR/$artifact"
      echo "    复制: $dest"
      ;;
    macos)
      "$FLUTTER_BIN" --no-version-check build macos "$build_flag"
      artifact="build/macos/Build/Products/$([ "$BUILD_MODE" = "release" ] && printf 'Release' || printf 'Debug')/minihomemusic_client.app"
      dest="$DIST_DIR/minihomemusic-client-macos.zip"
      ditto -c -k --sequesterRsrc --keepParent "$SCRIPT_DIR/$artifact" "$dest"
      echo "    产物: $SCRIPT_DIR/$artifact"
      echo "    打包: $dest"
      ;;
  esac
done

echo "完成。"
