#!/bin/bash
# notify-hook.sh - Claude Code Notification hook (only in pawl runs, see the run's hook-settings.json).
# Claude Code calls it the moment it asks for a permission or shows a question (matcher
# permission_prompt|elicitation_dialog), so you hear about it right away instead of after the watchdog's
# next round. It never answers anything. Reads the hook JSON from stdin; prints nothing.
set -uo pipefail
. "$(dirname "$0")/lib.sh"

INPUT="$(cat)"
SESSION="${AC_SESSION:-}"
[ -n "$SESSION" ] || exit 0
ac_load_config
SDIR="$AC_STATE_ROOT/$SESSION"
mkdir -p "$SDIR"
field() {
  printf '%s' "$INPUT" | perl -MJSON::PP -e 'local $/; my $j = eval { decode_json(<STDIN>) }; print(($j && defined $j->{$ARGV[0]}) ? $j->{$ARGV[0]} : "")' "$1" 2>/dev/null
}
MSG="$(field message | tr '\n\r' '  ' | cut -c1-160)"
TYPE="$(field notification_type)"
[ -n "$MSG" ] || MSG="Claude Code is waiting for an answer"
NAME="$(basename "${AC_REPO:-$SESSION}")"
printf '%s %s\n' "$(ac_now)" "Claude Code asks${TYPE:+ ($TYPE)}: $MSG" >> "$SDIR/watchdog.log"
ac_set_run_state "$SDIR" waiting "$MSG"
# Once per question (the same text again within the run is not repeated)
KEY="$(printf '%s' "$MSG" | ac_sha | cut -d' ' -f1)"
if [ "$KEY" != "$(cat "$SDIR/asked-notified" 2>/dev/null || true)" ]; then
  echo "$KEY" > "$SDIR/asked-notified"
  bash "$AC_BIN_DIR/notify.sh" "pawl: needs you ($NAME)" "$MSG. Answer it in the dashboard (pawl ui $SESSION) or with: pawl attach $SESSION" >/dev/null 2>&1 || true
fi
exit 0
