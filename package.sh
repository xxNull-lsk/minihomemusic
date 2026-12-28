#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="$ROOT_DIR/minihomemusic"
DIST_ROOT="$ROOT_DIR/dist"
DIST_DIR=""
VERSION_FILE="$ROOT_DIR/VERSION"
CHANGELOG_FILE="$ROOT_DIR/update.md"
ALL_TARGETS="linux/amd64 linux/arm64 linux/arm darwin/amd64 darwin/arm64 windows/amd64 windows/arm64"
EXAMPLE_VOICE_PLUGIN_DIR="$APP_DIR/examples/voice-plugins"

warn() {
  printf '警告：%s\n' "$*" >&2
}

usage() {
  cat <<'EOF'
用法: ./package.sh [选项] [目标 ...]

选项:
  --yes, -y            跳过更新记录确认，直接继续打包
  --preview            只生成并打印更新记录后退出，不构建、不修改仓库
  --notes-file FILE    使用指定文件作为本次更新记录（仍会打印并确认）
  --version X.Y.Z      指定打包版本号（不递增，用于重新打包同一版本）
  -h, --help           显示本帮助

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

打包流程：
  1. 对比上一个 tag 以来的代码改动（Git diff 摘要，而非仅提交信息）
     生成当前版本的更新记录，并打印出来等待确认；
     可在确认提示中直接确认、编辑或重新生成（--yes 可跳过确认）；
  2. 构建前端并交叉编译各平台发布包；
  3. 服务端发布产物输出到根目录 dist/v<版本>/，只保留部署压缩包（.tar.gz / .zip）
     与版本目录内的 SHA256SUMS、update.md，不保留独立可执行文件；
     客户端通过 client/build.sh 构建时也会输出到同一个 dist/v<版本>/ 目录；
  4. 生成/更新仓库根目录和 dist/ 下的 updates.json（记录每个版本的更新内容与相对下载地址），
     以及仓库根目录、dist/ 和各版本目录下的 update.md（记录所有历史版本更新内容）；
  5. 更新 VERSION 与客户端版本信息，提交当前改动（提交信息为更新内容）并创建本地 tag v<版本>。

环境变量:
  PACKAGE_YES=1          跳过更新记录确认（等同 --yes）
  PACKAGE_PREVIEW=1      只生成并打印更新记录（等同 --preview）
  PACKAGE_NOTES_FILE=... 指定更新记录文件（等同 --notes-file）
  PACKAGE_VERSION=X.Y.Z  指定打包版本号（等同 --version）
  PACKAGE_SKIP_GIT=1     跳过自动提交和本地 tag（仅用于本地验证）
  PACKAGE_OPENCODE=0     跳过 opencode，回退到 Git 提交记录生成更新内容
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
  local examples_dir="$APP_DIR/examples"
  if [ ! -d "$examples_dir/voice-plugins" ]; then
    echo "未找到语音插件示例目录：$examples_dir/voice-plugins" >&2
    exit 1
  fi
  mkdir -p "$pkg_dir/examples"
  cp -R "$examples_dir/." "$pkg_dir/examples/"
  for required_file in README.md simple-example.js; do
    if [ ! -f "$pkg_dir/examples/voice-plugins/$required_file" ]; then
      echo "复制语音插件示例失败：$pkg_dir/examples/voice-plugins/$required_file" >&2
      exit 1
    fi
  done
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

normalize_notes_file() {
  local file="$1"
  local tmp="${file}.tmp"
  awk '
    {
      lines[NR] = $0
      if ($0 ~ /[^[:space:]]/) {
        if (!first) first = NR
        last = NR
      }
    }
    END {
      if (first) {
        for (i = first; i <= last; i++) {
          line = lines[i]
          sub(/[[:space:]]+$/, "", line)
          print line
        }
      }
    }
  ' "$file" > "$tmp"
  mv "$tmp" "$file"
}

# Build a compact, readable digest from the actual git diff since the previous
# release tag. This is what release notes are generated from, so changes that
# are not described in commit messages are still reflected.
collect_code_diff_digest() {
  local prev_tag="$1"
  local out_file="$2"
  local awk_locale="C.UTF-8"
  : > "$out_file"
  [ -n "$prev_tag" ] || return 0
  if ! locale -a 2>/dev/null | grep -qiE '^C\.utf-?8$'; then
    awk_locale="$(locale -a 2>/dev/null | grep -iE 'utf-?8$' | head -n 1 || true)"
  fi
  [ -n "$awk_locale" ] || awk_locale="C"
  git -C "$ROOT_DIR" diff --unified=0 "$prev_tag" -- . \
    ':(exclude)updates.json' \
    ':(exclude)update.md' \
    ':(exclude)RELEASE_NOTES.md' \
    ':(exclude)VERSION' \
    ':(exclude)minihomemusic/web/package-lock.json' \
    ':(exclude)*_test.go' \
    ':(exclude)minihomemusic/web/src/styles.css' \
    2>/dev/null | LC_ALL="$awk_locale" awk '
    function flush(   i, n) {
      if (header != "" && total < limit) {
        print "\n【文件】" header
        n = zhcount < 14 ? zhcount : 14
        for (i = 1; i <= n && total < limit; i++) { print zh[i]; total++ }
        n = othercount < 8 ? othercount : 8
        for (i = 1; i <= n && total < limit; i++) { print other[i]; total++ }
      }
      header = ""
      zhcount = 0
      othercount = 0
    }
    BEGIN { limit = 200; total = 0 }
    /^diff --git / {
      flush()
      header = $0
      sub(/^diff --git a\//, "", header)
      sub(/ b\/.*/, "", header)
      next
    }
    /^(index |--- |\+\+\+ |@@|new file|deleted file|old mode|new mode|similarity)/ { next }
    /^[+-]/ {
      sign = substr($0, 1, 1)
      line = substr($0, 2)
      gsub(/\t/, "  ", line)
      sub(/[[:space:]]+$/, "", line)
      if (line ~ /^[[:space:]]*$/) next
      keep = 0
      if (line ~ /(^|[^A-Za-z])(func|type|interface|export)[[:space:]]/) keep = 1
      if (line ~ /\/api\// || line ~ /HandleFunc|Handle\(|mux\./) keep = 1
      if (line ~ /userVariables|configActions|matchQuery|examples:|help:|description:|intro:/) keep = 1
      if (line ~ /^[[:space:]]*\/\// && length(line) > 8) keep = 1
      if (line ~ /[^ -~]/) keep = 1
      if (!keep) next
      if (length(line) > 140) line = substr(line, 1, 137) "..."
      key = sign line
      if (key in seen) next
      seen[key] = 1
      if (line ~ /[^ -~]/) {
        zhcount++
        if (zhcount <= 14) zh[zhcount] = sign " " line
      } else {
        othercount++
        if (othercount <= 8) other[othercount] = sign " " line
      }
      next
    }
    END { flush() }
  ' > "$out_file" || true
}

generate_release_notes() {
  local version="$1"
  local output_file="$2"
  local notes=""
  local prompt=""
  local opencode_bin=""
  local prev_tag=""
  local fallback=""
  local commits=""
  local changes=""
  local diffstat=""
  local changed_files=""
  local code_digest=""
  if command -v git >/dev/null 2>&1 && git -C "$ROOT_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    # Use the previous release tag, never the tag of the version being built,
    # so re-packaging the same version still diffs against the last release.
    prev_tag="$(git -C "$ROOT_DIR" describe --tags --abbrev=0 --exclude "v${version}" --exclude "${version}" HEAD 2>/dev/null || true)"
    if [ -z "$prev_tag" ]; then
      prev_tag="$(git -C "$ROOT_DIR" tag --list 'v*' --sort=-v:refname 2>/dev/null | grep -v -x -e "v${version}" -e "${version}" | head -n 1 || true)"
    fi
    if [ -n "$prev_tag" ]; then
      commits="$(git -C "$ROOT_DIR" log --pretty=format:'- %h %s' "${prev_tag}..HEAD" 2>/dev/null | head -n 60 || true)"
      diffstat="$(git -C "$ROOT_DIR" diff --stat "$prev_tag" -- . ':(exclude)updates.json' ':(exclude)update.md' 2>/dev/null | head -n 60 || true)"
      changed_files="$(git -C "$ROOT_DIR" diff --name-status "$prev_tag" -- . ':(exclude)updates.json' ':(exclude)update.md' 2>/dev/null | head -n 80 || true)"
      collect_code_diff_digest "$prev_tag" "$WORK_DIR/code_diff_digest.txt"
      code_digest="$(head -n 220 "$WORK_DIR/code_diff_digest.txt" 2>/dev/null || true)"
    fi
    if [ -z "$commits" ]; then
      commits="$(git -C "$ROOT_DIR" log --pretty=format:'- %h %s' -20 2>/dev/null || true)"
    fi
    changes="$(git -C "$ROOT_DIR" status --short 2>/dev/null | head -n 60 || true)"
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
请根据下面的仓库信息，为 MiniHomeMusic v${version} 生成面向用户的中文发布更新记录。
要求：
- 使用简体中文 Markdown，按类别分组（例如 **新增功能**、**改进与优化**），每组用“- ”条目列出。
- 必须依据【代码改动摘要】和【变更文件列表】归纳真实发生的变化，不能只复述提交信息；提交信息仅作参考。
- 条目要具体说明用户能感知到的功能、行为或界面变化，每条一句话；至少 6 条，不要写“完善功能”“优化体验”这类空泛表述。
- 只输出更新记录正文，不要版本标题、日期、代码块围栏或额外解释。
- 只根据给定信息归纳，不要调用工具，不要修改任何文件。

【${prev_tag:+自上次发布 ${prev_tag} 以来的}提交】
${commits:-（无）}

【自上次发布${prev_tag:+ ${prev_tag} }以来的代码改动统计】
${diffstat:-（无）}

【变更文件列表】
${changed_files:-（无）}

【代码改动摘要（节选自 git diff，+ 为新增，- 为删除）】
${code_digest:-（无）}
EOF
)"
    local -a opencode_cmd=("$opencode_bin" run --auto --agent summary --title "release-v${version}" "$prompt")
    echo "==> 调用 opencode 对比${prev_tag:+ ${prev_tag} 以来的}代码改动生成 v${version} 的更新记录"
    printf '    工作目录：%s\n' "$opencode_dir"
    printf '    执行命令：%s run --auto --agent summary --title %q\n' "$opencode_bin" "release-v${version}"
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
      if [ -n "$prev_tag" ]; then
        fallback="$(git -C "$ROOT_DIR" log --pretty=format:'- %s' "${prev_tag}..HEAD" 2>/dev/null || true)"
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
  normalize_notes_file "$output_file"
}

print_release_notes_preview() {
  local version="$1"
  local notes_file="$2"
  local date_text="$3"
  printf '\n========== v%s 更新记录（%s）==========\n\n' "$version" "$date_text"
  printf '## v%s · %s\n\n' "$version" "$date_text"
  cat "$notes_file"
  printf '\n=========================================\n'
  printf '（以上为本次写入 update.md 的 v%s 条目，历史版本记录会保留）\n' "$version"
}

edit_release_notes() {
  local notes_file="$1"
  local editor="${EDITOR:-${VISUAL:-}}"
  if [ -z "$editor" ]; then
    local candidate
    for candidate in vi vim nano; do
      if command -v "$candidate" >/dev/null 2>&1; then
        editor="$candidate"
        break
      fi
    done
  fi
  if [ -z "$editor" ]; then
    echo "未找到可用编辑器，请设置 EDITOR 环境变量后重试。" >&2
    return 1
  fi
  local backup="${notes_file}.bak"
  cp "$notes_file" "$backup"
  local -a editor_cmd
  read -r -a editor_cmd <<< "$editor"
  if ! "${editor_cmd[@]}" "$notes_file"; then
    warn "编辑器异常退出，已保留原更新记录"
    cp "$backup" "$notes_file"
    rm -f "$backup"
    return 1
  fi
  normalize_notes_file "$notes_file"
  if [ -z "$(tr -d '[:space:]' < "$notes_file")" ]; then
    warn "更新记录不能为空，已恢复原内容"
    cp "$backup" "$notes_file"
    rm -f "$backup"
    return 1
  fi
  rm -f "$backup"
  echo "==> 已保存编辑后的更新记录"
  return 0
}

confirm_release_notes() {
  local version="$1"
  local notes_file="$2"
  local date_text="$3"
  print_release_notes_preview "$version" "$notes_file" "$date_text"
  if [ "${PACKAGE_YES:-0}" = "1" ]; then
    echo "==> 已按 --yes / PACKAGE_YES=1 跳过更新记录确认"
    return 0
  fi
  if [ ! -t 0 ]; then
    echo "当前不是交互终端，无法确认更新记录；未构建、未修改任何文件。" >&2
    echo "请先用 --preview 查看，确认后通过 --notes-file 指定记录并加 --yes 继续，或在交互终端运行本脚本。" >&2
    exit 1
  fi
  local answer
  while true; do
    printf '\n请确认以上更新记录： [Y]确认并继续打包 / [e]编辑 / [r]重新生成 / [q]退出（默认 Y）: '
    if ! IFS= read -r answer; then
      printf '\n未读取到输入，已取消打包，未修改任何文件。\n' >&2
      exit 1
    fi
    case "${answer:-Y}" in
      y|Y|yes|YES|确认)
        return 0
        ;;
      e|E|edit|编辑)
        if edit_release_notes "$notes_file"; then
          print_release_notes_preview "$version" "$notes_file" "$date_text"
        fi
        ;;
      r|R|regen|regenerate|重新生成)
        echo "==> 重新对比代码改动生成更新记录"
        generate_release_notes "$version" "$notes_file"
        print_release_notes_preview "$version" "$notes_file" "$date_text"
        ;;
      q|Q|quit|退出)
        echo "已取消打包，未修改任何文件。"
        exit 1
        ;;
      *)
        echo "请输入 Y（确认）、e（编辑）、r（重新生成）或 q（退出）"
        ;;
    esac
  done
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

