#!/bin/bash
# verify.sh [repo] [session] [--no-push|--push-only]
# Hard checks for a repo. Exit 0 = passed, 1 = failed, 2 = not a Git repo.
# --no-push: checks only, never push (used by stop-hook.sh, which pushes after the review).
# --push-only: skip the checks, only run the AUTO_PUSH step (push + CI).
# Detects the project type (Python/uv, Node, Rust) or uses VERIFY_CMD from .pawl.env or
# ~/.pawl/repos/<folder>.env. Log: ~/.pawl/state/<session>/last-verify.log
set -uo pipefail
. "$(dirname "$0")/lib.sh"

REPO="${1:-$PWD}"
SESSION="${2:-${AC_SESSION:-manual}}"
MODE="${3:-all}"
case "$MODE" in all|--no-push|--push-only) ;; *) echo "Unknown option: $MODE (allowed: --no-push|--push-only)"; exit 64 ;; esac
cd "$REPO" 2>/dev/null || { echo "Directory not found: $REPO"; exit 2; }
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || { echo "Not a Git repo: $REPO"; exit 2; }
ac_load_config
ac_load_repo_env "$REPO" "$SESSION"

SDIR="$AC_STATE_ROOT/$SESSION"
mkdir -p "$SDIR"
LOG="$SDIR/last-verify.log"
[ "$MODE" = "--push-only" ] && LOG="$SDIR/last-push.log"
: > "$LOG"

FAIL=0
FAILED_STEPS=""
log() { printf '%s\n' "$*" | tee -a "$LOG"; }

# step <name> <command...>: runs it, logs it, collects failures (does NOT abort, so every failure is visible)
step() {
  local name="$1" out rc
  shift
  log "== $name: $*"
  out="$("$@" 2>&1)"; rc=$?
  printf '%s\n' "$out" >> "$LOG"
  if [ "$rc" -eq 0 ]; then
    log "OK  $name"
  else
    log "FAIL $name (exit $rc)"
    printf '%s\n' "$out" | tail -n 25
    FAIL=1
    FAILED_STEPS="$FAILED_STEPS $name"
  fi
}

VERIFY_T0="$(date +%s)"
log "verify $(ac_now) in $REPO"
BASE="$(ac_session_base "$SDIR")"
RANGE="$(ac_session_log_range "$SDIR")"
[ -n "$BASE" ] && log "Session base: $(cat "$SDIR/base-sha")"

if [ "$MODE" != "--push-only" ]; then

# ---- 1) Forbidden files among the changes (working tree, index, unpushed commits) ------------------
changed_files() {
  git -c core.quotepath=off diff --name-only --diff-filter=d HEAD 2>/dev/null
  git -c core.quotepath=off diff --cached --name-only --diff-filter=d 2>/dev/null
  git -c core.quotepath=off ls-files --others --exclude-standard 2>/dev/null
  if git rev-parse --abbrev-ref '@{upstream}' >/dev/null 2>&1; then
    git -c core.quotepath=off diff --name-only --diff-filter=d '@{upstream}..HEAD' 2>/dev/null
  fi
  # Everything since the session base, including files added in a session commit and deleted later
  # (they would still be in the pushed history).
  if [ -n "$BASE" ]; then
    git -c core.quotepath=off diff --name-only --diff-filter=d "$BASE" 2>/dev/null
  fi
  if [ -n "$RANGE" ]; then
    git -c core.quotepath=off log --format= --name-only --diff-filter=A "$RANGE" 2>/dev/null
  fi
}
# Default: typical secret/credential files. Add project-specific rules via FORBIDDEN_REGEX.
FORBIDDEN_RE='(^|/)\.env(\.[^/]*)?$|\.(pem|key)$|(^|/)id_rsa[^/]*$|(^|/)credentials\.json$'
if [ -n "$FORBIDDEN_REGEX" ]; then FORBIDDEN_RE="$FORBIDDEN_RE|$FORBIDDEN_REGEX"; fi
ALLOW_RE='(^|/)\.env\.(example|sample|template)$'
if [ -n "$ALLOW_REGEX" ]; then ALLOW_RE="$ALLOW_RE|$ALLOW_REGEX"; fi
BAD="$(changed_files | sort -u | grep -Ei "$FORBIDDEN_RE" | grep -Eiv "$ALLOW_RE" || true)"
if [ -n "$BAD" ]; then
  log "FAIL forbidden-files: these files must not be in the repo state/commits (names only, no contents):"
  printf '%s\n' "$BAD" | head -n 20 | tee -a "$LOG"
  FAIL=1
  FAILED_STEPS="$FAILED_STEPS forbidden-files"
