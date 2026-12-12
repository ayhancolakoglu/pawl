# auto-claude

Lass [Claude Code](https://code.claude.com) auf deinem Mac (oder Linux-Rechner) **autonom, geprüft und überwacht** durcharbeiten – ohne Zusatzkosten über dein bestehendes Abo. Ein kleines Bash-Setup, das Claude Codes eigene Bausteine (`/goal`, Stop-Hook, Auto-Modus) mit einer harten Qualitätsprüfung, einem Watchdog und optionalen Zweit-Reviewern (Gemini „agy“, OpenAI „codex“) verbindet.

> Unabhängiges Community-Projekt, nicht mit Anthropic, OpenAI oder Google verbunden. Nutzung auf eigene Verantwortung (siehe [Sicherheit](#sicherheit--datenschutz)).

## Was es tut

| Baustein | Aufgabe |
|---|---|
| `auto-claude` | Startet Claude Code in einer `tmux`-Session (mit `caffeinate`, damit der Mac wach bleibt) und gibt ein Ziel per `/goal` vor. |
| `stop-hook.sh` + `verify.sh` | Bevor Claude „fertig“ sein darf, laufen Prüfungen (Lint, Typen, Tests, Check auf verbotene Dateien). Rot → Claude bekommt den Fehler zurück und arbeitet weiter. |
| `review.sh` | Optional: `agy` und/oder `codex` prüfen den Diff als unabhängige, lesende Zweitmeinung. |
| `watchdog.sh` | Beobachtet die Session: schickt nach „Automatic continue stopped“ einen Fortsetzungs-Prompt, meldet Hänger, offene Rückfragen und das Ende. |
| `notify.sh` | macOS-Mitteilung + optional Push aufs Handy via [ntfy](https://ntfy.sh) (nur kurze Statusmeldungen). |

Die globale `~/.claude/settings.json` wird **nicht** verändert: Der Hook wird nur per `claude --settings ~/.auto-claude/hook-settings.json` für auto-claude-Läufe geladen.

## Voraussetzungen

- macOS (getestet) oder Linux, `bash` ≥ 3.2, `git`, `perl` (ist auf macOS vorhanden)
- [Claude Code](https://code.claude.com) mit Abo-Login
- `tmux` (`brew install tmux`)
- Optional: `gh` (Push/CI), `uv` / `npm` / `cargo` für die automatische Prüf-Erkennung, `agy` (Antigravity/Gemini), `codex` (`npm install -g @openai/codex` bzw. mit `--prefix ~/.local` ohne sudo)

## Installation

```bash
git clone <dieses-repo> ~/Projects/auto-claude
cd ~/Projects/auto-claude
./install.sh          # legt Symlinks in ~/.auto-claude und ~/.local/bin an
auto-claude doctor    # prüft Voraussetzungen
```

`install.sh` ist idempotent, überschreibt nie deine `config.env` und erzeugt beim ersten Mal ein zufälliges ntfy-Thema (`--no-topic` verhindert das). Git-Änderungen am Repo wirken sofort, weil nur verlinkt wird.

## Schnellstart

```bash
# Plan abarbeiten lassen
auto-claude start ~/Projects/mein-projekt --plan docs/PLAN.md

# Eigenes Ziel, mit Zweit-Reviewern und automatischem Push (nie --force, nie auf main/master)
auto-claude start ~/Projects/mein-projekt --goal "Alle Tests grün und Feature X fertig" --reviewer both --push

auto-claude status        # Überblick
auto-claude attach        # live zuschauen / eingreifen (lösen: Strg+B, dann D)
auto-claude stop          # beenden
```

Beim ersten Start in einem neuen Ordner fragt Claude Code ggf. nach Vertrauen für den Ordner – einmal bestätigen (`attach`). Der Watchdog meldet dich, falls Claude auf eine Eingabe wartet.

## Befehle

| Befehl | Wirkung |
|---|---|
| `start <repo> [--goal "…"] [--plan datei] [--push] [--reviewer agy\|codex\|both\|none] [--name n]` | Session `ac-<ordner>` starten |
| `attach [name]` | Verbinden |
| `status` | Sessions, letzte Prüfung, Watchdog, Einstellungen |
| `stop [name]` | Session + zugehörigen Watchdog beenden |
| `test-notify` | Testmeldung |
| `ntfy-topic` | Abo-Adresse für die ntfy-App anzeigen |
| `doctor` | Voraussetzungen prüfen |

## Konfiguration

Datei `~/.auto-claude/config.env` (Vorlage: [`config.env.example`](config.env.example), Rechte 600, **nicht** im Git):

| Variable | Standard | Bedeutung |
|---|---|---|
| `NTFY_TOPIC` | zufällig | ntfy-Thema; leer = nur macOS-Mitteilungen |
| `REVIEWER` | `none` | `none`, `agy`, `codex` oder `both` |
| `AUTO_PUSH` | `0` | `1` = nach grüner Prüfung `git push` + `gh run watch` |
| `WATCHDOG_INTERVAL` | 120 | Sekunden zwischen Prüfungen |
| `STALL_MINUTES` | 25 | Minuten ohne Bildschirmänderung bis zur Meldung |
| `MAX_HOOK_BLOCKS` | 5 | So oft schickt der Hook Claude bei roter Prüfung zurück, dann Meldung |
| `MAX_REVIEW_BLOCKS` | 2 | So oft dürfen Reviewer-Funde Claude zurückschicken |
| `REVIEW_TIMEOUT` | 600 | Sekunden pro Reviewer |
| `PERMISSION_MODE` | `auto` | Claude-Berechtigungsmodus (z. B. `acceptEdits` als Fallback) |

### Pro Repo anpassen

Ohne das Repo anzufassen: `~/.auto-claude/repos/<ordnername>.env`, oder `<repo>/.auto-claude.env`. Gelesen werden nur `VERIFY_CMD`, `ALLOW_REGEX`, `FORBIDDEN_REGEX`, `REVIEWER`, `AUTO_PUSH`, `MAX_HOOK_BLOCKS`, `MAX_REVIEW_BLOCKS` (kein Shell-Sourcing). Beispiel: [`examples/repo.env.example`](examples/repo.env.example).

### Was `verify.sh` prüft

1. **Verbotene Dateien** in Änderungen (Arbeitsbaum, Index, unpushte Commits): standardmäßig `eingang/`, `testdaten/`, `ausgabe/`, `*.xlsx`, `*.xls`, `*.csv`, `.env*` – Ausnahmen: `tests/fixtures/golden/` und `.env.example`. Anpassbar über `FORBIDDEN_REGEX` / `ALLOW_REGEX`. Es werden nur Dateinamen gemeldet, nie Inhalte.
2. **Python/uv** (`pyproject.toml`): `ruff check`, `ruff format --check`, `mypy` (falls konfiguriert), `pytest` (falls vorhanden)
3. **Node** (`package.json` mit Test-Skript): `npm test`
4. **Rust** (`Cargo.toml`): `cargo test`
5. Oder alles ersetzt durch `VERIFY_CMD`.
6. Optional bei `AUTO_PUSH=1`: `git push` (nie `--force`, nie auf `main`/`master`) und `gh run watch` auf den CI-Lauf.

Log: `~/.auto-claude/state/<session>/last-verify.log`.

## Reviewer (optional)

`REVIEWER=agy|codex|both` (oder `--reviewer`). Nach grüner Prüfung erhält der Reviewer den Git-Diff, antwortet kurz auf Deutsch und beendet mit `VERDICT: OK` oder `VERDICT: ISSUES`. Bei `ISSUES` bekommt Claude die Funde zurück (höchstens `MAX_REVIEW_BLOCKS`-mal). Ergebnis: `state/<session>/review.md`.

- `both` = erst `agy`, dann `codex`. Ist `codex` nicht installiert oder nicht eingeloggt, wird es **übersprungen** (Hinweis im Log/Review). Einmalig `codex login` ausführen.
- Die Reviewer laufen in einem **leeren Temp-Ordner** (kein Repo-Zugriff, `agy --mode plan`, `codex exec --sandbox read-only`) und sehen nur den Diff; `eingang/`, `*.csv`, `*.xlsx`, `.env*` werden herausgefiltert.

## Push-Nachrichten (ntfy)

1. ntfy-App installieren (Android/iOS), Thema aus `auto-claude ntfy-topic` abonnieren (Server ntfy.sh).
2. `auto-claude test-notify`.

Das Thema ist faktisch ein Passwort: lang und zufällig lassen, nicht teilen. Es werden nur kurze Statusmeldungen gesendet (z. B. „Prüfung grün“, „Blocker“), nie Code oder Daten.

## Sicherheit & Datenschutz

- `auto`-Modus nimmt Claude viele Rückfragen ab. Nutze auto-claude nur in Repos und Ordnern, in denen das für dich vertretbar ist.
- Reviewer senden den (gefilterten) Diff an OpenAI bzw. Google. Bei Kundenprojekten vorher prüfen, ob das vertraglich zulässig ist (z. B. AVV).
- Der Watchdog fasst nur die eigene tmux-Session an; `stop` beendet nur `ac-*`-Sessions und den dazugehörigen Watchdog.
- Tokens/Secrets werden nirgends geloggt; `config.env` hat Rechte 600 und steht in `.gitignore`.
- Der Watchdog erkennt die Meldung „Automatic continue stopped“ anhand des Bildschirmtexts; ändert Claude Code diese Formulierung, muss das Muster in `watchdog.sh` angepasst werden.

## Dateien

```
auto-claude          CLI (start/attach/status/stop/…)
lib.sh               gemeinsame Funktionen, Config-Loader
verify.sh            Prüfungen (+ optional Push/CI)
stop-hook.sh         Claude-Stop-Hook (JSON-Block bei Fehlern)
review.sh            Zweit-Reviewer (agy/codex/both)
watchdog.sh          tmux-Überwachung
notify.sh            macOS-Mitteilung + ntfy
install.sh           Symlinks + Erstkonfiguration
config.env.example   Konfigurationsvorlage
hook-settings.json.tmpl  Vorlage der Hook-Einstellungen
tests/smoke.sh       Selbsttest (keine echten Claude-/Reviewer-Läufe)
```

Laufzeitdaten (`~/.auto-claude/state/<session>/`): `last-verify.log`, `review.md`, `assumptions.md` (Entscheidungen, die Claude statt einer Rückfrage getroffen hat), `watchdog.log`.

## Tests

```bash
bash tests/smoke.sh
```

Prüft Syntax, Hilfe/Status, `verify.sh` (grün/rot/Golden-Ausnahme), Stop-Hook-JSON inkl. Block-Limit, Reviewer mit Attrappen und den Watchdog gegen eine Test-tmux-Session.

## Deinstallation

```bash
rm ~/.local/bin/auto-claude && rm -r ~/.auto-claude   # Achtung: löscht auch config.env und state/
```

## Lizenz

[MIT](LICENSE)
