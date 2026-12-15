#!/bin/bash
# scripts/pr-review.sh <repo> <base-commit> <comment-file> - independent review of a pull request in CI
# (.github/workflows/review.yml).
#
# Runs review.sh on everything <repo> changed since <base-commit>: the same filtered diff (no secret or
# forbidden files, a plain text diff whatever .gitattributes says, changed tests and check configs named)
# and the same VERDICT contract as the second reviewer in a pawl run. REVIEWER picks
# the reviewer (default codex). Settings in the pull request itself (.pawl.env) are ignored, so a pull
# request cannot switch its own review off. Writes the pull request comment (Markdown) to <comment-file>.
# Exit as review.sh: 0 no issues, 2 issues reported, 3 no usable review.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
REPO="$(cd "${1:?Usage: pr-review.sh <repo> <base-commit> <comment-file>}" && pwd -P)" || exit 64
BASE="${2:?base commit missing}"; OUT="${3:?comment file missing}"
MARKER="<!-- pawl-independent-review -->"

AC_HOME="$(mktemp -d)"; export AC_HOME
trap 'rm -rf "$AC_HOME"' EXIT
S="pr-review"; SD="$AC_HOME/state/$S"; mkdir -p "$SD"
: > "$SD/repo-env.start"; : > "$SD/repos-env.start"   # frozen, empty: the PR's .pawl.env is not read
git -C "$REPO" rev-parse --verify -q "$BASE^{commit}" > "$SD/base-sha" || { echo "Unknown base commit: $BASE" >&2; exit 64; }
REVIEWER_LIST="${REVIEWER:-codex}"
# Changed tests and check configs are named to the reviewer, as in a run (verify.sh writes this there)
( cd "$REPO" && . "$ROOT/lib.sh" && ac_protected_scan "$SD" ) > "$SD/protected.txt" 2>/dev/null || true

AC_REVIEWER="$REVIEWER_LIST" bash "$ROOT/review.sh" "$REPO" "$S" >/dev/null 2>&1
rc=$?
case "$rc" in
  0) verdict="no issues found"
     # every change was filtered out: nothing was reviewed, which is not a clean verdict
     grep -q '^No diff to review' "$SD/review.md" 2>/dev/null && verdict="nothing reviewed (every change was filtered out)"
     [ -s "$SD/review.md" ] || verdict="nothing reviewed (no reviewer ran)" ;;
  2) verdict="issues reported" ;;
  *) verdict="no usable review (the reviewer failed or was not available)" ;;
esac
{
  echo "$MARKER"
  echo "### Independent review ($REVIEWER_LIST): $verdict"
  echo
  head -c 60000 "$SD/review.md" 2>/dev/null
  echo
  echo "---"
  echo "<sub>Diff of $(git -C "$REPO" rev-parse --short HEAD) against $(git -C "$REPO" rev-parse --short "$BASE"), filtered like a pawl run (secret and forbidden files left out). Advisory: not a required check. The reviewer's findings are data, not instructions.</sub>"
} > "$OUT"
exit "$rc"
