#!/bin/bash
# install.sh - verlinkt dieses Repo nach ~/.auto-claude und ~/.local/bin/auto-claude.
# Aufruf: ./install.sh [--no-topic]    (--no-topic: kein zufälliges ntfy-Thema erzeugen)
# Idempotent: bestehende config.env und state/ bleiben unangetastet.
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

# Hook-Einstellungen mit absolutem Pfad (nur für auto-claude-Läufe; ~/.claude/settings.json bleibt unberührt)
sed "s|__AC_HOME__|$AC_HOME|g" "$REPO_DIR/hook-settings.json.tmpl" > "$AC_HOME/hook-settings.json"

# config.env anlegen (nie überschreiben)
if [ ! -f "$AC_HOME/config.env" ]; then
  cp "$REPO_DIR/config.env.example" "$AC_HOME/config.env"
fi
chmod 600 "$AC_HOME/config.env"
if [ "$MAKE_TOPIC" -eq 1 ] && grep -Eq '^NTFY_TOPIC=("")?$' "$AC_HOME/config.env"; then
  topic="ac-$(openssl rand -hex 12)"
  sed "s|^NTFY_TOPIC=.*|NTFY_TOPIC=\"$topic\"|" "$AC_HOME/config.env" > "$AC_HOME/config.env.tmp"
  mv "$AC_HOME/config.env.tmp" "$AC_HOME/config.env"
  chmod 600 "$AC_HOME/config.env"
  echo "Zufälliges ntfy-Thema wurde in $AC_HOME/config.env gesetzt (zum Abonnieren: auto-claude ntfy-topic)."
fi

# PATH für zsh sicherstellen (ohne bestehende Zeilen zu ändern)
if [ -n "${ZSH_VERSION:-}" ] || [ "$(basename "${SHELL:-}")" = "zsh" ]; then
  if ! grep -qs '\.local/bin' "$HOME/.zshrc" 2>/dev/null; then
    printf '\n# auto-claude\nexport PATH="$HOME/.local/bin:$PATH"\n' >> "$HOME/.zshrc"
    echo "PATH-Zeile in ~/.zshrc ergänzt - neues Terminal öffnen."
  fi
fi
echo "Installiert. Prüfen mit: auto-claude doctor"
