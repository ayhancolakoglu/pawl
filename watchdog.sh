#!/bin/bash
# watchdog.sh <tmux-session> <state-dir>
# Läuft im Hintergrund, solange die tmux-Session existiert:
#  - "Automatic continue stopped" -> schickt einen Fortsetzungs-Prompt (setzt Claudes 3er-Zähler zurück)
#  - Bildschirm unverändert >= STALL_MINUTES oder offene Rückfrage -> Meldung per notify.sh
# Fasst ausschließlich die übergebene tmux-Session an.
set -uo pipefail
. "$(dirname "$0")/lib.sh"
ac_load_config

SESS="${1:?Aufruf: watchdog.sh <tmux-session> <state-dir>}"
SDIR="${2:-$AC_STATE_ROOT/$SESS}"
mkdir -p "$SDIR"
CONTINUE_PROMPT="${CONTINUE_PROMPT:-Bitte mach mit der Aufgabe weiter (siehe /goal) und halte dich an die Projektregeln.}"
COOLDOWN=600

last_hash=""; same_since="$(date +%s)"; stall_sent=0; q_sent=0; last_cont=0
notify() { bash "$AC_BIN_DIR/notify.sh" "$1" "$2" || true; }
wlog() { printf '%s %s\n' "$(ac_now)" "$*" >> "$SDIR/watchdog.log"; }
wlog "Watchdog gestartet für $SESS (Intervall ${WATCHDOG_INTERVAL}s, Stall ${STALL_MINUTES} Min)"

while tmux has-session -t "$SESS" 2>/dev/null; do
  pane="$(tmux capture-pane -p -S -80 -t "$SESS" 2>/dev/null || true)"
  now="$(date +%s)"
  hash="$(printf '%s' "$pane" | shasum | cut -d' ' -f1)"
  if [ "$hash" != "$last_hash" ]; then
    last_hash="$hash"; same_since="$now"; stall_sent=0; q_sent=0
  fi
  idle=$((now - same_since))

  # 1) Automatische Fortsetzung gestoppt -> Fortsetzungs-Prompt senden
  if printf '%s' "$pane" | grep -Eiq 'Automatic continue stopped|automatic continue.*(stopped|paused)'; then
    if [ $((now - last_cont)) -ge "$COOLDOWN" ]; then
      tmux send-keys -t "$SESS" -l "$CONTINUE_PROMPT"
      sleep 1
      tmux send-keys -t "$SESS" Enter
      last_cont="$now"
      wlog "Fortsetzungs-Prompt gesendet"
      notify "auto-claude: $SESS" "Automatisches Weiterlaufen war gestoppt - Fortsetzungs-Prompt gesendet."
    fi
  fi

  # 2) Offene Rückfrage (Bildschirm >= 2 Intervalle unverändert)
  if [ "$q_sent" -eq 0 ] && [ "$idle" -ge $((WATCHDOG_INTERVAL * 2)) ] \
     && printf '%s' "$pane" | tail -n 15 | grep -Eiq 'Do you want to|\(y/n\)|\[Y/n\]|Enter to confirm|Esc to cancel'; then
    q_sent=1
    wlog "Offene Rückfrage erkannt"
    notify "auto-claude: $SESS" "Claude wartet vermutlich auf eine Eingabe/Freigabe. Bitte ansehen: auto-claude attach"
  fi

  # 3) Lange Inaktivität
  if [ "$stall_sent" -eq 0 ] && [ "$idle" -ge $((STALL_MINUTES * 60)) ]; then
    stall_sent=1
    if printf '%s' "$pane" | grep -Eiq 'limit.*reset|resets? (at|in)|usage limit'; then
      msg="Limit erreicht - wartet auf Reset (seit $((idle / 60)) Min ohne Änderung)."
    else
      msg="Keine Bildschirmänderung seit $((idle / 60)) Min. Hängt Claude?"
    fi
    wlog "$msg"
    notify "auto-claude: $SESS" "$msg"
  fi
  sleep "$WATCHDOG_INTERVAL"
done
wlog "tmux-Session beendet - Watchdog endet"
notify "auto-claude: $SESS" "Session beendet."
exit 0
