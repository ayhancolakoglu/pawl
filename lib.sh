#!/bin/bash
# lib.sh - shared helper functions for pawl (loaded via "source").
# Compatible with Bash 3.2 (the default Bash on macOS).

# Home of settings and run state: $PAWL_HOME, else ~/.pawl. Installs from before the rename keep
# working from ~/.auto-claude until install.sh moves them.
if [ -z "${AC_HOME:-}" ]; then
  if [ -n "${PAWL_HOME:-}" ]; then AC_HOME="$PAWL_HOME"
  elif [ ! -e "$HOME/.pawl" ] && [ -d "$HOME/.auto-claude" ]; then AC_HOME="$HOME/.auto-claude"
  else AC_HOME="$HOME/.pawl"; fi
fi
AC_STATE_ROOT="$AC_HOME/state"
# shellcheck disable=SC2034  # used by the scripts that source this file
AC_VERSION="0.2.0"
# Directory of these scripts (used for calls between scripts)
# shellcheck disable=SC2034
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

# Values set by "pawl start" via the environment win over config.env and the per-repo files.
ac_apply_env_overrides() {
  if [ -n "${AC_REVIEWER:-}" ]; then REVIEWER="$AC_REVIEWER"; fi
  if [ -n "${AC_AUTO_PUSH:-}" ]; then AUTO_PUSH="$AC_AUTO_PUSH"; fi
}

# Settings changed for a running session ("pawl set ..." or /reviewer, /auto-push in the dashboard)
# live in state/<session>/settings.env and win over everything else. Only REVIEWER and AUTO_PUSH are read.
ac_apply_session_settings() { # <session>
  local file="$AC_STATE_ROOT/$1/settings.env"
  [ -n "$1" ] && [ -f "$file" ] || return 0
  ac_read_env_file "$file" REVIEWER AUTO_PUSH
}

# ac_read_env_file <file> <allowed keys...>: reads KEY=VALUE lines without sourcing the file.
ac_read_env_file() {
  local file="$1" line key val k
  shift
  [ -f "$file" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ''|\#*) continue ;; esac
    case "$line" in *=*) ;; *) continue ;; esac
    key="${line%%=*}"
    val="${line#*=}"
    val="${val#\"}"; val="${val%\"}"; val="${val#\'}"; val="${val%\'}"
    for k in "$@"; do
      if [ "$key" = "$k" ]; then printf -v "$key" '%s' "$val"; fi
    done
  done < "$file"
}

# ac_set_env_value <file> <KEY> <value>: sets KEY="value" in a settings file (creates it if needed),
# replacing an existing KEY= line and keeping everything else (comments included).
ac_set_env_value() {
  local file="$1" key="$2" val="$3" tmp
  mkdir -p "$(dirname "$file")"
  tmp="$file.tmp.$$"
  if [ -f "$file" ]; then
    grep -v "^$key=" "$file" > "$tmp" || true
  else
    : > "$tmp"
  fi
  printf '%s="%s"\n' "$key" "$val" >> "$tmp"
  if [ -f "$file" ]; then chmod --reference="$file" "$tmp" 2>/dev/null || chmod "$(ac_file_mode "$file")" "$tmp" 2>/dev/null || true; fi
  mv "$tmp" "$file"
}
ac_file_mode() { stat -f '%Lp' "$1" 2>/dev/null || stat -c '%a' "$1" 2>/dev/null || echo 600; }

# ---------------------------------------------------------------------------------------------------
# Reviewers. REVIEWER is an ordered list: "none", "agy", "codex", "agy,codex" (run in this order) ...
# "both" is kept as a shorthand for "agy,codex". Known reviewers: AC_KNOWN_REVIEWERS.
# ---------------------------------------------------------------------------------------------------
AC_KNOWN_REVIEWERS="agy codex"

# ac_reviewer_list <value>: prints the reviewers one per line (nothing for none), or fails on an unknown name.
ac_reviewer_list() {
  local v r seen=" " out=""
  v="$(printf '%s' "${1:-none}" | tr 'A-Z,+' 'a-z  ')"
  for r in $v; do
    case "$r" in
      none|off|'') continue ;;
      both) r="agy codex" ;;
    esac
    for x in $r; do
      case " $AC_KNOWN_REVIEWERS " in *" $x "*) ;; *) return 1 ;; esac
      case "$seen" in *" $x "*) continue ;; esac
      seen="$seen$x "; out="$out$x
