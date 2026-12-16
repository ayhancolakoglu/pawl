# shellcheck shell=bash
# cli/help.sh - Help texts: the command overview and the detailed help of each command.
# Sourced by pawl (after lib.sh and the helpers die/onoff/need); defines functions only.

usage() {
  cat <<EOF
pawl $AC_VERSION - run Claude Code autonomously, with checks, reviewers and monitoring

Usage: pawl [command] [args]     (no command in a terminal: opens the dashboard)

Run
  init <dir> ["idea"]       Set up a new project and plan it with Claude (docs/PLAN.md)
  start [repo] --plan F     Start a run in tmux (repo defaults to the current folder)
       [--goal "text"] [--reviewer LIST] [--push] [--name NAME]
  stop [name] [--after-milestone]
                            Stop now, or once Claude has finished and committed the current milestone
  send [name] <text>        Type a message (or a Claude slash command) into the run
  allow-protected [name]    Allow the test/check-config changes the run is waiting on
  permissions [repo]        What Claude may do on its own in a repo (asked once before the first run)

Watch
  ui [name]                 Dashboard: live Claude pane, checks, reviews, push/CI, watchdog, slash commands
  status                    Running runs and their settings
  attach [name]             Attach to the tmux session (leave: Ctrl+Q)

Settings
  set reviewer [SLOT] NAME  Reviewers: agy, codex, claude, a list (agy,codex), both or none; SLOT 1/2 sets one slot
  set auto-push on|off      Push (never --force, never main/master) + wait for CI after checks and review
       [--session NAME | --repo DIR | --global] [--run-only]
  config [--check [repo]]   Show the settings files and their values, or check them for mistakes

Setup
  doctor                    Check requirements (tmux, claude and its version, gh, agy, codex, node ...)
  clean [--older-than 30d]  Remove the state of runs that ended long ago ([--dry-run] lists them)
  update-check              Look for a newer pawl release now (also done once a day by doctor/ui)
  test-notify               Send a test notification (desktop + ntfy if a topic is set)
  ntfy-topic                Show the ntfy topic to subscribe to (only in your own terminal!)
  version                   Print the version and commit
  help [command]            This help, or details for one command

Settings: $AC_HOME/config.env  |  Docs: https://github.com/ayhancolakoglu/pawl#readme
EOF
}

help_for() { # <command>: detailed help for one command
  case "$1" in
    init) cat <<'EOF'
Usage: pawl init <dir> ["short idea"] [--template] [--no-commit] [--force] [--start|--no-start]

Prepares a new project: creates <dir> and docs/, runs git init -b main if needed, adds a neutral
.gitignore (never overwrites an existing one) and creates docs/PLAN.md via a short interactive
planning interview with Claude Code (you answer its questions). In a terminal it then asks whether
to start the autonomous run on docs/PLAN.md right away (from the dashboard, the run then opens there).
  --template    write an offline plan template instead of asking Claude
  --no-commit   do not commit .gitignore and docs/PLAN.md
  --force       overwrite an existing docs/PLAN.md
  --start       start the run right away without asking
  --no-start    do not start or ask, only print the start command
EOF
    ;;
    start) cat <<'EOF'
Usage: pawl start [repo] [--plan FILE] [--goal "text"] [--reviewer LIST] [--push] [--name NAME] [--trust]

Starts Claude Code in a tmux session (pawl-<folder>) with the Stop hook (checks, reviewers, push) and the
watchdog. repo defaults to the current folder. At least --plan or --goal is required.
  --plan FILE       work through this plan (relative to the repo), e.g. docs/PLAN.md
  --goal "text"     the goal for /goal (with --plan: added to it)
  --reviewer LIST   agy | codex | claude | both | none | an ordered list such as codex,agy
  --push            push after checks and review pass, then wait for CI (never --force, never main/master)
  --name NAME       session name instead of the folder name
  --trust           answer Claude Code's "Do you trust the files in this folder?" with yes if it asks
                    (first run in a folder). Without it you are asked in the terminal, or the run waits.
Examples:
  pawl start --plan docs/PLAN.md
  pawl start ~/Projects/app --goal "All tests green" --reviewer agy,codex --push
EOF
    ;;
    stop) cat <<'EOF'
Usage: pawl stop [name] [--after-milestone]