const [outPath, versionArg, notesPath, distRoot, versionDirArg, ...assetNames] = process.argv.slice(2);
const version = String(versionArg || '').replace(/^v/i, '').trim();
if (!version) {
  console.error('missing version');
  process.exit(1);
}
const versionDir = String(versionDirArg || `v${version}`).replace(/^\/+|\/+$/g, '');
const versionDistDir = path.join(distRoot, versionDir);
const notes = fs.readFileSync(notesPath, 'utf8').trim();
let existing = null;
for (const candidate of [outPath, path.join(distRoot, 'updates.json')]) {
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
const sumsPath = path.join(versionDistDir, 'SHA256SUMS');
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
  const full = path.join(versionDistDir, name);
  if (!fs.existsSync(full)) {
    console.error(`missing artifact: ${name}`);
    process.exit(1);
  }
  const stat = fs.statSync(full);
  assets.push({
    name,
    size: stat.size,
    sha256: sums.get(name) || sha256File(full),
    url: `${versionDir}/${name}`,
  });
}
function isDeployArchive(name) {
  const lower = String(name || '').toLowerCase();
  return lower.endsWith('.tar.gz') || lower.endsWith('.tgz') || lower.endsWith('.zip');
}
const versions = (existing ? existing.versions : [])
  .filter((item) => item && String(item.version || '').replace(/^v/i, '') !== version)
  .map((item) => {
    if (!item) return item;
    const itemVersion = String(item.version || '').replace(/^v/i, '').trim();
    if (!Array.isArray(item.assets)) return item;
    const itemAssets = item.assets
      .filter((asset) => asset && isDeployArchive(asset.name))
      .map((asset) => {
        if (typeof asset !== 'object' || asset.url || asset.browser_download_url || asset.download_url) {
          return asset;
        }
        const baseName = path.basename(String(asset.name || '').trim());
        if (!baseName || !itemVersion) return asset;
        return { ...asset, url: `v${itemVersion}/${baseName}` };
      });
    return { ...item, assets: itemAssets };
  });
