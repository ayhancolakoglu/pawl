#!/bin/bash
# tests/tooling.sh - tests for the development tools in scripts/ (commit message check, CHANGELOG
# helpers for the release workflow) and the single version source. Exit 0 = everything ok.
set -uo pipefail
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
check "pawl version prints VERSION" bash -c '[ "$(bash "$1" version)" = "pawl $2" ]' _ "$ROOT/pawl" "$V"
if command -v node >/dev/null 2>&1; then
  check "the dashboard prints VERSION" bash -c '[ "$(node "$1" --version)" = "$2" ]' _ "$ROOT/tui/dist/pawl-ui.mjs" "$V"
fi
check "no other file carries the version" bash -c '! grep -nE "\"version\": \"[0-9]|AC_VERSION=\"[0-9]|VERSION = .[0-9]" "$1/lib.sh" "$1/tui/package.json" "$1/tui/src/main.tsx"' _ "$ROOT"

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

echo
echo "Result: $PASS ok, $FAILN failed"
[ "$FAILN" -eq 0 ]
