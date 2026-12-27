#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVICE_NAME="minihomemusic"
LAUNCHD_LABEL="com.minihomemusic"
INSTALL_TMP=""

cleanup_install_tmp() {
  if [ -n "${INSTALL_TMP:-}" ]; then
    rm -f "$INSTALL_TMP" 2>/dev/null || true
  fi
}
trap cleanup_install_tmp EXIT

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

xml_unescape() {
  sed -e 's/&lt;/</g' -e 's/&gt;/>/g' -e 's/&quot;/"/g' -e "s/&apos;/'/g" -e 's/&amp;/\&/g'
}

# Split a command line into one argument per line, honoring double quotes and
# backslash escapes produced by systemd_quote.
split_command_line() {
  awk '
    {
      s=$0; out=""; i=1; len=length(s);
      while (i <= len) {
        c=substr(s,i,1);
        if (c==" " || c=="\t") { if (out!="") { print out; out="" }; i++; continue }
        if (c=="\"") {
          i++;
          while (i <= len) {
            c=substr(s,i,1);
            if (c=="\\" && i < len) { out=out substr(s,i+1,1); i+=2; continue }
            if (c=="\"") { i++; break }
            out=out c; i++;
          }
          continue
        }
        if (c=="\\" && i < len) { out=out substr(s,i+1,1); i+=2; continue }
        out=out c; i++;
      }
      if (out!="") print out;
    }'
}

service_file_args() {
  local file="$1"
  case "$file" in
    *.plist)
      awk '
        /<key>ProgramArguments<\/key>/ { in_args=1; next }
        in_args && /<\/array>/ { exit }
        in_args && /<string>.*<\/string>/ {
          line=$0
          sub(/^[ \t]*<string>/, "", line)
          sub(/<\/string>[ \t]*$/, "", line)
          print line
        }
      ' "$file" | xml_unescape
      ;;
    *)
      local line
      line="$(sed -n 's/^ExecStart=//p' "$file" | head -n 1)"
      [ -n "$line" ] || return 1
      printf '%s\n' "$line" | split_command_line
      ;;
  esac
}

