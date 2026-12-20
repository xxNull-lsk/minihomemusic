#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVICE_NAME="minihomemusic"
LAUNCHD_LABEL="com.minihomemusic"

die() {
  printf '错误：%s\n' "$*" >&2
  exit 1
}

info() {
  printf '==> %s\n' "$*"
}

warn() {
  printf '警告：%s\n' "$*" >&2
}

usage() {
  cat <<'EOF'
用法: sudo ./install.sh [选项]

MiniHomeMusic 一键安装脚本（适用于 Linux / macOS 的 .tar.gz 发布包）。
默认安装到系统目录并注册 systemd / launchd 服务；非 root 运行时默认安装到
当前用户家目录，并注册用户级服务（无服务管理器时以后台进程方式运行）。

选项:
  -d, --dir, --prefix DIR   安装目录
                            默认：root 为 /opt/minihomemusic，普通用户为 ~/minihomemusic
  -m, --music DIR           音乐目录，默认：<安装目录>/music
  -p, --port PORT           启动参数中使用的端口（默认使用配置文件的 8090）
      --listen ADDR         启动参数中使用的监听地址（如 0.0.0.0）
      --background          不注册系统服务，使用 nohup 在当前后台运行
      --no-service          只安装文件，不注册也不启动服务
  -h, --help                显示本帮助

示例:
  sudo ./install.sh
  sudo ./install.sh --music /data/music
  ./install.sh --prefix ~/minihomemusic --music ~/Music
  sudo ./install.sh --port 8090 --music /data/music
EOF
}

is_root() {
  [ "$(id -u)" -eq 0 ]
}

shell_quote() {
  printf '%q' "$1"
}

systemd_quote() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  printf '"%s"' "$s"
}

systemd_escape_path() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s// /\\ }"
  s="${s//%/%%}"
  printf '%s' "$s"
}

xml_escape() {
  printf '%s' "$1" | sed \
    -e 's/&/\&amp;/g' \
    -e 's/</\&lt;/g' \
    -e 's/>/\&gt;/g' \
    -e 's/"/\&quot;/g'
}

DEFAULT_PREFIX="/opt/minihomemusic"
if ! is_root; then
  DEFAULT_PREFIX="$HOME/minihomemusic"
fi

PREFIX="$DEFAULT_PREFIX"
MUSIC_DIR=""
PORT=""
LISTEN=""
NO_SERVICE=0
FORCE_BACKGROUND=0

while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    -d|--dir|--prefix)
      [ $# -ge 2 ] || die "$1 需要一个目录参数"
      PREFIX="$2"
      shift 2
      ;;
    --dir=*|--prefix=*)
      PREFIX="${1#*=}"
      shift
      ;;
    -m|--music)
      [ $# -ge 2 ] || die "$1 需要一个目录参数"
      MUSIC_DIR="$2"
      shift 2
      ;;
    --music=*)
      MUSIC_DIR="${1#*=}"
      shift
      ;;
    -p|--port)
      [ $# -ge 2 ] || die "$1 需要一个端口参数"
      PORT="$2"
      shift 2
      ;;
    --port=*)
      PORT="${1#*=}"
      shift
      ;;
    --listen)
      [ $# -ge 2 ] || die "$1 需要一个监听地址参数"
      LISTEN="$2"
      shift 2
      ;;
    --listen=*)
      LISTEN="${1#*=}"
      shift
      ;;
    --background)
      FORCE_BACKGROUND=1
      shift
      ;;
    --no-service)
      NO_SERVICE=1
      shift
      ;;
    *)
      die "未知参数：$1（使用 --help 查看帮助）"
      ;;
  esac
done

if [ -n "$PORT" ]; then
  [[ "$PORT" =~ ^[0-9]+$ ]] || die "端口必须是数字：$PORT"
  if [ "$PORT" -lt 1 ] || [ "$PORT" -gt 65535 ]; then
    die "端口范围应为 1-65535：$PORT"
  fi
fi

