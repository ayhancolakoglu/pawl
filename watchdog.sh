#!/bin/bash
# watchdog.sh <tmux-session> <state-dir> [repo]
# Runs in the background as long as the tmux session exists (a run does not end by itself: after the goal
# is reached Claude waits at its prompt until "auto-claude stop" or /exit):
#  - "Automatic continue stopped" -> sends a continuation prompt (resets Claude's counter of 3)
#  - screen unchanged for >= STALL_MINUTES, or an open prompt -> notification via notify.sh
#    (if the checks passed for the current repo state, the notification says the run looks finished)
# Only touches the tmux session it was given.
set -uo pipefail
. "$(dirname "$0")/lib.sh"
ac_load_config

SESS="${1:?Usage: watchdog.sh <tmux-session> <state-dir>}"
SDIR="${2:-$AC_STATE_ROOT/$SESS}"
REPO="${3:-}"
mkdir -p "$SDIR"
CONTINUE_PROMPT="${CONTINUE_PROMPT:-Please continue working on the task (see /goal) and follow the project rules.}"
COOLDOWN=600

last_hash=""; same_since="$(date +%s)"; stall_sent=0; q_sent=0; last_cont=0
notify() { bash "$AC_BIN_DIR/notify.sh" "$1" "$2" || true; }
wlog() { printf '%s %s\n' "$(ac_now)" "$*" >> "$SDIR/watchdog.log"; }
wlog "Watchdog started for $SESS (interval ${WATCHDOG_INTERVAL}s, stall ${STALL_MINUTES} min)"

while tmux has-session -t "$SESS" 2>/dev/null; do
  pane="$(tmux capture-pane -p -S -80 -t "$SESS" 2>/dev/null || true)"
  now="$(date +%s)"
  hash="$(printf '%s' "$pane" | ac_sha | cut -d' ' -f1)"
  if [ "$hash" != "$last_hash" ]; then
    last_hash="$hash"; same_since="$now"; stall_sent=0; q_sent=0
  fi
  idle=$((now - same_since))

  # 1) Automatic continuation stopped -> send a continuation prompt
  #    (not after "auto-claude stop --after-milestone": then Claude should stop after this milestone)
  if [ ! -f "$SDIR/stop-requested" ] && printf '%s' "$pane" | grep -Eiq 'Automatic continue stopped|automatic continue.*(stopped|paused)'; then
    if [ $((now - last_cont)) -ge "$COOLDOWN" ]; then
      tmux send-keys -t "$SESS" -l "$CONTINUE_PROMPT"
      sleep 1
      tmux send-keys -t "$SESS" Enter
      last_cont="$now"
      wlog "Continuation prompt sent"
      notify "auto-claude: $SESS" "Automatic continuation had stopped - continuation prompt sent."
    fi
  fi

  # 2) Open prompt (screen unchanged for >= 2 intervals)
  if [ "$q_sent" -eq 0 ] && [ "$idle" -ge $((WATCHDOG_INTERVAL * 2)) ] \
     && printf '%s' "$pane" | tail -n 15 | grep -Eiq 'Do you want to|Do you trust|\(y/n\)|\[Y/n\]|Enter to confirm|Esc to cancel'; then
    q_sent=1
    wlog "Open prompt detected"
    notify "auto-claude: $SESS" "Claude is probably waiting for input/approval. Please take a look: auto-claude attach"
  fi

  # 3) Long inactivity
  if [ "$stall_sent" -eq 0 ] && [ "$idle" -ge $((STALL_MINUTES * 60)) ]; then
    stall_sent=1
    if printf '%s' "$pane" | grep -Eiq 'limit.*reset|resets? (at|in)|usage limit'; then
      msg="Usage limit reached - waiting for reset (no change for $((idle / 60)) min)."
    elif [ -n "$REPO" ] && [ -f "$SDIR/last-ok-fp" ] && [ "$(ac_fingerprint "$REPO")" = "$(cat "$SDIR/last-ok-fp")" ]; then
      fp="$(cat "$SDIR/last-ok-fp")"; rnote=""
      if [ "$fp" = "$(cat "$SDIR/last-review-fp" 2>/dev/null || true)" ]; then
        rnote=" Review: $(cat "$SDIR/last-review-result" 2>/dev/null || echo unknown)."
      fi
      msg="Looks finished: checks passed and no change for $((idle / 60)) min.$rnote Stop it with: auto-claude stop $SESS"
    else
      msg="No screen change for $((idle / 60)) min. Is Claude stuck?"
    fi
    wlog "$msg"
    notify "auto-claude: $SESS" "$msg"
  fi
  sleep "$WATCHDOG_INTERVAL"
done
wlog "tmux session ended - watchdog exiting"
notify "auto-claude: $SESS" "Session ended."
exit 0
