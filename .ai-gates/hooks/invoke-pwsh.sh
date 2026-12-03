#!/bin/sh
# Find PowerShell 7 and run one .ps1 hook. This file is not a gate.
# Usage: /bin/sh invoke-pwsh.sh <script.ps1> [args...]
# Missing pwsh exits 127. Callers keep failClosed false, so a missing
# interpreter does not become a successful wiring.

set -eu

if [ "$#" -lt 1 ]; then
  echo "ai-gates: invoke-pwsh.sh needs the .ps1 path. Machine hooks are unwired." >&2
  exit 127
fi

script=$1
shift

pwsh_bin=""
if [ -n "${AI_GATES_PWSH:-}" ]; then
  if [ -x "$AI_GATES_PWSH" ]; then
    pwsh_bin=$AI_GATES_PWSH
  else
    echo "ai-gates: AI_GATES_PWSH is not executable ($AI_GATES_PWSH). Machine hooks are unwired." >&2
    exit 127
  fi
fi

if [ -z "$pwsh_bin" ]; then
  if command -v pwsh >/dev/null 2>&1; then
    pwsh_bin=$(command -v pwsh)
  fi
fi

if [ -z "$pwsh_bin" ]; then
  home=${HOME:-}
  for candidate in \
    /opt/homebrew/bin/pwsh \
    /usr/local/bin/pwsh \
    /usr/local/microsoft/powershell/7/pwsh \
    /usr/bin/pwsh \
    "$home/.local/bin/pwsh"
  do
    if [ -n "$candidate" ] && [ -x "$candidate" ]; then
      pwsh_bin=$candidate
      break
    fi
  done
fi

if [ -z "$pwsh_bin" ]; then
  echo "ai-gates: PowerShell 7 (pwsh) was not found. Install pwsh 7 and re-run link-platform. Machine hooks are unwired; do not treat this as wired." >&2
  exit 127
fi

exec "$pwsh_bin" -NoProfile -ExecutionPolicy Bypass -File "$script" "$@"