const now = new Date().toISOString();
versions.push({
  version,
  tag_name: `v${version}`,
  name: `v${version}`,
  published_at: now,
  notes,
  assets: assets.filter((asset) => isDeployArchive(asset.name)),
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
  "$NODE_BIN" "$script" "$index_path" "$version" "$notes_file" "$DIST_ROOT" "v${version}" "${SHA_FILES[@]}"
  cp "$index_path" "$DIST_ROOT/updates.json"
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

sync_client_version_files() {
  local version="$1"
  local major minor patch build_number
  IFS='.' read -r major minor patch <<< "$version"
  build_number=$((10#$major * 10000 + 10#$minor * 100 + 10#$patch))
  local app_info="$ROOT_DIR/client/lib/app_info.dart"
  if [ -f "$app_info" ]; then
    cat > "$app_info" <<EOF
// 默认值与仓库根目录 VERSION 保持一致；使用 build.sh / package.sh 构建时会通过
// --dart-define=CLIENT_VERSION 注入当前版本号。
const String kClientVersion = String.fromEnvironment(
  'CLIENT_VERSION',
  defaultValue: '$version',
);
EOF
  fi
  local pubspec="$ROOT_DIR/client/pubspec.yaml"
  if [ -f "$pubspec" ]; then
    local tmp="$pubspec.tmp"
    awk -v ver="$version+$build_number" '
      BEGIN { done = 0 }
      /^version:[[:space:]]/ && !done { print "version: " ver; done = 1; next }
      { print }
    ' "$pubspec" > "$tmp"
    mv "$tmp" "$pubspec"
  fi
}

TARGET_INPUTS=()
VERSION_OVERRIDE="${PACKAGE_VERSION:-}"
NOTES_INPUT="${PACKAGE_NOTES_FILE:-}"
PACKAGE_YES="${PACKAGE_YES:-0}"
PACKAGE_PREVIEW="${PACKAGE_PREVIEW:-0}"

while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --all) TARGET_INPUTS+=("all"); shift ;;
    --host) TARGET_INPUTS+=("host"); shift ;;
    --yes|-y) PACKAGE_YES=1; shift ;;
    --preview|--preview-notes) PACKAGE_PREVIEW=1; shift ;;
    --notes-file)
      if [ $# -lt 2 ]; then
        echo "--notes-file 需要一个文件路径" >&2
        exit 2
      fi
      NOTES_INPUT="$2"
      shift 2
      ;;
    --notes-file=*) NOTES_INPUT="${1#*=}"; shift ;;
    --version)
      if [ $# -lt 2 ]; then
        echo "--version 需要一个版本号（如 1.0.33）" >&2
        exit 2
      fi
      VERSION_OVERRIDE="$2"
      shift 2
      ;;
    --version=*) VERSION_OVERRIDE="${1#*=}"; shift ;;
    --) shift; while [ $# -gt 0 ]; do TARGET_INPUTS+=("$1"); shift; done ;;
    -*)
      echo "未知选项: $1（运行 ./package.sh --help 查看用法）" >&2
      exit 2
      ;;
    *) TARGET_INPUTS+=("$1"); shift ;;
  esac
