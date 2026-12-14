# Stable interface and versioning

pawl follows [Semantic Versioning](https://semver.org). Versions come from the pull request titles
(Conventional Commits, see [CONTRIBUTING.md](../CONTRIBUTING.md)): `fix:` makes a patch release,
`feat:` a minor one, and `feat!:` or a `BREAKING CHANGE:` footer a major one. Before 1.0 a breaking
change only raises the minor version (0.x).

## What is stable from 1.0

These are the public interface. From 1.0 on, they change only in a backward-compatible way within a
major version:

- **Commands and their flags**: everything `pawl help` and `pawl help <command>` list (`init`, `start`,
  `stop`, `send`, `allow-protected`, `permissions`, `ui`, `status`, `attach`, `set`, `config`, `doctor`,
  `clean`, `update-check`, `test-notify`, `ntfy-topic`, `version`, `help`).
- **Settings keys** in `~/.pawl/config.env`, `~/.pawl/repos/<folder>.env` and `<repo>/.pawl.env`:
  `NTFY_TOPIC`, `REVIEWER`, `AUTO_PUSH`, `WATCHDOG_INTERVAL`, `STALL_MINUTES`, `MAX_HOOK_BLOCKS`,
  `MAX_REVIEW_BLOCKS`, `REVIEW_TIMEOUT`, `CI_TIMEOUT`, `HOOK_TIMEOUT`, `PERMISSION_MODE`,
  `PROTECTED_MODE`, `PROTECTED_REGEX`, `AUTO_DISMISS`, `UPDATE_CHECK`, `VERIFY_CMD`, `ALLOW_REGEX`,
  `FORBIDDEN_REGEX`, and the permission answers `PERMIT_INSTALL`, `PERMIT_NETWORK`, `PERMIT_COMMANDS`,
  `DENY_PATHS`.
- **Dashboard slash commands**: the ones `/help` lists (see [dashboard.md](dashboard.md#slash-commands)).
- **Exit codes**
  - `verify.sh`: `0` checks passed, `1` a check failed, `2` not a Git repo or folder missing,
    `64` unknown option.
  - `review.sh`: `0` OK (or no reviewer, or nothing to review), `2` a reviewer reported issues,
    `3` no usable review (a reviewer failed, timed out or gave no verdict), `64` unknown reviewer.
  - `pawl`: `0` success, `1` an error (the message says what to do).
- **Files in `~/.pawl/state/<session>/`** that you or your tools may read: `repo`, `prompt.txt`
  (the goal), `run-state` (state, time, detail; tab separated), `base-sha`, `last-verify.log` (its
  `RESULT:` line), `review.md`, `notes/assumptions.md`, `settings.env`, `watchdog.log`. Other files
  there are internal and can change in any release.

## How things are removed

A command, flag, settings key, slash command or file listed above is removed only in a new major
version, and only after one minor release in which it still works but prints a deprecation warning that
names the replacement. Renamed settings keep being read under their old name during that time (as the
`auto-claude` names still are).

Not part of the interface: the text of messages and notifications, the dashboard layout, internal
functions in `lib.sh`, and anything under `tui/src`.
