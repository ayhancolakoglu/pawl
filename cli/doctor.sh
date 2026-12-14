# shellcheck shell=bash
# cli/doctor.sh - pawl doctor: check the requirements.
# Sourced by pawl (after lib.sh and the helpers die/onoff/need); defines functions only.

cmd_doctor() {
  local t
  for t in tmux claude git gh uv agy codex perl curl; do
    if command -v "$t" >/dev/null 2>&1; then echo "OK       $t"; else echo "missing  $t"; fi
  done
  if command -v claude >/dev/null 2>&1; then
    local cv; cv="$(ac_claude_version)"
    if [ -z "$cv" ]; then echo "warning  could not read the Claude Code version (pawl needs $AC_CLAUDE_MIN_VERSION or newer)"
    elif ac_version_ge "$cv" "$AC_CLAUDE_MIN_VERSION"; then echo "OK       Claude Code $cv (needs $AC_CLAUDE_MIN_VERSION or newer for /goal)"
    else echo "too old  Claude Code $cv: pawl needs $AC_CLAUDE_MIN_VERSION or newer (/goal). Update with: claude update"; fi
  fi
  if command -v shasum >/dev/null 2>&1; then echo "OK       shasum"
  elif command -v sha1sum >/dev/null 2>&1; then echo "OK       sha1sum (instead of shasum)"
  else echo "missing  shasum/sha1sum"; fi
  if command -v caffeinate >/dev/null 2>&1; then echo "OK       caffeinate"
  elif command -v systemd-inhibit >/dev/null 2>&1; then echo "OK       systemd-inhibit (instead of caffeinate)"
  else echo "optional caffeinate/systemd-inhibit missing (the machine may sleep during a run)"; fi
  if command -v node >/dev/null 2>&1 && [ "$(node -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo 0)" -ge 20 ] 2>/dev/null; then
    echo "OK       node $(node --version) (for pawl ui)"
  else echo "optional node 20+ missing (only needed for pawl ui)"; fi
  if command -v osascript >/dev/null 2>&1; then echo "OK       osascript (desktop notifications)"
  elif command -v notify-send >/dev/null 2>&1; then
    if [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}${DBUS_SESSION_BUS_ADDRESS:-}" ]; then echo "OK       notify-send (desktop notifications)"
    else echo "optional notify-send found, but no desktop session here (e.g. over SSH): only ntfy will reach you"; fi
  else echo "optional no desktop notifications (macOS: osascript, Linux: $(ac_pkg_hint libnotify-bin)); ntfy still works"; fi
  if command -v codex >/dev/null 2>&1; then
    if codex login status >/dev/null 2>&1; then echo "OK       codex logged in"; else echo "missing  codex login (run 'codex login' once)"; fi
  fi
  if command -v gh >/dev/null 2>&1; then
    if gh auth status >/dev/null 2>&1; then echo "OK       gh logged in"; else echo "missing  gh login (only needed for AUTO_PUSH/CI)"; fi
  fi
  echo "OK       $(ac_version_line), installed via $(ac_install_kind) in $HERE"
  [ -f "$AC_HOME/config.env" ] && echo "OK       $AC_HOME/config.env" \
    || echo "missing  $AC_HOME/config.env (run install.sh; defaults are used until then)"
  local repo=""
  if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then repo="$(git rev-parse --show-toplevel)"; fi
  local cfg
  if cfg="$(ac_check_config "$repo" 2>&1)"; then
    if [ -z "$cfg" ]; then echo "OK       settings (pawl config --check)"
    else echo "warning  settings:"; printf '%s\n' "$cfg" | sed 's/^/           /'; fi
  else echo "error    settings:"; printf '%s\n' "$cfg" | sed 's/^/           /'; fi
  if [ "$UPDATE_CHECK" = "1" ]; then
    ac_update_refresh
    if [ -n "$(ac_update_available)" ]; then echo "update   $(update_notice)"
    else echo "OK       pawl $AC_VERSION$([ -n "$(ac_update_latest)" ] && echo " (newest release: $(ac_update_latest))")"; fi
  fi
  local est w
  est="$(ac_hook_estimate "$AC_STATE_ROOT/none")"
  w="$(ac_budget_warning "$AC_STATE_ROOT/none")"
  if [ -n "$w" ]; then echo "warning  $w"
  else echo "OK       Stop hook budget: about ${est%% *}s of HOOK_TIMEOUT=$(ac_int "$HOOK_TIMEOUT" 1800)s per stop (defaults)"; fi
}
