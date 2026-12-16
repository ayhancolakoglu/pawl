# Security and privacy

To report a vulnerability, see [SECURITY.md](../SECURITY.md).

## Security & privacy

- `auto` mode removes many permission prompts from Claude. Only use pawl in repos and folders where you are comfortable with that.
- **What Claude can write.** The repo, and extra write access only to `state/<session>/notes/` (for `assumptions.md`, through an allow rule in the run's own settings file). Its settings for the run (`.pawl.env`, `~/.pawl/repos/<folder>.env`) are frozen at start; the run settings change only through `pawl set`, which you drive. Changes to tests and check configs inside the repo are detected and, where they can weaken the checks, block until you allow them (see [Protected files](configuration.md#protected-files-checks-claude-cannot-loosen)).
- **What pawl does not do.** It is not a sandbox. In `auto` mode Claude Code can run shell commands, and a determined agent could write files outside the repo (including `~/.pawl/`). The run rules forbid it and Claude Code's auto mode checks for it, but pawl detects weakened checks, it cannot make them impossible. Read the diff of a run (`git diff $(cat ~/.pawl/state/<session>/base-sha)`) before you merge it.
- **What the hook reads.** The repo's working tree and history since the session base, the frozen settings, `state/<session>/settings.env`, and its own counters. It never sources a file from the repo as shell code.
- **What leaves the machine.** Reviewer prompts (the filtered diff and the list of protected changes) go to Google (`agy`), OpenAI (`codex`) or Anthropic (`claude`); `git push` goes to your remote only with `AUTO_PUSH=1`; notifications to ntfy.sh carry short status lines with file names, never contents. The update check asks `api.github.com` for pawl's public release list at most once a day, and sends nothing about you or your runs (`UPDATE_CHECK=0` turns it off).
- Reviewers send the (filtered) diff to OpenAI or Google. For client projects, check beforehand whether this is contractually allowed (e.g. a data processing agreement).
- The watchdog only touches its own tmux session; `stop` only ends `pawl-*` sessions (and `ac-*` from before the rename), their watchdog and the processes started inside that session.
- Tokens/secrets are never logged; `config.env` has permissions 600 and is listed in `.gitignore`.
- The watchdog detects the "Automatic continue stopped" message from the on-screen text; if Claude Code changes this wording, the pattern in `watchdog.sh` has to be updated.
