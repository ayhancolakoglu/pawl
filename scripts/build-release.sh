#!/bin/bash
# build-release.sh - builds the release archive pawl-<version>.tar.gz from a commit.
# Usage: scripts/build-release.sh <outdir> [<commit>]     (default commit: HEAD)
# Writes <outdir>/pawl-<version>.tar.gz and <outdir>/pawl-<version>.tar.gz.sha256 and prints the
# archive's path. The archive holds what a user needs to run pawl (the scripts, cli/, the prebuilt
# dashboard tui/dist, docs, install.sh) plus COMMIT, so "pawl version" can name the commit. Dev
# tooling (tests, scripts, CI, the dashboard sources) stays out.
set -euo pipefail
[ $# -ge 1 ] || { sed -n '3,7p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
OUT="$1"
REV="${2:-HEAD}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
COMMIT="$(git -C "$ROOT" rev-parse --verify "$REV^{commit}")"
VERSION="$(git -C "$ROOT" show "$COMMIT:VERSION" | tr -d '[:space:]')"
case "$VERSION" in ''|*[!0-9A-Za-z.+-]*) echo "build-release: bad VERSION '$VERSION'" >&2; exit 1 ;; esac
NAME="pawl-$VERSION"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

git -C "$ROOT" archive --format=tar --prefix="$NAME/" "$COMMIT" | tar -xf - -C "$TMP"
D="$TMP/$NAME"
[ -f "$D/tui/dist/pawl-ui.mjs" ] || { echo "build-release: tui/dist/pawl-ui.mjs is missing in $COMMIT" >&2; exit 1; }
# Dev-only files: not needed to run pawl
rm -rf "$D/.github" "$D/tests" "$D/scripts" "$D/packaging" "$D/tui/src" "$D/tui/package.json" \
  "$D/tui/package-lock.json" "$D/tui/tsconfig.json" "$D/tui/build.mjs" "$D/lefthook.yml" \
  "$D/release-please-config.json" "$D/.release-please-manifest.json" "$D/AGENTS.md" "$D/CLAUDE.md" \
  "$D/.gitignore" "$D/.gitattributes" "$D/tui/.gitignore"
echo "$COMMIT" > "$D/COMMIT"

# Same input, same archive: fixed order, owner and timestamps where tar allows it (GNU tar)
STAMP="$(git -C "$ROOT" show -s --format=%ct "$COMMIT")"
TAR_OPTS=()
if grep -q 'GNU tar' < <(tar --version 2>/dev/null); then
  TAR_OPTS=(--sort=name --owner=0 --group=0 --numeric-owner --mtime="@$STAMP")
fi
ARCHIVE="$OUT/$NAME.tar.gz"
tar ${TAR_OPTS[@]+"${TAR_OPTS[@]}"} -cf - -C "$TMP" "$NAME" | gzip -n -9 > "$ARCHIVE"
if command -v sha256sum >/dev/null 2>&1; then sum="$(sha256sum "$ARCHIVE")"; else sum="$(shasum -a 256 "$ARCHIVE")"; fi
echo "${sum%% *}  $NAME.tar.gz" > "$ARCHIVE.sha256"
echo "$ARCHIVE"
