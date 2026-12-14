# shellcheck shell=bash
# cli/housekeeping.sh - pawl clean (old run state) and the update notice (pawl update-check).
# Sourced by pawl (after lib.sh and the helpers die/onoff/need); defines functions only.

# update_notice: one line when the last check found a newer release (nothing otherwise)
update_notice() {
  local v
  v="$(ac_update_available)"
  [ -n "$v" ] || return 0
  echo "Update available: pawl $v (you have $AC_VERSION). Update with: $(update_command)"
}

# update_command: how to update this copy (depends on how it was installed)
update_command() {
  case "$(ac_install_kind)" in
    homebrew) echo "brew upgrade pawl" ;;
    git) echo "git -C $(printf '%q' "$HERE") pull && $(printf '%q' "$HERE")/install.sh" ;;
    *) echo "download it from https://github.com/$AC_GITHUB_REPO/releases/latest, unpack it and run install.sh" ;;
  esac
}

cmd_update_check() {
  local force="" quiet=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --force) force=--force; shift ;;
      --quiet) quiet=1; shift ;;
      -h|--help) help_for update-check; return 0 ;;
      *) die "unknown option: $1 (see: pawl help update-check)" ;;
    esac
  done
  if [ "$UPDATE_CHECK" != "1" ]; then
    rm -f "$AC_UPDATE_FILE"
    [ "$quiet" -eq 1 ] || echo "The update check is off (UPDATE_CHECK=0)."
    return 0
  fi
  ac_update_refresh $force
  [ "$quiet" -eq 0 ] || return 0
  local latest
  latest="$(ac_update_latest)"
  if [ -n "$(ac_update_available)" ]; then update_notice
  elif [ -n "$latest" ]; then echo "pawl $AC_VERSION is up to date (newest release: $latest)."
  else echo "Could not reach GitHub to look for a newer release."; fi
}

# pawl clean [--older-than 30d] [--dry-run]: removes the state of runs that ended long ago
cmd_clean() {
  local days=30 dry=0 d s keep n=0 kb=0 size
  while [ $# -gt 0 ]; do
    case "$1" in
      --older-than)
        [ $# -ge 2 ] || die "--older-than requires a value such as 30d"
        days="${2%d}"; shift 2 ;;
      --older-than=*) days="${1#--older-than=}"; days="${days%d}"; shift ;;
      --dry-run|-n) dry=1; shift ;;
      -h|--help) help_for clean; return 0 ;;
      *) die "unknown option: $1 (see: pawl help clean)" ;;
    esac
  done
  case "$days" in ''|*[!0-9]*) die "--older-than: give days, e.g. 30d" ;; esac
  [ -d "$AC_STATE_ROOT" ] || { echo "Nothing to clean ($AC_STATE_ROOT does not exist)."; return 0; }
  for d in "$AC_STATE_ROOT"/*/; do
    d="${d%/}"; s="$(basename "$d")"
    case "$s" in pawl-*|ac-*) ;; *) continue ;; esac
    # never a run that is still going
    if tmux has-session -t "=$s" 2>/dev/null; then continue; fi
    # kept while anything in it changed within the last N days
    keep="$(find "$d" -type f -mtime -"$days" 2>/dev/null | head -n 1)"
    [ -z "$keep" ] || continue
    size="$(du -sk "$d" 2>/dev/null | cut -f1)"
    n=$((n + 1)); kb=$((kb + ${size:-0}))
    if [ "$dry" -eq 1 ]; then echo "would remove $s ($(cat "$d/repo" 2>/dev/null || echo 'repo unknown'), ${size:-0} KB)"
    else rm -rf -- "$d"; echo "removed $s"; fi
  done
  if [ "$n" -eq 0 ]; then echo "Nothing to clean: no ended run is older than $days days."
  elif [ "$dry" -eq 1 ]; then echo "$n run(s), $kb KB. Run without --dry-run to remove them."
  else echo "Removed $n ended run(s), $kb KB."; fi
}
