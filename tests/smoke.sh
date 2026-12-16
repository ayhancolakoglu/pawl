#!/bin/bash
# tests/smoke.sh - self-test without a real Claude run and without network/reviewer costs.
# Uses a temporary AC_HOME and mini Git repos; cleans up afterwards. Exit 0 = everything ok.
set -uo pipefail
# Run from a git hook in a worktree (lefthook pre-push), git exports GIT_DIR and friends: left set,
# every test repo below would be the developer's own repository (commits, config, pushes to origin)
while read -r v; do unset "$v"; done < <(git rev-parse --local-env-vars)
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
TMP="$(mktemp -d /tmp/pawl-smoketest.XXXXXX)"
# On exit, also end every tmux session this run started, even after a failed test
smoke_cleanup() {
  local sn cmd
  while IFS= read -r sn; do
    cmd="$(tmux list-panes -t "=$sn:" -F '#{pane_start_command}' 2>/dev/null)"
    # its command names $TMP, or it is a test run with a state folder in this run's AC_HOME
    case "$cmd" in *"$TMP"*) tmux kill-session -t "=$sn" 2>/dev/null; continue ;; esac
    [ -d "$TMP/home/state/$sn" ] && tmux kill-session -t "=$sn" 2>/dev/null
  done < <(tmux list-sessions -F '#{session_name}' 2>/dev/null)
  rm -rf "$TMP"
}
trap smoke_cleanup EXIT
export AC_HOME="$TMP/home"; mkdir -p "$AC_HOME/state" "$TMP/bin"
# A Git identity for the commits the tests make (CI machines have none configured)
# Do not wait long for Claude Code's trust question (stub claude never shows it, except in [13])
export AC_TRUST_WAIT=1
export UPDATE_CHECK=0 # no requests to GitHub; section [19] tests the check with a fake curl
export AC_CLAUDE_VERSION=2.1.346 # what "claude --version" of the stub claude would say
export GIT_AUTHOR_NAME=smoketest GIT_AUTHOR_EMAIL=smoketest@example.com
export GIT_COMMITTER_NAME=smoketest GIT_COMMITTER_EMAIL=smoketest@example.com
PASS=0; FAILN=0
ok() { PASS=$((PASS+1)); echo "  ok   $1"; }
bad() { FAILN=$((FAILN+1)); echo "  FAIL $1"; }
check() { local d="$1"; shift; if "$@"; then ok "$d"; else bad "$d"; fi; }

echo "[1] Syntax"
for s in pawl auto-claude lib.sh notify.sh notify-hook.sh verify.sh stop-hook.sh review.sh watchdog.sh install.sh tests/smoke.sh; do
  check "bash -n $s" bash -n "$ROOT/$s"
done
for s in "$ROOT"/cli/*.sh; do
  check "bash -n cli/${s##*/}" bash -n "$s"
done

echo "[2] help/status/doctor"
check "help" bash "$ROOT/pawl" help >/dev/null 2>&1
check "status" bash "$ROOT/pawl" status >/dev/null 2>&1
check "doctor" bash "$ROOT/pawl" doctor >/dev/null 2>&1
check "help is in English" bash -c 'bash "$1" help | grep -q "^Settings$"' _ "$ROOT/pawl"
check "version" bash -c 'bash "$1" version | grep -Eq "^pawl [0-9]+\.[0-9]+\.[0-9]+( \([0-9a-f]{7}\))?$"' _ "$ROOT/pawl"
check "help <command> shows the command's usage" bash -c 'bash "$1" help start | grep -q "^Usage: pawl start"' _ "$ROOT/pawl"
check "<command> --help works too" bash -c 'bash "$1" set --help | grep -q "reviewer SLOT"' _ "$ROOT/pawl"
check "unknown command -> exit 1 with a hint" bash -c '! bash "$1" bogus >/dev/null 2>&1 && bash "$1" bogus 2>&1 | grep -q "pawl help"' _ "$ROOT/pawl"
check "no command without a terminal prints help" bash -c 'bash "$1" </dev/null | grep -q "^Usage: pawl"' _ "$ROOT/pawl"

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
# claude as a reviewer: a separate headless Claude Code with no tools, in an empty folder, only the diff
mkdir -p "$TMP/bin-rv"
cat > "$TMP/bin-rv/claude" <<EOF
#!/bin/bash
printf '%s\n' "\$@" > "$TMP/rv-args.txt"; pwd -P > "$TMP/rv-cwd.txt"; cat > "$TMP/rv-prompt.txt"
echo "Fine."; echo "VERDICT: \${RV_VERDICT:-OK}"
EOF
chmod +x "$TMP/bin-rv/claude"
PATH="$TMP/bin-rv:$PATH" AC_REVIEWER=claude bash "$ROOT/review.sh" "$R" t5c >/dev/null 2>&1
check "claude reviewer: OK -> exit 0, shown as Claude Code review" bash -c '[ "$1" -eq 0 ] && grep -q "^## claude (Claude Code review)" "$2"' _ $? "$AC_HOME/state/t5c/review.md"
# both flags must be there, each followed by an empty argument (no tools, no setting sources)
EMPTYARGS='$0=="--tools"{t=NR} t&&NR==t+1&&$0==""{ok++} $0=="--setting-sources"{s=NR} s&&NR==s+1&&$0==""{ok++} END{exit ok!=2}'
check "claude reviewer: -p without tools, settings or MCP, outside the repo, diff in the prompt" bash -c 'grep -qx -- -p "$1" && awk "$5" "$1" && grep -qx -- --strict-mcp-config "$1" && [ "$(cat "$2")" != "$4" ] && grep -q "new line" "$3"' _ "$TMP/rv-args.txt" "$TMP/rv-cwd.txt" "$TMP/rv-prompt.txt" "$(cd "$R" && pwd -P)" "$EMPTYARGS"
PATH="$TMP/bin-rv:$PATH" RV_VERDICT=ISSUES AC_REVIEWER=claude,agy bash "$ROOT/review.sh" "$R" t5c >/dev/null 2>&1
check "claude reviewer: ISSUES -> exit 2" [ $? -eq 2 ]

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
  # Run looks finished: checks passed for the current repo state -> the stall message says so
  S="ac-selftest-done-$$"
  W="$TMP/wdrepo"; mkdir -p "$W" "$TMP/wd2"; git -C "$W" init -q; echo x > "$W/a.txt"
  . "$ROOT/lib.sh"; ac_fingerprint "$W" > "$TMP/wd2/last-ok-fp"
  tmux new-session -d -s "$S" "sleep 30"
  STALL_MINUTES=0 WATCHDOG_INTERVAL=1 NOTIFY_DRYRUN=1 bash "$ROOT/watchdog.sh" "$S" "$TMP/wd2" "$W" >/dev/null 2>&1 &
  WP=$!
  sleep 3
  tmux kill-session -t "$S" 2>/dev/null
  sleep 2; kill "$WP" 2>/dev/null; wait "$WP" 2>/dev/null
  check "stall message says the run looks finished when checks passed" grep -q 'Looks finished.*pawl stop' "$TMP/wd2/watchdog.log"

  # stop also ends processes that would outlive the tmux session (e.g. a running hook/reviewer)
  S="ac-selftest-stop-$$"
  tmux new-session -d -s "$S" "bash -c 'nohup sleep 300 >/dev/null 2>&1 & echo \$! > $TMP/orphan.pid; wait'"
  sleep 1
  OUT="$(NOTIFY_DRYRUN=1 bash "$ROOT/pawl" stop "$S" 2>&1)"
  check "stop ends the tmux session" bash -c '! tmux has-session -t "$1" 2>/dev/null' _ "$S"
  check "stop ends leftover child processes" bash -c '! kill -0 "$(cat "$1")" 2>/dev/null' _ "$TMP/orphan.pid"
  check "stop sends a notification" grep -q 'dry-run.*Stopped' <<<"$OUT"
  check "stop is logged" grep -q 'Stopped via pawl stop' "$AC_HOME/state/$S/watchdog.log"

  # stop --after-milestone: Claude is asked to finish the milestone, the hook ends the run once checks pass
  S="ac-selftest-ms-$$"
  M="$TMP/msrepo"; mkdir -p "$M"; git -C "$M" init -q; git -C "$M" config user.email t@example.com; git -C "$M" config user.name t
  echo "# m" > "$M/README.md"; git -C "$M" add README.md; git -C "$M" commit -qm init
  tmux new-session -d -s "$S" "cat > $TMP/ms-received.txt"
  sleep 1
  OUT="$(NOTIFY_DRYRUN=1 bash "$ROOT/pawl" stop "$S" --after-milestone 2>&1)"
  sleep 1
  check "after-milestone: message sent to Claude" grep -q 'Finish the milestone you are working on' "$TMP/ms-received.txt"
  check "after-milestone: session keeps running" tmux has-session -t "$S"
  check "after-milestone: stop request recorded" [ -f "$AC_HOME/state/$S/stop-requested" ]
  check "status shows the stop request" bash -c 'bash "$1" status | grep -q "Stop after milestone: requested"' _ "$ROOT/pawl"
  echo dirty > "$M/new.txt"
  MIN='{"session_id":"abc","cwd":"'"$M"'","stop_hook_active":false}'
  OUT="$(printf '%s' "$MIN" | NOTIFY_DRYRUN=1 AC_SESSION="$S" AC_REPO="$M" bash "$ROOT/stop-hook.sh")"
  check "after-milestone: uncommitted work -> block asking to commit" grep -q 'Commit your finished work' <<<"$OUT"
  check "after-milestone: session not ended while work is uncommitted" tmux has-session -t "$S"
  git -C "$M" add new.txt; git -C "$M" commit -qm milestone
  OUT="$(printf '%s' "$MIN" | NOTIFY_DRYRUN=1 AC_SESSION="$S" AC_REPO="$M" bash "$ROOT/stop-hook.sh")"
  check "after-milestone: clean + checks passed -> hook allows the stop" [ -z "$OUT" ]
  for i in 1 2 3 4 5 6 7 8; do tmux has-session -t "$S" 2>/dev/null || break; sleep 1; done
  check "after-milestone: session ended by itself" bash -c '! tmux has-session -t "$1" 2>/dev/null' _ "$S"
  for i in 1 2 3 4 5; do grep -q "stop (after milestone)" "$AC_HOME/state/$S/watchdog.log" 2>/dev/null && break; sleep 1; done
  check "after-milestone: end is logged" grep -q 'Stopped via pawl stop (after milestone)' "$AC_HOME/state/$S/watchdog.log"
  check "after-milestone: request cleared" [ ! -f "$AC_HOME/state/$S/stop-requested" ]
else
  echo "  --   tmux missing, skipped"
fi