# 发布包模式：install.sh 与 minihomemusic 二进制、config.example.json 同目录。
# 仓库源码模式：install.sh 在根目录，二进制位于 minihomemusic/bin/minihomemusic。
DOC_BASE="$SCRIPT_DIR"
BIN_SOURCE="$SCRIPT_DIR/minihomemusic"
if [ -d "$BIN_SOURCE" ]; then
  DOC_BASE="$SCRIPT_DIR/minihomemusic"
  BIN_SOURCE="$DOC_BASE/bin/minihomemusic"
fi
[ -f "$BIN_SOURCE" ] || die "未找到 MiniHomeMusic 可执行文件（$BIN_SOURCE）。请在解压后的发布包目录内运行 ./install.sh。"

chmod +x "$BIN_SOURCE" 2>/dev/null || true
if ! BIN_VERSION_OUT="$("$BIN_SOURCE" -version 2>&1)"; then
  die "无法运行 $BIN_SOURCE（$BIN_VERSION_OUT）。请确认下载的发布包与当前系统架构一致；macOS 下载的包如被隔离，可先执行 xattr -dr com.apple.quarantine ./minihomemusic。"
fi

find_source_file() {
  local name="$1"
  if [ -f "$DOC_BASE/$name" ]; then
    printf '%s\n' "$DOC_BASE/$name"
    return 0
  fi
  if [ -f "$SCRIPT_DIR/$name" ]; then
    printf '%s\n' "$SCRIPT_DIR/$name"
    return 0
  fi
  return 1
}

mkdir -p "$PREFIX" || die "无法创建安装目录：$PREFIX（可尝试使用 sudo，或通过 --prefix 指定可写目录）"
PREFIX="$(cd "$PREFIX" && pwd)"
case "$PREFIX" in
  "/"|"$HOME") die "安装目录不能是 / 或用户家目录：$PREFIX" ;;
esac

if [ -z "$MUSIC_DIR" ]; then
  MUSIC_DIR="$PREFIX/music"
fi
mkdir -p "$MUSIC_DIR" || die "无法创建音乐目录：$MUSIC_DIR"
MUSIC_DIR="$(cd "$MUSIC_DIR" && pwd)"
case "$MUSIC_DIR" in
  "/"|"$HOME") die "音乐目录不能是 / 或用户家目录：$MUSIC_DIR" ;;
esac
if [ "$MUSIC_DIR" = "$PREFIX" ]; then
  die "音乐目录不能与安装目录相同：$MUSIC_DIR"
fi

CONF_DIR="$PREFIX/conf"
CONFIG_PATH="$CONF_DIR/setting.json"
BIN_PATH="$PREFIX/minihomemusic"
UNINSTALL_PATH="$PREFIX/uninstall.sh"
PID_FILE="$PREFIX/minihomemusic.pid"
LOG_PATH="$PREFIX/minihomemusic.log"
ERR_LOG_PATH="$PREFIX/minihomemusic.err.log"

RUN_ARGS=(-config "$CONFIG_PATH" -music "$MUSIC_DIR")
if [ -n "$PORT" ]; then
  RUN_ARGS+=(-port "$PORT")
fi
if [ -n "$LISTEN" ]; then
  RUN_ARGS+=(-listen "$LISTEN")
fi

stop_pid_file() {
  local pidfile="$1"
  if [ ! -f "$pidfile" ]; then
    return 0
  fi
  local pid
  pid="$(tr -dc '0-9' < "$pidfile" 2>/dev/null || true)"
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    kill "$pid" 2>/dev/null || true
    local i=0
    while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 15 ]; do
      sleep 0.2
      i=$((i + 1))
    done
    if kill -0 "$pid" 2>/dev/null; then
      kill -9 "$pid" 2>/dev/null || true
    fi
  fi
  rm -f "$pidfile"
}

