# AGENTS.md

Instructions for coding agents (Claude Code, Codex, others) working on this repository. Humans: see
[CONTRIBUTING.md](CONTRIBUTING.md), which has the full rules; this file is the short version plus the
things agents tend to get wrong.

pawl is a Bash toolkit that runs Claude Code in tmux with a check hook, a watchdog and optional second
reviewers, plus a prebuilt Ink dashboard. Code, comments, messages and docs are in English.

## Layout

- `pawl`: dispatcher only. Loads `lib.sh` and `cli/*.sh`, then a `case` calls `cmd_<name>`.
  `auto-claude` is the old name, a thin wrapper around `pawl`.
- `cli/*.sh`: one area per file, functions only (no top-level code). A new command gets a
  `cmd_<name>` in the matching file and a line in the `case` at the end of `pawl`.
- `lib.sh`: shared by the CLI and the hooks (config loading, watchdog screen patterns, version).
- Run machinery: `stop-hook.sh` → `verify.sh` → `review.sh` (agy/codex) → push, `watchdog.sh`,
  `notify.sh`, `notify-hook.sh`. `install.sh` installs symlinks.
- `tui/src/`: the dashboard (TypeScript + Ink). `tui/dist/pawl-ui.mjs` is the committed build.
- `scripts/`: dev and CI tooling (commit message check, CHANGELOG helpers, CI change detection).
- `tests/smoke.sh` (end to end, stub `claude`/`agy`/`codex`, temp `AC_HOME`), `tests/tooling.sh`
  (tests for `scripts/` and the version source), `tests/screens/` (captured screens for the watchdog).

## Hard rules

- **Bash 3.2** (macOS `/bin/bash`): no associative arrays, `${var,,}`, `mapfile`/`readarray`, `&>>`;
  empty arrays as `${a[@]+"${a[@]}"}` under `set -u`. CI runs the smoke tests on macOS with `/bin/bash`.
- **macOS and Linux**: only tools both have (`perl` not `timeout`, `shasum` with `sha1sum` fallback,
  `stat -f` / `stat -c`).
- **ShellCheck 0.12.0**, `shellcheck -S warning -s bash`, must be clean. Under `pipefail` never write
  `cmd | grep -q` (SC2337, and it can fail on SIGPIPE): use `grep -q ... <<<"$x"` or `< <(cmd)`.
- **`tui/dist` must match `tui/src`.** After any change under `tui/` run
  `cd tui && npm ci && npm run build` and commit `tui/dist/` with the source. CI fails otherwise.
- **Security model**: a run must never be able to weaken how its own work is checked (frozen
  `.pawl.env`, writes outside the repo only to the run's `notes/`, filtered diff for reviewers,
  no secrets or forbidden file contents in logs or notifications). Don't loosen any of this.

## Checks before you finish

```bash
bash tests/smoke.sh        # needs git, perl, tmux; node 20+ for the dashboard tests
bash tests/tooling.sh      # when scripts/ or VERSION handling changed
shellcheck -S warning -s bash pawl auto-claude *.sh cli/*.sh scripts/*.sh tests/tooling.sh
```

Add a smoke test for what you change (`tests/tooling.sh` for `scripts/`). New slash commands get a
test via `pawl ui <run> --exec "/cmd"`. lefthook (`lefthook.yml`) runs the same checks as git hooks.

## Commits, pull requests, releases

- **Conventional Commits** for every commit and every PR title: `<type>[(scope)][!]: <subject>`,
  types `feat fix perf refactor docs test build ci chore style revert`, lower-case scope, at most
  72 characters, no full stop. Checked by `scripts/check-commit-msg.sh` (commit-msg hook and CI).
- **Squash merge only**: the PR title becomes the single commit on `main`, so it decides the release.
- **Never bump the version by hand.** It lives only in `VERSION`; release-please changes it,
  `.release-please-manifest.json` and the release headings in `CHANGELOG.md`. You only add a line
  per user-visible change under `## Unreleased` in `CHANGELOG.md`.
- User-visible changes also update README and `pawl help` / `help <command>`.
- `main` has a ruleset with required checks named after CI jobs (`Smoke tests (ubuntu-latest)`,
  `Smoke tests (macos-latest)`, `ShellCheck`, `Dashboard build is up to date`,
  `Conventional Commits title`). Don't rename those jobs; a rename breaks merging until the ruleset
  is updated.
