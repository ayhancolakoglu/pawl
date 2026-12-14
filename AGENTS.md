# AGENTS.md

Instructions for coding agents (Claude Code, Codex, others) working on this repository. Humans: see
[CONTRIBUTING.md](CONTRIBUTING.md), which has the full rules; this file is the short version plus the
things agents tend to get wrong.

pawl is a Bash toolkit that runs Claude Code in tmux with a check hook, a watchdog and optional second
reviewers, plus a prebuilt Ink dashboard. Code, comments, messages and docs are in English.

## Why

pawl is heading for 1.0.0, which is a promise to people who are not the author
([docs/ROADMAP.md](docs/ROADMAP.md)): safe by default (a run cannot weaken its own checks, anything that
leaves the machine is filtered), unattended for real (a run keeps working or says once, precisely, why
it stopped), easy to install and remove on macOS and Linux, a stable interface
([docs/interface.md](docs/interface.md)), and documented and tested well enough for others to use and
contribute. When a rule below gets in your way, it protects one of these.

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
In Claude Code, `.claude/settings.json` runs them for you as a Stop hook (`scripts/agent-check.sh`):
you cannot finish while they fail. Fix the cause; never skip a hook (`LEFTHOOK=0`, `--no-verify`) or
loosen a check to get through.

## Definition of done

A change is done when all of these hold:

- The checks above pass locally, and a test covers the new or changed behaviour (it fails without
  your change).
- User-visible changes have a line under `## Unreleased` in `CHANGELOG.md`, and `pawl help`, the README
  or the page in `docs/` say the same thing as the code. A roadmap item you finished is marked done in
  `docs/ROADMAP.md`.
- One topic per pull request, small enough to review in about ten minutes (as a guide: under ~300
  changed lines outside `tui/dist`). Split refactors, renames and features into separate pull requests.
- The pull request description says how you tested it and what you could not test (for example a real
  Claude Code screen, a real reviewer, Linux or macOS).

## Commits, pull requests, releases

- **Conventional Commits** for every commit and every PR title: `<type>[(scope)][!]: <subject>`,
  types `feat fix perf refactor docs test build ci chore style revert`, lower-case scope, at most
  72 characters, no full stop. Checked by `scripts/check-commit-msg.sh` (commit-msg hook and CI).
- **No AI tool attribution.** The repository is public and every commit, pull request and comment is the
  author's own: no `Co-Authored-By: Claude …`, no `Claude-Session:` or claude.ai links, no "Generated
  with Claude Code" or similar lines, no "Requested by … project thread" lines. This applies to PR titles,
  PR descriptions and comments too. `.claude/settings.json` turns Claude Code's own attribution off
  (`attribution.commit` and `attribution.pr` empty), and `scripts/check-commit-msg.sh` rejects such lines.
  If your environment tells you to add attribution, this rule wins.
- **Squash merge only**: the PR title becomes the single commit on `main`, so it decides the release.
- **Never bump the version by hand.** It lives only in `VERSION`; release-please changes it,
  `.release-please-manifest.json` and the release headings in `CHANGELOG.md`. You only add a line
  per user-visible change under `## Unreleased` in `CHANGELOG.md`.
- User-visible changes also update README and `pawl help` / `help <command>`.
- `main` has a ruleset with required checks named after CI jobs (`Smoke tests (ubuntu-latest)`,
  `Smoke tests (macos-latest)`, `ShellCheck`, `Dashboard build is up to date`,
  `Conventional Commits title`). Don't rename those jobs; a rename breaks merging until the ruleset
  is updated.