done

if [ "${#TARGET_INPUTS[@]}" -eq 0 ] && [ -n "${TARGETS:-}" ]; then
  TARGETS_NORMALIZED="${TARGETS//,/ }"
  set -f
  for item in $TARGETS_NORMALIZED; do
    [ -n "$item" ] && TARGET_INPUTS+=("$item")
  done
  set +f
fi

if [ ! -f "$VERSION_FILE" ]; then
  printf '1.0.0\n' > "$VERSION_FILE"
fi
CURRENT_VERSION="$(tr -d '[:space:]' < "$VERSION_FILE")"
if [[ ! "$CURRENT_VERSION" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]]; then
  echo "版本文件 $VERSION_FILE 格式错误: $CURRENT_VERSION（应为 x.y.z）" >&2
  exit 1
fi
if [ -n "$VERSION_OVERRIDE" ]; then
  NEXT_VERSION="${VERSION_OVERRIDE#v}"
  if [[ ! "$NEXT_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "指定的版本号格式错误: $VERSION_OVERRIDE（应为 x.y.z）" >&2
    exit 1
  fi
  if [ "$NEXT_VERSION" = "$CURRENT_VERSION" ]; then
    echo "==> 指定重新打包版本 v${NEXT_VERSION}（不递增版本号）"
  else
    echo "==> 指定打包版本 v${NEXT_VERSION}（当前 VERSION 为 ${CURRENT_VERSION}）"
  fi
else
  NEXT_VERSION="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.$((10#${BASH_REMATCH[3]} + 1))"
fi
DIST_DIR="$DIST_ROOT/v${NEXT_VERSION}"

WORK_DIR="$(mktemp -d)"
cleanup() {
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT
RELEASE_NOTES_FILE="$WORK_DIR/release_notes.txt"
CHANGELOG_STAGE_FILE="$WORK_DIR/update.md"
RELEASE_DATE="$(date +%F)"

if [ -n "$NOTES_INPUT" ]; then
  if [ ! -f "$NOTES_INPUT" ]; then
    echo "未找到指定的更新记录文件：$NOTES_INPUT" >&2
    exit 1
  fi
  cp "$NOTES_INPUT" "$RELEASE_NOTES_FILE"
  normalize_notes_file "$RELEASE_NOTES_FILE"
  if [ -z "$(tr -d '[:space:]' < "$RELEASE_NOTES_FILE")" ]; then
    echo "更新记录文件为空：$NOTES_INPUT" >&2
    exit 1
  fi
  echo "==> 使用指定的更新记录文件：$NOTES_INPUT"
else
  generate_release_notes "$NEXT_VERSION" "$RELEASE_NOTES_FILE"
fi

if [ "$PACKAGE_PREVIEW" = "1" ]; then
  print_release_notes_preview "$NEXT_VERSION" "$RELEASE_NOTES_FILE" "$RELEASE_DATE"
  echo "==> 仅预览模式（--preview）：未构建、未修改任何文件。"
  exit 0
fi

confirm_release_notes "$NEXT_VERSION" "$RELEASE_NOTES_FILE" "$RELEASE_DATE"

GO_BIN="$(find_go)"
NPM_BIN="$(find_npm)"
NODE_BIN="$(find_node)"
HOST_GOOS="$(env -u GOOS -u GOARCH "$GO_BIN" env GOOS)"
HOST_GOARCH="$(env -u GOOS -u GOARCH "$GO_BIN" env GOARCH)"

if [ "${#TARGET_INPUTS[@]}" -eq 0 ]; then
  if [ -n "${GOOS:-}" ] || [ -n "${GOARCH:-}" ]; then
    TARGET_INPUTS+=("${GOOS:-$HOST_GOOS}/${GOARCH:-$HOST_GOARCH}")
  else
    TARGET_INPUTS=("all")
  fi
fi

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

if [ ! -d "$EXAMPLE_VOICE_PLUGIN_DIR" ] ||
  [ ! -f "$EXAMPLE_VOICE_PLUGIN_DIR/README.md" ] ||
  [ ! -f "$EXAMPLE_VOICE_PLUGIN_DIR/simple-example.js" ]; then
  echo "缺少语音插件示例：$EXAMPLE_VOICE_PLUGIN_DIR（需要 README.md 和 simple-example.js）" >&2
  exit 1
fi

update_changelog_markdown "$CHANGELOG_STAGE_FILE" "$NEXT_VERSION" "$RELEASE_NOTES_FILE" "$RELEASE_DATE"
echo "==> 已生成历史更新记录（打包完成后写入 $CHANGELOG_FILE 和 $DIST_DIR/update.md）"

echo "==> 构建前端（npm ci + build）"
echo "==> 内置语音插件已通过 go:embed 编译进可执行文件：Home Assistant、NEXHOME（默认不启用）"
echo "==> 示例语音插件：examples/voice-plugins/（开发说明与 simple-example.js）"
(
  cd "$APP_DIR/web"
  PATH="$(dirname "$NPM_BIN"):$PATH" "$NPM_BIN" ci --no-audit --no-fund
  PATH="$(dirname "$NPM_BIN"):$PATH" "$NPM_BIN" run build
)

mkdir -p "$DIST_ROOT" "$DIST_DIR"
BUILD_ROOT="$WORK_DIR/build"
PKG_ROOT_BASE="$WORK_DIR/pkg"
mkdir -p "$BUILD_ROOT" "$PKG_ROOT_BASE"

PKG_NAME="minihomemusic"
SHA_FILES=()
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
    ARCHIVE_ARTIFACT="$DIST_DIR/${ARTIFACT_BASE}.zip"
  else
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

  cp "$ARCHIVE_PATH" "$ARCHIVE_ARTIFACT"
  SHA_FILES+=("$(basename "$ARCHIVE_ARTIFACT")")
  BUILT_ARCHIVES+=("$ARCHIVE_ARTIFACT")
done

# Only deployment archives, JSON and markdown are kept; standalone executables
# are intermediate build artifacts and are removed from dist/.
shopt -s nullglob
for existing in "$DIST_DIR"/minihomemusic-v*; do
  case "${existing##*/}" in
    *.tar.gz|*.zip|*.json|*.md) ;;
    *) rm -f "$existing" ;;
  esac
done
shopt -u nullglob
rm -f "$DIST_DIR/minihomemusic"

if command -v sha256sum >/dev/null 2>&1 || command -v shasum >/dev/null 2>&1 || command -v openssl >/dev/null 2>&1; then
  SHA_TMP="$DIST_DIR/SHA256SUMS.tmp"
  : > "$SHA_TMP"
  for existing in "$DIST_DIR"/*; do
    [ -f "$existing" ] || continue
    name="${existing##*/}"
    case "$name" in
      SHA256SUMS|SHA256SUMS.tmp|update.md) continue ;;
    esac
    hash="$(sha256_of "$existing")"
    printf '%s  %s\n' "$hash" "$name" >> "$SHA_TMP"
  done
  mv "$SHA_TMP" "$DIST_DIR/SHA256SUMS"
