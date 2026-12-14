#!/bin/bash
# scripts/check-commit-msg.sh - checks a commit message or pull request title against Conventional Commits.
#   check-commit-msg.sh <file>          the commit-msg hook (lefthook passes the message file)
#   check-commit-msg.sh --title <text>  a pull request title (CI); squash merges make it the commit on main
# Format: <type>[(scope)][!]: <subject>, at most 72 characters, e.g. "fix(watchdog): notice the trust dialog".
set -uo pipefail

TYPES="feat|fix|perf|refactor|docs|test|build|ci|chore|style|revert"

if [ "${1:-}" = "--title" ]; then
  [ $# -eq 2 ] || { echo "Usage: $0 --title <text>" >&2; exit 2; }
  line="$2"; what="Pull request title"
elif [ $# -eq 1 ] && [ -f "$1" ]; then
  # First line that is not a comment (git adds "#" lines to the message file)
  line="$(grep -v '^#' "$1" | sed -n '/[^[:space:]]/{p;q;}')"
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

[ -n "$line" ] || fail "it is empty"
printf '%s\n' "$line" | grep -Eq "^($TYPES)(\([a-z0-9._/-]+\))?!?: [^ ]" \
  || fail "it must start with a type, e.g. \"fix: \" or \"docs(readme): \""
[ "${#line}" -le 72 ] || fail "the first line has ${#line} characters, at most 72"
case "$line" in *.) fail "no full stop at the end of the first line" ;; esac
exit 0