"
    done
  done
  printf '%s' "$out"
}

# ac_reviewer_canon <value>: canonical form ("none", "agy", "codex,agy" ...); fails on an unknown name.
ac_reviewer_canon() {
  local l
  l="$(ac_reviewer_list "$1")" || return 1
  if [ -z "$l" ]; then echo none; else printf '%s' "$l" | paste -sd, -; fi
}

# ac_reviewer_set_slot <current> <slot> <name|none>: sets reviewer slot N (1-based). If the name is in
# another slot already, the two swap places; "none" clears the slot; a slot past the end appends.
ac_reviewer_set_slot() {
  local slot="$2" name="$3" r i n=0 old=0 displaced="" out=""
  local cur
  cur="$(ac_reviewer_list "$1")" || return 1
  case "$slot" in ''|*[!0-9]*|0) return 1 ;; esac
  case "$name" in none|off) name="" ;; *) [ "$(ac_reviewer_list "$name" | wc -l | tr -d ' ')" = 1 ] || return 1 ;; esac
  for r in $cur; do
    n=$((n + 1))
    [ "$r" = "$name" ] && old=$n
    [ "$n" -eq "$slot" ] && displaced="$r"
  done
  i=0
  for r in $cur; do
    i=$((i + 1))
    if [ "$i" -eq "$slot" ]; then out="$out $name"
    elif [ "$i" -eq "$old" ]; then out="$out $displaced"
    else out="$out $r"; fi
  done
  [ "$slot" -gt "$n" ] && out="$out $name"
  ac_reviewer_canon "$out"
}

# ac_bool <value>: prints 1 or 0 for on/off style values, fails otherwise.
ac_bool() {
  case "$(printf '%s' "$1" | tr 'A-Z' 'a-z')" in
    1|on|yes|true|enable|enabled) echo 1 ;;
    0|off|no|false|disable|disabled) echo 0 ;;
    *) return 1 ;;
  esac
}

# Reads optional per-repo settings. The files are NOT sourced; only a whitelist
# of KEY=VALUE lines is read. Sources (later ones win):
#   1. <repo>/.pawl.env
#   2. ~/.pawl/repos/<folder-name>.env   (outside the repo, nothing needed inside it)
# ac_load_repo_env <repo> [session]: inside an pawl run, (1) is read from the copy that
# "pawl start" froze in state/<session>/repo-env.start, so Claude cannot weaken its own checks
# (VERIFY_CMD, REVIEWER=none, MAX_HOOK_BLOCKS=0 ...) by editing .pawl.env during the run.
ac_load_repo_env() {
  local repo="$1" session="${2:-}" file inrepo
  inrepo="$(ac_repo_settings_file "$repo")"
  if [ -n "$session" ] && [ -f "$AC_STATE_ROOT/$session/repo-env.start" ]; then
    inrepo="$AC_STATE_ROOT/$session/repo-env.start"
  fi
  for file in "$inrepo" "$(ac_repo_env_file "$repo")"; do
    ac_read_env_file "$file" VERIFY_CMD ALLOW_REGEX FORBIDDEN_REGEX REVIEWER AUTO_PUSH MAX_HOOK_BLOCKS MAX_REVIEW_BLOCKS
  done
  ac_apply_env_overrides
  ac_apply_session_settings "$session"
}

# <repo>/.pawl.env, or <repo>/.auto-claude.env from before the rename
ac_repo_settings_file() {
  if [ ! -f "$1/.pawl.env" ] && [ -f "$1/.auto-claude.env" ]; then printf '%s\n' "$1/.auto-claude.env"
  else printf '%s\n' "$1/.pawl.env"; fi
}

# Run names: tmux sessions "pawl-<name>"; runs started before the rename are "ac-<name>".
# shellcheck disable=SC2034  # used by pawl
ac_session_re='^(pawl|ac)-'

# ~/.pawl/repos/<folder-name>.env for a repo path
ac_repo_env_file() { printf '%s/repos/%s.env\n' "$AC_HOME" "$(basename "$1")"; }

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

# Session base: the commit HEAD pointed to when "pawl start" ran (state/<session>/base-sha).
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
