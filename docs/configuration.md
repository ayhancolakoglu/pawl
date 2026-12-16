# Configuration

## Settings files

File `~/.pawl/config.env` (template: [`config.env.example`](../config.env.example), permissions 600, **not** tracked by Git):

| Variable | Default | Meaning |
|---|---|---|
| `NTFY_TOPIC` | random | ntfy topic; empty = desktop notifications only |
| `REVIEWER` | `none` | `none`, `agy`, `codex`, `claude`, `both`, or an ordered list such as `claude,codex` |
| `AUTO_PUSH` | `0` | `1` = `git push` + `gh run watch` after a passing check |
| `WATCHDOG_INTERVAL` | 120 | Seconds between watchdog checks |
| `STALL_MINUTES` | 25 | Minutes without a screen change before a notification is sent |
| `MAX_HOOK_BLOCKS` | 5 | How many times the hook may send Claude back on a failing check before giving up and notifying you |
| `MAX_REVIEW_BLOCKS` | 2 | How many times reviewer findings may send Claude back |
| `REVIEW_TIMEOUT` | 600 | Seconds the reviewers may take (they run in parallel, so this counts once) |
| `CI_TIMEOUT` | 900 | Seconds to wait for the CI run after a push; a run still going is reported as "not confirmed" |
| `HOOK_TIMEOUT` | 1800 | Seconds Claude Code gives the Stop hook (written into the run's hook settings at start) |
| `PERMISSION_MODE` | `auto` | Claude permission mode (e.g. `acceptEdits` as a fallback) |
| `PROTECTED_MODE` | `block` | Changes that can weaken the checks (deleted/skipped tests, loosened configs): `block` until you allow them, `report` only, or `off` |
| `PROTECTED_REGEX` | empty | More files that count as check configs and block when they change |
| `AUTO_DISMISS` | `1` | Close harmless popups in Claude Code with `Esc` (see [Dialogs and run states](usage.md#dialogs-and-run-states)) |
| `UPDATE_CHECK` | `1` | Look for a newer pawl release at most once a day (`doctor`, `start`, the dashboard); `0` = never |

### Checking settings

`pawl config --check [repo]` reads `config.env`, `~/.pawl/repos/<folder>.env` and `<repo>/.pawl.env` and prints every mistake with its file and line: a number that is not a number, a switch that is not `1`/`0`, a `PERMISSION_MODE` Claude Code does not know, a regex that does not compile, an unknown reviewer. An unknown key (usually a typo) is a warning. `pawl start` runs the same check and does not start with a mistake in them; `doctor` shows it too.

### Changing settings

`pawl set` (or `/reviewer` and `/auto-push` in the dashboard) writes the setting for you:

```bash
pawl set reviewer agy,codex            # the running run (if exactly one), else the global default
pawl set reviewer 2 codex              # only slot 2
pawl set auto-push on --session my-project --run-only   # this run only
pawl set reviewer codex --repo ~/Projects/my-project    # default for one repo
pawl set reviewer none --global        # global default (config.env)
pawl config                            # what is set where
```

For a running run the change applies from its next check on (the Stop hook reads it every time Claude stops; a new reviewer list reviews the current state again), and it is also saved as the default for that repo unless you add `--run-only`.

Which value wins, from lowest to highest: `config.env` → `<repo>/.pawl.env` → `~/.pawl/repos/<folder>.env` (both frozen at start) → `start --reviewer/--push` → changes made during the run (`state/<session>/settings.env`).

### Per-repo settings

Without touching the repo: `~/.pawl/repos/<folder-name>.env`, or `<repo>/.pawl.env`. Only `VERIFY_CMD`, `ALLOW_REGEX`, `FORBIDDEN_REGEX`, `REVIEWER`, `AUTO_PUSH`, `MAX_HOOK_BLOCKS`, `MAX_REVIEW_BLOCKS`, `PROTECTED_MODE`, `PROTECTED_REGEX`, `HOOK_TIMEOUT`, `CI_TIMEOUT`, `REVIEW_TIMEOUT` and `AUTO_DISMISS` are read (plus the permission answers in `~/.pawl/repos/<folder>.env`) (the files are not sourced as shell code). Example: [`examples/repo.env.example`](../examples/repo.env.example).

Both files are **frozen when `pawl start` runs** (copied to `state/<session>/repo-env.start` and `repos-env.start`). Changes made to them during the run (e.g. `VERIFY_CMD="true"` or `REVIEWER=none`) have no effect on the hook; they only apply to the next `start` or to `verify.sh`/`review.sh` run by hand. To change a running run, use `pawl set ... --session` (or `/reviewer`, `/auto-push`).

### What `verify.sh` checks

1. **Forbidden files** among the changes (working tree, index, unpushed commits, and every commit since the session started, including files that were added and deleted again): by default typical secret/credential files: `.env` and `.env.*` (except `.env.example`, `.env.sample`, `.env.template`), `*.pem`, `*.key`, `id_rsa*` and `credentials.json`. Add project-specific folders or extensions via `FORBIDDEN_REGEX` (e.g. data folders, `*.csv`, `*.xlsx`); `ALLOW_REGEX` lifts a match. Both can be set per repo in `~/.pawl/repos/<folder-name>.env`. Only file names are reported, never contents.
2. **Protected files**, the files that decide what "the checks pass" means (see below).
3. **Python/uv** (`pyproject.toml`): `ruff check`, `ruff format --check`, `mypy` (if configured), `pytest` (if present)
4. **Node** (`package.json` with a test script): `npm test`
5. **Rust** (`Cargo.toml`): `cargo test`
6. Or replace 3 to 5 with `VERIFY_CMD`.
7. Optionally, with `AUTO_PUSH=1`: `git push` (never `--force`, never on `main`/`master`) and `gh run watch` for the CI run. In an pawl run the push happens only **after** the reviewer (if any) answered `VERDICT: OK`; run by hand, `verify.sh` pushes right after the checks (`--no-push` / `--push-only` split the two).

**Time budget:** Claude Code ends the Stop hook after `HOOK_TIMEOUT` seconds (1800 by default; `pawl start` writes it into the run's own `state/<session>/hook-settings.json`). One stop takes the checks + the reviewers (in parallel, `REVIEW_TIMEOUT`) + push and CI (`CI_TIMEOUT`). `start` and `doctor` warn when that can exceed `HOOK_TIMEOUT`. During a stop, the reviewers and the CI wait never run past the time the hook has left: a reviewer that runs out of time counts as failed, CI still running is "pushed, CI not confirmed". If a stop is killed anyway, the next one notices, says "check aborted", and the dashboard and `status` show it; it is never counted as passed.

**Session base:** `pawl start` stores the current `HEAD` in `state/<session>/base-sha`. `verify.sh` and `review.sh` compare against it, so every commit Claude makes during the run is checked and reviewed, not only the last one or the uncommitted changes. Without a base (e.g. `verify.sh` run by hand) they fall back to upstream/`HEAD`.

Log: `~/.pawl/state/<session>/last-verify.log`.

### Protected files: checks Claude cannot loosen

Claude works inside the repo, and so do the tests and check configs. On every check, pawl compares them with the session base:

| Change since the start of the run | What happens |
|---|---|
| A test file is deleted, moved out of the test paths, or removed from Git | blocks |
| More `skip`/`xfail`/`.only`/`xit`/`t.Skip`/`#[ignore]`/`@Disabled` markers in a test file, or `collect_ignore` in a `conftest.py` | blocks |
| A check config changed: `ruff.toml`, `mypy.ini`, `pytest.ini`, `tox.ini`, `.coveragerc`, `.flake8`, `tsconfig*.json`, ESLint/Prettier/Biome, Jest/Vitest/Mocha, `clippy.toml`, `.golangci.yml`, `.pre-commit-config.yaml`, `.github/workflows/`, or a file matching `PROTECTED_REGEX` | blocks |
| The check part of `package.json` (test/lint/type/format scripts, `jest`, `eslintConfig` ...), `pyproject.toml`/`setup.cfg` (`[tool.ruff]`, `[tool.mypy]`, `[tool.pytest]`, `[tool.coverage]` ...) or `Cargo.toml` (`[lints]`) changed | blocks |
| A new check config (e.g. a `pytest.ini`, which wins over `pyproject.toml`) in a repo that already had tests or check configs at the start | blocks |
| Anything under `.claude/`, or `.pawl.env` | blocks |
| An existing test file changed otherwise | reported |

New tests are fine, and so are the first check configs of a fresh project (they are reported), and a new dependency in `package.json` or `pyproject.toml`. Renames count as deleting the old file. The checks that ran at the start keep running: removing `ruff` from `pyproject.toml` or the `test` script from `package.json` does not drop them.

**blocks** means the check fails with `protected-files`, Claude is asked to undo the change or explain it in `notes/assumptions.md`, and you get a notification right away ("approval needed"). If the change is right, allow it:

```bash
pawl allow-protected --list      # what is waiting
pawl allow-protected [name]      # allow exactly these versions; Claude is told to carry on
```

or `/allow list` and `/allow` in the dashboard. A later change to the same file needs a new approval. **reported** changes, and allowed ones, are listed in the check log, given to the reviewers with the instruction to judge whether they weaken a check, and counted in the notification ("Claude changed 2 protected files").

`PROTECTED_MODE=report` only reports, `off` turns this off (per repo in `~/.pawl/repos/<folder>.env`).

## Reviewers (optional)

`REVIEWER=agy|codex|claude|both` or an ordered list such as `claude,codex` (or `--reviewer`, `pawl set reviewer`, `/reviewer` in the dashboard). After a passing check, the reviewer receives the Git diff, replies briefly in English and ends with `VERDICT: OK` or `VERDICT: ISSUES`. On `ISSUES`, Claude gets the findings back (at most `MAX_REVIEW_BLOCKS` times). Result: `state/<session>/review.md`.

- `both` = `agy,codex`. Several reviewers run **in parallel**, each in its own temp folder, and are reported in the list's order. If one of them is not installed or not logged in, it is **skipped** (noted in the log/review) as long as the other one gave a verdict. Run `codex login` once.
- A reviewer that fails (timeout, error, empty answer, or no `VERDICT:` line) never counts as "no issues": `review.sh` exits with 3, the notification says "Reviewer FAILED - changes not reviewed", the next stop tries again, and `AUTO_PUSH` does not push. The last `VERDICT:` line in the answer counts.
- `claude` is a code review by a separate, headless Claude Code (`claude -p` with no tools, no settings, hooks or MCP servers, nothing saved), not by the run's own session. It uses your Claude login.
- Reviewers run in an **empty temp folder** (no access to the repo, `agy --mode plan -p`, `codex exec --sandbox read-only -c approval_policy=never`, `claude -p --tools ""`); all of them work without a terminal and only see the diff; files matching the same forbidden-file rules as `verify.sh` (defaults plus per-repo `FORBIDDEN_REGEX`/`ALLOW_REGEX`) are filtered out.

## Push notifications (ntfy)

1. Install the ntfy app (Android/iOS) and subscribe to the topic shown by `pawl ntfy-topic` (server ntfy.sh).
2. Run `pawl test-notify`.

The topic is effectively a password: keep it long and random, and don't share it. Only short status messages are sent (e.g. "Checks passed", "blocker"), never code or data.
