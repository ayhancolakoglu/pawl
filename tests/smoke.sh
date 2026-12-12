#!/bin/bash
# tests/smoke.sh - self-test without a real Claude run and without network/reviewer costs.
# Uses a temporary AC_HOME and mini Git repos; cleans up afterwards. Exit 0 = everything ok.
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
check "help" bash "$ROOT/auto-claude" help >/dev/null 2>&1
check "status" bash "$ROOT/auto-claude" status >/dev/null 2>&1
check "doctor" bash "$ROOT/auto-claude" doctor >/dev/null 2>&1
check "help is in English" bash -c 'bash "$1" help | grep -q "^Commands:"' _ "$ROOT/auto-claude"

echo "[3] verify.sh"
R="$TMP/repo"; mkdir -p "$R"; cd "$R"
git init -q . && git config user.email t@example.com && git config user.name t
echo "# t" > README.md; git add README.md; git commit -qm init
check "passes with an allowed file" bash "$ROOT/verify.sh" "$R" t1 >/dev/null 2>&1
echo "X=1" > .env
OUT="$(bash "$ROOT/verify.sh" "$R" t1 2>&1)"; RC=$?
check "fails on .env (exit 1)" [ "$RC" -eq 1 ]
check "reports .env" grep -q '\.env' <<<"$OUT"
check "result line says FAILED" grep -q 'RESULT: FAILED' "$AC_HOME/state/t1/last-verify.log"
rm .env
echo "KEY=1" > .env.example; echo x > server.pem; echo x > id_rsa; echo '{}' > credentials.json
OUT="$(bash "$ROOT/verify.sh" "$R" t1 2>&1)"; RC=$?
check "secrets (*.pem, id_rsa, credentials.json) forbidden, .env.example allowed" bash -c '[ '"$RC"' -eq 1 ] && ! grep -q "env.example" <<<"$1" && grep -q "server.pem" <<<"$1" && grep -q "id_rsa" <<<"$1" && grep -q "credentials.json" <<<"$1"' _ "$OUT"
rm -f .env.example server.pem id_rsa credentials.json
mkdir -p private; echo x > private/data.txt; echo 'a,b' > table.csv
check "csv/folders allowed by default" bash "$ROOT/verify.sh" "$R" t1 >/dev/null 2>&1
mkdir -p "$AC_HOME/repos"; printf 'FORBIDDEN_REGEX="^private/|\\.csv$"\n' > "$AC_HOME/repos/repo.env"
OUT="$(bash "$ROOT/verify.sh" "$R" t1 2>&1)"; RC=$?
check "FORBIDDEN_REGEX from repos/<name>.env takes effect" bash -c '[ '"$RC"' -eq 1 ] && grep -q "private/data.txt" <<<"$1" && grep -q "table.csv" <<<"$1"' _ "$OUT"
echo "X=1" > .env; OUT="$(bash "$ROOT/verify.sh" "$R" t1 2>&1)"
check "defaults stay active despite FORBIDDEN_REGEX (.env)" grep -q 'FAIL forbidden-files' <<<"$OUT"
rm -f .env; rm -rf private table.csv
printf 'ALLOW_REGEX="^private/"\nFORBIDDEN_REGEX="^private/"\n' > "$AC_HOME/repos/repo.env"; mkdir -p private; echo x > private/data.txt
check "ALLOW_REGEX lifts a forbidden match" bash "$ROOT/verify.sh" "$R" t1 >/dev/null 2>&1
rm -rf private; rm -f "$AC_HOME/repos/repo.env"

echo "[3b] review.sh filters forbidden files"
mkdir -p "$TMP/bin2"; printf '#!/bin/bash\nfor a in "$@"; do :; done\necho "$@"; echo "VERDICT: OK"\n' > "$TMP/bin2/agy"; chmod +x "$TMP/bin2/agy"
echo "SECRETVALUE=abc" > .env; echo "normal change" >> README.md
PATH="$TMP/bin2:$PATH" AC_REVIEWER=agy bash "$ROOT/review.sh" "$R" t6 >/dev/null 2>&1
check "review.md contains no .env contents" bash -c '! grep -q SECRETVALUE "$1/state/t6/review.md"' _ "$AC_HOME"
check "review.md contains the normal change" grep -q "normal change" "$AC_HOME/state/t6/review.md"
rm -f .env
printf 'VERIFY_CMD="exit 3"\n' > "$AC_HOME/repo.env"; mkdir -p "$AC_HOME/repos"; cp "$AC_HOME/repo.env" "$AC_HOME/repos/repo.env"
bash "$ROOT/verify.sh" "$R" t1 >/dev/null 2>&1; check "VERIFY_CMD from repos/<name>.env takes effect (fails)" [ $? -eq 1 ]
rm -f "$AC_HOME/repos/repo.env"