else
  log "OK  forbidden-files"
fi

# ---- 2) Protected files: tests and check configs Claude must not loosen (see lib.sh) ---------------
ac_protected_scan "$SDIR" > "$SDIR/protected.txt" 2>/dev/null || true
ac_protected_pending "$SDIR/protected.txt" "$SDIR/protected-allowed" > "$SDIR/protected-pending.tmp"
if [ -s "$SDIR/protected.txt" ]; then
  log "Protected files changed since the session start:"
  while IFS= read -r pline; do
    IFS='	' read -r pc pk pp _ <<<"$pline"
    if [ "$pc" = "block" ] && ! grep -Fxq "$pline" "$SDIR/protected-pending.tmp"; then
      log "  $pp: $(ac_protected_label "$pk") (allowed by you)"
    else
      log "  $pp: $(ac_protected_label "$pk")"
    fi
  done < "$SDIR/protected.txt"
fi
if [ -s "$SDIR/protected-pending.tmp" ] && [ "$PROTECTED_MODE" = "block" ]; then
  mv "$SDIR/protected-pending.tmp" "$SDIR/protected-blocked"
  log "FAIL protected-files: these changes can weaken the checks and need the user's approval:"
  while IFS='	' read -r _ pk pp _; do log "  $pp: $(ac_protected_label "$pk")"; done < "$SDIR/protected-blocked"
  log "Undo them if they are not needed (do not delete or skip tests, do not loosen lint/type/test settings)."
  log "If one is really needed, write down why in $SDIR/notes/assumptions.md and leave it: the user is notified and can allow it."
  FAIL=1
  FAILED_STEPS="$FAILED_STEPS protected-files"
else
  rm -f "$SDIR/protected-pending.tmp" "$SDIR/protected-blocked"
  log "OK  protected-files"
fi

# ---- 3) Project checks ----------------------------------------------------------------------------
# A check that ran at the session start keeps running: has <file> [grep -E pattern] looks at the file now
# AND at the session base, so removing ruff from pyproject.toml or the "test" script from package.json
# does not quietly drop that check.
has() { # <file> [pattern]
  local f="$1" pat="${2:-}"
  if [ -f "$f" ] && { [ -z "$pat" ] || grep -Eq -- "$pat" "$f" 2>/dev/null; }; then return 0; fi
  [ -n "$BASE" ] && git cat-file -e "$BASE:$f" 2>/dev/null || return 1
  [ -z "$pat" ] || grep -Eq -- "$pat" < <(git show "$BASE:$f" 2>/dev/null)
}
DETECTED=0
if [ -n "$VERIFY_CMD" ]; then
  DETECTED=1
  step custom bash -c "$VERIFY_CMD"
else
  if has pyproject.toml && command -v uv >/dev/null 2>&1; then
    DETECTED=1
    if has pyproject.toml 'ruff' || has ruff.toml || has .ruff.toml; then
      step ruff-check uv run ruff check .
      step ruff-format uv run ruff format --check .
    fi
    if has pyproject.toml '^\[tool\.mypy\]' || has mypy.ini; then
      if grep -Eq '^files[[:space:]]*=' pyproject.toml 2>/dev/null; then
        step mypy uv run mypy
      else
        step mypy uv run mypy .
      fi
    fi
    if has pyproject.toml 'pytest' || [ -d tests ] || { [ -n "$BASE" ] && git cat-file -e "$BASE:tests" 2>/dev/null; }; then
      step pytest uv run pytest
    fi
  fi
  if has package.json '"test"[[:space:]]*:' && ! { [ -f package.json ] && grep -q 'no test specified' package.json 2>/dev/null; }; then
    DETECTED=1
    step npm-test env CI=1 npm test --silent
  fi
  if has Cargo.toml && command -v cargo >/dev/null 2>&1; then
    DETECTED=1
    step cargo-test cargo test
  fi
