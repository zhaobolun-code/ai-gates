#!/usr/bin/env bash
# link-platform.sh — macOS / Linux portals into .ai-gates/.
# Directory portals are symlinks. Hook command files are generated beside the
# project so the canonical Windows powershell commands are not edited in place.
# Usage (repo root): bash .ai-gates/link-platform.sh
# Optional: --accept-codex-migration  --no-migrate  --repo-root PATH
#           --print-hook-text FILE
set -euo pipefail
NO_MIGRATE=0
ACCEPT_CODEX_MIGRATION=0
PRINT_HOOK_TEXT=""
REPO_ROOT_ARG=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-migrate) NO_MIGRATE=1 ;;
    --accept-codex-migration) ACCEPT_CODEX_MIGRATION=1 ;;
    --repo-root)
      shift
      REPO_ROOT_ARG="${1:-}"
      ;;
    --print-hook-text)
      shift
      PRINT_HOOK_TEXT="${1:-}"
      ;;
  esac
  shift
done

AI_GATES_HOOK_SHIM='.ai-gates/hooks/invoke-pwsh.sh'
AI_GATES_HOOK_DATA=""

load_hook_data() {
  AI_GATES_HOOK_DATA=""
  IFS= read -r -d '' AI_GATES_HOOK_DATA < "$1" || true
  case "$AI_GATES_HOOK_DATA" in
    $'\xEF\xBB\xBF'*) AI_GATES_HOOK_DATA="${AI_GATES_HOOK_DATA#$'\xEF\xBB\xBF'}" ;;
  esac
}

shell_token() {
  local t="$1"
  local bsq
  bsq='\"'
  case "$t" in
    *[!A-Za-z0-9._/+:@=-]*)
      printf '%s' "${bsq}${t}${bsq}"
      ;;
    *)
      printf '%s' "$t"
      ;;
  esac
}