stop_existing_services() {
  if command -v systemctl >/dev/null 2>&1; then
    systemctl disable --now "$SERVICE_NAME.service" >/dev/null 2>&1 || true
    systemctl --user disable --now "$SERVICE_NAME.service" >/dev/null 2>&1 || true
  fi
  if command -v launchctl >/dev/null 2>&1; then
    local p
    for p in "$HOME/Library/LaunchAgents/$LAUNCHD_LABEL.plist" "/Library/LaunchDaemons/$LAUNCHD_LABEL.plist"; do
      if [ -f "$p" ]; then
        launchctl unload -w "$p" >/dev/null 2>&1 || true
      fi
    done
  fi
  stop_pid_file "$PID_FILE"
}

SERVICE_MODE="none"
UNIT_PATH=""
PLIST_PATH=""
START_OK=1

install_systemd_unit() {
  local scope="$1"
  local unit_dir unit_wanted
  if [ "$scope" = "system" ]; then
    unit_dir="/etc/systemd/system"
    UNIT_PATH="$unit_dir/$SERVICE_NAME.service"
    unit_wanted="multi-user.target"
  else
    unit_dir="$HOME/.config/systemd/user"
    UNIT_PATH="$unit_dir/$SERVICE_NAME.service"
    unit_wanted="default.target"
  fi
  mkdir -p "$unit_dir"

  local cmd_line
  cmd_line="$(systemd_quote "$BIN_PATH")"
  cmd_line="$cmd_line -config $(systemd_quote "$CONFIG_PATH") -music $(systemd_quote "$MUSIC_DIR")"
  if [ -n "$PORT" ]; then
    cmd_line="$cmd_line -port $(systemd_quote "$PORT")"
  fi
  if [ -n "$LISTEN" ]; then
    cmd_line="$cmd_line -listen $(systemd_quote "$LISTEN")"
  fi

  cat > "$UNIT_PATH" <<EOF
[Unit]
Description=MiniHomeMusic (小家音乐台)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=$(systemd_escape_path "$PREFIX")
ExecStart=$cmd_line
Restart=on-failure
RestartSec=3
Environment=TZ=Asia/Shanghai

[Install]
WantedBy=$unit_wanted
EOF
  chmod 0644 "$UNIT_PATH"

  if [ "$scope" = "system" ]; then
    SERVICE_MODE="systemd-system"
    if ! systemctl daemon-reload >/dev/null 2>&1; then
      warn "systemctl daemon-reload 失败，请检查 systemd 状态"
    fi
    if ! systemctl enable "$SERVICE_NAME.service" >/dev/null 2>&1; then
      warn "启用 $SERVICE_NAME.service 失败"
    fi
    if ! restart_out="$(systemctl restart "$SERVICE_NAME.service" 2>&1)"; then
      START_OK=0
      warn "systemd 服务启动失败：$restart_out"
    fi
  else
    SERVICE_MODE="systemd-user"
    if ! systemctl --user daemon-reload >/dev/null 2>&1; then
      warn "systemctl --user daemon-reload 失败，请检查用户级 systemd 状态"
    fi
    if ! systemctl --user enable "$SERVICE_NAME.service" >/dev/null 2>&1; then
      warn "启用用户级 $SERVICE_NAME.service 失败"
    fi
    if ! restart_out="$(systemctl --user restart "$SERVICE_NAME.service" 2>&1)"; then
      START_OK=0
      warn "用户级 systemd 服务启动失败：$restart_out"
    fi
  fi
}

install_launchd_service() {
  local scope="$1"
  if [ "$scope" = "daemon" ]; then
    PLIST_PATH="/Library/LaunchDaemons/$LAUNCHD_LABEL.plist"
    SERVICE_MODE="launchd-daemon"
  else
    PLIST_PATH="$HOME/Library/LaunchAgents/$LAUNCHD_LABEL.plist"
    SERVICE_MODE="launchd-agent"
  fi
  mkdir -p "$(dirname "$PLIST_PATH")"

  local plist_args=("$BIN_PATH" "${RUN_ARGS[@]}")
  {
    cat <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$LAUNCHD_LABEL</string>
  <key>ProgramArguments</key>
  <array>
EOF
    local arg
    for arg in "${plist_args[@]}"; do
      printf '    <string>%s</string>\n' "$(xml_escape "$arg")"
    done
    cat <<EOF
  </array>
  <key>WorkingDirectory</key>
  <string>$(xml_escape "$PREFIX")</string>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>StandardOutPath</key>
  <string>$(xml_escape "$LOG_PATH")</string>
  <key>StandardErrorPath</key>
  <string>$(xml_escape "$ERR_LOG_PATH")</string>
</dict>
</plist>
EOF
  } > "$PLIST_PATH"
  chmod 0644 "$PLIST_PATH"

  if ! load_out="$(launchctl load -w "$PLIST_PATH" 2>&1)"; then
    START_OK=0
    warn "launchd 服务启动失败：$load_out"
  fi
}

