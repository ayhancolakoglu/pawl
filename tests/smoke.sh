#!/bin/bash
# tests/smoke.sh - Selbsttest ohne echten Claude-Lauf und ohne Netzwerk-/Reviewer-Kosten.
# Nutzt ein temporäres AC_HOME und Mini-Git-Repos; räumt danach auf. Exit 0 = alles ok.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
TMP="$(mktemp -d /tmp/auto-claude-smoketest.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT
export AC_HOME="$TMP/home"; mkdir -p "$AC_HOME/state" "$TMP/bin"
PASS=0; FAILN=0
ok() { PASS=$((PASS+1)); echo "  ok   $1"; }
bad() { FAILN=$((FAILN+1)); echo "  FAIL $1"; }
check() { local d="$1"; shift; if "$@"; then ok "$d"; else bad "$d"; fi; }

echo "[1] Syntax"
for s in auto-claude lib.sh notify.sh verify.sh stop-hook.sh review.sh watchdog.sh install.sh tests/smoke.sh; do
  check "bash -n $s" bash -n "$ROOT/$s"
done

echo "[2] help/status/doctor"
check "help" bash "$ROOT/auto-claude" help >/dev/null
check "status" bash "$ROOT/auto-claude" status >/dev/null
check "doctor" bash "$ROOT/auto-claude" doctor >/dev/null

echo "[3] verify.sh"
R="$TMP/repo"; mkdir -p "$R"; cd "$R"
git init -q . && git config user.email t@example.com && git config user.name t
echo "# t" > README.md; git add README.md; git commit -qm init
check "grün bei erlaubter Datei" bash "$ROOT/verify.sh" "$R" t1 >/dev/null
echo "X=1" > .env
OUT="$(bash "$ROOT/verify.sh" "$R" t1 2>&1)"; RC=$?
check "rot bei .env (exit 1)" [ "$RC" -eq 1 ]
check "meldet .env" grep -q '\.env' <<<"$OUT"
rm .env
mkdir -p tests/fixtures/golden/m7 ausgabe; echo a,b > tests/fixtures/golden/m7/x.csv; echo a,b > ausgabe/y.csv
OUT="$(bash "$ROOT/verify.sh" "$R" t1 2>&1)"; RC=$?
check "golden erlaubt, ausgabe/ verboten" bash -c '[ '"$RC"' -eq 1 ] && ! grep -q "golden" <<<"$1" && grep -q "ausgabe/y.csv" <<<"$1"' _ "$OUT"
rm -rf ausgabe tests
printf 'VERIFY_CMD="exit 3"\n' > "$AC_HOME/repo.env"; mkdir -p "$AC_HOME/repos"; cp "$AC_HOME/repo.env" "$AC_HOME/repos/repo.env"
bash "$ROOT/verify.sh" "$R" t1 >/dev/null 2>&1; check "VERIFY_CMD aus repos/<name>.env greift (rot)" [ $? -eq 1 ]
rm -f "$AC_HOME/repos/repo.env"

echo "[4] stop-hook.sh"
IN='{"session_id":"abc","cwd":"'"$R"'","stop_hook_active":false}'
OUT="$(printf '%s' "$IN" | env -u AC_SESSION bash "$ROOT/stop-hook.sh")"
check "ohne AC_SESSION: stumm, exit 0" [ -z "$OUT" ]
echo "X=1" > "$R/.env"
OUT="$(printf '%s' "$IN" | AC_SESSION=t2 AC_REPO="$R" bash "$ROOT/stop-hook.sh")"
check "rot -> JSON decision=block" bash -c 'printf "%s" "$1" | perl -MJSON::PP -e "local \$/; my \$j=decode_json(<STDIN>); exit(\$j->{decision} eq q(block) && length \$j->{reason} ? 0 : 1)"' _ "$OUT"
for i in 1 2 3 4 5 6; do OUT="$(printf '%s' "$IN" | AC_SESSION=t2 AC_REPO="$R" bash "$ROOT/stop-hook.sh")"; done
check "nach MAX_HOOK_BLOCKS gibt Hook auf (leer)" [ -z "$OUT" ]
rm "$R/.env"
OUT="$(printf '%s' "$IN" | AC_SESSION=t3 AC_REPO="$R" bash "$ROOT/stop-hook.sh")"
check "grün -> leer (Stop erlaubt)" [ -z "$OUT" ]

echo "[5] review.sh mit Attrappen (kein echter Reviewer)"
cat > "$TMP/bin/agy" <<'EOF'
#!/bin/bash
echo "Alles in Ordnung."; echo "VERDICT: OK"
EOF
cat > "$TMP/bin/codex" <<'EOF'
#!/bin/bash
[ "$1" = "login" ] && exit 1
exit 1
EOF
chmod +x "$TMP/bin/agy" "$TMP/bin/codex"
echo "neue zeile" >> "$R/README.md"
PATH="$TMP/bin:$PATH" AC_REVIEWER=both bash "$ROOT/review.sh" "$R" t4 >/dev/null 2>&1
check "both: Exit 0 (agy ok, codex übersprungen)" [ $? -eq 0 ]
check "review.md: agy-Abschnitt" grep -q 'agy' "$AC_HOME/state/t4/review.md"
check "review.md: codex übersprungen (nicht eingeloggt)" grep -q 'nicht eingeloggt' "$AC_HOME/state/t4/review.md"
cat > "$TMP/bin/agy" <<'EOF'
#!/bin/bash
echo "Bug in README"; echo "VERDICT: ISSUES"
EOF
PATH="$TMP/bin:$PATH" AC_REVIEWER=agy bash "$ROOT/review.sh" "$R" t5 >/dev/null 2>&1
check "agy ISSUES -> Exit 2" [ $? -eq 2 ]
PATH="$TMP/bin:$PATH" AC_REVIEWER=foo bash "$ROOT/review.sh" "$R" t5 >/dev/null 2>&1
check "ungültiger Reviewer -> Exit 64" [ $? -eq 64 ]

echo "[6] notify.sh (Dry-Run)"
OUT="$(NOTIFY_DRYRUN=1 bash "$ROOT/notify.sh" "Titel" "Text")"
check "Dry-Run" grep -q 'dry-run' <<<"$OUT"

echo "[7] watchdog.sh (nur wenn tmux vorhanden)"
if command -v tmux >/dev/null 2>&1; then
  S="ac-selftest-$$"
  tmux new-session -d -s "$S" "bash -c 'echo Automatic continue stopped; cat > $TMP/received.txt'"
  sleep 1
  WATCHDOG_INTERVAL=1 NOTIFY_DRYRUN=1 bash "$ROOT/watchdog.sh" "$S" "$TMP/wd" >/dev/null 2>&1 &
  WP=$!
  sleep 5
  tmux kill-session -t "$S" 2>/dev/null
  sleep 3; kill "$WP" 2>/dev/null; wait "$WP" 2>/dev/null
  check "Fortsetzungs-Prompt per send-keys angekommen" grep -q 'weiter' "$TMP/received.txt"
  check "Watchdog endet nach Session-Ende (Log)" grep -q 'Watchdog endet' "$TMP/wd/watchdog.log"
else
  echo "  --   tmux fehlt, übersprungen"
fi

echo
echo "Ergebnis: $PASS ok, $FAILN fehlgeschlagen"
[ "$FAILN" -eq 0 ]
