#!/bin/bash
# stop-hook.sh - called by the Claude Code Stop hook (only in pawl runs, see hook-settings.json).
# Reads the hook JSON from stdin. If the checks fail: prints {"decision":"block","reason":"..."} on stdout
# so Claude keeps working. Stdout must contain ONLY this JSON.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

INPUT="$(cat)"
SESSION="${AC_SESSION:-}"
# If Claude was not started via pawl (no AC_SESSION), the hook does nothing.
[ -n "$SESSION" ] || exit 0

json_get() {
  printf '%s' "$INPUT" | perl -MJSON::PP -e 'local $/; my $j = eval { decode_json(<STDIN>) }; print(($j && defined $j->{$ARGV[0]}) ? $j->{$ARGV[0]} : "")' "$1" 2>/dev/null
}
emit_block() {
  printf '%s' "$1" | perl -MJSON::PP -e 'local $/; binmode(STDIN, ":encoding(UTF-8)"); my $r = <STDIN>; print JSON::PP->new->utf8->canonical->encode({decision => "block", reason => $r})' 2>/dev/null
  exit 0
}
read_int() { local v; v="$(cat "$1" 2>/dev/null || echo 0)"; case "$v" in ''|*[!0-9]*) v=0 ;; esac; echo "$v"; }

REPO="${AC_REPO:-$(json_get cwd)}"
[ -n "$REPO" ] && [ -d "$REPO" ] || exit 0
ac_load_config
ac_load_repo_env "$REPO" "$SESSION"
SDIR="$AC_STATE_ROOT/$SESSION"
mkdir -p "$SDIR"
NAME="$(basename "$REPO")"

# ---- 0) Time budget and the running marker -------------------------------------------------------
# The timeout Claude Code gives this hook was written into the run's hook-settings.json at start.
HT="$(ac_int "$(cat "$SDIR/hook-timeout" 2>/dev/null)" "$(ac_int "$HOOK_TIMEOUT" 1800)")"
export AC_HOOK_DEADLINE=$(( $(date +%s) + HT - 45 ))
# A marker left by the previous stop means it was killed before it finished (timeout): say so once.
if [ -f "$SDIR/hook-running" ]; then
  printf '%s %s\n' "$(ac_now)" "Stop hook aborted (started $(cat "$SDIR/hook-running"), did not finish within ${HT}s): its result was not counted" >> "$SDIR/watchdog.log"
  printf 'aborted %s\n' "$(cat "$SDIR/hook-running")" > "$SDIR/hook-last"
  bash "$AC_BIN_DIR/notify.sh" "pawl: check aborted ($NAME)" "The last check did not finish within ${HT}s and was not counted. Raise HOOK_TIMEOUT or lower REVIEW_TIMEOUT/CI_TIMEOUT." >/dev/null 2>&1 || true
fi
ac_now > "$SDIR/hook-running"
HOOK_T0="$(date +%s)"
hook_done() { [ -f "$SDIR/hook-running" ] && printf 'finished %s %ss\n' "$(ac_now)" "$(( $(date +%s) - HOOK_T0 ))" > "$SDIR/hook-last"; rm -f "$SDIR/hook-running"; }
hook_killed() {
  printf 'aborted %s\n' "$(cat "$SDIR/hook-running" 2>/dev/null)" > "$SDIR/hook-last"; rm -f "$SDIR/hook-running"
  printf '%s %s\n' "$(ac_now)" "Stop hook aborted (signal, e.g. the ${HT}s hook timeout): its result was not counted" >> "$SDIR/watchdog.log"
  bash "$AC_BIN_DIR/notify.sh" "pawl: check aborted ($NAME)" "The check was stopped before it finished (hook timeout ${HT}s?) and was not counted." >/dev/null 2>&1 || true
  trap - EXIT; exit 0
}
trap hook_done EXIT
trap hook_killed TERM INT HUP

FP="$(ac_fingerprint "$REPO")"

