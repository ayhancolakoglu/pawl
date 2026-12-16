#!/bin/bash
# watchdog.sh <tmux-session> <state-dir> [repo]
# Runs in the background as long as the tmux session exists (a run does not end by itself: after the goal
# is reached Claude waits at its prompt until "pawl stop" or /exit):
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
onoff_() { if [ "${1:-0}" = "1" ]; then echo on; else echo off; fi; }

last_hash=""; same_since="$(date +%s)"; stall_sent=0; q_sent=0; last_cont=0; limit_sent=""; crash_sent=0
# Usage limit: Claude Code does not go on by itself after the reset. The watchdog checks at the reset
# time + LIMIT_BUFFER (or after LIMIT_FALLBACK when no reset time is on screen) and sends a continuation
# prompt if the limit is still on screen; after that the normal stall alarm applies.
LIMIT_BUFFER=$((10#$(ac_int "${AC_LIMIT_BUFFER:-}" 120))); LIMIT_FALLBACK=$((10#$(ac_int "${AC_LIMIT_FALLBACK:-}" 3600)))
limit_check_at=0; limit_resumed=0; limit_hash=""
notify() { bash "$AC_BIN_DIR/notify.sh" "$1" "$2" || true; }
wlog() { printf '%s %s\n' "$(ac_now)" "$*" >> "$SDIR/watchdog.log"; }
state() { ac_set_run_state "$SDIR" "$@"; }
NAME="$(basename "${REPO:-$SESS}")"

# One watchdog per run: a lock folder with the owner's pid. A lock whose owner is gone is taken over.
LOCK="$SDIR/watchdog.lock"
lock_owner_alive() {
  local p; p="$(cat "$LOCK/pid" 2>/dev/null || true)"
  if [ -z "$p" ]; then sleep 1; p="$(cat "$LOCK/pid" 2>/dev/null || true)"; fi   # just being created
  [ -n "$p" ] && [ "$p" != "$$" ] && kill -0 "$p" 2>/dev/null && grep -qF "watchdog.sh $SESS " < <(ps -p "$p" -o command= 2>/dev/null)
}
if mkdir "$LOCK" 2>/dev/null; then
  echo $$ > "$LOCK/pid"
else
  # Check and take over a stale lock under a second lock, so two watchdogs cannot both take it over
  # (one left behind by a killed watchdog is removed after a minute)
  until mkdir "$LOCK.take" 2>/dev/null; do
    [ -n "$(find "$LOCK.take" -maxdepth 0 -mmin +1 2>/dev/null)" ] && rm -rf "$LOCK.take"
    sleep 0.2
  done
  if lock_owner_alive; then
    rmdir "$LOCK.take"
    wlog "Another watchdog (pid $(cat "$LOCK/pid" 2>/dev/null)) already watches this run - exiting"
    exit 0
  fi
  rm -rf "$LOCK"
  if ! mkdir "$LOCK" 2>/dev/null; then rmdir "$LOCK.take"; wlog "Could not take the watchdog lock - exiting"; exit 0; fi
  echo $$ > "$LOCK/pid"; rmdir "$LOCK.take"
fi
trap '[ "$(cat "$LOCK/pid" 2>/dev/null)" = "$$" ] && rm -rf "$LOCK"' EXIT
trap 'wlog "Watchdog stopped (signal) - watchdog exiting"; exit 0' TERM INT
wlog "Watchdog started for $SESS (interval ${WATCHDOG_INTERVAL}s, stall ${STALL_MINUTES} min, auto-dismiss $(onoff_ "${AUTO_DISMISS:-1}"))"
state working

# claude_ended: once, after launch.sh recorded Claude's exit: log it and say why it ended
claude_ended() {
  [ -f "$SDIR/claude-exit" ] && [ "$crash_sent" -eq 0 ] || return 0
  crash_sent=1
  local rc why
  rc="$(cat "$SDIR/claude-exit")"; why="$(ac_exit_reason "$SDIR/claude-last-screen.txt")"
  if [ "$rc" = "0" ]; then state ended "claude exited${why:+: $why}"; wlog "Claude exited (exit 0)${why:+: $why}"
  else
    state crashed "claude exited with code $rc${why:+: $why}"; wlog "Claude crashed (exit $rc)${why:+: $why}"
    notify "pawl: crashed ($NAME)" "Claude Code exited with code $rc${why:+ ($why)}. The run has stopped. Start it again with: pawl start"
  fi
}

# The question in a dialog: the first line of the last screen lines that looks like one
question_of() { printf '%s\n' "$1" | tail -n 15 | grep -Ei '\?|Do you|Allow|permission|trust' | head -n 1 | sed 's/^[^A-Za-z]*//' | cut -c1-140; }

while tmux has-session -t "=$SESS" 2>/dev/null; do
  pane="$(tmux capture-pane -p -S -80 -t "=$SESS:" 2>/dev/null || true)"
  tail15="$(printf '%s\n' "$pane" | tail -n 15)"
  now="$(date +%s)"
  hash="$(printf '%s' "$pane" | ac_sha | cut -d' ' -f1)"
  if [ "$hash" != "$last_hash" ]; then
    last_hash="$hash"; same_since="$now"; stall_sent=0; q_sent=0
    [ -f "$SDIR/claude-exit" ] || state working   # keys pressed after Claude ended change the screen too
  fi
  idle=$((now - same_since))

  # 0) Claude exited (launch.sh records the exit code; the window stays 30 s)
  claude_ended
  # Claude has ended: its last screen stays up to 30 s, but nothing on it waits for an answer any more
  if [ -f "$SDIR/claude-exit" ]; then sleep "$WATCHDOG_INTERVAL"; continue; fi

  # 1) Automatic continuation stopped -> send a continuation prompt
  #    (not after "pawl stop --after-milestone": then Claude should stop after this milestone)
  if [ ! -f "$SDIR/stop-requested" ] && grep -Eiq "$AC_CONTINUE_RE" <<<"$pane"; then
    if [ $((now - last_cont)) -ge "$COOLDOWN" ]; then
      tmux send-keys -t "=$SESS:" -l "$CONTINUE_PROMPT"
      sleep 1
      tmux send-keys -t "=$SESS:" Enter
      last_cont="$now"
      wlog "Continuation prompt sent"
      notify "pawl: $SESS" "Automatic continuation had stopped - continuation prompt sent."
    fi
  fi

  # 2) Usage limit: say right away when it resets (once per reset time), and wake Claude after it
  in_limit=0; grep -Eiq "$AC_LIMIT_RE" <<<"$tail15" && in_limit=1
  if [ "$in_limit" -eq 0 ] && [ -n "$limit_sent" ]; then
    limit_sent=""; limit_check_at=0; limit_resumed=0       # the limit is off the screen: Claude went on
  fi
  if [ "$in_limit" -eq 1 ]; then
    reset="$(printf '%s' "$tail15" | ac_limit_reset)"
    if [ "$limit_sent" != "${reset:-?}" ]; then
      limit_sent="${reset:-?}"; stall_sent=1; limit_resumed=0; limit_hash="$hash"
      at="$(ac_limit_epoch "$reset" "$now")"
      if [ -n "$at" ]; then limit_check_at=$((at + LIMIT_BUFFER)); else limit_check_at=$((now + LIMIT_FALLBACK)); fi
      wlog "Usage limit reached (${reset:-reset time not shown}); checking again at $(ac_epoch_time "$limit_check_at")"
      notify "pawl: usage limit ($NAME)" "Claude's usage limit is reached${reset:+ ($reset)}. pawl sends a continuation prompt after the reset (at $(ac_epoch_time "$limit_check_at")) and tells you if the run does not go on."
    fi
    if [ "$limit_resumed" -eq 0 ] && [ "$now" -ge "$limit_check_at" ] && [ "$hash" != "$limit_hash" ]; then
      # The screen changed since the limit, the text is still in view: Claude went on (or you did)
      limit_resumed=1; stall_sent=0
      wlog "Usage limit should be over: Claude is working again"
    elif [ "$limit_resumed" -eq 0 ] && [ "$now" -ge "$limit_check_at" ] && [ -f "$SDIR/stop-requested" ]; then
      limit_resumed=1; stall_sent=0
      wlog "Usage limit should be over: no continuation prompt, a stop after this milestone is pending"
    elif [ "$limit_resumed" -eq 0 ] && [ "$now" -ge "$limit_check_at" ]; then
      # Still the same limit screen after the reset: Claude did not go on by itself
      limit_resumed=1; stall_sent=0; same_since="$now"; idle=0; last_cont="$now"
      tmux send-keys -t "=$SESS:" -l "$CONTINUE_PROMPT"
      sleep 1
      tmux send-keys -t "=$SESS:" Enter
      wlog "Usage limit should be over: continuation prompt sent"
      state working "continuation prompt sent after the usage limit"
    elif [ "$limit_resumed" -eq 0 ]; then
      state limit "${reset:-reset time not shown}"
    fi
  # 3) Dialogs: access questions are never answered, harmless ones are closed (AUTO_DISMISS=1)
  elif grep -Eq "$AC_DIALOG_ACCESS_RE" <<<"$tail15"; then
    q="$(question_of "$pane")"
    state waiting "${q:-a permission question}"
    if [ "$q_sent" -eq 0 ]; then
      q_sent=1
      wlog "Access question on screen (not answered automatically): ${q:-?}"
      # notify-hook.sh may have told you a moment ago; do not repeat that within 5 minutes
      if [ -z "$(find "$SDIR/asked-notified" -mmin -5 2>/dev/null)" ]; then
        notify "pawl: needs you ($NAME)" "${q:-Claude Code asks for a permission}. Answer it in the dashboard: pawl ui $SESS"
      fi
    fi
  # (only once the screen stood still for a whole round, so Esc never interrupts Claude at work)
  elif [ "$idle" -ge "$WATCHDOG_INTERVAL" ] && grep -Eq "$AC_DIALOG_HARMLESS_RE" <<<"$tail15" \
       && grep -Eiq "$AC_DIALOG_ANY_RE" <<<"$tail15"; then
    q="$(printf '%s\n' "$tail15" | grep -Eo "$AC_DIALOG_HARMLESS_RE" | head -n 1)"
    if [ "${AUTO_DISMISS:-1}" = "1" ]; then
      tmux send-keys -t "=$SESS:" Escape
      wlog "Dialog closed automatically (Esc): $q"
      if ! grep -Fxq "$q" "$SDIR/dismissed" 2>/dev/null; then
        echo "$q" >> "$SDIR/dismissed"
        notify "pawl: $NAME" "Closed a dialog in Claude Code that blocked the run: $q (AUTO_DISMISS=0 turns this off)."
      fi
      last_hash=""
    elif [ "$q_sent" -eq 0 ]; then
      q_sent=1; state waiting "$q"
      wlog "Dialog on screen: $q"
      notify "pawl: needs you ($NAME)" "A dialog in Claude Code blocks the run: $q. Close it in the dashboard: pawl ui $SESS"
    fi
  # 4) Any other question on screen that does not go away
  elif [ "$q_sent" -eq 0 ] && [ "$idle" -ge "$WATCHDOG_INTERVAL" ] && grep -Eiq "$AC_DIALOG_ANY_RE" <<<"$tail15"; then
    q_sent=1; q="$(question_of "$pane")"
    state waiting "${q:-input}"
    wlog "Open prompt detected: ${q:-?}"
    notify "pawl: needs you ($NAME)" "Claude is waiting for input${q:+: $q}. Answer it in the dashboard: pawl ui $SESS"
  fi

  # 5) Long inactivity
  if [ "$stall_sent" -eq 0 ] && [ "$idle" -ge $((STALL_MINUTES * 60)) ]; then
    stall_sent=1
    if [ -n "$REPO" ] && [ -f "$SDIR/last-ok-fp" ] && [ "$(ac_fingerprint "$REPO")" = "$(cat "$SDIR/last-ok-fp")" ]; then
      fp="$(cat "$SDIR/last-ok-fp")"; rnote=""
      if [ "$fp" = "$(cat "$SDIR/last-review-fp" 2>/dev/null || true)" ]; then
        rnote=" Review: $(cat "$SDIR/last-review-result" 2>/dev/null || echo unknown)."
      fi
      msg="Looks finished: checks passed and no change for $((idle / 60)) min.$rnote Stop it with: pawl stop $SESS"
      state finished "checks passed, idle $((idle / 60)) min"
    else
      msg="No screen change for $((idle / 60)) min. Is Claude stuck?"
      state idle "no change for $((idle / 60)) min"
    fi
    wlog "$msg"
    notify "pawl: $SESS" "$msg"
  fi
  # keep the logs that grow with every stop small (watchdog.out is held open by >>, so cut in place)
  for f in review.log watchdog.log watchdog.out; do ac_cap_log "$SDIR/$f"; done
  sleep "$WATCHDOG_INTERVAL"
done
claude_ended   # Claude can end and its window close between two looks
wlog "tmux session ended - watchdog exiting"
case "$(cut -f1 "$SDIR/run-state" 2>/dev/null)" in
  stopped) ;;
  crashed) ;;
  *) state ended "tmux session ended"; notify "pawl: $SESS" "Session ended." ;;
esac
exit 0
