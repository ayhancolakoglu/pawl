# shellcheck shell=bash
# cli/watch.sh - Watching a run: pawl attach, ui, status and send.
# Sourced by pawl (after lib.sh and the helpers die/onoff/need); defines functions only.

cmd_attach() {
  need tmux "Install it with: $(ac_pkg_hint tmux)"
  local s; s="$(pick_session "${1:-}")"
  # "pawl ui" may have fitted the window to its panel; let tmux size it for this terminal again
  tmux set-option -w -u -t "=$s:" window-size 2>/dev/null || true
  leave_key "$s"
  echo "Attaching to $s. Press Ctrl+Q to leave again (the run keeps going)."
  sleep 1
  exec tmux attach -t "=$s"
}

cmd_ui() {
  need node "The dashboard needs Node.js 20 or newer (https://nodejs.org or: $(ac_pkg_hint node))."
  local major
  major="$(node -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo 0)"
  [ "$major" -ge 20 ] 2>/dev/null || die "the dashboard needs Node.js 20 or newer (found $(node --version 2>/dev/null))."
  [ -f "$HERE/tui/dist/pawl-ui.mjs" ] || die "tui/dist/pawl-ui.mjs is missing. Run install.sh again or 'git pull' in your pawl clone."
  AC_HOME="$AC_HOME" AC_LIB="$HERE/lib.sh" AC_CLI="$HERE/pawl" exec node "$HERE/tui/dist/pawl-ui.mjs" "$@"
}

cmd_status() {
  echo "Defaults: reviewer=$(ac_reviewer_canon "$REVIEWER" 2>/dev/null || echo "$REVIEWER")  auto-push=$(onoff "$AUTO_PUSH")  mode=$PERMISSION_MODE  ntfy=$([ -n "$NTFY_TOPIC" ] && echo on || echo off)"
  if ! command -v tmux >/dev/null 2>&1; then echo "tmux is missing ($(ac_pkg_hint tmux))."; return 0; fi
  local s sd repo eff
  local any=0
  for s in $(list_sessions); do
    any=1; sd="$AC_STATE_ROOT/$s"
    repo="$(session_repo "$s")"
    eff="$(effective_settings "$s" "$repo")"
    echo "- $s  ($repo)"
    [ -f "$sd/run-state" ] && echo "    State: $(cut -f1 "$sd/run-state")$(cut -f3 "$sd/run-state" | sed 's/^./ (&/; s/.$/&)/') since $(cut -f2 "$sd/run-state")"
    [ -s "$sd/prompt.txt" ] && echo "    Goal: $(sed '1s|^/goal ||' "$sd/prompt.txt" | tr '\n' ' ' | sed 's/ *$//')"
    echo "    Reviewer: $(printf '%s\n' "$eff" | sed -n 1p)   Auto-push: $(push_state "$(printf '%s\n' "$eff" | sed -n 2p)" "$repo")"
    if watchdog_pid_alive "$sd"; then echo "    Watchdog: running"; else echo "    Watchdog: OFF"; fi
    if [ -f "$sd/last-verify.log" ]; then echo "    Last check: $(grep -E '^RESULT' "$sd/last-verify.log" | tail -n 1) ($(date -r "$sd/last-verify.log" '+%Y-%m-%d %H:%M'))"; else echo "    Last check: none yet"; fi
    echo "    Hook blocks: $(cat "$sd/hook-blocks" 2>/dev/null || echo 0)/$MAX_HOOK_BLOCKS"
    if [ -f "$sd/hook-running" ]; then echo "    Stop hook: running since $(cat "$sd/hook-running")"
    elif grep -q '^aborted' "$sd/hook-last" 2>/dev/null; then echo "    Stop hook: last one ABORTED ($(cut -d' ' -f2- "$sd/hook-last")), not counted"; fi
    [ -s "$sd/protected-blocked" ] && echo "    Waiting for you: $(grep -c . "$sd/protected-blocked") protected change(s), see: pawl allow-protected $s"
    [ -f "$sd/stop-requested" ] && echo "    Stop after milestone: requested $(cat "$sd/stop-requested")"
    [ -f "$sd/notes/assumptions.md" ] && echo "    Assumptions log: $sd/notes/assumptions.md"
  done
  [ "$any" -eq 1 ] || echo "No pawl run is active. Start one with: pawl start --plan docs/PLAN.md"
  update_notice
}

cmd_send() {
  need tmux "Install it with: $(ac_pkg_hint tmux)"
  local s
  case "${1:-}" in
    '') die "nothing to send (see: pawl help send)" ;;
    -h|--help) help_for send; return 0 ;;
  esac
  # The first word is a run name only if such a run exists; otherwise everything is the message
  if [ $# -ge 2 ] && tmux has-session -t "=$(session_of "$1")" 2>/dev/null; then s="$(session_of "$1")"; shift
  else s="$(pick_session "")"; fi
  tmux has-session -t "=$s" 2>/dev/null || die "run $s is not active."
  local text="$*"
  tmux send-keys -t "=$s:" -l "$text"
  sleep 0.5
  tmux send-keys -t "=$s:" Enter
  echo "Sent to $s."
}
