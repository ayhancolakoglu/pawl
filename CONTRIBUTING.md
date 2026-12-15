# Contributing to pawl

Thanks for helping. pawl is small on purpose: a few Bash scripts and a prebuilt Ink dashboard.
Issues and pull requests are welcome.

## Ground rules

- **Bash 3.2.** macOS ships Bash 3.2, so the scripts must run with it: no associative arrays, no
  `${var,,}`, no `mapfile`/`readarray`, no `&>>`, and empty arrays need `${a[@]+"${a[@]}"}` under `set -u`.
- **macOS and Linux.** Use what both have (`perl` instead of `timeout`, `shasum` with a `sha1sum`
  fallback, `stat -f` / `stat -c`). `tests/smoke.sh` runs on both in CI. On macOS only when the pull
  request touches code, tests, the dashboard or workflows (`scripts/ci-changes.sh` decides); docs-only and
  release pull requests skip it there, and a new push cancels the run of the previous one.
- **English** in code, comments, messages and docs.
- **Never weaken the checks from inside a run.** Claude must not be able to change how its own work is
  checked (frozen `.pawl.env`, write access outside the repo only for `notes/`, through an allow rule in the run's settings). Keep it that way.
- **Privacy.** Notifications carry short status text only; reviewers get the filtered diff only;
  nothing logs tokens or file contents of forbidden files.

## Setup

```bash
git clone https://github.com/ayhancolakoglu/pawl.git
cd pawl
./install.sh --no-topic       # symlinks, so your checkout is what runs
bash tests/smoke.sh           # needs git, perl, tmux; node 20+ for the dashboard tests
```

Git hooks run the checks before you commit and push. They use [lefthook](https://lefthook.dev), one
binary, no Node in the repo root:

```bash
brew install lefthook         # Linux: see https://lefthook.dev/installation/
lefthook install              # once per clone
```

| Hook | Runs |
|---|---|
| pre-commit | ShellCheck and `bash -n` on staged scripts; rebuilds `tui/dist` when `tui/` changed and fails if the staged bundle differs |
| commit-msg | `scripts/check-commit-msg.sh` (format below) |
| pre-push | `tests/tooling.sh` and `tests/smoke.sh` (about a minute) |

`LEFTHOOK=0 git commit ...` skips them once; CI runs the same checks anyway.

To let pawl work on pawl itself (in a separate worktree, never the installed checkout) and to feed what
real runs went through back into the tests, see [docs/dogfooding.md](docs/dogfooding.md).

The smoke tests use a temporary `AC_HOME` and stub `claude`/`agy`/`codex` binaries: they never start a
real Claude run or call a reviewer.

## The CLI (`pawl`, `cli/`)

`pawl` itself only finds its folder, loads `lib.sh` (shared with the hooks) and the files in `cli/`,
and dispatches the command. Each file in `cli/` holds one area and defines functions only:

- `help.sh` the overview and `pawl help <command>`
- `sessions.sh` finding runs: session names, a run's repo and effective settings, process trees
- `start.sh` `pawl start` (with folder trust and the Ctrl+Q key)
- `watch.sh` `attach`, `ui`, `status`, `send`
- `settings.sh` `set`, `config` · `permissions.sh` `permissions`, `allow-protected`
- `stop.sh`, `doctor.sh`, `init.sh` the commands of the same name

A new command gets a `cmd_<name>` function in the matching file (or a new file added to the list in
`pawl`) and a line in the `case` at the end of `pawl`.

## The dashboard (`tui/`)

TypeScript + [Ink](https://github.com/vadimdemedes/ink). The bundle `tui/dist/pawl-ui.mjs` is
committed so users need only Node, no `npm install`. After changing `tui/src/`:

```bash
cd tui
npm ci
npm run build     # type check + bundle
```

and commit `tui/dist/` together with the source. CI fails if they don't match.

- `src/state.ts` reads the run's files in `~/.pawl/state/<session>/`
- `src/commands.ts` the slash commands (settings and stop go through the `pawl` CLI)
- `src/prompt.tsx` the command line and completion menu
- `src/Dashboard.tsx` the dashboard for one run, `src/SessionPicker.tsx` the run list
- `src/ui/` the dashboard's parts: `StatusBar.tsx`, `tabs.tsx` (tabs, scroll view, tab contents),
  `tone.tsx` (status colours and badges), `format.ts` (time and wrapping helpers)
- `src/main.tsx` the entry point and options, `src/exit.ts` what the UI hands back to it on exit

A new slash command goes into `COMMANDS` in `commands.ts`; give it a smoke test via
`pawl ui <run> --exec "/yourcommand"`.

## Commit messages and pull request titles

[Conventional Commits](https://www.conventionalcommits.org): `<type>[(scope)][!]: <subject>`, first
line at most 72 characters, no full stop, imperative mood.

```
feat(ui): answer Claude's dialogs from the dashboard
fix(watchdog): notice the folder trust question
docs: describe the release process
feat!: drop the auto-claude command
```

| Type | Use for | Release |
|---|---|---|
| `feat` | something new for users | minor |
| `fix` | a bug fix | patch |
| `perf` | faster, same behaviour | patch |
| `docs` | documentation only | listed, no release on its own |
| `refactor`, `test`, `build`, `ci`, `chore`, `style` | everything else | not listed |
| `revert` | undoing an earlier commit | patch |

`!` after the type, or a `BREAKING CHANGE:` footer, marks a breaking change (a major release from 1.0;
before 1.0 a minor). Scopes are optional and lower case: `ui`, `watchdog`, `hook`, `review`,
`verify`, `install`, `cli`, `readme`.

**Pull requests are squash-merged** (the repository allows nothing else), and the **pull request title
becomes the one commit on `main`**. So the title is what counts: CI checks it with the same script
(`PR title` workflow). Commits inside a pull request should follow the format too (the commit-msg
hook checks them), but they don't reach `main`.

## Releases

Versions follow [SemVer](https://semver.org); the version lives only in `VERSION`.
[release-please](https://github.com/googleapis/release-please) reads the commits on `main` and keeps one
pull request open, `chore: release x.y.z`, that bumps `VERSION` and adds the new section to
`CHANGELOG.md`. Nothing is tagged or published until a maintainer merges that pull request; merging it
creates the tag `vX.Y.Z` and the GitHub release with the same CHANGELOG section as notes.

- **`## Unreleased` in `CHANGELOG.md` is written by hand**: a line or two per user-visible change, for
  users. The release workflow moves it into the release as "Highlights", above the generated commit
  list. Edit the release pull request to polish the notes before merging.
- A different version than the commits suggest: add a `Release-As: 1.0.0` footer to a commit on `main`
  (for example in the squash commit's description).
- **Upgrade notes**: a change that touches `config.env` (a key renamed, removed or with a new meaning)
  or the layout of `~/.pawl/state/` gets a line starting with `**Upgrade note:**` under `## Unreleased`
  that says what users have to do, or that nothing is needed.
- Don't edit `VERSION`, `.release-please-manifest.json` or release headings in `CHANGELOG.md` by hand.

Merging the release pull request also builds `pawl-X.Y.Z.tar.gz` (`scripts/build-release.sh`: the
files needed to run pawl plus `COMMIT`), attaches it and its `.sha256` to the release, and writes
`Formula/pawl.rb` in [ayhancolakoglu/homebrew-tap](https://github.com/ayhancolakoglu/homebrew-tap)
(`scripts/homebrew-formula.sh`). Homebrew installs set `INSTALL_SOURCE` next to the scripts, so pawl
uses the stable `opt/pawl/libexec` path and creates `~/.pawl/config.env` on first use.

### Release token

GitHub starts no workflows for a pull request that a workflow opened with its built-in
`GITHUB_TOKEN`. The release pull request would then never get its required checks and could only be
merged with a bypass. So the release workflow uses the repository secret `RELEASE_TOKEN` when it is
set:

1. GitHub → Settings → Developer settings → Personal access tokens → **Fine-grained tokens** →
   Generate new token. Name `pawl release-please`, the longest expiration you accept, resource owner
   your account, **Only select repositories**: `pawl` and `homebrew-tap`.
2. Repository permissions: **Contents: Read and write**, **Pull requests: Read and write** (Metadata:
   read-only is added by itself). Nothing else.
3. In `pawl`: Settings → Secrets and variables → Actions → New repository secret, name
   `RELEASE_TOKEN`, value the token.

The release pull request and its commits are then authored with that token and run CI. Without the
secret, the workflow warns and falls back to `GITHUB_TOKEN` (no CI on the release pull request, no
Homebrew update). When the token expires, the release job fails: create a new one and replace the
secret.

## Before you open a pull request

- `bash tests/smoke.sh` passes, with a test for what you changed (`bash tests/tooling.sh` for
  `scripts/`)
- `shellcheck -S warning -s bash pawl *.sh cli/*.sh scripts/*.sh` is clean (the pre-commit hook runs it).
  CI uses ShellCheck **0.12.0**; use the same version locally (`shellcheck --version`), since newer
  versions add checks
- The title follows Conventional Commits (see above)
- `pawl help` / `help <command>` and the page in `docs/` describe user-visible changes (the README
  stays a short overview); a new command also goes into the table in `docs/usage.md` (CI checks that
  it matches `pawl help`, and that links between the docs resolve: `python3 scripts/check-doc-links.py`).
  Add a line under `## Unreleased` in `CHANGELOG.md`. Changes to anything listed in
  [docs/interface.md](docs/interface.md) follow its deprecation rules.

## Review

Every pull request from a branch of this repository gets an independent review: the `Independent
review` workflow (`pull_request_target`, so the workflow and scripts of the base branch run) calls `scripts/pr-review.sh` with codex on the pull request's diff, filtered like a
run's second reviewer (no secret or forbidden files), and posts the result as one comment that is
updated on every push. The scripts and the API key (`OPENAI_API_KEY` secret) come from the base branch;
nothing from the pull request runs there, and pull requests from forks are skipped. Only pawl's
built-in secret and forbidden-file rules apply there (a repository's own `FORBIDDEN_REGEX` from
`.pawl.env` or `~/.pawl/repos/` is not read). The review is
advisory: answer its findings in the pull request (fix them or say why not). `.github/CODEOWNERS` names
the files that decide how pawl checks work (the hook, `verify.sh`, `review.sh`, `lib.sh`, `tests/`,
`scripts/`, `.github/`, `.claude/`).

## Reporting a security issue

Please don't open a public issue for something that could leak secrets or let a run escape its checks.
Use GitHub's private vulnerability reporting on this repository instead (see [SECURITY.md](SECURITY.md)).
