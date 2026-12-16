#!/bin/bash
# scripts/analyze-runs.sh [state-dir] - summarise what real pawl runs went through, to feed real usage
# back into development (see docs/dogfooding.md).
#
# Reads every run folder in <state-dir> (default: ${AC_HOME:-~/.pawl}/state) and reports per run and in
# total: end state, stops and crashes, Stop hook timeouts, dialogs (closed automatically, access
# questions, and unknown ones the watchdog has no rule for), usage limits, and reviewer errors.
#
# It only reads the structured lines pawl writes itself (run-state, hook-last, the RESULT line of
# last-verify.log, last-review-result, watchdog.log events, the status lines of review.log). It never prints prompts, diffs,
# reviewer answers or full paths; dialog text from the screen is shortened and anything that looks like
# a token or password is masked.
set -uo pipefail

case "${1:-}" in
  -h|--help) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
esac
STATE="${1:-${AC_HOME:-$HOME/.pawl}/state}"
[ -d "$STATE" ] || { echo "No state folder: $STATE" >&2; exit 1; }

# Mask secrets in a line of screen text, then shorten it
redact() {
  perl -pe 's{(https?://)[^/\s:@]+:[^/\s@]+@}{$1***@}g;
            s{\b(Bearer\s+)\S+}{$1***}gi;
            s{\b(Basic\s+)[A-Za-z0-9+/]{4,}={0,2}}{$1***}gi;
            s{\b((?:api[_-]?key|token|secret|password|passwd|auth)[\w-]*["\x27]?\s*[=:]\s*)(?:"[^"]*"|\x27[^\x27]*\x27|\S+)}{$1***}gi;
            s{\b(sk|ghp|gho|ghs|github_pat|xox[bpas]|glpat|AKIA)[-_A-Za-z0-9]{8,}}{***}g;
            s{\b[A-Za-z0-9+/_-]{32,}={0,2}}{***}g;
            s{(?:~|\.{1,2})?(?:/[^\s/]+)+/?}{<path>}g;
            s{^(.{80}).+}{$1...}'
}
count() { [ -f "$2" ] || { echo 0; return; }; grep -Ec "$1" "$2" || true; }

TS='^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} '
TMPD="$(mktemp -d)"; trap 'rm -rf "$TMPD"' EXIT
: > "$TMPD/unknown"; : > "$TMPD/reviewers"; : > "$TMPD/ends"
RUNS=0; T_WAIT=0; T_STOP=0; T_CRASH=0; T_ABORT=0; T_UNKNOWN=0; T_ACCESS=0; T_DISMISS=0; T_LIMIT=0; T_CONT=0; T_REVERR=0; T_FIN=0; T_DUPWD=0

printf '%-28s %-10s %-8s %-7s %5s %5s %7s %7s %6s %6s %6s\n' RUN END VERIFY REVIEW STOPS CRASH TIMEOUT UNKNOWN ACCESS LIMIT REVERR
for d in "$STATE"/*/; do
  d="${d%/}"; [ -f "$d/watchdog.log" ] || [ -f "$d/run-state" ] || continue
  RUNS=$((RUNS + 1)); name="$(basename "$d")"; w="$d/watchdog.log"

  # End state: run-state (since 0.4), else the last watchdog event that says how the run ended
  end="$(cut -f1 "$d/run-state" 2>/dev/null)"
  if [ -z "$end" ]; then
    # (the watchdog logs "tmux session ended" after a stop or crash too, so those two win)
    # (only pawl's own event lines count, not the same words in dialog text)
    end="$(grep -Eo "${TS}(Stopped via|Claude crashed)" "$w" 2>/dev/null | tail -n 1 | sed -E "s/${TS}//")"
    [ -n "$end" ] || end="$(grep -Eo "${TS}(tmux session ended|Looks finished)" "$w" 2>/dev/null | tail -n 1 | sed -E "s/${TS}//")"
    case "$end" in
      "Stopped via") end=stopped ;; "Claude crashed") end=crashed ;;
      "tmux session ended") end=ended ;; "Looks finished") end=finished ;; *) end=unknown ;;
    esac
  fi
  echo "$end" >> "$TMPD/ends"
  verify="$(sed -n 's/^RESULT: \([A-Z]*\).*/\1/p' "$d/last-verify.log" 2>/dev/null | tail -n 1)"

  stops=$(count "${TS}Stopped via" "$w")
  crash=$(count "${TS}Claude crashed" "$w")
  abort=$(count "${TS}Stop hook aborted" "$w")
  if [ "$abort" -eq 0 ] && grep -q '^aborted' "$d/hook-last" 2>/dev/null; then abort=1; fi
  unknown=$(count "${TS}Open prompt detected:" "$w")
  waiting=$(count "${TS}Dialog on screen:" "$w")
  access=$(count "${TS}Access question on screen" "$w")
  dismiss=$(count "${TS}Dialog closed automatically" "$w")
  limit=$(count "${TS}Usage limit reached" "$w")
  cont=$(count "${TS}Continuation prompt sent" "$w")
  finished=$(count "${TS}Looks finished" "$w")
  # a watchdog that starts while the previous one has not logged its exit: two watch the same run
  dupwd=$(awk '/^[0-9-]+ [0-9:]+ Watchdog started for /{ if (up) n++; up=1 } /^[0-9-]+ [0-9:]+ [^:]* watchdog exiting$/ || /^[0-9-]+ [0-9:]+ Stopped via /{ up=0 } END{ print n+0 }' "$w" 2>/dev/null || echo 0)
  grep -E "${TS}Open prompt detected: " "$w" 2>/dev/null \
    | sed -E "s/${TS}Open prompt detected: //" | redact >> "$TMPD/unknown"
  # review.log also holds the reviewers' own stderr: only its status lines are read
  # (a reviewer is named bare or with its label, such as "codex (ChatGPT)" or "claude (Claude Code review)")
  rev="$(grep -Eo "${TS}([a-z][a-z0-9_-]*( \\([A-Za-z ]+\\))?: (failed \\(exit [0-9]+\\)|skipped|no VERDICT line)|review: not started)" "$d/review.log" 2>/dev/null \
         | sed -E "s/${TS}//")"
  reverr=0
  if [ -n "$rev" ]; then
    printf '%s\n' "$rev" >> "$TMPD/reviewers"
    reverr=$(grep -Ecv ': skipped$' <<<"$rev" || true)
  fi

  review="$(head -n 1 "$d/last-review-result" 2>/dev/null | tr -cd 'a-z')"
  printf '%-28s %-10s %-8s %-7s %5s %5s %7s %7s %6s %6s %6s\n' "$(cut -c1-28 <<<"$name")" "$end" "${verify:--}" "${review:--}" \
    "$stops" "$crash" "$abort" "$unknown" "$access" "$limit" "$reverr"
  T_STOP=$((T_STOP + stops)); T_CRASH=$((T_CRASH + crash)); T_ABORT=$((T_ABORT + abort))
  T_UNKNOWN=$((T_UNKNOWN + unknown)); T_ACCESS=$((T_ACCESS + access)); T_WAIT=$((T_WAIT + waiting)); T_DISMISS=$((T_DISMISS + dismiss))
  T_LIMIT=$((T_LIMIT + limit)); T_CONT=$((T_CONT + cont)); T_REVERR=$((T_REVERR + reverr))
  T_FIN=$((T_FIN + finished)); T_DUPWD=$((T_DUPWD + dupwd))
done

echo
echo "Summary of $RUNS run(s) in $(basename "$(dirname "$STATE")")/$(basename "$STATE")"
printf '  End states:          %s\n' "$(sort "$TMPD/ends" | uniq -c | awk '{printf "%s%s %s", (NR>1?", ":""), $2, $1}')"
echo "  Stopped by hand:     $T_STOP"
echo "  Crashes:             $T_CRASH"
echo "  Hook timeouts:       $T_ABORT (Stop hook aborted, result not counted)"
echo "  Usage limits:        $T_LIMIT"
echo "  Continuations sent:  $T_CONT"
echo "  'Looks finished':    $T_FIN notification(s)"
echo "  Overlapping watchdog starts: $T_DUPWD (started again before the previous one exited)"
echo "  Dialogs closed:      $T_DISMISS (known, AUTO_DISMISS)"
echo "  Access questions:    $T_ACCESS"
echo "  Dialogs waiting:     $T_WAIT (known dialogs left open, AUTO_DISMISS=0)"
echo "  Unknown dialogs:     $T_UNKNOWN (no rule in lib.sh; candidates for tests/screens/)"
if [ -s "$TMPD/unknown" ]; then sort "$TMPD/unknown" | uniq -c | sort -rn | head -n 10 | sed 's/^ */    /'; fi
echo "  Reviewer errors:     $T_REVERR (failed or no verdict; skipped ones listed too)"
if [ -s "$TMPD/reviewers" ]; then sort "$TMPD/reviewers" | uniq -c | sort -rn | sed 's/^ */    /'; fi
exit 0
