# Changelog

## Unreleased

## [0.9.0](https://github.com/ayhancolakoglu/pawl/compare/v0.8.0...v0.9.0) (2026-12-17)

### Highlights

- **Claude Code as a reviewer**: `REVIEWER=claude` (also `--reviewer claude`, `/reviewer claude`, or in a
  list such as `claude,codex`) has a separate, headless Claude Code review the diff, with no tools and no
  access to the repo, like `agy` and `codex`.
- **`pawl init` asks for the reviewer and auto-push** before the run starts and keeps them as the folder's
  defaults; the start command it prints no longer replaces them with `--reviewer both`.


### Features

* **init:** ask for the reviewer and auto-push, add claude as a reviewer ([#56](https://github.com/ayhancolakoglu/pawl/issues/56)) ([470663c](https://github.com/ayhancolakoglu/pawl/commit/470663c360261d03900aeee90564666eac6418c5))

## [0.8.0](https://github.com/ayhancolakoglu/pawl/compare/v0.7.1...v0.8.0) (2026-12-16)

### Highlights

- **Start the run right after planning**: `pawl init` (and `/init` in the dashboard) asks
  `Start the autonomous run now?` once the plan is written, starts it on `docs/PLAN.md` and, from the
  dashboard, opens the run there. `--start` and `--no-start` decide without asking.


### Features

* **init:** offer to start the run right after planning ([#53](https://github.com/ayhancolakoglu/pawl/issues/53)) ([9f94b58](https://github.com/ayhancolakoglu/pawl/commit/9f94b58d6236311165e71e35a23480e44dc60b0f))

## [0.7.1](https://github.com/ayhancolakoglu/pawl/compare/v0.7.0...v0.7.1) (2026-12-16)

### Highlights

- **`pawl start --trust` and "y" at the trust question work with Claude Code 2.1**: pawl pressed Enter,
  but Claude Code 2.1 highlights "No, exit", so Claude ended and the log still said "accepted". pawl now
  moves to "Yes, I trust this folder", checks that Claude goes on, and says so if it does not.
- **A Claude Code that ends right away shows as crashed, with the reason**: the run no longer stays
  "working" or "waiting for input?" (the dashboard sent keys to the closed Claude), the watchdog notifies
  even when the window closed before it looked, and Claude's last screen is kept in the run's state folder.
- **A run's git always works in its own repository**: a `GIT_DIR` or `GIT_WORK_TREE` left in tmux's
  environment (for example by a git hook that started the tmux server) is dropped before Claude starts.
  The trust question at `pawl start` now says plainly that you type y or n.
- **`~` in paths works from the dashboard**: `/init ~/Projects/x` created `./~/Projects/x`; `pawl init`
  and `pawl start` now read `~` and `~/...` as your home folder.
- **`pawl start` in a new, empty folder**: a folder that is not a Git repo yet is made one (branch `main`,
  an empty first commit `chore: init`) instead of stopping with "is not a Git repo".
- **`pawl init "an idea"` without a folder** no longer creates a folder named after the idea: it says to
  give the folder first (`pawl init <folder> "an idea"`).
- Development: trial of CodeRabbit as an extra AI reviewer on pull requests (`.coderabbit.yaml`). It only
  comments, reviews against the rules in AGENTS.md, skips release PRs and is not a required check.
- Development: `tests/smoke.sh` and `tests/tooling.sh` ignore the `GIT_DIR` that git hands a hook. Run as
  the pre-push hook from a git worktree, they used to make their test commits and pushes in the
  developer's own repository.
- **Usage limit no longer ends in a silent wait**: Claude Code does not go on by itself after the
  reset, so the watchdog now sends a continuation prompt a few minutes after the reset time (after an
  hour if none is shown) and raises the usual stall alarm if the run still does not move.
  The reset time stays right across a daylight saving change, no prompt is sent while a stop after the
  milestone is pending, and the stall alarm counts from the prompt.
- **One watchdog per run**: starting a run again soon after its tmux session ended (a crash, a closed
  window) left the old watchdog running next to the new one, so notifications such as "Looks finished"
  came twice. `pawl start` now ends the old watchdog first, and a lock keeps a second one from running.
- Development: every pull request gets an independent review by codex on the filtered diff (the same
  filter and verdict as a run's second reviewer), posted as a comment; `CODEOWNERS` marks the files
  that decide how pawl checks work.
- Reviewers always get a plain text diff, so a `.gitattributes` that marks files as binary cannot hide
  changes from them, and a diff cut at 100 KB is now said to the reviewer and in `review.md`.
- Secret files whose names git quotes (a quote, tab or newline in the path) are now filtered out of
  the reviewers' diff too; before, such a file reached the reviewer.


### Bug Fixes

* **scripts:** read old runs' end state from pawl's own event lines ([#50](https://github.com/ayhancolakoglu/pawl/issues/50)) ([7387089](https://github.com/ayhancolakoglu/pawl/commit/7387089de626c2ec86df574aa3467c31975861a8))
* **start:** choose Yes in Claude Code 2.1's folder trust dialog ([#51](https://github.com/ayhancolakoglu/pawl/issues/51)) ([69520e3](https://github.com/ayhancolakoglu/pawl/commit/69520e3682a897fc545315c9100b3c6838341515))
* **tests:** keep a git hook's GIT_DIR away from the test repos ([#35](https://github.com/ayhancolakoglu/pawl/issues/35)) ([ee05e3f](https://github.com/ayhancolakoglu/pawl/commit/ee05e3f36c05fc502c548ef19d72946b851bd39c))
* **watchdog:** never run two watchdogs for one run ([#43](https://github.com/ayhancolakoglu/pawl/issues/43)) ([a59739b](https://github.com/ayhancolakoglu/pawl/commit/a59739b853768fff7b1637cef41490393409ad76))
* **watchdog:** review findings for the usage limit wake-up ([#48](https://github.com/ayhancolakoglu/pawl/issues/48)) ([e081723](https://github.com/ayhancolakoglu/pawl/commit/e081723ee487cfa3c1713b348ab6c5638af44dc2))
* **watchdog:** wake the run after a usage limit, no silent wait ([#42](https://github.com/ayhancolakoglu/pawl/issues/42)) ([60145de](https://github.com/ayhancolakoglu/pawl/commit/60145decb00d01607d0733ff12c3696026ee3307))


### Documentation

* add the process review ([#41](https://github.com/ayhancolakoglu/pawl/issues/41)) ([adb56cd](https://github.com/ayhancolakoglu/pawl/commit/adb56cdd7016ef7674adbc1d6e353b7251649fe2))
* add why and definition of done to AGENTS.md ([#37](https://github.com/ayhancolakoglu/pawl/issues/37)) ([1900488](https://github.com/ayhancolakoglu/pawl/commit/190048854df40983debc3d2a7383777cb8863479))
* address review findings in dogfooding.md and the process review ([#49](https://github.com/ayhancolakoglu/pawl/issues/49)) ([d18ddcc](https://github.com/ayhancolakoglu/pawl/commit/d18ddcc99c89f2aa4d8e15f92880621de4060c78))
* correct the roadmap status to 0.7.0 ([#38](https://github.com/ayhancolakoglu/pawl/issues/38)) ([36d64b4](https://github.com/ayhancolakoglu/pawl/commit/36d64b4ea1c12ca2ad1a19d71c93f21f191fef51))
* describe dogfooding pawl with pawl and the run log analysis ([#40](https://github.com/ayhancolakoglu/pawl/issues/40)) ([b6c4ba7](https://github.com/ayhancolakoglu/pawl/commit/b6c4ba7b9a15093f1069649f8d28dd8e64baa6ba))

## [0.7.0](https://github.com/ayhancolakoglu/pawl/compare/v0.6.0...v0.7.0) (2026-12-14)

### Highlights

- **Homebrew** (roadmap block 7): `brew install ayhancolakoglu/tap/pawl`, updates with `brew upgrade pawl`.
  A Homebrew install sets up `~/.pawl/config.env` on its first command; runs keep working across
  upgrades because their hooks use the stable `opt/pawl` path.
- **Release archive**: every release has `pawl-X.Y.Z.tar.gz` with its `.sha256` (the scripts, the
  prebuilt dashboard, docs), for installs without Git or Homebrew (`./install.sh` inside).
- `pawl version` prints the commit as well (`pawl 0.7.0 (abc1234)`); the update notice gives the
  update command for your kind of install (Homebrew, git checkout or archive). `pawl doctor` shows how
  pawl is installed instead of the unused `~/.pawl/hook-settings.json`.
- **Upgrade note:** nothing to do for existing installs; `config.env` and `state/` are unchanged.


### Features

* Homebrew tap, release archive, version with commit ([#33](https://github.com/ayhancolakoglu/pawl/issues/33)) ([83f2d01](https://github.com/ayhancolakoglu/pawl/commit/83f2d019b49470ba785762dd2a32a22eb9f1045d))

## [0.6.0](https://github.com/ayhancolakoglu/pawl/compare/v0.5.1...v0.6.0) (2026-12-14)

### Highlights

- **Documentation split** (roadmap block 6): the README is a short overview and quick start; the details
  are in `docs/` (usage, dashboard, configuration, security, troubleshooting). `docs/interface.md`
  describes SemVer, what is stable from 1.0 and how anything is removed (a deprecation warning for one
  minor release first). `SECURITY.md` explains private vulnerability reporting. CI checks the links
  between the pages and that the command table matches `pawl help`.
- **Linux on par with macOS** (roadmap block 5): desktop notifications through `notify-send` (messages
  that need you stay on screen), install hints for the system's package manager instead of Homebrew only,
  `install.sh` puts `~/.local/bin` on PATH for bash as well as zsh and makes the ntfy topic without
  `openssl` if needed. The README lists the tested platforms and what each needs.


### Features

* Linux on par with macOS (notify-send, install hints, bash PATH) ([#28](https://github.com/ayhancolakoglu/pawl/issues/28)) ([5029710](https://github.com/ayhancolakoglu/pawl/commit/5029710c4d25ba5216e2c1f4572cb6858fcec851))


### Documentation

* add CLAUDE.md and AGENTS.md for coding agents ([#31](https://github.com/ayhancolakoglu/pawl/issues/31)) ([05cb2f9](https://github.com/ayhancolakoglu/pawl/commit/05cb2f9872874d48c4e27e0871553ee8ac81b7b7))
* split README into docs/, add SECURITY.md and stable interface ([#32](https://github.com/ayhancolakoglu/pawl/issues/32)) ([260dc42](https://github.com/ayhancolakoglu/pawl/commit/260dc42d0eb9a9e05c53171248d5b5f77cb255c6))

## [0.5.1](https://github.com/ayhancolakoglu/pawl/compare/v0.5.0...v0.5.1) (2026-12-14)


### Bug Fixes

* never show an older release than the installed one as newest ([#26](https://github.com/ayhancolakoglu/pawl/issues/26)) ([896f8f3](https://github.com/ayhancolakoglu/pawl/commit/896f8f3250c6c8c1481ff01d2ccfb51959f40e7e))

## [0.5.0](https://github.com/ayhancolakoglu/pawl/compare/v0.4.0...v0.5.0) (2026-12-14)

### Highlights

- **Robustness and housekeeping** (roadmap block 4):
  - `pawl config --check [repo]` checks every settings file and names file and line of each mistake;
    `start` refuses to run with one, `doctor` shows it.
  - `doctor` checks the Claude Code version (2.1.139 or newer, for `/goal`); `start` refuses an older one.
  - The watchdog's screen patterns live in `lib.sh` and are tested against captured screens in
    `tests/screens/`.
  - `pawl clean [--older-than 30d] [--dry-run]` removes the state of runs that ended long ago. The
    watchdog keeps its logs and `review.log` below 1 MB. A run name used before for another repo moves
    the old state aside and says so.
  - A second run on a repo that already has one is refused (they would share the working tree).
- **Update notice**: pawl looks for a newer release at most once a day and says so in the dashboard,
  `doctor`, `status` and `version`; `pawl update-check` checks now. `UPDATE_CHECK=0` turns it off.


### Features

* config check, Claude Code version check, clean, update notice ([#24](https://github.com/ayhancolakoglu/pawl/issues/24)) ([364bfb8](https://github.com/ayhancolakoglu/pawl/commit/364bfb81f61abf714bdbe4f76e47f690f3beb960))

## [0.4.0](https://github.com/ayhancolakoglu/pawl/compare/v0.3.0...v0.4.0) (2026-12-14)

### Highlights

- **Versioning for contributors**: one version source (`VERSION`, read by `pawl version` and the
  dashboard), releases through a release pull request (release-please), Conventional Commits checked
  on pull request titles, and Git hooks with lefthook. See CONTRIBUTING.
- **No silent hangs** (roadmap block 3):
  - **Permissions asked before the run.** `init`, and `start` in a terminal for a repo without saved
    answers, ask four questions (packages, network, commands always allowed, off-limit paths). The
    answers live in `~/.pawl/repos/<folder>.env` and become Claude Code allow/deny rules in the run's own
    settings file. Always denied: force push, `sudo`, edits to pawl's settings and run state.
    `pawl permissions [repo] [--show]`.
  - **Notification hook**: when Claude Code asks for a permission or shows a question, you are told right
    away ("pawl: needs you").
  - **Dialogs**: harmless popups are closed with Esc and notified once (`AUTO_DISMISS=1`, default);
    access questions are never answered and notified right away; the usage limit is notified with its
    reset time.
  - **Run states** in `status` and the dashboard: working, waiting for you, usage limit, looks finished,
    stopped, crashed (Claude Code exited with an error, notified), ended.
- **Fix: runs exited at start with newer Claude Code.** Claude Code now asks whether to trust a folder
  added with `--add-dir` and exits when the answer is "No" or missing. `start` no longer passes
  `--add-dir`; Claude may write to `state/<session>/notes/` through an `Edit(...)` allow rule in the
  run's own settings file. Nothing is written to `~/.claude.json`.
- **Answer Claude's dialogs from the dashboard.** While Claude shows a dialog and the line is empty,
  `↑`/`↓`, `Enter` and `Esc` go to the dialog, so choosing "Yes"/"No" needs no attach.
- **`Ctrl+Q` leaves an attached run** (back to the dashboard or the shell; the run keeps going), shown in
  the run's tmux status line. The binding only acts in `pawl-`/`ac-` sessions and is not set if you bound
  `Ctrl+Q` yourself. The watchdog also notifies when Claude asks whether to trust a folder.
- **Time budget of the Stop hook** (roadmap block 2): `HOOK_TIMEOUT` (default 1800 s) is written into
  each run's own hook settings at start. Several reviewers run in parallel, so `REVIEW_TIMEOUT` counts
  once. `CI_TIMEOUT` (default 900 s) bounds the wait for CI; a run still going is "pushed, CI not
  confirmed", never a pass. Reviewers and CI never wait past the time the hook has left. `start` and
  `doctor` warn when one stop can exceed `HOOK_TIMEOUT`. A stop killed by the timeout is reported as
  "check aborted" (notification, `status`, dashboard) and never counted as passed.
- **Protected files** (roadmap block 1): every check compares tests and check configs with the start of
  the run. A deleted test, a new skip/only marker, a changed check config (lint, type, test, coverage,
  CI workflows), changed check scripts/sections in `package.json`, `pyproject.toml`, `setup.cfg` or
  `Cargo.toml`, or anything in `.claude/` or `.pawl.env` fails the check until you allow it with
  `pawl allow-protected` or `/allow`; you are notified right away. Other test changes are reported.
  The reviewers get the list to judge, the notification counts them. `PROTECTED_MODE=block|report|off`,
  `PROTECTED_REGEX`.
- `~/.pawl/repos/<folder>.env` is frozen at start like `.pawl.env`; change a running run with `pawl set`.
- The run rules tell Claude not to weaken checks; `status` and the dashboard say when a run waits for
  your approval.
- Logo and icon (`docs/assets/`), tagline "Your watchdog for autonomous coding", brand green in the
  dashboard, the diagram and the screenshot, and a social preview image for GitHub.
- README: Security section says what Claude can write, what the hook reads and what leaves the machine.
- Fixes from a code review:
  - Run names are matched exactly in tmux. Before, `pawl stop app` could stop a running `pawl-app2`,
    `pawl start` refused a repo `app` while `app2` ran, and a watchdog could type into another run.
  - Protected files: moving a test or a check config away (rename), removing a test from Git while
    keeping it on disk, a new check config such as `pytest.ini` in a project that already has checks,
    and `collect_ignore` in `conftest.py` now block. An approval of `package.json`/`pyproject.toml`
    covers its check settings, so adding a dependency later needs no new approval.
  - A check that ran at the start keeps running even if its trigger (ruff in `pyproject.toml`, the
    `test` script) is removed.
  - Auto-push pushes to the branch of the same name (`HEAD:refs/heads/<branch>`), never to the
    upstream, so a branch created from `origin/main` can no longer update `main`.
  - A new run is always `pawl-<name>`, also for repos that had an `ac-<name>` run before the rename.
  - Dashboard: `/reviewer agy` + Enter set `agy,codex` (the first longer menu entry); a typed value now
    runs as typed unless you pick another entry with the arrow keys.
  - The hook path is quoted (home folders with spaces); `install.sh` says when `~/.auto-claude` and
    `~/.pawl` both exist.


### Features

* ask permissions before the run, handle dialogs, show run states (block 3) ([e1b109d](https://github.com/ayhancolakoglu/pawl/commit/e1b109de6560d2c263ffd2953ee0a1ea968ccd8d))

## 0.3.0

- Renamed to **pawl**. The `auto-claude` command still works (it forwards to `pawl`), as do
  `~/.auto-claude`, `.auto-claude.env` and runs named `ac-…`; `./install.sh` moves your settings
  to `~/.pawl`.
- Workspace trust: `pawl start` notices Claude Code's "Do you trust this folder?" question and asks
  you in the terminal, or answers it with `--trust`. It is never accepted silently.
- `/goal` without a condition shows the run's goal; `pawl status` and `pawl ui --status` show it too.
- Enter on an empty prompt line opens the selected run in the run list, and answers a dialog that
  Claude is showing in the dashboard.
- The run rules tell Claude to commit each finished step; `status` says when auto-push is on but the
  repo has no remote; `codex` reviews run with `approval_policy=never`.
- Dashboard: command menu keeps the descriptions aligned for long commands.
- Docs: dashboard screenshot, a "How it works" diagram that also shows in the GitHub app, roadmap to 1.0 (`docs/ROADMAP.md`) and a Known limitations section.

## 0.2.0

- Dashboard prompt: type to message Claude, `/commands` with a completion menu (`/reviewer`,
  `/auto-push`, `/stop`, `/goal`, `/send`, `/attach`, `/start`, `/init`, `/status`, `/settings`,
  `/doctor`, `/sessions`, `/help`, `/quit`). No more mode keys; `//cmd` passes Claude's own commands.
- `auto-claude` without a command opens the dashboard; the run list can start and plan runs.
- Reviewers as an ordered list (`agy,codex`, `codex,agy`) with slots (`/reviewer 2 codex`).
- `auto-claude set reviewer|auto-push` for the running run, a repo or the global default; `config`,
  `send`, `version`, `help <command>`; `start` defaults to the current folder.
- Settings changed during a run apply from its next check on; a reviewer change reviews again.
- `install.sh --uninstall`; CI (smoke tests on Linux and macOS with Bash 3.2, ShellCheck, dashboard
  build check); CONTRIBUTING.md.

## 0.1.0

- `init`, `start`, `stop [--after-milestone]`, `attach`, `status`, `doctor`, Stop hook with checks,
  reviewers and push/CI, watchdog, notifications, dashboard `auto-claude ui`.