start_background() {
  SERVICE_MODE="background"
  touch "$LOG_PATH"
  nohup "$BIN_PATH" "${RUN_ARGS[@]}" >> "$LOG_PATH" 2>&1 < /dev/null &
  local pid=$!
  printf '%s\n' "$pid" > "$PID_FILE"
  sleep 0.5
  if kill -0 "$pid" 2>/dev/null; then
    START_OK=1
  else
    START_OK=0
    warn "后台进程启动后立即退出，请查看日志：$LOG_PATH"
    tail -n 10 "$LOG_PATH" 2>/dev/null >&2 || true
  fi
}

write_uninstall_script() {
  {
    printf '#!/usr/bin/env bash\n'
    printf 'set -euo pipefail\n\n'
    printf 'PREFIX=%s\n' "$(shell_quote "$PREFIX")"
    printf 'BIN_PATH=%s\n' "$(shell_quote "$BIN_PATH")"
    printf 'CONF_DIR=%s\n' "$(shell_quote "$CONF_DIR")"
    printf 'CONFIG_PATH=%s\n' "$(shell_quote "$CONFIG_PATH")"
    printf 'MUSIC_DIR=%s\n' "$(shell_quote "$MUSIC_DIR")"
    printf 'SERVICE_NAME=%s\n' "$(shell_quote "$SERVICE_NAME")"
    printf 'LAUNCHD_LABEL=%s\n' "$(shell_quote "$LAUNCHD_LABEL")"
    printf 'SERVICE_MODE=%s\n' "$(shell_quote "$SERVICE_MODE")"
    printf 'UNIT_PATH=%s\n' "$(shell_quote "$UNIT_PATH")"
    printf 'PLIST_PATH=%s\n' "$(shell_quote "$PLIST_PATH")"
    printf 'PID_FILE=%s\n' "$(shell_quote "$PID_FILE")"
    printf 'LOG_PATH=%s\n' "$(shell_quote "$LOG_PATH")"
    printf 'ERR_LOG_PATH=%s\n' "$(shell_quote "$ERR_LOG_PATH")"
    printf '\n'
    cat <<'UNINSTALL_BODY'
usage() {
  cat <<'EOF'
用法: ./uninstall.sh [选项]

停止并卸载 MiniHomeMusic，默认保留配置目录与音乐目录。
选项:
  --purge       同时删除配置目录与音乐目录（会二次确认，不可恢复）
  -y, --yes     跳过删除确认（配合 --purge 使用）
  -h, --help    显示本帮助

卸载完成后本脚本会一并移除；如需一并清理配置和音乐，请在执行时加上 --purge。
EOF
}

die() {
  printf '错误：%s\n' "$*" >&2
  exit 1
}

warn() {
  printf '警告：%s\n' "$*" >&2
}

safe_rm_rf() {
  local target="$1"
  case "$target" in
    ""|"/"|"$HOME")
      warn "拒绝删除危险路径：$target"
      return 1
      ;;
  esac
  if [ -e "$target" ]; then
    rm -rf "$target"
  fi
}

stop_background() {
  if [ ! -f "$PID_FILE" ]; then
    return 0
  fi
  local pid
  pid="$(tr -dc '0-9' < "$PID_FILE" 2>/dev/null || true)"
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    kill "$pid" 2>/dev/null || true
    local i=0
    while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 15 ]; do
      sleep 0.2
      i=$((i + 1))
    done
    if kill -0 "$pid" 2>/dev/null; then
      kill -9 "$pid" 2>/dev/null || true
    fi
  fi
  rm -f "$PID_FILE"
}

