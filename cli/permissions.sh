# shellcheck shell=bash
# cli/permissions.sh - pawl permissions and pawl allow-protected: what Claude may do, and approving changes to protected files.
# Sourced by pawl (after lib.sh and the helpers die/onoff/need); defines functions only.

# perm_summary: one line for the answers loaded by ac_load_permissions
perm_summary() {
  printf 'packages %s, network %s' "$([ "$PERMIT_INSTALL" = 0 ] && echo no || echo yes)" "$([ "$PERMIT_NETWORK" = 0 ] && echo no || echo yes)"
  [ -n "$PERMIT_COMMANDS" ] && printf ', always allowed: %s' "$PERMIT_COMMANDS"
  [ -n "$DENY_PATHS" ] && printf ', off limits: %s' "$DENY_PATHS"
  [ -n "$PERMS_ASKED" ] || printf ' (defaults, not asked yet)'
  echo
}

# ask_permissions <repo>: the short interview; answers go to ~/.pawl/repos/<folder>.env
ask_permissions() {
  local repo="$1" f a
  f="$(ac_repo_env_file "$repo")"
  ac_load_permissions "$repo"
  echo "Before the run: what may Claude do on its own in $(basename "$repo")? (Enter keeps the value in brackets)"
  printf '  Add packages (npm install, pip/uv add, cargo add, brew install ...)? [%s] ' "$([ "$PERMIT_INSTALL" = 0 ] && echo y/N || echo Y/n)"
  IFS= read -r a || a=""
  case "$a" in [yY]*) PERMIT_INSTALL=1 ;; [nN]*) PERMIT_INSTALL=0 ;; esac
  printf '  Use the network (web pages, web search, curl/wget)? [%s] ' "$([ "$PERMIT_NETWORK" = 0 ] && echo y/N || echo Y/n)"
  IFS= read -r a || a=""
  case "$a" in [yY]*) PERMIT_NETWORK=1 ;; [nN]*) PERMIT_NETWORK=0 ;; esac
  printf '  Commands it may always run, comma separated (e.g. make, docker compose; "-" for none) [%s] ' "${PERMIT_COMMANDS:-none}"
  IFS= read -r a || a=""
  case "$a" in '') ;; -|none) PERMIT_COMMANDS="" ;; *) PERMIT_COMMANDS="$a" ;; esac
  printf '  Folders or files in the repo it must not read or edit (e.g. data/private; "-" for none) [%s] ' "${DENY_PATHS:-none}"
  IFS= read -r a || a=""
  case "$a" in '') ;; -|none) DENY_PATHS="" ;; *) DENY_PATHS="$a" ;; esac
  PERMS_ASKED="$(date '+%Y-%m-%d')"
  ac_set_env_value "$f" PERMIT_INSTALL "$PERMIT_INSTALL"
  ac_set_env_value "$f" PERMIT_NETWORK "$PERMIT_NETWORK"
  ac_set_env_value "$f" PERMIT_COMMANDS "$PERMIT_COMMANDS"
  ac_set_env_value "$f" DENY_PATHS "$DENY_PATHS"
  ac_set_env_value "$f" PERMS_ASKED "$PERMS_ASKED"
  echo "Saved in $f: $(perm_summary)"
  echo "Anything not allowed is denied without asking, so the run never stops at a permission question for it."
}

cmd_permissions() {
  local repo_arg="" show=0 repo
  while [ $# -gt 0 ]; do
    case "$1" in
      --show) show=1; shift ;;
      -h|--help) help_for permissions; return 0 ;;
      -*) die "unknown option: $1 (see: pawl help permissions)" ;;
      *) repo_arg="$1"; shift ;;
    esac
  done
  repo="$(cd "${repo_arg:-.}" 2>/dev/null && pwd -P)" || die "directory not found: $repo_arg"
  if [ "$show" -eq 0 ]; then
    [ -t 0 ] || die "pawl permissions asks in a terminal; use --show to only print them."
    ask_permissions "$repo"
  else
    ac_load_permissions "$repo"
    echo "Permissions for $(basename "$repo"): $(perm_summary)"
  fi
  local tmp; tmp="$(mktemp -d)"
  ac_permission_rules "$repo" "$tmp" "$tmp/allow" "$tmp/deny"
  echo "Claude Code rules for the next run:"
  sed 's/^/  allow  /' "$tmp/allow"; sed 's/^/  deny   /' "$tmp/deny"
  rm -rf "$tmp"
  echo "A run already going keeps its rules; they apply from the next pawl start."
}

cmd_allow_protected() {
  local name="" list=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --list) list=1; shift ;;
      -h|--help) help_for allow-protected; return 0 ;;
      -*) die "unknown option: $1 (see: pawl help allow-protected)" ;;
      *) name="$1"; shift ;;
    esac
  done
  local s sd repo pending
  s="$(pick_session "$name")"
  sd="$AC_STATE_ROOT/$s"
  repo="$(session_repo "$s")"
  [ -n "$repo" ] && [ -d "$repo" ] || die "repo of $s not found."
  pending="$( cd "$repo" && ac_load_repo_env "$repo" "$s" && PROTECTED_MODE=block ac_protected_scan "$sd" > "$sd/protected.txt" \
              && ac_protected_pending "$sd/protected.txt" "$sd/protected-allowed" )"
  if [ -z "$pending" ]; then
    rm -f "$sd/protected-blocked"
    echo "Nothing is waiting for approval in $s."
    return 0
  fi
  echo "Protected changes in $s ($repo):"
  printf '%s\n' "$pending" | while IFS='	' read -r _ pk pp _; do echo "  $pp: $(ac_protected_label "$pk")"; done
  if [ "$list" -eq 1 ]; then echo "Allow them with: pawl allow-protected $s"; return 0; fi
  printf '%s\n' "$pending" | sed 's/^block	//' >> "$sd/protected-allowed"
  rm -f "$sd/protected-blocked"
  echo 0 > "$sd/hook-blocks"
  printf '%s %s\n' "$(ac_now)" "Protected changes allowed by the user: $(printf '%s\n' "$pending" | cut -f3 | paste -sd' ' -)" >> "$sd/watchdog.log"
  echo "Allowed. A later change to these files needs a new approval."
  if tmux has-session -t "=$s" 2>/dev/null; then
    tmux send-keys -t "=$s:" -l "The human allowed your changes to these protected files: $(printf '%s\n' "$pending" | cut -f3 | paste -sd, - | sed 's/,/, /g'). Carry on with the goal." 2>/dev/null \
      && sleep 0.3 && tmux send-keys -t "=$s:" Enter 2>/dev/null && echo "Told Claude to carry on."
  fi
}
