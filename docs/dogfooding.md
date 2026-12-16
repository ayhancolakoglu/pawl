# Dogfooding: working on pawl with pawl

pawl is developed with pawl where that makes sense: a run on pawl itself is the cheapest real end-to-end
test there is (real Claude Code screens, real Stop hook, real reviewers), and its run logs show what
breaks in practice. This page explains how to set that up safely and how to read the logs afterwards.

## Never run pawl on the checkout that is installed

`install.sh` links `~/.local/bin/pawl` and the hook scripts to the checkout you installed from. A run
on that same checkout changes the very scripts that check it, mid-run. Work in a separate
[git worktree](https://git-scm.com/docs/git-worktree) instead:

```bash
cd ~/Projects/pawl                              # the installed checkout: leave its branch alone
git fetch origin
git worktree add -b my-topic ../pawl-my-topic origin/main
```

The installed pawl keeps running from `~/Projects/pawl`; the run works in `../pawl-my-topic`. Remove
the worktree when the pull request is merged: `git worktree remove ../pawl-my-topic`.

## Checks for the run

pawl's own checks are the ones in [AGENTS.md](../AGENTS.md). Give the run the same set through
`VERIFY_CMD`, in `~/.pawl/repos/<folder>.env` (outside the repo, frozen at start, see
[configuration.md](configuration.md)). The folder is the worktree's folder name. Add the keys to the
file (later lines win), so settings already saved there, such as permission answers, stay:

```bash
cat >> ~/.pawl/repos/pawl-my-topic.env <<'EOF'
VERIFY_CMD="shellcheck -S warning -s bash pawl auto-claude ./*.sh cli/*.sh scripts/*.sh tests/tooling.sh && bash tests/tooling.sh && bash tests/smoke.sh"
HOOK_TIMEOUT=2400
PROTECTED_REGEX='^scripts/|^lefthook\.yml$'
PROTECTED_MODE=block
EOF
```

`tests/smoke.sh` takes a few minutes, so raise `HOOK_TIMEOUT` to leave room for the reviewers
(`pawl start` warns when the estimated budget for this run does not add up; the check time in it is
an estimate). `PROTECTED_MODE=block` is set here so a global `PROTECTED_MODE=off` does not turn the
protection off for this run. The default protected files already cover
`tests/`, `.github/workflows/` and `.claude/`, so the run cannot loosen pawl's own tests or the Stop
hook in `.claude/settings.json` without you seeing it. `PROTECTED_REGEX` adds `scripts/` (the commit
message check, `agent-check.sh`, the CI helpers) and `lefthook.yml`, which judge pawl's own changes too.

Inside a pawl run, `scripts/agent-check.sh` (the Stop hook from `.claude/settings.json` that enforces
the same checks in ordinary Claude Code sessions) does nothing, so the checks do not run twice.

## Start the run under its own name

Give the run a name that says it is pawl working on pawl, so its logs are easy to tell apart:

```bash
pawl start ../pawl-my-topic --name pawl-dev-my-topic --goal "..." --reviewer agy,codex --no-push
```

Keep the goal to one topic: the result should be one pull request that can be reviewed in about ten
minutes (see the definition of done in AGENTS.md). `--no-push` keeps a global `AUTO_PUSH=1` from
pushing; push and open the pull request yourself after reading the diff.

## Read what the runs went through

`scripts/analyze-runs.sh` summarises the run folders in `~/.pawl/state` (or the folder you pass). Run it
from a checkout that has it: the worktree, or the installed checkout after `git pull`:

```bash
bash scripts/analyze-runs.sh                    # all runs in ~/.pawl/state
bash scripts/analyze-runs.sh /path/to/state     # a copy, e.g. from another machine
```

It prints one line per run (end state, last check and review result, stops, crashes, hook timeouts,
unknown dialogs, access questions, usage limits, reviewer errors) and a summary. It reads only the
status lines pawl writes itself, never prompts, diffs or reviewer answers, and masks anything in
dialog text that looks like a token. Still, look over the output before you paste it into an issue.

What to do with it:

| Signal | What it usually means | Feed it back as |
|---|---|---|
| Unknown dialogs | Claude Code showed a dialog the watchdog has no rule for | a screen in `tests/screens/` and a pattern in `lib.sh` |
| Hook timeouts | checks + reviewers + CI do not fit into `HOOK_TIMEOUT` | a better default or a clearer `doctor` warning |
| Reviewer errors | a reviewer CLI changed its flags or output, or is not logged in | a fix in `review.sh` and a smoke test for that output |
| Crashes | Claude Code exited with an error | an issue with the run's `watchdog.log` lines |
| Overlapping watchdog starts | a second watchdog was started while the first one still ran | a bug: one run should have one watchdog |
| Many "Looks finished" notifications | the run sat idle at its prompt for a long time | a note in the docs, or a stop rule |

Check the output after each dogfooding run, and before a release, so that what fails in real use
turns into a test.