PURGE=0
ASSUME_YES=0

while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --purge)
      PURGE=1
      shift
      ;;
    -y|--yes)
      ASSUME_YES=1
      shift
      ;;
    *)
      die "未知参数：$1（使用 --help 查看帮助）"
      ;;
  esac
done

printf '==> 停止 MiniHomeMusic 服务（模式：%s）\n' "$SERVICE_MODE"
case "$SERVICE_MODE" in
  systemd-system)
    if command -v systemctl >/dev/null 2>&1; then
      systemctl disable --now "$SERVICE_NAME.service" >/dev/null 2>&1 || true
      systemctl reset-failed "$SERVICE_NAME.service" >/dev/null 2>&1 || true
    fi
    rm -f "$UNIT_PATH"
    if command -v systemctl >/dev/null 2>&1; then
      systemctl daemon-reload >/dev/null 2>&1 || true
    fi
    ;;
  systemd-user)
    if command -v systemctl >/dev/null 2>&1; then
      systemctl --user disable --now "$SERVICE_NAME.service" >/dev/null 2>&1 || true
      systemctl --user reset-failed "$SERVICE_NAME.service" >/dev/null 2>&1 || true
      systemctl --user daemon-reload >/dev/null 2>&1 || true
    fi
    rm -f "$UNIT_PATH"
    ;;
  launchd-daemon|launchd-agent)
    if command -v launchctl >/dev/null 2>&1; then
      if [ -f "$PLIST_PATH" ]; then
        launchctl unload -w "$PLIST_PATH" >/dev/null 2>&1 || true
      fi
      launchctl remove "$LAUNCHD_LABEL" >/dev/null 2>&1 || true
    fi
    rm -f "$PLIST_PATH"
    ;;
  background|none)
    stop_background
    ;;
esac

printf '==> 移除程序文件\n'
rm -f \
  "$BIN_PATH" \
  "$PREFIX/config.example.json" \
  "$PREFIX/README.md" \
  "$PREFIX/install.md" \
  "$PREFIX/LICENSE" \
  "$PREFIX/VERSION" \
  "$PREFIX/minihomemusic.pid" \
  "$LOG_PATH" \
  "$ERR_LOG_PATH"

if [ "$PURGE" -eq 1 ]; then
  if [ "$ASSUME_YES" -ne 1 ]; then
    printf '警告：即将永久删除配置目录与音乐目录：\n'
    printf '  配置：%s\n' "$CONF_DIR"
    printf '  音乐：%s\n' "$MUSIC_DIR"
    printf '确认请输入 yes: '
    answer=""
    read -r answer || true
    if [ "$answer" != "yes" ]; then
      printf '已取消删除配置与音乐目录。\n'
      PURGE=0
    fi
  fi
  if [ "$PURGE" -eq 1 ]; then
    safe_rm_rf "$CONF_DIR"
    safe_rm_rf "$MUSIC_DIR"
    printf '已删除配置目录与音乐目录。\n'
  fi
fi

rm -f "$PREFIX/uninstall.sh"
if [ -d "$PREFIX" ]; then
  rmdir "$PREFIX" 2>/dev/null || true
fi

if [ -d "$CONF_DIR" ] || [ -d "$MUSIC_DIR" ]; then
  printf '已保留以下数据目录（如需删除请手动处理）：\n'
  if [ -d "$CONF_DIR" ]; then
    printf '  配置：%s\n' "$CONF_DIR"
  fi
  if [ -d "$MUSIC_DIR" ]; then
    printf '  音乐：%s\n' "$MUSIC_DIR"
  fi
fi

printf 'MiniHomeMusic 已卸载。\n'
UNINSTALL_BODY
  } > "$UNINSTALL_PATH"
  chmod 0755 "$UNINSTALL_PATH"
}