find_existing_service_file() {
  local candidate
  if is_root; then
    for candidate in \
      "/etc/systemd/system/$SERVICE_NAME.service" \
      "/Library/LaunchDaemons/$LAUNCHD_LABEL.plist"; do
      if [ -f "$candidate" ]; then
        printf '%s\n' "$candidate"
        return 0
      fi
    done
  fi
  for candidate in \
    "$HOME/.config/systemd/user/$SERVICE_NAME.service" \
    "$HOME/Library/LaunchAgents/$LAUNCHD_LABEL.plist"; do
    if [ -f "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

value_for_flag() {
  local flag="$1"
  shift
  local prev="" arg
  for arg in "$@"; do
    if [ "$prev" = "$flag" ]; then
      printf '%s\n' "$arg"
      return 0
    fi
    prev="$arg"
  done
  return 1
}

process_args() {
  local pid="$1"
  [ -n "$pid" ] || return 1
  if [ -r "/proc/$pid/cmdline" ]; then
    tr '\0' '\n' < "/proc/$pid/cmdline"
    return 0
  fi
  if command -v ps >/dev/null 2>&1; then
    ps -p "$pid" -ww -o args= 2>/dev/null | split_command_line
    return 0
  fi
  return 1
}

read_json_string_field() {
  local file="$1" field="$2"
  [ -f "$file" ] || return 1
  sed -n 's/^[[:space:]]*"'"$field"'"[[:space:]]*:[[:space:]]*"\([^"]*\)".*$/\1/p' "$file" | head -n 1
}

json_escape() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\t'/\\t}"
  s="${s//$'\r'/\\r}"
  s="${s//$'\n'/\\n}"
  printf '%s' "$s"
}

# Update music_path in setting.json. The -music flag is no longer passed in
# service commands, so the configured directory is the single source of truth.
write_config_music_path() {
  local file="$1" value="$2" escaped tmp
  escaped="$(json_escape "$value")"
  mkdir -p "$(dirname "$file")" || return 1
  if [ ! -f "$file" ]; then
    tmp="$(mktemp "${file}.XXXXXX")" || return 1
    printf '{\n  "music_path": "%s"\n}\n' "$escaped" > "$tmp" || {
      rm -f "$tmp"
      return 1
    }
    chmod 0600 "$tmp" 2>/dev/null || true
    mv -f "$tmp" "$file" || {
      rm -f "$tmp"
      return 1
    }
    return 0
  fi
  tmp="$(mktemp "${file}.XXXXXX")" || return 1
  if ! MH_MUSIC_PATH_JSON="$escaped" awk '
    BEGIN { done=0; key="\"music_path\""; repl=ENVIRON["MH_MUSIC_PATH_JSON"] }
    {
      line=$0
      if (!done) {
        p=index(line,key)
        if (p>0) {
          before=substr(line,1,p+length(key)-1)
          rest=substr(line,p+length(key))
          if (match(rest,/^[ \t]*:[ \t]*"/)) {
            prefix=substr(rest,1,RLENGTH)
            after=substr(rest,RLENGTH+1)
            i=1; esc=0; endpos=0
            while (i<=length(after)) {
              ch=substr(after,i,1)
              if (esc) { esc=0 }
              else if (ch=="\\") { esc=1 }
              else if (ch=="\"") { endpos=i; break }
              i++
            }
            if (endpos>0) {
              line=before prefix repl substr(after,endpos)
              done=1
            }
          }
        }
      }
      print line
    }
    END { if (!done) exit 3 }
  ' "$file" > "$tmp"; then
    rm -f "$tmp"
    return 1
  fi
  chmod 0600 "$tmp" 2>/dev/null || true
  mv -f "$tmp" "$file" || {
    rm -f "$tmp"
    return 1
  }
}

DEFAULT_PREFIX="/opt/minihomemusic"
if ! is_root; then
  DEFAULT_PREFIX="$HOME/minihomemusic"
fi

PREFIX="$DEFAULT_PREFIX"
PREFIX_EXPLICIT=0
MUSIC_DIR=""
MUSIC_DIR_EXPLICIT=0
PORT=""
PORT_EXPLICIT=0
LISTEN=""
LISTEN_EXPLICIT=0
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
      PREFIX_EXPLICIT=1
      shift 2
      ;;
    --dir=*|--prefix=*)
      PREFIX="${1#*=}"
      PREFIX_EXPLICIT=1
      shift
      ;;
    -m|--music)
      [ $# -ge 2 ] || die "$1 需要一个目录参数"
      MUSIC_DIR="$2"
      MUSIC_DIR_EXPLICIT=1
      shift 2
      ;;
    --music=*)
      MUSIC_DIR="${1#*=}"
      MUSIC_DIR_EXPLICIT=1
      shift
      ;;
    -p|--port)
      [ $# -ge 2 ] || die "$1 需要一个端口参数"
      PORT="$2"
      PORT_EXPLICIT=1
      shift 2
      ;;
    --port=*)
      PORT="${1#*=}"
      PORT_EXPLICIT=1
      shift
      ;;
    --listen)
      [ $# -ge 2 ] || die "$1 需要一个监听地址参数"
      LISTEN="$2"
      LISTEN_EXPLICIT=1
      shift 2
      ;;
    --listen=*)
      LISTEN="${1#*=}"
      LISTEN_EXPLICIT=1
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

EXISTING_SERVICE_FILE=""
if detected_service="$(find_existing_service_file || true)" && [ -n "$detected_service" ]; then
  EXISTING_SERVICE_FILE="$detected_service"
fi
EXISTING_SERVICE_ARGS=()
if [ -n "$EXISTING_SERVICE_FILE" ]; then
  while IFS= read -r service_arg; do
    EXISTING_SERVICE_ARGS+=("$service_arg")
  done < <(service_file_args "$EXISTING_SERVICE_FILE" 2>/dev/null || true)
fi

