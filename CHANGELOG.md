# Changelog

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