info "安装 MiniHomeMusic（$BIN_VERSION_OUT）到 $PREFIX"
stop_existing_services
mkdir -p "$CONF_DIR"
cp "$BIN_SOURCE" "$BIN_PATH"
chmod 0755 "$BIN_PATH"
for doc_name in config.example.json README.md install.md LICENSE VERSION; do
  if doc_src="$(find_source_file "$doc_name")"; then
    cp "$doc_src" "$PREFIX/$doc_name"
  fi
done

if [ ! -f "$CONFIG_PATH" ]; then
  info "首次运行将自动创建配置文件：$CONFIG_PATH"
fi

if [ "$NO_SERVICE" -eq 1 ]; then
  SERVICE_MODE="none"
elif [ "$FORCE_BACKGROUND" -eq 1 ]; then
  info "以后台进程方式启动"
  start_background
else
  OS_NAME="$(uname -s)"
  case "$OS_NAME" in
    Linux)
      if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
        if is_root; then
          info "安装 systemd 系统服务"
          install_systemd_unit system
        elif systemctl --user show-environment >/dev/null 2>&1; then
          info "安装 systemd 用户服务"
          install_systemd_unit user
        else
          info "未检测到可用的用户级 systemd，以后台进程方式启动"
          start_background
        fi
      else
        info "未检测到 systemd，以后台进程方式启动"
        start_background
      fi
      ;;
    Darwin)
      if command -v launchctl >/dev/null 2>&1; then
        if is_root; then
          info "安装 launchd 系统服务"
          install_launchd_service daemon
        else
          info "安装 launchd 用户服务"
          install_launchd_service agent
        fi
      else
        info "未检测到 launchctl，以后台进程方式启动"
        start_background
      fi
      ;;
    *)
      info "当前系统（$OS_NAME）没有自动服务管理器，以后台进程方式启动"
      start_background
      ;;
  esac
fi

write_uninstall_script

echo
echo "MiniHomeMusic 安装完成："
printf '  版本：%s\n' "$BIN_VERSION_OUT"
printf '  安装目录：%s\n' "$PREFIX"
printf '  配置文件：%s（首次启动自动创建）\n' "$CONFIG_PATH"
printf '  音乐目录：%s\n' "$MUSIC_DIR"
if [ -n "$PORT" ]; then
  display_port="$PORT"
else
  display_port="8090"
fi
printf '  访问地址：http://localhost:%s\n' "$display_port"
case "$SERVICE_MODE" in
  systemd-system)
    printf '  服务：systemd 系统服务（systemctl status %s）\n' "$SERVICE_NAME"
    printf '  日志：journalctl -u %s -f\n' "$SERVICE_NAME"
    ;;
  systemd-user)
    printf '  服务：systemd 用户服务（systemctl --user status %s）\n' "$SERVICE_NAME"
    printf '  日志：journalctl --user -u %s -f\n' "$SERVICE_NAME"
    printf '  退出登录后继续运行可执行：loginctl enable-linger %s\n' "${USER:-$(id -un)}"
    ;;
  launchd-daemon|launchd-agent)
    printf '  服务：launchd（launchctl list | grep %s）\n' "$LAUNCHD_LABEL"
    printf '  日志：%s\n' "$LOG_PATH"
    ;;
  background)
    printf '  服务：后台进程（PID 文件：%s）\n' "$PID_FILE"
    printf '  日志：%s\n' "$LOG_PATH"
    ;;
  none)
    printf '  服务：未安装，手动启动命令：\n'
    printf '    '
    printf '%q' "$BIN_PATH"
    for run_arg in "${RUN_ARGS[@]}"; do
      printf ' %q' "$run_arg"
    done
    printf '\n'
    ;;
esac
printf '  卸载脚本：%s\n' "$UNINSTALL_PATH"
if [ "$START_OK" -ne 1 ]; then
  warn "服务可能未成功启动，请检查日志或手动启动排查。"
  exit 1
fi
echo
echo "接下来：打开浏览器访问上面的地址，首次进入可按引导使用米家 App 扫码绑定小爱音箱。"
echo "如需卸载，请运行：$UNINSTALL_PATH"
