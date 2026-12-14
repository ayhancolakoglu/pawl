# shellcheck shell=bash
# cli/sessions.sh - Finding runs: tmux session names, the run of a name, its repo, its effective settings, processes.
# Sourced by pawl (after lib.sh and the helpers die/onoff/need); defines functions only.

session_of() { # name -> tmux session
  local n="$1"
  case "$n" in pawl-*|ac-*) echo "$n"; return ;; esac
  n="$(ac_sanitize_name "$n")"
  # a run started before the rename keeps its "ac-" name
  if ! tmux has-session -t "=pawl-$n" 2>/dev/null && { tmux has-session -t "=ac-$n" 2>/dev/null || [ -d "$AC_STATE_ROOT/ac-$n" ]; } \
     && [ ! -d "$AC_STATE_ROOT/pawl-$n" ]; then echo "ac-$n"; else echo "pawl-$n"; fi
}
# shellcheck disable=SC2154 # ac_session_re comes from lib.sh
list_sessions() { tmux list-sessions -F '#{session_name}' 2>/dev/null | grep -E "$ac_session_re" || true; }
pick_session() { # optional name; otherwise the only running session
  if [ -n "${1:-}" ]; then session_of "$1"; return; fi
  local s n
  s="$(list_sessions)"
  n="$(printf '%s' "$s" | grep -c . || true)"
  if [ "$n" -eq 1 ]; then echo "$s"; return; fi
  if [ "$n" -eq 0 ]; then die "no pawl session is running."; fi
  die "several sessions are running, please specify a name: $(printf '%s' "$s" | tr '\n' ' ')"
}
watchdog_pid_alive() { # <state-dir>: the pid in watchdog.pid is this run's watchdog (not a reused pid)
  local p
  p="$(cat "$1/watchdog.pid" 2>/dev/null || true)"
  [ -n "$p" ] && kill -0 "$p" 2>/dev/null && grep -qF "watchdog.sh $(basename "$1") " < <(ps -p "$p" -o command= 2>/dev/null)
}

stop_watchdog() { # <state-dir>: end the run's watchdog (its sleep first, so it reacts), KILL after 5 s
  watchdog_pid_alive "$1" || return 0
  local wd; wd="$(cat "$1/watchdog.pid")"
  pkill -TERM -P "$wd" 2>/dev/null || true
  kill -TERM "$wd" 2>/dev/null || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$wd" 2>/dev/null || return 0; sleep 0.5; done
  kill -KILL "$wd" 2>/dev/null || true
}

session_repo() { # <session>: the repo of a run
  local r
  r="$(cat "$AC_STATE_ROOT/$1/repo" 2>/dev/null || true)"
  [ -n "$r" ] || r="$(tmux display-message -p -t "=$1:" '#{session_path}' 2>/dev/null || true)"
  printf '%s\n' "$r"
}

# effective_settings <session|""> <repo|"">: prints REVIEWER and AUTO_PUSH as the hook of that run sees them
# (config.env < repo settings < run settings). Without a session: what a new run in <repo> would get.
effective_settings() {
  ( unset AC_REVIEWER AC_AUTO_PUSH
    ac_load_config
    if [ -n "$2" ] && [ -d "$2" ]; then ac_load_repo_env "$2" "$1"; else ac_apply_session_settings "$1"; fi
    printf '%s\n%s\n' "$(ac_reviewer_canon "$REVIEWER" 2>/dev/null || echo "$REVIEWER")" "$AUTO_PUSH" )
}

proc_tree() { # <pid>: prints the pid and all its descendants
  local c
  for c in $(pgrep -P "$1" 2>/dev/null); do proc_tree "$c"; done
  echo "$1"
}
