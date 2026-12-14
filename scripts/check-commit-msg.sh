#!/bin/bash
# scripts/check-commit-msg.sh - checks a commit message or pull request title against Conventional Commits.
#   check-commit-msg.sh <file>          the commit-msg hook (lefthook passes the message file)
#   check-commit-msg.sh --title <text>  a pull request title (CI); squash merges make it the commit on main
# Format: <type>[(scope)][!]: <subject>, at most 72 characters, e.g. "fix(watchdog): notice the trust dialog".
# No AI tool attribution anywhere in the message (Co-Authored-By: Claude, session links, "Generated with ..."):
# the repository is public and commits are the author's own.
set -uo pipefail

TYPES="feat|fix|perf|refactor|docs|test|build|ci|chore|style|revert"
# Lines an AI coding tool adds by itself (case-insensitive, extended regex)
ATTRIBUTION='^co-authored-by:.*(claude|anthropic)|^claude-session:|claude\.ai/code|^[^[:alnum:]]*generated (with|by) \[?claude|^[^[:alnum:]]*requested by .*project thread'

if [ "${1:-}" = "--title" ]; then
  [ $# -eq 2 ] || { echo "Usage: $0 --title <text>" >&2; exit 2; }
  line="$2"; what="Pull request title"; text="$2"
elif [ $# -eq 1 ] && [ -f "$1" ]; then
  # Without git's "#" lines and the diff below the scissors line of "git commit -v"
  text="$(sed '/^# -\{24\} >8 -\{24\}$/,$d' "$1" | grep -v '^#')"
  # First line that is not empty
  line="$(sed -n '/[^[:space:]]/{p;q;}' <<<"$text")"
  what="Commit message"
  # Commits git or an interactive rebase writes itself; they never reach main with squash merges.
  case "$line" in "Merge "*|"Revert \""*|"fixup! "*|"squash! "*|"amend! "*) exit 0 ;; esac
else
  echo "Usage: $0 <commit-message-file> | --title <text>" >&2; exit 2
fi

fail() {
  echo "$what does not follow Conventional Commits: $1" >&2
  echo "  got:      ${line:-<empty>}" >&2
  echo "  expected: <type>[(scope)][!]: <subject>   e.g. \"feat(ui): answer dialogs from the dashboard\"" >&2
  echo "  types:    ${TYPES//|/, }" >&2
  exit 1
}

hit="$(grep -i -E -m1 "$ATTRIBUTION" <<<"$text")"
if [ -n "$hit" ]; then
  echo "$what contains an AI tool attribution line; remove it:" >&2
  echo "  $hit" >&2
  echo "  (no Co-Authored-By: Claude, Claude-Session, claude.ai links or \"Generated with Claude Code\")" >&2
  exit 1
fi

[ -n "$line" ] || fail "it is empty"
grep -Eq "^($TYPES)(\([a-z0-9._/-]+\))?!?: [^ ]" <<<"$line" \
  || fail "it must start with a type, e.g. \"fix: \" or \"docs(readme): \""
[ "${#line}" -le 72 ] || fail "the first line has ${#line} characters, at most 72"
case "$line" in *.) fail "no full stop at the end of the first line" ;; esac
exit 0
