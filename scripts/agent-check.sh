#!/bin/bash
# scripts/agent-check.sh - the checks from AGENTS.md, run by Claude Code's Stop hook when an agent works
# on pawl itself (.claude/settings.json). It blocks the agent from finishing until they pass.
#
#   scripts/agent-check.sh                  Stop hook mode: reads the hook JSON on stdin; on failure prints
#                                           {"decision":"block","reason":...} so Claude keeps working
#   scripts/agent-check.sh --plan [file...] print the checks that would run for these changed files
#                                           (default: the files changed against origin/main)
#
# What runs depends on what changed (same rule as CI, scripts/ci-changes.sh):
#   always       ShellCheck (same flags as CI), tests/tooling.sh
#   code         tests/smoke.sh
#   tui/         rebuild the dashboard and fail if tui/dist changed
# A passing state is remembered (by fingerprint of HEAD and the working tree), so a stop without new
# changes costs nothing. Inside a pawl run (AC_SESSION set) it does nothing: that run's own Stop hook
# runs VERIFY_CMD (see docs/dogfooding.md). After MAX_BLOCKS blocks in a row it lets the agent stop
# with a warning instead of looping forever.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$ROOT" || exit 0
MAX_BLOCKS="${PAWL_AGENT_CHECK_MAX_BLOCKS:-3}"

changed_files() {
  local base
  base="$(git merge-base HEAD origin/main 2>/dev/null || git rev-parse HEAD 2>/dev/null)"
  { git -c core.quotepath=off diff --name-only "$base" 2>/dev/null
    git -c core.quotepath=off ls-files --others --exclude-standard 2>/dev/null; } | sort -u
}

# plan <file>...: one check name per line
plan() {
  [ "$#" -gt 0 ] || return 0
  echo shellcheck
  echo tooling
  if [ "$(bash "$ROOT/scripts/ci-changes.sh" --files "$@")" = true ]; then echo smoke; fi
  if grep -q '^tui/' < <(printf '%s\n' "$@"); then echo tui-dist; fi
}

run_check() { # <name>: runs one check, output to stdout
  case "$1" in
    shellcheck)
      if ! command -v shellcheck >/dev/null 2>&1; then echo "shellcheck is not installed (CI uses 0.12.0)"; return 1; fi
      shellcheck -S warning -s bash pawl auto-claude ./*.sh cli/*.sh scripts/*.sh tests/tooling.sh ;;
    tooling) bash tests/tooling.sh ;;
    smoke) bash tests/smoke.sh ;;
    tui-dist)
      if [ ! -d tui/node_modules ]; then echo "tui/node_modules missing: run 'cd tui && npm ci' first"; return 1; fi
      local before after
      before="$(find tui/dist -type f -exec cat {} + 2>/dev/null | cksum)"
      ( cd tui && npm run --silent build ) || return 1
      after="$(find tui/dist -type f -exec cat {} + 2>/dev/null | cksum)"
      [ "$before" = "$after" ] || { echo "tui/dist was out of date and has been rebuilt: commit tui/dist with the source"; return 1; } ;;
  esac
}

if [ "${1:-}" = "--plan" ]; then
  shift
  if [ "$#" -eq 0 ]; then
    files=()
    while IFS= read -r f; do [ -n "$f" ] && files+=("$f"); done < <(changed_files)
    set -- ${files[@]+"${files[@]}"}
  fi
  plan "$@"
  exit 0
fi

# ---- Stop hook mode ------------------------------------------------------------------------------
cat >/dev/null   # the hook JSON is not needed
[ -z "${AC_SESSION:-}" ] || exit 0

block() { # <reason>: JSON for Claude Code on stdout, exit 0
  printf '%s' "$1" | perl -MJSON::PP -e 'local $/; binmode(STDIN, ":encoding(UTF-8)"); print JSON::PP->new->utf8->encode({decision => "block", reason => scalar <STDIN>})'
  exit 0
}
warn_stop() { # <message>: let the agent stop, but show the message
  printf '%s' "$1" | perl -MJSON::PP -e 'local $/; binmode(STDIN, ":encoding(UTF-8)"); print JSON::PP->new->utf8->encode({systemMessage => scalar <STDIN>})'
  exit 0
}

GD="$(git rev-parse --git-path pawl-agent-check 2>/dev/null)" || exit 0
mkdir -p "$GD"
FILES=()
while IFS= read -r f; do [ -n "$f" ] && FILES+=("$f"); done < <(changed_files)
[ "${#FILES[@]}" -gt 0 ] || exit 0
# (new files count with their content, so editing one runs the checks again)
FP="$( { git rev-parse HEAD; git status --porcelain; git diff HEAD
         git ls-files -z --others --exclude-standard | xargs -0 cat; } 2>/dev/null | cksum)"
[ "$FP" != "$(cat "$GD/ok" 2>/dev/null)" ] || exit 0

FAILED=""; OUT=""
for c in $(plan "${FILES[@]}"); do
  if ! o="$(run_check "$c" 2>&1)"; then
    FAILED="$FAILED $c"
    OUT="$OUT
--- $c (last 30 lines) ---
$(printf '%s\n' "$o" | tail -n 30)"
  fi
done

if [ -z "$FAILED" ]; then
  printf '%s\n' "$FP" > "$GD/ok"; echo 0 > "$GD/blocks"
  exit 0
fi
n="$(cat "$GD/blocks" 2>/dev/null || echo 0)"; case "$n" in ''|*[!0-9]*) n=0 ;; esac
n=$((n + 1)); echo "$n" > "$GD/blocks"
if [ "$n" -gt "$MAX_BLOCKS" ]; then
  echo 0 > "$GD/blocks"
  warn_stop "pawl checks still failing after $MAX_BLOCKS attempts:$FAILED. Not done: say so in your summary."
fi
block "The checks from AGENTS.md failed:$FAILED. Fix them before you finish (do not weaken or skip a check).$OUT"
