#!/bin/bash
# notify.sh "<Titel>" "<Nachricht>"
# macOS-Mitteilung (osascript) + optional ntfy-Push. Nur kurze Statusmeldungen - nie Code oder Kundendaten!
# NOTIFY_DRYRUN=1 gibt nur aus, was passieren würde (ohne das ntfy-Thema zu zeigen).
set -uo pipefail
. "$(dirname "$0")/lib.sh"
ac_load_config

TITLE="${1:-auto-claude}"
MSG="${2:-}"
# Kurz halten (max. 240 Zeichen), Zeilenumbrüche zu Leerzeichen
MSG="$(printf '%s' "$MSG" | tr '\n\r' '  ' | cut -c1-240)"
TITLE="$(printf '%s' "$TITLE" | tr '\n\r' '  ' | cut -c1-80)"

if [ "${NOTIFY_DRYRUN:-0}" = "1" ]; then
  topic_state="nein"; [ -n "$NTFY_TOPIC" ] && topic_state="ja"
  echo "[dry-run] Mitteilung: $TITLE - $MSG (ntfy: $topic_state)"
  exit 0
fi

# 1) macOS-Mitteilung; Text wird als Argument übergeben (keine Quoting-Probleme)
if command -v osascript >/dev/null 2>&1; then
  osascript -e 'on run argv' \
            -e 'display notification (item 1 of argv) with title (item 2 of argv)' \
            -e 'end run' -- "$MSG" "$TITLE" >/dev/null 2>&1 || true
fi

# 2) ntfy-Push, nur wenn ein Thema gesetzt ist. Titel nur ASCII (HTTP-Header).
if [ -n "$NTFY_TOPIC" ] && command -v curl >/dev/null 2>&1; then
  ascii_title="$(printf '%s' "$TITLE" | LC_ALL=C tr -cd '\040-\176')"
  curl -fsS --max-time 10 -H "Title: $ascii_title" --data-binary "$MSG" \
    "https://ntfy.sh/$NTFY_TOPIC" >/dev/null 2>&1 || echo "ntfy-Versand fehlgeschlagen (kein Internet?)" >&2
fi
exit 0
