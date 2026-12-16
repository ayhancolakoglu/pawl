# shellcheck shell=bash
# cli/start.sh - pawl start: start a run in tmux, plus what it needs (push state, folder trust, the Ctrl+Q key).
# Sourced by pawl (after lib.sh and the helpers die/onoff/need); defines functions only.

cmd_start() {
  local repo_arg="" goal="" plan="" push="" reviewer="" name="" trust=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --goal|--plan|--reviewer|--name)
        [ $# -ge 2 ] || die "$1 requires a value (see: pawl help start)"
        case "$1" in --goal) goal="$2" ;; --plan) plan="$2" ;; --reviewer) reviewer="$2" ;; --name) name="$2" ;; esac
        shift 2 ;;
      --push) push=1; shift ;;
      --no-push) push=0; shift ;;
      --trust) trust=1; shift ;;
      -h|--help) help_for start; return 0 ;;
      -*) die "unknown option: $1 (see: pawl help start)" ;;
      *) [ -z "$repo_arg" ] || die "unexpected argument: $1 (see: pawl help start)"; repo_arg="$1"; shift ;;
    esac
  done
  [ -n "$repo_arg" ] || repo_arg="."
  repo_arg="$(ac_tilde "$repo_arg")"; [ -z "$plan" ] || plan="$(ac_tilde "$plan")"
  need tmux "Install it with: $(ac_pkg_hint tmux)"
  need claude "Install Claude Code: https://code.claude.com"
  local repo
  repo="$(cd "$repo_arg" 2>/dev/null && pwd -P)" || die "directory not found: $repo_arg"
  if ! git -C "$repo" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    # a new, empty project folder: make it a repo (a folder inside another repo is never reached here)
    git -C "$repo" init -q -b main || die "$repo is not a Git repo, and git init failed there."
    if git -C "$repo" commit -q --allow-empty -m "chore: init" >/dev/null 2>&1; then
      echo "Git repo:  $repo (initialized, branch main, empty first commit)"
    else
      echo "Git repo:  $repo (initialized, branch main; no first commit: set git user.name and user.email)"
    fi
  fi
  if [ -n "$reviewer" ]; then
    reviewer="$(ac_reviewer_canon "$reviewer")" || die "--reviewer: use agy, codex, claude, both, none or a list such as agy,codex"
    export AC_REVIEWER="$reviewer"
  fi
  if [ -n "$push" ]; then export AC_AUTO_PUSH="$push"; fi
  ac_load_repo_env "$repo"
  local cfg_errors
  if ! cfg_errors="$(ac_check_config "$repo")"; then
    printf '%s\n' "$cfg_errors" >&2
    die "fix these settings first (check again with: pawl config --check $(printf '%q' "$repo"))."
  fi
  [ -z "$cfg_errors" ] || printf '%s\n' "$cfg_errors" >&2
  if command -v claude >/dev/null 2>&1; then
    local cv; cv="$(ac_claude_version)"
    if [ -n "$cv" ] && ! ac_version_ge "$cv" "$AC_CLAUDE_MIN_VERSION"; then
      die "Claude Code $cv is too old: pawl needs $AC_CLAUDE_MIN_VERSION or newer (/goal). Update with: claude update"
    fi
  fi
  if [ -n "$plan" ]; then
    case "$plan" in /*) [ -f "$plan" ] || die "plan not found: $plan" ;; *) [ -f "$repo/$plan" ] || die "plan not found: $repo/$plan" ;; esac
  fi
  if [ -z "$goal" ] && [ -z "$plan" ]; then
    if [ -f "$repo/docs/PLAN.md" ]; then die "please provide --plan docs/PLAN.md or --goal \"...\"."; fi
    die "please provide --goal \"...\" or --plan <file> (no docs/PLAN.md yet? create one with: pawl init $repo_arg)."
  fi
  local s sd n
  # A new run is always "pawl-<name>" (session_of would pick "ac-<name>" again for a repo that had a run
  # before the rename); only a still running old "ac-" run of that name counts as already running.
  n="${name:-$(basename "$repo")}"; n="${n#pawl-}"; n="${n#ac-}"; n="$(ac_sanitize_name "$n")"
  [ -n "$n" ] || die "please give a session name with letters or digits (--name NAME)."
  s="pawl-$n"
  sd="$AC_STATE_ROOT/$s"
  if tmux has-session -t "=$s" 2>/dev/null; then die "session $s is already running. Use 'pawl attach $s' or 'pawl stop $s'."; fi
  if tmux has-session -t "=ac-$n" 2>/dev/null; then die "session ac-$n (from before the rename) is still running. Use 'pawl attach ac-$n' or 'pawl stop ac-$n'."; fi
  # The tmux session is gone, but its watchdog may still be in its sleep: end it before a new one starts
  stop_watchdog "$sd"
  # Two runs in one working tree would edit and commit over each other
  local other
  if other="$(ac_run_for_repo "$repo")"; then
    die "run $other already works in $repo. Two runs on one repo would share its working tree. Stop it first (pawl stop $other), or start the second run in a separate clone or git worktree."
  fi
  # A name used before for another repo: say so, its old state is reset below
  local prev; prev="$(cat "$sd/repo" 2>/dev/null || true)"
  if [ -n "$prev" ] && [ "$prev" != "$repo" ]; then
    local keep_dir; keep_dir="$sd.before-$(date +%Y%m%d-%H%M%S)"
    mv "$sd" "$keep_dir"
    echo "Note: the name $s was used before for $prev. Its old state (logs, review, notes) moved to $keep_dir ('pawl clean' removes it later)."
  fi
  mkdir -p "$sd"
  # Permissions: asked once per repo before the autonomous part (in a terminal), saved in
  # ~/.pawl/repos/<folder>.env, then frozen with the rest of that file below.
  ac_load_permissions "$repo"
  if [ -z "$PERMS_ASKED" ] && [ -t 0 ] && [ -t 1 ]; then ask_permissions "$repo"; fi
  # Freeze <repo>/.pawl.env for this run (the hook reads this copy, not the live file)
  local repofile; repofile="$(ac_repo_settings_file "$repo")"
  if [ -f "$repofile" ]; then cp "$repofile" "$sd/repo-env.start"; else : > "$sd/repo-env.start"; fi
  # ... and ~/.pawl/repos/<folder>.env: it is outside the repo but writable, so it is frozen too
  local outfile; outfile="$(ac_repo_env_file "$repo")"
  if [ -f "$outfile" ]; then cp "$outfile" "$sd/repos-env.start"; else : > "$sd/repos-env.start"; fi
  # Claude only gets write access to notes/ (assumptions.md), not to the hook's state files
  mkdir -p "$sd/notes"
  rm -f "$sd"/hook-blocks "$sd"/review-blocks "$sd"/last-ok-fp "$sd"/last-review-fp "$sd"/last-review-result \
        "$sd"/last-push-fp "$sd"/last-notified-fp "$sd"/watchdog.pid \
        "$sd"/stop-requested "$sd"/stop-commit-blocks "$sd"/stop-notified "$sd"/last-review-reviewer "$sd"/settings.env \
        "$sd"/protected.txt "$sd"/protected-blocked "$sd"/protected-allowed "$sd"/protected-notified \
        "$sd"/hook-running "$sd"/hook-last "$sd"/run-state "$sd"/claude-exit "$sd"/asked-notified "$sd"/dismissed
  printf '%s\n' "$repo" > "$sd/repo"
  # Run-level settings from the command line; "pawl set" / the dashboard change them during the run
  if [ -n "${AC_REVIEWER:-}" ]; then ac_set_env_value "$sd/settings.env" REVIEWER "$AC_REVIEWER"; fi
  if [ -n "${AC_AUTO_PUSH:-}" ]; then ac_set_env_value "$sd/settings.env" AUTO_PUSH "$AC_AUTO_PUSH"; fi
  # The Stop hook of this run, with its own timeout (HOOK_TIMEOUT at start; the hook reads hook-timeout)
  local ht; ht="$(ac_int "$HOOK_TIMEOUT" 1800)"
  echo "$ht" > "$sd/hook-timeout"
  ac_load_permissions "$repo" "$s"
  ac_permission_rules "$repo" "$sd" "$sd/permissions.allow" "$sd/permissions.deny"
  ac_hook_settings_json "$HERE" "$ht" "$sd/permissions.allow" "$sd/permissions.deny" > "$sd/hook-settings.json"
  # Session base: checks and reviews cover everything since this commit ("root" = no commits yet)
  git -C "$repo" rev-parse --verify -q HEAD > "$sd/base-sha" 2>/dev/null || echo root > "$sd/base-sha"

  local goal_text="$goal"
  if [ -z "$goal_text" ]; then
    goal_text="Fully implement the plan in $plan. It is only done when every item has been completed and the automatic checks (verify.sh) pass."
  elif [ -n "$plan" ]; then
    goal_text="$goal_text (plan: $plan)"
  fi
  printf '/goal %s\n' "$goal_text" > "$sd/prompt.txt"

  local push_rule="Do not push yourself."
  if [ "$AUTO_PUSH" = "1" ]; then push_rule="Do not push yourself: after passing checks, verify.sh pushes (without --force) and waits for CI."; fi
  cat > "$sd/rules.md" <<EOF
# Rules for this autonomous run (pawl)
- Work autonomously. Do not ask the human questions: decide based on the project rules (CLAUDE.md, README, docs/).
- Log every assumption/decision in $sd/notes/assumptions.md (date, question, decision, reasoning).
- Do not edit .pawl.env or anything under $AC_HOME to change how your work is checked; those settings are fixed for this run.
- Do not weaken the project's checks: do not delete or skip tests (skip, xfail, .only), weaken assertions, or loosen lint, type, test or coverage settings, CI workflows or .claude/. Such changes block the checks until the human allows them. Fix the code instead; if a test is really wrong, explain why in $sd/notes/assumptions.md.
- After each major step, the project checks run automatically when you stop. If they fail, fix the cause.
- Commit your work yourself on the current branch: one commit per finished step or milestone, once it works and its tests pass, with a clear message saying what changed. Do not leave finished work uncommitted. Do not switch or create branches unless the plan says so, and do not rewrite history (no amend of earlier commits, rebase or reset --hard).
- Never commit secrets, credentials, private keys or .env files, and never commit data files the project marks as private. Never use "git push --force". $push_rule
- Never print tokens, passwords or private data in output, logs or commit messages.
EOF

  # Session launch script (variables safely quoted)
  {
    echo '#!/bin/bash'
    printf 'cd %q || exit 1\n' "$repo"
    # A GIT_DIR (or GIT_WORK_TREE ...) in tmux's environment, left there by whatever started the tmux server
    # (a git hook, for example), would point Claude's git at another repository
    echo 'unset $(git rev-parse --local-env-vars 2>/dev/null) GIT_DIR GIT_WORK_TREE'
    printf 'export AC_HOME=%q AC_SESSION=%q AC_REPO=%q AC_STATE_DIR=%q AC_NOTES_DIR=%q\n' "$AC_HOME" "$s" "$repo" "$sd" "$sd/notes"
    if [ -n "${AC_REVIEWER:-}" ]; then printf 'export AC_REVIEWER=%q\n' "$AC_REVIEWER"; fi
    if [ -n "${AC_AUTO_PUSH:-}" ]; then printf 'export AC_AUTO_PUSH=%q\n' "$AC_AUTO_PUSH"; fi
    printf 'PERM=%q\n' "$PERMISSION_MODE"
    printf 'PAWL_LIB=%q\n' "$HERE/lib.sh"
    cat <<'EOF'
# Keep the machine awake: caffeinate (macOS), systemd-inhibit (Linux, if logind is reachable), else nothing.
KEEP_AWAKE=()
if command -v caffeinate >/dev/null 2>&1; then
  KEEP_AWAKE=(caffeinate -i)
elif command -v systemd-inhibit >/dev/null 2>&1 && systemd-inhibit --what=idle:sleep --who=pawl --why=check true >/dev/null 2>&1; then
  KEEP_AWAKE=(systemd-inhibit --what=idle:sleep --who=pawl "--why=autonomous Claude Code run")
else
  echo "Note: neither caffeinate nor systemd-inhibit available - the machine may go to sleep during the run."
fi
"${KEEP_AWAKE[@]}" claude --settings "$AC_STATE_DIR/hook-settings.json" --permission-mode "$PERM" \
  --append-system-prompt "$(cat "$AC_STATE_DIR/rules.md")" \
  "$(cat "$AC_STATE_DIR/prompt.txt")"
rc=$?
# keep Claude's last screen (the window closes soon) and record the end now: the watchdog may look later.
# claude-exit comes last, so the watchdog finds the screen once it sees the exit.
( umask 077; tmux capture-pane -p -S -60 -t "${TMUX_PANE:-}" > "$AC_STATE_DIR/claude-last-screen.txt" 2>/dev/null ) || true
. "$PAWL_LIB" 2>/dev/null && {
  why="$(ac_exit_reason "$AC_STATE_DIR/claude-last-screen.txt")"
  if [ "$rc" = 0 ]; then ac_set_run_state "$AC_STATE_DIR" ended "claude exited${why:+: $why}"
  else ac_set_run_state "$AC_STATE_DIR" crashed "claude exited with code $rc${why:+: $why}"; fi
}
echo "$rc" > "$AC_STATE_DIR/claude-exit"
echo "claude exited (exit $rc). This window closes in 30 s."
sleep 30
EOF
  } > "$sd/launch.sh"
  chmod 700 "$sd/launch.sh"

  tmux new-session -d -s "$s" -x 200 -y 50 -c "$repo" "$(printf 'bash %q' "$sd/launch.sh")"
  leave_key "$s"
  nohup bash "$HERE/watchdog.sh" "$s" "$sd" "$repo" >> "$sd/watchdog.out" 2>&1 &
  echo $! > "$sd/watchdog.pid"
  disown 2>/dev/null || true

  # Claude Code asks once per folder whether to trust it. Until someone answers, the run waits.
  local root
  root="$(git -C "$repo" rev-parse --show-toplevel 2>/dev/null || echo "$repo")"
  claude_trusted "$root" || handle_trust "$s" "$sd" "$root" "$trust"

  # look for a newer pawl release in the background (at most once a day; UPDATE_CHECK=0 turns it off)
  ( ac_update_refresh >/dev/null 2>&1 & ) 2>/dev/null || true
  bash "$HERE/notify.sh" "pawl started" "$s: $(basename "$repo")" || true
  echo "Started: $s  (repo: $repo)"
  # the dashboard ran this through /init: tell it which run to open next
  if [ -n "${AC_UI_OPEN:-}" ]; then printf '%s\n' "$s" > "$AC_UI_OPEN" 2>/dev/null || true; fi
  echo "  Goal:      /goal $goal_text"
  echo "  Reviewer:  $(ac_reviewer_canon "$REVIEWER" 2>/dev/null || echo "$REVIEWER")   Auto-push: $(push_state "$AUTO_PUSH" "$repo")   Mode: $PERMISSION_MODE"
  echo "  Watch:     pawl ui $s      (or: pawl attach $s, leave with Ctrl+Q)"
  echo "  Stop:      pawl stop $s"
  echo "  Permissions: $(perm_summary)   (change: pawl permissions $(printf '%q' "$repo"))"
  ac_budget_warning "$sd" | sed 's/^/  /'
}

# push_state <AUTO_PUSH> <repo>: "on", "off", or "on, but ..." when verify.sh would not push anything
push_state() {
  [ "${1:-0}" = "1" ] || { echo off; return; }
  local repo="$2" b
  if [ -z "$repo" ] || ! git -C "$repo" rev-parse --is-inside-work-tree >/dev/null 2>&1; then echo on; return; fi
  b="$(git -C "$repo" rev-parse --abbrev-ref HEAD 2>/dev/null || echo HEAD)"
  if ! git -C "$repo" rev-parse --abbrev-ref '@{upstream}' >/dev/null 2>&1 && ! git -C "$repo" remote get-url origin >/dev/null 2>&1; then
    echo "on, but no remote: nothing is pushed (add one: git remote add origin <url>)"
  else
    case "$b" in
      main|master|HEAD) echo "on, but never pushes branch $b (use a feature branch)" ;;
      *) echo on ;;
    esac
  fi
}

# claude_trusted <dir>: true if Claude Code has saved workspace trust for <dir> (read-only look at
# ~/.claude.json, or $CLAUDE_CONFIG_DIR/.claude.json). Claude Code keys the trust on the git repo root.
claude_trusted() {
  local cfg="$HOME/.claude.json"
  [ -z "${CLAUDE_CONFIG_DIR:-}" ] || cfg="$CLAUDE_CONFIG_DIR/.claude.json"
  [ -f "$cfg" ] || return 1
  perl -MJSON::PP -e 'local $/; open(my $f, "<", $ARGV[0]) or exit 1; my $j = eval { decode_json(<$f>) } or exit 1;
    my $p = ref $j->{projects} eq "HASH" ? $j->{projects}{$ARGV[1]} : undef;
    exit(($p && ref $p eq "HASH" && $p->{hasTrustDialogAccepted}) ? 0 : 1)' "$cfg" "$1" 2>/dev/null
}

# handle_trust <session> <state-dir> <root> <trust-flag>: Claude Code shows its "Do you trust the files in this
# folder?" dialog in a folder it has not seen. pawl never accepts it silently: it is accepted only with
# --trust, or after you say yes here in the terminal. Otherwise the run waits and you are told how to answer.
handle_trust() {
  local s="$1" sd="$2" root="$3" flag="$4" pane ans=""
  for _ in $(seq 1 "${AC_TRUST_WAIT:-15}"); do
    pane="$(tmux capture-pane -p -t "=$s:" 2>/dev/null || true)"
    if grep -Eiq 'Do you trust|trust (the files in )?this folder' <<<"$pane"; then break; fi
    pane=""
    sleep 1
  done
  [ -n "$pane" ] || return 0
  if [ "$flag" -eq 0 ] && [ -t 0 ] && [ -t 1 ]; then
    echo "Claude Code asks whether to trust $root (first run in this folder). Its question:"
    # shown without Claude's cursor mark: this is only a preview, the answer is typed below
    printf '%s\n' "$pane" | grep -v '^[[:space:]]*$' | tail -n 20 | sed -E 's/^[[:space:]]*(❯|>)[[:space:]]/  /; s/^/  | /'
    echo "pawl answers it for you: y chooses \"Yes, I trust this folder\", n leaves it open."
    printf 'Type y or n, then Enter [y/N]: '
    IFS= read -r ans || ans=""
    case "$ans" in y|Y|yes|YES) flag=1 ;; esac
  fi
  if [ "$flag" -eq 1 ]; then
    if ac_trust_accept "=$s:" && trust_took "$s" "$sd"; then
      printf '%s %s\n' "$(ac_now)" "Workspace trust for $root accepted at start" >> "$sd/watchdog.log"
      echo "Trusted $root in Claude Code (Claude Code remembers this for the folder)."
    else
      printf '%s %s\n' "$(ac_now)" "Workspace trust for $root could not be answered with yes" >> "$sd/watchdog.log"
      echo "Could not answer Claude Code's trust question with yes for $root."
      echo "      Answer it yourself: pawl ui $s (choose Yes with the arrow keys, then Enter), or pawl attach $s"
    fi
  else
    printf '%s %s\n' "$(ac_now)" "Waiting for the workspace trust question in Claude" >> "$sd/watchdog.log"
    echo "Note: Claude Code asks whether to trust $root, and the run waits until it is answered."
    echo "      Answer it in the dashboard (choose Yes with the arrow keys, then Enter) or with: pawl attach $s"
    echo "      Next time: pawl start ... --trust accepts it for you."
  fi
}

# trust_took <session> <state-dir>: after answering the trust dialog, true once it is gone and Claude
# still runs (a "No" ends Claude at once and launch.sh writes claude-exit)
trust_took() {
  local _ pane
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    sleep 1
    [ -f "$2/claude-exit" ] && return 1
    pane="$(tmux capture-pane -p -t "=$1:" 2>/dev/null)" || return 1
    grep -Eiq 'Do you trust|trust (the files in )?this folder' <<<"$pane" || return 0
  done
  return 1
}

# leave_key <session>: Ctrl+Q leaves a run's tmux session (back to the dashboard or the shell), and its
# status line says so. The binding only acts in pawl-/ac- sessions; elsewhere Ctrl+Q passes through.
# A Ctrl+Q binding of your own is left alone (then Ctrl+B, D still works).
leave_key() {
  local cur
  cur="$(tmux list-keys -T root C-q 2>/dev/null || true)"
  if [ -z "$cur" ] || grep -q 'pawl-' <<<"$cur"; then
    tmux bind-key -n C-q if-shell -F '#{||:#{m:pawl-*,#{session_name}},#{m:ac-*,#{session_name}}}' \
      'detach-client' 'send-keys C-q' 2>/dev/null || true
    tmux set-option -t "=$1:" status-right " Ctrl+Q leaves (the run keeps going) " 2>/dev/null || true
  else
    tmux set-option -t "=$1:" status-right " Ctrl+B, then D leaves (the run keeps going) " 2>/dev/null || true
  fi
  tmux set-option -t "=$1:" status-right-length 50 2>/dev/null || true
}
