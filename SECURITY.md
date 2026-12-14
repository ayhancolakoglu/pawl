# Security policy

## Reporting a vulnerability

Please report security problems privately, not in a public issue: open the repository's
**Security** tab and choose **Report a vulnerability** (GitHub private vulnerability reporting).
Include what you found, how to reproduce it, and which version (`pawl version`) you used.

You will get an answer within a week. Once a fix is released, the advisory is published with credit
to you, unless you prefer otherwise.

## Supported versions

pawl is still 0.x: only the newest release gets fixes. Update with `git pull && ./install.sh`
(`pawl doctor` tells you when a newer release exists).

## Scope

pawl runs Claude Code with broad permissions on your machine. What it protects and what it does not
(it is not a sandbox) is described in [docs/security.md](docs/security.md). Problems in Claude Code,
Codex or Antigravity themselves belong to their vendors.
