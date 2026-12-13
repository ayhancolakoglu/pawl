# Contributing to auto-claude

Thanks for helping. auto-claude is small on purpose: a few Bash scripts and a prebuilt Ink dashboard.
Issues and pull requests are welcome.

## Ground rules

- **Bash 3.2.** macOS ships Bash 3.2, so the scripts must run with it: no associative arrays, no
  `${var,,}`, no `mapfile`/`readarray`, no `&>>`, and empty arrays need `${a[@]+"${a[@]}"}` under `set -u`.
- **macOS and Linux.** Use what both have (`perl` instead of `timeout`, `shasum` with a `sha1sum`
  fallback, `stat -f` / `stat -c`). `tests/smoke.sh` runs on both in CI.
- **English** in code, comments, messages and docs.
- **Never weaken the checks from inside a run.** Claude must not be able to change how its own work is
  checked (frozen `.auto-claude.env`, `--add-dir` only for `notes/`). Keep it that way.
- **Privacy.** Notifications carry short status text only; reviewers get the filtered diff only;
  nothing logs tokens or file contents of forbidden files.

## Setup

```bash
git clone https://github.com/ayhancolakoglu/auto-claude.git
cd auto-claude
./install.sh --no-topic       # symlinks, so your checkout is what runs
bash tests/smoke.sh           # needs git, perl, tmux; node 20+ for the dashboard tests
```

The smoke tests use a temporary `AC_HOME` and stub `claude`/`agy`/`codex` binaries: they never start a
real Claude run or call a reviewer.

## The dashboard (`tui/`)

TypeScript + [Ink](https://github.com/vadimdemedes/ink). The bundle `tui/dist/auto-claude-ui.mjs` is
committed so users need only Node, no `npm install`. After changing `tui/src/`:

```bash
cd tui
npm ci
npm run build     # type check + bundle
```

and commit `tui/dist/` together with the source. CI fails if they don't match.

- `src/state.ts` reads the run's files in `~/.auto-claude/state/<session>/`
- `src/commands.ts` the slash commands (settings and stop go through the `auto-claude` CLI)
- `src/prompt.tsx` the command line and completion menu
- `src/App.tsx` the dashboard and the run list, `src/main.tsx` the entry point and options

A new slash command goes into `COMMANDS` in `commands.ts`; give it a smoke test via
`auto-claude ui <run> --exec "/yourcommand"`.

## Before you open a pull request

- `bash tests/smoke.sh` passes, with a test for what you changed
- `shellcheck -S warning -s bash auto-claude *.sh` is clean
- README (and `auto-claude help` / `help <command>`) describe user-visible changes; add a line to
  `CHANGELOG.md`

## Reporting a security issue

Please don't open a public issue for something that could leak secrets or let a run escape its checks.
Use GitHub's private vulnerability reporting on this repository instead.
