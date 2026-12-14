# shellcheck shell=bash
# cli/stop.sh - pawl stop: end a run now or after the current milestone.
# Sourced by pawl (after lib.sh and the helpers die/onoff/need); defines functions only.

STOP_MSG="pawl: a stop was requested. Finish the milestone you are working on now (complete it, check it off in the plan, keep the checks green) and commit it. Do not start the next milestone. Then stop: the run ends automatically once the checks and the review pass."

cmd_stop() {
  need tmux "Install it with: $(ac_pkg_hint tmux)"
  local s sd wd p pids="" left="" n=0 name="" after=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --after-milestone) after=1 ;;
      -h|--help) help_for stop; return 0 ;;
      -*) die "unknown option: $1 (see: pawl help stop)" ;;
      *) [ -z "$name" ] || die "unexpected argument: $1"; name="$1" ;;
    esac
    shift
  done
  s="$(pick_session "$name")"; sd="$AC_STATE_ROOT/$s"
  if [ "$after" -eq 1 ]; then
    tmux has-session -t "=$s" 2>/dev/null || die "session $s is not running."
    mkdir -p "$sd"
    ac_now > "$sd/stop-requested"
    rm -f "$sd/stop-commit-blocks" "$sd/stop-notified"
    tmux send-keys -t "=$s:" -l "$STOP_MSG"
    sleep 1
    tmux send-keys -t "=$s:" Enter
    printf '%s %s\n' "$(ac_now)" "Stop after the current milestone requested" >> "$sd/watchdog.log"
    echo "Stop requested for $s: Claude finishes the current milestone and commits it."
    echo "The run ends by itself once the checks and the review pass (you get a notification)."
    echo "To stop right away instead: pawl stop $s"
    return 0
  fi
  # Watchdog first (and its sleep), so it does not report the session end itself
  if watchdog_pid_alive "$sd"; then
    wd="$(cat "$sd/watchdog.pid")"
    pkill -TERM -P "$wd" 2>/dev/null || true
    kill "$wd" 2>/dev/null || true
  fi
  if ! tmux has-session -t "=$s" 2>/dev/null; then echo "Session $s was not running."; return 0; fi
  # Remember every process of the session (Claude, caffeinate, and a running Stop hook with verify.sh,
  # agy/codex or a push) before killing it: hook processes can outlive the tmux session otherwise.
  for p in $(tmux list-panes -s -t "=$s" -F '#{pane_pid}' 2>/dev/null); do pids="$pids $(proc_tree "$p")"; done
  tmux kill-session -t "=$s" 2>/dev/null || true
  sleep 1
  for p in $pids; do if kill -0 "$p" 2>/dev/null; then left="$left $p"; n=$((n + 1)); fi; done
  if [ -n "$left" ]; then
    # shellcheck disable=SC2086
    kill -TERM $left 2>/dev/null || true
    sleep 2
    for p in $left; do if kill -0 "$p" 2>/dev/null; then kill -KILL "$p" 2>/dev/null || true; fi; done
  fi
  mkdir -p "$sd"
  rm -f "$sd/stop-requested"
  ac_set_run_state "$sd" stopped "${AC_STOP_REASON:-pawl stop}"
  printf '%s %s\n' "$(ac_now)" "Stopped via pawl stop${AC_STOP_REASON:+ ($AC_STOP_REASON)} ($n leftover processes ended)" >> "$sd/watchdog.log"
  [ "${AC_STOP_QUIET:-0}" = "1" ] || bash "$HERE/notify.sh" "pawl: $s" "Stopped (pawl stop)." || true
  echo "Session $s stopped.$([ "$n" -gt 0 ] && echo " Also ended $n leftover processes (e.g. a running check or reviewer).")"
}
