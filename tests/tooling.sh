#!/bin/bash
# tests/tooling.sh - tests for the development tools in scripts/ (commit message check, CHANGELOG
# helpers for the release workflow, release archive, Homebrew formula, the agent Stop hook check) and the single version source. Exit 0 = everything ok.
# helpers for the release workflow, release archive, Homebrew formula, the run log analysis) and the single version source. Exit 0 = everything ok.
set -uo pipefail
# Run from a git hook in a worktree (lefthook pre-push), git exports GIT_DIR and friends: left set,
# every test repo below would be the developer's own repository (commits, config, pushes to origin)
while read -r v; do unset "$v"; done < <(git rev-parse --local-env-vars)
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
TMP="$(mktemp -d /tmp/pawl-tooling.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT
PASS=0; FAILN=0
ok() { PASS=$((PASS+1)); echo "  ok   $1"; }
bad() { FAILN=$((FAILN+1)); echo "  FAIL $1"; }
check() { local d="$1"; shift; if "$@"; then ok "$d"; else bad "$d"; fi; }
refute() { local d="$1"; shift; if "$@"; then bad "$d"; else ok "$d"; fi; }
title() { bash "$ROOT/scripts/check-commit-msg.sh" --title "$1" >/dev/null 2>&1; }
msgfile() { printf '%b' "$1" > "$TMP/msg"; bash "$ROOT/scripts/check-commit-msg.sh" "$TMP/msg" >/dev/null 2>&1; }

echo "[1] Commit messages and pull request titles"
for t in "feat: answer dialogs from the dashboard" "fix(watchdog): notice the trust dialog" \
         "feat!: drop the auto-claude command" "docs(readme): add a screenshot" "chore: release 0.4.0"; do
  check "accepts: $t" title "$t"
done
for t in "Add stuff" "feat:no space" "feature: wrong type" "fix(UI): upper-case scope" "fix: ends with a full stop." \
         "fix: $(printf '%070d' 0)" ""; do
  refute "rejects: ${t:-<empty>}" title "$t"
done
check "message file: skips git's # comments" msgfile '# Please enter the commit message\n\nfix: real subject\n\nbody\n'
refute "message file: rejects a bad subject" msgfile 'update things\n'
check "message file: lets git's merge commits through" msgfile "Merge branch 'main'\n"
check "message file: lets fixup! commits through" msgfile 'fixup! fix: x\n'
check "explains the format on failure" bash -c 'bash "$1" --title "bad" 2>&1 | grep -q "expected: <type>"' _ "$ROOT/scripts/check-commit-msg.sh"

echo "[2] CHANGELOG helpers"
C="$TMP/CHANGELOG.md"
cat > "$C" <<'MD'
# Changelog

## Unreleased

- **Big thing**: explained for users.
- Small thing.

## [0.4.0](https://github.com/ayhancolakoglu/pawl/compare/v0.3.0...v0.4.0) (2026-12-20)


### Features