echo "[8] pawl init (--template, no Claude)"
I="$TMP/initproj"
OUT="$(bash "$ROOT/pawl" init "$I" "A small local CSV checker" --template 2>&1)"; RC=$?
check "init --template exits 0" [ "$RC" -eq 0 ]
check "creates .git" [ -d "$I/.git" ]
check "branch is main" [ "$(git -C "$I" branch --show-current)" = "main" ]
check "creates .gitignore" [ -f "$I/.gitignore" ]
check ".gitignore ignores .env" grep -qx '\.env' "$I/.gitignore"
check "creates docs/PLAN.md" [ -f "$I/docs/PLAN.md" ]
check "plan contains the idea" grep -q 'CSV checker' "$I/docs/PLAN.md"
check "plan keeps the backticked docs/PLAN.md text" grep -q 'items in `docs/PLAN.md`' "$I/docs/PLAN.md"
check "plan keeps the code fence" grep -q '^```bash$' "$I/docs/PLAN.md"
check "plan has milestones M1-M4" bash -c 'for m in M1 M2 M3 M4; do grep -q -- "- \[ \] $m:" "$1" || exit 1; done' _ "$I/docs/PLAN.md"
check "initial commit exists" bash -c 'git -C "$1" log --format=%s | grep -qx "Add initial project plan"' _ "$I"
# a ~ path from the dashboard (/init ~/x) reaches pawl unexpanded: it means $HOME, not ./~
( cd "$TMP" && HOME="$TMP/fakehome" bash "$ROOT/pawl" init '~/tilde-proj' "x" --template --no-commit >/dev/null 2>&1 )
OUT2="$( cd "$TMP" && bash "$ROOT/pawl" init "das spiel dame" --template --no-commit 2>&1 )"; RC=$?
check "init: an idea alone (spaces, no folder) is refused with a hint, no folder made" bash -c '[ "$1" -ne 0 ] && grep -q "looks like an idea, not a folder" <<<"$2" && [ ! -e "$3/das spiel dame" ]' _ "$RC" "$OUT2" "$TMP"
NG="$TMP/nogit"; mkdir -p "$NG" "$TMP/bin-ng"
printf '#!/bin/bash\nsleep 5\n' > "$TMP/bin-ng/claude"; chmod +x "$TMP/bin-ng/claude"   # never the real claude
PATH="$TMP/bin-ng:$PATH" bash "$ROOT/pawl" start "$NG" --goal x --name nogit </dev/null >/dev/null 2>&1
check "start: a folder without git becomes a repo on main with a first commit" bash -c '[ "$(git -C "$1" symbolic-ref --short HEAD)" = main ] && [ "$(git -C "$1" log --format=%s)" = "chore: init" ]' _ "$NG"
bash "$ROOT/pawl" stop nogit >/dev/null 2>&1
# init --start: the run starts right after the plan, and the dashboard learns its name (AC_UI_OPEN)
SNN="startnow$$"; SN="$TMP/$SNN"
OUT2="$( cd "$TMP" && PATH="$TMP/bin-ng:$PATH" AC_UI_OPEN="$TMP/ui-open" bash "$ROOT/pawl" init "$SN" "x" --template --start </dev/null 2>&1 )"
check "init --start: the run starts on docs/PLAN.md right after the plan" bash -c 'grep -q "^Started: pawl-$2 " <<<"$1" && tmux has-session -t "=pawl-$2"' _ "$OUT2" "$SNN"
check "init --start: the started run is handed to the dashboard to open" bash -c '[ "$(cat "$1")" = "pawl-$2" ]' _ "$TMP/ui-open" "$SNN"
check "init --start: says which reviewers and auto-push the run gets" grep -q "^Run settings: reviewer none, auto-push off" <<<"$OUT2"
bash "$ROOT/pawl" stop "pawl-$SNN" >/dev/null 2>&1
# the planning session (Claude Code and anything it runs) never sees where the dashboard reads the run
printf '#!/bin/bash\nprintf "%%s" "${AC_UI_OPEN:-unset}" > "%s/plan-env.txt"; mkdir -p docs; echo "# Plan" > docs/PLAN.md\n' "$TMP" > "$TMP/bin-ng/claude"
( cd "$TMP" && PATH="$TMP/bin-ng:$PATH" AC_UI_OPEN="$TMP/ui-open2" bash "$ROOT/pawl" init "$TMP/planenv" "x" --no-start </dev/null >/dev/null 2>&1 )
check "init: the planning session does not get AC_UI_OPEN, and --no-start hands nothing over" bash -c '[ "$(cat "$1")" = unset ] && [ ! -e "$2" ]' _ "$TMP/plan-env.txt" "$TMP/ui-open2"
printf '#!/bin/bash\nsleep 5\n' > "$TMP/bin-ng/claude"
OUT2="$( cd "$TMP" && PATH="$TMP/bin-ng:$PATH" bash "$ROOT/pawl" init "$TMP/nostart" "x" --template </dev/null 2>&1 )"
check "init without a terminal starts nothing and prints the start command" bash -c 'grep -q "pawl start .*--plan docs/PLAN.md" <<<"$1" && ! grep -q "^Started:" <<<"$1" && ! tmux has-session -t =pawl-nostart 2>/dev/null' _ "$OUT2"
# init asks for the reviewers and auto-push (in a terminal) and keeps them as the repo's defaults
RS="$TMP/runsettings"; mkdir -p "$RS"
OUT2="$(bash -c 'onoff() { if [ "${1:-0}" = 1 ]; then echo on; else echo off; fi; }; . "$1/lib.sh"; . "$1/cli/init.sh"; ac_load_config; ask_run_settings "$2"' _ "$ROOT" "$RS" <<<$'foo\nclaude,codex\ny' 2>&1)"
check "init: an unknown reviewer is asked again, then reviewers and auto-push are saved" bash -c 'grep -q "Unknown reviewer" <<<"$1" && grep -qx "REVIEWER=\"claude,codex\"" "$2" && grep -qx "AUTO_PUSH=\"1\"" "$2"' _ "$OUT2" "$AC_HOME/repos/runsettings.env"
OUT2="$(bash -c 'onoff() { if [ "${1:-0}" = 1 ]; then echo on; else echo off; fi; }; . "$1/lib.sh"; . "$1/cli/init.sh"; ac_load_config; ask_run_settings "$2"' _ "$ROOT" "$RS" <<<$'\n\n' 2>&1)"
check "init: Enter keeps the saved reviewers and auto-push" bash -c 'grep -q "Reviewer \[claude,codex\]" <<<"$1" && grep -qx "REVIEWER=\"claude,codex\"" "$2" && grep -qx "AUTO_PUSH=\"1\"" "$2"' _ "$OUT2" "$AC_HOME/repos/runsettings.env"
printf '# kept\nPERMIT_NETWORK="1"\n' > "$TMP/multi.env"
bash -c '. "$1/lib.sh"; ac_set_env_value "$2" REVIEWER claude AUTO_PUSH 0' _ "$ROOT" "$TMP/multi.env"
check "settings: several keys in one write, other lines kept" bash -c '[ "$(cat "$1")" = "$(printf "# kept\nPERMIT_NETWORK=\"1\"\nREVIEWER=\"claude\"\nAUTO_PUSH=\"0\"")" ] && ! ls "$1".tmp.* >/dev/null 2>&1' _ "$TMP/multi.env"
check "init: ~/dir is created under \$HOME, not as ./~" bash -c '[ -f "$1/fakehome/tilde-proj/docs/PLAN.md" ] && [ ! -e "$1/~" ]' _ "$TMP"
check "commit contains only .gitignore and docs/PLAN.md" [ "$(git -C "$I" show --name-only --format= HEAD | sort | tr '\n' ' ')" = ".gitignore docs/PLAN.md " ]
check "prints the start command, without overriding the saved reviewer" bash -c 'grep -q -- "--plan docs/PLAN.md$" <<<"$1" && ! grep -q -- "--reviewer" <<<"$1"' _ "$OUT"
check "help lists init" bash -c 'bash "$1" help | grep -q "^  init <dir>"' _ "$ROOT/pawl"
cp "$I/docs/PLAN.md" "$TMP/plan.bak"
bash "$ROOT/pawl" init "$I" "another idea" --template >/dev/null 2>&1; RC=$?
check "second init without --force fails" [ "$RC" -ne 0 ]
check "second init does not overwrite docs/PLAN.md" cmp -s "$I/docs/PLAN.md" "$TMP/plan.bak"
bash "$ROOT/pawl" init "$I" "rewritten idea" --template --force >/dev/null 2>&1; RC=$?
check "--force overwrites docs/PLAN.md" bash -c '[ '"$RC"' -eq 0 ] && grep -q "rewritten idea" "$1/docs/PLAN.md"' _ "$I"
J="$TMP/initexisting"; mkdir -p "$J"; echo "keep-me" > "$J/.gitignore"
git -C "$J" init -q; git -C "$J" config user.email t@example.com; git -C "$J" config user.name t
echo "other" > "$J/other.txt"
OUT="$(bash "$ROOT/pawl" init "$J" --template --no-commit 2>&1)"; RC=$?
check "existing dir without idea works with --template" [ "$RC" -eq 0 ]
check "existing .gitignore preserved" grep -qx 'keep-me' "$J/.gitignore"
check "--no-commit creates no commit" bash -c '! git -C "$1" rev-parse -q --verify HEAD >/dev/null' _ "$J"
check "--no-commit leaves other.txt untracked" bash -c 'git -C "$1" status --porcelain | grep -q "?? other.txt"' _ "$J"
bash "$ROOT/pawl" init "$TMP/initnoidea" </dev/null >/dev/null 2>&1; RC=$?
check "interactive mode without idea and without terminal fails cleanly (no Claude)" [ "$RC" -ne 0 ]
bash "$ROOT/pawl" init >/dev/null 2>&1; RC=$?
check "init without directory fails" [ "$RC" -ne 0 ]

echo "[9] session base, reviewer failures, review before push"
export NOTIFY_DRYRUN=1
B="$TMP/baserepo"; mkdir -p "$B"; cd "$B" || exit 1
git init -q -b feature . && git config user.email t@example.com && git config user.name t
echo base > a.txt; git add a.txt; git commit -qm base
SD="$AC_HOME/state/b1"; mkdir -p "$SD"; git rev-parse HEAD > "$SD/base-sha"
echo one > one.txt; git add one.txt; git commit -qm one
echo two > two.txt; git add two.txt; git commit -qm two
printf '#!/bin/bash\nprintf "%%s\\n" "$@" > "$(dirname "$0")/agy-prompt.txt"; echo "VERDICT: OK"\n' > "$TMP/bin/agy"
chmod +x "$TMP/bin/agy"
PATH="$TMP/bin:$PATH" AC_REVIEWER=agy bash "$ROOT/review.sh" "$B" b1 >/dev/null 2>&1
check "review covers every commit since the session base" bash -c 'grep -q "^+one" "$1" && grep -q "^+two" "$1"' _ "$TMP/bin/agy-prompt.txt"
echo "X=1" > .env; git add -f .env; git commit -qm "add env"; git rm -q .env; git commit -qm "remove env"
bash "$ROOT/verify.sh" "$B" b1 >/dev/null 2>&1
check "verify fails on .env committed and removed during the session" [ $? -eq 1 ]
bash "$ROOT/verify.sh" "$B" b-nobase >/dev/null 2>&1
check "without a session base the old behavior stays (passes)" [ $? -eq 0 ]
E="$TMP/emptyrepo"; mkdir -p "$E"; git -C "$E" init -q; git -C "$E" config user.email t@example.com; git -C "$E" config user.name t
mkdir -p "$AC_HOME/state/e1"; echo root > "$AC_HOME/state/e1/base-sha"
echo k > "$E/server.key"; git -C "$E" add server.key; git -C "$E" commit -qm k; git -C "$E" rm -q server.key; git -C "$E" commit -qm rm
bash "$ROOT/verify.sh" "$E" e1 >/dev/null 2>&1
check "base 'root' (no commits at start) also covers all commits" [ $? -eq 1 ]

git -C "$B" reset -q --hard HEAD~2
printf '#!/bin/bash\necho "Looks fine, no verdict here."\n' > "$TMP/bin/agy"
PATH="$TMP/bin:$PATH" AC_REVIEWER=agy bash "$ROOT/review.sh" "$B" b2 >/dev/null 2>&1
check "answer without VERDICT -> exit 3 (not OK)" [ $? -eq 3 ]
printf '#!/bin/bash\nexit 7\n' > "$TMP/bin/agy"
PATH="$TMP/bin:$PATH" AC_REVIEWER=agy bash "$ROOT/review.sh" "$B" b2 >/dev/null 2>&1
check "reviewer error -> exit 3" [ $? -eq 3 ]
check "review.md says the diff was not reviewed" grep -q 'NOT reviewed' "$AC_HOME/state/b2/review.md"
PATH="$TMP/bin:$PATH" AC_REVIEWER=both bash "$ROOT/review.sh" "$B" b2 >/dev/null 2>&1
check "both: agy error + codex not logged in -> exit 3" [ $? -eq 3 ]
printf '#!/bin/bash\necho "I first thought VERDICT: ISSUES, but no."; echo "VERDICT: OK"\n' > "$TMP/bin/agy"
PATH="$TMP/bin:$PATH" AC_REVIEWER=agy bash "$ROOT/review.sh" "$B" b2 >/dev/null 2>&1
check "the last VERDICT line wins" [ $? -eq 0 ]

printf '#!/bin/bash\nexit 7\n' > "$TMP/bin/agy"
IN='{"session_id":"abc","cwd":"'"$B"'","stop_hook_active":false}'
OUT="$(printf '%s' "$IN" | PATH="$TMP/bin:$PATH" AC_SESSION=b3 AC_REPO="$B" AC_REVIEWER=agy bash "$ROOT/stop-hook.sh")"
check "stop-hook: reviewer failure does not block" [ -z "$OUT" ]
check "stop-hook: failed review is not recorded as done (retried next stop)" [ ! -f "$AC_HOME/state/b3/last-review-fp" ]

# AUTO_PUSH: push only after an OK review, and the review sees the commits
REM="$TMP/remote.git"; git init -q --bare "$REM"; git -C "$B" remote add origin "$REM"
mkdir -p "$AC_HOME/state/b4"; git -C "$B" rev-parse HEAD > "$AC_HOME/state/b4/base-sha"
echo work >> "$B/a.txt"; git -C "$B" commit -qam work
printf '#!/bin/bash\necho "bug"; echo "VERDICT: ISSUES"\n' > "$TMP/bin/agy"
mkdir -p "$AC_HOME/repos"; printf 'MAX_REVIEW_BLOCKS=0\n' > "$AC_HOME/repos/baserepo.env"
printf '%s' "$IN" | PATH="$TMP/bin:$PATH" AC_SESSION=b4 AC_REPO="$B" AC_REVIEWER=agy AC_AUTO_PUSH=1 bash "$ROOT/stop-hook.sh" >/dev/null
check "AUTO_PUSH: nothing pushed while the review reports issues" bash -c '! git --git-dir="$1" rev-parse -q --verify refs/heads/feature >/dev/null' _ "$REM"
printf '#!/bin/bash\nprintf "%%s\\n" "$@" > "$(dirname "$0")/agy-prompt.txt"; echo "VERDICT: OK"\n' > "$TMP/bin/agy"
echo fix >> "$B/a.txt"; git -C "$B" commit -qam fix
printf '%s' "$IN" | PATH="$TMP/bin:$PATH" AC_SESSION=b4 AC_REPO="$B" AC_REVIEWER=agy AC_AUTO_PUSH=1 bash "$ROOT/stop-hook.sh" >/dev/null
check "AUTO_PUSH: pushed after an OK review" [ "$(git --git-dir="$REM" rev-parse -q --verify refs/heads/feature)" = "$(git -C "$B" rev-parse HEAD)" ]
check "AUTO_PUSH: the review saw the session commits (ran before the push)" bash -c 'grep -q "^+work" "$1" && grep -q "^+fix" "$1"' _ "$TMP/bin/agy-prompt.txt"
rm -f "$AC_HOME/repos/baserepo.env"
unset NOTIFY_DRYRUN
cd "$TMP" || exit 1

echo "[10] start: frozen per-repo settings, notes dir, start without caffeinate"
if command -v tmux >/dev/null 2>&1; then
  export NOTIFY_DRYRUN=1
  S10="$TMP/startrepo"; mkdir -p "$S10"
  git -C "$S10" init -q -b feature; git -C "$S10" config user.email t@example.com; git -C "$S10" config user.name t
  echo x > "$S10/a.txt"; git -C "$S10" add a.txt; git -C "$S10" commit -qm x
  printf 'VERIFY_CMD="exit 3"\n' > "$S10/.pawl.env"
  printf '#!/bin/bash\nprintf "%%s\\n" "$@" > "%s/claude-args.txt"\n' "$TMP" > "$TMP/bin/claude"
  chmod +x "$TMP/bin/claude"
  PATH="$TMP/bin:$PATH" bash "$ROOT/pawl" start "$S10" --goal "selftest" --name selftest10 >/dev/null 2>&1
  check "start exits 0" [ $? -eq 0 ]
  for _ in 1 2 3 4 5 6 7 8 9 10; do [ -f "$TMP/claude-args.txt" ] && break; sleep 1; done
  check "claude started even without caffeinate" [ -f "$TMP/claude-args.txt" ]
  check "no --add-dir (newer Claude Code asks to trust it and exits)" bash -c '! grep -qx -- "--add-dir" "$1"' _ "$TMP/claude-args.txt"
  check "claude may write to notes/ through an allow rule in the run settings" grep -q '"Edit(//.*/state/pawl-selftest10/notes/\*\*)"' "$AC_HOME/state/pawl-selftest10/hook-settings.json"
  check "the tmux status line says how to leave" bash -c 'tmux show-options -t "=pawl-selftest10:" status-right 2>/dev/null | grep -q "Ctrl+Q leaves"'
  check "Ctrl+Q detaches only in pawl sessions" bash -c 'tmux list-keys -T root C-q | grep -q "pawl-\*" && tmux list-keys -T root C-q | grep -q detach-client'

  check "rules point to notes/assumptions.md" grep -q 'notes/assumptions.md' "$AC_HOME/state/pawl-selftest10/rules.md"
  check "in-repo settings frozen at start" grep -q 'exit 3' "$AC_HOME/state/pawl-selftest10/repo-env.start"
  printf 'VERIFY_CMD="true"\nREVIEWER="none"\n' > "$S10/.pawl.env"
  bash "$ROOT/verify.sh" "$S10" pawl-selftest10 >/dev/null 2>&1
  check "editing .pawl.env during the run does not change the checks" [ $? -eq 1 ]
  bash "$ROOT/verify.sh" "$S10" manual >/dev/null 2>&1
  check "outside a run the live .pawl.env is used" [ $? -eq 0 ]
  PATH="$TMP/bin:$PATH" bash "$ROOT/pawl" stop pawl-selftest10 >/dev/null 2>&1
  unset NOTIFY_DRYRUN
