#!/usr/bin/env bash
set -euo pipefail

APP_ID="minihomemusic-client"
DESKTOP_ID="com.minihomemusic.client"
APP_NAME="MiniHomeMusic"
APP_NAME_ZH="小家音乐台"
BIN_NAME="minihomemusic_client"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PREFIX_OVERRIDE=""

die() {
  printf '错误：%s\n' "$*" >&2
  exit 1
}

warn() {
  printf '警告：%s\n' "$*" >&2
}

info() {
  printf '==> %s\n' "$*"
}

is_root() {
  [ "$(id -u)" -eq 0 ]
}

usage() {
  cat <<'EOF'
用法: ./install.sh [选项]

安装 MiniHomeMusic Linux 桌面客户端，并创建桌面快捷方式和开始菜单项：
  - root 用户安装到 /opt/minihomemusic-client
  - 普通用户安装到 ~/.local/opt/minihomemusic-client
安装完成后会在安装目录生成 uninstall.sh，用于卸载程序并清理桌面和开始菜单项。

选项:
  --prefix DIR   指定安装目录（默认按当前用户权限自动选择）
  -h, --help     显示本帮助

示例:
  ./install.sh
  sudo ./install.sh
  ./install.sh --prefix ~/apps/minihomemusic-client
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --prefix)
      [ $# -ge 2 ] || die "--prefix 需要一个目录路径"
      PREFIX_OVERRIDE="$2"
      shift 2
      ;;
    --prefix=*)
      PREFIX_OVERRIDE="${1#*=}"
      shift
      ;;
    *)
      die "未知参数：$1（使用 --help 查看帮助）"
      ;;
  esac
done

for required in "$BIN_NAME" "lib" "data"; do
  [ -e "$SCRIPT_DIR/$required" ] || die "请在解压后的 Linux 客户端发布包目录中运行 install.sh（缺少 $required）"
done

if [ -n "$PREFIX_OVERRIDE" ]; then
  PREFIX="$PREFIX_OVERRIDE"
elif is_root; then
  PREFIX="/opt/$APP_ID"
else
  PREFIX="$HOME/.local/opt/$APP_ID"
fi

mkdir -p "$PREFIX" || die "无法创建安装目录：$PREFIX（普通用户可使用默认的家目录安装方式，或通过 --prefix 指定可写目录）"
PREFIX="$(cd "$PREFIX" && pwd)"
case "$PREFIX" in
  "/"|"$HOME")
    die "安装目录不能是 / 或用户家目录：$PREFIX"
    ;;
esac

VERSION=""
if [ -f "$SCRIPT_DIR/VERSION" ]; then
  VERSION="$(tr -d '[:space:]' < "$SCRIPT_DIR/VERSION")"
fi

if is_root; then
  REQUIRE_ROOT=1
  MENU_DIR="/usr/share/applications"
  MENU_FILE="$MENU_DIR/$DESKTOP_ID.desktop"
  TARGET_USER="${SUDO_USER:-root}"
  if [ "$TARGET_USER" = "root" ]; then
    TARGET_HOME="${HOME:-/root}"
  else
    TARGET_HOME="$(getent passwd "$TARGET_USER" 2>/dev/null | cut -d: -f6 || true)"
    [ -n "$TARGET_HOME" ] || TARGET_HOME="$HOME"
  fi
else
  REQUIRE_ROOT=0
  MENU_DIR="$HOME/.local/share/applications"
  MENU_FILE="$MENU_DIR/$DESKTOP_ID.desktop"
  TARGET_USER="$(id -un)"
  TARGET_HOME="$HOME"
fi

resolve_desktop_dir() {
  local home="$1"
  local user="$2"
  local candidate=""
  if is_root && [ "$user" != "root" ]; then
    if command -v runuser >/dev/null 2>&1; then
      candidate="$(runuser -u "$user" -- xdg-user-dir DESKTOP 2>/dev/null || true)"
    fi
  elif command -v xdg-user-dir >/dev/null 2>&1; then
    candidate="$(xdg-user-dir DESKTOP 2>/dev/null || true)"
  fi
  candidate="${candidate%/}"
  if [ -z "$candidate" ] || [ "$candidate" = "$home" ] || [ "$candidate" = "/" ]; then
    if [ -d "$home/Desktop" ]; then
      candidate="$home/Desktop"
    elif [ -d "$home/桌面" ]; then
      candidate="$home/桌面"
    else
      candidate="$home/Desktop"
    fi
  fi
  printf '%s\n' "$candidate"
}

DESKTOP_DIR="$(resolve_desktop_dir "$TARGET_HOME" "$TARGET_USER")"
DESKTOP_FILE="$DESKTOP_DIR/$DESKTOP_ID.desktop"

desktop_exec_quote() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//\`/\\\`}"
  s="${s//\$/\\\$}"
  printf '"%s"' "$s"
}

write_desktop_file() {
  local target="$1"
  mkdir -p "$(dirname "$target")" || return 1
  {
    printf '%s\n' '[Desktop Entry]'
    printf '%s\n' 'Type=Application'
    printf '%s\n' 'Version=1.0'
    printf 'Name=%s\n' "$APP_NAME"
    printf 'Name[zh_CN]=%s\n' "$APP_NAME_ZH"
    printf '%s\n' 'Comment=Connect to your MiniHomeMusic server'
    printf '%s\n' 'Comment[zh_CN]=连接你的 MiniHomeMusic 个人音乐服务'
    printf 'Exec=%s\n' "$(desktop_exec_quote "$PREFIX/$BIN_NAME")"
    if [ -f "$ICON_PATH" ]; then
      printf 'Icon=%s\n' "$ICON_PATH"
    fi
    printf '%s\n' 'Terminal=false'
    printf '%s\n' 'Categories=AudioVideo;Audio;Player;'
    printf '%s\n' 'StartupNotify=true'
    printf 'StartupWMClass=%s\n' "$DESKTOP_ID"
  } > "$target"
  chmod 0644 "$target"
}

