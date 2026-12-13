# auto-claude

[![CI](https://github.com/ayhancolakoglu/auto-claude/actions/workflows/ci.yml/badge.svg)](https://github.com/ayhancolakoglu/auto-claude/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

Let [Claude Code](https://code.claude.com) keep working on your Mac (or Linux machine) **autonomously, with checks and monitoring**, at no extra cost beyond your existing subscription. A small Bash setup that combines Claude Code's own building blocks (`/goal`, Stop hook, auto mode) with hard quality gates, a watchdog and optional second reviewers (Gemini "agy", OpenAI "codex").

> Independent community project, not affiliated with Anthropic, OpenAI or Google. Use at your own risk (see [Security & privacy](#security--privacy)).

## What it does

| Component | Role |
|---|---|
| `auto-claude` | Starts Claude Code inside a `tmux` session (wrapped in `caffeinate` on macOS or `systemd-inhibit` on Linux so the machine stays awake) and sets a goal via `/goal`. |
| `stop-hook.sh` + `verify.sh` | Before Claude is allowed to finish, checks run (lint, types, tests, forbidden-file check). If they fail, Claude gets the error back and keeps working. |
| `review.sh` | Optional: `agy` and/or `codex` review the diff as an independent, read-only second opinion. |
| `watchdog.sh` | Watches the session: sends a continuation prompt after "Automatic continue stopped", and reports stalls, unanswered prompts and the end of the session. |
| `notify.sh` | macOS notification + optional push to your phone via [ntfy](https://ntfy.sh) (short status messages only). |

Your global `~/.claude/settings.json` is **not** modified: the hook is loaded only for auto-claude runs via `claude --settings ~/.auto-claude/hook-settings.json`.

## How it works

```mermaid
flowchart TD
    A["1. auto-claude init<br/>short planning interview with you"] --> B["docs/PLAN.md<br/>(committed)"]
    B --> C["2. auto-claude start<br/>tmux + caffeinate / systemd-inhibit<br/>save session base SHA<br/>freeze .auto-claude.env"]
    C --> D["3. Claude Code works<br/>auto mode, /goal from the plan or --goal"]
    W["watchdog.sh<br/>sends a continuation prompt,<br/>reports stalls and open prompts"] -.-> D
    D -->|"Claude wants to stop"| H{{"Stop hook"}}
    H --> V["4. verify.sh<br/>forbidden-file check since session start<br/>+ lint / types / tests"]
    V -->|"red"| VB["log back to Claude<br/>(max MAX_HOOK_BLOCKS = 5)"]
    VB --> D
    V -->|"green"| R{"5. review.sh<br/>agy and/or codex review<br/>the diff since session start<br/>(only if REVIEWER is set)"}
    R -->|"VERDICT: ISSUES"| RB["findings back to Claude<br/>(max MAX_REVIEW_BLOCKS = 2)"]
    RB --> D
    R -->|"reviewer failed<br/>(timeout, error, no verdict)"| N
    R -->|"VERDICT: OK<br/>or no reviewer"| P["6. git push + wait for CI<br/>(only with AUTO_PUSH=1)"]
    P -->|"push / CI failed"| VB
    P --> N["7. notify.sh<br/>macOS notification + ntfy push"]
```

- A failed reviewer never counts as OK: the notification says the changes were not reviewed, nothing is pushed, and the review is retried on the next stop.
- If the limits are used up (checks still red, or issues still reported), Claude is no longer sent back; you get a notification instead and nothing is pushed.

## Requirements

- macOS (tested) or Linux, `bash` ≥ 3.2, `git`, `perl` (included with macOS), `shasum` or `sha1sum`. On Linux, `systemd-inhibit` keeps the machine awake if available; without it the run still starts.
- [Claude Code](https://code.claude.com), logged in with a subscription
- `tmux` (`brew install tmux`)
- Optional: Node.js ≥ 20 for the dashboard (`auto-claude ui`), `gh` (push/CI), `uv` / `npm` / `cargo` for automatic check detection, `agy` (Antigravity/Gemini), `codex` (`npm install -g @openai/codex`, or add `--prefix ~/.local` to install without sudo)

## Installation

```bash
git clone https://github.com/ayhancolakoglu/auto-claude.git ~/Projects/auto-claude
cd ~/Projects/auto-claude
./install.sh          # creates symlinks in ~/.auto-claude and ~/.local/bin
auto-claude doctor    # checks requirements
```

`install.sh` is idempotent, never overwrites your `config.env`, and generates a random ntfy topic on first run (`--no-topic` disables this). Changes in the Git checkout take effect immediately because everything is symlinked, so **updating is `git pull`**.

## Quick start

```bash
auto-claude init ~/Projects/my-project "A small CSV checker"   # plan it with Claude -> docs/PLAN.md
cd ~/Projects/my-project
auto-claude start --plan docs/PLAN.md --reviewer agy,codex      # start the run (repo = current folder)
auto-claude                                                     # open the dashboard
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
auto-claude start ~/Projects/my-project --goal "All tests green and feature X done" --reviewer both --push
auto-claude set reviewer agy,codex      # change the reviewers of the running run
auto-claude set auto-push off
auto-claude send "Please also update the README"
auto-claude status        # overview
auto-claude attach        # the raw tmux session (detach: Ctrl+B, then D)
auto-claude stop --after-milestone   # finish + commit the current milestone, then end
auto-claude stop          # stop right away (see "Stopping a run")
```


## Dashboard (`auto-claude ui`)

```
╭──────────────────────────────────────────────────────────────────────────────────────────────╮
│ ✻ auto-claude ac-data-audit  ·  data-audit (feat/csv-parser)  ·  2 commits since start      │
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
- **Keys:** `Tab` / `Shift+Tab` switch tabs (`←`/`→` too while the line is empty), `↑↓` `PgUp`/`PgDn` scroll, `End` follows again, `Esc` clears the line or closes a command's output, `Ctrl+P`/`Ctrl+N` history, `Ctrl+C` clears the line and then quits. `Enter` on an empty line answers a dialog Claude is showing (for example "Do you trust the files in this folder?") with its highlighted choice; the footer says when Claude is waiting, and `/attach` lets you pick another choice. Leaving the dashboard never stops the run.
- **Without a run** (or with `/sessions`) it lists all runs, running and ended; `Enter` opens one, and `/start …` or `/init …` work there too. Ended runs can still be opened to read their logs.
- `auto-claude ui --status` prints the same status as plain text; `--once` prints one frame; `--exec "/reviewer agy"` runs one command (all three for scripts).

### Slash commands

| Command | Effect |
|---|---|
| *any text* | Sent to Claude as a message (typed into its prompt, then Enter) |
| `/reviewer agy` · `/reviewer codex` · `/reviewer agy,codex` · `/reviewer none` | Set the second reviewers of this run; a list runs in its order |
| `/reviewer 1 agy` · `/reviewer 2 codex` · `/reviewer 2 none` | Set or clear one reviewer slot (a reviewer already in the other slot swaps) |
| `/auto-push on` · `/auto-push off` · `/auto-push` | Push + CI after checks and review pass (no value toggles) |
| `/stop` · `/stop after-milestone` | Stop right away (asks `[y/N]` first), or after the current milestone is done and committed |
| `/goal` · `/goal <condition>` | Show the full goal of the run, or give Claude a new `/goal` (replaces the current one) |
| `/send <text>` · `//<command>` | Send text exactly as typed, e.g. `/send /compact` or `//compact` |
| `/attach` | Attach to the tmux session (`Ctrl+B`, `D` comes back to the dashboard) |
| `/tab checks` | Show a tab (`claude`, `checks`, `review`, `push`, `watchdog`, `notes`) |
| `/start [repo] --plan docs/PLAN.md` | Start a run (same options as `auto-claude start`) and open it |
| `/init <dir> ["idea"]` | Set up and plan a new project (in the full terminal, then back) |
| `/status` · `/settings` · `/doctor` | The output of `auto-claude status`, `config`, `doctor` |
| `/sessions` · `/open <name>` | Pick or open another run |
| `/help [command]` · `/quit` | Help; leave the dashboard (the run keeps going) |

An unambiguous prefix is enough (`/rev agy`). `/reviewer` and `/auto-push` change the open run from its next check on and also save the value as the default for that repo (see [Changing settings](#changing-settings)); in the run list they change the global default.

### What the dashboard changes

It never writes the hook's counters, fingerprints or logs. Settings go through `auto-claude set` (into `state/<session>/settings.env` and `~/.auto-claude/repos/<folder>.env`), `/stop` through `auto-claude stop`, and `/goal` also updates `prompt.txt` for the status bar. On the session itself it types what you send and, while no terminal is attached, resizes the tmux window so Claude's screen fits the panel; it gives that size back when it exits or when you attach.

It needs only `node` (20 or newer): the app is shipped prebuilt as one file, `tui/dist/auto-claude-ui.mjs`, so there is no `npm install` step. To change it, edit `tui/src/` and rebuild with `cd tui && npm ci && npm run build`, then commit the new `dist/` file.

## Starting a new project (`init`)

```bash
auto-claude init ~/Projects/my-project "Short description of the idea"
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

The first time Claude Code runs in a folder, it asks "Do you trust the files in this folder?" (it would then use the folder's `.claude/` settings, hooks and MCP servers). Until that is answered, an autonomous run cannot start. `init` already answers it in its planning session, because you are sitting at Claude there. For a folder Claude Code has not trusted yet, `auto-claude start`:

- with `--trust`: answers yes for you (for scripts, or folders you know);
- in a terminal: shows you the question and asks `Trust this folder in Claude Code and start the run? [y/N]`;
- otherwise (e.g. `/start` from the dashboard): leaves the question open and tells you so. Answer it in the dashboard (Enter on an empty line accepts) or with `auto-claude attach`; the watchdog also notifies you while Claude waits.

auto-claude only reads Claude Code's saved trust (`~/.claude.json`), it never writes it.

## Commands

| Command | Effect |
|---|---|
| `init <dir> ["idea"] [--template] [--no-commit] [--force]` | Prepare a new project and create `docs/PLAN.md` (interactive planning interview or template) |
| `start [repo] [--goal "…"] [--plan file] [--push] [--reviewer LIST] [--name n] [--trust]` | Start session `ac-<folder>`; `repo` defaults to the current folder; `LIST` is `agy`, `codex`, `both`, `none` or e.g. `codex,agy` |
| `ui [name] [--tab t] [--exec "/cmd"] [--status] [--once]` | Dashboard with prompt and slash commands (also: `auto-claude` without a command) |
| `status` | Running runs, their reviewer/auto-push, last check, watchdog |
| `stop [name] [--after-milestone]` | Stop right away, or after Claude has finished and committed the current milestone (see below) |
| `send [name] <text>` | Type a message (or a Claude slash command such as `/compact`) into the run |
| `attach [name]` | Attach to the tmux session |
| `set reviewer [SLOT] NAME\|LIST` · `set auto-push on\|off` | Change a setting, see [Changing settings](#changing-settings) |
| `config` | Show the settings files and their values |
| `test-notify` | Send a test notification |
| `ntfy-topic` | Show the subscription topic for the ntfy app |
| `doctor` | Check requirements |
| `version` · `help [command]` | Version; help, or the details of one command |

`name` is optional while only one run is active (`ac-` may be left out).

## Stopping a run

A run does **not** end by itself. When the goal is reached and the checks pass, Claude waits at its prompt, so the tmux session, `caffeinate` (the machine stays awake) and the watchdog keep running until you stop the run.

### Stop right away: `auto-claude stop [name]`

- Ends the watchdog, then the tmux session with Claude and `caffeinate`, and also any check, reviewer (agy/codex) or push from the Stop hook that is still running. You get a "Stopped" notification, and the stop is written to `watchdog.log`.
- Claude is interrupted wherever it is, even in the middle of a milestone. **Uncommitted changes stay in the working tree** as they are (nothing is reset, stashed or committed), and so do the commits made so far. Look at them with `git status` / `git diff` before you start again.
- `stop` during a push can leave the push half done; `git status` and `git log origin/<branch>..` show where it stands.
- The state folder `~/.auto-claude/state/<session>/` (logs, review, `notes/assumptions.md`) is kept. The next `start` resets its counters.
- The name is optional when only one session runs; otherwise use the one from `auto-claude status` (e.g. `ac-my-project`).

### Stop after the current milestone: `auto-claude stop [name] --after-milestone`

1. auto-claude types a message into Claude's session: finish the milestone you are working on, check it off in the plan, keep the checks green, commit it, and do not start the next milestone. If Claude is busy, Claude Code queues the message until the current step is done.
2. When Claude then wants to stop, the Stop hook runs as usual: checks, review and (with `--push`) push/CI. If they fail, Claude keeps fixing, exactly like during the run.
3. If the checks passed but there are uncommitted changes, Claude is asked (at most twice) to commit them first.
4. Once checks, review and push are OK, the hook ends the run itself (the same cleanup as `stop`) and notifies you: "Run finished after the milestone". If changes were still uncommitted after two requests, the message says so.
5. If the review or the push is not OK and the hook has given up (`MAX_REVIEW_BLOCKS` / `MAX_HOOK_BLOCKS`), the run is **not** ended; you get a notification and decide yourself (`attach`, then `auto-claude stop`).

`auto-claude status` shows a pending request. While it is pending, the watchdog no longer sends continuation prompts. A plain `auto-claude stop` still stops right away at any time.

### Ending from inside Claude

`auto-claude attach`, then `/exit` in Claude (or `Ctrl+C` twice). The window closes after 30 s, the watchdog notices within one `WATCHDOG_INTERVAL` and exits with a "Session ended" notification. A running hook is not cleaned up this way; prefer `auto-claude stop`.

### Watchdog: how long it runs and what it reports

The watchdog checks the session every `WATCHDOG_INTERVAL` seconds (default 120) and runs exactly as long as the tmux session exists. `auto-claude stop` ends it directly. It notifies you:

| Message | When |
|---|---|
| "Automatic continuation had stopped - continuation prompt sent." | Claude Code showed "Automatic continue stopped"; at most every 10 min, not after `--after-milestone` |
| "Claude is probably waiting for input/approval." | A question or permission prompt has been on screen for two intervals |
| "Looks finished: checks passed and no change for N min. … Stop it with: auto-claude stop …" | No screen change for `STALL_MINUTES` (default 25) and the checks passed for the current repo state; includes the review result |
| "Usage limit reached - waiting for reset" | No screen change for `STALL_MINUTES` and a usage-limit message on screen |
| "No screen change for N min. Is Claude stuck?" | No screen change for `STALL_MINUTES` otherwise |
| "Session ended." | The tmux session ended without `auto-claude stop` (e.g. `/exit`) |

Each stall message is sent once until the screen changes again.

## Configuration

File `~/.auto-claude/config.env` (template: [`config.env.example`](config.env.example), permissions 600, **not** tracked by Git):

| Variable | Default | Meaning |
|---|---|---|
| `NTFY_TOPIC` | random | ntfy topic; empty = macOS notifications only |
| `REVIEWER` | `none` | `none`, `agy`, `codex`, `both`, or an ordered list such as `codex,agy` |
| `AUTO_PUSH` | `0` | `1` = `git push` + `gh run watch` after a passing check |
| `WATCHDOG_INTERVAL` | 120 | Seconds between watchdog checks |
| `STALL_MINUTES` | 25 | Minutes without a screen change before a notification is sent |
| `MAX_HOOK_BLOCKS` | 5 | How many times the hook may send Claude back on a failing check before giving up and notifying you |
| `MAX_REVIEW_BLOCKS` | 2 | How many times reviewer findings may send Claude back |
| `REVIEW_TIMEOUT` | 600 | Seconds per reviewer run |
| `PERMISSION_MODE` | `auto` | Claude permission mode (e.g. `acceptEdits` as a fallback) |

### Changing settings

`auto-claude set` (or `/reviewer` and `/auto-push` in the dashboard) writes the setting for you:

```bash
auto-claude set reviewer agy,codex            # the running run (if exactly one), else the global default
auto-claude set reviewer 2 codex              # only slot 2
auto-claude set auto-push on --session my-project --run-only   # this run only
auto-claude set reviewer codex --repo ~/Projects/my-project    # default for one repo
auto-claude set reviewer none --global        # global default (config.env)
auto-claude config                            # what is set where
```

For a running run the change applies from its next check on (the Stop hook reads it every time Claude stops; a new reviewer list reviews the current state again), and it is also saved as the default for that repo unless you add `--run-only`.

Which value wins, from lowest to highest: `config.env` → `<repo>/.auto-claude.env` (frozen at start) → `~/.auto-claude/repos/<folder>.env` → `start --reviewer/--push` → changes made during the run (`state/<session>/settings.env`).

### Per-repo settings

Without touching the repo: `~/.auto-claude/repos/<folder-name>.env`, or `<repo>/.auto-claude.env`. Only `VERIFY_CMD`, `ALLOW_REGEX`, `FORBIDDEN_REGEX`, `REVIEWER`, `AUTO_PUSH`, `MAX_HOOK_BLOCKS` and `MAX_REVIEW_BLOCKS` are read (the files are not sourced as shell code). Example: [`examples/repo.env.example`](examples/repo.env.example).

`<repo>/.auto-claude.env` is **frozen when `auto-claude start` runs** (copied to `state/<session>/repo-env.start`). Changes Claude makes to it during the run (e.g. `VERIFY_CMD="true"` or `REVIEWER=none`) have no effect on the hook; they only apply to the next `start` or to `verify.sh`/`review.sh` run by hand. `~/.auto-claude/repos/<folder-name>.env` lies outside the repo and is read live.

### What `verify.sh` checks

1. **Forbidden files** among the changes (working tree, index, unpushed commits, and every commit since the session started, including files that were added and deleted again): by default typical secret/credential files: `.env` and `.env.*` (except `.env.example`, `.env.sample`, `.env.template`), `*.pem`, `*.key`, `id_rsa*` and `credentials.json`. Add project-specific folders or extensions via `FORBIDDEN_REGEX` (e.g. data folders, `*.csv`, `*.xlsx`); `ALLOW_REGEX` lifts a match. Both can be set per repo in `~/.auto-claude/repos/<folder-name>.env`. Only file names are reported, never contents.
2. **Python/uv** (`pyproject.toml`): `ruff check`, `ruff format --check`, `mypy` (if configured), `pytest` (if present)
3. **Node** (`package.json` with a test script): `npm test`
4. **Rust** (`Cargo.toml`): `cargo test`
5. Or replace all of the above with `VERIFY_CMD`.
6. Optionally, with `AUTO_PUSH=1`: `git push` (never `--force`, never on `main`/`master`) and `gh run watch` for the CI run. In an auto-claude run the push happens only **after** the reviewer (if any) answered `VERDICT: OK`; run by hand, `verify.sh` pushes right after the checks (`--no-push` / `--push-only` split the two).

**Session base:** `auto-claude start` stores the current `HEAD` in `state/<session>/base-sha`. `verify.sh` and `review.sh` compare against it, so every commit Claude makes during the run is checked and reviewed, not only the last one or the uncommitted changes. Without a base (e.g. `verify.sh` run by hand) they fall back to upstream/`HEAD`.

Log: `~/.auto-claude/state/<session>/last-verify.log`.

## Reviewers (optional)

`REVIEWER=agy|codex|both` or an ordered list such as `codex,agy` (or `--reviewer`, `auto-claude set reviewer`, `/reviewer` in the dashboard). After a passing check, the reviewer receives the Git diff, replies briefly in English and ends with `VERDICT: OK` or `VERDICT: ISSUES`. On `ISSUES`, Claude gets the findings back (at most `MAX_REVIEW_BLOCKS` times). Result: `state/<session>/review.md`.

- `both` = `agy,codex`: `agy` first, then `codex`; a list runs in its order. If one of them is not installed or not logged in, it is **skipped** (noted in the log/review) as long as the other one gave a verdict. Run `codex login` once.
- A reviewer that fails (timeout, error, empty answer, or no `VERDICT:` line) never counts as "no issues": `review.sh` exits with 3, the notification says "Reviewer FAILED - changes not reviewed", the next stop tries again, and `AUTO_PUSH` does not push. The last `VERDICT:` line in the answer counts.
- Reviewers run in an **empty temp folder** (no access to the repo, `agy --mode plan -p`, `codex exec --sandbox read-only -c approval_policy=never`); both work without a terminal and only see the diff; files matching the same forbidden-file rules as `verify.sh` (defaults plus per-repo `FORBIDDEN_REGEX`/`ALLOW_REGEX`) are filtered out.

## Push notifications (ntfy)

1. Install the ntfy app (Android/iOS) and subscribe to the topic shown by `auto-claude ntfy-topic` (server ntfy.sh).
2. Run `auto-claude test-notify`.

The topic is effectively a password: keep it long and random, and don't share it. Only short status messages are sent (e.g. "Checks passed", "blocker"), never code or data.

## Security & privacy

- `auto` mode removes many permission prompts from Claude. Only use auto-claude in repos and folders where you are comfortable with that.
- Claude gets extra write access only to `state/<session>/notes/` (for `assumptions.md`), not to the hook's counters and fingerprints. The checks themselves (tests, `package.json` scripts, `pyproject.toml`) live in the repo, so review what Claude changed there before you trust a green run.
- Reviewers send the (filtered) diff to OpenAI or Google. For client projects, check beforehand whether this is contractually allowed (e.g. a data processing agreement).
- The watchdog only touches its own tmux session; `stop` only ends `ac-*` sessions, their watchdog and the processes started inside that session.
- Tokens/secrets are never logged; `config.env` has permissions 600 and is listed in `.gitignore`.
- The watchdog detects the "Automatic continue stopped" message from the on-screen text; if Claude Code changes this wording, the pattern in `watchdog.sh` has to be updated.

## Known limitations

auto-claude is still 0.x. Until 1.0 (see [docs/ROADMAP.md](docs/ROADMAP.md)), know these:

- **Claude can loosen checks that live in the repo.** Tests, lint/type settings and `package.json`
  scripts are in the repo, and `~/.auto-claude/repos/<folder>.env` is read live during a run. A green
  run means "the checks as they are now passed": look at what Claude changed in tests and configs
  (`git diff <base>` with the base from `state/<session>/base-sha`) before you trust it.
- **Dialogs in Claude Code block a run.** Popups such as plugin recommendations wait for an answer;
  the watchdog notifies you after about two intervals but does not close them. Answer them in the
  dashboard (Enter on an empty line) or with `auto-claude attach`.
- **The Stop hook has 30 minutes.** Checks, up to two reviewers (600 s each) and waiting for CI must
  fit into Claude Code's hook timeout of 1800 s. With slow tests or CI, lower `REVIEW_TIMEOUT`, use one
  reviewer, or keep `AUTO_PUSH=0`.
- **Workspace trust**: in a folder Claude Code has not trusted yet, a run waits for the trust question
  unless you start with `--trust` or answer it.
- **Screen detection**: the watchdog and the dashboard read Claude Code's screen text ("Automatic
  continue stopped", dialogs, usage limits); a new Claude Code version can change these texts.

## Files

```
auto-claude          CLI (init/start/attach/status/stop/…)
lib.sh               shared functions, config loader
verify.sh            checks (+ optional push/CI)
stop-hook.sh         Claude Stop hook (JSON block on failure)
review.sh            second reviewers (agy/codex/both)
watchdog.sh          tmux monitoring
notify.sh            macOS notification + ntfy
install.sh           symlinks + initial configuration
tui/                 dashboard (auto-claude ui): src/ in TypeScript + Ink, dist/ prebuilt bundle
                     (App.tsx screens, prompt.tsx command line, commands.ts slash commands, state.ts files)
config.env.example   configuration template
hook-settings.json.tmpl  template for the hook settings
docs/ROADMAP.md      plan to 1.0.0
tests/smoke.sh       self-test (no real Claude or reviewer runs), also run by CI (.github/workflows)
```

Runtime data (`~/.auto-claude/state/<session>/`): `last-verify.log`, `review.md`, `notes/assumptions.md` (decisions Claude made instead of asking a question), `repo-env.start` (frozen per-repo settings), `settings.env` (settings changed for this run), `watchdog.log`.

## Tests

```bash
bash tests/smoke.sh
```

Checks syntax, help/status, `init` (with `--template`), `verify.sh` (pass/fail, `.env.example` exception, per-repo `FORBIDDEN_REGEX`/`ALLOW_REGEX`), the Stop-hook JSON including the block limit, reviewers with stubs, the watchdog against a test tmux session, and the dashboard's status parsing (`ui --status`, `ui --once`; skipped without Node 20+).

CI runs the smoke tests on Linux and macOS (with the system Bash 3.2) and checks that `tui/dist/` matches `tui/src/`. See [CONTRIBUTING.md](CONTRIBUTING.md).

## Uninstall

```bash
./install.sh --uninstall          # removes the symlinks, keeps config.env and state/
rm -r ~/.auto-claude              # also deletes config.env and state/ (logs, notes)
```

## License

[MIT](LICENSE)
