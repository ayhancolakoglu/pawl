#!/bin/bash
# stop-hook.sh - called by the Claude Code Stop hook (only in auto-claude runs, see hook-settings.json).
# Reads the hook JSON from stdin. If the checks fail: prints {"decision":"block","reason":"..."} on stdout
# so Claude keeps working. Stdout must contain ONLY this JSON.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

INPUT="$(cat)"
SESSION="${AC_SESSION:-}"
# If Claude was not started via auto-claude (no AC_SESSION), the hook does nothing.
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
ac_load_repo_env "$REPO"
SDIR="$AC_STATE_ROOT/$SESSION"
mkdir -p "$SDIR"
NAME="$(basename "$REPO")"
FP="$(ac_fingerprint "$REPO")"

# ---- 1) Checks (skipped if nothing changed since the last passing run) -----------------------------
if [ "$FP" != "$(cat "$SDIR/last-ok-fp" 2>/dev/null || true)" ]; then
  if ! bash "$AC_BIN_DIR/verify.sh" "$REPO" "$SESSION" >/dev/null 2>&1; then
    BLOCKS="$(read_int "$SDIR/hook-blocks")"
    BLOCKS=$((BLOCKS + 1))
    echo "$BLOCKS" > "$SDIR/hook-blocks"
    if [ "$BLOCKS" -gt "$MAX_HOOK_BLOCKS" ]; then
      bash "$AC_BIN_DIR/notify.sh" "auto-claude: blocker ($NAME)" "Checks still failing after $MAX_HOOK_BLOCKS attempts. Please take a look: auto-claude attach" || true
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
REVIEW_NOTE=""
if [ "$REVIEWER" != "none" ] && [ -n "$REVIEWER" ] && [ "$FP" != "$(cat "$SDIR/last-review-fp" 2>/dev/null || true)" ]; then
  bash "$AC_BIN_DIR/review.sh" "$REPO" "$SESSION" >/dev/null 2>&1
  RRC=$?
  echo "$FP" > "$SDIR/last-review-fp"
  if [ "$RRC" -eq 2 ]; then
    RB="$(read_int "$SDIR/review-blocks")"
    if [ "$RB" -lt "$MAX_REVIEW_BLOCKS" ]; then
      echo $((RB + 1)) > "$SDIR/review-blocks"
      emit_block "The checks passed, but the second reviewer ($REVIEWER) reported issues. Review the findings critically: fix the valid ones and briefly justify the invalid ones in assumptions.md. Review:

$(head -c 5000 "$SDIR/review.md")"
    fi
    REVIEW_NOTE=" Reviewer reported issues (see state/$SESSION/review.md)."
  else
    REVIEW_NOTE=" Reviewer found no issues."
  fi
fi

# ---- 3) Notification (only once per repo state) ---------------------------------------------------
if [ "$FP" != "$(cat "$SDIR/last-notified-fp" 2>/dev/null || true)" ]; then
  echo "$FP" > "$SDIR/last-notified-fp"
  bash "$AC_BIN_DIR/notify.sh" "auto-claude: $NAME" "Checks passed.$REVIEW_NOTE" || true
fi
exit 0
