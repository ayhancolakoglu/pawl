#!/bin/bash
# install.sh - symlinks this repo into ~/.auto-claude and ~/.local/bin/auto-claude.
# Usage: ./install.sh [--no-topic]    (--no-topic: do not generate a random ntfy topic)
# Idempotent: an existing config.env and state/ are left untouched.
set -euo pipefail
REPO_DIR="$(cd "$(dirname "$0")" && pwd -P)"
AC_HOME="${AC_HOME:-$HOME/.auto-claude}"
BIN="$HOME/.local/bin"
MAKE_TOPIC=1
[ "${1:-}" = "--no-topic" ] && MAKE_TOPIC=0

mkdir -p "$AC_HOME/state" "$AC_HOME/repos" "$BIN"
for f in auto-claude lib.sh notify.sh verify.sh stop-hook.sh review.sh watchdog.sh; do
  chmod +x "$REPO_DIR/$f"
  ln -sfn "$REPO_DIR/$f" "$AC_HOME/$f"
done
ln -sfn "$REPO_DIR/README.md" "$AC_HOME/README.md"
ln -sfn "$AC_HOME/auto-claude" "$BIN/auto-claude"

# Hook settings with an absolute path (only for auto-claude runs; ~/.claude/settings.json stays untouched)
sed "s|__AC_HOME__|$AC_HOME|g" "$REPO_DIR/hook-settings.json.tmpl" > "$AC_HOME/hook-settings.json"

# Create config.env (never overwrite it)
if [ ! -f "$AC_HOME/config.env" ]; then
  cp "$REPO_DIR/config.env.example" "$AC_HOME/config.env"
fi
chmod 600 "$AC_HOME/config.env"
if [ "$MAKE_TOPIC" -eq 1 ] && grep -Eq '^NTFY_TOPIC=("")?$' "$AC_HOME/config.env"; then
  topic="ac-$(openssl rand -hex 12)"
  sed "s|^NTFY_TOPIC=.*|NTFY_TOPIC=\"$topic\"|" "$AC_HOME/config.env" > "$AC_HOME/config.env.tmp"
  mv "$AC_HOME/config.env.tmp" "$AC_HOME/config.env"
  chmod 600 "$AC_HOME/config.env"
  echo "A random ntfy topic was written to $AC_HOME/config.env (to subscribe: auto-claude ntfy-topic)."
fi

# Make sure ~/.local/bin is on PATH for zsh (without changing existing lines)
if [ -n "${ZSH_VERSION:-}" ] || [ "$(basename "${SHELL:-}")" = "zsh" ]; then
  if ! grep -qs '\.local/bin' "$HOME/.zshrc" 2>/dev/null; then
    printf '\n# auto-claude\nexport PATH="$HOME/.local/bin:$PATH"\n' >> "$HOME/.zshrc"
    echo "Added a PATH line to ~/.zshrc - open a new terminal."
  fi
fi
echo "Installed. Check with: auto-claude doctor"