transform_hook_commands() {
  local shim="$AI_GATES_HOOK_SHIM"
  local bsq marker_exe marker guard data i_exe i_ps idx use after token consumed rest i ch
  local shim_tok script_tok repl pre pre2
  bsq='\"'
  marker_exe='powershell.exe -NoProfile -ExecutionPolicy Bypass -File '
  marker='powershell -NoProfile -ExecutionPolicy Bypass -File '
  guard=0
  while [[ $guard -lt 64 ]]; do
    guard=$((guard + 1))
    data="$AI_GATES_HOOK_DATA"
    i_exe=-1
    i_ps=-1
    case "$data" in
      *"$marker_exe"*)
        pre=${data%%"$marker_exe"*}
        i_exe=${#pre}
        ;;
    esac
    case "$data" in
      *"$marker"*)
        pre2=${data%%"$marker"*}
        i_ps=${#pre2}
        ;;
    esac
    idx=-1
    use=""
    if [[ $i_exe -ge 0 ]]; then
      if [[ $i_ps -lt 0 || $i_exe -le $i_ps ]]; then
        idx=$i_exe
        use=$marker_exe
      fi
    fi
    if [[ $idx -lt 0 && $i_ps -ge 0 ]]; then
      idx=$i_ps
      use=$marker
    fi
    if [[ $idx -lt 0 ]]; then
      break
    fi
    after="${data:$((idx + ${#use}))}"
    token=""
    consumed=0
    if [[ "$after" == "$bsq"* ]]; then
      rest="${after#"$bsq"}"
      token="${rest%%"$bsq"*}"
      consumed=$(( ${#bsq} + ${#token} + ${#bsq} ))
    else
      i=0
      while [[ $i -lt ${#after} ]]; do
        ch=${after:$i:1}
        case "$ch" in
          [[:space:]]|'"') break ;;
        esac
        token="${token}${ch}"
        i=$((i + 1))
      done
      consumed=$i
    fi
    if [[ $consumed -le 0 || -z "$token" ]]; then
      break
    fi
    shim_tok=$(shell_token "$shim")
    script_tok=$(shell_token "$token")
    repl="/bin/sh ${shim_tok} ${script_tok}"
    AI_GATES_HOOK_DATA="${data:0:idx}${repl}${after:$consumed}"
  done
}

if [[ -n "$PRINT_HOOK_TEXT" ]]; then
  if [[ ! -f "$PRINT_HOOK_TEXT" ]]; then
    echo "hook file not found: $PRINT_HOOK_TEXT" >&2
    exit 1
  fi
  load_hook_data "$PRINT_HOOK_TEXT"
  transform_hook_commands
  printf '%s' "$AI_GATES_HOOK_DATA"
  exit 0
fi

if [[ -n "$REPO_ROOT_ARG" ]]; then
  ROOT="$(cd "$REPO_ROOT_ARG" && pwd)"
else
  ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fi
CENTRAL="$ROOT/.ai-gates"
CONFLICTS=()
if [[ ! -f "$CENTRAL/skills/CORE.md" ]]; then
  echo "central library not found: $CENTRAL/skills/CORE.md" >&2
  exit 1
fi
comparable_path() {
  local p="$1"
  p="${p%/}"
  if command -v realpath >/dev/null 2>&1; then
    realpath "$p" 2>/dev/null || echo "$p"
  elif readlink -f / >/dev/null 2>&1; then
    readlink -f "$p" 2>/dev/null || echo "$p"
  else
    local dir base
    dir="$(cd "$(dirname "$p")" 2>/dev/null && pwd || echo "$(dirname "$p")")"
    base="$(basename "$p")"
    echo "$dir/$base"
  fi
}
same_target() {
  local a b
  a="$(comparable_path "$1")"
  b="$(comparable_path "$2")"
  a="${a%/}"
  b="${b%/}"
  [[ "$a" == "$b" ]]
}
link_target_abs() {
  local link="$1"
  local raw
  raw="$(readlink "$link")"
  if [[ "$raw" = /* ]]; then
    comparable_path "$raw"
  else
    local dir
    dir="$(cd "$(dirname "$link")" && pwd)"
    comparable_path "$dir/$raw"
  fi
}
report_stale() {
  local label="$1" link="$2" actual="$3" expected="$4"
  echo "STALE: $label -> $actual (expected $expected)"
  CONFLICTS+=("$label (stale link: $link)")
}
hardlink_points_to() {
  local link="$1" target="$2"
  local i1 i2
  i1="$(stat -c %i "$link" 2>/dev/null || stat -f %i "$link" 2>/dev/null || true)"
  i2="$(stat -c %i "$target" 2>/dev/null || stat -f %i "$target" 2>/dev/null || true)"
  [[ -n "$i1" && -n "$i2" && "$i1" == "$i2" ]]
}
migrate_state() {
  local from to name
  migrate_one() {
    from="$1"; to="$2"; name="$3"
    if [[ -e "$from" && ! -e "$to" ]]; then
      if cp -r "$from" "$to" 2>/dev/null; then
        rm -rf "$from"
        echo "MIGRATED: .cursor/$name -> .ai-gates/$name"
      else
        echo "MIGRATE WARN: $name copy failed"
      fi
    elif [[ -e "$from" && -e "$to" ]]; then
      echo "MIGRATE skip (target exists): .ai-gates/$name"
    fi
  }
  migrate_one "$ROOT/.cursor/regression-index.yaml" "$CENTRAL/regression-index.yaml" "regression-index.yaml"
  migrate_one "$ROOT/.cursor/lessons-learned.md" "$CENTRAL/lessons-learned.md" "lessons-learned.md"
  migrate_one "$ROOT/.cursor/lessons-outline.md" "$CENTRAL/lessons-outline.md" "lessons-outline.md"
  migrate_one "$ROOT/.cursor/pipeline-outcome.log" "$CENTRAL/pipeline-outcome.log" "pipeline-outcome.log"
  migrate_one "$ROOT/.cursor/pipeline-snapshot.log" "$CENTRAL/pipeline-snapshot.log" "pipeline-snapshot.log"
  migrate_one "$ROOT/.cursor/pipeline-recovery-log.md" "$CENTRAL/pipeline-recovery-log.md" "pipeline-recovery-log.md"
  migrate_one "$ROOT/.cursor/hooks-log" "$CENTRAL/hooks-log" "hooks-log"
  migrate_one "$ROOT/.cursor/tmp" "$CENTRAL/tmp" "tmp"
  migrate_one "$ROOT/.cursor/verify" "$CENTRAL/verify" "verify"
}
migrate_state
link_dir() {
  local link="$1" target="$2" label="$3"
  if [[ -e "$link" || -L "$link" ]]; then
    if [[ -L "$link" ]]; then
      local actual expected
      actual="$(link_target_abs "$link")"
      expected="$(comparable_path "$target")"
      if same_target "$actual" "$expected"; then
        echo "OK (linked): $label -> $actual"
      else
        report_stale "$label" "$link" "$actual" "$expected"
      fi
      return
    fi
    echo "CONFLICT: $label occupied by a real directory (old-version layout) - $link"
    CONFLICTS+=("$label (real dir: $link)")
    return
  fi
  mkdir -p "$(dirname "$link")"
  ln -s "$target" "$link"
  echo "linked: $label -> $target"
}
link_file() {
  local link="$1" target="$2" label="$3"
  if [[ -e "$link" || -L "$link" ]]; then
    if [[ -L "$link" ]]; then
      local actual expected
      actual="$(link_target_abs "$link")"
      expected="$(comparable_path "$target")"
      if same_target "$actual" "$expected"; then
        echo "OK (linked): $label -> $actual"
      else
        report_stale "$label" "$link" "$actual" "$expected"
      fi
      return
    fi
    if hardlink_points_to "$link" "$target"; then
      echo "OK (file portal exists): $label"
      return
    fi
    # 升级残留检测（2026-08-04）：真实文件且与中央库不一致 → 提示替换，不自动删除
    if cmp -s "$link" "$target"; then
      echo "OK (file matches central copy): $label"
    else
      echo "STALE: $label is a real file and differs from $target (old-version wiring)."
      CONFLICTS+=("$label (stale real file: $link)")
      echo "  Fix: rm '$link' and re-run this script to link the new hooks.json."
      echo "  (keep it only if you intentionally customized the project hooks wiring)"
    fi
    return
  fi
  mkdir -p "$(dirname "$link")"
  ln -s "$target" "$link"
  echo "linked: $label -> $target"
}
sha256_file() {
  local f="$1"
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$f" | awk '{print tolower($1)}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$f" | awk '{print tolower($1)}'
  else
    echo "ai-gates: need sha256sum or shasum to verify generated hook files" >&2
    return 1
  fi
}

stamp_generated_hash() {
  local f="$1" line
  [[ -f "$f" ]] || return 1
  while IFS= read -r line || [[ -n "$line" ]]; do
    case "$line" in
      generated_sha256=*)
        printf '%s' "${line#generated_sha256=}"
        return 0
        ;;
    esac
  done < "$f"
  return 1
}

write_hook_stamp() {
  local dest="$1" src_hash="$2" gen_hash="$3"
  printf 'source_sha256=%s\ngenerated_sha256=%s\n' "$src_hash" "$gen_hash" > "${dest}.aigates-generated"
}

install_generated_hook() {
  local canon="$1" dest="$2" label="$3"
  local saved tmp actual expected dest_hash gen_hash src_hash stamp_hash
  saved="$AI_GATES_HOOK_DATA"
  load_hook_data "$canon"
  transform_hook_commands
  tmp="$(mktemp)"
  printf '%s' "$AI_GATES_HOOK_DATA" > "$tmp"
  AI_GATES_HOOK_DATA="$saved"
  if [[ -L "$dest" ]]; then
    actual="$(link_target_abs "$dest")"
    expected="$(comparable_path "$canon")"
    if same_target "$actual" "$expected"; then
      rm "$dest"
    else
      echo "CONFLICT: $label is a link to $actual, not $canon. Left unchanged."
      CONFLICTS+=("$label (custom link)")
      rm -f "$tmp"
      return
    fi
  elif [[ -e "$dest" ]] && hardlink_points_to "$dest" "$canon"; then
    rm "$dest"
  fi
  gen_hash="$(sha256_file "$tmp")"
  src_hash="$(sha256_file "$canon")"
  if [[ -e "$dest" ]]; then
    dest_hash="$(sha256_file "$dest")"
    if [[ "$dest_hash" == "$gen_hash" ]]; then
      write_hook_stamp "$dest" "$src_hash" "$gen_hash"
      echo "unchanged: $label"
      rm -f "$tmp"
      return
    fi
    stamp_hash=""
    if [[ -f "${dest}.aigates-generated" ]]; then
      stamp_hash="$(stamp_generated_hash "${dest}.aigates-generated" || true)"
    fi
    if [[ -n "$stamp_hash" && "$stamp_hash" == "$dest_hash" ]]; then
      rm -f "$dest"
    elif [[ "$dest_hash" == "$src_hash" ]]; then
      rm -f "$dest"
    else
      echo "CONFLICT: $label differs from the generated hook command and was left unchanged: $dest"
      CONFLICTS+=("$label (custom hook command file)")
      rm -f "$tmp"
      return
    fi
  fi
  mkdir -p "$(dirname "$dest")"
  cp "$tmp" "$dest"
  rm -f "$tmp"
  write_hook_stamp "$dest" "$src_hash" "$gen_hash"
  echo "written: $label"
}

install_unix_codex_layout() {
  local link="$ROOT/.codex" target="$CENTRAL/codex"
  if [[ -L "$link" ]]; then
    echo "CONFLICT: .codex is still a symlink. Not writing hook commands through it."
    CONFLICTS+=(".codex (still a symlink)")
    return
  fi
  mkdir -p "$link"
  link_file "$link/config.toml" "$target/config.toml" ".codex/config.toml"
  install_generated_hook "$target/hooks.json" "$link/hooks.json" ".codex/hooks.json"
}

install_claude_portals() {
  mkdir -p "$ROOT/.claude"
  install_generated_hook "$CENTRAL/claude/settings.json" "$ROOT/.claude/settings.json" ".claude/settings.json"
  if [[ -f "$CENTRAL/claude/mcp.json" ]]; then
    link_file "$ROOT/.mcp.json" "$CENTRAL/claude/mcp.json" ".mcp.json"
  fi
  link_dir "$ROOT/.claude/agents" "$CENTRAL/claude/agents" ".claude/agents"
  link_dir "$ROOT/.claude/skills" "$CENTRAL/skills" ".claude/skills"
}

link_codex() {
  local link="$ROOT/.codex" target="$CENTRAL/codex"
  if [[ -L "$link" ]]; then
    local actual expected
    actual="$(link_target_abs "$link")"
    expected="$(comparable_path "$target")"
    if same_target "$actual" "$expected"; then
      rm "$link"
    else
      report_stale ".codex" "$link" "$actual" "$expected"
      return
    fi
  fi
  # Unix hook commands live in a real directory; never migrate or remove it.
  # install_generated_hook and link_file preserve conflicting user files.
  install_unix_codex_layout
}
for d in skills hooks scripts rules; do
  link_dir "$ROOT/.cursor/$d" "$CENTRAL/$d" ".cursor/$d"
done
install_generated_hook "$CENTRAL/hooks.json" "$ROOT/.cursor/hooks.json" ".cursor/hooks.json"
link_codex
install_claude_portals
if [[ -L "$ROOT/.trae/skills" ]]; then
  actual="$(link_target_abs "$ROOT/.trae/skills")"
  expected="$(comparable_path "$CENTRAL/skills")"
  if same_target "$actual" "$expected"; then
    echo "OK (linked): .trae/skills -> $actual"
  else
    report_stale ".trae/skills" "$ROOT/.trae/skills" "$actual" "$expected"
  fi
else
  if [[ -e "$ROOT/.trae/skills" ]]; then
    echo "CONFLICT: .trae/skills occupied by a real directory (old-version layout) - $ROOT/.trae/skills"
    CONFLICTS+=(".trae/skills (real dir: $ROOT/.trae/skills)")
  else
    mkdir -p "$ROOT/.trae"
    ln -s "$CENTRAL/skills" "$ROOT/.trae/skills"
    echo "linked: .trae/skills -> $CENTRAL/skills"
  fi
fi
if [[ -L "$ROOT/.trae/rules" ]]; then
  actual="$(link_target_abs "$ROOT/.trae/rules")"
  expected="$(comparable_path "$CENTRAL/rules")"
  if same_target "$actual" "$expected"; then
    echo "OK (linked): .trae/rules -> $actual"
  else
    report_stale ".trae/rules" "$ROOT/.trae/rules" "$actual" "$expected"
  fi
else
  if [[ -e "$ROOT/.trae/rules" ]]; then
    echo "CONFLICT: .trae/rules occupied by a real directory - $ROOT/.trae/rules"
    CONFLICTS+=(".trae/rules (real dir: $ROOT/.trae/rules)")
  else
    mkdir -p "$ROOT/.trae"
    ln -s "$CENTRAL/rules" "$ROOT/.trae/rules"
    echo "linked: .trae/rules -> $CENTRAL/rules"
  fi
fi
if (( ${#CONFLICTS[@]} > 0 )); then
  echo ""
  echo "=== 升级处理指引 ==="
  echo "以下位置被旧版真实目录/文件占据，脚本拒绝自动删除（防误删项目数据）："
  for c in "${CONFLICTS[@]}"; do echo "  - $c"; done
  echo ""
  echo "处理步骤："
  echo "1) 确认 .cursor/skills|hooks|scripts|rules 里没有项目自己放的文件（按设计只放技能内容）；"
  echo "2) 删除这些旧目录和旧的 .cursor/hooks.json；"
  echo "3) 项目状态文件（regression-index.yaml、lessons-*、pipeline-*.log、hooks-log/、tmp/、verify/）已自动迁入 .ai-gates/；保留、不要删：.cursor/project-context.md、mcp.json；"
  echo "4) 删除后重新运行本脚本。"
  echo "（.codex 旧真实目录：内容不同时先备份，确认后带 --accept-codex-migration 再换链接。）"
  exit 1
fi
echo "link-platform: all portals ready."