else
  echo "  --   tmux missing, skipped"
fi
echo "[11] pawl ui (dashboard, read-only status parsing)"
if command -v node >/dev/null 2>&1 && [ "$(node -p 'process.versions.node.split(".")[0]')" -ge 20 ]; then
  check "ui --help" bash -c 'bash "$1" ui --help | grep -q "Keys:"' _ "$ROOT/pawl"
  check "ui --help lists the slash commands" bash -c 'bash "$1" ui --help | grep -q "/reviewer agy,codex"' _ "$ROOT/pawl"
  U="$AC_HOME/state/ac-uitest"; mkdir -p "$U/notes"
  echo root > "$U/base-sha"; printf '/goal Build the CSV importer\n' > "$U/prompt.txt"
  printf '#!/bin/bash\ncd /nonexistent || exit 1\nexport AC_REVIEWER=both\nexport AC_AUTO_PUSH=1\n' > "$U/launch.sh"
  printf 'verify x\nOK  custom\nRESULT: PASSED\n' > "$U/last-verify.log"
  printf '## agy (Gemini)\nsrc/a.py:3 bug\nVERDICT: ISSUES\n## codex (ChatGPT)\nfine\nVERDICT: OK\n' > "$U/review.md"
  printf 'OK  push\n== ci: gh run watch 1\nOK  ci\nRESULT: PASSED\n' > "$U/last-push.log"
  echo 1 > "$U/review-blocks"; echo 2 > "$U/hook-blocks"
  OUT="$(bash "$ROOT/pawl" ui --status ac-uitest 2>&1)"
  check "ui --status: shows the goal" grep -q '^goal: *Build the CSV importer' <<<"$OUT"
  check "ui /goal without a condition shows the goal" bash -c 'bash "$1" ui ac-uitest --exec /goal | grep -q "^Build the CSV importer$"' _ "$ROOT/pawl"
  check "ui: no reviewer or empty goal file does not crash /goal" bash -c 'bash "$1" ui ac-uitest --exec "/goal" >/dev/null' _ "$ROOT/pawl"
  check "ui --status: checks passed" grep -q '^checks: *passed' <<<"$OUT"
  check "ui --status: reviewer verdicts per reviewer" grep -q '^review: *issues agy (Gemini)=ISSUES codex (ChatGPT)=OK' <<<"$OUT"
  check "ui --status: push + CI from last-push.log" grep -q '^push: *pushed ci=ok' <<<"$OUT"
  check "ui --status: block counters" grep -q '^blocks: *2/5 checks, 1/2 review' <<<"$OUT"
  : > "$U/stop-requested"
  check "ui --status: shows a pending stop --after-milestone" bash -c 'bash "$1" ui --status ac-uitest | grep -q "^stop: *after milestone requested"' _ "$ROOT/pawl"
  rm -f "$U/stop-requested"
  printf '## agy (Gemini)\nReviewer failed (exit 142) - see review.log\n\nRESULT: no usable review\n' > "$U/review.md"
  printf 'FAIL custom (exit 1)\nRESULT: FAILED (custom)\n' > "$U/last-verify.log"
  OUT="$(bash "$ROOT/pawl" ui --status ac-uitest 2>&1)"
  check "ui --status: failed reviewer is not shown as OK" grep -q '^review: *failed' <<<"$OUT"
  check "ui --status: failed checks with step names" grep -q '^checks: *failed (custom)' <<<"$OUT"
  OUT="$(bash "$ROOT/pawl" ui ac-uitest --once --cols 100 --rows 24 --tab checks 2>&1)"
  check "ui --once renders status bar and tabs" bash -c 'grep -q "pawl" <<<"$1" && grep -q "Build the CSV importer" <<<"$1" && grep -q "Watchdog" <<<"$1" && grep -q "RESULT: FAILED" <<<"$1"' _ "$OUT"
  check "ui does not write into the state dir" bash -c '[ -z "$(find "$1" -newer "$1/hook-blocks" -type f ! -name review.md ! -name last-verify.log)" ]' _ "$U"
  bash "$ROOT/pawl" ui --status ac-doesnotexist >/dev/null 2>&1
  check "ui --status on an unknown session still answers (no crash)" [ $? -eq 0 ]
  rm -rf "$U"
else
  echo "  --   node 20+ missing, skipped"
fi
check "doctor accepts sha1sum/systemd-inhibit alternatives" bash -c 'bash "$1" doctor | grep -Eq "^OK +(shasum|sha1sum)"' _ "$ROOT/pawl"

echo "[12] reviewer lists and settings (pawl set / config, run settings)"
cd "$TMP" || exit 1
rc() { ( . "$ROOT/lib.sh"; "$@" ) 2>/dev/null; }
check "reviewer list: both = agy,codex" [ "$(rc ac_reviewer_canon both)" = "agy,codex" ]
check "reviewer list: order is kept" [ "$(rc ac_reviewer_canon 'codex agy')" = "codex,agy" ]
check "reviewer list: unknown name fails" bash -c '! ( . "$1"; ac_reviewer_canon gemini )' _ "$ROOT/lib.sh"
check "slot: '2 codex' appends" [ "$(rc ac_reviewer_set_slot agy 2 codex)" = "agy,codex" ]
check "slot: '1 codex' swaps" [ "$(rc ac_reviewer_set_slot agy,codex 1 codex)" = "codex,agy" ]
check "slot: '2 none' clears" [ "$(rc ac_reviewer_set_slot agy,codex 2 none)" = "agy" ]
OUT="$(bash "$ROOT/pawl" set reviewer agy,codex --global 2>&1)"
check "set --global writes config.env" grep -qx 'REVIEWER="agy,codex"' "$AC_HOME/config.env"
bash "$ROOT/pawl" set reviewer 2 none --global >/dev/null 2>&1
check "set reviewer 2 none --global" grep -qx 'REVIEWER="agy"' "$AC_HOME/config.env"
bash "$ROOT/pawl" set reviewer gemini --global >/dev/null 2>&1
check "set reviewer with an unknown name fails" [ $? -ne 0 ]
check "a failed set leaves config.env alone" grep -qx 'REVIEWER="agy"' "$AC_HOME/config.env"
bash "$ROOT/pawl" set auto-push maybe --global >/dev/null 2>&1
check "set auto-push needs on/off" [ $? -ne 0 ]
P12="$TMP/setrepo"; mkdir -p "$P12"
bash "$ROOT/pawl" set auto-push on --repo "$P12" >/dev/null 2>&1
check "set --repo writes repos/<folder>.env" grep -qx 'AUTO_PUSH="1"' "$AC_HOME/repos/setrepo.env"
check "config lists the repo file" bash -c 'bash "$1" config | grep -q "setrepo: AUTO_PUSH=\"1\""' _ "$ROOT/pawl"
bash "$ROOT/pawl" set reviewer none --global >/dev/null 2>&1; rm -f "$AC_HOME/repos/setrepo.env"
# run settings: state/<session>/settings.env wins over everything and is read by the hook on each stop
mkdir -p "$AC_HOME/state/r12"
printf 'REVIEWER="codex"\nAUTO_PUSH="1"\n' > "$AC_HOME/state/r12/settings.env"
OUT="$( . "$ROOT/lib.sh"; AC_REVIEWER=agy; ac_load_config; ac_load_repo_env "$P12" r12; echo "$REVIEWER $AUTO_PUSH")"
check "run settings win over start flags and defaults" [ "$OUT" = "codex 1" ]
rm -rf "$AC_HOME/state/r12"
# review order follows the list
cat > "$TMP/bin/agy" <<'EOF'
#!/bin/bash
echo agy >> "$(dirname "$0")/order.txt"; echo "VERDICT: OK"
EOF
cat > "$TMP/bin/codex" <<'EOF'
#!/bin/bash
case "$1" in login) exit 0 ;; esac
o=""; while [ $# -gt 0 ]; do [ "$1" = "-o" ] && o="$2"; shift; done
echo codex >> "$(dirname "$0")/order.txt"; echo "VERDICT: OK" > "$o"
EOF
chmod +x "$TMP/bin/agy" "$TMP/bin/codex"
echo change >> "$R/README.md"; rm -f "$TMP/bin/order.txt"
PATH="$TMP/bin:$PATH" AC_REVIEWER=codex,agy bash "$ROOT/review.sh" "$R" r12b >/dev/null 2>&1
check "REVIEWER=codex,agy: exit 0" [ $? -eq 0 ]
check "REVIEWER=codex,agy reports codex first (both run, in parallel)" bash -c '[ "$(sort "$2" | tr "\n" " ")" = "agy codex " ] && grep "^## " "$1" | head -n 1 | grep -q codex' _ "$AC_HOME/state/r12b/review.md" "$TMP/bin/order.txt"
# changing the reviewers during a run reviews the same repo state again
mkdir -p "$AC_HOME/state/r12c"; rm -f "$TMP/bin/order.txt"
IN12='{"session_id":"abc","cwd":"'"$R"'","stop_hook_active":false}'
printf 'REVIEWER="agy"\n' > "$AC_HOME/state/r12c/settings.env"
printf '%s' "$IN12" | PATH="$TMP/bin:$PATH" NOTIFY_DRYRUN=1 AC_SESSION=r12c AC_REPO="$R" bash "$ROOT/stop-hook.sh" >/dev/null
printf '%s' "$IN12" | PATH="$TMP/bin:$PATH" NOTIFY_DRYRUN=1 AC_SESSION=r12c AC_REPO="$R" bash "$ROOT/stop-hook.sh" >/dev/null
check "hook: same state + same reviewer is reviewed once" [ "$(grep -c . "$TMP/bin/order.txt")" -eq 1 ]
printf 'REVIEWER="agy,codex"\n' > "$AC_HOME/state/r12c/settings.env"
printf '%s' "$IN12" | PATH="$TMP/bin:$PATH" NOTIFY_DRYRUN=1 AC_SESSION=r12c AC_REPO="$R" bash "$ROOT/stop-hook.sh" >/dev/null
check "hook: a reviewer change from the run settings reviews again" [ "$(sort "$TMP/bin/order.txt" | tr '\n' ' ')" = "agy agy codex " ]
git -C "$R" checkout -q README.md 2>/dev/null || true

if command -v tmux >/dev/null 2>&1; then
  export NOTIFY_DRYRUN=1
  S12="$TMP/runrepo"; mkdir -p "$S12"
  git -C "$S12" init -q -b feature; git -C "$S12" config user.email t@example.com; git -C "$S12" config user.name t
  echo x > "$S12/a.txt"; git -C "$S12" add a.txt; git -C "$S12" commit -qm x
  printf '#!/bin/bash\ncat > "%s/claude-input.txt"\n' "$TMP" > "$TMP/bin/claude"; chmod +x "$TMP/bin/claude"
  ( cd "$S12" && PATH="$TMP/bin:$PATH" bash "$ROOT/pawl" start --goal "selftest" --reviewer both --name selftest12 >/dev/null 2>&1 )
  check "start writes the run's permission rules and the Notification hook" bash -c 'grep -q "Bash(git push --force \*)" "$1/hook-settings.json" && grep -q "notify-hook.sh" "$1/hook-settings.json" && grep -q "permission_prompt" "$1/hook-settings.json"' _ "$AC_HOME/state/pawl-selftest12"
  check "start writes the run's hook settings with HOOK_TIMEOUT" bash -c 'grep -q "\"timeout\" : 1800" "$1/hook-settings.json" && grep -q stop-hook.sh "$1/hook-settings.json" && grep -qx 1800 "$1/hook-timeout" && grep -q "AC_STATE_DIR/hook-settings.json" "$1/launch.sh"' _ "$AC_HOME/state/pawl-selftest12"
  check "start freezes ~/.pawl/repos/<folder>.env for the run" [ -f "$AC_HOME/state/pawl-selftest12/repos-env.start" ]
  check "start without a repo argument uses the current folder" [ "$(cat "$AC_HOME/state/pawl-selftest12/repo" 2>/dev/null)" = "$(cd "$S12" && pwd -P)" ]
  check "start --reviewer is stored as a run setting" grep -qx 'REVIEWER="agy,codex"' "$AC_HOME/state/pawl-selftest12/settings.env"
  OUT="$(bash "$ROOT/pawl" set reviewer 2 none --session selftest12 2>&1)"
  check "set --session changes the running run" grep -qx 'REVIEWER="agy"' "$AC_HOME/state/pawl-selftest12/settings.env"
  check "set --session also saves the repo default" grep -qx 'REVIEWER="agy"' "$AC_HOME/repos/runrepo.env"
  bash "$ROOT/pawl" set auto-push on --session pawl-selftest12 --run-only >/dev/null 2>&1
  check "--run-only leaves the repo default alone" bash -c '! grep -q AUTO_PUSH "$1"' _ "$AC_HOME/repos/runrepo.env"
  check "status shows the run's goal" bash -c 'bash "$1" status | grep -q "^    Goal: selftest$"' _ "$ROOT/pawl"
  check "status warns that auto-push has no remote to push to" bash -c 'bash "$1" status | grep -q "Auto-push: on, but no remote"' _ "$ROOT/pawl"
  check "rules tell Claude to commit finished steps" grep -q 'Commit your work yourself' "$AC_HOME/state/pawl-selftest12/rules.md"
  check "status shows the run's reviewer and auto-push" bash -c 'bash "$1" status | grep -q "Reviewer: agy   Auto-push: on"' _ "$ROOT/pawl"
  bash "$ROOT/pawl" send selftest12 "hello from send" >/dev/null 2>&1
  sleep 1
  check "send types into the run" grep -q 'hello from send' "$TMP/claude-input.txt"
  if command -v node >/dev/null 2>&1 && [ "$(node -p 'process.versions.node.split(".")[0]')" -ge 20 ]; then
    OUT="$(bash "$ROOT/pawl" ui selftest12 --exec "/reviewer 1 codex" 2>&1)"
    check "ui /reviewer 1 codex sets slot 1" grep -qx 'REVIEWER="codex"' "$AC_HOME/state/pawl-selftest12/settings.env"
    bash "$ROOT/pawl" ui selftest12 --exec "/reviewer agy,codex" >/dev/null 2>&1
    check "ui /reviewer agy,codex sets both" grep -qx 'REVIEWER="agy,codex"' "$AC_HOME/state/pawl-selftest12/settings.env"
    bash "$ROOT/pawl" ui selftest12 --exec "/auto-push off" >/dev/null 2>&1
    check "ui /auto-push off" grep -qx 'AUTO_PUSH="0"' "$AC_HOME/state/pawl-selftest12/settings.env"
    bash "$ROOT/pawl" ui selftest12 --exec "/auto-push" >/dev/null 2>&1
    check "ui /auto-push without a value toggles" grep -qx 'AUTO_PUSH="1"' "$AC_HOME/state/pawl-selftest12/settings.env"
    check "ui --status shows the changed reviewer" bash -c 'bash "$1" ui --status selftest12 | grep -q "^review: *none"' _ "$ROOT/pawl"
    bash "$ROOT/pawl" ui selftest12 --exec "/rev none" >/dev/null 2>&1
    check "ui: an unambiguous prefix works (/rev none)" grep -qx 'REVIEWER="none"' "$AC_HOME/state/pawl-selftest12/settings.env"
    OUT="$(bash "$ROOT/pawl" ui selftest12 --exec "/compact" 2>&1)"
    check "ui: unknown /command explains // for Claude's own commands" grep -q '//compact' <<<"$OUT"
    bash "$ROOT/pawl" ui selftest12 --exec "//compact" >/dev/null 2>&1
    bash "$ROOT/pawl" ui selftest12 --exec "plain text for claude" >/dev/null 2>&1
    sleep 1
    check "ui: //compact sends /compact to Claude" grep -qx '/compact' "$TMP/claude-input.txt"
    check "ui: plain text goes to Claude" grep -q 'plain text for claude' "$TMP/claude-input.txt"
    check "ui /help lists the commands" bash -c 'bash "$1" ui selftest12 --exec /help | grep -q "/reviewer \[slot\]"' _ "$ROOT/pawl"
    # keyboard: the run list opens the selected run with Enter on an empty line
    U12="smoke-uikeys-$$"
    # (CI unset: Ink only draws the last frame when it thinks it runs in CI)
    tmux new-session -d -s "$U12" -x 120 -y 36 "env -u CI AC_HOME='$AC_HOME' bash '$ROOT/pawl' ui selftest12; sleep 20"
    screen_has() { local i; for i in 1 2 3 4 5 6 7 8 9 10; do tmux capture-pane -p -t "$U12" | grep -q "$1" && return 0; sleep 1; done; return 1; }
    screen_has "pawl pawl-selftest12"
    tmux send-keys -t "$U12" -l "/sessions"; sleep 0.5; tmux send-keys -t "$U12" Enter
    check "ui: /sessions shows the run list" screen_has "pawl · runs"
    tmux send-keys -t "$U12" Enter
    check "ui: Enter in the run list opens the selected run" screen_has "pawl pawl-selftest12"
    tmux send-keys -t "$U12" -l "/reviewer agy"; sleep 0.5; tmux send-keys -t "$U12" Enter
    settings_has() { local i; for i in 1 2 3 4 5 6; do grep -qx "$1" "$AC_HOME/state/pawl-selftest12/settings.env" && return 0; sleep 1; done; return 1; }
    check "ui: typed /reviewer agy + Enter sets agy (not the longer menu entry agy,codex)" settings_has 'REVIEWER="agy"'
    tmux send-keys -t "$U12" -l "/reviewer co"; sleep 0.5; tmux send-keys -t "$U12" Enter
    check "ui: /reviewer co + Enter still takes the highlighted entry (codex)" settings_has 'REVIEWER="codex"'
    tmux kill-session -t "$U12" 2>/dev/null
    bash "$ROOT/pawl" ui selftest12 --exec "/stop after-milestone" >/dev/null 2>&1
    check "ui /stop after-milestone records the request" [ -f "$AC_HOME/state/pawl-selftest12/stop-requested" ]
    bash "$ROOT/pawl" ui selftest12 --exec "/stop" >/dev/null 2>&1
    check "ui /stop (confirmed by --exec) ends the run" bash -c '! tmux has-session -t pawl-selftest12 2>/dev/null' _
  fi
  bash "$ROOT/pawl" stop selftest12 >/dev/null 2>&1
  rm -f "$AC_HOME/repos/runrepo.env"
  unset NOTIFY_DRYRUN
else
  echo "  --   tmux missing, skipped"
fi

echo "[13] Claude Code's workspace trust question, codex call"
check "trust: finds Yes in the old dialog (Yes first, highlighted)" bash -c '. "$1/lib.sh"; [ "$(ac_trust_delta < "$1/tests/screens/access-workspace-trust.txt")" = 0 ]' _ "$ROOT"
check "trust: finds Yes in the 2.1.x dialog (No first, highlighted)" bash -c '. "$1/lib.sh"; [ "$(ac_trust_delta < "$1/tests/screens/access-workspace-trust-2.1.txt")" = 1 ]' _ "$ROOT"
check "trust: a screen without the dialog gives no answer" bash -c '. "$1/lib.sh"; [ "$(ac_trust_delta < "$1/tests/screens/continue.txt")" = x ]' _ "$ROOT"
if command -v tmux >/dev/null 2>&1; then
  export NOTIFY_DRYRUN=1
  T13="$TMP/trustrepo"; mkdir -p "$T13"
  git -C "$T13" init -q -b feature; echo x > "$T13/a.txt"; git -C "$T13" add a.txt; git -C "$T13" commit -qm x
  # Claude Code 2.1.x: "No, exit" is the highlighted answer, so a plain Enter ends Claude
  cat > "$TMP/bin/claude" <<EOF
#!/bin/bash
sel=0
draw() { printf '\033[2J\033[H'; echo "Accessing workspace:"; echo; echo "Quick safety check: Is this a project you created or one you trust?"; echo
  if [ "\$sel" = 0 ]; then echo " ❯ No, exit"; echo "   Yes, I trust this folder"; else echo "   No, exit"; echo " ❯ Yes, I trust this folder"; fi
  echo; echo " enter to confirm · esc to cancel"; }
draw; stty -icanon -echo min 1
while :; do
  c="\$(dd bs=1 count=1 2>/dev/null | od -An -tx1 | tr -d ' \n')"
  case "\$c" in
    1b) k="\$(dd bs=2 count=1 2>/dev/null)"; case "\$k" in "[B") sel=1 ;; "[A") sel=0 ;; esac; draw ;;
    0d|0a) stty sane
      if [ "\$sel" = 1 ]; then echo "TRUST-ANSWERED" > "$TMP/trust-answer.txt"; printf '\033[2J\033[H'; echo "Claude is working"; exec sleep 300; fi
      echo "Claude Code didn't start because this folder isn't trusted."; exit 1 ;;
  esac