* add a thing ([#21](https://example.invalid/21)) ([abc1234](https://example.invalid/abc1234))

## 0.3.0

- Old notes.
MD
bash "$ROOT/scripts/changelog.sh" fold "$C"
check "fold: Unreleased heading stays, now empty" bash -c 'awk "/^## Unreleased/{u=1;next} u&&/^## /{exit} u&&/[^ ]/{x=1} END{exit x}" "$1"' _ "$C"
check "fold: notes become the release's Highlights, above the commits" bash -c \
  'awk "/^## \\[0.4.0\\]/{r=1} r&&/^### Highlights/{h=NR} r&&/Big thing/{b=NR} r&&/^### Features/{f=NR} END{exit !(h&&b>h&&f>b)}" "$1"' _ "$C"
cp "$C" "$TMP/again.md"; bash "$ROOT/scripts/changelog.sh" fold "$TMP/again.md"
check "fold: a second run changes nothing" cmp -s "$C" "$TMP/again.md"
printf '# Changelog\n\n## Unreleased\n\n- x\n\n## 0.3.0\n\n- y\n' > "$TMP/norel.md"; cp "$TMP/norel.md" "$TMP/norel.orig"
check "fold: refuses without a release-please section" bash -c '! bash "$1" fold "$2" 2>/dev/null && cmp -s "$2" "$3"' _ \
  "$ROOT/scripts/changelog.sh" "$TMP/norel.md" "$TMP/norel.orig"
bash "$ROOT/scripts/changelog.sh" section 0.4.0 "$C" > "$TMP/notes"
check "section: release notes have highlights and commits" bash -c 'grep -q "Big thing" "$1" && grep -q "add a thing" "$1"' _ "$TMP/notes"
check "section: release notes stop at the previous version" bash -c '! grep -q "Old notes" "$1"' _ "$TMP/notes"
check "section: plain headings work too" bash -c 'bash "$1" section 0.3.0 "$2" | grep -q "Old notes"' _ "$ROOT/scripts/changelog.sh" "$C"
check "section: 0.4 does not match 0.4.0" bash -c '[ -z "$(bash "$1" section 0.4 "$2")" ]' _ "$ROOT/scripts/changelog.sh" "$C"
check "section: the real CHANGELOG has 0.3.0" bash -c 'bash "$1" section 0.3.0 "$2" | grep -q "Renamed to"' _ "$ROOT/scripts/changelog.sh" "$ROOT/CHANGELOG.md"

echo "[3] One version source"
V="$(cat "$ROOT/VERSION")"
check "VERSION is x.y.z" bash -c '[[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]' _ "$V"
check "release-please starts from VERSION" grep -q "\"\\.\": \"$V\"" "$ROOT/.release-please-manifest.json"
HEAD_SHORT="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null | cut -c1-7)"
check "pawl version prints VERSION and the commit" bash -c '[ "$(bash "$1" version)" = "pawl $2${3:+ ($3)}" ]' _ "$ROOT/pawl" "$V" "$HEAD_SHORT"
if command -v node >/dev/null 2>&1; then
  check "the dashboard prints VERSION" bash -c '[ "$(node "$1" --version)" = "$2" ]' _ "$ROOT/tui/dist/pawl-ui.mjs" "$V"
fi
check "no other file carries the version" bash -c '! grep -nE "\"version\": \"[0-9]|AC_VERSION=\"[0-9]|VERSION = .[0-9]" "$1/lib.sh" "$1/tui/package.json" "$1/tui/src/main.tsx"' _ "$ROOT"

echo "[release] archive, Homebrew formula, release workflow"
if git -C "$ROOT" rev-parse HEAD >/dev/null 2>&1; then
  REL="$TMP/rel"; HEAD_FULL="$(git -C "$ROOT" rev-parse HEAD)"; HV="$(git -C "$ROOT" show HEAD:VERSION)"
  ARCHIVE="$(bash "$ROOT/scripts/build-release.sh" "$REL" 2>"$TMP/rel.err")"
  check "build-release writes pawl-<VERSION>.tar.gz" test "$ARCHIVE" = "$REL/pawl-$HV.tar.gz" -a -s "$REL/pawl-$HV.tar.gz"
  check "the .sha256 file matches the archive" bash -c 'cd "$1" && if command -v sha256sum >/dev/null; then sha256sum -c "$2.sha256"; else shasum -a 256 -c "$2.sha256"; fi >/dev/null' _ "$REL" "pawl-$HV.tar.gz"
  mkdir -p "$TMP/x" && tar -xzf "$ARCHIVE" -C "$TMP/x"
  X="$TMP/x/pawl-$HV"
  check "the archive has the scripts, cli/, the dashboard build and install.sh" bash -c 'for f in pawl auto-claude lib.sh stop-hook.sh verify.sh review.sh watchdog.sh notify.sh notify-hook.sh install.sh cli/start.sh tui/dist/pawl-ui.mjs VERSION LICENSE config.env.example hook-settings.json.tmpl; do [ -e "$1/$f" ] || { echo "missing: $f"; exit 1; }; done' _ "$X"
  check "the archive leaves dev files out" bash -c 'for f in tests scripts .github tui/src tui/package.json lefthook.yml AGENTS.md; do [ ! -e "$1/$f" ] || { echo "present: $f"; exit 1; }; done' _ "$X"
  check "COMMIT in the archive is the commit it was built from" grep -qx "$HEAD_FULL" "$X/COMMIT"
  check "pawl from the archive names version and commit" bash -c '[ "$(PAWL_HOME="$2/h1" bash "$1/pawl" version)" = "pawl $3 (${4:0:7})" ]' _ "$X" "$TMP" "$HV" "$HEAD_FULL"
  check "pawl from the archive knows it is no clone" bash -c '. "$1/lib.sh"; [ "$(ac_install_kind)" = archive ]' _ "$X"
  if grep -q 'GNU tar' < <(tar --version 2>/dev/null); then
    A2="$(bash "$ROOT/scripts/build-release.sh" "$TMP/rel2")"
    check "the same commit gives the same archive" cmp -s "$ARCHIVE" "$A2"
  fi
  # Homebrew layout: Cellar/pawl/<v>/libexec with bin/ symlinks, opt/pawl -> the Cellar folder
  CEL="$TMP/brew/Cellar/pawl/$HV"; mkdir -p "$CEL/bin" "$TMP/brew/opt" "$TMP/brew/bin"
  cp -R "$X" "$CEL/libexec"
  ln -s "../Cellar/pawl/$HV" "$TMP/brew/opt/pawl"
  printf 'homebrew\n%s\n' "$TMP/brew/opt/pawl/libexec" > "$CEL/libexec/INSTALL_SOURCE"
  ln -s ../libexec/pawl "$CEL/bin/pawl"; ln -s "../Cellar/pawl/$HV/bin/pawl" "$TMP/brew/bin/pawl"
  BH="$TMP/brewhome"
  check "Homebrew: pawl version works through the bin symlinks" bash -c '[ "$(PAWL_HOME="$2" bash "$1" version 2>/dev/null)" = "pawl $3 (${4:0:7})" ]' _ "$TMP/brew/bin/pawl" "$BH" "$HV" "$HEAD_FULL"
  check "Homebrew: the first command creates config.env with a random ntfy topic" bash -c 'grep -Eq "^NTFY_TOPIC=\"ac-[0-9a-f]{24}\"$" "$1/config.env" && [ -d "$1/state" ] && [ -d "$1/repos" ]' _ "$BH"
  check "Homebrew: config.env is private (600)" bash -c '[ "$(stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1")" = 600 ]' _ "$BH/config.env"
  cp "$BH/config.env" "$TMP/config.keep"; echo 'REVIEWER="codex"' >> "$BH/config.env"
  PAWL_HOME="$BH" bash "$TMP/brew/bin/pawl" version >/dev/null 2>&1
  check "Homebrew: an existing config.env is left alone" grep -q '^REVIEWER="codex"' "$BH/config.env"
  printf '%s\t9.9.9\n' "$(date +%s)" > "$BH/update-check"
  check "Homebrew: the update notice says brew upgrade" bash -c 'PAWL_HOME="$2" bash "$1" version | grep -q "Update with: brew upgrade pawl"' _ "$TMP/brew/bin/pawl" "$BH"
  sed -i.bak 's/^UPDATE_CHECK=.*/UPDATE_CHECK="0"/' "$BH/config.env"
  check "Homebrew: runs use the stable opt/ path, not the Cellar folder" bash -c 'PAWL_HOME="$2" bash "$1" doctor 2>/dev/null | grep -q "installed via homebrew in $3"' _ "$TMP/brew/bin/pawl" "$BH" "$TMP/brew/opt/pawl/libexec"
  mkdir -p "$TMP/h1"; printf '%s\t9.9.9\n' "$(date +%s)" > "$TMP/h1/update-check"
  check "archive: the update notice points at the releases page" bash -c 'PAWL_HOME="$2" UPDATE_CHECK=1 bash "$1/pawl" version | grep -q "releases/latest"' _ "$X" "$TMP/h1"
  refute "archive: pawl does not create config.env on its own" test -e "$TMP/h1/config.env"
else
  echo "  --   not a git checkout, archive tests skipped"
fi
HF="$ROOT/scripts/homebrew-formula.sh"
SHA0="$(printf '%064d' 0 | tr 0 a)"
bash "$HF" 1.2.3 "$SHA0" > "$TMP/pawl.rb"
check "formula: url, sha256 and version of the release" bash -c 'grep -q "url \"https://github.com/ayhancolakoglu/pawl/releases/download/v1.2.3/pawl-1.2.3.tar.gz\"" "$1" && grep -q "sha256 \"$2\"" "$1"' _ "$TMP/pawl.rb" "$SHA0"
check "formula: needs tmux and node, links pawl, writes the stable path" bash -c 'grep -q "depends_on \"tmux\"" "$1" && grep -q "depends_on \"node\"" "$1" && grep -q "bin.install_symlink libexec/\"pawl\"" "$1" && grep -q "opt_libexec" "$1"' _ "$TMP/pawl.rb"
if command -v ruby >/dev/null 2>&1; then check "formula: valid Ruby" bash -c 'ruby -c "$1" >/dev/null' _ "$TMP/pawl.rb"; fi
refute "formula: rejects a bad sha256" bash -c 'bash "$1" 1.2.3 xyz >/dev/null 2>&1' _ "$HF"
refute "formula: rejects a non-https url" bash -c 'bash "$1" 1.2.3 "$2" http://example.com/x.tgz >/dev/null 2>&1' _ "$HF" "$SHA0"
RW="$ROOT/.github/workflows/release.yml"
check "release workflow: release-please and the release branch push use RELEASE_TOKEN" bash -c '[ "$(grep -c "secrets.RELEASE_TOKEN || github.token" "$1")" -ge 2 ]' _ "$RW"
check "release workflow: uploads the archive and its checksum" grep -q 'gh release upload "$TAG" "$archive" "$archive.sha256"' "$RW"

echo "[ci] which changes run the macOS smoke tests"
CC="$ROOT/scripts/ci-changes.sh"
check "docs-only change skips them" bash -c '[ "$(bash "$1" --files README.md docs/ROADMAP.md)" = false ]' _ "$CC"
check "release PR (VERSION, CHANGELOG, manifest) skips them" bash -c '[ "$(bash "$1" --files VERSION CHANGELOG.md .release-please-manifest.json)" = false ]' _ "$CC"
check "a script change runs them" bash -c '[ "$(bash "$1" --files README.md lib.sh)" = true ]' _ "$CC"
check "cli/, tests/, tui/ and workflow changes run them" bash -c 'for f in cli/start.sh tests/smoke.sh tui/src/state.ts .github/workflows/ci.yml pawl; do [ "$(bash "$1" --files "$f")" = true ] || exit 1; done' _ "$CC"
check "a push (main) always runs them" bash -c '[ "$(EVENT=push GITHUB_OUTPUT= bash "$1" | tail -n 1)" = code=true ]' _ "$CC"

echo "[docs] links and the command list"
if command -v python3 >/dev/null 2>&1; then
  check "links between README, SECURITY, CONTRIBUTING and docs/ resolve" bash -c 'cd "$1" && python3 scripts/check-doc-links.py' _ "$ROOT"
else
  echo "  --   python3 missing, link check skipped"
fi
HELP_CMDS="$(bash "$ROOT/pawl" help | sed -n '/^Run/,/^Settings:/p' | grep -E '^  [a-z]' | awk '{print $1}' | sort -u)"
DOC_CMDS="$(grep -E '^\| `[a-z]' "$ROOT/docs/usage.md" | cut -d'|' -f2 | grep -oE '`[a-z][a-z-]*' | tr -d '`' | sort -u)"
check "every command in 'pawl help' is in the docs/usage.md command table" bash -c 'for c in $1; do grep -qx "$c" <<<"$2" || { echo "missing in docs/usage.md: $c"; exit 1; }; done' _ "$HELP_CMDS" "$DOC_CMDS"
check "the docs/usage.md command table lists no command 'pawl help' does not know" bash -c 'for c in $2; do grep -qx "$c" <<<"$1" || { echo "not in pawl help: $c"; exit 1; }; done' _ "$HELP_CMDS" "$DOC_CMDS"


echo "  [tests] a git hook's repository variables do not reach the test repos"
for f in smoke tooling; do
  check "$f.sh clears git's repository variables before it makes test repos" \
    grep -q 'unset "$v"; done < <(git rev-parse --local-env-vars)' "$ROOT/tests/$f.sh"
done
echo "[agent] Stop hook check for agents working on pawl (scripts/agent-check.sh)"
AC="$ROOT/scripts/agent-check.sh"
check "plan: docs-only change runs ShellCheck and tooling, not smoke" bash -c '[ "$(bash "$1" --plan README.md | tr "\n" " ")" = "shellcheck tooling " ]' _ "$AC"
check "plan: a script change also runs smoke" bash -c 'bash "$1" --plan lib.sh | grep -qx smoke' _ "$AC"
check "plan: a tui/ change also checks tui/dist" bash -c 'bash "$1" --plan tui/src/state.ts | grep -qx tui-dist' _ "$AC"
# A throwaway repo with this script and stub checks, so the hook mode runs in seconds
AR="$TMP/agentrepo"; mkdir -p "$AR/scripts" "$AR/tests" "$TMP/agentbin"
cp "$AC" "$ROOT/scripts/ci-changes.sh" "$AR/scripts/"
printf '#!/bin/bash\nexit 0\n' > "$TMP/agentbin/shellcheck"; chmod +x "$TMP/agentbin/shellcheck"
printf '#!/bin/bash\nd="$(dirname "$0")/.."\n[ -f "$d/fixed" ] && ! grep -q y "$d/notes.md" || { echo "tooling broke"; exit 1; }\n' > "$AR/tests/tooling.sh"
printf '#!/bin/bash\nexit 0\n' > "$AR/tests/smoke.sh"
( cd "$AR" && git init -q && git add -A && git -c user.email=t@t -c user.name=t commit -qm init )
hook() { (cd "$AR" && echo '{}' | PATH="$TMP/agentbin:$PATH" PAWL_AGENT_CHECK_MAX_BLOCKS=2 bash scripts/agent-check.sh); }
check "hook: nothing changed, nothing printed" bash -c '[ -z "$1" ]' _ "$(hook)"
echo x > "$AR/notes.md"
O="$(hook)"
check "hook: a failing check blocks with valid JSON naming it" bash -c 'perl -MJSON::PP -e "my \$j=decode_json(\$ARGV[0]); exit !(\$j->{decision} eq q(block) && \$j->{reason} =~ /tooling/ && \$j->{reason} =~ /tooling broke/)" "$1"' _ "$O"
check "hook: inside a pawl run (AC_SESSION) it leaves the checks to the run" bash -c '[ -z "$(cd "$1" && echo "{}" | AC_SESSION=x bash scripts/agent-check.sh)" ]' _ "$AR"
hook >/dev/null
check "hook: after MAX_BLOCKS blocks it lets the agent stop with a warning" bash -c 'grep -q systemMessage <<<"$1"' _ "$(hook)"
touch "$AR/fixed"
check "hook: passes once the check is fixed" bash -c '[ -z "$1" ]' _ "$(hook)"
check "hook: remembers the passing state" bash -c '[ -s "$1/.git/pawl-agent-check/ok" ]' _ "$AR"
echo y >> "$AR/notes.md"
check "hook: an edit to a new (untracked) file runs the checks again" bash -c 'grep -q "\"decision\":\"block\"" <<<"$1"' _ "$(hook)"
echo "[runs] Run log analysis (scripts/analyze-runs.sh)"
AN="$ROOT/scripts/analyze-runs.sh"; S="$TMP/state"
mkdir -p "$S/run-a" "$S/run-b" "$S/old-run" "$S/not-a-run"
printf 'crashed\t2026-12-14 10:00:00\tclaude exited with code 1\n' > "$S/run-a/run-state"
cat > "$S/run-a/watchdog.log" <<'LOG'
2026-12-14 09:00:00 Watchdog started for run-a (interval 120s, stall 25 min, auto-dismiss on)
2026-12-14 09:10:00 Dialog closed automatically (Esc): What's new
2026-12-14 09:20:00 Open prompt detected: Run deploy with token=SuperSecret123 now?
2026-12-14 09:21:00 Open prompt detected: Run deploy with token=SuperSecret123 now?
2026-12-14 09:22:00 Open prompt detected: Send Authorization: Bearer abc123 to /home/me/key.txt?
2026-12-14 09:25:00 Dialog on screen: What's new
2026-12-14 09:26:00 Open prompt detected: Use password: "two words" and Basic dXNlcjpwYXNz?
2026-12-14 09:30:00 Access question on screen (not answered automatically): Allow network access?
2026-12-14 09:40:00 Stop hook aborted (signal, e.g. the 1800s hook timeout): its result was not counted
2026-12-14 09:50:00 Usage limit reached (resets 5pm)
2026-12-14 10:00:00 Claude crashed (exit 1)
LOG
cat > "$S/run-a/review.log" <<'LOG'
2026-12-14 09:35:00 codex (ChatGPT): failed (exit 124)
reviewer stderr with PRIVATE-DIFF-LINE and sk-ant-secretsecretsecret
2026-12-14 09:36:00 agy (Gemini): no VERDICT line
2026-12-14 09:36:30 claude (Claude Code review): failed (exit 1)
2026-12-14 09:38:00 review: not started, only 30s left in the Stop hook
2026-12-14 09:37:00 agy: skipped (agy not installed)
LOG
printf 'RESULT: FAILED (tests)\n' > "$S/run-a/last-verify.log"
printf '2026-12-14 08:00:00 Watchdog started for old-run\n2026-12-14 08:30:00 Stopped via pawl stop (0 leftover processes ended)\n2026-12-14 08:30:30 Open prompt detected: Claude crashed? Looks finished?\n2026-12-14 08:31:00 tmux session ended - watchdog exiting\n' > "$S/old-run/watchdog.log"
printf 'finished\t2026-12-14 11:00:00\tchecks passed\n' > "$S/run-b/run-state"; : > "$S/run-b/watchdog.log"
O="$(bash "$AN" "$S" 2>&1)"
check "runs: lists the runs, not other folders" bash -c 'grep -q "^run-a " <<<"$1" && grep -q "^old-run " <<<"$1" && ! grep -q not-a-run <<<"$1" && grep -q "Summary of 3 run" <<<"$1"' _ "$O"
check "runs: end state from run-state, and from watchdog.log for old runs" bash -c 'grep -Eq "^run-a +crashed +FAILED" <<<"$1" && grep -Eq "^old-run +stopped" <<<"$1"' _ "$O"
check "runs: counts crashes, hook timeouts, limits, dialogs" bash -c 'grep -q "Crashes: *1" <<<"$1" && grep -q "Hook timeouts: *1" <<<"$1" && grep -q "Usage limits: *1" <<<"$1" && grep -q "Dialogs closed: *1" <<<"$1" && grep -q "Access questions: *1" <<<"$1" && grep -q "Unknown dialogs: *5" <<<"$1" && grep -q "Dialogs waiting: *1" <<<"$1"' _ "$O"
check "runs: groups unknown dialogs and masks secrets and paths in them" bash -c 'grep -Eq "2 Run deploy with token=\*\*\* now" <<<"$1" && grep -q "Authorization: \*\*\* \*\*\* to <path>" <<<"$1" && ! grep -Eq "SuperSecret|abc123|key\.txt|two words|dXNlcjpwYXNz" <<<"$1"' _ "$O"
check "runs: reviewer errors from status lines only" bash -c 'grep -q "Reviewer errors: *4" <<<"$1" && grep -q "codex (ChatGPT): failed (exit 124)" <<<"$1" && grep -q "claude (Claude Code review): failed (exit 1)" <<<"$1" && grep -q "review: not started" <<<"$1" && grep -q "agy: skipped" <<<"$1"' _ "$O"
check "runs: never prints reviewer output or secrets from review.log" bash -c '! grep -Eq "PRIVATE-DIFF-LINE|sk-ant" <<<"$1"' _ "$O"
printf '2026-12-14 08:00:00 Watchdog started for run-b\n2026-12-14 08:01:00 Watchdog started for run-b\n2026-12-14 08:30:00 tmux session ended - watchdog exiting\n2026-12-14 09:00:00 Watchdog started for run-b\n' > "$S/run-b/watchdog.log"
check "runs: counts a watchdog started while another still ran" bash -c 'grep -q "Overlapping watchdog starts: 1 " <<<"$(bash "$1" "$2")"' _ "$AN" "$S"
printf '2026-12-14 08:00:00 Watchdog started for run-b\n2026-12-14 08:30:00 Stopped via pawl stop (0 leftover processes ended)\n2026-12-14 09:00:00 Watchdog started for run-b\n' > "$S/run-b/watchdog.log"
printf '2026-12-14 08:00:00 Watchdog started for run-b\n2026-12-14 08:10:00 Open prompt detected: Stopped via pawl stop or watchdog exiting\n2026-12-14 08:20:00 Watchdog started for run-b\n' > "$S/run-b/watchdog.log"
check "runs: dialog text that names a stop does not hide an overlap" bash -c 'grep -q "Overlapping watchdog starts: 1 " <<<"$(bash "$1" "$2")"' _ "$AN" "$S"
printf '2026-12-14 08:00:00 Watchdog started for run-b\n2026-12-14 08:30:00 Stopped via pawl stop (0 leftover processes ended)\n2026-12-14 09:00:00 Watchdog started for run-b\n' > "$S/run-b/watchdog.log"
check "runs: a start after pawl stop is no overlap" bash -c 'grep -q "Overlapping watchdog starts: 0 " <<<"$(bash "$1" "$2")"' _ "$AN" "$S"
mkdir -p "$S/run-c"; printf 'working\t2026-12-14 12:00:00\tx\n' > "$S/run-c/run-state"; echo aborted > "$S/run-c/hook-last"
check "runs: a run without watchdog.log counts 0, its hook timeout from hook-last" bash -c 'O="$(bash "$1" "$2" 2>&1)"; grep -Eq "^run-c +working .* 0 +0 +1 " <<<"$O" && ! grep -q "integer expression" <<<"$O"' _ "$AN" "$S"
check "runs: a missing state folder is an error" bash -c '! bash "$1" "$2/nope" 2>/dev/null' _ "$AN" "$TMP"
check "runs: reads ~/.pawl/state by default (AC_HOME)" bash -c '[ "$(AC_HOME="$(dirname "$2")" bash "$1" | grep -c "Summary of 4 run")" = 1 ]' _ "$AN" "$S"

echo "[review] independent review of pull requests (scripts/pr-review.sh, review workflow)"
PRR="$ROOT/scripts/pr-review.sh"; RV="$ROOT/.github/workflows/review.yml"
PRB="$TMP/prbin"; PRD="$TMP/prrepo"; mkdir -p "$PRB" "$PRD"
# stub codex: logged in; records the prompt; answers with $CODEX_VERDICT
cat > "$PRB/codex" <<'STUB'
#!/bin/bash
[ "$1" = login ] && exit "${STUB_LOGIN_RC:-0}"
out=""; while [ $# -gt 0 ]; do [ "$1" = -o ] && out="$2"; shift; done
cat > "$PRB_PROMPT"; printf 'src/app.sh:1 looks fine\nVERDICT: %s\n' "${CODEX_VERDICT:-OK}" > "$out"
STUB
chmod +x "$PRB/codex"
( cd "$PRD" && git init -q && echo base > app.sh && git add -A && git -c user.email=t@t -c user.name=t commit -qm base )
PRBASE="$(git -C "$PRD" rev-parse HEAD)"
( cd "$PRD" && echo 'echo changed-line' >> app.sh && printf 'REVIEWER="none"\nALLOW_REGEX="(^|/)\\.env$"\n' > .pawl.env && printf 'API_TOKEN=supersecret123\n' > .env && mkdir -p 'd"q' && printf 'quotedsecret987\n' > 'd"q/.env' \
  && printf '*.sh -diff\n' > .gitattributes && mkdir -p tests && echo 'assert true' > tests/app_test.sh && ln -s /dev/zero tests/zero_test.sh \
  && head -c 120000 /dev/zero | tr '\0' 'x' | fold -w 100 > zz.txt \
  && git add -A && git -c user.email=t@t -c user.name=t commit -qm change )
prr() { PATH="$PRB:$PATH" PRB_PROMPT="$TMP/prompt.txt" CODEX_VERDICT="$1" perl -e 'alarm 120; exec @ARGV' bash "$PRR" "$PRD" "$PRBASE" "$TMP/comment.md"; }
prr OK >/dev/null 2>&1; rc=$?
check "pr review: OK verdict exits 0 and the comment says so" bash -c '[ "$1" = 0 ] && head -n 1 "$2" | grep -q "^<!-- pawl-independent-review -->" && grep -q "no issues found" "$2" && grep -q "VERDICT: OK" "$2"' _ "$rc" "$TMP/comment.md"
check "pr review: a symlink in the PR (to /dev/zero) is not followed, the review finishes" [ "$rc" != 142 ]
check "pr review: the reviewer gets the diff, even if .gitattributes marks files as binary" grep -q 'changed-line' "$TMP/prompt.txt"
check "pr review: changed tests are named to the reviewer as protected changes" bash -c 'grep -q "PROTECTED CHANGES" "$1" && grep -q "tests/app_test.sh" "$1"' _ "$TMP/prompt.txt"
check "pr review: a diff cut at 100 KB is said, to the reviewer and in the comment" bash -c 'grep -q "The diff was cut at 100000" "$1" && grep -q "later changes were not reviewed" "$2"' _ "$TMP/prompt.txt" "$TMP/comment.md"
check "pr review: secret files stay filtered, even if the PR's .pawl.env allows them" bash -c '! grep -q supersecret123 "$1"' _ "$TMP/prompt.txt"
check "pr review: a secret file whose name git would quote is filtered too" bash -c '! grep -q quotedsecret987 "$1"' _ "$TMP/prompt.txt"
STUB_LOGIN_RC=1 CODEX_API_KEY=test-key prr OK >/dev/null 2>&1; rc=$?
check "pr review: CODEX_API_KEY is enough, no stored codex login needed (CI)" bash -c '[ "$1" = 0 ] && grep -q "no issues found" "$2"' _ "$rc" "$TMP/comment.md"
STUB_LOGIN_RC=1 prr OK >/dev/null 2>&1; rc=$?
check "pr review: without a key or a login the reviewer is skipped, never a pass" bash -c '[ "$1" = 3 ]' _ "$rc"
prr ISSUES >/dev/null 2>&1; rc=$?
check "pr review: ISSUES verdict exits 2" bash -c '[ "$1" = 2 ] && grep -q "issues reported" "$2"' _ "$rc" "$TMP/comment.md"
PRD2="$TMP/prrepo2"; mkdir -p "$PRD2"
( cd "$PRD2" && git init -q && echo base > app.sh && git add -A && git -c user.email=t@t -c user.name=t commit -qm base && printf 'X=1\n' > .env && git add -A && git -c user.email=t@t -c user.name=t commit -qm env )
PATH="$PRB:$PATH" PRB_PROMPT="$TMP/prompt2.txt" bash "$PRR" "$PRD2" "$(git -C "$PRD2" rev-parse HEAD~1)" "$TMP/comment2.md" >/dev/null 2>&1
check "pr review: a PR with only filtered files says nothing was reviewed, not 'no issues found'" bash -c 'grep -q "nothing reviewed" "$1" && ! grep -q "no issues found" "$1"' _ "$TMP/comment2.md"
PRD3="$TMP/prrepo3"; mkdir -p "$PRD3"
( cd "$PRD3" && git init -q && printf '.env\n' > .gitignore && echo base > app.sh && git add -A && git -c user.email=t@t -c user.name=t commit -qm base \
  && printf 'ignoredsecret555\n' > .env && printf 'x\n' > "$(printf '.env\n.env.example')" && echo more >> app.sh )
PATH="$PRB:$PATH" PRB_PROMPT="$TMP/prompt3.txt" bash "$PRR" "$PRD3" "$(git -C "$PRD3" rev-parse HEAD)" "$TMP/comment3.md" >/dev/null 2>&1
check "pr review: an untracked name with a newline cannot smuggle in a forbidden file" bash -c 'grep -q "more" "$1" && ! grep -q ignoredsecret555 "$1"' _ "$TMP/prompt3.txt"
REVIEWER=none bash "$PRR" "$PRD3" "$(git -C "$PRD3" rev-parse HEAD)" "$TMP/comment4.md" >/dev/null 2>&1
check "pr review: with no reviewer the comment says nothing was reviewed" bash -c 'grep -q "nothing reviewed" "$1" && ! grep -q "no issues found" "$1"' _ "$TMP/comment4.md"
PRD4="$TMP/linkrepo"; mkdir -p "$PRD4/sd"
( cd "$PRD4" && git init -q && echo a > cfg.toml && git add -A && git -c user.email=t@t -c user.name=t commit -qm base && git rev-parse HEAD > sd/base-sha && ln -s cfg.toml .ruff.toml )
lid1="$(cd "$PRD4" && echo c > cfg.toml && . "$ROOT/lib.sh" && ac_protected_scan "$PRD4/sd" | grep ruff)"
lid2="$(cd "$PRD4" && echo d > cfg.toml && . "$ROOT/lib.sh" && ac_protected_scan "$PRD4/sd" | grep ruff)"
check "protected scan: a protected symlink's id changes when the file behind it changes" bash -c '[ -n "$1" ] && [ -n "$2" ] && [ "$1" != "$2" ]' _ "$lid1" "$lid2"
PRD5="$TMP/delrepo"; mkdir -p "$PRD5/sd"
( cd "$PRD5" && git init -q && mkdir tests && echo "assert 1" > tests/a_test.sh && git add -A && git -c user.email=t@t -c user.name=t commit -qm base && git rev-parse HEAD > sd/base-sha \
  && git rm -q tests/a_test.sh && git -c user.email=t@t -c user.name=t commit -qm del && mkdir -p tests && ln -s ../sd/base-sha tests/a_test.sh )
check "protected scan: a deleted test stays a blocking deletion, even with a symlink left at its path" bash -c 'cd "$1" && . "$2/lib.sh" && ac_protected_scan "$1/sd" | grep -q "^block	deleted-test	tests/a_test.sh"' _ "$PRD5" "$ROOT"
PRD6="$TMP/dangrepo"; mkdir -p "$PRD6/sd"
( cd "$PRD6" && git init -q && mkdir tests && echo "assert 1" > tests/b_test.sh && git add -A && git -c user.email=t@t -c user.name=t commit -qm base && git rev-parse HEAD > sd/base-sha \
  && rm tests/b_test.sh && ln -s nowhere tests/b_test.sh && git add -A && git -c user.email=t@t -c user.name=t commit -qm link )
check "protected scan: a test replaced by a dangling symlink is a blocking deletion" bash -c 'cd "$1" && . "$2/lib.sh" && ac_protected_scan "$1/sd" | grep -q "^block	deleted-test	tests/b_test.sh"' _ "$PRD6" "$ROOT"
printf '#!/bin/bash\n[ "$1" = login ] && exit 0\nexit 1\n' > "$PRB/codex"
prr OK >/dev/null 2>&1; rc=$?
check "pr review: a failing reviewer is 'no usable review', never a pass" bash -c '[ "$1" = 3 ] && grep -q "no usable review" "$2"' _ "$rc" "$TMP/comment.md"
check "review workflow: never runs for pull requests from forks" grep -q 'github.event.pull_request.head.repo.full_name == github.repository' "$RV"
check "review workflow: pull_request_target, so the base branch's workflow runs with the key" bash -c 'grep -q "^  pull_request_target:" "$1" && ! grep -q "^  pull_request:" "$1"' _ "$RV"
check "review workflow: the key only as CODEX_API_KEY for the review and for the leak check, no codex login" bash -c '[ "$(grep -c "CODEX_API_KEY: \${{ secrets.OPENAI_API_KEY }}" "$1")" = 1 ] && [ "$(grep -c "OPENAI_API_KEY: \${{ secrets.OPENAI_API_KEY }}" "$1")" = 1 ] && [ "$(grep -c "secrets.OPENAI_API_KEY" "$1")" = 3 ] && ! grep -q "codex login" "$1"' _ "$RV"
check "review workflow: the leak check also looks for the key in base64 and hex" bash -c 'grep -q "grep -qF -- \"\$OPENAI_API_KEY\"" "$1" && grep -q "base64" "$1" && grep -q "od -An -tx1" "$1"' _ "$RV"
check "review: codex keeps *KEY* variables out of the commands it runs" grep -q 'shell_environment_policy.ignore_default_excludes=false' "$ROOT/review.sh"
check "review workflow: exit 0 is not announced as a clean review" bash -c '! grep -q "No issues found" "$1"' _ "$RV"
check "review workflow: runs the scripts from the base branch, nothing from the pull request" bash -c 'grep -q "bash base/scripts/pr-review.sh pr " "$1" && ! grep -Eq "(bash|sh|source|\.) pr/" "$1"' _ "$RV"
check "review workflow: a leaked key fails the job, and codex is pinned" bash -c 'grep -q "\[ \"\$leaked\" = 0 \] || exit 1" "$1" && grep -Eq "@openai/codex@[0-9]+\.[0-9]+\.[0-9]+" "$1"' _ "$RV"
check "review workflow: does not rename or replace a required check" bash -c '! grep -Eq "name: (ShellCheck|Smoke tests|Dashboard build is up to date|Conventional Commits title)" "$1"' _ "$RV"

echo
echo "Result: $PASS ok, $FAILN failed"
[ "$FAILN" -eq 0 ]
