# Using pawl

Starting projects and runs, what happens during a run, and how to end it. Settings are in [configuration.md](configuration.md), the dashboard in [dashboard.md](dashboard.md).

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
- In a terminal it then asks for the second reviewer (`none`, `agy`, `codex`, `claude` or a list such as `claude,codex`) and for auto-push, and saves both as the folder's defaults (`~/.pawl/repos/<folder>.env`; Enter keeps the value shown).
- Then it asks `Start the autonomous run now? [Y/n]`: Enter starts the run on `docs/PLAN.md` at once (from the dashboard's `/init`, the dashboard then opens it). `--start` starts without asking, `--no-start` neither starts nor asks. Otherwise, and without a terminal, it prints the command to start the run.

This planning session is a normal interactive Claude Code session without the Stop hook.

### Workspace trust (first run in a folder)

The first time Claude Code runs in a folder, it asks "Do you trust the files in this folder?" (it would then use the folder's `.claude/` settings, hooks and MCP servers). Until that is answered, an autonomous run cannot start. `init` already answers it in its planning session, because you are sitting at Claude there. For a folder Claude Code has not trusted yet, `pawl start`:

- with `--trust`: answers yes for you (for scripts, or folders you know). It moves to the "Yes" answer
  first (Claude Code 2.1 highlights "No, exit") and checks that Claude goes on; if not, it says so;
- in a terminal: shows you the question and asks `Trust this folder in Claude Code and start the run? [y/N]`;
- otherwise (e.g. `/start` from the dashboard): leaves the question open and tells you so. Answer it in the dashboard (`↑`/`↓` and `Enter` on an empty line go to the question); the watchdog also notifies you while Claude waits.

`pawl start` in a folder that is not a Git repo yet runs `git init -b main` there and makes an empty first
commit (`chore: init`), so a run can start in a new, empty folder.

pawl only reads Claude Code's saved trust (`~/.claude.json`), it never writes it. If Claude Code ends
right away (for example after "No, exit"), the run shows as crashed with the reason, the watchdog notifies
you, and Claude's last screen is kept in `state/<run>/claude-last-screen.txt`.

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
- **Usage limit**: you are told right away, with the reset time if Claude Code shows one. Claude Code does not go on by itself after the reset: a few minutes after the reset time (after an hour if no reset time is shown) the watchdog sends a continuation prompt if the limit is still on screen. If the screen then stays unchanged, you get the usual "Is Claude stuck?" notification after `STALL_MINUTES`.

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
| `allow-protected [name] [--list]` | Show, or allow, the test/check-config changes a run is waiting on (see [Protected files](configuration.md#protected-files-checks-claude-cannot-loosen)) |
| `permissions [repo] [--show]` | Ask (or show) what Claude may do on its own in a repo, see [Permissions](#permissions-asked-once-before-the-run) |
| `attach [name]` | Attach to the tmux session (leave with `Ctrl+Q`) |
| `set reviewer [SLOT] NAME\|LIST` · `set auto-push on\|off` | Change a setting, see [Changing settings](configuration.md#changing-settings) |
| `config [--check [repo]]` | Show the settings files and their values, or check them (file and line of every mistake) |
| `test-notify` | Send a test notification |
| `ntfy-topic` | Show the subscription topic for the ntfy app |
| `doctor` | Check requirements, the Claude Code version, your settings, and whether a newer pawl exists |
| `clean [--older-than 30d] [--dry-run]` | Remove the state of runs that ended long ago (never a running one) |
| `update-check [--force]` | Look for a newer pawl release now |
| `version` · `help [command]` | Version and commit (and the update command when a newer release exists); help, or the details of one command |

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
| "usage limit" | The usage limit is on screen; says when it resets and when pawl sends a continuation prompt |
| "crashed" | Claude Code exited with an error code |
| "Looks finished: checks passed and no change for N min. … Stop it with: pawl stop …" | No screen change for `STALL_MINUTES` (default 25) and the checks passed for the current repo state; includes the review result |
| "No screen change for N min. Is Claude stuck?" | No screen change for `STALL_MINUTES` otherwise |
| "Session ended." | The tmux session ended without `pawl stop` (e.g. `/exit`) |

Each stall message is sent once until the screen changes again.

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

CI runs the smoke tests on Linux and macOS (with the system Bash 3.2) and checks that `tui/dist/` matches `tui/src/`. See [CONTRIBUTING.md](../CONTRIBUTING.md).
