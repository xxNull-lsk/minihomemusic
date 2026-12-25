#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="$ROOT_DIR/minihomemusic"
DIST_DIR="$ROOT_DIR/dist"
VERSION_FILE="$ROOT_DIR/VERSION"
CHANGELOG_FILE="$ROOT_DIR/update.md"
ALL_TARGETS="linux/amd64 linux/arm64 linux/arm darwin/amd64 darwin/arm64 windows/amd64 windows/arm64"
VOICE_PLUGIN_NAME="home-assistant.js"
VOICE_PLUGIN_SRC="$APP_DIR/examples/voice-plugins/$VOICE_PLUGIN_NAME"

warn() {
  printf '警告：%s\n' "$*" >&2
}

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

打包完成后会自动：
  1. 调用 opencode 归纳当前版本的更新内容；
  2. 生成/更新仓库根目录的 updates.json 并复制到 dist/updates.json
     （升级文件与 JSON 位于同一目录，JSON 记录每个版本的更新内容）；
  3. 生成/更新仓库根目录的 update.md，按历史版本记录所有版本的更新内容，
     并随发布包一起携带、安装到安装目录、在 Web 设置页“关于”中查看；
  4. 更新 VERSION，提交当前改动（提交信息为更新内容）并创建本地 tag v<版本>。

环境变量:
  PACKAGE_SKIP_GIT=1    跳过自动提交和本地 tag（仅用于本地验证）
  PACKAGE_OPENCODE=0    跳过 opencode，回退到 Git 提交记录生成更新内容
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