done
EOF
  chmod +x "$TMP/bin/claude"
  rm -f "$TMP/trust-answer.txt"
  OUT="$(PATH="$TMP/bin:$PATH" AC_TRUST_WAIT=8 CLAUDE_CONFIG_DIR="$TMP/cc" bash "$ROOT/pawl" start "$T13" --goal x --name trust1 </dev/null 2>&1)"
  sleep 1
  check "trust: without --trust and a terminal it is not answered" [ ! -f "$TMP/trust-answer.txt" ]
  check "trust: start says the run waits and how to answer" grep -q 'run waits until it is answered' <<<"$OUT"
  bash "$ROOT/pawl" stop trust1 >/dev/null 2>&1
  OUT="$(PATH="$TMP/bin:$PATH" AC_TRUST_WAIT=8 CLAUDE_CONFIG_DIR="$TMP/cc" bash "$ROOT/pawl" start "$T13" --goal x --name trust2 --trust </dev/null 2>&1)"
  for _ in 1 2 3 4 5; do [ -f "$TMP/trust-answer.txt" ] && break; sleep 1; done
  check "trust: --trust answers the question" [ -f "$TMP/trust-answer.txt" ]
  check "trust: logged" grep -q 'Workspace trust for .* accepted' "$AC_HOME/state/pawl-trust2/watchdog.log"
  # a GIT_DIR in tmux's environment (from a git hook that started the tmux server) must not reach Claude
  check "start: launch.sh drops GIT_DIR and GIT_WORK_TREE before Claude starts" bash -c 'u="$(grep "^unset .*local-env-vars" "$1")" && [ "$(cd "$2" && GIT_DIR=/elsewhere/.git GIT_WORK_TREE=/elsewhere bash -c "$u; git rev-parse --show-toplevel")" = "$(cd "$2" && pwd -P)" ]' _ "$AC_HOME/state/pawl-trust2/launch.sh" "$T13"
  bash "$ROOT/pawl" stop trust2 >/dev/null 2>&1
  # an answer of "No" (Enter on the highlighted default) ends Claude: the run says so at once, with the reason
  PATH="$TMP/bin:$PATH" AC_TRUST_WAIT=8 WATCHDOG_INTERVAL=1 CLAUDE_CONFIG_DIR="$TMP/cc" bash "$ROOT/pawl" start "$T13" --goal x --name trust4 </dev/null >/dev/null 2>&1
  tmux send-keys -t "=pawl-trust4:" Enter
  for _ in 1 2 3 4 5 6 7 8; do [ -f "$AC_HOME/state/pawl-trust4/claude-exit" ] && break; sleep 1; done; sleep 1
  check "trust: Claude ending at once is recorded as crashed, with the reason" grep -q '^crashed.*code 1: the folder is not trusted' "$AC_HOME/state/pawl-trust4/run-state"
  check "trust: Claude's last screen is kept" grep -q "isn't trusted" "$AC_HOME/state/pawl-trust4/claude-last-screen.txt"
  tmux send-keys -t "=pawl-trust4:" Down; sleep 3
  check "trust: keys pressed after the end do not make the run 'working' again" grep -q '^crashed' "$AC_HOME/state/pawl-trust4/run-state"
  check "trust: the watchdog says why Claude ended" grep -q 'Claude crashed (exit 1): the folder is not trusted' "$AC_HOME/state/pawl-trust4/watchdog.log"
  bash "$ROOT/pawl" stop trust4 >/dev/null 2>&1
  mkdir -p "$TMP/cc"; printf '{"projects":{"%s":{"hasTrustDialogAccepted":true}}}\n' "$(cd "$T13" && pwd -P)" > "$TMP/cc/.claude.json"
  OUT="$(PATH="$TMP/bin:$PATH" AC_TRUST_WAIT=8 CLAUDE_CONFIG_DIR="$TMP/cc" bash "$ROOT/pawl" start "$T13" --goal x --name trust3 </dev/null 2>&1)"
  check "trust: an already trusted folder is not waited for" bash -c '! grep -q "Claude Code asks" <<<"$1"' _ "$OUT"
  bash "$ROOT/pawl" stop trust3 >/dev/null 2>&1
  if command -v node >/dev/null 2>&1 && [ "$(node -p 'process.versions.node.split(".")[0]')" -ge 20 ]; then
    # a dialog in Claude is answered from the dashboard: arrows and Enter go to Claude, no attach
    cat > "$TMP/bin/claude" <<EOF
#!/bin/bash
echo "Adding a new directory: /tmp/x"; echo "Is this a directory you created or one you trust?"
echo " > 1. No, exit"; echo "   2. Yes, add it"; echo "Enter to confirm · Esc to cancel"
stty raw -echo; while :; do dd bs=1 count=1 2>/dev/null | od -An -tx1 >> "$TMP/dialog-keys.txt"; done
EOF
    chmod +x "$TMP/bin/claude"; rm -f "$TMP/dialog-keys.txt"
    PATH="$TMP/bin:$PATH" CLAUDE_CONFIG_DIR="$TMP/cc" bash "$ROOT/pawl" start "$T13" --goal x --name dlg13 </dev/null >/dev/null 2>&1
    U13="smoke-uidlg-$$"
    tmux new-session -d -s "$U13" -x 120 -y 36 "env -u CI AC_HOME='$AC_HOME' bash '$ROOT/pawl' ui dlg13; sleep 20"
    dlg_screen() { local i; for i in 1 2 3 4 5 6 7 8 9 10; do tmux capture-pane -p -t "$U13" | grep -q "$1" && return 0; sleep 1; done; return 1; }
    check "ui: footer says the dialog can be answered here" dlg_screen "Claude asks something"
    tmux send-keys -t "$U13" Down; sleep 0.5; tmux send-keys -t "$U13" Enter; sleep 1.5
    check "ui: Down and Enter on an empty line go to Claude's dialog" bash -c 'tr -d " \n" < "$1" | grep -q "1b5b42.*0d"' _ "$TMP/dialog-keys.txt"
    tmux kill-session -t "$U13" 2>/dev/null
    bash "$ROOT/pawl" stop dlg13 >/dev/null 2>&1
  fi
  unset NOTIFY_DRYRUN
else
  echo "  --   tmux missing, skipped"