echo "[4] stop-hook.sh"
IN='{"session_id":"abc","cwd":"'"$R"'","stop_hook_active":false}'
OUT="$(printf '%s' "$IN" | env -u AC_SESSION bash "$ROOT/stop-hook.sh")"
check "without AC_SESSION: silent, exit 0" [ -z "$OUT" ]
echo "X=1" > "$R/.env"
OUT="$(printf '%s' "$IN" | AC_SESSION=t2 AC_REPO="$R" bash "$ROOT/stop-hook.sh")"
check "fail -> JSON decision=block" bash -c 'printf "%s" "$1" | perl -MJSON::PP -e "local \$/; my \$j=decode_json(<STDIN>); exit(\$j->{decision} eq q(block) && length \$j->{reason} ? 0 : 1)"' _ "$OUT"
check "block reason is in English" grep -q 'automatic checks' <<<"$OUT"
for i in 1 2 3 4 5 6; do OUT="$(printf '%s' "$IN" | AC_SESSION=t2 AC_REPO="$R" bash "$ROOT/stop-hook.sh")"; done
check "hook gives up after MAX_HOOK_BLOCKS (empty)" [ -z "$OUT" ]
rm "$R/.env"
OUT="$(printf '%s' "$IN" | AC_SESSION=t3 AC_REPO="$R" bash "$ROOT/stop-hook.sh")"
check "pass -> empty (stop allowed)" [ -z "$OUT" ]

echo "[5] review.sh with stubs (no real reviewer)"
cat > "$TMP/bin/agy" <<'EOF'
#!/bin/bash
echo "Looks good."; echo "VERDICT: OK"
EOF
cat > "$TMP/bin/codex" <<'EOF'
#!/bin/bash
[ "$1" = "login" ] && exit 1
exit 1
EOF
chmod +x "$TMP/bin/agy" "$TMP/bin/codex"
echo "new line" >> "$R/README.md"
PATH="$TMP/bin:$PATH" AC_REVIEWER=both bash "$ROOT/review.sh" "$R" t4 >/dev/null 2>&1
check "both: exit 0 (agy ok, codex skipped)" [ $? -eq 0 ]
check "review.md: agy section" grep -q 'agy' "$AC_HOME/state/t4/review.md"
check "review.md: codex skipped (not logged in)" grep -q 'not logged in' "$AC_HOME/state/t4/review.md"
cat > "$TMP/bin/agy" <<'EOF'
#!/bin/bash
echo "Bug in README"; echo "VERDICT: ISSUES"
EOF
PATH="$TMP/bin:$PATH" AC_REVIEWER=agy bash "$ROOT/review.sh" "$R" t5 >/dev/null 2>&1
check "agy ISSUES -> exit 2" [ $? -eq 2 ]
PATH="$TMP/bin:$PATH" AC_REVIEWER=foo bash "$ROOT/review.sh" "$R" t5 >/dev/null 2>&1
check "invalid reviewer -> exit 64" [ $? -eq 64 ]

echo "[6] notify.sh (dry run)"
OUT="$(NOTIFY_DRYRUN=1 bash "$ROOT/notify.sh" "Title" "Text")"
check "dry run" grep -q 'dry-run' <<<"$OUT"

echo "[7] watchdog.sh (only if tmux is available)"
if command -v tmux >/dev/null 2>&1; then
  S="ac-selftest-$$"
  tmux new-session -d -s "$S" "bash -c 'echo Automatic continue stopped; cat > $TMP/received.txt'"
  sleep 1
  WATCHDOG_INTERVAL=1 NOTIFY_DRYRUN=1 bash "$ROOT/watchdog.sh" "$S" "$TMP/wd" >/dev/null 2>&1 &
  WP=$!
  sleep 5
  tmux kill-session -t "$S" 2>/dev/null
  sleep 3; kill "$WP" 2>/dev/null; wait "$WP" 2>/dev/null
  check "continuation prompt arrived via send-keys" grep -q 'continue working' "$TMP/received.txt"
  check "watchdog exits after session end (log)" grep -q 'watchdog exiting' "$TMP/wd/watchdog.log"
else
  echo "  --   tmux missing, skipped"
fi

echo
echo "Result: $PASS ok, $FAILN failed"
[ "$FAILN" -eq 0 ]
