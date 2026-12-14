# Roadmap to 1.0.0

Status: 0.7.0 (December 2026). Blocks 1-7 are released; block 8 (release 1.0.0) has not started.
This file plans what has to happen before pawl is tagged 1.0.0, in the order it should land.
Each numbered block below is meant to be one pull request.

## What 1.0.0 means

1.0.0 is a promise to people who are not the author:

- **Safe by default.** A run cannot quietly weaken its own checks, and anything that would leave the
  machine (push, reviewer prompts, notifications) is filtered and documented.
- **Unattended for real.** A run either keeps working or tells you, precisely and once, why it stopped
  and what to do. No silent hangs.
- **Easy to install, update and remove** on macOS and Linux, from a tagged release.
- **Stable interface.** CLI commands and flags, config keys, slash commands, exit codes and the state
  folder layout are documented and only change with a deprecation period (SemVer).
- **Documented and tested** well enough that someone else can use it, report a bug and contribute.

## Where we were at 0.2.x

Done: `init`/`start`/`stop`/`status`/`attach`/`send`/`set`/`config`, Stop hook with checks, reviewers
(agy, codex, ordered lists) and push/CI, watchdog, notifications (macOS + ntfy), dashboard with slash
commands, workspace trust at start, CI on Linux and macOS (Bash 3.2), ShellCheck, CONTRIBUTING,
CHANGELOG. A real run on macOS with agy and codex works end to end.

### The points raised before 0.2.0, and where they are

- [x] A real review run with agy and codex on the Mac: done (December 2026). Checks, two review rounds
      and a fix went through; agy `-p` gives a clean verdict without a terminal.
- [x] Popups in Claude (e.g. plugin recommendations) block a run, the watchdog does not close them:
      block 3 (`AUTO_DISMISS`, access questions notified right away, dialogs answerable in the dashboard).
- [x] Claude can change the repo settings and the project's tests and so weaken the checks: block 1
      (protected files, frozen `~/.pawl/repos/<folder>.env`).
- [x] The hook limit of 30 minutes can be too short for checks + two reviewers + CI: block 2
      (`HOOK_TIMEOUT`, `CI_TIMEOUT`, parallel reviewers, budget warnings, "aborted" marker).
- [x] A "Known limitations" section in the README that names these points until they are fixed:
      added together with this roadmap.

Further gaps found in a fresh review are part of the blocks below.

---

## Must-have for 1.0.0

### 1. Checks Claude cannot weaken (security) ✓ done

- **Freeze `~/.pawl/repos/<folder>.env` at start**, like `<repo>/.pawl.env` already is.
  Today Claude can edit it during a run (it is outside the repo but writable) and set
  `VERIFY_CMD=true` or `REVIEWER=none`. Changes during a run go only through `pawl set`
  (`state/<session>/settings.env`), which the user drives.
- **Guard the checks that live in the repo.** Tests, `package.json` scripts, `pyproject.toml`,
  `ruff.toml`, CI workflows and `.claude/` are in the repo, so Claude can loosen them. For 1.0:
  - `PROTECTED_REGEX` (sensible default: test folders, lint/type configs, `.github/workflows/`,
    `.claude/`, `.pawl.env`) and a check in `verify.sh` that lists every protected file changed
    since the session base;
  - such changes are shown to the reviewers with an explicit instruction to judge them, called out in
    the notification ("Claude changed 3 test files"), and with `PROTECTED_MODE=block` they fail the
    check until a person allows them (`pawl allow-protected` or `/allow`).
- **Re-check the trust boundary in the README** (Security section): what Claude can write, what the
  hook reads, what leaves the machine.

### 2. Time budget of the Stop hook ✓ done

The hook has a fixed 1800 s timeout, but one stop can take verify + up to two reviewers at 600 s each +
`gh run watch` with no limit. If Claude Code kills the hook, the result is lost and the run continues
unchecked.

- `HOOK_TIMEOUT` in `config.env`, written into `hook-settings.json` at start (per run, not only at
  install time).
- `CI_TIMEOUT` for `gh run watch`; a CI run still going is reported as "CI still running", not as a pass.
- With several reviewers, run them in parallel (each in its own temp folder), so the review costs
  `REVIEW_TIMEOUT` once, not once per reviewer.
- `start` and `doctor` warn when `verify estimate + REVIEW_TIMEOUT + CI_TIMEOUT` exceeds `HOOK_TIMEOUT`.
- The hook writes a "started/finished" marker so an interrupted hook shows up as "aborted" in the
  dashboard and the notification, never as green.

### 3. No silent hangs (dialogs, permissions and stalls) ✓ done

- **Permissions asked before the run, not during it.** Before the autonomous part starts (in the `init`
  interview, and at `start` in a terminal for a repo without saved answers), pawl asks a few
  questions: may Claude install packages, use the network, run which commands, which folders are off
  limits. The answers become real Claude Code permission rules (allow/deny) in the run's own settings
  file, saved per repo in `~/.pawl/repos/` and shown by `pawl config`; nothing is written
  into the repo and nothing into the user's global Claude settings. Anything not allowed is denied or
  reported instead of stopping the run at a prompt.
- **Known dialogs.** Popups in Claude Code (plugin/LSP recommendations, "what's new", update notes,
  usage-limit choices) block a run. The watchdog gets a small table of known dialogs with what to do:
  harmless ones can be dismissed automatically (`AUTO_DISMISS=1`, default on, each one logged and
  notified once), everything that grants access (trust, permissions) is never answered automatically
  and is notified right away with the exact question.
- **Faster first notification** for a question on screen (today: two watchdog intervals, 4 min).
- **Usage limit**: detect the reset time from the screen and say when the run will continue.
- Run end states are explicit everywhere (dashboard, `status`, notification): working, waiting for you,
  limit reached, looks finished, stopped, crashed (claude exited).