# 未显式指定安装目录时，优先沿用已有服务配置中的安装目录，
# 避免旧版本装在自定义目录时重复安装到默认目录。
if [ "$PREFIX_EXPLICIT" -ne 1 ] && [ "${#EXISTING_SERVICE_ARGS[@]}" -gt 0 ]; then
  detected_bin="${EXISTING_SERVICE_ARGS[0]}"
  if [ -n "$detected_bin" ]; then
    detected_dir="$(dirname "$detected_bin")"
    if [ "$detected_dir" != "/" ] && [ -d "$detected_dir" ]; then
      PREFIX="$detected_dir"
    fi
  fi
fi

mkdir -p "$PREFIX" || die "无法创建安装目录：$PREFIX（可尝试使用 sudo，或通过 --prefix 指定可写目录）"
PREFIX="$(cd "$PREFIX" && pwd)"
case "$PREFIX" in
  "/"|"$HOME") die "安装目录不能是 / 或用户家目录：$PREFIX" ;;
esac

CONF_DIR="$PREFIX/conf"
CONFIG_PATH="$CONF_DIR/setting.json"
BIN_PATH="$PREFIX/minihomemusic"
RUN_INSTALL_BACKUP="$PREFIX/minihomemusic.bak"
UNINSTALL_PATH="$PREFIX/uninstall.sh"
PID_FILE="$PREFIX/minihomemusic.pid"
LOG_PATH="$PREFIX/minihomemusic.log"
ERR_LOG_PATH="$PREFIX/minihomemusic.err.log"

# 已有安装的启动参数：优先沿用现有 systemd / launchd 服务定义，
# 其次读取后台进程命令行，最后回退到旧配置中的 music_path。
EXISTING_RUNTIME_ARGS=()
if [ "${#EXISTING_SERVICE_ARGS[@]}" -gt 0 ]; then
  service_bin="${EXISTING_SERVICE_ARGS[0]}"
  if [ -n "$service_bin" ] && [ "$(dirname "$service_bin")" = "$PREFIX" ]; then
    for service_arg in "${EXISTING_SERVICE_ARGS[@]}"; do
      EXISTING_RUNTIME_ARGS+=("$service_arg")
    done
  fi
fi
if [ "${#EXISTING_RUNTIME_ARGS[@]}" -eq 0 ] && [ -f "$PID_FILE" ]; then
  old_pid="$(tr -dc '0-9' < "$PID_FILE" 2>/dev/null || true)"
  if [ -n "$old_pid" ] && kill -0 "$old_pid" 2>/dev/null; then
    while IFS= read -r proc_arg; do
      EXISTING_RUNTIME_ARGS+=("$proc_arg")
    done < <(process_args "$old_pid" 2>/dev/null || true)
  fi
fi

CONFIG_EXISTED=0
if [ -f "$CONFIG_PATH" ]; then
  CONFIG_EXISTED=1
fi
CONFIG_MUSIC=""
if [ "$CONFIG_EXISTED" -eq 1 ]; then
  CONFIG_MUSIC="$(read_json_string_field "$CONFIG_PATH" music_path || true)"
