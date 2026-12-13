# Changelog

## Unreleased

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
