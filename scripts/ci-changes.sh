#!/bin/bash
# scripts/ci-changes.sh - CI: did this change touch anything the smoke tests exercise?
# Writes code=true|false to $GITHUB_OUTPUT (or prints it). Pushes (main) always count as code.
#   EVENT=pull_request BASE=<sha> HEAD=<sha> scripts/ci-changes.sh
#   scripts/ci-changes.sh --files <file>...     classify a list of paths (for tests)
set -uo pipefail

# Paths the smoke tests run or depend on: the scripts, cli/, tests, the dashboard, the workflows and
# the files install.sh copies. Docs, the changelog, VERSION and release-please files are not.
CODE_RE='^(pawl|auto-claude|[^/]+\.sh|cli/|tests/|tui/|scripts/|\.github/workflows/|hook-settings\.json\.tmpl|config\.env\.example|lefthook\.yml)'

classify() { if grep -Eq "$CODE_RE"; then echo true; else echo false; fi; }

if [ "${1:-}" = "--files" ]; then
  shift; printf '%s\n' "$@" | classify; exit 0
fi

code=true
if [ "${EVENT:-}" = "pull_request" ] && [ -n "${BASE:-}" ] && [ -n "${HEAD:-}" ]; then
  if files="$(git diff --name-only "$BASE...$HEAD" 2>/dev/null)"; then
    code="$(printf '%s\n' "$files" | classify)"
    echo "Changed files:"; printf '%s\n' "$files" | sed 's/^/  /'
  else
    echo "Could not compare $BASE...$HEAD; running everything."
  fi
fi
echo "code=$code"
if [ -n "${GITHUB_OUTPUT:-}" ]; then echo "code=$code" >> "$GITHUB_OUTPUT"; fi