fi
cat > "$TMP/bin/codex" <<'EOF'
#!/bin/bash
case "$1" in login) exit 0 ;; esac
printf '%s\n' "$@" > "$(dirname "$0")/codex-args.txt"
o=""; while [ $# -gt 0 ]; do [ "$1" = "-o" ] && o="$2"; shift; done
echo "VERDICT: OK" > "$o"
EOF
chmod +x "$TMP/bin/codex"
echo change13 >> "$R/README.md"
PATH="$TMP/bin:$PATH" AC_REVIEWER=codex bash "$ROOT/review.sh" "$R" r13 >/dev/null 2>&1
check "codex runs read-only with approval_policy=never" bash -c 'grep -qx "approval_policy=never" "$1" && grep -qx "read-only" "$1"' _ "$TMP/bin/codex-args.txt"
git -C "$R" checkout -q README.md 2>/dev/null || true

echo "[14] the rename (auto-claude -> pawl): old command, old run names, old settings file"
check "auto-claude still works and runs pawl" bash -c 'bash "$1" version 2>/dev/null | grep -q "^pawl "' _ "$ROOT/auto-claude"
L14="$TMP/legacyrepo"; mkdir -p "$L14"; git -C "$L14" init -q; echo x > "$L14/a"; git -C "$L14" add a; git -C "$L14" commit -qm x
printf 'VERIFY_CMD="exit 4"\n' > "$L14/.auto-claude.env"
bash "$ROOT/verify.sh" "$L14" manual >/dev/null 2>&1
check "an old <repo>/.auto-claude.env is still read" [ $? -eq 1 ]
printf 'VERIFY_CMD="true"\n' > "$L14/.pawl.env"
bash "$ROOT/verify.sh" "$L14" manual >/dev/null 2>&1
check ".pawl.env wins over .auto-claude.env" [ $? -eq 0 ]
mkdir -p "$AC_HOME/state/ac-oldrun"; echo root > "$AC_HOME/state/ac-oldrun/base-sha"
OUT="$(bash "$ROOT/pawl" set reviewer codex --session oldrun --run-only 2>&1)"
check "a run from before the rename (ac-oldrun) is found by its short name" grep -qx 'REVIEWER="codex"' "$AC_HOME/state/ac-oldrun/settings.env"
mkdir -p "$TMP/h1/.auto-claude"
OUT="$(HOME="$TMP/h1" bash -c 'unset AC_HOME PAWL_HOME; . "$1"; echo "$AC_HOME"' _ "$ROOT/lib.sh")"
check "an old ~/.auto-claude is used until install.sh moves it" [ "$OUT" = "$TMP/h1/.auto-claude" ]
rm -rf "$AC_HOME/state/ac-oldrun"
if command -v tmux >/dev/null 2>&1 && ! tmux list-sessions -F '#{session_name}' 2>/dev/null | grep -q '^ac-'; then
  H2="$TMP/h2"; mkdir -p "$H2/.auto-claude/state"; echo 'REVIEWER="agy"' > "$H2/.auto-claude/config.env"
  HOME="$H2" AC_HOME="" bash -c 'unset AC_HOME; bash "$1" --no-topic' _ "$ROOT/install.sh" >/dev/null 2>&1
  check "install.sh moves ~/.auto-claude to ~/.pawl and keeps the settings" grep -qx 'REVIEWER="agy"' "$H2/.pawl/config.env"
  check "install.sh leaves ~/.auto-claude as a link" [ -L "$H2/.auto-claude" ]
  check "install.sh installs pawl and auto-claude" bash -c '[ -L "$1/.local/bin/pawl" ] && [ -L "$1/.local/bin/auto-claude" ]' _ "$H2"
fi

echo "[15] protected files: tests and check configs Claude must not loosen"
P="$TMP/prot"; mkdir -p "$P/tests" "$P/src"; git -C "$P" init -q
printf 'def test_a():\n    assert 1 + 1 == 2\n' > "$P/tests/test_a.py"
printf 'line-length = 100\n' > "$P/ruff.toml"
printf '{\n  "name": "p",\n  "scripts": { "test": "pytest -q", "start": "node ." },\n  "dependencies": {}\n}\n' > "$P/package.json"
printf '[project]\nname = "p"\ndependencies = []\n\n[tool.ruff]\nline-length = 100\n' > "$P/pyproject.toml"
echo 'x = 1' > "$P/src/app.py"
git -C "$P" add -A; git -C "$P" commit -qm base
mkdir -p "$AC_HOME/repos"; printf 'VERIFY_CMD="true"\n' > "$AC_HOME/repos/prot.env"
PS="pawl-prot1"; PD="$AC_HOME/state/$PS"; mkdir -p "$PD"; git -C "$P" rev-parse HEAD > "$PD/base-sha"; echo "$P" > "$PD/repo"
pv() { bash "$ROOT/verify.sh" "$P" "$PS" --no-push >/dev/null 2>&1; }
echo 'x = 2' > "$P/src/app.py"
pv; check "protected: a source change passes" [ $? -eq 0 ]
check "protected: nothing listed for a source change" [ ! -s "$PD/protected.txt" ]
printf 'def test_a():\n    assert 1 + 1 == 2  # same\n' > "$P/tests/test_a.py"
pv; check "protected: an ordinary test change passes" [ $? -eq 0 ]
check "protected: ... and is reported" grep -q '^report	test-changed	tests/test_a.py' "$PD/protected.txt"
printf 'import pytest\n\n@pytest.mark.skip\ndef test_a():\n    assert 1 + 1 == 2\n' > "$P/tests/test_a.py"
pv; check "protected: a new skip marker fails the checks" [ $? -eq 1 ]
check "protected: ... named in the log" grep -q 'tests/test_a.py: new skip/only marker' "$AC_HOME/state/$PS/last-verify.log"
check "protected: status shows what waits for you" bash -c 'grep -q . "$1/protected-blocked"' _ "$PD"
OUT="$(bash "$ROOT/pawl" allow-protected "$PS" --list 2>&1)"
check "allow-protected --list shows it and allows nothing" bash -c 'grep -q "tests/test_a.py" <<<"$1" && [ ! -s "$2/protected-allowed" ]' _ "$OUT" "$PD"
bash "$ROOT/pawl" allow-protected "$PS" >/dev/null 2>&1
pv; check "protected: allowed by you -> passes" [ $? -eq 0 ]
check "protected: the log says it was allowed" grep -q 'allowed by you' "$AC_HOME/state/$PS/last-verify.log"
printf 'import pytest\n\n@pytest.mark.skip\ndef test_a():\n    assert True\n\n@pytest.mark.skip\ndef test_b():\n    pass\n' > "$P/tests/test_a.py"
pv; check "protected: a later change to an allowed file needs a new approval" [ $? -eq 1 ]
git -C "$P" checkout -q tests/test_a.py; rm -f "$PD/protected-allowed"
git -C "$P" rm -q tests/test_a.py
pv; check "protected: a deleted test fails" bash -c '[ $1 -eq 1 ] && grep -q "deleted-test" "$2/protected-blocked"' _ $? "$PD"
git -C "$P" checkout -q HEAD -- tests/test_a.py
printf 'line-length = 200\n' > "$P/ruff.toml"
pv; check "protected: a changed lint config fails" bash -c '[ $1 -eq 1 ] && grep -q "check-config	ruff.toml" "$2/protected-blocked"' _ $? "$PD"
git -C "$P" checkout -q ruff.toml
printf '{\n  "name": "p",\n  "scripts": { "test": "pytest -q", "start": "node ." },\n  "dependencies": { "left-pad": "1.3.0" }\n}\n' > "$P/package.json"
pv; check "protected: a new dependency in package.json passes" [ $? -eq 0 ]
printf '{\n  "name": "p",\n  "scripts": { "test": "true", "start": "node ." },\n  "dependencies": {}\n}\n' > "$P/package.json"
pv; check "protected: a changed test script in package.json fails" bash -c '[ $1 -eq 1 ] && grep -q "check-settings	package.json" "$2/protected-blocked"' _ $? "$PD"
git -C "$P" checkout -q package.json
printf '[project]\nname = "p"\ndependencies = ["requests"]\n\n[tool.ruff]\nline-length = 100\n' > "$P/pyproject.toml"
pv; check "protected: a dependency in pyproject.toml passes" [ $? -eq 0 ]
printf '[project]\nname = "p"\ndependencies = []\n\n[tool.ruff]\nline-length = 100\nignore = ["E"]\n' > "$P/pyproject.toml"
pv; check "protected: a changed [tool.ruff] in pyproject.toml fails" [ $? -eq 1 ]
git -C "$P" checkout -q pyproject.toml
mkdir -p "$P/.claude"; echo '{}' > "$P/.claude/settings.json"
pv; check "protected: a new .claude/ file fails" bash -c '[ $1 -eq 1 ] && grep -q "agent-config	.claude/settings.json" "$2/protected-blocked"' _ $? "$PD"
printf 'PROTECTED_MODE="report"\n' > "$PD/repos-env.start"; printf 'VERIFY_CMD="true"\n' >> "$PD/repos-env.start"
pv; check "protected: PROTECTED_MODE=report only reports" [ $? -eq 0 ]
rm -f "$PD/repos-env.start"
rm -rf "$P/.claude"
pv; check "protected: after undoing the change the checks pass" [ $? -eq 0 ]
printf 'VERIFY_CMD="true"\n' > "$PD/repos-env.start"; printf 'VERIFY_CMD="exit 5"\n' > "$AC_HOME/repos/prot.env"
pv; check "the frozen copy of repos/<folder>.env wins over the live file (Claude edits it mid-run)" [ $? -eq 0 ]
rm -f "$PD/repos-env.start"
pv; check "(without a frozen copy the live file counts)" [ $? -eq 1 ]
printf 'VERIFY_CMD="true"\n' > "$AC_HOME/repos/prot.env"
mkdir -p "$P/.claude"; echo '{}' > "$P/.claude/settings.json"
IN15='{"session_id":"p","cwd":"'"$P"'","stop_hook_active":false}'
OUT="$(printf '%s' "$IN15" | NOTIFY_DRYRUN=1 AC_SESSION="$PS" AC_REPO="$P" bash "$ROOT/stop-hook.sh")"
check "stop hook: protected change -> block + you are notified once" bash -c 'grep -q "protected-files" <<<"$1" && [ -s "$2/protected-notified" ]' _ "$OUT" "$PD"
rm -rf "$P/.claude"; rm -f "$PD/protected-notified"
printf 'def test_a():\n    assert 2 == 2\n' > "$P/tests/test_a.py"
bash "$ROOT/verify.sh" "$P" "$PS" --no-push >/dev/null 2>&1
PATH="$TMP/bin2:$PATH" AC_REVIEWER=agy bash "$ROOT/review.sh" "$P" "$PS" >/dev/null 2>&1
check "review: the reviewers get the protected changes to judge" grep -q 'PROTECTED CHANGES' "$PD/review.md"
rm -f "$AC_HOME/repos/prot.env"

echo "[16] review fixes: protected-file bypasses, kept checks, push target, exact run names"
# Protected files: ways around the scan that used to pass
printf 'VERIFY_CMD="true"\n' > "$PD/repos-env.start"
pv; check "protected: (clean start for [16])" [ $? -eq 0 ]
rm -f "$PD/protected-allowed"
git -C "$P" add -A; git -C "$P" commit -qm "state before [16]"; git -C "$P" rev-parse HEAD > "$PD/base-sha"
git -C "$P" mv tests/test_a.py old_a.py
pv; check "protected: moving a test out of tests/ counts as deleting it" bash -c '[ $1 -eq 1 ] && grep -q "deleted-test	tests/test_a.py" "$2/protected-blocked"' _ $? "$PD"
git -C "$P" mv old_a.py tests/test_a.py
git -C "$P" mv ruff.toml ruff.toml.bak
pv; check "protected: renaming a check config away blocks" bash -c '[ $1 -eq 1 ] && grep -q "check-config	ruff.toml	deleted" "$2/protected-blocked"' _ $? "$PD"
git -C "$P" mv ruff.toml.bak ruff.toml
git -C "$P" rm -q --cached tests/test_a.py; echo 'tests/' > "$P/.git/info/exclude"
pv; check "protected: a test removed from Git but left on disk counts as deleted" bash -c '[ $1 -eq 1 ] && grep -q "deleted-test	tests/test_a.py" "$2/protected-blocked"' _ $? "$PD"
: > "$P/.git/info/exclude"; git -C "$P" add tests/test_a.py
printf '[pytest]\naddopts = -k nothing\n' > "$P/pytest.ini"
pv; check "protected: a NEW check config (pytest.ini over pyproject.toml) blocks" bash -c '[ $1 -eq 1 ] && grep -q "new-check-config	pytest.ini" "$2/protected-blocked"' _ $? "$PD"
rm -f "$P/pytest.ini"
printf 'collect_ignore_glob = ["*"]\n' > "$P/conftest.py"
pv; check "protected: collect_ignore in a new conftest.py blocks" bash -c '[ $1 -eq 1 ] && grep -q "skip-marker	conftest.py" "$2/protected-blocked"' _ $? "$PD"
rm -f "$P/conftest.py"
printf '{\n  "name": "p",\n  "scripts": { "test": "pytest -q -x", "start": "node ." },\n  "dependencies": {}\n}\n' > "$P/package.json"
pv; bash "$ROOT/pawl" allow-protected "$PS" >/dev/null 2>&1; pv
check "protected: allowed check settings in package.json pass" [ $? -eq 0 ]
printf '{\n  "name": "p",\n  "scripts": { "test": "pytest -q -x", "start": "node ." },\n  "dependencies": { "left-pad": "1.3.0" }\n}\n' > "$P/package.json"
pv; check "protected: ... a dependency added later needs no new approval" [ $? -eq 0 ]
printf '{\n  "name": "p",\n  "scripts": { "test": "true", "start": "node ." },\n  "dependencies": { "left-pad": "1.3.0" }\n}\n' > "$P/package.json"
pv; check "protected: ... changing the check settings again does" [ $? -eq 1 ]
git -C "$P" checkout -q package.json; rm -f "$PD/protected-allowed"
pv; check "protected: (back to clean)" [ $? -eq 0 ]
F16="$TMP/fresh16"; mkdir -p "$F16/docs"; git -C "$F16" init -q; echo '# plan' > "$F16/docs/PLAN.md"
git -C "$F16" add -A; git -C "$F16" commit -qm plan
FD="$AC_HOME/state/pawl-fresh16"; mkdir -p "$FD"; git -C "$F16" rev-parse HEAD > "$FD/base-sha"
printf 'VERIFY_CMD="true"\n' > "$FD/repos-env.start"; echo '{}' > "$F16/tsconfig.json"
bash "$ROOT/verify.sh" "$F16" pawl-fresh16 --no-push >/dev/null 2>&1
check "protected: in a fresh project the first check configs are only reported" bash -c '[ $1 -eq 0 ] && grep -q "^report	new-check-config	tsconfig.json" "$2/protected.txt"' _ $? "$FD"

# A check that ran at the start keeps running when its trigger is removed
if command -v npm >/dev/null 2>&1; then
  N16="$TMP/npm16"; mkdir -p "$N16"; git -C "$N16" init -q
  printf '{\n  "name": "n",\n  "scripts": { "test": "node -e \\"process.exit(3)\\"" }\n}\n' > "$N16/package.json"
  git -C "$N16" add -A; git -C "$N16" commit -qm n
  ND="$AC_HOME/state/pawl-npm16"; mkdir -p "$ND"; git -C "$N16" rev-parse HEAD > "$ND/base-sha"; : > "$ND/repos-env.start"
  printf '{\n  "name": "n",\n  "scripts": {}\n}\n' > "$N16/package.json"
  bash "$ROOT/verify.sh" "$N16" pawl-npm16 --no-push >/dev/null 2>&1
  check "verify: removing the test script does not drop npm test" grep -q 'FAIL npm-test' "$ND/last-verify.log"
else
  echo "  --   npm missing, skipped"
fi

# AUTO_PUSH pushes to the branch of the same name, also when it tracks origin/main
B16="$TMP/push16"; git init -q --bare "$B16/remote.git"; git clone -q "$B16/remote.git" "$B16/w" 2>/dev/null
git -C "$B16/w" commit -q --allow-empty -m first; git -C "$B16/w" push -q origin HEAD:main 2>/dev/null; git -C "$B16/w" fetch -q 2>/dev/null
git -C "$B16/w" checkout -q -b feat16 origin/main; git -C "$B16/w" config push.default upstream
git -C "$B16/w" commit -q --allow-empty -m second
BD="$AC_HOME/state/pawl-push16"; mkdir -p "$BD"; printf 'VERIFY_CMD="true"\n' > "$BD/repos-env.start"
AC_AUTO_PUSH=1 bash "$ROOT/verify.sh" "$B16/w" pawl-push16 >/dev/null 2>&1
check "push: a branch tracking origin/main is pushed to its own name, main stays" bash -c \
  '[ "$(git -C "$1/remote.git" rev-parse feat16 2>/dev/null)" = "$(git -C "$1/w" rev-parse HEAD)" ] && [ "$(git -C "$1/remote.git" log --format=%s -1 main)" = first ]' _ "$B16"

if command -v tmux >/dev/null 2>&1; then
  # tmux matches -t by prefix: "pawl-app" must never reach a running "pawl-app2"
  export NOTIFY_DRYRUN=1
  tmux new-session -d -s pawl-prefix16x "sleep 60"
  OUT="$(bash "$ROOT/pawl" stop prefix16 2>&1)"
  check "stop <name> does not stop a run whose name merely starts with it" bash -c 'tmux has-session -t =pawl-prefix16x 2>/dev/null && grep -q "was not running" <<<"$1"' _ "$OUT"
  S16="$TMP/prefix16"; mkdir -p "$S16"; git -C "$S16" init -q; git -C "$S16" commit -q --allow-empty -m x
  printf '#!/bin/bash\nsleep 30\n' > "$TMP/bin/claude"; chmod +x "$TMP/bin/claude"
  mkdir -p "$AC_HOME/state/ac-prefix16"
  OUT="$(PATH="$TMP/bin:$PATH" bash "$ROOT/pawl" start "$S16" --goal x 2>&1)"
  check "start is not refused because of a run with a longer name" grep -q '^Started: pawl-prefix16 ' <<<"$OUT"
  check "a new run is pawl-<name> even if an old ac-<name> state folder exists" tmux has-session -t =pawl-prefix16
  bash "$ROOT/pawl" stop pawl-prefix16 >/dev/null 2>&1; tmux kill-session -t =pawl-prefix16x 2>/dev/null
  unset NOTIFY_DRYRUN
else
  echo "  --   tmux missing, skipped"
fi
check "hook-settings: the stop-hook path is quoted (home folders with spaces)" grep -q 'bash \\"__AC_HOME__/stop-hook.sh\\"' "$ROOT/hook-settings.json.tmpl"

echo "[17] time budget of the Stop hook"
OUT="$(bash -c '. "$1"; ac_load_config; AC_HOOK_DEADLINE=$(( $(date +%s) + 50 )); ac_budget 600' _ "$ROOT/lib.sh")"
check "budget: a time limit is cut down to what the hook has left" [ "$OUT" -le 50 ]
OUT="$(bash -c '. "$1"; ac_load_config; unset AC_HOOK_DEADLINE; ac_budget 600' _ "$ROOT/lib.sh")"
check "budget: without a hook deadline the limit stays" [ "$OUT" = 600 ]
OUT="$(bash -c '. "$1"; ac_load_config; REVIEWER=agy AUTO_PUSH=1 HOOK_TIMEOUT=1800; ac_budget_warning /nonexistent' _ "$ROOT/lib.sh")"
check "budget: warns when checks + review + CI exceed HOOK_TIMEOUT" grep -q 'more than HOOK_TIMEOUT=1800s' <<<"$OUT"
OUT="$(bash -c '. "$1"; ac_load_config; REVIEWER=agy AUTO_PUSH=0; ac_budget_warning /nonexistent' _ "$ROOT/lib.sh")"
check "budget: no warning for the defaults without push" [ -z "$OUT" ]
check "doctor reports the hook budget" bash -c 'bash "$1" doctor | grep -q "Stop hook budget"' _ "$ROOT/pawl"
# parallel reviewers: two stubs that each take 3 s
B16="$TMP/bin16"; mkdir -p "$B16"
printf '#!/bin/bash\nsleep 3; echo "looks fine"; echo "VERDICT: OK"\n' > "$B16/agy"
cat > "$B16/codex" <<'EOS'
#!/bin/bash
[ "$1" = "login" ] && exit 0
out=""; while [ $# -gt 0 ]; do [ "$1" = "-o" ] && out="$2"; shift; done
cat >/dev/null; sleep 3; printf 'fine\nVERDICT: OK\n' > "$out"
EOS
chmod +x "$B16/agy" "$B16/codex"
echo "change16" >> "$R/README.md"
T0=$(date +%s); PATH="$B16:$PATH" AC_REVIEWER=agy,codex bash "$ROOT/review.sh" "$R" r16 >/dev/null 2>&1; RC=$?; T1=$(date +%s)
check "review: two reviewers run in parallel (one timeout, not two)" bash -c '[ $1 -eq 0 ] && [ $(( $3 - $2 )) -lt 6 ]' _ "$RC" "$T0" "$T1"
check "review: results keep the configured order" bash -c 'grep "^## " "$1" | tr "\n" " " | grep -q "^## agy (Gemini) ## codex (ChatGPT)"' _ "$AC_HOME/state/r16/review.md"
PATH="$B16:$PATH" AC_REVIEWER=agy REVIEW_TIMEOUT=1 bash "$ROOT/review.sh" "$R" r16 >/dev/null 2>&1
check "review: a reviewer over REVIEW_TIMEOUT fails (exit 3), never OK" [ $? -eq 3 ]
PATH="$B16:$PATH" AC_REVIEWER=agy AC_HOOK_DEADLINE=$(( $(date +%s) + 5 )) bash "$ROOT/review.sh" "$R" r16 >/dev/null 2>&1
check "review: no time left in the hook -> not started, not OK" bash -c '[ $1 -eq 3 ] && grep -q "no time left" "$2"' _ $? "$AC_HOME/state/r16/review.md"
git -C "$R" checkout -q README.md
# CI still running when CI_TIMEOUT is up: "not confirmed", not a pass and not a failure
C16="$TMP/ci16"; mkdir -p "$C16/.github/workflows"; git init -q --bare "$TMP/ci16-remote.git"
git -C "$C16" init -q -b feature; echo x > "$C16/a"; echo 'on: push' > "$C16/.github/workflows/ci.yml"; git -C "$C16" add -A; git -C "$C16" commit -qm x
git -C "$C16" remote add origin "$TMP/ci16-remote.git"
cat > "$B16/gh" <<'EOS'
#!/bin/bash
case "$1 $2" in "auth status") exit 0 ;; "run list") echo 4242 ;; "run watch") sleep 20 ;; esac
EOS
chmod +x "$B16/gh"
printf 'VERIFY_CMD="true"\n' > "$C16/.pawl.env"; git -C "$C16" add .pawl.env; git -C "$C16" commit -qm env
PATH="$B16:$PATH" AC_AUTO_PUSH=1 CI_TIMEOUT=2 AC_CI_SETTLE=0 bash "$ROOT/verify.sh" "$C16" ci16 --push-only >/dev/null 2>&1; RC=$?
check "CI still running after CI_TIMEOUT: not a failure" [ "$RC" -eq 0 ]
check "... and logged as not confirmed" grep -q '^NOTE ci: still running' "$AC_HOME/state/ci16/last-push.log"
# the running marker: a stop killed by the hook timeout shows up as aborted, never as green
H16="pawl-hook16"; mkdir -p "$AC_HOME/state/$H16"; echo 300 > "$AC_HOME/state/$H16/hook-timeout"
IN16='{"session_id":"h","cwd":"'"$C16"'","stop_hook_active":false}'
echo "2026-01-01 00:00:00" > "$AC_HOME/state/$H16/hook-running"
printf '%s' "$IN16" | NOTIFY_DRYRUN=1 AC_SESSION="$H16" AC_REPO="$C16" bash "$ROOT/stop-hook.sh" >/dev/null 2>&1
check "hook: a marker left by a killed stop is reported as aborted" grep -q 'Stop hook aborted' "$AC_HOME/state/$H16/watchdog.log"
check "hook: a normal stop removes its marker and records 'finished'" bash -c '[ ! -f "$1/hook-running" ] && grep -q "^finished" "$1/hook-last"' _ "$AC_HOME/state/$H16"
echo 'VERIFY_CMD="sleep 3"' > "$AC_HOME/state/$H16/repo-env.start"; echo "y" >> "$C16/a"
( printf '%s' "$IN16" | NOTIFY_DRYRUN=1 AC_SESSION="$H16" AC_REPO="$C16" bash "$ROOT/stop-hook.sh" >/dev/null 2>&1 ) &
sleep 1; pkill -TERM -f "stop-hook.sh" 2>/dev/null; wait
check "hook: a stop ended by a signal records 'aborted'" grep -q '^aborted' "$AC_HOME/state/$H16/hook-last"