Without options: stops right away. Ends the session, its watchdog and any check, reviewer or push still
running. Uncommitted changes stay in the working tree.
  --after-milestone   ask Claude to finish and commit the current milestone; the run ends by itself once
                      the checks and the review pass
The name is optional while only one run is active.
EOF
    ;;
    send) cat <<'EOF'
Usage: pawl send [name] <text>

Types <text> into Claude's prompt in the run and presses Enter. Works for messages and for Claude Code's
own slash commands, e.g.: pawl send "/compact". With several runs, give the name first.
EOF
    ;;
    set) cat <<'EOF'
Usage: pawl set <setting> <value...> [--session NAME | --repo DIR | --global] [--run-only]

Settings:
  reviewer NAME|LIST        agy, codex, claude, both, none, or an ordered list: agy,codex  claude,codex
  reviewer SLOT NAME|none   set or clear one slot: "reviewer 1 agy", "reviewer 2 codex", "reviewer 2 none"
  auto-push on|off

Where it is saved:
  (default)        the running run, if exactly one is active, else the global default
  --session NAME   a running run: applies from its next check on, and is also saved as the default for
                   that repo (~/.pawl/repos/<folder>.env) unless --run-only is given
  --repo DIR       the default for one repo (~/.pawl/repos/<folder>.env)
  --global         the global default (~/.pawl/config.env)
EOF
    ;;
    allow-protected) cat <<'EOF'
Usage: pawl allow-protected [name] [--list]

pawl compares the files that decide whether the checks pass with the start of the run: tests, lint/type/
test configs, check settings in package.json/pyproject.toml/setup.cfg/Cargo.toml, CI workflows,
.claude/ and .pawl.env. A deleted test, a new skip/only marker or a changed check config makes the
checks fail until you allow it (PROTECTED_MODE=block, the default). This command shows those changes,
allows exactly these versions of the files and tells Claude to carry on. A later change to the same file
needs a new approval.
  --list   only show what is waiting, allow nothing
Settings: PROTECTED_MODE=block|report|off, PROTECTED_REGEX (more files that block when they change).
EOF
    ;;
    permissions) cat <<'EOF'
Usage: pawl permissions [repo] [--show]

Asks what Claude may do on its own in this repo and saves the answers in ~/.pawl/repos/<folder>.env:
add packages, use the network, extra commands it may always run, folders it must not read or edit.
pawl start asks the same once in a terminal for a repo without answers (non-interactive starts use the
defaults: packages and network allowed). The answers become Claude Code allow/deny rules in the run's
own settings file; nothing is written into the repo or into your global Claude settings. Always denied:
git push --force, sudo, and file edits of pawl's own settings and state.
  --show   print the answers and the resulting rules, ask nothing
EOF
    ;;
    config) cat <<'EOF'
Usage: pawl config [--check [repo]]

Shows the global settings (~/.pawl/config.env) and the per-repo defaults (~/.pawl/repos/<folder>.env).
  --check [repo]   check config.env, ~/.pawl/repos/<folder>.env and <repo>/.pawl.env (repo defaults to
                   the Git repo you are in): numbers are numbers, 1/0 switches, PERMISSION_MODE is one
                   Claude Code knows, regexes compile, reviewers exist; unknown keys are warnings. Each problem is
                   printed as file:line. pawl start runs the same check and refuses to start on errors.
EOF
    ;;
    clean) cat <<'EOF'
Usage: pawl clean [--older-than 30d] [--dry-run]

Removes ~/.pawl/state/<session>/ of runs that are not running and where nothing changed for the given
number of days (default 30): logs, review, notes/assumptions.md. Running runs are never touched.
  --dry-run   only list what would be removed
EOF
    ;;
    update-check) cat <<'EOF'
Usage: pawl update-check [--force] [--quiet]

Asks GitHub for the newest pawl release (only the public release list is fetched, nothing is sent
about you or your runs) and says whether an update is available. doctor and the dashboard do this at
most once a day. Turn it off with UPDATE_CHECK=0 in ~/.pawl/config.env.
  --force   check now even if the last check is less than a day old
  --quiet   only refresh the saved result, print nothing
EOF
    ;;
    ui) bash "$0" ui --help ;;
    *) usage ;;
  esac
}