fi
CONFIG_MUSIC_RESOLVED=""
if [ -n "$CONFIG_MUSIC" ]; then
  case "$CONFIG_MUSIC" in
    /*) CONFIG_MUSIC_RESOLVED="$CONFIG_MUSIC" ;;
    *) CONFIG_MUSIC_RESOLVED="$PREFIX/${CONFIG_MUSIC#./}" ;;
  esac
fi

EXISTING_MUSIC=""
EXISTING_PORT=""
EXISTING_LISTEN=""
if [ "${#EXISTING_RUNTIME_ARGS[@]}" -gt 0 ]; then
  EXISTING_MUSIC="$(value_for_flag -music "${EXISTING_RUNTIME_ARGS[@]}" || true)"
  EXISTING_PORT="$(value_for_flag -port "${EXISTING_RUNTIME_ARGS[@]}" || true)"
  EXISTING_LISTEN="$(value_for_flag -listen "${EXISTING_RUNTIME_ARGS[@]}" || true)"
fi

if [ "$MUSIC_DIR_EXPLICIT" -ne 1 ]; then
  if [ -n "$CONFIG_MUSIC_RESOLVED" ] && [ "$CONFIG_MUSIC" != "./music" ] && [ "$CONFIG_MUSIC" != "music" ]; then
    # A music directory saved in setting.json (e.g. from the web settings page)
    # takes priority over the installation-time -music argument.
    MUSIC_DIR="$CONFIG_MUSIC_RESOLVED"
  elif [ -n "$EXISTING_MUSIC" ]; then
    MUSIC_DIR="$EXISTING_MUSIC"
  elif [ -n "$CONFIG_MUSIC_RESOLVED" ]; then
    MUSIC_DIR="$CONFIG_MUSIC_RESOLVED"
  fi
fi
if [ -z "$MUSIC_DIR" ]; then
  MUSIC_DIR="$PREFIX/music"
fi
if [ "$PORT_EXPLICIT" -ne 1 ] && [ -n "$EXISTING_PORT" ]; then
  PORT="$EXISTING_PORT"
fi
if [ "$LISTEN_EXPLICIT" -ne 1 ] && [ -n "$EXISTING_LISTEN" ]; then
  LISTEN="$EXISTING_LISTEN"
fi

if [ -n "$PORT" ]; then
  [[ "$PORT" =~ ^[0-9]+$ ]] || die "端口必须是数字：$PORT"
  if [ "$PORT" -lt 1 ] || [ "$PORT" -gt 65535 ]; then
    die "端口范围应为 1-65535：$PORT"
  fi
fi

mkdir -p "$MUSIC_DIR" || die "无法创建音乐目录：$MUSIC_DIR"
MUSIC_DIR="$(cd "$MUSIC_DIR" && pwd)"
case "$MUSIC_DIR" in
  "/"|"$HOME") die "音乐目录不能是 / 或用户家目录：$MUSIC_DIR" ;;
esac
if [ "$MUSIC_DIR" = "$PREFIX" ]; then
  die "音乐目录不能与安装目录相同：$MUSIC_DIR"
fi

WRITE_CONFIG_MUSIC=0
if [ "$MUSIC_DIR_EXPLICIT" -eq 1 ]; then
  WRITE_CONFIG_MUSIC=1
elif [ "$CONFIG_EXISTED" -eq 1 ]; then
  if [ -z "$CONFIG_MUSIC" ] || [ "$CONFIG_MUSIC" = "./music" ] || [ "$CONFIG_MUSIC" = "music" ]; then
    if [ "$MUSIC_DIR" != "$PREFIX/music" ]; then
      WRITE_CONFIG_MUSIC=1
    fi
  fi
elif [ "$MUSIC_DIR" != "$PREFIX/music" ]; then
  WRITE_CONFIG_MUSIC=1
fi
if [ "$WRITE_CONFIG_MUSIC" -eq 1 ]; then
  if ! write_config_music_path "$CONFIG_PATH" "$MUSIC_DIR"; then
    warn "无法把音乐目录写入配置文件：$CONFIG_PATH，请在设置页面手动确认音乐目录"
  fi
fi

RUN_ARGS=(-config "$CONFIG_PATH")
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

wait_systemd_active() {
  local scope="$1" i=0
  while [ "$i" -lt 12 ]; do
    if [ "$scope" = "system" ]; then
      if systemctl is-active --quiet "$SERVICE_NAME.service" >/dev/null 2>&1; then
        return 0
      fi
    else
      if systemctl --user is-active --quiet "$SERVICE_NAME.service" >/dev/null 2>&1; then
        return 0
      fi
    fi
    sleep 0.25
    i=$((i + 1))
  done
  return 1
}

wait_launchd_loaded() {
  local i=0
  while [ "$i" -lt 12 ]; do
    if launchctl list 2>/dev/null | grep -q "$LAUNCHD_LABEL"; then
      return 0
    fi
    sleep 0.25
    i=$((i + 1))
  done
  return 1
}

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
  cmd_line="$cmd_line -config $(systemd_quote "$CONFIG_PATH")"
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
    elif ! wait_systemd_active system; then
      START_OK=0
      warn "systemd 服务启动后未保持运行，请检查：journalctl -u $SERVICE_NAME -n 30"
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
    elif ! wait_systemd_active user; then
      START_OK=0
      warn "用户级 systemd 服务启动后未保持运行，请检查：journalctl --user -u $SERVICE_NAME -n 30"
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
  elif ! wait_launchd_loaded; then
    START_OK=0
    warn "launchd 服务启动后未加载，请检查日志：$ERR_LOG_PATH"
  fi
}

start_background() {
  SERVICE_MODE="background"
  touch "$LOG_PATH"
  (
    cd "$PREFIX" || exit 1
    nohup "$BIN_PATH" "${RUN_ARGS[@]}" >> "$LOG_PATH" 2>&1 < /dev/null &
    printf '%s\n' "$!" > "$PID_FILE"
  )
  sleep 1
  local pid
  pid="$(tr -dc '0-9' < "$PID_FILE" 2>/dev/null || true)"
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    START_OK=1
  else
    START_OK=0
    warn "后台进程启动后立即退出，请查看日志：$LOG_PATH"
    tail -n 10 "$LOG_PATH" 2>/dev/null >&2 || true
  fi
}

rollback_previous_binary() {
  [ "$HAS_BACKUP" -eq 1 ] && [ -f "$RUN_INSTALL_BACKUP" ] || return 1
  warn "新版本服务启动失败，正在恢复旧版本程序：$RUN_INSTALL_BACKUP"
  if ! cp -p "$RUN_INSTALL_BACKUP" "$BIN_PATH" 2>/dev/null; then
    cp "$RUN_INSTALL_BACKUP" "$BIN_PATH" || return 1
  fi
  chmod 0755 "$BIN_PATH" 2>/dev/null || true
  case "$SERVICE_MODE" in
    systemd-system)
      if command -v systemctl >/dev/null 2>&1; then
        systemctl restart "$SERVICE_NAME.service" >/dev/null 2>&1 || true
      fi
      ;;
    systemd-user)
      if command -v systemctl >/dev/null 2>&1; then
        systemctl --user restart "$SERVICE_NAME.service" >/dev/null 2>&1 || true
      fi
      ;;
    launchd-daemon|launchd-agent)
      if command -v launchctl >/dev/null 2>&1 && [ -n "$PLIST_PATH" ] && [ -f "$PLIST_PATH" ]; then
        launchctl unload -w "$PLIST_PATH" >/dev/null 2>&1 || true
        launchctl load -w "$PLIST_PATH" >/dev/null 2>&1 || true
      fi
      ;;
    background)
      start_background
      ;;
    none)
      ;;
  esac
  return 0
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
  "$BIN_PATH.bak" \
  "$BIN_PATH.upgrade.json" \
  "$PREFIX"/.minihomemusic.new.* \
  "$PREFIX/config.example.json" \
  "$PREFIX/README.md" \
  "$PREFIX/install.md" \
  "$PREFIX/update.md" \
  "$PREFIX/LICENSE" \
  "$PREFIX/VERSION" \
  "$PREFIX/minihomemusic.pid" \
  "$LOG_PATH" \
  "$ERR_LOG_PATH"
rm -rf "$PREFIX/examples" "$PREFIX/voice-plugins"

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

UPGRADE_MODE=0
if [ -f "$BIN_PATH" ] || [ "$CONFIG_EXISTED" -eq 1 ]; then
  UPGRADE_MODE=1
fi
OLD_VERSION_OUT=""
if [ "$UPGRADE_MODE" -eq 1 ]; then
  if [ -x "$BIN_PATH" ]; then
    OLD_VERSION_OUT="$("$BIN_PATH" -version 2>&1 || true)"
  fi
  OLD_VERSION_LABEL="${OLD_VERSION_OUT#MiniHomeMusic }"
  info "检测到已有安装，升级 MiniHomeMusic（${OLD_VERSION_LABEL:-未知旧版本} → $BIN_VERSION_OUT）到 $PREFIX"
  info "将保留已有配置、音乐、收藏、插件、登录令牌和现有启动参数"
else
  info "安装 MiniHomeMusic（$BIN_VERSION_OUT）到 $PREFIX"
fi
stop_existing_services
if [ "$NO_SERVICE" -eq 1 ] || [ "$FORCE_BACKGROUND" -eq 1 ]; then
  if [ -n "$EXISTING_SERVICE_FILE" ] && [ -f "$EXISTING_SERVICE_FILE" ]; then
    if rm -f "$EXISTING_SERVICE_FILE" 2>/dev/null; then
      info "已移除旧的系统服务配置：$EXISTING_SERVICE_FILE"
    fi
    if command -v systemctl >/dev/null 2>&1; then
      systemctl daemon-reload >/dev/null 2>&1 || true
      systemctl --user daemon-reload >/dev/null 2>&1 || true
    fi
  fi
fi
mkdir -p "$CONF_DIR"

HAS_BACKUP=0
if [ -f "$BIN_PATH" ]; then
  if cp -p "$BIN_PATH" "$RUN_INSTALL_BACKUP" 2>/dev/null || cp "$BIN_PATH" "$RUN_INSTALL_BACKUP"; then
    chmod 0755 "$RUN_INSTALL_BACKUP" 2>/dev/null || true
    HAS_BACKUP=1
  else
    warn "无法备份旧版本程序：$BIN_PATH"
  fi
fi

# 先写入同目录临时文件再原子替换，避免升级中断留下损坏的程序文件。
INSTALL_TMP="$(mktemp "$PREFIX/.minihomemusic.new.XXXXXX")" || die "无法在安装目录创建临时文件：$PREFIX"
cp "$BIN_SOURCE" "$INSTALL_TMP" || die "复制新版本程序失败"
chmod 0755 "$INSTALL_TMP"
mv -f "$INSTALL_TMP" "$BIN_PATH" || die "替换程序文件失败：$BIN_PATH"
INSTALL_TMP=""
rm -f "$BIN_PATH.upgrade.json"
for doc_name in config.example.json README.md install.md update.md LICENSE VERSION; do
  if doc_src="$(find_source_file "$doc_name")"; then
    cp "$doc_src" "$PREFIX/$doc_name"
  fi
done
if [ -d "$DOC_BASE/examples" ]; then
  rm -rf "$PREFIX/examples"
  mkdir -p "$PREFIX/examples"
  cp -R "$DOC_BASE/examples/." "$PREFIX/examples/"
fi

if [ "$CONFIG_EXISTED" -eq 1 ]; then
  info "保留已有配置文件：$CONFIG_PATH"
elif [ -f "$CONFIG_PATH" ]; then
  info "已创建配置文件：$CONFIG_PATH"
else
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
if [ "$UPGRADE_MODE" -eq 1 ] && [ "$CONFIG_EXISTED" -eq 1 ]; then
  printf '  配置文件：%s（已保留，旧版本配置会在启动时自动迁移并备份）\n' "$CONFIG_PATH"
elif [ "$CONFIG_EXISTED" -eq 1 ]; then
  printf '  配置文件：%s（已保留）\n' "$CONFIG_PATH"
elif [ -f "$CONFIG_PATH" ]; then
  printf '  配置文件：%s（已创建）\n' "$CONFIG_PATH"
else
  printf '  配置文件：%s（首次启动自动创建）\n' "$CONFIG_PATH"
fi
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
    printf '    cd %q && ' "$PREFIX"
    printf '%q' "$BIN_PATH"
    for run_arg in "${RUN_ARGS[@]}"; do
      printf ' %q' "$run_arg"
    done
    printf '\n'
    ;;
esac
if [ "$HAS_BACKUP" -eq 1 ]; then
  printf '  旧版本备份：%s\n' "$RUN_INSTALL_BACKUP"
fi
printf '  卸载脚本：%s\n' "$UNINSTALL_PATH"
if [ "$START_OK" -ne 1 ]; then
  if [ "$HAS_BACKUP" -eq 1 ]; then
    if rollback_previous_binary; then
      warn "已恢复旧版本程序：$BIN_PATH（备份：$RUN_INSTALL_BACKUP）"
    else
      warn "恢复旧版本程序失败，请手动检查程序文件与日志。"
    fi
  fi
  warn "服务可能未成功启动，请检查日志或手动启动排查。"
  exit 1
fi
echo
echo "接下来：打开浏览器访问上面的地址，首次进入可按引导使用米家 App 扫码绑定小爱音箱。"
echo "如需卸载，请运行：$UNINSTALL_PATH"