# ---- 1) Checks (skipped if nothing changed since the last passing run) -----------------------------
# --no-push: pushing happens only after the review (step 3), never before it.
if [ "$FP" != "$(cat "$SDIR/last-ok-fp" 2>/dev/null || true)" ]; then
  if ! bash "$AC_BIN_DIR/verify.sh" "$REPO" "$SESSION" --no-push >/dev/null 2>&1; then
    # Protected changes wait for you: say so right away (once per set of changes), not only after the limit.
    if [ -s "$SDIR/protected-blocked" ]; then
      PKEY="$(ac_sha < "$SDIR/protected-blocked" | cut -d' ' -f1)"
      if [ "$PKEY" != "$(cat "$SDIR/protected-notified" 2>/dev/null || true)" ]; then
        echo "$PKEY" > "$SDIR/protected-notified"
        PN="$(grep -c . "$SDIR/protected-blocked")"
        PF="$(cut -f3 "$SDIR/protected-blocked" | head -n 3 | paste -sd, - | sed 's/,/, /g')"
        bash "$AC_BIN_DIR/notify.sh" "pawl: approval needed ($NAME)" "Claude changed $PN protected file(s) that can weaken the checks: $PF. Allow with: pawl allow-protected $SESSION (or /allow in the dashboard)" >/dev/null 2>&1 || true
      fi
    fi
    BLOCKS="$(read_int "$SDIR/hook-blocks")"
    BLOCKS=$((BLOCKS + 1))
    echo "$BLOCKS" > "$SDIR/hook-blocks"
    if [ "$BLOCKS" -gt "$MAX_HOOK_BLOCKS" ]; then
      # Notify only once, not on every further stop
      if [ "$BLOCKS" -eq $((MAX_HOOK_BLOCKS + 1)) ]; then
        bash "$AC_BIN_DIR/notify.sh" "pawl: blocker ($NAME)" "Checks still failing after $MAX_HOOK_BLOCKS attempts. Please take a look: pawl attach" >/dev/null 2>&1 || true
      fi
      exit 0
    fi
    TAIL="$(tail -n 60 "$SDIR/last-verify.log" 2>/dev/null | tail -c 6000)"
    emit_block "The automatic checks (verify.sh) failed (attempt $BLOCKS/$MAX_HOOK_BLOCKS). Fix the errors and then stop again. Last log lines:

$TAIL"
  fi
  echo "$FP" > "$SDIR/last-ok-fp"
  echo 0 > "$SDIR/hook-blocks"
fi

# ---- 2) Optional second reviewer -----------------------------------------------------------------
# Result per repo state in last-review-result: ok | issues | failed. A failed review is NOT recorded as
# done for this state, so the next stop tries again; it never counts as "no issues".
REVIEW_NOTE=""
REVIEW_STATE="ok"
REVIEWER="$(ac_reviewer_canon "$REVIEWER" 2>/dev/null || printf '%s' "$REVIEWER")"
if [ "$REVIEWER" != "none" ] && [ -n "$REVIEWER" ]; then
  # (cached per repo state and reviewer list: changing the reviewers during a run reviews again)
  if [ "$FP" = "$(cat "$SDIR/last-review-fp" 2>/dev/null || true)" ] \
     && [ "$REVIEWER" = "$(cat "$SDIR/last-review-reviewer" 2>/dev/null || echo "$REVIEWER")" ]; then
    REVIEW_STATE="$(cat "$SDIR/last-review-result" 2>/dev/null || echo ok)"
  else
    bash "$AC_BIN_DIR/review.sh" "$REPO" "$SESSION" >/dev/null 2>&1
    RRC=$?
    case "$RRC" in
      0) REVIEW_STATE="ok" ;;
      2) REVIEW_STATE="issues" ;;
      *) REVIEW_STATE="failed" ;;
    esac
    if [ "$REVIEW_STATE" != "failed" ]; then
      echo "$FP" > "$SDIR/last-review-fp"
      echo "$REVIEW_STATE" > "$SDIR/last-review-result"
      echo "$REVIEWER" > "$SDIR/last-review-reviewer"
    fi
    if [ "$REVIEW_STATE" = "issues" ]; then
      RB="$(read_int "$SDIR/review-blocks")"
      if [ "$RB" -lt "$MAX_REVIEW_BLOCKS" ]; then
        echo $((RB + 1)) > "$SDIR/review-blocks"
        emit_block "The checks passed, but the second reviewer ($REVIEWER) reported issues. Review the findings critically: fix the valid ones and briefly justify the invalid ones in $SDIR/notes/assumptions.md. Review:

$(head -c 5000 "$SDIR/review.md")"
      fi
    elif [ "$REVIEW_STATE" = "ok" ]; then
      echo 0 > "$SDIR/review-blocks"
    fi
  fi
  case "$REVIEW_STATE" in
    ok) REVIEW_NOTE=" Reviewer found no issues." ;;
    issues) REVIEW_NOTE=" Reviewer reported issues (see state/$SESSION/review.md)." ;;
    *) REVIEW_NOTE=" Reviewer FAILED - changes not reviewed (see state/$SESSION/review.log)." ;;
  esac
fi

