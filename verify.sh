#!/bin/bash
# verify.sh [repo] [session]
# Harte Prüfung eines Repos. Exit 0 = grün, 1 = rot, 2 = kein Git-Repo.
# Erkennt den Typ (Python/uv, Node, Rust) oder nutzt VERIFY_CMD aus .auto-claude.env bzw.
# ~/.auto-claude/repos/<ordner>.env. Log: ~/.auto-claude/state/<session>/last-verify.log
set -uo pipefail
. "$(dirname "$0")/lib.sh"

REPO="${1:-$PWD}"
SESSION="${2:-${AC_SESSION:-manual}}"
cd "$REPO" 2>/dev/null || { echo "Ordner nicht gefunden: $REPO"; exit 2; }
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || { echo "Kein Git-Repo: $REPO"; exit 2; }
ac_load_config
ac_load_repo_env "$REPO"

SDIR="$AC_STATE_ROOT/$SESSION"
mkdir -p "$SDIR"
LOG="$SDIR/last-verify.log"
: > "$LOG"

FAIL=0
FAILED_STEPS=""
log() { printf '%s\n' "$*" | tee -a "$LOG"; }

# step <name> <befehl...>: führt aus, loggt, sammelt Fehler (bricht NICHT ab, damit alle Fehler sichtbar sind)
step() {
  local name="$1" out rc
  shift
  log "== $name: $*"
  out="$("$@" 2>&1)"; rc=$?
  printf '%s\n' "$out" >> "$LOG"
  if [ "$rc" -eq 0 ]; then
    log "OK  $name"
  else
    log "FEHLER $name (exit $rc)"
    printf '%s\n' "$out" | tail -n 25
    FAIL=1
    FAILED_STEPS="$FAILED_STEPS $name"
  fi
}

log "verify $(ac_now) in $REPO"

# ---- 1) Verbotene Dateien in Änderungen (Arbeitsbaum, Index, unpushed Commits) --------------------
changed_files() {
  git -c core.quotepath=off diff --name-only --diff-filter=d HEAD 2>/dev/null
  git -c core.quotepath=off diff --cached --name-only --diff-filter=d 2>/dev/null
  git -c core.quotepath=off ls-files --others --exclude-standard 2>/dev/null
  if git rev-parse --abbrev-ref '@{upstream}' >/dev/null 2>&1; then
    git -c core.quotepath=off diff --name-only --diff-filter=d '@{upstream}..HEAD' 2>/dev/null
  fi
}
FORBIDDEN_RE='(^|/)(eingang|testdaten|ausgabe)/|\.(xlsx|xls|csv)$|(^|/)\.env(\.[^/]*)?$'
if [ -n "$FORBIDDEN_REGEX" ]; then FORBIDDEN_RE="$FORBIDDEN_REGEX"; fi
ALLOW_RE='^tests/fixtures/golden/|(^|/)\.env\.(example|sample|template)$'
if [ -n "$ALLOW_REGEX" ]; then ALLOW_RE="$ALLOW_RE|$ALLOW_REGEX"; fi
BAD="$(changed_files | sort -u | grep -Ei "$FORBIDDEN_RE" | grep -Eiv "$ALLOW_RE" || true)"
if [ -n "$BAD" ]; then
  log "FEHLER verbotene-dateien: folgende Dateien dürfen nicht im Repo-Stand/Commit liegen (nur Namen, keine Inhalte):"
  printf '%s\n' "$BAD" | head -n 20 | tee -a "$LOG"
  FAIL=1
  FAILED_STEPS="$FAILED_STEPS verbotene-dateien"
else
  log "OK  verbotene-dateien"
fi

# ---- 2) Fachliche Prüfungen -----------------------------------------------------------------------
DETECTED=0
if [ -n "$VERIFY_CMD" ]; then
  DETECTED=1
  step custom bash -c "$VERIFY_CMD"
else
  if [ -f pyproject.toml ] && command -v uv >/dev/null 2>&1; then
    DETECTED=1
    if grep -q 'ruff' pyproject.toml 2>/dev/null || [ -f ruff.toml ] || [ -f .ruff.toml ]; then
      step ruff-check uv run ruff check .
      step ruff-format uv run ruff format --check .
    fi
    if grep -Eq '^\[tool\.mypy\]' pyproject.toml 2>/dev/null || [ -f mypy.ini ]; then
      if grep -Eq '^files[[:space:]]*=' pyproject.toml 2>/dev/null; then
        step mypy uv run mypy
      else
        step mypy uv run mypy .
      fi
    fi
    if grep -q 'pytest' pyproject.toml 2>/dev/null || [ -d tests ]; then
      step pytest uv run pytest
    fi
  fi
  if [ -f package.json ] && grep -q '"test"' package.json 2>/dev/null && ! grep -q 'no test specified' package.json 2>/dev/null; then
    DETECTED=1
    step npm-test env CI=1 npm test --silent
  fi
  if [ -f Cargo.toml ] && command -v cargo >/dev/null 2>&1; then
    DETECTED=1
    step cargo-test cargo test
  fi
fi
[ "$DETECTED" -eq 1 ] || log "Hinweis: keine fachlichen Checks erkannt (nur Dateiprüfung). VERIFY_CMD in .auto-claude.env setzbar."

# ---- 3) Optional: Push + CI (nur wenn alles grün) -------------------------------------------------
if [ "$FAIL" -eq 0 ] && [ "$AUTO_PUSH" = "1" ]; then
  BRANCH="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo HEAD)"
  case "$BRANCH" in
    main|master|HEAD)
      log "Hinweis: AUTO_PUSH übersprungen (Branch '$BRANCH' - nie automatisch auf main/master/detached pushen)." ;;
    *)
      PUSH_NEEDED=0
      if git rev-parse --abbrev-ref '@{upstream}' >/dev/null 2>&1; then
        [ "$(git rev-list --count '@{upstream}..HEAD' 2>/dev/null || echo 0)" -gt 0 ] && PUSH_NEEDED=1
        PUSH_CMD=(git push)
      elif git remote get-url origin >/dev/null 2>&1; then
        PUSH_NEEDED=1
        PUSH_CMD=(git push -u origin HEAD)
      fi
      if [ "$PUSH_NEEDED" -eq 1 ]; then
        step push "${PUSH_CMD[@]}"
        if [ "$FAIL" -eq 0 ] && command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1 && [ -d .github/workflows ]; then
          sleep 10
          RUN_ID="$(gh run list --commit "$(git rev-parse HEAD)" --limit 1 --json databaseId --jq '.[0].databaseId' 2>/dev/null || true)"
          if [ -n "$RUN_ID" ] && [ "$RUN_ID" != "null" ]; then
            step ci gh run watch "$RUN_ID" --exit-status
          else
            log "Hinweis: kein CI-Lauf für diesen Commit gefunden."
          fi
        fi
      else
        log "Hinweis: nichts zu pushen."
      fi ;;
  esac
fi

if [ "$FAIL" -eq 0 ]; then
  log "ERGEBNIS: GRÜN"
  exit 0
fi
log "ERGEBNIS: ROT (${FAILED_STEPS# })"
exit 1