find_node() {
  if command -v "${NODE:-node}" >/dev/null 2>&1; then
    command -v "${NODE:-node}"
    return
  fi
  local candidate
  for candidate in "$(dirname "$NPM_BIN")/node" "$HOME"/apps/nvm/versions/node/*/bin/node "$HOME"/.nvm/versions/node/*/bin/node; do
    if [ -x "$candidate" ]; then
      printf '%s\n' "$candidate"
      return
    fi
  done
  echo "未找到 node，请先安装 Node.js 20+ 或设置 NODE 环境变量" >&2
  return 1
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

stage_package_examples() {
  local pkg_dir="$1"
  if [ ! -f "$VOICE_PLUGIN_SRC" ]; then
    echo "未找到 Home Assistant 语音插件：$VOICE_PLUGIN_SRC" >&2
    exit 1
  fi
  if [ -d "$APP_DIR/examples" ]; then
    cp -R "$APP_DIR/examples" "$pkg_dir/examples"
  fi
  mkdir -p "$pkg_dir/examples/voice-plugins"
  cp "$VOICE_PLUGIN_SRC" "$pkg_dir/examples/voice-plugins/$VOICE_PLUGIN_NAME"
  chmod 0644 "$pkg_dir/examples/voice-plugins/$VOICE_PLUGIN_NAME"
  if [ ! -f "$pkg_dir/examples/voice-plugins/$VOICE_PLUGIN_NAME" ]; then
    echo "复制 Home Assistant 语音插件失败：$pkg_dir/examples/voice-plugins/$VOICE_PLUGIN_NAME" >&2
    exit 1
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

clean_release_notes() {
  awk '
    /^[[:space:]]*```/ { next }
    {
      lines[NR] = $0
      if ($0 ~ /[^[:space:]]/) {
        if (!first) first = NR
        last = NR
      }
    }
    END {
      if (first) {
        for (i = first; i <= last; i++) print lines[i]
      }
    }
  ' | sed -e 's/[[:space:]]*$//'
}

generate_release_notes() {
  local version="$1"
  local output_file="$2"
  local notes=""
  local prompt=""
  local opencode_bin=""
  local last_tag=""
  local fallback=""
  local commits=""
  local changes=""
  local diffstat=""
  if command -v git >/dev/null 2>&1 && git -C "$ROOT_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    last_tag="$(git -C "$ROOT_DIR" describe --tags --abbrev=0 2>/dev/null || true)"
    if [ -n "$last_tag" ]; then
      commits="$(git -C "$ROOT_DIR" log --pretty=format:'- %h %s' "${last_tag}..HEAD" 2>/dev/null | head -n 80 || true)"
    fi
    if [ -z "$commits" ]; then
      commits="$(git -C "$ROOT_DIR" log --pretty=format:'- %h %s' -20 2>/dev/null || true)"
    fi
    changes="$(git -C "$ROOT_DIR" status --short 2>/dev/null | head -n 80 || true)"
    diffstat="$(git -C "$ROOT_DIR" diff --stat 2>/dev/null | head -n 40 || true)"
  fi
  if [ "${PACKAGE_OPENCODE:-1}" != "0" ] && opencode_bin="$(command -v "${OPENCODE:-opencode}" 2>/dev/null)"; then
    # 在隔离目录中调用 opencode，禁用全局重型 MCP，并使用不带工具的 summary 子代理，
    # 避免小上下文模型因系统提示和工具定义占满上下文而触发 compaction 超限。
    local opencode_dir="$WORK_DIR/opencode"
    mkdir -p "$opencode_dir/.opencode"
    cat > "$opencode_dir/.opencode/opencode.json" <<'JSON'
{
  "mcp": {
    "rea": {
      "type": "local",
      "command": ["true"],
      "enabled": false,
      "disabled": true
    },
    "opencode_console": {
      "type": "remote",
      "url": "https://opencode.ai/console/mcp",
      "enabled": false,
      "disabled": true
    }
  }
}
JSON
    prompt="$(cat <<EOF
请根据下面的仓库改动信息，为 MiniHomeMusic v${version} 生成面向用户的发布更新内容。
要求：
- 使用简体中文 Markdown，用简洁的条目列出主要变化。
- 只输出更新内容正文，不要版本标题、日期、代码块围栏或额外解释。
- 只根据给定信息归纳，不要调用工具，不要修改任何文件。

【${last_tag:+自上次发布 ${last_tag} 以来的}提交】
${commits:-（无）}

【未提交改动】
${changes:-（无）}

【未提交改动的文件统计】
${diffstat:-（无）}
EOF
)"
    local -a opencode_cmd=("$opencode_bin" run --auto --agent summary --title "release-v${version}" "$prompt")
    echo "==> 调用 opencode 生成 v${version} 的更新内容"
    printf '    工作目录：%s\n' "$opencode_dir"
    printf '    执行命令：'
    printf '%q ' "${opencode_cmd[@]}"
    printf '\n'
    if notes="$(cd "$opencode_dir" && "${opencode_cmd[@]}" 2>"$WORK_DIR/opencode.log")"; then
      notes="$(printf '%s\n' "$notes" | clean_release_notes)"
    else
      if [ -s "$WORK_DIR/opencode.log" ]; then
        warn "opencode 调用失败：$(tail -n 3 "$WORK_DIR/opencode.log" | tr '\n' ' ')"
      else
        warn "opencode 调用失败（执行命令：$(printf '%q ' "${opencode_cmd[@]}")）"
      fi
      notes=""
    fi
  elif [ "${PACKAGE_OPENCODE:-1}" = "0" ]; then
    warn "已按 PACKAGE_OPENCODE=0 跳过 opencode，使用 Git 提交记录生成更新内容"
  else
    warn "未检测到 opencode（尝试的命令：${OPENCODE:-opencode}），使用 Git 提交记录生成更新内容"
  fi
  if [ -z "$(printf '%s' "$notes" | tr -d '[:space:]')" ]; then
    if command -v git >/dev/null 2>&1 && git -C "$ROOT_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      if [ -n "$last_tag" ]; then
        fallback="$(git -C "$ROOT_DIR" log --pretty=format:'- %s' "${last_tag}..HEAD" 2>/dev/null || true)"
      fi
      if [ -z "$fallback" ]; then
        fallback="$(git -C "$ROOT_DIR" log --pretty=format:'- %s' -10 2>/dev/null || true)"
      fi
    fi
    if [ -n "$fallback" ]; then
      notes="$fallback"
    else
      notes="- 更新 MiniHomeMusic 到 v${version}"
    fi
  fi
  printf '%s\n' "$notes" > "$output_file"
}

update_changelog_markdown() {
  local out_file="$1"
  local version="$2"
  local notes_file="$3"
  local date_text="$4"
  local script="$WORK_DIR/update_changelog.js"
  cat > "$script" <<'JS'
const fs = require('fs');
const path = require('path');
const { execFileSync } = require('child_process');

const [outPath, versionArg, notesPath, updatesPath, dateArg, existingPath] = process.argv.slice(2);
const version = String(versionArg || '').replace(/^v/i, '').trim();
const notes = fs.readFileSync(notesPath, 'utf8').trim();
const today = String(dateArg || new Date().toISOString().slice(0, 10)).trim();
if (!version) {
  console.error('missing version');
  process.exit(1);
}

function parseVersion(value) {
  return String(value || '')
    .trim()
    .replace(/^v/i, '')
    .split(/[-+]/)[0]
    .split('.')
    .map((part) => parseInt(part, 10) || 0);
}

function cmpVersion(a, b) {
  const pa = parseVersion(a);
  const pb = parseVersion(b);
  const len = Math.max(pa.length, pb.length);
  for (let i = 0; i < len; i++) {
    const av = pa[i] || 0;
    const bv = pb[i] || 0;
    if (av !== bv) return bv - av;
  }
  return String(b).localeCompare(String(a));
}

function parseChangelog(text) {
  const entries = new Map();
  let current = null;
  const lines = String(text || '').split(/\r?\n/);
  for (const line of lines) {
    const match = /^##\s+v?(\d+(?:\.\d+)+)(?:\s*·\s*(.+))?\s*$/.exec(line);
    if (match) {
      current = {
        version: match[1],
        date: String(match[2] || '').trim(),
        notes: [],
      };
      entries.set(current.version, current);
      continue;
    }
    if (current) current.notes.push(line);
  }
  for (const entry of entries.values()) {
    entry.notes = entry.notes.join('\n').trim();
  }
  return entries;
}

const entries = existingPath && fs.existsSync(existingPath) ? parseChangelog(fs.readFileSync(existingPath, 'utf8')) : new Map();

// Backfill versions recorded in updates.json when update.md is new or missing entries.
if (updatesPath && fs.existsSync(updatesPath)) {
  try {
    const parsed = JSON.parse(fs.readFileSync(updatesPath, 'utf8'));
    for (const item of parsed && Array.isArray(parsed.versions) ? parsed.versions : []) {
      if (!item) continue;
      const ver = String(item.version || '').replace(/^v/i, '').trim();
      if (!ver || entries.has(ver) || !String(item.notes || '').trim()) continue;
      entries.set(ver, {
        version: ver,
        date: String(item.published_at || '').slice(0, 10),
        notes: String(item.notes || '').trim(),
      });
    }
  } catch (err) {
    // Existing update.md entries are still preserved if updates.json cannot be parsed.
  }
}

// Prefer annotated Git tags as the authoritative release notes for every tagged version.
const repoRoot = updatesPath ? path.dirname(path.resolve(updatesPath)) : process.cwd();
function gitOutput(args) {
  return execFileSync('git', ['-C', repoRoot, ...args], {
    encoding: 'utf8',
    stdio: ['ignore', 'pipe', 'ignore'],
    maxBuffer: 8 << 20,
  }).trim();
}
try {
  const tags = gitOutput(['tag', '--list', 'v*']).split(/\r?\n/).filter(Boolean);
  for (const tag of tags) {
    const tagVersion = tag.replace(/^v/i, '').trim();
    if (!/^\d+(?:\.\d+)+$/.test(tagVersion)) continue;
    let tagNotes = '';
    try {
      tagNotes = gitOutput(['for-each-ref', `refs/tags/${tag}`, '--format=%(contents)']).trim();
    } catch (err) {
      tagNotes = '';
    }
    if (!tagNotes) continue;
    let tagDate = '';
    try {
      tagDate = gitOutput(['for-each-ref', `refs/tags/${tag}`, '--format=%(taggerdate:short)']).trim();
    } catch (err) {
      tagDate = '';
    }
    if (!tagDate) {
      try {
        tagDate = gitOutput(['log', '-1', '--format=%cs', `${tag}^{commit}`]).trim();
      } catch (err) {
        tagDate = '';
      }
    }
    entries.set(tagVersion, { version: tagVersion, date: tagDate, notes: tagNotes });
  }
} catch (err) {
  // Git or tags may be unavailable; keep existing/updates.json history.
}

entries.set(version, { version, date: today, notes });

const sorted = Array.from(entries.values())
  .filter((entry) => entry.version && entry.notes)
  .sort((a, b) => cmpVersion(a.version, b.version));

let content = '# 更新记录\n\n';
content += sorted
  .map((entry) => `## v${entry.version}${entry.date ? ` · ${entry.date}` : ''}\n\n${entry.notes.trim()}\n`)
  .join('\n');
fs.writeFileSync(outPath, content, 'utf8');
JS
  "$NODE_BIN" "$script" "$out_file" "$version" "$notes_file" "$ROOT_DIR/updates.json" "$date_text" "$CHANGELOG_FILE"
  if [ ! -f "$out_file" ]; then
    echo "生成更新记录失败：$out_file" >&2
    exit 1
  fi
}

update_release_index() {
  local version="$1"
  local notes_file="$2"
  local index_path="$ROOT_DIR/updates.json"
  local script="$WORK_DIR/update_index.js"
  cat > "$script" <<'JS'
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

const [outPath, versionArg, notesPath, distDir, ...assetNames] = process.argv.slice(2);
const version = String(versionArg || '').replace(/^v/i, '').trim();
if (!version) {
  console.error('missing version');
  process.exit(1);
}
const notes = fs.readFileSync(notesPath, 'utf8').trim();
let existing = null;
for (const candidate of [outPath, path.join(distDir, 'updates.json')]) {
  if (!candidate || !fs.existsSync(candidate)) continue;
  try {
    const parsed = JSON.parse(fs.readFileSync(candidate, 'utf8'));
    if (parsed && Array.isArray(parsed.versions)) {
      existing = parsed;
      break;
    }
  } catch (err) {
    // Ignore broken previous index and rebuild it.
  }
}
function parseVersion(value) {
  return String(value || '')
    .trim()
    .replace(/^v/i, '')
    .split(/[-+]/)[0]
    .split('.')
    .map((part) => parseInt(part, 10) || 0);
}
function cmpVersion(a, b) {
  const pa = parseVersion(a);
  const pb = parseVersion(b);
  const len = Math.max(pa.length, pb.length);
  for (let i = 0; i < len; i++) {
    const av = pa[i] || 0;
    const bv = pb[i] || 0;
    if (av !== bv) return bv - av;
  }
  return String(b).localeCompare(String(a));
}
function sha256File(file) {
  return crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex');
}
const sums = new Map();
const sumsPath = path.join(distDir, 'SHA256SUMS');
if (fs.existsSync(sumsPath)) {
  for (const line of fs.readFileSync(sumsPath, 'utf8').split(/\r?\n/)) {
    const match = line.trim().match(/^([0-9a-fA-F]{64})\s+\*?(.+)$/);
    if (match) sums.set(path.basename(match[2].trim()), match[1].toLowerCase());
  }
}
const assets = [];
for (const rawName of assetNames) {
  const name = path.basename(String(rawName || '').trim());
  if (!name) continue;
  const full = path.join(distDir, name);
  if (!fs.existsSync(full)) {
    console.error(`missing artifact: ${name}`);
    process.exit(1);
  }
  const stat = fs.statSync(full);
  assets.push({
    name,
    size: stat.size,
    sha256: sums.get(name) || sha256File(full),
  });
}
const versions = existing
  ? existing.versions.filter((item) => item && String(item.version || '').replace(/^v/i, '') !== version)
  : [];
const now = new Date().toISOString();
versions.push({
  version,
  tag_name: `v${version}`,
  name: `v${version}`,
  published_at: now,
  notes,
  assets,
});
versions.sort((a, b) => cmpVersion(a.version, b.version));
const output = {
  name: 'MiniHomeMusic',
  latest_version: versions[0] ? String(versions[0].version) : version,
  updated_at: now,
  versions,
};
fs.writeFileSync(outPath, JSON.stringify(output, null, 2) + '\n');
JS
  "$NODE_BIN" "$script" "$index_path" "$version" "$notes_file" "$DIST_DIR" "${SHA_FILES[@]}"
  cp "$index_path" "$DIST_DIR/updates.json"
}

finalize_git_release() {
  local version="$1"
  local notes_file="$2"
  if [ "${PACKAGE_SKIP_GIT:-0}" = "1" ]; then
    echo "==> 已跳过自动提交和本地 tag（PACKAGE_SKIP_GIT=1）"
    return 0
  fi
  if ! command -v git >/dev/null 2>&1 || ! git -C "$ROOT_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    warn "当前目录不是 Git 仓库，跳过自动提交和本地 tag"
    return 0
  fi
  local tag="v${version}"
  local notes
  notes="$(cat "$notes_file")"
  echo "==> 自动提交当前改动并创建本地 tag ${tag}"
  git -C "$ROOT_DIR" add -A
  if git -C "$ROOT_DIR" diff --cached --quiet; then
    echo "没有待提交的改动"
  else
    git -C "$ROOT_DIR" commit --quiet --cleanup=verbatim -m "$notes"
  fi
  if git -C "$ROOT_DIR" rev-parse -q --verify "refs/tags/${tag}" >/dev/null 2>&1; then
    git -C "$ROOT_DIR" tag -f -a "$tag" -m "$notes"
  else
    git -C "$ROOT_DIR" tag -a "$tag" -m "$notes"
  fi
  echo "  本地 tag：${tag}"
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
NODE_BIN="$(find_node)"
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

BUNDLED_VOICE_PLUGIN="$APP_DIR/examples/voice-plugins/home-assistant.js"
if [ ! -f "$BUNDLED_VOICE_PLUGIN" ]; then
  echo "缺少内置 Home Assistant 语音插件脚本：$BUNDLED_VOICE_PLUGIN" >&2
  exit 1
fi

WORK_DIR="$(mktemp -d)"
cleanup() {
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

RELEASE_NOTES_FILE="$WORK_DIR/release_notes.txt"
CHANGELOG_STAGE_FILE="$WORK_DIR/update.md"
generate_release_notes "$NEXT_VERSION" "$RELEASE_NOTES_FILE"
update_changelog_markdown "$CHANGELOG_STAGE_FILE" "$NEXT_VERSION" "$RELEASE_NOTES_FILE" "$(date +%F)"
echo "==> 已生成历史更新记录：$CHANGELOG_FILE"

echo "==> 构建前端（npm ci + build）"
echo "==> 内置语音插件：Home Assistant（默认不启用）"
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
  cp "$CHANGELOG_STAGE_FILE" "$PKG_DIR/update.md"
  stage_package_examples "$PKG_DIR"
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

cp "$CHANGELOG_STAGE_FILE" "$CHANGELOG_FILE"
update_release_index "$NEXT_VERSION" "$RELEASE_NOTES_FILE"

printf '%s\n' "$NEXT_VERSION" > "$VERSION_FILE.tmp"
mv "$VERSION_FILE.tmp" "$VERSION_FILE"

finalize_git_release "$NEXT_VERSION" "$RELEASE_NOTES_FILE"

echo "打包完成："
echo "  版本：${NEXT_VERSION}（下次打包将递增为最后一组数字 +1）"
echo "  语音插件：发布包内置入 examples/voice-plugins/$VOICE_PLUGIN_NAME"
echo "  更新记录：$CHANGELOG_FILE（已内置到每个发布包）"
for ((i = 0; i < ${#BUILT_RAW[@]}; i++)); do
  echo "  二进制：${BUILT_RAW[$i]}"
  echo "  压缩包：${BUILT_ARCHIVES[$i]}"
done
if [ -n "$HOST_LINK_TARGET" ]; then
  echo "  最新链接：${DIST_DIR}/minihomemusic -> ${HOST_LINK_TARGET}"
fi
echo "  校验值：${DIST_DIR}/SHA256SUMS"
echo "  更新索引：${DIST_DIR}/updates.json"
echo "  版本文件：${VERSION_FILE}"
echo "  更新内容："
sed 's/^/    /' "$RELEASE_NOTES_FILE"
