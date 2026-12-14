#!/bin/bash
# install.sh - symlinks this repo into ~/.pawl and ~/.local/bin/pawl.
# Usage: ./install.sh [--no-topic]    (--no-topic: do not generate a random ntfy topic)
#        ./install.sh --uninstall      (removes the symlinks; keeps config.env and state/)
# Idempotent: an existing config.env and state/ are left untouched.
set -euo pipefail
REPO_DIR="$(cd "$(dirname "$0")" && pwd -P)"
AC_HOME="${AC_HOME:-${PAWL_HOME:-$HOME/.pawl}}"
BIN="$HOME/.local/bin"
FILES="pawl auto-claude lib.sh notify.sh notify-hook.sh verify.sh stop-hook.sh review.sh watchdog.sh"
LEGACY="$HOME/.auto-claude"
MAKE_TOPIC=1
case "${1:-}" in
  --no-topic) MAKE_TOPIC=0 ;;
  --uninstall)
    for f in $FILES README.md cli; do [ -L "$AC_HOME/$f" ] && rm -f "$AC_HOME/$f"; done
    for b in pawl auto-claude; do [ -L "$BIN/$b" ] && rm -f "$BIN/$b"; done
    rm -f "$AC_HOME/hook-settings.json"
    echo "Uninstalled. Your settings and run data are still in $AC_HOME (delete it with: rm -r $AC_HOME)."
    exit 0 ;;
  '') ;;
  -h|--help) sed -n '2,5p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  *) echo "Unknown option: $1 (use --no-topic or --uninstall)" >&2; exit 1 ;;
esac

# Before the rename everything lived in ~/.auto-claude. Move it to ~/.pawl (and leave a link behind),
# unless a run from that time is still active: its hook still points at the old folder.
if [ "$AC_HOME" = "$HOME/.pawl" ] && [ -d "$LEGACY" ] && [ ! -L "$LEGACY" ] && [ ! -e "$AC_HOME" ]; then
  if command -v tmux >/dev/null 2>&1 && grep -q '^ac-' < <(tmux list-sessions -F '#{session_name}' 2>/dev/null); then
    AC_HOME="$LEGACY"
    echo "Note: a run from before the rename is active, so settings stay in $LEGACY for now."
    echo "      Run ./install.sh again after it has ended to move them to ~/.pawl."
  else
    mv "$LEGACY" "$AC_HOME"
    ln -s "$AC_HOME" "$LEGACY"
    echo "Moved $LEGACY to $AC_HOME (auto-claude is now called pawl; $LEGACY links to it)."
  fi
fi

if [ "$AC_HOME" = "$HOME/.pawl" ] && [ -d "$LEGACY" ] && [ ! -L "$LEGACY" ] && [ -d "$AC_HOME" ]; then
  echo "Note: both $LEGACY and $AC_HOME exist. pawl uses $AC_HOME; copy what you still need"
  echo "      (config.env, repos/) from $LEGACY, then remove it."
fi
mkdir -p "$AC_HOME/state" "$AC_HOME/repos" "$BIN"
for f in $FILES; do
  chmod +x "$REPO_DIR/$f"
  ln -sfn "$REPO_DIR/$f" "$AC_HOME/$f"
done
ln -sfn "$REPO_DIR/cli" "$AC_HOME/cli"   # the pawl commands (sourced by pawl)
ln -sfn "$REPO_DIR/README.md" "$AC_HOME/README.md"
ln -sfn "$AC_HOME/pawl" "$BIN/pawl"
ln -sfn "$AC_HOME/auto-claude" "$BIN/auto-claude"   # old name, kept for now

# Hook settings with an absolute path (only for pawl runs; ~/.claude/settings.json stays untouched)
# (the path is quoted in the command, so a home folder with spaces works; escaped for sed)
AC_HOME_SED="$(printf '%s' "$AC_HOME" | sed 's/[\\&|]/\\&/g')"
sed "s|__AC_HOME__|$AC_HOME_SED|g" "$REPO_DIR/hook-settings.json.tmpl" > "$AC_HOME/hook-settings.json"

# Create config.env (never overwrite it)
if [ ! -f "$AC_HOME/config.env" ]; then
  cp "$REPO_DIR/config.env.example" "$AC_HOME/config.env"
fi
chmod 600 "$AC_HOME/config.env"
if [ "$MAKE_TOPIC" -eq 1 ] && grep -Eq '^NTFY_TOPIC=("")?$' "$AC_HOME/config.env"; then
  # openssl is not on every minimal Linux; /dev/urandom is
  topic="ac-$(openssl rand -hex 12 2>/dev/null || od -An -N12 -tx1 /dev/urandom | tr -d ' \n')"
  sed "s|^NTFY_TOPIC=.*|NTFY_TOPIC=\"$topic\"|" "$AC_HOME/config.env" > "$AC_HOME/config.env.tmp"
  mv "$AC_HOME/config.env.tmp" "$AC_HOME/config.env"
  chmod 600 "$AC_HOME/config.env"
  echo "A random ntfy topic was written to $AC_HOME/config.env (to subscribe: pawl ntfy-topic)."
fi

# Make sure ~/.local/bin is on PATH for zsh and bash (without changing existing lines).
# bash reads ~/.bashrc in a Linux terminal and ~/.bash_profile in a macOS login shell.
rcfile=""
case "$(basename "${SHELL:-}")" in
  zsh) rcfile="$HOME/.zshrc" ;;
  bash) if [ "$(uname -s)" = Darwin ]; then rcfile="$HOME/.bash_profile"; else rcfile="$HOME/.bashrc"; fi ;;
esac
case ":$PATH:" in *":$BIN:"*) rcfile="" ;; esac   # already on PATH: nothing to add
if [ -n "$rcfile" ] && ! grep -qs '\.local/bin' "$rcfile" 2>/dev/null; then
  printf '\n# pawl\nexport PATH="$HOME/.local/bin:$PATH"\n' >> "$rcfile"
  echo "Added a PATH line to $rcfile - open a new terminal."
fi
echo "Installed pawl. Next: pawl doctor   (then: pawl help)"
case ":$PATH:" in *":$BIN:"*) ;; *) echo "Note: $BIN is not on your PATH yet - open a new terminal or add it to your shell profile." ;; esac
