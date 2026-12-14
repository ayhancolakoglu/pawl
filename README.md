<h1 align="center">
  <img src="docs/assets/pawl-logo.png" alt="pawl" width="520">
</h1>

<h3 align="center">Your watchdog for autonomous coding</h3>

<p align="center">
  <strong>Autonomous Claude Code runs that only move forward when the checks pass.</strong><br>
  <em>A pawl is the catch in a ratchet that lets it turn one way only: progress is kept, nothing slips back.</em>
</p>

<p align="center">
  <a href="https://github.com/ayhancolakoglu/pawl/actions/workflows/ci.yml"><img src="https://github.com/ayhancolakoglu/pawl/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="https://github.com/ayhancolakoglu/pawl/releases"><img src="https://img.shields.io/github/v/release/ayhancolakoglu/pawl?include_prereleases&color=53E5AC" alt="Release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-53E5AC.svg" alt="License: MIT"></a>
</p>

![The pawl dashboard: run status, Claude's screen and the slash command menu](docs/dashboard.png)

Let [Claude Code](https://code.claude.com) keep working on your Mac (or Linux machine) **autonomously, with checks and monitoring**, at no extra cost beyond your existing subscription. A small Bash setup that combines Claude Code's own building blocks (`/goal`, Stop hook, auto mode) with hard quality gates, a watchdog and optional second reviewers (Gemini "agy", OpenAI "codex").

> Independent community project, not affiliated with Anthropic, OpenAI or Google. Use at your own risk (see [Security & privacy](#security--privacy)).
>
> Formerly **auto-claude**. The old command, `~/.auto-claude`, `.auto-claude.env` and runs named `ac-…` keep working; `./install.sh` moves your settings to `~/.pawl`.

## What it does

| Component | Role |
|---|---|
| `pawl` | Starts Claude Code inside a `tmux` session (wrapped in `caffeinate` on macOS or `systemd-inhibit` on Linux so the machine stays awake) and sets a goal via `/goal`. |
| `stop-hook.sh` + `verify.sh` | Before Claude is allowed to finish, checks run (lint, types, tests, forbidden-file check). If they fail, Claude gets the error back and keeps working. |
| `review.sh` | Optional: `agy` and/or `codex` review the diff as an independent, read-only second opinion. |
| `watchdog.sh` | Watches the session: sends a continuation prompt after "Automatic continue stopped", and reports stalls, unanswered prompts and the end of the session. |
| `notify.sh` | Desktop notification (macOS, or Linux via `notify-send`) + optional push to your phone via [ntfy](https://ntfy.sh) (short status messages only). |

Your global `~/.claude/settings.json` is **not** modified: the hook is loaded only for pawl runs via `claude --settings ~/.pawl/hook-settings.json`.

## How it works

![How a pawl run works: plan, start, Claude works, then the Stop hook gates checks, review, push and CI, and notifies you](docs/how-it-works.png)

<sub>Source: [docs/how-it-works.html](docs/how-it-works.html), rendered at 2x.</sub>

- A failed reviewer never counts as OK: the notification says the changes were not reviewed, nothing is pushed, and the review is retried on the next stop.
- If the limits are used up (checks still red, or issues still reported), Claude is no longer sent back; you get a notification instead and nothing is pushed.

## Requirements

- macOS or Linux, `bash` ≥ 3.2, `git`, `perl` (included with macOS and most Linux systems), `shasum` or `sha1sum`.
- [Claude Code](https://code.claude.com) 2.1.139 or newer (for `/goal`), logged in with a subscription. `pawl doctor` checks the version and `start` refuses an older one.
- `tmux` (macOS: `brew install tmux`, Ubuntu/Debian: `sudo apt install tmux`)

**Tested platforms.** macOS with its system Bash 3.2 (real runs, and CI on `macos-latest`) and Ubuntu 24.04 with tmux 3.4 (CI on `ubuntu-latest`, and development). Other Linux distributions with Bash 4+, tmux 3.x and GNU coreutils should work but are not tested. **Windows** is not supported natively; inside WSL2 (for example with Ubuntu) pawl runs as on Linux. That is not tested, and desktop notifications there depend on your WSL setup, so use ntfy.

| | macOS | Linux |
|---|---|---|
| Keep the machine awake during a run | `caffeinate` (built in) | `systemd-inhibit`, if logind is reachable; otherwise the run starts anyway and the machine may sleep |
| Desktop notifications | `osascript` (built in) | `notify-send` (`sudo apt install libnotify-bin`); needs a desktop session, so over SSH only ntfy reaches you |
| Push to your phone | ntfy | ntfy |
| PATH for `~/.local/bin` | `install.sh` adds it to `~/.zshrc` (zsh) or `~/.bash_profile` (bash) | `install.sh` adds it to `~/.bashrc` (bash) or `~/.zshrc` (zsh) |
- Optional: Node.js ≥ 20 for the dashboard (`pawl ui`), `gh` (push/CI), `uv` / `npm` / `cargo` for automatic check detection, `agy` (Antigravity/Gemini), `codex` (`npm install -g @openai/codex`, or add `--prefix ~/.local` to install without sudo)

## Installation

```bash
git clone https://github.com/ayhancolakoglu/pawl.git ~/Projects/pawl
cd ~/Projects/pawl
./install.sh          # creates symlinks in ~/.pawl and ~/.local/bin
pawl doctor    # checks requirements
```

`install.sh` is idempotent, never overwrites your `config.env`, and generates a random ntfy topic on first run (`--no-topic` disables this). Changes in the Git checkout take effect immediately because everything is symlinked, so **updating is `git pull`**.

## Quick start

```bash
pawl init ~/Projects/my-project "A small CSV checker"   # plan it with Claude -> docs/PLAN.md
cd ~/Projects/my-project
pawl start --plan docs/PLAN.md --reviewer agy,codex      # start the run (repo = current folder)
pawl                                                     # open the dashboard
```

Everything else can be done from the dashboard's prompt: type a message for Claude, or a command:

```
› /reviewer 2 codex         second reviewer slot -> codex (from the next check on)
› /auto-push on             push + wait for CI once checks and review pass
› /stop after-milestone     finish and commit the current milestone, then end
› /help                     all commands
```

The same from any terminal:

```bash
pawl start ~/Projects/my-project --goal "All tests green and feature X done" --reviewer both --push
pawl set reviewer agy,codex      # change the reviewers of the running run
pawl set auto-push off
pawl send "Please also update the README"
pawl status        # overview
pawl attach        # the raw tmux session (leave with Ctrl+Q; the run keeps going)
pawl stop --after-milestone   # finish + commit the current milestone, then end
pawl stop          # stop right away (see "Stopping a run")
```


## Dashboard (`pawl ui`)

```
╭──────────────────────────────────────────────────────────────────────────────────────────────╮
│ ✻ pawl ac-data-audit  ·  data-audit (feat/csv-parser)  ·  2 commits since start      │
│ goal Fully implement the plan in docs/PLAN.md. It is only done when every item has been co…  │
│ Claude ◐ working   Checks ✓ passed 13:21   Review agy ISSUES codex OK 13:21                   │
│ Push ○ not yet   Watchdog ✓ on   Blocks 0/5 checks · 1/2 review                               │
╰──────────────────────────────────────────────────────────────────────────────────────────────╯
  1 Claude   2 Checks ✓  3 Review !  4 Push/CI   5 Watchdog   6 Notes
╭──────────────────────────────────────────────────────────────────────────────────────────────╮
│ ● Update(src/parser.py)                                                                      │
│   ⎿  Added 12 lines                                                                          │
│ ✶ Implementing M2: CSV parser… (esc to interrupt)                                            │
╰──────────────────────────────────────────────────────────────────────────────────────────────╯
  ❯ /reviewer [slot] <agy|codex|none|list>   Set the second reviewers (e.g. /reviewer agy,codex …)
╭──────────────────────────────────────────────────────────────────────────────────────────────╮
│ › /re                                                                                        │
╰──────────────────────────────────────────────────────────────────────────────────────────────╯
 Enter send · / commands · Tab switch tab · ↑↓ PgUp/PgDn scroll · /help · Ctrl+C quit
```

One terminal for the whole run, built with [Ink](https://github.com/vadimdemedes/ink) (the same React-for-terminals library Claude Code uses):

- **Status bar:** session, repo and branch, commits since start, the goal, and the live state of every stage: Claude (working / idle / waiting for input), checks, each reviewer's verdict, push and CI, watchdog, the block counters against their limits, and a pending `stop --after-milestone`.
- **Tabs:** `1` the live Claude pane (from tmux), `2` the last `verify.sh` log, `3` the review (`review.md` and the end of `review.log`), `4` push/CI, `5` the watchdog log, `6` Claude's `notes/assumptions.md`.
- **Prompt:** always active, like Claude Code's own. Type and press Enter to send a message into Claude's session; start with `/` for a command (a menu completes it: `↑↓` select, `Tab` complete, `Enter` run). Claude Code's own slash commands go through with a double slash: `//compact` sends `/compact`.
- **Keys:** `Tab` / `Shift+Tab` switch tabs (`←`/`→` too while the line is empty), `↑↓` `PgUp`/`PgDn` scroll, `End` follows again, `Esc` clears the line or closes a command's output, `Ctrl+P`/`Ctrl+N` history, `Ctrl+C` clears the line and then quits. While Claude shows a dialog (for example "Do you trust the files in this folder?") and the line is empty, `↑`/`↓`, `Enter` and `Esc` go to the dialog, so you can pick any choice without attaching; the footer says when Claude is waiting. Leaving the dashboard never stops the run.
- **Without a run** (or with `/sessions`) it lists all runs, running and ended; `Enter` opens one, and `/start …` or `/init …` work there too. Ended runs can still be opened to read their logs.
- `pawl ui --status` prints the same status as plain text; `--once` prints one frame; `--exec "/reviewer agy"` runs one command (all three for scripts).

### Slash commands

| Command | Effect |
|---|---|
| *any text* | Sent to Claude as a message (typed into its prompt, then Enter) |
| `/reviewer agy` · `/reviewer codex` · `/reviewer agy,codex` · `/reviewer none` | Set the second reviewers of this run; several run in parallel, reported in the list's order |
| `/reviewer 1 agy` · `/reviewer 2 codex` · `/reviewer 2 none` | Set or clear one reviewer slot (a reviewer already in the other slot swaps) |
| `/auto-push on` · `/auto-push off` · `/auto-push` | Push + CI after checks and review pass (no value toggles) |
| `/stop` · `/stop after-milestone` | Stop right away (asks `[y/N]` first), or after the current milestone is done and committed |
| `/allow list` · `/allow` | Show, or allow (asks `[y/N]` first), the test/check-config changes the run is waiting on |
| `/goal` · `/goal <condition>` | Show the full goal of the run, or give Claude a new `/goal` (replaces the current one) |
| `/send <text>` · `//<command>` | Send text exactly as typed, e.g. `/send /compact` or `//compact` |
| `/attach` | Attach to the tmux session (`Ctrl+Q` comes back to the dashboard) |
| `/tab checks` | Show a tab (`claude`, `checks`, `review`, `push`, `watchdog`, `notes`) |
| `/start [repo] --plan docs/PLAN.md` | Start a run (same options as `pawl start`) and open it |
| `/init <dir> ["idea"]` | Set up and plan a new project (in the full terminal, then back) |
| `/status` · `/settings` · `/doctor` | The output of `pawl status`, `config`, `doctor` |
| `/sessions` · `/open <name>` | Pick or open another run |
| `/help [command]` · `/quit` | Help; leave the dashboard (the run keeps going) |

An unambiguous prefix is enough (`/rev agy`). `/reviewer` and `/auto-push` change the open run from its next check on and also save the value as the default for that repo (see [Changing settings](#changing-settings)); in the run list they change the global default.

### What the dashboard changes

It never writes the hook's counters, fingerprints or logs. Settings go through `pawl set` (into `state/<session>/settings.env` and `~/.pawl/repos/<folder>.env`), `/stop` through `pawl stop`, and `/goal` also updates `prompt.txt` for the status bar. On the session itself it types what you send and, while no terminal is attached, resizes the tmux window so Claude's screen fits the panel; it gives that size back when it exits or when you attach.

It needs only `node` (20 or newer): the app is shipped prebuilt as one file, `tui/dist/pawl-ui.mjs`, so there is no `npm install` step. To change it, edit `tui/src/` and rebuild with `cd tui && npm ci && npm run build`, then commit the new `dist/` file.

## Starting a new project (`init`)

```bash
pawl init ~/Projects/my-project "Short description of the idea"
```

`init` creates the folder (and `docs/`), runs `git init -b main` if it is not a Git repo yet, and adds a neutral `.gitignore` (never overwriting an existing one). Then it starts a short **interactive planning session with Claude Code** in that folder: Claude asks 3-5 concrete questions (users and workflow, tech stack, must-haves vs. out of scope, UI vs. CLI, checks/tests), waits for your answers and writes `docs/PLAN.md` with autonomous execution instructions, goals, tech stack, checkable milestones `M1`-`M4` with acceptance criteria, verification commands and out-of-scope items. Review and approve the plan, then leave Claude with `/exit`.

- If you don't pass an idea, `init` asks for one in the terminal.
- `--template`: skip Claude and write an offline `docs/PLAN.md` template with `M1`-`M4` placeholders instead.
- `--no-commit`: do not create the initial commit.
- `--force`: overwrite an existing `docs/PLAN.md` (without it, `init` stops with a message and changes nothing).
- If `docs/PLAN.md` exists afterwards, `init` stages **only** `.gitignore` (if untracked) and `docs/PLAN.md` and commits them as `Add initial project plan`. Other files are never staged.
- At the end it prints the command to start the autonomous run.

This planning session is a normal interactive Claude Code session without the Stop hook.

### Workspace trust (first run in a folder)

The first time Claude Code runs in a folder, it asks "Do you trust the files in this folder?" (it would then use the folder's `.claude/` settings, hooks and MCP servers). Until that is answered, an autonomous run cannot start. `init` already answers it in its planning session, because you are sitting at Claude there. For a folder Claude Code has not trusted yet, `pawl start`:

- with `--trust`: answers yes for you (for scripts, or folders you know);
- in a terminal: shows you the question and asks `Trust this folder in Claude Code and start the run? [y/N]`;
- otherwise (e.g. `/start` from the dashboard): leaves the question open and tells you so. Answer it in the dashboard (`↑`/`↓` and `Enter` on an empty line go to the question); the watchdog also notifies you while Claude waits.

pawl only reads Claude Code's saved trust (`~/.claude.json`), it never writes it.

### Permissions (asked once, before the run)

In `auto` mode Claude Code still stops at some permission questions, and a run that waits for one is a run that does nothing. So pawl asks first, once per repo: at `init`, and at `start` in a terminal when the repo has no saved answers yet (`pawl permissions [repo]` asks again):

1. May Claude add packages (`npm install`, `pip`/`uv add`, `cargo add`, `brew install` ...)? Default yes.
2. May it use the network (web pages, web search, `curl`/`wget`)? Default yes.
3. Commands it may always run, e.g. `make, docker compose`.
4. Folders or files in the repo it must not read or edit, e.g. `data/private`.

The answers are saved in `~/.pawl/repos/<folder>.env` (`PERMIT_INSTALL`, `PERMIT_NETWORK`, `PERMIT_COMMANDS`, `DENY_PATHS`) and frozen at start like the other per-repo settings. At start they become real Claude Code `allow`/`deny` rules in the run's own settings file (`state/<session>/hook-settings.json`); nothing is written into the repo or your global Claude settings. Whatever is denied is refused without a question, so the run never waits for it. Always denied: `git push --force`, `sudo`, and edits to pawl's own settings and run state. `start` prints a `Permissions:` line; `pawl permissions --show` prints the answers and the rules.

If Claude Code still asks something (a permission or a question), a Notification hook tells you right away ("pawl: needs you"). Answer it in the dashboard.

### Dialogs and run states

The watchdog sorts what Claude Code shows on screen:

- **Harmless popups** (plugin/LSP recommendations, "what's new", release notes, feedback surveys) are closed with `Esc` once the screen has stood still for one interval (`AUTO_DISMISS=1`, the default). Each is logged and notified once. With `AUTO_DISMISS=0` you are notified instead.
- **Anything that grants access** (workspace trust, folder trust, permission questions) is never answered automatically. You are notified right away with the question.
- **Usage limit**: you are told right away, with the reset time if Claude Code shows one. The run goes on by itself after the reset.

`pawl status` and the dashboard show the run's state: working, waiting for you (with the question), usage limit, looks finished, stopped, crashed (Claude Code exited with an error, you are notified) or ended.

## Commands

| Command | Effect |
|---|---|
| `init <dir> ["idea"] [--template] [--no-commit] [--force]` | Prepare a new project and create `docs/PLAN.md` (interactive planning interview or template) |
| `start [repo] [--goal "…"] [--plan file] [--push] [--reviewer LIST] [--name n] [--trust]` | Start session `pawl-<folder>`; `repo` defaults to the current folder; `LIST` is `agy`, `codex`, `both`, `none` or e.g. `codex,agy` |
| `ui [name] [--tab t] [--exec "/cmd"] [--status] [--once]` | Dashboard with prompt and slash commands (also: `pawl` without a command) |
| `status` | Running runs, their reviewer/auto-push, last check, watchdog |
| `stop [name] [--after-milestone]` | Stop right away, or after Claude has finished and committed the current milestone (see below) |
| `send [name] <text>` | Type a message (or a Claude slash command such as `/compact`) into the run |
| `allow-protected [name] [--list]` | Show, or allow, the test/check-config changes a run is waiting on (see [Protected files](#protected-files-checks-claude-cannot-loosen)) |
| `permissions [repo] [--show]` | Ask (or show) what Claude may do on its own in a repo, see [Permissions](#permissions-asked-once-before-the-run) |
| `attach [name]` | Attach to the tmux session (leave with `Ctrl+Q`) |
| `set reviewer [SLOT] NAME\|LIST` · `set auto-push on\|off` | Change a setting, see [Changing settings](#changing-settings) |
| `config [--check [repo]]` | Show the settings files and their values, or check them (file and line of every mistake) |
| `test-notify` | Send a test notification |
| `ntfy-topic` | Show the subscription topic for the ntfy app |
| `doctor` | Check requirements, the Claude Code version, your settings, and whether a newer pawl exists |
| `clean [--older-than 30d] [--dry-run]` | Remove the state of runs that ended long ago (never a running one) |
| `update-check [--force]` | Look for a newer pawl release now |
| `version` · `help [command]` | Version; help, or the details of one command |

`name` is optional while only one run is active (`pawl-` may be left out).

## Stopping a run

A run does **not** end by itself. When the goal is reached and the checks pass, Claude waits at its prompt, so the tmux session, `caffeinate` (the machine stays awake) and the watchdog keep running until you stop the run.

### Stop right away: `pawl stop [name]`

- Ends the watchdog, then the tmux session with Claude and `caffeinate`, and also any check, reviewer (agy/codex) or push from the Stop hook that is still running. You get a "Stopped" notification, and the stop is written to `watchdog.log`.
- Claude is interrupted wherever it is, even in the middle of a milestone. **Uncommitted changes stay in the working tree** as they are (nothing is reset, stashed or committed), and so do the commits made so far. Look at them with `git status` / `git diff` before you start again.
- `stop` during a push can leave the push half done; `git status` and `git log origin/<branch>..` show where it stands.
- The state folder `~/.pawl/state/<session>/` (logs, review, `notes/assumptions.md`) is kept. The next `start` with the same name resets its counters; if that name was used for another repo, the old folder is moved aside to `<session>.before-<date>`. `pawl clean` removes the state of runs where nothing changed for 30 days (`--older-than`, `--dry-run`). While a run is going, the watchdog keeps `review.log`, `watchdog.log` and `watchdog.out` below 1 MB by cutting their oldest lines.
- The name is optional when only one session runs; otherwise use the one from `pawl status` (e.g. `pawl-my-project`).

### Stop after the current milestone: `pawl stop [name] --after-milestone`

1. pawl types a message into Claude's session: finish the milestone you are working on, check it off in the plan, keep the checks green, commit it, and do not start the next milestone. If Claude is busy, Claude Code queues the message until the current step is done.
2. When Claude then wants to stop, the Stop hook runs as usual: checks, review and (with `--push`) push/CI. If they fail, Claude keeps fixing, exactly like during the run.
3. If the checks passed but there are uncommitted changes, Claude is asked (at most twice) to commit them first.
4. Once checks, review and push are OK, the hook ends the run itself (the same cleanup as `stop`) and notifies you: "Run finished after the milestone". If changes were still uncommitted after two requests, the message says so.
5. If the review or the push is not OK and the hook has given up (`MAX_REVIEW_BLOCKS` / `MAX_HOOK_BLOCKS`), the run is **not** ended; you get a notification and decide yourself (`attach`, then `pawl stop`).

`pawl status` shows a pending request. While it is pending, the watchdog no longer sends continuation prompts. A plain `pawl stop` still stops right away at any time.

### Ending from inside Claude

`/send /exit` in the dashboard, or `pawl attach`, then `/exit` in Claude (or `Ctrl+C` twice). The window closes after 30 s, the watchdog notices within one `WATCHDOG_INTERVAL` and exits with a "Session ended" notification. A running hook is not cleaned up this way; prefer `pawl stop`.

### Watchdog: how long it runs and what it reports

The watchdog checks the session every `WATCHDOG_INTERVAL` seconds (default 120) and runs exactly as long as the tmux session exists. `pawl stop` ends it directly. It notifies you:

| Message | When |
|---|---|
| "Automatic continuation had stopped - continuation prompt sent." | Claude Code showed "Automatic continue stopped"; at most every 10 min, not after `--after-milestone` |
| "pawl: needs you" | Claude Code asks for a permission or shows a question (right away, through the Notification hook or the screen) |
| "Closed a dialog in Claude Code …" | A harmless popup was closed with `Esc` (once per kind, see [Dialogs and run states](#dialogs-and-run-states)) |
| "usage limit" | The usage limit is on screen; says when it resets |
| "crashed" | Claude Code exited with an error code |
| "Looks finished: checks passed and no change for N min. … Stop it with: pawl stop …" | No screen change for `STALL_MINUTES` (default 25) and the checks passed for the current repo state; includes the review result |
| "No screen change for N min. Is Claude stuck?" | No screen change for `STALL_MINUTES` otherwise |
| "Session ended." | The tmux session ended without `pawl stop` (e.g. `/exit`) |

Each stall message is sent once until the screen changes again.

## Configuration

File `~/.pawl/config.env` (template: [`config.env.example`](config.env.example), permissions 600, **not** tracked by Git):

| Variable | Default | Meaning |
|---|---|---|
| `NTFY_TOPIC` | random | ntfy topic; empty = desktop notifications only |
| `REVIEWER` | `none` | `none`, `agy`, `codex`, `both`, or an ordered list such as `codex,agy` |
| `AUTO_PUSH` | `0` | `1` = `git push` + `gh run watch` after a passing check |
| `WATCHDOG_INTERVAL` | 120 | Seconds between watchdog checks |
| `STALL_MINUTES` | 25 | Minutes without a screen change before a notification is sent |
| `MAX_HOOK_BLOCKS` | 5 | How many times the hook may send Claude back on a failing check before giving up and notifying you |
| `MAX_REVIEW_BLOCKS` | 2 | How many times reviewer findings may send Claude back |
| `REVIEW_TIMEOUT` | 600 | Seconds the reviewers may take (they run in parallel, so this counts once) |
| `CI_TIMEOUT` | 900 | Seconds to wait for the CI run after a push; a run still going is reported as "not confirmed" |
| `HOOK_TIMEOUT` | 1800 | Seconds Claude Code gives the Stop hook (written into the run's hook settings at start) |
| `PERMISSION_MODE` | `auto` | Claude permission mode (e.g. `acceptEdits` as a fallback) |
| `PROTECTED_MODE` | `block` | Changes that can weaken the checks (deleted/skipped tests, loosened configs): `block` until you allow them, `report` only, or `off` |
| `PROTECTED_REGEX` | empty | More files that count as check configs and block when they change |
| `AUTO_DISMISS` | `1` | Close harmless popups in Claude Code with `Esc` (see [Dialogs and run states](#dialogs-and-run-states)) |
| `UPDATE_CHECK` | `1` | Look for a newer pawl release at most once a day (`doctor`, `start`, the dashboard); `0` = never |

### Checking settings

`pawl config --check [repo]` reads `config.env`, `~/.pawl/repos/<folder>.env` and `<repo>/.pawl.env` and prints every mistake with its file and line: a number that is not a number, a switch that is not `1`/`0`, a `PERMISSION_MODE` Claude Code does not know, a regex that does not compile, an unknown reviewer. An unknown key (usually a typo) is a warning. `pawl start` runs the same check and does not start with a mistake in them; `doctor` shows it too.

### Changing settings

`pawl set` (or `/reviewer` and `/auto-push` in the dashboard) writes the setting for you:

```bash
pawl set reviewer agy,codex            # the running run (if exactly one), else the global default
pawl set reviewer 2 codex              # only slot 2
pawl set auto-push on --session my-project --run-only   # this run only
pawl set reviewer codex --repo ~/Projects/my-project    # default for one repo
pawl set reviewer none --global        # global default (config.env)
pawl config                            # what is set where
```

For a running run the change applies from its next check on (the Stop hook reads it every time Claude stops; a new reviewer list reviews the current state again), and it is also saved as the default for that repo unless you add `--run-only`.

Which value wins, from lowest to highest: `config.env` → `<repo>/.pawl.env` → `~/.pawl/repos/<folder>.env` (both frozen at start) → `start --reviewer/--push` → changes made during the run (`state/<session>/settings.env`).

### Per-repo settings

Without touching the repo: `~/.pawl/repos/<folder-name>.env`, or `<repo>/.pawl.env`. Only `VERIFY_CMD`, `ALLOW_REGEX`, `FORBIDDEN_REGEX`, `REVIEWER`, `AUTO_PUSH`, `MAX_HOOK_BLOCKS`, `MAX_REVIEW_BLOCKS`, `PROTECTED_MODE` and `PROTECTED_REGEX` are read (the files are not sourced as shell code). Example: [`examples/repo.env.example`](examples/repo.env.example).

Both files are **frozen when `pawl start` runs** (copied to `state/<session>/repo-env.start` and `repos-env.start`). Changes made to them during the run (e.g. `VERIFY_CMD="true"` or `REVIEWER=none`) have no effect on the hook; they only apply to the next `start` or to `verify.sh`/`review.sh` run by hand. To change a running run, use `pawl set ... --session` (or `/reviewer`, `/auto-push`).

### What `verify.sh` checks

1. **Forbidden files** among the changes (working tree, index, unpushed commits, and every commit since the session started, including files that were added and deleted again): by default typical secret/credential files: `.env` and `.env.*` (except `.env.example`, `.env.sample`, `.env.template`), `*.pem`, `*.key`, `id_rsa*` and `credentials.json`. Add project-specific folders or extensions via `FORBIDDEN_REGEX` (e.g. data folders, `*.csv`, `*.xlsx`); `ALLOW_REGEX` lifts a match. Both can be set per repo in `~/.pawl/repos/<folder-name>.env`. Only file names are reported, never contents.
2. **Protected files**, the files that decide what "the checks pass" means (see below).
3. **Python/uv** (`pyproject.toml`): `ruff check`, `ruff format --check`, `mypy` (if configured), `pytest` (if present)
4. **Node** (`package.json` with a test script): `npm test`
5. **Rust** (`Cargo.toml`): `cargo test`
6. Or replace 3 to 5 with `VERIFY_CMD`.
7. Optionally, with `AUTO_PUSH=1`: `git push` (never `--force`, never on `main`/`master`) and `gh run watch` for the CI run. In an pawl run the push happens only **after** the reviewer (if any) answered `VERDICT: OK`; run by hand, `verify.sh` pushes right after the checks (`--no-push` / `--push-only` split the two).

**Time budget:** Claude Code ends the Stop hook after `HOOK_TIMEOUT` seconds (1800 by default; `pawl start` writes it into the run's own `state/<session>/hook-settings.json`). One stop takes the checks + the reviewers (in parallel, `REVIEW_TIMEOUT`) + push and CI (`CI_TIMEOUT`). `start` and `doctor` warn when that can exceed `HOOK_TIMEOUT`. During a stop, the reviewers and the CI wait never run past the time the hook has left: a reviewer that runs out of time counts as failed, CI still running is "pushed, CI not confirmed". If a stop is killed anyway, the next one notices, says "check aborted", and the dashboard and `status` show it; it is never counted as passed.

**Session base:** `pawl start` stores the current `HEAD` in `state/<session>/base-sha`. `verify.sh` and `review.sh` compare against it, so every commit Claude makes during the run is checked and reviewed, not only the last one or the uncommitted changes. Without a base (e.g. `verify.sh` run by hand) they fall back to upstream/`HEAD`.

Log: `~/.pawl/state/<session>/last-verify.log`.

### Protected files: checks Claude cannot loosen

Claude works inside the repo, and so do the tests and check configs. On every check, pawl compares them with the session base:

| Change since the start of the run | What happens |
|---|---|
| A test file is deleted, moved out of the test paths, or removed from Git | blocks |
| More `skip`/`xfail`/`.only`/`xit`/`t.Skip`/`#[ignore]`/`@Disabled` markers in a test file, or `collect_ignore` in a `conftest.py` | blocks |
| A check config changed: `ruff.toml`, `mypy.ini`, `pytest.ini`, `tox.ini`, `.coveragerc`, `.flake8`, `tsconfig*.json`, ESLint/Prettier/Biome, Jest/Vitest/Mocha, `clippy.toml`, `.golangci.yml`, `.pre-commit-config.yaml`, `.github/workflows/`, or a file matching `PROTECTED_REGEX` | blocks |
| The check part of `package.json` (test/lint/type/format scripts, `jest`, `eslintConfig` ...), `pyproject.toml`/`setup.cfg` (`[tool.ruff]`, `[tool.mypy]`, `[tool.pytest]`, `[tool.coverage]` ...) or `Cargo.toml` (`[lints]`) changed | blocks |
| A new check config (e.g. a `pytest.ini`, which wins over `pyproject.toml`) in a repo that already had tests or check configs at the start | blocks |
| Anything under `.claude/`, or `.pawl.env` | blocks |
| An existing test file changed otherwise | reported |

New tests are fine, and so are the first check configs of a fresh project (they are reported), and a new dependency in `package.json` or `pyproject.toml`. Renames count as deleting the old file. The checks that ran at the start keep running: removing `ruff` from `pyproject.toml` or the `test` script from `package.json` does not drop them.

**blocks** means the check fails with `protected-files`, Claude is asked to undo the change or explain it in `notes/assumptions.md`, and you get a notification right away ("approval needed"). If the change is right, allow it:

```bash
pawl allow-protected --list      # what is waiting
pawl allow-protected [name]      # allow exactly these versions; Claude is told to carry on
```

or `/allow list` and `/allow` in the dashboard. A later change to the same file needs a new approval. **reported** changes, and allowed ones, are listed in the check log, given to the reviewers with the instruction to judge whether they weaken a check, and counted in the notification ("Claude changed 2 protected files").

`PROTECTED_MODE=report` only reports, `off` turns this off (per repo in `~/.pawl/repos/<folder>.env`).

## Reviewers (optional)

`REVIEWER=agy|codex|both` or an ordered list such as `codex,agy` (or `--reviewer`, `pawl set reviewer`, `/reviewer` in the dashboard). After a passing check, the reviewer receives the Git diff, replies briefly in English and ends with `VERDICT: OK` or `VERDICT: ISSUES`. On `ISSUES`, Claude gets the findings back (at most `MAX_REVIEW_BLOCKS` times). Result: `state/<session>/review.md`.

- `both` = `agy,codex`. Several reviewers run **in parallel**, each in its own temp folder, and are reported in the list's order. If one of them is not installed or not logged in, it is **skipped** (noted in the log/review) as long as the other one gave a verdict. Run `codex login` once.
- A reviewer that fails (timeout, error, empty answer, or no `VERDICT:` line) never counts as "no issues": `review.sh` exits with 3, the notification says "Reviewer FAILED - changes not reviewed", the next stop tries again, and `AUTO_PUSH` does not push. The last `VERDICT:` line in the answer counts.
- Reviewers run in an **empty temp folder** (no access to the repo, `agy --mode plan -p`, `codex exec --sandbox read-only -c approval_policy=never`); both work without a terminal and only see the diff; files matching the same forbidden-file rules as `verify.sh` (defaults plus per-repo `FORBIDDEN_REGEX`/`ALLOW_REGEX`) are filtered out.

## Push notifications (ntfy)

1. Install the ntfy app (Android/iOS) and subscribe to the topic shown by `pawl ntfy-topic` (server ntfy.sh).
2. Run `pawl test-notify`.

The topic is effectively a password: keep it long and random, and don't share it. Only short status messages are sent (e.g. "Checks passed", "blocker"), never code or data.

## Security & privacy

- `auto` mode removes many permission prompts from Claude. Only use pawl in repos and folders where you are comfortable with that.
- **What Claude can write.** The repo, and extra write access only to `state/<session>/notes/` (for `assumptions.md`, through an allow rule in the run's own settings file). Its settings for the run (`.pawl.env`, `~/.pawl/repos/<folder>.env`) are frozen at start; the run settings change only through `pawl set`, which you drive. Changes to tests and check configs inside the repo are detected and, where they can weaken the checks, block until you allow them (see [Protected files](#protected-files-checks-claude-cannot-loosen)).
- **What pawl does not do.** It is not a sandbox. In `auto` mode Claude Code can run shell commands, and a determined agent could write files outside the repo (including `~/.pawl/`). The run rules forbid it and Claude Code's auto mode checks for it, but pawl detects weakened checks, it cannot make them impossible. Read the diff of a run (`git diff $(cat ~/.pawl/state/<session>/base-sha)`) before you merge it.
- **What the hook reads.** The repo's working tree and history since the session base, the frozen settings, `state/<session>/settings.env`, and its own counters. It never sources a file from the repo as shell code.
- **What leaves the machine.** Reviewer prompts (the filtered diff and the list of protected changes) go to Google (`agy`) or OpenAI (`codex`); `git push` goes to your remote only with `AUTO_PUSH=1`; notifications to ntfy.sh carry short status lines with file names, never contents. The update check asks `api.github.com` for pawl's public release list at most once a day, and sends nothing about you or your runs (`UPDATE_CHECK=0` turns it off).
- Reviewers send the (filtered) diff to OpenAI or Google. For client projects, check beforehand whether this is contractually allowed (e.g. a data processing agreement).
- The watchdog only touches its own tmux session; `stop` only ends `pawl-*` sessions (and `ac-*` from before the rename), their watchdog and the processes started inside that session.
- Tokens/secrets are never logged; `config.env` has permissions 600 and is listed in `.gitignore`.
- The watchdog detects the "Automatic continue stopped" message from the on-screen text; if Claude Code changes this wording, the pattern in `watchdog.sh` has to be updated.

## Known limitations

pawl is still 0.x. Until 1.0 (see [docs/ROADMAP.md](docs/ROADMAP.md)), know these:

- **Protected files catch the common ways to loosen checks, not all of them.** A weakened assertion
  inside a test, or a check moved into a file pawl does not know, is only reported to the reviewers.
  Add such files to `PROTECTED_REGEX`, and read the diff of a run before you merge it.
- **Dialogs pawl does not know** still wait for you. Known harmless popups are closed, access questions
  are notified right away; anything else is notified after one quiet interval. Answer it in the
  dashboard (`↑`/`↓`, `Enter`, `Esc` on an empty line).
- **Permission rules are Claude Code's.** They decide what the tools may do, not what a script started
  by an allowed command does.
- **The checks themselves have no time limit of their own.** Reviewers and the CI wait are cut down to
  what the Stop hook has left, but a test suite that runs longer than `HOOK_TIMEOUT` still gets the
  hook killed. That stop then shows as "aborted" and is not counted.
- **Workspace trust**: in a folder Claude Code has not trusted yet, a run waits for the trust question
  unless you start with `--trust` or answer it.
- **Screen detection**: the watchdog and the dashboard read Claude Code's screen text ("Automatic
  continue stopped", dialogs, usage limits); a new Claude Code version can change these texts. The
  patterns live in `lib.sh` and are tested against the screens in `tests/screens/`.
- **One run per repo.** A second run on a repo that already has one is refused, because both would work
  in the same working tree. Use a second clone or a `git worktree` for parallel runs.

## Files

```
pawl                 CLI entry point: loads lib.sh and cli/, dispatches the command
cli/                 the commands, one file per area (start, stop, watch, settings, permissions, init, …)
lib.sh               shared functions, config loader
verify.sh            checks (+ optional push/CI)
stop-hook.sh         Claude Stop hook (JSON block on failure)
review.sh            second reviewers (agy/codex/both)
watchdog.sh          tmux monitoring
notify.sh            desktop notification (osascript / notify-send) + ntfy
install.sh           symlinks + initial configuration
tui/                 dashboard (pawl ui): src/ in TypeScript + Ink, dist/ prebuilt bundle
                     (Dashboard.tsx + ui/ the dashboard, SessionPicker.tsx run list, prompt.tsx command line,
                     commands.ts slash commands, state.ts files)
config.env.example   configuration template
hook-settings.json.tmpl  template for the hook settings
docs/ROADMAP.md      plan to 1.0.0
tests/smoke.sh       self-test (no real Claude or reviewer runs), also run by CI (.github/workflows)
```

Runtime data (`~/.pawl/state/<session>/`): `last-verify.log`, `review.md`, `notes/assumptions.md` (decisions Claude made instead of asking a question), `repo-env.start` (frozen per-repo settings), `settings.env` (settings changed for this run), `watchdog.log`.

## Tests

```bash
bash tests/smoke.sh
```

Checks syntax, help/status, `init` (with `--template`), `verify.sh` (pass/fail, `.env.example` exception, per-repo `FORBIDDEN_REGEX`/`ALLOW_REGEX`), the Stop-hook JSON including the block limit, reviewers with stubs, the watchdog against a test tmux session, and the dashboard's status parsing (`ui --status`, `ui --once`; skipped without Node 20+).

CI runs the smoke tests on Linux and macOS (with the system Bash 3.2) and checks that `tui/dist/` matches `tui/src/`. See [CONTRIBUTING.md](CONTRIBUTING.md).

## Uninstall

```bash
./install.sh --uninstall          # removes the symlinks, keeps config.env and state/
rm -r ~/.pawl              # also deletes config.env and state/ (logs, notes)
```

## License

[MIT](LICENSE)