PUSH_OK=1
# ---- 3) Optional push + CI, only after checks AND review passed ----------------------------------
if [ "$AUTO_PUSH" = "1" ]; then
  if [ "$REVIEW_STATE" != "ok" ]; then
    REVIEW_NOTE="$REVIEW_NOTE Not pushed (review not OK)."
  elif [ "$FP" != "$(cat "$SDIR/last-push-fp" 2>/dev/null || true)" ]; then
    if bash "$AC_BIN_DIR/verify.sh" "$REPO" "$SESSION" --push-only >/dev/null 2>&1; then
      echo "$FP" > "$SDIR/last-push-fp"
      if grep -q '^NOTE ci: still running' "$SDIR/last-push.log" 2>/dev/null; then
        REVIEW_NOTE="$REVIEW_NOTE Pushed, but CI was still running when the time ran out: not confirmed (see state/$SESSION/last-push.log)."
      fi
    else
      BLOCKS="$(read_int "$SDIR/hook-blocks")"
      BLOCKS=$((BLOCKS + 1))
      echo "$BLOCKS" > "$SDIR/hook-blocks"
      if [ "$BLOCKS" -le "$MAX_HOOK_BLOCKS" ]; then
        TAIL="$(tail -n 60 "$SDIR/last-push.log" 2>/dev/null | tail -c 6000)"
        emit_block "Checks and review passed, but the automatic push or the CI run failed (attempt $BLOCKS/$MAX_HOOK_BLOCKS). Fix the cause (do not push yourself) and then stop again. Last log lines:

$TAIL"
      fi
      PUSH_OK=0
      REVIEW_NOTE="$REVIEW_NOTE Push/CI FAILED (see state/$SESSION/last-push.log)."
    fi
  fi
fi

# ---- 4) Requested stop ("pawl stop --after-milestone") ----------------------------------------
# Claude was asked to finish and commit the current milestone. Once the checks passed (step 1) and the
# review and push are OK, the run ends: a detached "pawl stop" ends the session a few seconds after
# this hook has returned (detached, so it is not part of the process tree it kills).
if [ -f "$SDIR/stop-requested" ]; then
  if [ "$REVIEW_STATE" = "ok" ] && [ "$PUSH_OK" = "1" ]; then
    DIRTY=""
    if [ -n "$(git -C "$REPO" status --porcelain 2>/dev/null)" ]; then
      SB="$(read_int "$SDIR/stop-commit-blocks")"
      if [ "$SB" -lt 2 ]; then
        echo $((SB + 1)) > "$SDIR/stop-commit-blocks"
        emit_block "A stop was requested after the current milestone and the checks passed. Commit your finished work now (never commit secrets or private data files), do not start the next milestone, then stop."
      fi
      DIRTY=" Uncommitted changes were left in the working tree."
    fi
    rm -f "$SDIR/stop-requested" "$SDIR/stop-commit-blocks"
    printf '%s %s\n' "$(ac_now)" "Stop after milestone: checks passed, ending the session" >> "$SDIR/watchdog.log"
    bash "$AC_BIN_DIR/notify.sh" "pawl: $NAME" "Run finished after the milestone: checks passed.$REVIEW_NOTE$DIRTY Session ended." >/dev/null 2>&1 || true
    AC_STOP_QUIET=1 AC_STOP_REASON="after milestone" nohup perl -MPOSIX -e 'POSIX::setsid(); sleep 3; exec @ARGV' \
      bash "$AC_BIN_DIR/pawl" stop "$SESSION" </dev/null >/dev/null 2>&1 &
    exit 0
  elif [ ! -f "$SDIR/stop-notified" ]; then
    : > "$SDIR/stop-notified"
    bash "$AC_BIN_DIR/notify.sh" "pawl: $NAME" "Stop after milestone requested, but not ended:$REVIEW_NOTE Check it and run: pawl stop" >/dev/null 2>&1 || true
  fi
fi

# ---- 5) Notification (only once per repo state and outcome) ---------------------------------------
PROT_NOTE=""
PN="$(grep -c . "$SDIR/protected.txt" 2>/dev/null || true)"
case "$PN" in ''|0|*[!0-9]*) ;; 1) PROT_NOTE=" Claude changed 1 protected file (tests/check config, see the check log)." ;;
  *) PROT_NOTE=" Claude changed $PN protected files (tests/check configs, see the check log)." ;; esac
NKEY="$FP $REVIEW_NOTE"
if [ "$NKEY" != "$(cat "$SDIR/last-notified-fp" 2>/dev/null || true)" ]; then
  printf '%s\n' "$NKEY" > "$SDIR/last-notified-fp"
  bash "$AC_BIN_DIR/notify.sh" "pawl: $NAME" "Checks passed.$REVIEW_NOTE$PROT_NOTE" >/dev/null 2>&1 || true
fi
exit 0
