# Process review (December 2026, at 0.6.0)

How robust is the way pawl is developed, measured against what it takes for pawl to be a tool that
people other than its author can rely on? This review was done on `main` at `871c8a5` (release 0.6.0),
with PR #33 (roadmap block 7, Homebrew) still open; #33 was merged later the same day. It looked at AGENTS.md, CONTRIBUTING.md,
docs/ROADMAP.md, lefthook.yml, `.github/workflows/`, `tests/`, the GitHub ruleset on `main`, the
history of all 33 pull requests and the three run folders in a real `~/.pawl/state`.

Checks run at the start: `tests/smoke.sh` 298 ok / 0 failed (2.5 min on macOS), `tests/tooling.sh`
39 ok / 0 failed, ShellCheck 0.12.0 with the CI file list clean, `scripts/check-doc-links.py` clean.

## Scores

| # | Criterion | Score (1-5) | In one line |
|---|---|---|---|
| 1 | Every change is checked by something other than its author | 3 | Strong required CI checks, but no review: 0 reviews on 33 PRs, and the tests are written by the same agent as the code |
| 2 | Agent rules are enforced, not only documented | 2 | CI enforces format and lint; most AGENTS.md rules (tests, CHANGELOG, docs, Bash 3.2 off the tested paths, running checks) are not enforced; local hooks are opt-in |
| 3 | Real usage flows back into development | 1 | One real run is documented (before blocks 1-5); no tool or habit reads run logs; every watchdog/reviewer behaviour is tested only against fixtures |
| 4 | PRs are small enough to review in 10 minutes | 2 | 12 of 29 non-release PRs changed more than 300 lines; several mix topics |
| 5 | Docs status matches the code | 3 | CI checks links and the command table; the roadmap header said 0.3.x at 0.6.0, plus about ten smaller contradictions |

### 1. Independent checking: 3

- Good: the ruleset on `main` requires five checks (`Smoke tests (ubuntu-latest)`, `Smoke tests
  (macos-latest)`, `ShellCheck`, `Dashboard build is up to date`, `Conventional Commits title`),
  squash merge only, linear history (`gh api repos/ayhancolakoglu/pawl/rulesets`).
- Gap: `required_approving_review_count: 0`, no CODEOWNERS, and `gh pr list --state all --json reviews`
  shows 0 reviews on all 33 pull requests. pawl's own product idea, a second reviewer (agy, codex), is
  not applied to pawl's own pull requests.
- Gap: a pull request runs its own copies of the check scripts (`ci.yml:34`, `ci.yml:87-89`,
  `pr-title.yml:22`), which is normal for `pull_request`, but without a required review nothing stops a
  change that loosens a test together with the code it tests.
- Admins can bypass the ruleset through pull requests (`bypass_actors` role 5), and
  `strict_required_status_checks_policy` is false.

### 2. Enforcement of agent rules: 2

| AGENTS.md rule | Enforced by |
|---|---|
| ShellCheck clean | CI (fixed file list `ci.yml:87`); lefthook (glob, opt-in); `tests/smoke.sh` not linted anywhere |
| Bash 3.2 | macOS smoke run under `/bin/bash`, but only on code paths the tests execute; `bash -n` and ShellCheck accept `declare -A`, `${x,,}`, `mapfile` |
| `tui/dist` matches `tui/src` | CI (required) and lefthook |
| Conventional Commits | CI on the PR title (required); branch commits only by the opt-in hook |
| Never bump the version by hand | nothing: bumping `VERSION` and the manifest together passes every check |
| CHANGELOG line, README/help, "add a test" | nothing (only command names in `pawl help` vs `docs/usage.md`) |
| Run the checks before finishing | nothing (lefthook needs `lefthook install`, can be skipped with `LEFTHOOK=0`) |
| Don't rename CI jobs | the ruleset (a renamed job never reports the required name) |