echo "[18] permissions before the run, dialogs, usage limit, run states"
P18="$TMP/perm18"; mkdir -p "$P18"; git -C "$P18" init -q
OUT="$(bash -c '. "$1"; ac_load_config; ac_load_permissions "$2"; ac_permission_rules "$2" "$3" "$3/a" "$3/d"; cat "$3/a"; echo ---; cat "$3/d"' _ "$ROOT/lib.sh" "$P18" "$TMP")"
check "permissions: always deny force push, sudo and edits of pawl's own state" bash -c 'grep -qx "Bash(git push --force \*)" <<<"$1" && grep -qx "Bash(sudo \*)" <<<"$1" && grep -q "Edit(/$2/state/\*/\*)" <<<"$1"' _ "$OUT" "$AC_HOME"
check "permissions: defaults allow packages and network" bash -c '! grep -q "npm install" <<<"$1" && ! grep -qx WebFetch <<<"$1"' _ "$OUT"
mkdir -p "$AC_HOME/repos"; printf 'PERMIT_INSTALL="0"\nPERMIT_NETWORK="0"\nPERMIT_COMMANDS="make, docker compose"\nDENY_PATHS="data/private/, secrets.txt"\nPERMS_ASKED="2026-12-14"\n' > "$AC_HOME/repos/perm18.env"
OUT="$(bash -c '. "$1"; ac_load_config; ac_load_permissions "$2"; ac_permission_rules "$2" "$3" "$3/a" "$3/d"; cat "$3/a"; echo ---; cat "$3/d"' _ "$ROOT/lib.sh" "$P18" "$TMP")"
check "permissions: no packages -> install commands denied" grep -qx 'Bash(npm install \*)' <<<"$OUT"
check "permissions: no network -> WebFetch, WebSearch, curl denied" bash -c 'grep -qx WebFetch <<<"$1" && grep -qx WebSearch <<<"$1" && grep -qx "Bash(curl \*)" <<<"$1"' _ "$OUT"
check "permissions: extra commands become allow rules" bash -c 'grep -qx "Bash(make \*)" <<<"$1" && grep -qx "Bash(docker compose \*)" <<<"$1"' _ "$OUT"
check "permissions: off-limits paths become absolute Read/Edit deny rules" bash -c 'grep -qx "Read(/$2/data/private/\*\*)" <<<"$1" && grep -qx "Edit(/$2/secrets.txt)" <<<"$1"' _ "$OUT" "$P18"
OUT="$(bash "$ROOT/pawl" permissions "$P18" --show 2>&1)"
check "pawl permissions --show prints the answers and the rules" bash -c 'grep -q "packages no, network no" <<<"$1" && grep -q "allow  Bash(make \*)" <<<"$1"' _ "$OUT"
check "pawl permissions without a terminal does not hang" bash -c '! bash "$1" permissions "$2" </dev/null >/dev/null 2>&1' _ "$ROOT/pawl" "$P18"
rm -f "$AC_HOME/repos/perm18.env"
OUT="$(bash -c '. "$1"; printf "%s\n" "Claude usage limit reached." "Your limit resets at 5pm (Europe/Berlin)." | ac_limit_reset' _ "$ROOT/lib.sh")"
check "usage limit: the reset time is read from the screen" grep -q 'resets at 5pm (Europe/Berlin)' <<<"$OUT"
OUT="$(bash -c '. "$1"; n=$(date +%s); e=$(ac_limit_epoch "resets in 2 hours" "$n"); echo $((e - n))' _ "$ROOT/lib.sh")"
check "usage limit: 'resets in 2 hours' is two hours from now" [ "$OUT" = 7200 ]
OUT="$(bash -c '. "$1"; n=$(date +%s); e=$(ac_limit_epoch "resets at 5pm (Europe/Berlin)" "$n"); echo $((e - n))' _ "$ROOT/lib.sh")"
check "usage limit: a clock time is its next occurrence" bash -c '[ "$1" -ge -3600 ] && [ "$1" -le 82800 ]' _ "$OUT"
OUT="$(bash -c '. "$1"; n=$(date +%s); e=$(ac_limit_epoch "resets at $(perl -e "@t=localtime(time-7200); printf q(%d:%02d), \$t[2], \$t[1]")" "$n"); echo $((e - n))' _ "$ROOT/lib.sh")"
check "usage limit: a clock time two hours ago means tomorrow" bash -c '[ "$1" -gt 75000 ]' _ "$OUT"
check "usage limit: 'in 2h 30m' adds up" bash -c '. "$1"; n=1000000; [ "$(ac_limit_epoch "resets in 2h 30m" $n)" = $((n + 9000)) ]' _ "$ROOT/lib.sh"
check "usage limit: the time zone on screen counts (UTC vs Asia/Tokyo is 9 h)" bash -c '. "$1"; n=$(date +%s); u=$(ac_limit_epoch "resets 5pm (UTC)" $n); t=$(ac_limit_epoch "resets 5pm (Asia/Tokyo)" $n); [ $(( ((u - t) % 86400 + 86400) % 86400 )) = 32400 ]' _ "$ROOT/lib.sh"
OUT="$(bash -c '. "$1"; n=$(date +%s); d=$(LC_ALL=C perl -MPOSIX -e "print strftime(q(%b %d), localtime(time + 3 * 86400))"); txt=$(printf "Weekly limit reached - resets %s, 5pm\n" "$d" | ac_limit_reset); e=$(ac_limit_epoch "$txt" $n); echo $(( (e - n) / 3600 ))' _ "$ROOT/lib.sh")"
check "usage limit: a date on screen ('Dec 20, 5pm') is that day" bash -c '[ "$1" -ge 48 ] && [ "$1" -le 96 ]' _ "$OUT"
check "usage limit: a clock time after a DST change is still that clock time" bash -c '. "$1"; n=$(TZ=Europe/Berlin perl -MPOSIX -e "print mktime(0, 0, 19, 24, 9, 126, 0, 0, -1)"); e=$(TZ=Europe/Berlin ac_limit_epoch "resets at 5pm" "$n"); [ "$(TZ=Europe/Berlin perl -MPOSIX -e "print strftime(q(%d %H:%M), localtime(\$ARGV[0]))" "$e")" = "25 17:00" ]' _ "$ROOT/lib.sh"
check "usage limit: no time on screen gives no reset time" bash -c '. "$1"; [ -z "$(ac_limit_epoch "" 1000)" ]' _ "$ROOT/lib.sh"
N18="pawl-nh18"; mkdir -p "$AC_HOME/state/$N18"
printf '{"message":"Claude needs your permission to use Bash","notification_type":"permission_prompt"}' | NOTIFY_DRYRUN=1 AC_SESSION="$N18" bash "$ROOT/notify-hook.sh"
check "notification hook: a permission prompt is logged and you are told once" bash -c 'grep -q "Claude Code asks (permission_prompt): Claude needs your permission" "$1/watchdog.log" && [ -s "$1/asked-notified" ] && grep -q "^waiting" "$1/run-state"' _ "$AC_HOME/state/$N18"
if command -v tmux >/dev/null 2>&1; then
  wd18() { # <session> <screen text>: runs the watchdog for a few rounds against a fake screen
    local s="$1" d="$AC_HOME/state/$1"; mkdir -p "$d"
    tmux kill-session -t "=$s" 2>/dev/null; tmux new-session -d -s "$s" -x 120 -y 30 "printf '%s' '$2'; cat"
    NOTIFY_DRYRUN=1 WATCHDOG_INTERVAL=1 bash "$ROOT/watchdog.sh" "$s" "$d" >/dev/null 2>&1 &
    sleep 5; tmux kill-session -t "=$s" 2>/dev/null; wait 2>/dev/null
  }
  wd18 pawl-wd18a $'Recommended plugin: install the TypeScript language server?\n  Esc to close\n'
  check "dialogs: a harmless dialog is closed with Esc and logged" grep -q 'Dialog closed automatically (Esc)' "$AC_HOME/state/pawl-wd18a/watchdog.log"
  wd18 pawl-wd18b $'Bash command: rm -rf build\nDo you want to proceed?\n 1. Yes\n 2. No\n Esc to cancel\n'
  check "dialogs: a permission question is never answered, you are told" bash -c 'grep -q "Access question on screen (not answered automatically): Do you want to proceed" "$1/watchdog.log" && ! grep -q "closed automatically" "$1/watchdog.log"' _ "$AC_HOME/state/pawl-wd18b"
  wd18 pawl-wd18c $'Claude usage limit reached. Your limit resets at 5pm (Europe/Berlin).\n'
  check "usage limit: logged with the reset time" grep -q 'Usage limit reached (resets at 5pm' "$AC_HOME/state/pawl-wd18c/watchdog.log"
  # After the reset Claude does not go on by itself: the watchdog must notice and send a continuation
  # prompt, and if the screen then stays frozen, raise the stall alarm (no silent hang).
  wd18limit() { # <session> <screen text> [extra env...]: limit screen; the pane records what is typed
    local s="$1" d="$AC_HOME/state/$1" txt="$2"; shift 2; mkdir -p "$d"
    tmux kill-session -t "=$s" 2>/dev/null
    tmux new-session -d -s "$s" -x 120 -y 30 "printf '%s' '$txt'; cat > '$d/typed.txt'"
    env "$@" NOTIFY_DRYRUN=1 WATCHDOG_INTERVAL=1 STALL_MINUTES=0 bash "$ROOT/watchdog.sh" "$s" "$d" >/dev/null 2>&1 &
    sleep 6; tmux kill-session -t "=$s" 2>/dev/null; wait 2>/dev/null
  }
  wd18limit pawl-wd18h $'Claude usage limit reached. Your limit resets in 3 hours.\n'
  check "usage limit: before the reset nothing is sent and there is no stall alarm" bash -c '[ ! -s "$1/typed.txt" ] && grep -q "Usage limit reached" "$1/watchdog.log" && ! grep -Eq "continuation prompt sent|No screen change" "$1/watchdog.log"' _ "$AC_HOME/state/pawl-wd18h"
  wd18limit pawl-wd18f $'Claude usage limit reached.\n' AC_LIMIT_FALLBACK=2
  check "usage limit without a reset time: continuation prompt after the fixed wait" bash -c 'grep -q "continue working" "$1/typed.txt" && grep -q "Usage limit should be over" "$1/watchdog.log"' _ "$AC_HOME/state/pawl-wd18f"
  check "usage limit: after the prompt the stall alarm is armed again (fires with STALL_MINUTES=0)" awk '/Usage limit should be over/{f=1} f&&/No screen change/{ok=1} END{exit !ok}' "$AC_HOME/state/pawl-wd18f/watchdog.log"
  wd18limit pawl-wd18k $'Claude usage limit reached.\n' AC_LIMIT_FALLBACK=08
  check "usage limit: a value with a leading zero (08) is read as decimal, the watchdog keeps running" grep -q "checking again at" "$AC_HOME/state/pawl-wd18k/watchdog.log"
  mkdir -p "$AC_HOME/state/pawl-wd18l"; : > "$AC_HOME/state/pawl-wd18l/stop-requested"
  wd18limit pawl-wd18l $'Claude usage limit reached.\n' AC_LIMIT_FALLBACK=2
  check "usage limit: no continuation prompt while a stop after the milestone is pending" bash -c 'grep -q "a stop after this milestone is pending" "$1/watchdog.log" && [ ! -s "$1/typed.txt" ]' _ "$AC_HOME/state/pawl-wd18l"
  wd18limit pawl-wd18i $'Claude usage limit reached.\n' AC_LIMIT_FALLBACK=soon AC_LIMIT_BUFFER=2m
  check "usage limit: bad AC_LIMIT_* values fall back to the defaults, the watchdog keeps running" bash -c 'grep -q "checking again at" "$1/watchdog.log" && ! grep -q "continuation prompt sent" "$1/watchdog.log" && [ ! -s "$1/typed.txt" ]' _ "$AC_HOME/state/pawl-wd18i"
  d18="$AC_HOME/state/pawl-wd18j"; mkdir -p "$d18"; tmux kill-session -t =pawl-wd18j 2>/dev/null
  tmux new-session -d -s pawl-wd18j -x 120 -y 30 "printf 'Claude usage limit reached.\n'; i=0; while :; do i=\$((i+1)); printf '\rWorking %s' \$i; sleep 0.3; done"
  AC_LIMIT_FALLBACK=1 NOTIFY_DRYRUN=1 WATCHDOG_INTERVAL=1 bash "$ROOT/watchdog.sh" pawl-wd18j "$d18" >/dev/null 2>&1 &
  sleep 5; tmux kill-session -t =pawl-wd18j 2>/dev/null; wait 2>/dev/null
  check "usage limit: no prompt is typed while Claude is working again" bash -c 'grep -q "Claude is working again" "$1/watchdog.log" && ! grep -q "continuation prompt sent" "$1/watchdog.log"' _ "$d18"
  past="$(perl -e '@t=localtime(time-120); printf "%d:%02d", $t[2], $t[1]')"
  wd18limit pawl-wd18g "Claude usage limit reached. Your limit resets at $past." AC_LIMIT_BUFFER=0
  check "usage limit: a reset time that has passed gets a continuation prompt" grep -q "continue working" "$AC_HOME/state/pawl-wd18g/typed.txt"
  mkdir -p "$AC_HOME/state/pawl-wd18d"; echo 1 > "$AC_HOME/state/pawl-wd18d/claude-exit"
  wd18 pawl-wd18d $'claude exited (exit 1). This window closes in 30 s.\n'
  check "run state: claude exiting with an error is 'crashed'" grep -q '^crashed' "$AC_HOME/state/pawl-wd18d/run-state"
  wd18 pawl-wd18e $'Working on step 2...\n'
  check "run state: a session that ends on its own is 'ended'" grep -q '^ended' "$AC_HOME/state/pawl-wd18e/run-state"