### 4. Robustness and housekeeping ✓ done

- **Config validation**: `pawl config --check` and a check at `start` (numbers are numbers,
  `PERMISSION_MODE` is one Claude Code knows, regexes compile, reviewers exist). Clear errors with the
  file and line.
- **Claude Code compatibility**: `doctor` checks the Claude Code version (needs `/goal`, `--settings`,
  `--permission-mode auto`) and names the minimum supported version; the watchdog's screen patterns
  live in one place and are covered by tests with captured screens.
- **State housekeeping**: `pawl clean [--older-than 30d]` for ended runs, size caps for logs
  (`review.log`, `watchdog.out`), and a clear message when a session name is reused.
- **Two runs on one repo** are refused with a clear message (today they would share the working tree).
- **Update notice** (added by request): a newer GitHub release is shown in the dashboard and `doctor`,
  checked at most once a day (`UPDATE_CHECK=0` turns it off).

### 5. Linux on par with macOS ✓ done

- Desktop notifications on Linux via `notify-send` (macOS keeps `osascript`), ntfy unchanged.
- README states the tested platforms (macOS with Bash 3.2, Ubuntu 24.04 with tmux 3.4) and what is
  optional on each; CI covers both.
- `install.sh` adds `~/.local/bin` to PATH for bash as well as zsh.

### 6. Stable interface and documentation ✓ done

- **SemVer policy** in the README: from 1.0, CLI commands and flags, config keys, slash commands, exit
  codes of `verify.sh`/`review.sh` and the files in `state/<session>/` are stable; removals go through
  one minor release with a deprecation warning.
- ✓ **Versions from commit messages** (done): pull requests are squash-merged and their titles follow
  Conventional Commits (checked in CI), so `feat:` means a minor and `fix:` a patch release, and
  `feat!:` / `BREAKING CHANGE:` a major one from 1.0 on (before 1.0: a minor).
- **Docs split**: README becomes a short overview + quick start; details move to `docs/`
  (`usage.md`, `configuration.md`, `dashboard.md`, `security.md`, `troubleshooting.md` with the common
  problems: trust dialog, reviewer not logged in, nothing pushed, run looks stuck).
- `SECURITY.md` (private vulnerability reporting) and a short "How it works" diagram kept current.
- A screenshot or short recording of the dashboard in the README.
- Man-page style `pawl help <command>` stays the source of truth; the docs table is generated
  from or checked against it in CI.

### 7. Install, update, release ✓ done

- ✓ **Single version source** (done): the `VERSION` file, read by the CLI and the dashboard at run time,
  so a release never needs a rebuild of `tui/dist`.
- ✓ **Release workflow** (done): release-please keeps a release pull request open with the next
  version and the CHANGELOG (hand-written "Unreleased" highlights + the commit list). Merging it by
  hand tags `vX.Y.Z` and creates the GitHub release with that CHANGELOG section; nothing is released
  before. With the `RELEASE_TOKEN` secret the release pull request runs CI like any other, so its
  required checks report.
- ✓ **Release archive** (done): every release gets `pawl-X.Y.Z.tar.gz` (scripts, `cli/`, prebuilt
  `tui/dist`, docs, `COMMIT`) and its `.sha256`.
- ✓ **Homebrew tap** (done; `ayhancolakoglu/homebrew-tap`, formula `pawl`, depends on `tmux` and
  `node`): `brew install ayhancolakoglu/tap/pawl`, `brew upgrade` for updates. The release workflow
  writes the formula. `install.sh` stays for git checkouts, release archives and Linux.
- ✓ `pawl version` prints version and commit; `doctor` and `version` say when a newer release exists
  (one GitHub API call a day, can be turned off) and how to update this install.
- ✓ Upgrade notes in the CHANGELOG for anything that touches `config.env` or `state/`.

### 8. Release 1.0.0

- Repo settings: public, English description, topics, issue templates (bug + feature), private
  vulnerability reporting on, branch protection on `main` with required CI.
- One full real run per platform (macOS, Linux) with reviewers and auto-push against a throwaway repo,
  following a written checklist in `docs/release-checklist.md`.
- Tag `v1.0.0`, publish the release and the Homebrew formula.

**Order:** 1 → 2 → 3 → 4 → 5 → 6 → 7 → 8. Blocks 1-3 change behaviour and are the ones worth testing
on the Mac before moving on; 4-7 are mostly additive.

---

## Decisions needed before 1.0

- ~~Name~~: decided: renamed from auto-claude to **pawl** (no "Claude" in the name).
- ~~Public repo~~: decided: public after the rename. License holder line in `LICENSE`: "pawl contributors".
- **Homebrew tap**: proposal: yes, together with going public (a tap needs a public repo).
- **Auto-dismissing dialogs** on by default, or only notify.
- ~~Protected files~~: decided (proposal): ordinary test changes are reported and judged by the
  reviewers; deleted tests, new skip markers (`skip`, `xfail`, `.only`), loosened lint/type rules and
  lowered coverage limits block until a person allows them. Both configurable.
- ~~Permissions file~~: decided: no `PERMISSIONS.md` in the repo; permissions are asked before the run
  and stored as Claude Code rules (block 3).

## After 1.0 (ideas, not promised)

- More reviewers through a small adapter interface (Gemini CLI, a second Claude in plan mode, local
  models), each with the same sandbox and verdict contract.
- Several runs on one repo through git worktrees; a queue of goals or plans run one after another.
- Dashboard: diff view of the session, filter for logs, mouse support.
- Optional Windows support via WSL.
- Unit tests for the dashboard (commands, parsers) next to the smoke tests.
