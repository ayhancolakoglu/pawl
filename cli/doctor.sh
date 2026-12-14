# shellcheck shell=bash
# cli/doctor.sh - pawl doctor: check the requirements.
# Sourced by pawl (after lib.sh and the helpers die/onoff/need); defines functions only.

cmd_doctor() {
  local t
  for t in tmux claude git gh uv agy codex perl curl; do
    if command -v "$t" >/dev/null 2>&1; then echo "OK       $t"; else echo "missing  $t"; fi
  done
  if command -v shasum >/dev/null 2>&1; then echo "OK       shasum"
  elif command -v sha1sum >/dev/null 2>&1; then echo "OK       sha1sum (instead of shasum)"
  else echo "missing  shasum/sha1sum"; fi
  if command -v caffeinate >/dev/null 2>&1; then echo "OK       caffeinate"
  elif command -v systemd-inhibit >/dev/null 2>&1; then echo "OK       systemd-inhibit (instead of caffeinate)"
  else echo "optional caffeinate/systemd-inhibit missing (the machine may sleep during a run)"; fi
  if command -v node >/dev/null 2>&1 && [ "$(node -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo 0)" -ge 20 ] 2>/dev/null; then
    echo "OK       node $(node --version) (for pawl ui)"
  else echo "optional node 20+ missing (only needed for pawl ui)"; fi
  if command -v osascript >/dev/null 2>&1; then echo "OK       osascript"
  else echo "optional osascript missing (no desktop notifications; ntfy still works)"; fi
  if command -v codex >/dev/null 2>&1; then
    if codex login status >/dev/null 2>&1; then echo "OK       codex logged in"; else echo "missing  codex login (run 'codex login' once)"; fi
  fi
  if command -v gh >/dev/null 2>&1; then
    if gh auth status >/dev/null 2>&1; then echo "OK       gh logged in"; else echo "missing  gh login (only needed for AUTO_PUSH/CI)"; fi
  fi
  [ -f "$AC_HOME/hook-settings.json" ] && echo "OK       hook-settings.json" || echo "missing  hook-settings.json (run install.sh)"
  local est w
  est="$(ac_hook_estimate "$AC_STATE_ROOT/none")"
  w="$(ac_budget_warning "$AC_STATE_ROOT/none")"
  if [ -n "$w" ]; then echo "warning  $w"
  else echo "OK       Stop hook budget: about ${est%% *}s of HOOK_TIMEOUT=$(ac_int "$HOOK_TIMEOUT" 1800)s per stop (defaults)"; fi
}