fi
[ "$DETECTED" -eq 1 ] || log "Note: no project checks detected (file check only). You can set VERIFY_CMD in .pawl.env."
fi # end of checks (skipped with --push-only)

# ---- 4) Optional: push + CI (only if everything passed) -------------------------------------------
if [ "$FAIL" -eq 0 ] && [ "$AUTO_PUSH" = "1" ] && [ "$MODE" != "--no-push" ]; then
  BRANCH="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo HEAD)"
  case "$BRANCH" in
    main|master|HEAD)
      log "Note: AUTO_PUSH skipped (branch '$BRANCH' - never push automatically to main/master/detached HEAD)." ;;
    *)
      # Push to the branch of the same name on its remote, never to whatever the upstream points at:
      # a feature branch created from origin/main tracks origin/main, and a plain "git push" could
      # update main (push.default=upstream) or fail (simple).
      PUSH_NEEDED=0
      REMOTE="$(git config "branch.$BRANCH.remote" 2>/dev/null || true)"
      case "$REMOTE" in ''|.) REMOTE=origin ;; esac
      if git remote get-url "$REMOTE" >/dev/null 2>&1; then
        if git rev-parse -q --verify "refs/remotes/$REMOTE/$BRANCH" >/dev/null 2>&1; then
          [ "$(git rev-list --count "refs/remotes/$REMOTE/$BRANCH..HEAD" 2>/dev/null || echo 0)" -gt 0 ] && PUSH_NEEDED=1
        else
          PUSH_NEEDED=1
        fi
        PUSH_CMD=(git push -u "$REMOTE" "HEAD:refs/heads/$BRANCH")
      fi
      if [ "$PUSH_NEEDED" -eq 1 ]; then
        step push "${PUSH_CMD[@]}"
        if [ "$FAIL" -eq 0 ] && command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1 && [ -d .github/workflows ]; then
          sleep "$(ac_int "${AC_CI_SETTLE:-}" 10)"   # give GitHub a moment to register the run
          RUN_ID="$(gh run list --commit "$(git rev-parse HEAD)" --limit 1 --json databaseId --jq '.[0].databaseId' 2>/dev/null || true)"
          if [ -n "$RUN_ID" ] && [ "$RUN_ID" != "null" ]; then
            # CI_TIMEOUT, cut down to what the Stop hook has left. A run still going when the time is up
            # is "not confirmed", never a pass and never a failure Claude could fix.
            CI_SECS="$(ac_budget "$CI_TIMEOUT")"
            log "== ci: gh run watch $RUN_ID (up to ${CI_SECS}s)"
            if [ "$CI_SECS" -gt 0 ]; then
              CI_OUT="$(ac_run_timeout "$CI_SECS" gh run watch "$RUN_ID" --exit-status 2>&1)"; CI_RC=$?
            else
              CI_OUT="(no time left in the Stop hook)"; CI_RC=142
            fi
            printf '%s\n' "$CI_OUT" >> "$LOG"
            if [ "$CI_RC" -eq 0 ]; then
              log "OK  ci"
            elif [ "$CI_RC" -eq 142 ]; then
              log "NOTE ci: still running after ${CI_SECS}s, not confirmed (run $RUN_ID; raise CI_TIMEOUT to wait longer)"
            else
              log "FAIL ci (exit $CI_RC)"
              printf '%s\n' "$CI_OUT" | tail -n 25
              FAIL=1
              FAILED_STEPS="$FAILED_STEPS ci"
            fi
          else
            log "Note: no CI run found for this commit."
          fi
        fi
      else
        log "Note: nothing to push."
      fi ;;
  esac
fi

if [ "$MODE" != "--push-only" ]; then echo $(( $(date +%s) - VERIFY_T0 )) > "$SDIR/last-verify-seconds"; fi
if [ "$FAIL" -eq 0 ]; then
  log "RESULT: PASSED"
  exit 0
fi
log "RESULT: FAILED (${FAILED_STEPS# })"
exit 1
