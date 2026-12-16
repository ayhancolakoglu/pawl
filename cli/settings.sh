# shellcheck shell=bash
# cli/settings.sh - pawl set and pawl config: change and show reviewer and auto-push settings.
# Sourced by pawl (after lib.sh and the helpers die/onoff/need); defines functions only.

cmd_set() {
  local key="" scope="" target="" runonly=0 vals=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --session|--repo)
        [ $# -ge 2 ] || die "$1 requires a value (see: pawl help set)"
        [ -z "$scope" ] || die "use only one of --session, --repo, --global"
        scope="${1#--}"; target="$2"; shift 2; continue ;;
      --global) [ -z "$scope" ] || die "use only one of --session, --repo, --global"; scope=global ;;
      --run-only) runonly=1 ;;
      -h|--help) help_for set; return 0 ;;
      -*) die "unknown option: $1 (see: pawl help set)" ;;
      *) if [ -z "$key" ]; then key="$1"; else vals="$vals $1"; fi ;;
    esac
    shift
  done
  vals="${vals# }"
  case "$key" in
    reviewer|reviewers) key=REVIEWER ;;
    auto-push|autopush|push) key=AUTO_PUSH ;;
    '') help_for set; exit 1 ;;
    *) die "unknown setting: $key (reviewer, auto-push)" ;;
  esac
  [ -n "$vals" ] || die "missing value (see: pawl help set)"

  # Where to save it
  local s="" repo="" n running
  if [ -z "$scope" ]; then
    running="$(list_sessions)"
    n="$(printf '%s' "$running" | grep -c . || true)"
    if [ "$n" -eq 1 ]; then scope=session; target="$running"
    elif [ "$n" -gt 1 ]; then die "several runs are active ($(printf '%s' "$running" | tr '\n' ' ')): add --session NAME, or --global for the default."
    else scope=global; fi
  fi
  case "$scope" in
    session)
      s="$(session_of "$target")"
      [ -d "$AC_STATE_ROOT/$s" ] || tmux has-session -t "=$s" 2>/dev/null || die "no run named $s (see: pawl status)."
      repo="$(session_repo "$s")" ;;
    repo)
      if [ -d "$target" ]; then repo="$(cd "$target" && pwd -P)"; else repo="$target"; fi ;;
    global) [ "$runonly" -eq 0 ] || die "--run-only only goes with a run (--session)." ;;
  esac
  [ "$scope" = session ] || [ "$runonly" -eq 0 ] || die "--run-only only goes with a run (--session)."

  # The current value in that scope (for "reviewer 2 codex")
  local cur value
  case "$scope" in
    session) cur="$(effective_settings "$s" "$repo" | sed -n 1p)" ;;
    repo) cur="$(effective_settings "" "$repo" | sed -n 1p)"
          [ -d "$repo" ] || cur="$( (unset AC_REVIEWER; ac_load_config; ac_read_env_file "$AC_HOME/repos/$(basename "$repo").env" REVIEWER; echo "$REVIEWER") )" ;;
    global) cur="$( (unset AC_REVIEWER; ac_load_config; echo "$REVIEWER") )" ;;
  esac
  if [ "$key" = REVIEWER ]; then
    set -- $vals
    if [ $# -eq 2 ] && case "$1" in *[!0-9]*) false ;; *) true ;; esac; then
      value="$(ac_reviewer_set_slot "$cur" "$1" "$2")" || die "invalid reviewer: $2 (agy, codex, claude or none)"
    elif [ $# -ge 1 ]; then
      value="$(ac_reviewer_canon "$vals")" || die "invalid reviewer: $vals (agy, codex, claude, both, none or a list such as agy,codex)"
    fi
  else
    value="$(ac_bool "$vals")" || die "auto-push: use on or off"
  fi

  local label shown repofile
  if [ "$key" = REVIEWER ]; then label="Reviewer"; shown="$value"; else label="Auto-push"; shown="$(onoff "$value")"; fi
  case "$scope" in
    global)
      [ -f "$AC_HOME/config.env" ] || { mkdir -p "$AC_HOME"; : > "$AC_HOME/config.env"; chmod 600 "$AC_HOME/config.env"; }
      ac_set_env_value "$AC_HOME/config.env" "$key" "$value"
      echo "$label: $shown (default for new runs, saved in $AC_HOME/config.env)" ;;
    repo)
      repofile="$(ac_repo_env_file "$repo")"
      ac_set_env_value "$repofile" "$key" "$value"
      echo "$label: $shown for $(basename "$repo") (saved in $repofile)" ;;
    session)
      ac_set_env_value "$AC_STATE_ROOT/$s/settings.env" "$key" "$value"
      printf '%s %s\n' "$(ac_now)" "Setting changed: $label $shown" >> "$AC_STATE_ROOT/$s/watchdog.log"
      echo "$label: $shown for $s (applies from its next check on)"
      if [ "$runonly" -eq 0 ] && [ -n "$repo" ]; then
        repofile="$(ac_repo_env_file "$repo")"
        ac_set_env_value "$repofile" "$key" "$value"
        echo "  also saved as the default for $(basename "$repo") ($repofile)"
      fi ;;
  esac
}

cmd_config() {
  local f
  case "${1:-}" in
    --check)
      local repo
      repo="${2:-}"
      if [ -z "$repo" ] && git rev-parse --is-inside-work-tree >/dev/null 2>&1; then repo="$(git rev-parse --show-toplevel)"; fi
      [ -z "$repo" ] || repo="$(cd "$repo" 2>/dev/null && pwd -P)" || die "directory not found: $2"
      if ac_check_config "$repo"; then
        echo "Settings OK: $AC_HOME/config.env${repo:+, $(ac_repo_env_file "$repo"), $(ac_repo_settings_file "$repo")}"
        return 0
      fi
      return 1 ;;
    -h|--help) help_for config; return 0 ;;
    '') ;;
    *) die "unknown option: $1 (see: pawl help config)" ;;
  esac
  echo "Global defaults: $AC_HOME/config.env$([ -f "$AC_HOME/config.env" ] || echo ' (missing, run install.sh)')"
  echo "  reviewer=$(ac_reviewer_canon "$REVIEWER" 2>/dev/null || echo "$REVIEWER")  auto-push=$(onoff "$AUTO_PUSH")  mode=$PERMISSION_MODE  ntfy=$([ -n "$NTFY_TOPIC" ] && echo on || echo off)"
  echo "  watchdog every ${WATCHDOG_INTERVAL}s, stall after ${STALL_MINUTES} min, max ${MAX_HOOK_BLOCKS} check / ${MAX_REVIEW_BLOCKS} review blocks, reviewer timeout ${REVIEW_TIMEOUT}s, CI wait ${CI_TIMEOUT}s, Stop hook ${HOOK_TIMEOUT}s"
  echo "Per-repo defaults: $AC_HOME/repos/<folder>.env (and <repo>/.pawl.env)"
  for f in "$AC_HOME"/repos/*.env; do
    [ -f "$f" ] || continue
    echo "  $(basename "$f" .env): $(grep -E '^[A-Z_]+=' "$f" | grep -Ev '^(VERIFY_CMD|ALLOW_REGEX|FORBIDDEN_REGEX)=' | tr '\n' ' ')$(grep -qE '^(VERIFY_CMD|ALLOW_REGEX|FORBIDDEN_REGEX)=' "$f" && echo '+ check rules')"
  done
  echo "Change with: pawl set reviewer agy,codex | set auto-push on  [--global | --repo DIR | --session NAME]"
}