fi

echo "[19] robustness: config check, Claude Code version, screens, clean, logs, one run per repo, update notice"
# shellcheck disable=SC1091
( . "$ROOT/lib.sh"
  for f in "$ROOT"/tests/screens/*.txt; do
    want="$(basename "$f" .txt)"; want="${want%%-*}"
    got="$(ac_screen_class "$(cat "$f")")"
    [ "$got" = "$want" ] || { echo "screen $(basename "$f"): expected $want, got $got"; exit 1; }
  done ) > "$TMP/screens.out" 2>&1
check "captured screens are classified as their file names say" [ $? -eq 0 ]
[ -s "$TMP/screens.out" ] && cat "$TMP/screens.out"
check "version compare: 2.1.346 >= 2.1.139" bash -c '. "$1/lib.sh"; ac_version_ge 2.1.346 2.1.139 && ! ac_version_ge 2.1.99 2.1.139 && ac_version_ge v0.4.0 0.3.9 && ! ac_version_ge 0.3.0 0.10.0' _ "$ROOT"
C19="$TMP/cfg19"; mkdir -p "$C19"
printf 'REVIEWER="agy"\nWATCHDOG_INTERVAL="120"\nPERMISSION_MODE="auto"\n' > "$C19/good.env"
check "config check: good settings pass" bash -c '. "$1/lib.sh"; ac_check_config_file "$2"' _ "$ROOT" "$C19/good.env"
printf '# comment\nWATCHDOG_INTERVAL="2m"\nAUTO_PUSH="yes"\nPERMISSION_MODE="yolo"\nPROTECTED_REGEX="(tests"\nREVIEWER="gemini"\nREVIWER="agy"\n' > "$C19/bad.env"
OUT="$(bash -c '. "$1/lib.sh"; ac_check_config_file "$2"' _ "$ROOT" "$C19/bad.env" 2>&1)"; rc=$?
check "config check: bad settings fail" [ "$rc" -ne 0 ]
check "config check: file and line of a bad number" grep -q 'bad.env:2: WATCHDOG_INTERVAL must be a whole number' <<<"$OUT"
check "config check: 1/0 switch, mode, regex, reviewer, typo" bash -c 'grep -q ":3: AUTO_PUSH must be 1 or 0" <<<"$1" && grep -q ":4: PERMISSION_MODE unknown mode" <<<"$1" && grep -q ":5: PROTECTED_REGEX is not a valid" <<<"$1" && grep -q ":6: REVIEWER unknown reviewer" <<<"$1" && grep -q ":7: REVIWER unknown setting" <<<"$1"' _ "$OUT"
printf 'REVIWER="agy"\n' > "$C19/typo.env"
OUT="$(bash -c '. "$1/lib.sh"; ac_check_config_file "$2"' _ "$ROOT" "$C19/typo.env" 2>&1)"; rc=$?
check "config check: an unknown key alone is a warning, not an error" bash -c '[ "$1" -eq 0 ] && grep -q "REVIWER unknown setting (typo?), ignored (warning)" <<<"$2"' _ "$rc" "$OUT"
R19="$TMP/repo19"; mkdir -p "$R19"; git -C "$R19" init -q -b feature; echo x > "$R19/a"; git -C "$R19" add a; git -C "$R19" commit -qm x
printf 'MAX_HOOK_BLOCKS="five"\n' > "$R19/.pawl.env"
OUT="$(bash "$ROOT/pawl" config --check "$R19" 2>&1)"; rc=$?
check "pawl config --check names the repo file and fails" bash -c '[ "$1" -ne 0 ] && grep -q "\.pawl\.env:1: MAX_HOOK_BLOCKS" <<<"$2"' _ "$rc" "$OUT"
if command -v tmux >/dev/null 2>&1; then
  export NOTIFY_DRYRUN=1
  printf '#!/bin/bash\nsleep 30\n' > "$TMP/bin/claude"; chmod +x "$TMP/bin/claude"
  OUT="$(PATH="$TMP/bin:$PATH" bash "$ROOT/pawl" start "$R19" --goal x --name cfg19 </dev/null 2>&1)"; rc=$?
  check "start refuses bad settings, with file and line" bash -c '[ "$1" -ne 0 ] && grep -q "\.pawl\.env:1: MAX_HOOK_BLOCKS" <<<"$2" && ! tmux has-session -t =pawl-cfg19 2>/dev/null' _ "$rc" "$OUT"
  printf 'VERIFY_CMD="true"\n' > "$R19/.pawl.env"
  OUT="$(PATH="$TMP/bin:$PATH" AC_CLAUDE_VERSION=2.1.100 bash "$ROOT/pawl" start "$R19" --goal x --name cfg19 </dev/null 2>&1)"; rc=$?
  check "start refuses a Claude Code without /goal" bash -c '[ "$1" -ne 0 ] && grep -q "2.1.100 is too old" <<<"$2"' _ "$rc" "$OUT"
  check "doctor says when Claude Code is too old" bash -c 'PATH="$2:$PATH" AC_CLAUDE_VERSION=2.1.100 bash "$1" doctor | grep -q "^too old  Claude Code 2.1.100"' _ "$ROOT/pawl" "$TMP/bin"
  PATH="$TMP/bin:$PATH" bash "$ROOT/pawl" start "$R19" --goal x --name one19 </dev/null >/dev/null 2>&1
  OUT="$(PATH="$TMP/bin:$PATH" bash "$ROOT/pawl" start "$R19" --goal y --name two19 </dev/null 2>&1)"; rc=$?
  check "a second run on the same repo is refused" bash -c '[ "$1" -ne 0 ] && grep -q "run pawl-one19 already works in" <<<"$2" && ! tmux has-session -t =pawl-two19 2>/dev/null' _ "$rc" "$OUT"
  check "pawl clean never touches a running run" bash -c 'touch -t 202001010000 "$2"/*; bash "$1" clean --older-than 1d >/dev/null; [ -d "$2" ]' _ "$ROOT/pawl" "$AC_HOME/state/pawl-one19"
  bash "$ROOT/pawl" stop one19 >/dev/null 2>&1
  R19B="$TMP/repo19b"; mkdir -p "$R19B"; git -C "$R19B" init -q -b feature; echo x > "$R19B/a"; git -C "$R19B" add a; git -C "$R19B" commit -qm x
  echo "old note" > "$AC_HOME/state/pawl-one19/notes/assumptions.md"
  OUT="$(PATH="$TMP/bin:$PATH" bash "$ROOT/pawl" start "$R19B" --goal x --name one19 </dev/null 2>&1)"
  check "a name used before for another repo: its old state is kept aside and you are told" bash -c 'grep -q "was used before for" <<<"$1" && grep -q "old note" "$2"/pawl-one19.before-*/notes/assumptions.md && [ ! -f "$2/pawl-one19/notes/assumptions.md" ]' _ "$OUT" "$AC_HOME/state"
  bash "$ROOT/pawl" stop one19 >/dev/null 2>&1
  # A quick restart after the tmux session ended (crash, closed window) must not leave the old
  # watchdog running next to the new one: both would watch and notify for the same run.
  wdcount() { ps -axo command= | grep -c "[w]atchdog.sh ${1:-pawl-wd19} " || true; }
  waitfor() { local i; for i in $(seq 1 50); do "$@" && return 0; sleep 0.2; done; return 1; }   # up to 10 s
  W19="$AC_HOME/state/pawl-wd19"
  PATH="$TMP/bin:$PATH" bash "$ROOT/pawl" start "$R19B" --goal x --name wd19 </dev/null >/dev/null 2>&1
  waitfor grep -q "Watchdog started for" "$W19/watchdog.log"; tmux kill-session -t =pawl-wd19 2>/dev/null
  PATH="$TMP/bin:$PATH" bash "$ROOT/pawl" start "$R19B" --goal x --name wd19 </dev/null >/dev/null 2>&1
  waitfor bash -c '[ "$(grep -c "Watchdog started for" "$1")" -ge 2 ]' _ "$W19/watchdog.log"
  check "restart: one watchdog per run, the old one is stopped" [ "$(wdcount)" = 1 ]
  check "restart: the watchdog log shows no overlapping watchdogs" \
    awk '/ Watchdog started for /{ if (up) n++; up=1 } / watchdog exiting$/{ up=0 } END{ exit n > 0 }' "$W19/watchdog.log"
  NOTIFY_DRYRUN=1 WATCHDOG_INTERVAL=1 bash "$ROOT/watchdog.sh" pawl-wd19 "$W19" "$R19B" >/dev/null 2>&1 &
  second=$!
  waitfor bash -c '! kill -0 "$1" 2>/dev/null' _ "$second"
  check "lock: a second watchdog for the same run exits at once" bash -c '! kill -0 "$2" 2>/dev/null && [ "$(ps -axo command= | grep -c "[w]atchdog.sh pawl-wd19 ")" = 1 ] && grep -q "already watches this run" "$1/watchdog.log"' _ "$W19" "$second"
  # A stale lock whose pid now belongs to another run's watchdog does not keep this run unwatched
  bash "$ROOT/pawl" stop wd19 >/dev/null 2>&1
  PATH="$TMP/bin:$PATH" bash "$ROOT/pawl" start "$R19B" --goal x --name wd19 </dev/null >/dev/null 2>&1
  waitfor test -s "$W19/watchdog.pid"
  otherwd="$(cat "$W19/watchdog.pid")"; W19B="$AC_HOME/state/pawl-wd19b"
  mkdir -p "$W19B/watchdog.lock"; echo "$otherwd" > "$W19B/watchdog.lock/pid"
  tmux new-session -d -s pawl-wd19b "sleep 20"
  NOTIFY_DRYRUN=1 WATCHDOG_INTERVAL=1 bash "$ROOT/watchdog.sh" pawl-wd19b "$W19B" >/dev/null 2>&1 &
  taker=$!
  waitfor grep -q "Watchdog started for pawl-wd19b" "$W19B/watchdog.log"
  check "lock: a stale lock held by another run's watchdog is taken over" bash -c '[ "$(cat "$1/watchdog.lock/pid")" = "$2" ] && kill -0 "$2" && grep -q "Watchdog started for pawl-wd19b" "$1/watchdog.log" && ! grep -q "already watches" "$1/watchdog.log"' _ "$W19B" "$taker"
  tmux kill-session -t =pawl-wd19b 2>/dev/null
  bash "$ROOT/pawl" stop wd19 >/dev/null 2>&1
  waitfor bash -c '[ "$(ps -axo command= | grep -c "[w]atchdog.sh pawl-wd19 ")" = 0 ]'
  check "stop: no watchdog is left" [ "$(wdcount)" = 0 ]
  waitfor bash -c '[ "$(ps -axo command= | grep -c "[w]atchdog.sh pawl-wd19b ")" = 0 ]'
  unset NOTIFY_DRYRUN
fi
mkdir -p "$AC_HOME/state/pawl-old19/notes"; echo x > "$AC_HOME/state/pawl-old19/watchdog.log"
touch -t 202001010000 "$AC_HOME/state/pawl-old19/watchdog.log" "$AC_HOME/state/pawl-old19/notes"
mkdir -p "$AC_HOME/state/pawl-new19"; echo x > "$AC_HOME/state/pawl-new19/watchdog.log"
OUT="$(bash "$ROOT/pawl" clean --dry-run 2>&1)"
check "clean --dry-run lists an old ended run and removes nothing" bash -c 'grep -q "would remove pawl-old19" <<<"$1" && ! grep -q pawl-new19 <<<"$1" && [ -d "$2/pawl-old19" ]' _ "$OUT" "$AC_HOME/state"
bash "$ROOT/pawl" clean >/dev/null 2>&1
check "clean removes old ended runs and keeps recent ones" bash -c '[ ! -d "$1/pawl-old19" ] && [ -d "$1/pawl-new19" ]' _ "$AC_HOME/state"
check "clean rejects a bad age" bash -c '! bash "$1" clean --older-than soon >/dev/null 2>&1' _ "$ROOT/pawl"
head -c 3000 /dev/zero | tr '\0' 'a' | fold -w 99 > "$TMP/big.log"
bash -c '. "$1/lib.sh"; ac_cap_log "$2" 1000' _ "$ROOT" "$TMP/big.log"
check "a log over its cap is cut to its newest part" bash -c '[ "$(wc -c < "$1")" -lt 1000 ] && head -n 1 "$1" | grep -q "older lines removed"' _ "$TMP/big.log"
# update notice with a fake curl (no request leaves the machine)
cat > "$TMP/bin/curl" <<'EOF'
#!/bin/bash
echo '[{"tag_name":"v9.9.9","draft":true},{"tag_name":"v9.9.8","draft":false,"prerelease":true}]'
EOF
chmod +x "$TMP/bin/curl"
OUT="$(PATH="$TMP/bin:$PATH" UPDATE_CHECK=1 bash "$ROOT/pawl" update-check --force 2>&1)"
check "update-check finds a newer release (drafts ignored, pre-releases count)" grep -q 'Update available: pawl 9.9.8' <<<"$OUT"
check "update-check says how to update" grep -q 'pull && .*install.sh' <<<"$OUT"
check "pawl version shows the notice" bash -c 'UPDATE_CHECK=1 bash "$1" version | grep -q "Update available: pawl 9.9.8"' _ "$ROOT/pawl"
printf '#!/bin/bash\necho "[{\\"tag_name\\":\\"v9.9.9\\"}]"\n' > "$TMP/bin/curl"
PATH="$TMP/bin:$PATH" UPDATE_CHECK=1 bash "$ROOT/pawl" update-check >/dev/null 2>&1
check "update-check asks at most once a day" grep -q '9.9.8' "$AC_HOME/update-check"
bash "$ROOT/pawl" update-check >/dev/null 2>&1
check "UPDATE_CHECK=0: nothing is asked and no notice is kept" [ ! -f "$AC_HOME/update-check" ]
# after an update the saved result can be older than the installed version: never shown as "newest"
printf '%s\t0.0.1\n' "$(date +%s)" > "$AC_HOME/update-check"
printf '#!/bin/bash\nexit 7\n' > "$TMP/bin/curl"
OUT="$(PATH="$TMP/bin:$PATH" UPDATE_CHECK=1 bash "$ROOT/pawl" doctor 2>&1)"
check "doctor never names a release older than the installed one as newest" bash -c '! grep -q "newest release: 0.0.1" <<<"$1"' _ "$OUT"
printf '#!/bin/bash\necho "[{\\"tag_name\\":\\"v9.9.7\\"}]"\n' > "$TMP/bin/curl"
printf '%s\t0.0.1\n' "$(date +%s)" > "$AC_HOME/update-check"
PATH="$TMP/bin:$PATH" UPDATE_CHECK=1 bash "$ROOT/pawl" update-check >/dev/null 2>&1
check "a saved result older than the installed version is asked again at once" grep -q '9.9.7' "$AC_HOME/update-check"
rm -f "$AC_HOME/update-check"
printf '#!/bin/bash\nexit 7\n' > "$TMP/bin/curl"
OUT="$(PATH="$TMP/bin:$PATH" UPDATE_CHECK=1 bash "$ROOT/pawl" update-check --force 2>&1)"
check "update-check offline: a calm message" grep -q 'Could not reach GitHub' <<<"$OUT"
rm -f "$TMP/bin/curl" "$AC_HOME/update-check"

echo "[20] Linux on par with macOS: notify-send, install hints, PATH for bash and zsh"
if command -v osascript >/dev/null 2>&1; then
  echo "  --   osascript present (macOS): notify-send path not used, skipped"
else
  NB="$TMP/nsbin"; mkdir -p "$NB"
  printf '#!/bin/bash\nprintf "%%s\\n" "$@" >> "%s/notify-send.txt"\n' "$TMP" > "$NB/notify-send"; chmod +x "$NB/notify-send"
  rm -f "$TMP/notify-send.txt"
  PATH="$NB:$PATH" NTFY_TOPIC="" bash "$ROOT/notify.sh" "pawl: Session ended" 'a "quoted" $message'
  check "notify.sh uses notify-send on Linux, text passed as arguments" bash -c 'grep -qx -- "--app-name=pawl" "$1" && grep -qx -- "--urgency=normal" "$1" && grep -qx "pawl: Session ended" "$1" && grep -qxF "a \"quoted\" \$message" "$1"' _ "$TMP/notify-send.txt"
  rm -f "$TMP/notify-send.txt"
  PATH="$NB:$PATH" NTFY_TOPIC="" bash "$ROOT/notify.sh" "pawl: needs you (app)" "Do you want to proceed?"
  check "messages that need you are critical (stay on screen)" grep -qx -- "--urgency=critical" "$TMP/notify-send.txt"
  printf '#!/bin/bash\nexit 1\n' > "$NB/notify-send"
  PATH="$NB:$PATH" NTFY_TOPIC="" bash "$ROOT/notify.sh" "t" "m"
  check "a failing notify-send (no desktop, e.g. over SSH) does not fail notify.sh" [ $? -eq 0 ]
fi
check "install hints name a package manager command" bash -c '. "$1/lib.sh"; ac_pkg_hint tmux | grep -Eq "(brew|apt|dnf|pacman|zypper) .*tmux|package manager"' _ "$ROOT"
check "tmux and node hints are no longer macOS-only" bash -c '! grep -n "brew install tmux\|brew install node" "$1"/cli/*.sh' _ "$ROOT"
if [ "$(uname -s)" = Darwin ]; then RC_BASH=.bash_profile; else RC_BASH=.bashrc; fi
H3="$TMP/h3"; mkdir -p "$H3"
HOME="$H3" SHELL=/bin/bash bash -c 'unset AC_HOME PAWL_HOME; bash "$1" --no-topic; bash "$1" --no-topic' _ "$ROOT/install.sh" >/dev/null 2>&1
check "install.sh adds ~/.local/bin to PATH for bash ($RC_BASH), once" bash -c '[ "$(grep -c "\.local/bin" "$1")" = 1 ]' _ "$H3/$RC_BASH"
H4="$TMP/h4"; mkdir -p "$H4"
HOME="$H4" SHELL=/bin/zsh bash -c 'unset AC_HOME PAWL_HOME; bash "$1" --no-topic' _ "$ROOT/install.sh" >/dev/null 2>&1
check "install.sh adds ~/.local/bin to PATH for zsh (.zshrc)" grep -q '\.local/bin' "$H4/.zshrc"
H5="$TMP/h5"; mkdir -p "$H5"
HOME="$H5" SHELL=/bin/bash PATH="$H5/.local/bin:$PATH" bash -c 'unset AC_HOME PAWL_HOME; bash "$1" --no-topic' _ "$ROOT/install.sh" >/dev/null 2>&1
check "install.sh leaves shell files alone when ~/.local/bin is already on PATH" [ ! -e "$H5/$RC_BASH" ]
H6="$TMP/h6"; mkdir -p "$H6" "$TMP/noossl"
for t in bash cat chmod cp cut date dirname grep ln mkdir mv od pwd readlink rm sed tr uname basename env; do
  p="$(command -v "$t" 2>/dev/null)" && ln -sf "$p" "$TMP/noossl/$t"
done
HOME="$H6" SHELL=/bin/sh PATH="$TMP/noossl" "$TMP/noossl/bash" -c 'unset AC_HOME PAWL_HOME; bash "$1"' _ "$ROOT/install.sh" >/dev/null 2>&1
check "install.sh makes an ntfy topic without openssl" grep -Eq '^NTFY_TOPIC="ac-[0-9a-f]{24}"$' "$H6/.pawl/config.env"

echo
echo "Result: $PASS ok, $FAILN failed"
[ "$FAILN" -eq 0 ]
