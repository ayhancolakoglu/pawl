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

> Independent community project, not affiliated with Anthropic, OpenAI or Google. Use at your own risk (see [Security & privacy](docs/security.md)).
>
> Formerly **auto-claude**. The old command, `~/.auto-claude`, `.auto-claude.env` and runs named `ac-…` keep working; `./install.sh` moves your settings to `~/.pawl`.

## What it does

| Component | Role |
|---|---|
| `pawl` | Starts Claude Code inside a `tmux` session (wrapped in `caffeinate` on macOS or `systemd-inhibit` on Linux so the machine stays awake) and sets a goal via `/goal`. |
| `stop-hook.sh` + `verify.sh` | Before Claude is allowed to finish, checks run (lint, types, tests, forbidden-file check). If they fail, Claude gets the error back and keeps working. |
| `review.sh` | Optional: `agy`, `codex` and/or a separate Claude Code (`claude`) review the diff as an independent, read-only second opinion. |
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

**Homebrew** (macOS, Linux):

```bash
brew install ayhancolakoglu/tap/pawl    # pulls in tmux and node
pawl doctor                             # checks requirements, creates ~/.pawl/config.env
```

Update with `brew upgrade pawl`.

**Git checkout** (to follow `main` or to contribute):

```bash
git clone https://github.com/ayhancolakoglu/pawl.git ~/Projects/pawl
cd ~/Projects/pawl
./install.sh          # creates symlinks in ~/.pawl and ~/.local/bin
pawl doctor    # checks requirements
```

`install.sh` is idempotent, never overwrites your `config.env`, and generates a random ntfy topic on first run (`--no-topic` disables this). Changes in the Git checkout take effect immediately because everything is symlinked, so **updating is `git pull`**.

**Release archive** (no Git, no Homebrew): download `pawl-X.Y.Z.tar.gz` from the
[latest release](https://github.com/ayhancolakoglu/pawl/releases/latest), check it against the `.sha256`
next to it, unpack it somewhere permanent and run `./install.sh` inside.

`pawl version` prints the version and the commit it was built from. `pawl version` and `pawl doctor`
say when a newer release exists and the update command for your kind of install.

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

## Documentation

| Page | What is in it |
|---|---|
| [Using pawl](docs/usage.md) | `init`, workspace trust, permissions, dialogs and run states, all commands, stopping a run, the watchdog, files |
| [Dashboard](docs/dashboard.md) | `pawl ui`: keys, slash commands, what it changes |
| [Configuration](docs/configuration.md) | settings files and keys, checking and changing settings, what `verify.sh` checks, protected files, reviewers, ntfy |
| [Security & privacy](docs/security.md) | what Claude can write, what pawl does not protect, what leaves the machine |
| [Troubleshooting](docs/troubleshooting.md) | trust question, reviewer not logged in, nothing pushed, a run that looks stuck |
| [Stable interface](docs/interface.md) | SemVer, what stays stable from 1.0, exit codes, how things are removed |
| [Roadmap](docs/ROADMAP.md) | the way to 1.0 |

`pawl help` and `pawl help <command>` describe every command on your machine. Security problems: see [SECURITY.md](SECURITY.md).

## Versioning

pawl uses [Semantic Versioning](https://semver.org); releases come from the pull request titles (Conventional Commits). Until 1.0, minor versions may still change commands or settings, and the [changelog](CHANGELOG.md) says when. What will be stable from 1.0, and how anything is removed (a deprecation warning for one minor release first), is in [docs/interface.md](docs/interface.md).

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

## Uninstall

```bash
brew uninstall pawl               # Homebrew; keeps ~/.pawl
./install.sh --uninstall          # git checkout or archive: removes the symlinks, keeps config.env and state/
rm -r ~/.pawl              # also deletes config.env and state/ (logs, notes)
```

## License

[MIT](LICENSE)