fi

cp "$CHANGELOG_STAGE_FILE" "$CHANGELOG_FILE"
cp "$CHANGELOG_STAGE_FILE" "$DIST_ROOT/update.md"
cp "$CHANGELOG_STAGE_FILE" "$DIST_DIR/update.md"
update_release_index "$NEXT_VERSION" "$RELEASE_NOTES_FILE"

printf '%s\n' "$NEXT_VERSION" > "$VERSION_FILE.tmp"
mv "$VERSION_FILE.tmp" "$VERSION_FILE"
sync_client_version_files "$NEXT_VERSION"

finalize_git_release "$NEXT_VERSION" "$RELEASE_NOTES_FILE"

echo "打包完成："
echo "  版本：${NEXT_VERSION}（下次打包将递增为最后一组数字 +1）"
echo "  版本目录：${DIST_DIR}"
echo "  语音插件示例：发布包附带 examples/voice-plugins/（开发说明与 simple-example.js）"
echo "  更新记录：$CHANGELOG_FILE（已内置到每个发布包，并复制到 $DIST_ROOT/update.md 与 $DIST_DIR/update.md）"
for ((i = 0; i < ${#BUILT_ARCHIVES[@]}; i++)); do
  echo "  部署包：${BUILT_ARCHIVES[$i]}"
done
echo "  （不保留独立可执行文件，仅保留部署压缩包、update.md 与 SHA256SUMS）"
echo "  校验值：${DIST_DIR}/SHA256SUMS"
echo "  更新索引：${DIST_ROOT}/updates.json"
echo "  版本文件：${VERSION_FILE}"
echo "  客户端版本文件已同步为：v${NEXT_VERSION}（在 client/ 运行 ./build.sh 可将客户端产物输出到 ${DIST_DIR}）"
echo "  更新内容："
sed 's/^/    /' "$RELEASE_NOTES_FILE"
