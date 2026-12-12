#!/bin/bash
# notify.sh "<title>" "<message>"
# macOS notification (osascript) + optional ntfy push. Short status messages only - never code or private data!
# NOTIFY_DRYRUN=1 only prints what would happen (without revealing the ntfy topic).
set -uo pipefail
. "$(dirname "$0")/lib.sh"
ac_load_config

TITLE="${1:-auto-claude}"
MSG="${2:-}"
# Keep it short (max. 240 characters); turn line breaks into spaces
MSG="$(printf '%s' "$MSG" | tr '\n\r' '  ' | cut -c1-240)"
TITLE="$(printf '%s' "$TITLE" | tr '\n\r' '  ' | cut -c1-80)"

if [ "${NOTIFY_DRYRUN:-0}" = "1" ]; then
  topic_state="no"; [ -n "$NTFY_TOPIC" ] && topic_state="yes"
  echo "[dry-run] notification: $TITLE - $MSG (ntfy: $topic_state)"
  exit 0
fi

# 1) macOS notification; the text is passed as an argument (no quoting issues)
if command -v osascript >/dev/null 2>&1; then
  osascript -e 'on run argv' \
            -e 'display notification (item 1 of argv) with title (item 2 of argv)' \
            -e 'end run' -- "$MSG" "$TITLE" >/dev/null 2>&1 || true
fi

# 2) ntfy push, only if a topic is set. Title is ASCII only (HTTP header).
if [ -n "$NTFY_TOPIC" ] && command -v curl >/dev/null 2>&1; then
  ascii_title="$(printf '%s' "$TITLE" | LC_ALL=C tr -cd '\040-\176')"
  curl -fsS --max-time 10 -H "Title: $ascii_title" --data-binary "$MSG" \
    "https://ntfy.sh/$NTFY_TOPIC" >/dev/null 2>&1 || echo "ntfy delivery failed (no internet?)" >&2
fi
exit 0
