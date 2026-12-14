#!/bin/bash
# scripts/changelog.sh - CHANGELOG.md helpers for the release workflow.
#   changelog.sh fold [file]               moves the hand-written notes under "## Unreleased" into the
#                                          release-please section right below it, as "### Highlights"
#   changelog.sh section <version> [file]  prints one version's section (the GitHub release notes)
# release-please writes the commit list ("### Features", "### Bug Fixes") from the commit messages;
# "## Unreleased" holds what users should read first and is written by hand in each pull request.
set -euo pipefail

cmd="${1:-}"
case "$cmd" in
  fold)
    f="${2:-CHANGELOG.md}"
    tmp="$(mktemp)"; trap 'rm -f "$tmp"' EXIT
    awk '
      { line[NR] = $0 }
      END {
        for (i = 1; i <= NR; i++) if (line[i] == "## Unreleased") { u = i; break }
        if (!u) { print "No \"## Unreleased\" heading" > "/dev/stderr"; exit 3 }
        for (v = u + 1; v <= NR; v++) if (line[v] ~ /^## /) break
        if (v > NR || line[v] !~ /^## \[[0-9]/) {
          print "No release-please section (\"## [x.y.z](...)\") right after \"## Unreleased\"" > "/dev/stderr"; exit 4
        }
        first = u + 1; last = v - 1
        while (first <= last && line[first] ~ /^[[:space:]]*$/) first++
        while (last >= first && line[last] ~ /^[[:space:]]*$/) last--
        for (i = 1; i <= u; i++) print line[i]
        print ""
        print line[v]
        if (first <= last) {
          print ""; print "### Highlights"; print ""
          for (i = first; i <= last; i++) print line[i]
        }
        for (i = v + 1; i <= NR; i++) print line[i]
      }' "$f" > "$tmp"
    cat "$tmp" > "$f"
    ;;
  section)
    ver="${2:?Usage: changelog.sh section <version> [file]}"; f="${3:-CHANGELOG.md}"
    awk -v ver="$ver" '
      /^## / { if (on) exit; h = $0; sub(/^## \[?/, "", h); if (index(h, ver) == 1 && substr(h, length(ver) + 1, 1) ~ /^($|[] (])/) { on = 1; next } }
      on { print }' "$f" | sed -e '/./,$!d'
    ;;
  *) echo "Usage: $0 fold [file] | section <version> [file]" >&2; exit 2 ;;
esac