History shows the gaps were used: merge commits and non-conventional subjects on `main` before the
ruleset existed (`e1b109d`, `cf2103b`, `f006a05`), `896f8f3` (#26) changed code without a CHANGELOG line,
and `tests/smoke.sh` breaks AGENTS.md's own pipefail rule (SC2337 at lines 453, 515, 555).

### 3. Real usage feeding back: 1

- The only real run on record is prose in `docs/ROADMAP.md:28-29`, from before blocks 1-5 changed the
  hook, the watchdog and the reviewers.
- `tests/screens/` were added in the same commit as the patterns they test (`364bfb8`), partly
  shortened by hand (`tests/screens/README.md`), so the test is circular.
- Nothing read run logs. Running the new `scripts/analyze-runs.sh` on the three real runs found, in its
  first use: 2 of 3 runs had a second watchdog started while the first still ran (`Watchdog started`
  twice without `watchdog exiting` in between), and one run sent 8 "Looks finished" notifications,
  in pairs about 40 s apart, which fits two watchdogs. None of the three runs has a `run-state` file,
  because all were started before 0.4.0, so the end states come from `watchdog.log`.

### 4. PR size: 2

Changed lines (additions + deletions) of the 29 non-release pull requests (including the open #33): 12 above 300, among them #5
(19,625, mostly the first `tui/dist` bundle), #7 (2,795), #12 rename (2,225), #23 refactor (3,659),
#24 (615: config check, version check, clean and update notice in one), #32 (875). Recent ones are
better (#26: 25, #28: 125, #30: 83, #31: 67). No rule asked for small pull requests.

### 5. Docs status: 3

CI checks the links between docs and that `pawl help` and `docs/usage.md` list the same commands
(`tests/tooling.sh`). Still out of step: the roadmap header (0.3.x at 0.6.0), the run states (`idle`
and `ended` missing in `lib.sh:521` and `docs/usage.md:53`), README naming `~/.pawl/hook-settings.json`
while runs use `state/<session>/hook-settings.json`, and the smaller ones listed below.

## Confirmed findings

Three independent reviewers looked for weaknesses (A: rules an agent can break unnoticed; B: promises
backed only by stubs; C: contradictions between docs, help and code). A fourth, a judge, re-checked every
finding against `origin/main` and rejected anything it could not verify. Result: 37 findings, 25
confirmed, 11 confirmed with a narrower claim (shown narrowed here), 0 rejected. Line numbers refer to
`871c8a5`.

### Rules an agent can break unnoticed (A)

| Severity | Finding | Evidence |
|---|---|---|
| med | No review is required, so a change that weakens its own checks can merge on green CI | ruleset `required_approving_review_count: 0`; no CODEOWNERS; 0 reviews on 33 PRs |
| med | Bash 4 constructs pass `bash -n` 3.2 and ShellCheck; only code the macOS smoke run executes is protected (`&>>` is the exception, a syntax error) | `cmd_attach` (`cli/watch.sh:5`) is never run in `tests/smoke.sh` |
| med | `tests/smoke.sh` is never linted and breaks the SC2337 rule | `shellcheck -S warning -s bash tests/smoke.sh`: SC2337 at 453, 515, 555; SC2164 at 41 |
| low-med | ShellCheck file lists differ: CI fixed names, AGENTS.md/lefthook globs, CONTRIBUTING.md shorter; lefthook skips `tests/tooling.sh` | `ci.yml:87`, `AGENTS.md:43`, `CONTRIBUTING.md:136`, `lefthook.yml:10-11` |
| low-med | Admin bypass of the ruleset; checks not strict | ruleset `bypass_actors`, `strict_required_status_checks_policy: false` |
| low | Bumping `VERSION` and the manifest together passes every check | `tests/tooling.sh:70-76` checks only that both agree |
| low | Nothing checks the `## Unreleased` line | `896f8f3` changed code without CHANGELOG |
| low | "Add a test" exists as a rule but is not checked | `AGENTS.md:46`, `CONTRIBUTING.md:134` |
| low | Branch commit messages only checked by the opt-in hook (matters little with squash) | `lefthook.yml:4`, `pr-title.yml:22` |
| low | History: merge commits and non-conventional subjects on `main` before the ruleset | `e1b109d`, `f28ef2a`, `cf2103b`, `f006a05`, `f54a90f` |
| low | The `tui/dist` check ignores untracked files (theoretical today) | `ci.yml:108`, `lefthook.yml:22` |

### Promises backed only by stubs (B)

| Severity | Finding | Evidence |
|---|---|---|
| high | After a usage limit the run is told "nothing to do" and that it goes on after the reset, but pawl sends nothing to resume it and sets `stall_sent=1`, so a frozen screen never raises the stall alert. Whether Claude Code resumes on its own is not tested anywhere | `watchdog.sh:66-74`, `docs/usage.md:51`, `docs/troubleshooting.md:42` |
| med-high | Screen patterns are tested against fixtures written in the same commit; "captured screens" is not shown | `364bfb8`; `ROADMAP.md:103`; `smoke.sh:806-813` |
| med | "Automatic continue stopped" handling only tested with `echo` in tmux | `smoke.sh:121-129` |
| med | Dialog auto-dismiss and access questions only against invented text; dashboard keys only reach a stub | `smoke.sh:785-790`, `504-518` |
| med | Workspace trust only against a stub; "trusted" faked by writing `.claude.json` | `smoke.sh:477-499` |
| med | "Aborted" hook state simulated with a hand-written marker and `pkill -TERM`; a real Claude Code kill (maybe SIGKILL, skipping the trap) is never seen | `smoke.sh:752-761` |
| med | Reviewer CLI flags (`agy --mode plan -p`, `codex exec ...`) only against stubs; the parallel/timeout wrapper postdates the one real run | `review.sh:131-142`; `ROADMAP.md:28-29` |
| med | Push + CI: only "still running at CI_TIMEOUT" is tested; the green and red `gh run watch` paths never run | `smoke.sh:743-751`, `verify.sh:183-190` |
| low-med | macOS `osascript` and ntfy notifications have no test; `notify-send` is stubbed | `notify.sh:23-26, 36-39`, `smoke.sh:893-906` |
| low-med | Notification hook fed hand-written JSON | `smoke.sh:779-781` |
| low-med | `claude --version` parsing and the `/goal` requirement never checked against a real claude | `smoke.sh:12`, `lib.sh:608-611` |
| low | `install.sh --uninstall` untested; update check only against a fake `curl` | `install.sh:15-18`, `smoke.sh:862-890` |

### Contradictions between docs, help and code (C)

| Severity | Finding | Evidence |
|---|---|---|
| low-med | `review.sh` exits 2 ("issues") for "Not a Git repo", so the hook reports reviewer issues; exit 1 undocumented | `review.sh:27-28`, `docs/interface.md:26-27`, `stop-hook.sh:101-104` |
| low-med | README names `~/.pawl/hook-settings.json`; runs use `state/<session>/hook-settings.json`, and `install.sh` still writes the unused global file | `README.md:36`, `cli/start.sh:100,144`, `install.sh:57` |
| low | Roadmap status 0.3.x / "Where we are (0.2.x)" at 0.6.0 (**fixed**, see below) | `docs/ROADMAP.md:3,19` |
| low | Run states: `ended`, `idle` missing in the `lib.sh` comment, `idle` missing in usage.md | `lib.sh:521`, `watchdog.sh:46,124,137`, `docs/usage.md:53`, `tui/src/state.ts:354` |
| low | Roadmap lists auto-dismiss as an open decision; default is 1 | `ROADMAP.md:162`, `lib.sh:49` |
| low | AGENTS.md says user-visible changes update the README; CONTRIBUTING.md says the README stays short and `docs/` is updated | `AGENTS.md:58`, `CONTRIBUTING.md:140-141` |
| low | `pawl help <cmd>` has no entry for status, attach, doctor, test-notify, ntfy-topic, version, though interface.md makes it the flag surface | `cli/help.sh:45-161`, `docs/interface.md:13` |
| low | `start --no-push` undocumented; `update-check --quiet` missing in usage.md | `cli/start.sh:14`, `docs/usage.md:60,74` |
| low | usage.md and interface.md list different state files | `docs/usage.md:143`, `docs/interface.md:29-31` |
| low | `config.env.example` says "macOS notifications only" and omits ordered reviewer lists | `config.env.example:4,7` |
| trivial | Roadmap says the SemVer policy is in the README (it links to interface.md); verify.sh header omits exit 64 | `ROADMAP.md:119`; `verify.sh:3,14` |

## What was changed

Each item is one small pull request of its own (branches `process/*`).
Nothing was pushed. No check, test or CI job was changed or weakened, no job renamed, `VERSION` and the
release files untouched.

1. **`ci: enforce AGENTS.md checks with a Claude Code Stop hook`**: `.claude/settings.json` allows the
   test and build commands, denies `git push` and skipping hooks (`LEFTHOOK=0`, `--no-verify`), and runs
   `scripts/agent-check.sh` as a Stop hook. It runs ShellCheck (CI flags) and `tests/tooling.sh` always,
   `tests/smoke.sh` when code changed (same rule as CI, `scripts/ci-changes.sh`), and the `tui/dist`
   check when `tui/` changed, and blocks the agent until they pass. A passing state is remembered, it does
   nothing inside a pawl run (the run's own hook checks), and after three blocks in a row it lets the
   agent stop with a warning instead of looping. 10 tests in `tests/tooling.sh`.
2. **`docs: add why and definition of done to AGENTS.md`**: the 1.0 principles as "Why", a definition
   of done (checks, a test that fails without the change, CHANGELOG/help/docs, roadmap item marked,
   one topic per PR, about 300 changed lines as a guide, PR text says what was not tested), and a
   note that the Stop hook enforces the checks.
3. **`docs: correct the roadmap status to 0.7.0`**: blocks 1-7 released (0.7.0 came out while this
   review was in progress), block 8 open.
4. **`chore(scripts): summarise real run logs with analyze-runs.sh`**: reads a state folder (default
   `~/.pawl/state`) and reports per run and in total: end state, last check and review result, stops,
   crashes, hook timeouts, usage limits, continuations, "Looks finished" notifications, overlapping
   watchdogs, auto-closed dialogs, access questions, unknown dialogs (grouped) and reviewer errors. It
   reads only pawl's own status lines, never prompts, diffs or reviewer output, prints folder names
   instead of paths, shortens dialog text and masks token-like strings. 9 tests in `tests/tooling.sh`,
   including that reviewer stderr and secrets never reach the output.
5. **`docs: describe dogfooding pawl with pawl and the run log analysis`**: `docs/dogfooding.md`
   (separate worktree, never the installed checkout; `VERIFY_CMD` with pawl's checks and protected
   `scripts/` in `~/.pawl/repos/<folder>.env`; own run name; how to read and act on the analysis), linked
   from CONTRIBUTING.md.
6. **`docs: add the process review`**: this file.

With all of them together: `tests/tooling.sh` and `tests/smoke.sh` pass (298 smoke tests), ShellCheck
and the doc links are clean. The Stop hook was run once for real (all three checks pass in about
2.5 minutes; the second stop without changes returns at once).

The new scripts from #33 (`scripts/build-release.sh`, `scripts/homebrew-formula.sh`) fall under the same
`scripts/*.sh` ShellCheck glob that `agent-check.sh` uses.

## Recommendations

1. **Require one independent review per pull request, and make it pawl's own reviewers.** Add a
   CODEOWNERS file for the security-model files (`stop-hook.sh`, `verify.sh`, `review.sh`, `lib.sh`,
   `tests/`, `scripts/`, `.github/`, `.claude/`), and run codex or agy on every pull request (a CI job
   that posts its verdict as a comment, using the same filtered diff as `review.sh`). As long as there
   is one maintainer, the gate is that job as a required status check: GitHub does not count a comment
   as an approval, and an author cannot approve their own pull request. Set
   `required_approving_review_count` to 1 and require code owner review once a second person can
   approve. Turn off the admin bypass for checks. This lifts criterion 1 and closes most of finding
   group A.
2. **Add a real-run contract check before each release.** One scripted run against a throwaway repo
   with the real Claude Code, agy and codex (the `docs/release-checklist.md` from roadmap block 8, but
   now, not at 1.0), then `scripts/analyze-runs.sh` on its state folder. Store real screens it captures in
   `tests/screens/` with the Claude Code version they came from. Start with the two problems the logs and
   the review already show: overlapping watchdogs after a quick restart (`cli/start.sh` deletes
   `watchdog.pid` without stopping the old watchdog) and the silent hang after a usage limit.
3. **Turn the remaining written rules into checks, in small pull requests.** Lint `tests/smoke.sh` and
   make CI, lefthook, AGENTS.md and CONTRIBUTING.md use one ShellCheck file list (a `scripts/lint.sh`
   that all four call); fail CI when code changes without a `## Unreleased` line unless the PR has a
   `no-changelog` label; fail when `VERSION` changes outside a release-please PR; and fix the
   contradictions in group C in one docs pull request. Keep each pull request to one topic and under
   ~300 lines.
