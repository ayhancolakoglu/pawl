#!/bin/bash
# lib.sh - shared helper functions for auto-claude (loaded via "source").
# Compatible with Bash 3.2 (the default Bash on macOS).

AC_HOME="${AC_HOME:-$HOME/.auto-claude}"
AC_STATE_ROOT="$AC_HOME/state"
# Directory of these scripts (used for calls between scripts)
AC_BIN_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Tools may live in any of these locations (tmux/gh via Homebrew, claude/codex/uv in ~/.local/bin).
export PATH="$PATH:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$HOME/.cargo/bin"

# Loads config.env and applies overrides from environment variables (AC_REVIEWER, AC_AUTO_PUSH).
ac_load_config() {
  if [ -f "$AC_HOME/config.env" ]; then
    # shellcheck disable=SC1091
    . "$AC_HOME/config.env"
  fi
  NTFY_TOPIC="${NTFY_TOPIC:-}"
  REVIEWER="${REVIEWER:-none}"
  AUTO_PUSH="${AUTO_PUSH:-0}"
  WATCHDOG_INTERVAL="${WATCHDOG_INTERVAL:-120}"
  STALL_MINUTES="${STALL_MINUTES:-25}"
  MAX_HOOK_BLOCKS="${MAX_HOOK_BLOCKS:-5}"
  MAX_REVIEW_BLOCKS="${MAX_REVIEW_BLOCKS:-2}"
  REVIEW_TIMEOUT="${REVIEW_TIMEOUT:-600}"
  PERMISSION_MODE="${PERMISSION_MODE:-auto}"
  VERIFY_CMD="${VERIFY_CMD:-}"
  ALLOW_REGEX="${ALLOW_REGEX:-}"
  FORBIDDEN_REGEX="${FORBIDDEN_REGEX:-}"
  ac_apply_env_overrides
}

# Values set by "auto-claude start" via the environment always win.
ac_apply_env_overrides() {
  if [ -n "${AC_REVIEWER:-}" ]; then REVIEWER="$AC_REVIEWER"; fi
  if [ -n "${AC_AUTO_PUSH:-}" ]; then AUTO_PUSH="$AC_AUTO_PUSH"; fi
}

# Reads optional per-repo settings. The files are NOT sourced; only a whitelist
# of KEY=VALUE lines is read. Sources (later ones win):
#   1. <repo>/.auto-claude.env
#   2. ~/.auto-claude/repos/<folder-name>.env   (outside the repo, nothing needed inside it)
# ac_load_repo_env <repo> [session]: inside an auto-claude run, (1) is read from the copy that
# "auto-claude start" froze in state/<session>/repo-env.start, so Claude cannot weaken its own checks
# (VERIFY_CMD, REVIEWER=none, MAX_HOOK_BLOCKS=0 ...) by editing .auto-claude.env during the run.
ac_load_repo_env() {
  local repo="$1" session="${2:-}" base file line key val inrepo
  base="$(basename "$repo")"
  inrepo="$repo/.auto-claude.env"
  if [ -n "$session" ] && [ -f "$AC_STATE_ROOT/$session/repo-env.start" ]; then
    inrepo="$AC_STATE_ROOT/$session/repo-env.start"
  fi
  for file in "$inrepo" "$AC_HOME/repos/$base.env"; do
    [ -f "$file" ] || continue
    while IFS= read -r line || [ -n "$line" ]; do
      case "$line" in ''|\#*) continue ;; esac
      case "$line" in *=*) ;; *) continue ;; esac
      key="${line%%=*}"
      val="${line#*=}"
      val="${val#\"}"; val="${val%\"}"; val="${val#\'}"; val="${val%\'}"
      case "$key" in
        VERIFY_CMD|ALLOW_REGEX|FORBIDDEN_REGEX|REVIEWER|AUTO_PUSH|MAX_HOOK_BLOCKS|MAX_REVIEW_BLOCKS)
          printf -v "$key" '%s' "$val" ;;
      esac
    done < "$file"
  done
  ac_apply_env_overrides
}

# Runs a command with a time limit (macOS has no "timeout"). Usage: ac_run_timeout 60 cmd args...
ac_run_timeout() {
  local secs="$1"; shift
  perl -e 'alarm shift @ARGV; exec @ARGV or die "exec failed: $!\n"' "$secs" "$@"
}

# SHA-1 of stdin: shasum (macOS, most Linux) or sha1sum (coreutils) as a fallback.
ac_sha() { if command -v shasum >/dev/null 2>&1; then shasum; else sha1sum; fi; }

# Fingerprint of the repo state (HEAD + status + diff) to avoid unnecessary repeated work.
ac_fingerprint() {
  ( cd "$1" 2>/dev/null && {
      git rev-parse HEAD 2>/dev/null
      git status --porcelain --untracked-files=all 2>/dev/null
      git diff HEAD 2>/dev/null | ac_sha
    } | ac_sha | cut -d' ' -f1 )
}

# Session base: the commit HEAD pointed to when "auto-claude start" ran (state/<session>/base-sha).
# "root" means the repo had no commits yet. verify.sh and review.sh compare against it so that every
# commit made during the session is covered, not only the last one or the uncommitted changes.
# ac_session_base <state-dir>: prints a tree-ish to diff against, or nothing if unknown (run inside the repo).
ac_session_base() {
  local b
  b="$(cat "$1/base-sha" 2>/dev/null || true)"
  case "$b" in
    '') return 0 ;;
    root) git hash-object -t tree /dev/null ;;
    *) if git cat-file -e "$b^{commit}" 2>/dev/null; then printf '%s\n' "$b"; fi ;;
  esac
}
# ac_session_log_range <state-dir>: rev range of the commits made during the session, or nothing.
ac_session_log_range() {
  local b
  b="$(cat "$1/base-sha" 2>/dev/null || true)"
  git rev-parse --verify -q HEAD >/dev/null 2>&1 || return 0
  case "$b" in
    '') return 0 ;;
    root) printf 'HEAD\n' ;;
    *) if git cat-file -e "$b^{commit}" 2>/dev/null; then printf '%s..HEAD\n' "$b"; fi ;;
  esac
}

ac_sanitize_name() { printf '%s' "$1" | tr -c 'A-Za-z0-9_-' '-' | sed 's/--*/-/g; s/^-//; s/-$//'; }
ac_now() { date '+%Y-%m-%d %H:%M:%S'; }
