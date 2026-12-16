# Troubleshooting

Start with `pawl doctor`: it checks the tools, the Claude Code version, your settings and the Stop
hook's time budget. `pawl status` and the dashboard show each run's state.

## The run waits at "Do you trust the files in this folder?"

Claude Code asks once per folder. Until someone answers, the run does nothing.

- Start with `--trust` if you know the folder: `pawl start --trust ...`.
- Or answer it in the dashboard (`pawl ui`): with the input line empty, `↑`/`↓` choose, `Enter` confirms.
- pawl never answers it silently and never writes `~/.claude.json`.
- The dashboard shows "crashed (... the folder is not trusted in Claude Code)": "No, exit" was chosen
  and Claude ended. Start again and choose "Yes, I trust this folder" (or use `--trust`).

If Claude Code exits right away with "start again ... without --add-dir", you are on pawl older than
0.4: update (`pawl version` prints the command for your install).

## The reviewer is "not logged in" or "failed"

- `codex`: run `codex login` once in a terminal. `pawl doctor` shows whether it is logged in.
- `agy`: start it once interactively and sign in.
- A reviewer that fails never counts as OK: nothing is pushed and the review is tried again at the next
  stop. Look at `~/.pawl/state/<session>/review.log`. To go on without reviews:
  `pawl set reviewer none --session <name>`.

## Nothing was pushed

Auto-push only happens when all of these hold:

- `AUTO_PUSH=1` (`pawl status` shows "Auto-push: on"; "on, but no remote" means the repo has no
  `origin`);
- the branch is not `main`/`master`;
- the checks passed and the review was OK (or no reviewer is set);
- the Stop hook had time left (`HOOK_TIMEOUT`).

`~/.pawl/state/<session>/last-verify.log` says why a push was skipped. CI that was still running is
reported as "pushed, CI not confirmed".

## The run looks stuck

- **"waiting for you"**: Claude Code shows a question. Answer it in the dashboard (input line empty,
  `↑`/`↓`, `Enter`, `Esc`).
- **"usage limit"**: nothing to do. A few minutes after the reset time shown (an hour later if none is shown), the watchdog sends Claude a continuation prompt. If you then get "No screen change ... Is Claude stuck?", the limit is probably not over yet (a weekly limit, or a reset time pawl could not read): look at the run with `pawl attach` and send a prompt yourself when it is.
- **"idle" with green checks**: the goal is probably reached; Claude waits at its prompt. Stop the run
  with `pawl stop <name>`.
- **Checks keep failing**: after `MAX_HOOK_BLOCKS` attempts Claude is no longer sent back and you get a
  notification. See `last-verify.log`.
- **"waiting for your approval" (protected files)**: Claude changed a test or check config. See it with
  `pawl allow-protected <name> --list`, allow it with `pawl allow-protected <name>`.

## Leaving an attached run

Press `Ctrl+Q` (the status line at the bottom says so). If you have your own `Ctrl+Q` binding in tmux,
use `Ctrl+B`, then `D`. The run keeps going either way.

## `pawl start` refuses to start

It prints why: a settings mistake (with file and line; check with `pawl config --check`), a Claude Code
older than 2.1.139, a run that already works in this repo, or a missing plan or goal.

## No notifications

`pawl test-notify` sends one. On Linux, desktop notifications need `notify-send` and a desktop session
(not over SSH). On your phone, subscribe to the topic `pawl ntfy-topic` shows.
