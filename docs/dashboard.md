# Dashboard

## The dashboard (`pawl ui`)

```
╭──────────────────────────────────────────────────────────────────────────────────────────────╮
│ ✻ pawl ac-data-audit  ·  data-audit (feat/csv-parser)  ·  2 commits since start      │
│ goal Fully implement the plan in docs/PLAN.md. It is only done when every item has been co…  │
│ Claude ◐ working   Checks ✓ passed 13:21   Review agy ISSUES codex OK 13:21                   │
│ Push ○ not yet   Watchdog ✓ on   Blocks 0/5 checks · 1/2 review                               │
╰──────────────────────────────────────────────────────────────────────────────────────────────╯
  1 Claude   2 Checks ✓  3 Review !  4 Push/CI   5 Watchdog   6 Notes
╭──────────────────────────────────────────────────────────────────────────────────────────────╮
│ ● Update(src/parser.py)                                                                      │
│   ⎿  Added 12 lines                                                                          │
│ ✶ Implementing M2: CSV parser… (esc to interrupt)                                            │
╰──────────────────────────────────────────────────────────────────────────────────────────────╯
  ❯ /reviewer [slot] <agy|codex|claude|none|list>   Set the second reviewers (e.g. /reviewer agy,codex …)
╭──────────────────────────────────────────────────────────────────────────────────────────────╮
│ › /re                                                                                        │
╰──────────────────────────────────────────────────────────────────────────────────────────────╯
 Enter send · / commands · Tab switch tab · ↑↓ PgUp/PgDn scroll · /help · Ctrl+C quit
```

One terminal for the whole run, built with [Ink](https://github.com/vadimdemedes/ink) (the same React-for-terminals library Claude Code uses):

- **Status bar:** session, repo and branch, commits since start, the goal, and the live state of every stage: Claude (working / idle / waiting for input), checks, each reviewer's verdict, push and CI, watchdog, the block counters against their limits, and a pending `stop --after-milestone`.
- **Tabs:** `1` the live Claude pane (from tmux), `2` the last `verify.sh` log, `3` the review (`review.md` and the end of `review.log`), `4` push/CI, `5` the watchdog log, `6` Claude's `notes/assumptions.md`.
- **Prompt:** always active, like Claude Code's own. Type and press Enter to send a message into Claude's session; start with `/` for a command (a menu completes it: `↑↓` select, `Tab` complete, `Enter` run). Claude Code's own slash commands go through with a double slash: `//compact` sends `/compact`.
- **Keys:** `Tab` / `Shift+Tab` switch tabs (`←`/`→` too while the line is empty), `↑↓` `PgUp`/`PgDn` scroll, `End` follows again, `Esc` clears the line or closes a command's output, `Ctrl+P`/`Ctrl+N` history, `Ctrl+C` clears the line and then quits. While Claude shows a dialog (for example "Do you trust the files in this folder?") and the line is empty, `↑`/`↓`, `Enter` and `Esc` go to the dialog, so you can pick any choice without attaching; the footer says when Claude is waiting. Leaving the dashboard never stops the run.
- **Without a run** (or with `/sessions`) it lists all runs, running and ended; `Enter` opens one, and `/start …` or `/init …` work there too. Ended runs can still be opened to read their logs.
- `pawl ui --status` prints the same status as plain text; `--once` prints one frame; `--exec "/reviewer agy"` runs one command (all three for scripts).

### Slash commands

| Command | Effect |
|---|---|
| *any text* | Sent to Claude as a message (typed into its prompt, then Enter) |
| `/reviewer agy` · `/reviewer codex` · `/reviewer agy,codex` · `/reviewer none` | Set the second reviewers of this run; several run in parallel, reported in the list's order |
| `/reviewer 1 agy` · `/reviewer 2 codex` · `/reviewer 2 none` | Set or clear one reviewer slot (a reviewer already in the other slot swaps) |
| `/auto-push on` · `/auto-push off` · `/auto-push` | Push + CI after checks and review pass (no value toggles) |
| `/stop` · `/stop after-milestone` | Stop right away (asks `[y/N]` first), or after the current milestone is done and committed |
| `/allow list` · `/allow` | Show, or allow (asks `[y/N]` first), the test/check-config changes the run is waiting on |
| `/goal` · `/goal <condition>` | Show the full goal of the run, or give Claude a new `/goal` (replaces the current one) |
| `/send <text>` · `//<command>` | Send text exactly as typed, e.g. `/send /compact` or `//compact` |
| `/attach` | Attach to the tmux session (`Ctrl+Q` comes back to the dashboard) |
| `/tab checks` | Show a tab (`claude`, `checks`, `review`, `push`, `watchdog`, `notes`) |
| `/start [repo] --plan docs/PLAN.md` | Start a run (same options as `pawl start`) and open it |
| `/init <dir> ["idea"]` | Set up and plan a new project (in the full terminal); if you start the run when asked, the dashboard opens it, otherwise you come back |
| `/status` · `/settings` · `/doctor` | The output of `pawl status`, `config`, `doctor` |
| `/sessions` · `/open <name>` | Pick or open another run |
| `/help [command]` · `/quit` | Help; leave the dashboard (the run keeps going) |

An unambiguous prefix is enough (`/rev agy`). `/reviewer` and `/auto-push` change the open run from its next check on and also save the value as the default for that repo (see [Changing settings](configuration.md#changing-settings)); in the run list they change the global default.

### What the dashboard changes

It never writes the hook's counters, fingerprints or logs. Settings go through `pawl set` (into `state/<session>/settings.env` and `~/.pawl/repos/<folder>.env`), `/stop` through `pawl stop`, and `/goal` also updates `prompt.txt` for the status bar. On the session itself it types what you send and, while no terminal is attached, resizes the tmux window so Claude's screen fits the panel; it gives that size back when it exits or when you attach.

It needs only `node` (20 or newer): the app is shipped prebuilt as one file, `tui/dist/pawl-ui.mjs`, so there is no `npm install` step. To change it, edit `tui/src/` and rebuild with `cd tui && npm ci && npm run build`, then commit the new `dist/` file.
