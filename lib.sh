#!/bin/bash
# lib.sh - gemeinsame Hilfsfunktionen für auto-claude (wird per "source" geladen).
# Bash-3.2-kompatibel (macOS-Standard-Bash).

AC_HOME="${AC_HOME:-$HOME/.auto-claude}"
AC_STATE_ROOT="$AC_HOME/state"
# Ordner dieser Skripte (für Aufrufe zwischen den Skripten)
AC_BIN_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Werkzeuge liegen je nach Installation hier (tmux/gh über Homebrew, claude/codex/uv in ~/.local/bin).
export PATH="$PATH:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$HOME/.cargo/bin"

# Lädt config.env und wendet Überschreibungen aus Umgebungsvariablen (AC_REVIEWER, AC_AUTO_PUSH) an.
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

# Werte, die auto-claude start per Umgebung setzt, gewinnen immer.
ac_apply_env_overrides() {
  if [ -n "${AC_REVIEWER:-}" ]; then REVIEWER="$AC_REVIEWER"; fi
  if [ -n "${AC_AUTO_PUSH:-}" ]; then AUTO_PUSH="$AC_AUTO_PUSH"; fi
}

# Liest optionale Repo-Einstellungen. Es wird NICHT gesourct, sondern nur eine Whitelist
# an KEY=VALUE-Zeilen gelesen. Quellen (spätere gewinnen):
#   1. <repo>/.auto-claude.env
#   2. ~/.auto-claude/repos/<ordnername>.env   (außerhalb des Repos, nichts im Kundenrepo nötig)
ac_load_repo_env() {
  local repo="$1" base file line key val
  base="$(basename "$repo")"
  for file in "$repo/.auto-claude.env" "$AC_HOME/repos/$base.env"; do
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

# Führt einen Befehl mit Zeitlimit aus (macOS hat kein "timeout"). Aufruf: ac_run_timeout 60 cmd args...
ac_run_timeout() {
  local secs="$1"; shift
  perl -e 'alarm shift @ARGV; exec @ARGV or die "exec fehlgeschlagen: $!\n"' "$secs" "$@"
}

# Fingerabdruck des Repo-Zustands (HEAD + Status + Diff), um unnötige Wiederholungen zu vermeiden.
ac_fingerprint() {
  ( cd "$1" 2>/dev/null && {
      git rev-parse HEAD 2>/dev/null
      git status --porcelain --untracked-files=all 2>/dev/null
      git diff HEAD 2>/dev/null | shasum
    } | shasum | cut -d' ' -f1 )
}

ac_sanitize_name() { printf '%s' "$1" | tr -c 'A-Za-z0-9_-' '-' | sed 's/--*/-/g; s/^-//; s/-$//'; }
ac_now() { date '+%Y-%m-%d %H:%M:%S'; }