trust_desktop_file() {
  local file="$1"
  if [ "$(id -u)" -eq 0 ]; then
    if [ "$TARGET_USER" != "root" ] && command -v runuser >/dev/null 2>&1 && command -v gio >/dev/null 2>&1; then
      runuser -u "$TARGET_USER" -- gio set "$file" metadata::trusted true >/dev/null 2>&1 || true
    fi
  elif command -v gio >/dev/null 2>&1; then
    gio set "$file" metadata::trusted true >/dev/null 2>&1 || true
  fi
}

info "安装 MiniHomeMusic Linux 客户端${VERSION:+ v$VERSION} 到 $PREFIX"
cp -a "$SCRIPT_DIR/." "$PREFIX/" || die "复制客户端文件失败"
chmod 0755 "$PREFIX/$BIN_NAME" 2>/dev/null || true
if [ -f "$PREFIX/install.sh" ]; then
  chmod 0755 "$PREFIX/install.sh" 2>/dev/null || true
fi
ICON_PATH="$PREFIX/app_icon.png"

# Replace desktop entries created by older installers, whose file name did not
# match the GTK application id (com.minihomemusic.client).
rm -f -- "$MENU_DIR/$APP_ID.desktop" "$DESKTOP_DIR/$APP_ID.desktop"

write_desktop_file "$MENU_FILE" || warn "无法创建开始菜单项：$MENU_FILE"
info "已创建开始菜单项：$MENU_FILE"

DESKTOP_DIR_CREATED=0
if [ ! -d "$DESKTOP_DIR" ]; then
  if mkdir -p "$DESKTOP_DIR"; then
    DESKTOP_DIR_CREATED=1
  else
    warn "无法创建桌面目录：$DESKTOP_DIR"
  fi
fi
if write_desktop_file "$DESKTOP_FILE"; then
  chmod 0755 "$DESKTOP_FILE" 2>/dev/null || true
  if is_root && [ "$TARGET_USER" != "root" ]; then
    if [ "$DESKTOP_DIR_CREATED" -eq 1 ]; then
      chown "$TARGET_USER": "$DESKTOP_DIR" 2>/dev/null || true
    fi
    chown "$TARGET_USER": "$DESKTOP_FILE" 2>/dev/null || true
  fi
  trust_desktop_file "$DESKTOP_FILE"
  info "已创建桌面快捷方式：$DESKTOP_FILE"
else
  warn "无法创建桌面快捷方式：$DESKTOP_FILE"
fi

UNINSTALL_PATH="$PREFIX/uninstall.sh"
{
  printf '#!/usr/bin/env bash\n'
  printf 'set -euo pipefail\n\n'
  printf 'PREFIX=%q\n' "$PREFIX"
  printf 'MENU_FILE=%q\n' "$MENU_FILE"
  printf 'DESKTOP_FILE=%q\n' "$DESKTOP_FILE"
  printf 'REQUIRE_ROOT=%q\n' "$REQUIRE_ROOT"
  printf '\n'
  cat <<'UNINSTALL_BODY'
die() {
  printf '错误：%s\n' "$*" >&2
  exit 1
}

info() {
  printf '==> %s\n' "$*"
}

if [ "$REQUIRE_ROOT" = "1" ] && [ "$(id -u)" -ne 0 ]; then
  printf '错误：该客户端安装在系统目录，卸载需要 root 权限。\n' >&2
  printf '请使用：sudo %s\n' "$PREFIX/uninstall.sh" >&2
  exit 1
fi

info "移除桌面快捷方式和开始菜单项"
rm -f -- "$MENU_FILE" "$DESKTOP_FILE"
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database "$(dirname "$MENU_FILE")" >/dev/null 2>&1 || true
fi

info "移除安装目录：$PREFIX"
case "$PREFIX" in
  ""|"/"|"$HOME")
    die "拒绝删除危险路径：$PREFIX"
    ;;
esac
if [ -d "$PREFIX" ]; then
  # 最后再移除正在执行的 uninstall.sh，避免脚本文件提前消失。
  find "$PREFIX" -mindepth 1 -maxdepth 1 ! -name 'uninstall.sh' -exec rm -rf -- {} +
  rm -f -- "$PREFIX/uninstall.sh"
  rmdir "$PREFIX" 2>/dev/null || rm -rf -- "$PREFIX"
fi

printf 'MiniHomeMusic 客户端已卸载。\n'
UNINSTALL_BODY
} > "$UNINSTALL_PATH"
chmod 0755 "$UNINSTALL_PATH"

echo
echo "MiniHomeMusic Linux 客户端安装完成："
printf '  版本：%s\n' "${VERSION:-未知}"
printf '  安装目录：%s\n' "$PREFIX"
printf '  桌面快捷方式：%s\n' "$DESKTOP_FILE"
printf '  开始菜单项：%s\n' "$MENU_FILE"
printf '  卸载脚本：%s\n' "$UNINSTALL_PATH"
