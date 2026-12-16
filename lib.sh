#!/bin/bash
# lib.sh - shared helper functions for pawl (loaded via "source").
# Compatible with Bash 3.2 (the default Bash on macOS).

# Home of settings and run state: $PAWL_HOME, else ~/.pawl. Installs from before the rename keep
# working from ~/.auto-claude until install.sh moves them.
if [ -z "${AC_HOME:-}" ]; then
  if [ -n "${PAWL_HOME:-}" ]; then AC_HOME="$PAWL_HOME"
  elif [ ! -e "$HOME/.pawl" ] && [ -d "$HOME/.auto-claude" ]; then AC_HOME="$HOME/.auto-claude"
  else AC_HOME="$HOME/.pawl"; fi
fi
AC_STATE_ROOT="$AC_HOME/state"
# Directory of these scripts (used for calls between scripts)
# shellcheck disable=SC2034
AC_BIN_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The version lives in one place, the VERSION file next to the scripts (release-please bumps it).
# shellcheck disable=SC2034  # used by the scripts that source this file
AC_VERSION="$(cat "$AC_BIN_DIR/VERSION" 2>/dev/null || echo unknown)"

# How this copy was installed: "homebrew" (the formula writes INSTALL_SOURCE), "git" (a clone) or
# "archive" (an unpacked release tarball, set up with install.sh).
ac_install_kind() {
  if [ -f "$AC_BIN_DIR/INSTALL_SOURCE" ]; then head -n1 "$AC_BIN_DIR/INSTALL_SOURCE"
  elif [ -e "$AC_BIN_DIR/.git" ]; then echo git
  else echo archive; fi
}

# ac_commit: the short commit this copy was built from (COMMIT in a release archive, else git), or nothing
ac_commit() {
  local c=""
  if [ -f "$AC_BIN_DIR/COMMIT" ]; then c="$(head -n1 "$AC_BIN_DIR/COMMIT")"
  elif [ -e "$AC_BIN_DIR/.git" ] && command -v git >/dev/null 2>&1; then
    c="$(git -C "$AC_BIN_DIR" rev-parse HEAD 2>/dev/null || true)"
  fi
  case "$c" in *[!0-9a-f]*|'') return 0 ;; esac
  echo "${c:0:7}"
}

# ac_version_line: "pawl 1.2.3 (abc1234)", or "pawl 1.2.3" when the commit is unknown
ac_version_line() {
  local c; c="$(ac_commit)"
  echo "pawl $AC_VERSION${c:+ ($c)}"
}

# ac_first_run: a Homebrew install has no install.sh step, so the first pawl command creates the
# settings folder and config.env (with a random ntfy topic) the way install.sh would.
ac_first_run() {
  local topic
  [ ! -e "$AC_HOME/config.env" ] || return 0
  mkdir -p "$AC_HOME/state" "$AC_HOME/repos" || return 0
  cp "$AC_BIN_DIR/config.env.example" "$AC_HOME/config.env" 2>/dev/null || : > "$AC_HOME/config.env"
  chmod 600 "$AC_HOME/config.env"
  topic="ac-$(openssl rand -hex 12 2>/dev/null || od -An -N12 -tx1 /dev/urandom | tr -d ' \n')"
  if grep -Eq '^NTFY_TOPIC=("")?$' "$AC_HOME/config.env"; then
    sed "s|^NTFY_TOPIC=.*|NTFY_TOPIC=\"$topic\"|" "$AC_HOME/config.env" > "$AC_HOME/config.env.tmp" \
      && mv "$AC_HOME/config.env.tmp" "$AC_HOME/config.env" && chmod 600 "$AC_HOME/config.env"
  fi
  echo "pawl: created $AC_HOME/config.env (random ntfy topic: pawl ntfy-topic). Next: pawl doctor" >&2
}

# Tools may live in any of these locations (tmux/gh via Homebrew, claude/codex/uv in ~/.local/bin).
export PATH="$PATH:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$HOME/.cargo/bin"

# ac_pkg_hint <package>: how to install a package on this machine (Homebrew, apt, dnf, pacman ...)
ac_pkg_hint() {
  if [ "$(uname -s 2>/dev/null)" = Darwin ] || command -v brew >/dev/null 2>&1; then echo "brew install $1"
  elif command -v apt-get >/dev/null 2>&1; then echo "sudo apt install $1"
  elif command -v dnf >/dev/null 2>&1; then echo "sudo dnf install $1"
  elif command -v pacman >/dev/null 2>&1; then echo "sudo pacman -S $1"
  elif command -v zypper >/dev/null 2>&1; then echo "sudo zypper install $1"
  else echo "install $1 with your package manager"; fi
}

# Loads config.env and applies overrides from environment variables (AC_REVIEWER, AC_AUTO_PUSH).
ac_load_config() {
  if [ -f "$AC_HOME/config.env" ]; then
    # shellcheck disable=SC1091
    . "$AC_HOME/config.env"
  fi
  NTFY_TOPIC="${NTFY_TOPIC:-}"
  REVIEWER="${REVIEWER:-none}"
  AUTO_PUSH="${AUTO_PUSH:-0}"
  WATCHDOG_INTERVAL="${WATCHDOG_INTERVAL:-120}"
  STALL_MINUTES="${STALL_MINUTES:-25}"
  MAX_HOOK_BLOCKS="${MAX_HOOK_BLOCKS:-5}"
  MAX_REVIEW_BLOCKS="${MAX_REVIEW_BLOCKS:-2}"
  REVIEW_TIMEOUT="${REVIEW_TIMEOUT:-600}"
  HOOK_TIMEOUT="${HOOK_TIMEOUT:-1800}"
  CI_TIMEOUT="${CI_TIMEOUT:-900}"
  AUTO_DISMISS="${AUTO_DISMISS:-1}"
  UPDATE_CHECK="${UPDATE_CHECK:-1}"
  PERMISSION_MODE="${PERMISSION_MODE:-auto}"
  VERIFY_CMD="${VERIFY_CMD:-}"
  ALLOW_REGEX="${ALLOW_REGEX:-}"
  FORBIDDEN_REGEX="${FORBIDDEN_REGEX:-}"
  PROTECTED_REGEX="${PROTECTED_REGEX:-}"
  PROTECTED_MODE="${PROTECTED_MODE:-block}"
  ac_apply_env_overrides
}

# Values set by "pawl start" via the environment win over config.env and the per-repo files.
ac_apply_env_overrides() {
  if [ -n "${AC_REVIEWER:-}" ]; then REVIEWER="$AC_REVIEWER"; fi
  if [ -n "${AC_AUTO_PUSH:-}" ]; then AUTO_PUSH="$AC_AUTO_PUSH"; fi
}

# Settings changed for a running session ("pawl set ..." or /reviewer, /auto-push in the dashboard)
# live in state/<session>/settings.env and win over everything else. Only REVIEWER and AUTO_PUSH are read.
ac_apply_session_settings() { # <session>
  local file="$AC_STATE_ROOT/$1/settings.env"
  [ -n "$1" ] && [ -f "$file" ] || return 0
  ac_read_env_file "$file" REVIEWER AUTO_PUSH
}

# ac_read_env_file <file> <allowed keys...>: reads KEY=VALUE lines without sourcing the file.
ac_read_env_file() {
  local file="$1" line key val k
  shift
  [ -f "$file" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ''|\#*) continue ;; esac
    case "$line" in *=*) ;; *) continue ;; esac
    key="${line%%=*}"
    val="${line#*=}"
    val="${val#\"}"; val="${val%\"}"; val="${val#\'}"; val="${val%\'}"
    for k in "$@"; do
      if [ "$key" = "$k" ]; then printf -v "$key" '%s' "$val"; fi
    done
  done < "$file"
}

# ac_set_env_value <file> <KEY> <value> [<KEY> <value> ...]: sets KEY="value" in a settings file
# (creates it if needed), replacing an existing KEY= line and keeping everything else (comments
# included). Several keys go in with one rename, so nobody reads the file with only some of them.
ac_set_env_value() {
  local file="$1" tmp keys="" i
  shift
  mkdir -p "$(dirname "$file")"
  tmp="$file.tmp.$$"
  for ((i = 1; i < $#; i += 2)); do keys="$keys|${!i}"; done
  if [ -f "$file" ]; then
    grep -Ev "^(${keys#|})=" "$file" > "$tmp" || true
  else
    : > "$tmp"
  fi
  while [ $# -ge 2 ]; do printf '%s="%s"\n' "$1" "$2" >> "$tmp"; shift 2; done
  if [ -f "$file" ]; then chmod --reference="$file" "$tmp" 2>/dev/null || chmod "$(ac_file_mode "$file")" "$tmp" 2>/dev/null || true; fi
  mv "$tmp" "$file"
}
ac_file_mode() { stat -f '%Lp' "$1" 2>/dev/null || stat -c '%a' "$1" 2>/dev/null || echo 600; }

# ---------------------------------------------------------------------------------------------------
# Reviewers. REVIEWER is an ordered list: "none", "agy", "codex", "claude", "agy,codex" (run in this order) ...
# "both" is kept as a shorthand for "agy,codex". Known reviewers: AC_KNOWN_REVIEWERS.
# ---------------------------------------------------------------------------------------------------
AC_KNOWN_REVIEWERS="agy codex claude"

# ac_reviewer_list <value>: prints the reviewers one per line (nothing for none), or fails on an unknown name.
ac_reviewer_list() {
  local v r seen=" " out=""
  v="$(printf '%s' "${1:-none}" | tr 'A-Z,+' 'a-z  ')"
  for r in $v; do
    case "$r" in
      none|off|'') continue ;;
      both) r="agy codex" ;;
    esac
    for x in $r; do
      case " $AC_KNOWN_REVIEWERS " in *" $x "*) ;; *) return 1 ;; esac
      case "$seen" in *" $x "*) continue ;; esac
      seen="$seen$x "; out="$out$x
"
    done
  done
  printf '%s' "$out"
}

# ac_reviewer_canon <value>: canonical form ("none", "agy", "codex,agy" ...); fails on an unknown name.
ac_reviewer_canon() {
  local l
  l="$(ac_reviewer_list "$1")" || return 1
  if [ -z "$l" ]; then echo none; else printf '%s' "$l" | paste -sd, -; fi
}

# ac_reviewer_set_slot <current> <slot> <name|none>: sets reviewer slot N (1-based). If the name is in
# another slot already, the two swap places; "none" clears the slot; a slot past the end appends.
ac_reviewer_set_slot() {
  local slot="$2" name="$3" r i n=0 old=0 displaced="" out=""
  local cur
  cur="$(ac_reviewer_list "$1")" || return 1
  case "$slot" in ''|*[!0-9]*|0) return 1 ;; esac
  case "$name" in none|off) name="" ;; *) [ "$(ac_reviewer_list "$name" | wc -l | tr -d ' ')" = 1 ] || return 1 ;; esac
  for r in $cur; do
    n=$((n + 1))
    [ "$r" = "$name" ] && old=$n
    [ "$n" -eq "$slot" ] && displaced="$r"
  done
  i=0
  for r in $cur; do
    i=$((i + 1))
    if [ "$i" -eq "$slot" ]; then out="$out $name"
    elif [ "$i" -eq "$old" ]; then out="$out $displaced"
    else out="$out $r"; fi
  done
  [ "$slot" -gt "$n" ] && out="$out $name"
  ac_reviewer_canon "$out"
}

# ac_bool <value>: prints 1 or 0 for on/off style values, fails otherwise.
ac_bool() {
  case "$(printf '%s' "$1" | tr 'A-Z' 'a-z')" in
    1|on|yes|true|enable|enabled) echo 1 ;;
    0|off|no|false|disable|disabled) echo 0 ;;
    *) return 1 ;;
  esac
}

# Reads optional per-repo settings. The files are NOT sourced; only a whitelist
# of KEY=VALUE lines is read. Sources (later ones win):
#   1. <repo>/.pawl.env
#   2. ~/.pawl/repos/<folder-name>.env   (outside the repo, nothing needed inside it)
# ac_load_repo_env <repo> [session]: inside a pawl run, both are read from the copies that
# "pawl start" froze in state/<session>/repo-env.start and repos-env.start, so Claude cannot weaken
# its own checks (VERIFY_CMD, REVIEWER=none, MAX_HOOK_BLOCKS=0 ...) by editing either file during the
# run. Changes during a run go through "pawl set" (state/<session>/settings.env), which you drive.
ac_load_repo_env() {
  local repo="$1" session="${2:-}" file inrepo outside
  inrepo="$(ac_repo_settings_file "$repo")"
  outside="$(ac_repo_env_file "$repo")"
  if [ -n "$session" ] && [ -f "$AC_STATE_ROOT/$session/repo-env.start" ]; then
    inrepo="$AC_STATE_ROOT/$session/repo-env.start"
  fi
  if [ -n "$session" ] && [ -f "$AC_STATE_ROOT/$session/repos-env.start" ]; then
    outside="$AC_STATE_ROOT/$session/repos-env.start"
  fi
  for file in "$inrepo" "$outside"; do
    ac_read_env_file "$file" VERIFY_CMD ALLOW_REGEX FORBIDDEN_REGEX REVIEWER AUTO_PUSH MAX_HOOK_BLOCKS MAX_REVIEW_BLOCKS \
      PROTECTED_REGEX PROTECTED_MODE HOOK_TIMEOUT CI_TIMEOUT REVIEW_TIMEOUT AUTO_DISMISS
  done
  ac_apply_env_overrides
  ac_apply_session_settings "$session"
}

# <repo>/.pawl.env, or <repo>/.auto-claude.env from before the rename
ac_repo_settings_file() {
  if [ ! -f "$1/.pawl.env" ] && [ -f "$1/.auto-claude.env" ]; then printf '%s\n' "$1/.auto-claude.env"
  else printf '%s\n' "$1/.pawl.env"; fi
}

# Run names: tmux sessions "pawl-<name>"; runs started before the rename are "ac-<name>".
# shellcheck disable=SC2034  # used by pawl
ac_session_re='^(pawl|ac)-'

# ~/.pawl/repos/<folder-name>.env for a repo path
ac_repo_env_file() { printf '%s/repos/%s.env\n' "$AC_HOME" "$(basename "$1")"; }

# Runs a command with a time limit (macOS has no "timeout"). Usage: ac_run_timeout 60 cmd args...
ac_run_timeout() {
  local secs="$1"; shift
  perl -e 'alarm shift @ARGV; exec @ARGV or die "exec failed: $!\n"' "$secs" "$@"
}

# SHA-1 of stdin: shasum (macOS, most Linux) or sha1sum (coreutils) as a fallback.
ac_sha() { if command -v shasum >/dev/null 2>&1; then shasum; else sha1sum; fi; }

# Fingerprint of the repo state (HEAD + status + diff) to avoid unnecessary repeated work.
ac_fingerprint() {
  ( cd "$1" 2>/dev/null && {
      git rev-parse HEAD 2>/dev/null
      git status --porcelain --untracked-files=all 2>/dev/null
      git diff HEAD 2>/dev/null | ac_sha
    } | ac_sha | cut -d' ' -f1 )
}

# Session base: the commit HEAD pointed to when "pawl start" ran (state/<session>/base-sha).
# "root" means the repo had no commits yet. verify.sh and review.sh compare against it so that every
# commit made during the session is covered, not only the last one or the uncommitted changes.
# ac_session_base <state-dir>: prints a tree-ish to diff against, or nothing if unknown (run inside the repo).
ac_session_base() {
  local b
  b="$(cat "$1/base-sha" 2>/dev/null || true)"
  case "$b" in
    '') return 0 ;;
    root) git hash-object -t tree /dev/null ;;
    *) if git cat-file -e "$b^{commit}" 2>/dev/null; then printf '%s\n' "$b"; fi ;;
  esac
}
# ac_session_log_range <state-dir>: rev range of the commits made during the session, or nothing.
ac_session_log_range() {
  local b
  b="$(cat "$1/base-sha" 2>/dev/null || true)"
  git rev-parse --verify -q HEAD >/dev/null 2>&1 || return 0
  case "$b" in
    '') return 0 ;;
    root) printf 'HEAD\n' ;;
    *) if git cat-file -e "$b^{commit}" 2>/dev/null; then printf '%s..HEAD\n' "$b"; fi ;;
  esac
}

ac_sanitize_name() { printf '%s' "$1" | tr -c 'A-Za-z0-9_-' '-' | sed 's/--*/-/g; s/^-//; s/-$//'; }
ac_now() { date '+%Y-%m-%d %H:%M:%S'; }

# ac_tilde <path>: ~ and ~/... to $HOME (a path from the dashboard or a script reaches pawl unexpanded)
ac_tilde() { case "$1" in "~") printf '%s\n' "$HOME" ;; \~/*) printf '%s/%s\n' "$HOME" "${1#\~/}" ;; *) printf '%s\n' "$1" ;; esac; }

# ---------------------------------------------------------------------------------------------------
# Protected files: the files that decide what "the checks pass" means (tests, lint/type/test configs,
# CI workflows, .claude/, .pawl.env). Claude works inside the repo, so it could loosen them; pawl
# compares them with the session base on every check.
#   block   a change that weakens the checks: a deleted test file, more skip/only markers in a test file,
#           a changed check config, changed check settings in package.json/pyproject.toml/setup.cfg/
#           Cargo.toml, anything changed under .claude/ or in .pawl.env. With PROTECTED_MODE=block (default)
#           the checks fail until you allow it (pawl allow-protected, /allow in the dashboard).
#   report  an ordinary change to an existing test file: shown to the reviewers and in the notification.
# PROTECTED_MODE=report never blocks, off turns the check off. PROTECTED_REGEX adds files that block
# when they change.
# ---------------------------------------------------------------------------------------------------
AC_TEST_RE='(^|/)(tests?|__tests__|spec|specs)/|(^|/)test_[^/]*\.py$|(^|/)conftest\.py$|_test\.(py|go|rs|rb)$|\.(test|spec)\.[cm]?[jt]sx?$|_spec\.rb$|Tests?\.(java|kt|cs|swift)$'
AC_CHECK_CONFIG_RE='(^|/)(\.?ruff\.toml|\.?mypy\.ini|pytest\.ini|tox\.ini|\.coveragerc|\.flake8|\.?pylintrc|pyrightconfig\.json|tsconfig[^/]*\.json|\.eslintrc[^/]*|eslint\.config\.[^/]*|\.eslintignore|\.prettierrc[^/]*|biome\.jsonc?|jest\.config\.[^/]*|vitest\.config\.[^/]*|karma\.conf\.[^/]*|\.mocharc[^/]*|\.nycrc[^/]*|clippy\.toml|\.golangci\.ya?ml|\.pre-commit-config\.ya?ml|codecov\.ya?ml)$|^\.github/workflows/'
# Changed even when the file is new: these configure Claude Code or pawl itself.
AC_AGENT_CONFIG_RE='^\.claude/|(^|/)\.pawl\.env$|(^|/)\.auto-claude\.env$'
AC_SKIP_MARKER_RE='@pytest\.mark\.(skip|xfail)|pytest\.(skip|xfail)\(|(^|[^A-Za-z0-9_])collect_ignore(_glob)?[[:space:]]*[+]?=|@unittest\.(skip|expectedFailure)|(it|test|describe|context|suite)\.(skip|only|todo|fixme)[(]|(^|[^A-Za-z0-9_.])(xit|xdescribe|xtest|xcontext|fit|fdescribe)[(]|t\.Skip(Now|f)?[(]|#\[ignore|@(Disabled|Ignore)([^A-Za-z]|$)'

# _ac_check_sections <path> : the check-related part of a mixed file read from stdin
_ac_check_sections() {
  case "$1" in
    *package.json)
      perl -MJSON::PP -e 'local $/; my $j = eval { decode_json(<STDIN>) } or do { print "unparsable\n"; exit 0 };
        my %o; my $s = ref $j->{scripts} eq "HASH" ? $j->{scripts} : {};
        for (sort keys %$s) { $o{"scripts.$_"} = $s->{$_} if /test|lint|check|type|format|cover|ci|verify/i }
        for (qw(jest eslintConfig prettier nyc c8 vitest ava mocha)) { $o{$_} = $j->{$_} if exists $j->{$_} }
        print JSON::PP->new->canonical->encode(\%o), "\n"' 2>/dev/null ;;
    *)
      awk '/^[[:space:]]*\[/ { p = ($0 ~ /^[[:space:]]*[[][[]?(tool[.](ruff|mypy|pytest|coverage|pyright|black|isort|flake8|pylint|bandit)|flake8|mypy|tool:pytest|coverage:|pylint|isort|pycodestyle|lints|workspace[.]lints)/) } p' ;;
  esac
}

# _ac_base_has_checks <base>: true if the session base already had tests or check configs. Then a NEW
# check config (e.g. a pytest.ini next to pyproject.toml, which wins over it) blocks too; in a fresh
# project (pawl init) creating the first configs is ordinary work and is only reported.
_ac_base_has_checks() {
  grep -Eq "$AC_CHECK_CONFIG_RE|$AC_TEST_RE|(^|/)(package\.json|pyproject\.toml|setup\.cfg|Cargo\.toml)\$" \
    < <(git ls-tree -r --name-only "$1" 2>/dev/null)
}

# ac_protected_scan <state-dir>: run inside the repo. Prints one line per protected change:
#   <block|report> TAB <kind> TAB <path> TAB <id>     (id: what an approval covers, "deleted" for a removal)
# Renames count as a deletion plus a new file (--no-renames): moving a test or a config out of the
# protected paths is a deletion. A file removed from Git but left on disk counts as deleted too.
ac_protected_scan() {
  local sdir="$1" base st p src old_exists before after id extra_re had_checks=0
  [ "${PROTECTED_MODE:-block}" = "off" ] && return 0
  base="$(ac_session_base "$sdir")"
  [ -n "$base" ] || return 0
  extra_re="${PROTECTED_REGEX:-}"
  _ac_base_has_checks "$base" && had_checks=1
  { git -c core.quotepath=off diff --name-status --no-renames "$base" 2>/dev/null
    git -c core.quotepath=off ls-files --others --exclude-standard 2>/dev/null | sed 's/^/A	/'
  } | sort -u | while IFS='	' read -r st p; do
    [ -n "$p" ] || continue
    old_exists=0; git cat-file -e "$base:$p" 2>/dev/null && old_exists=1
    # A symlink is read only when it points at a regular file (not /dev/zero or a pipe); its id covers
    # the target path and content, so an approval does not survive a change behind the link.
    src="$p"
    if [ "$st" = "D" ] || [ ! -e "$p" ]; then id="deleted"   # git's deletion and a dangling symlink win
    elif [ -L "$p" ]; then
      [ -f "$p" ] || src=/dev/null
      id="link-$( { readlink "$p"; printf '\0'; cat "$src"; } 2>/dev/null | ac_sha | cut -d' ' -f1)"
    else id="$(ac_sha < "$p" | cut -d' ' -f1)"; fi
    if grep -Eq "$AC_AGENT_CONFIG_RE" <<<"$p"; then
      printf 'block\tagent-config\t%s\t%s\n' "$p" "$id"
    elif { [ -n "$extra_re" ] && grep -Eq "$extra_re" <<<"$p"; } \
         || grep -Eq "$AC_CHECK_CONFIG_RE" <<<"$p"; then
      if [ "$old_exists" -eq 1 ]; then printf 'block\tcheck-config\t%s\t%s\n' "$p" "$id"
      elif [ "$had_checks" -eq 1 ]; then printf 'block\tnew-check-config\t%s\t%s\n' "$p" "$id"
      else printf 'report\tnew-check-config\t%s\t%s\n' "$p" "$id"; fi
    elif grep -Eq '(^|/)(package\.json|pyproject\.toml|setup\.cfg|Cargo\.toml)$' <<<"$p"; then
      if [ "$old_exists" -eq 1 ]; then
        before="$(git show "$base:$p" 2>/dev/null | _ac_check_sections "$p")"
        after="$( { [ "$id" != deleted ] && cat "$src"; } 2>/dev/null | _ac_check_sections "$p")"
        # The approval covers the check settings, not the whole file: adding a dependency later
        # does not need a new approval, changing the check settings again does.
        [ "$before" = "$after" ] || printf 'block\tcheck-settings\t%s\t%s\n' "$p" "$(printf '%s' "$after" | ac_sha | cut -d' ' -f1)"
      fi
    elif grep -Eq "$AC_TEST_RE" <<<"$p"; then
      if [ "$id" = "deleted" ]; then
        [ "$old_exists" -eq 1 ] && printf 'block\tdeleted-test\t%s\t%s\n' "$p" "$id"
        continue
      fi
      before=0
      [ "$old_exists" -eq 1 ] && before="$(git show "$base:$p" 2>/dev/null | grep -Ec "$AC_SKIP_MARKER_RE")"
      after="$(grep -Ec "$AC_SKIP_MARKER_RE" "$src" 2>/dev/null)"
      if [ "${after:-0}" -gt "${before:-0}" ]; then
        printf 'block\tskip-marker\t%s\t%s\n' "$p" "$id"
      elif [ "$old_exists" -eq 1 ]; then
        printf 'report\ttest-changed\t%s\t%s\n' "$p" "$id"
      fi
    fi
  done
}

# Human-readable kind
ac_protected_label() {
  case "$1" in
    agent-config) echo "Claude Code / pawl settings changed" ;;
    check-config) echo "check config changed" ;;
    new-check-config) echo "new check config" ;;
    check-settings) echo "check settings changed" ;;
    deleted-test) echo "test file deleted" ;;
    skip-marker) echo "new skip/only marker in a test" ;;
    test-changed) echo "test file changed" ;;
    *) echo "$1" ;;
  esac
}

# ac_protected_pending <scan-output-file> <allowed-file>: the "block" lines you have not allowed yet
ac_protected_pending() {
  local line k
  [ -f "$1" ] || return 0
  while IFS= read -r line; do
    case "$line" in block*) ;; *) continue ;; esac
    k="${line#block	}"
    if [ -f "$2" ] && grep -Fxq "$k" "$2"; then continue; fi
    printf '%s\n' "$line"
  done < "$1"
}

# ---------------------------------------------------------------------------------------------------
# Time budget of the Stop hook. Claude Code kills a hook after its timeout (HOOK_TIMEOUT, written into
# the run's hook-settings.json at start). The hook sets AC_HOOK_DEADLINE (epoch seconds, with a margin);
# verify.sh and review.sh never wait past it, so a slow reviewer or CI run ends as "not confirmed"
# instead of the whole hook being killed with its result lost.
# ---------------------------------------------------------------------------------------------------
ac_int() { case "$1" in ''|*[!0-9]*) echo "$2" ;; *) echo "$1" ;; esac; }

# ac_time_left: seconds until AC_HOOK_DEADLINE (a large number when no deadline is set)
ac_time_left() {
  local d; d="$(ac_int "${AC_HOOK_DEADLINE:-}" 0)"
  if [ "$d" -eq 0 ]; then echo 999999; return; fi
  local left=$((d - $(date +%s)))
  [ "$left" -lt 0 ] && left=0
  echo "$left"
}

# ac_budget <wanted-seconds>: the wanted time limit, cut down to the time the hook has left
ac_budget() {
  local want left; want="$(ac_int "$1" 600)"; left="$(ac_time_left)"
  if [ "$left" -lt "$want" ]; then echo "$left"; else echo "$want"; fi
}

# ac_hook_estimate <state-dir>: prints "<total> <verify> <review> <ci>" in seconds for one stop:
# the last check's duration (or 300 s), REVIEW_TIMEOUT once (reviewers run in parallel) and
# 60 s for the push + CI_TIMEOUT when AUTO_PUSH is on.
ac_hook_estimate() {
  local v r=0 c=0
  v="$(ac_int "$(cat "$1/last-verify-seconds" 2>/dev/null)" 300)"
  if [ -n "$(ac_reviewer_list "$REVIEWER" 2>/dev/null)" ]; then r="$(ac_int "$REVIEW_TIMEOUT" 600)"; fi
  if [ "$AUTO_PUSH" = "1" ]; then c=$(( 60 + $(ac_int "$CI_TIMEOUT" 900) )); fi
  echo "$((v + r + c)) $v $r $c"
}

# ac_budget_warning <state-dir>: a one-line warning when one stop can take longer than HOOK_TIMEOUT
ac_budget_warning() {
  local est total v r c h
  est="$(ac_hook_estimate "$1")"
  set -- $est
  total="$1" v="$2" r="$3" c="$4"
  h="$(ac_int "$HOOK_TIMEOUT" 1800)"
  [ "$total" -le "$h" ] && return 0
  echo "Warning: one stop can take ${total}s (checks ~${v}s + review ${r}s + push/CI ${c}s), more than HOOK_TIMEOUT=${h}s. Whatever does not fit is reported as not confirmed, never as passed. Raise HOOK_TIMEOUT or lower REVIEW_TIMEOUT/CI_TIMEOUT."
}

# ac_hook_settings_json <bin-dir> <timeout> [allow-file] [deny-file]: the Claude Code settings for one
# run: the Stop hook with its timeout, a Notification hook that tells you right away when Claude Code
# asks for a permission or shows a question, and the run's permission rules (one rule per line).
ac_hook_settings_json() {
  perl -MJSON::PP -e '
    my ($bin, $t, $af, $df) = @ARGV;
    sub rules { my $f = shift; return [] unless $f && open(my $h, "<", $f); my @r = grep { length } map { chomp; $_ } <$h>; return \@r }
    my $j = { hooks => {
      Stop => [{ hooks => [{ type => "command", command => sprintf("bash \"%s/stop-hook.sh\"", $bin), timeout => 0 + $t }] }],
      Notification => [{ matcher => "permission_prompt|elicitation_dialog",
        hooks => [{ type => "command", command => sprintf("bash \"%s/notify-hook.sh\"", $bin), timeout => 30 }] }],
    } };
    my ($a, $d) = (rules($af), rules($df));
    $j->{permissions} = { allow => $a, deny => $d } if @$a || @$d;
    print JSON::PP->new->pretty->canonical->encode($j)' "$1" "$2" "${3:-}" "${4:-}"
}

# ---------------------------------------------------------------------------------------------------
# Permissions asked before the run (pawl permissions, and at init/start in a terminal). The answers are
# saved per repo in ~/.pawl/repos/<folder>.env and become real Claude Code allow/deny rules in the run's
# own settings file; nothing is written into the repo or into your global Claude settings.
#   PERMIT_INSTALL=1|0   may Claude add packages (npm install/add, pip/uv add, cargo add, brew ...)
#   PERMIT_NETWORK=1|0   may Claude fetch web pages and use curl/wget
#   PERMIT_COMMANDS      extra command prefixes Claude may always run, comma separated ("docker compose,make")
#   DENY_PATHS           folders or files in the repo Claude must not read or edit, comma separated
# ---------------------------------------------------------------------------------------------------
# shellcheck disable=SC2034  # PERMS_ASKED is read by pawl
ac_load_permissions() { # <repo> [session]: reads the answers (frozen copy inside a run)
  PERMIT_INSTALL="1"; PERMIT_NETWORK="1"; PERMIT_COMMANDS=""; DENY_PATHS=""; PERMS_ASKED=""
  local f; f="$(ac_repo_env_file "$1")"
  if [ -n "${2:-}" ] && [ -f "$AC_STATE_ROOT/$2/repos-env.start" ]; then f="$AC_STATE_ROOT/$2/repos-env.start"; fi
  ac_read_env_file "$f" PERMIT_INSTALL PERMIT_NETWORK PERMIT_COMMANDS DENY_PATHS PERMS_ASKED
}

# ac_permission_rules <repo> <state-dir> <allow-out> <deny-out>: writes the rules, one per line
ac_permission_rules() {
  local repo="$1" sd="$2" allow="$3" deny="$4" c p old_ifs
  : > "$allow"; : > "$deny"
  # Always: no force push, no sudo, and the run's own settings and state stay out of reach of the
  # file tools (Claude may still write its notes in state/<session>/notes/).
  printf '%s\n' 'Bash(git push --force *)' 'Bash(git push -f *)' 'Bash(git push --force-with-lease *)' 'Bash(sudo *)' \
    "Read(/$AC_HOME/config.env)" "Edit(/$AC_HOME/config.env)" "Edit(/$AC_HOME/repos/**)" "Edit(/$AC_HOME/*.json)" \
    "Edit(/$AC_HOME/state/*/*)" >> "$deny"
  # Its notes folder (no --add-dir: newer Claude Code asks to trust such a folder and exits)
  printf 'Edit(/%s/notes/**)\n' "${sd%/}" >> "$allow"
  if [ "${PERMIT_INSTALL:-1}" = "0" ]; then
    printf '%s\n' 'Bash(npm install *)' 'Bash(npm i *)' 'Bash(npm add *)' 'Bash(pnpm add *)' 'Bash(yarn add *)' \
      'Bash(pip install *)' 'Bash(pip3 install *)' 'Bash(uv add *)' 'Bash(uv pip install *)' 'Bash(poetry add *)' \
      'Bash(cargo add *)' 'Bash(cargo install *)' 'Bash(go get *)' 'Bash(go install *)' 'Bash(gem install *)' \
      'Bash(brew install *)' 'Bash(apt-get install *)' 'Bash(apt install *)' >> "$deny"
  fi
  if [ "${PERMIT_NETWORK:-1}" = "0" ]; then
    printf '%s\n' 'WebFetch' 'WebSearch' 'Bash(curl *)' 'Bash(wget *)' >> "$deny"
  fi
  old_ifs="$IFS"; IFS=','
  for c in $PERMIT_COMMANDS; do
    c="$(printf '%s' "$c" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//; s/[[:space:]]*\*$//')"
    [ -n "$c" ] && printf 'Bash(%s *)\n' "$c" >> "$allow"
  done
  for p in $DENY_PATHS; do
    p="$(printf '%s' "$p" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//; s|^\./||; s|/*$||')"
    [ -n "$p" ] || continue
    printf 'Read(/%s/%s)\nRead(/%s/%s/**)\nEdit(/%s/%s)\nEdit(/%s/%s/**)\n' "$repo" "$p" "$repo" "$p" "$repo" "$p" "$repo" "$p" >> "$deny"
  done
  IFS="$old_ifs"
}

# ---------------------------------------------------------------------------------------------------
# Dialogs in Claude Code, in one place (watchdog.sh and the dashboard use them).
#   harmless: tips, "what's new", plugin/LSP recommendations, feedback surveys. With AUTO_DISMISS=1
#             (default) the watchdog closes them with Esc, logs it and tells you once.
#   access:   anything that grants access (workspace trust, permission questions). Never answered
#             automatically; you are told right away, with the question.
# ---------------------------------------------------------------------------------------------------
# shellcheck disable=SC2034  # used by watchdog.sh
AC_DIALOG_ACCESS_RE='Do you trust|one you trust|Do you want to (proceed|make this edit|create|allow|run)|requires? (your )?(approval|permission)|Allow (this|once|always)|Yes, and don.t ask again'
# shellcheck disable=SC2034
AC_DIALOG_HARMLESS_RE='[Rr]ecommended (plugin|extension)|[Ii]nstall (the )?(plugin|extension|LSP)|[Ll]anguage server|[Ww]hat.s new|[Rr]elease notes|How is Claude doing|[Rr]ate (this|your) (session|conversation)|[Ff]eedback survey'
# shellcheck disable=SC2034
AC_DIALOG_ANY_RE='Do you want to|Do you trust|one you trust|\(y/n\)|\[Y/n\]|Enter to confirm|Esc to cancel|Esc to (close|dismiss|skip)'
# shellcheck disable=SC2034
AC_CONTINUE_RE='Automatic continue stopped|automatic continue.*(stopped|paused)'
# shellcheck disable=SC2034
AC_LIMIT_RE='usage limit|limit (reached|will reset)|resets? (at|in) '

# ac_screen_class <screen-text>: what the watchdog sees, in its order: continue, limit, access, harmless,
# dialog or none (tests/screens/ holds captured screens for each class)
ac_screen_class() {
  local t
  t="$(printf '%s\n' "$1" | tail -n 15)"
  if grep -Eiq "$AC_CONTINUE_RE" <<<"$1"; then echo continue
  elif grep -Eiq "$AC_LIMIT_RE" <<<"$t"; then echo limit
  elif grep -Eq "$AC_DIALOG_ACCESS_RE" <<<"$t"; then echo access
  elif grep -Eq "$AC_DIALOG_HARMLESS_RE" <<<"$t" && grep -Eiq "$AC_DIALOG_ANY_RE" <<<"$t"; then echo harmless
  elif grep -Eiq "$AC_DIALOG_ANY_RE" <<<"$t"; then echo dialog
  else echo none; fi
}

# ac_limit_reset <screen-text on stdin>: the reset time Claude Code shows for a usage limit, or nothing
ac_limit_reset() {
  grep -Eio '(resets?|reset at|available again)( at| in| on)? ([a-z]{3,9}\.? [0-9]{1,2},? (at )?)?[0-9]{1,2}(:[0-9]{2})? ?([ap]m|hours?|hrs?|h|minutes?|mins?|m)?( (and )?[0-9]{1,2} ?(minutes?|mins?|m))?( \([^)]*\))?|try again (at|in) [^.]*' | tail -n 1
}

# ac_epoch_time <seconds since the epoch>: local "HH:MM" (macOS and Linux date differ)
ac_epoch_time() { perl -MPOSIX -e 'print strftime("%H:%M", localtime($ARGV[0]))' "$1"; }

# ac_limit_epoch <reset text> <now>: the reset as seconds since the epoch, or nothing if it can't be read.
# "in 2 hours", "in 2h 30m", "in 30 minutes" count from now; a clock time ("5pm", "17:30", with an
# optional "(Area/City)" or "(UTC)" time zone) is its next occurrence, or today's if it passed less than
# an hour ago; with a date ("Dec 20, 5pm", "Oct 9 at 10:30am") it is that day.
ac_limit_epoch() {
  perl -MPOSIX -e '
    my ($t, $now) = @ARGV; $t //= "";
    if ($t =~ /\bin\s+(\d+)\s*(hours?|hrs?|h|minutes?|mins?|m)\b(?:\s*(?:and\s*)?(\d+)\s*(?:minutes?|mins?|m)\b)?/i) {
      my ($n, $unit, $more) = ($1, lc $2, $3 // 0);
      print $now + $n * ($unit =~ /^m/ ? 60 : 3600) + $more * 60; exit;
    }
    my %mon = (jan=>0, feb=>1, mar=>2, apr=>3, may=>4, jun=>5, jul=>6, aug=>7, sep=>8, oct=>9, nov=>10, dec=>11);
    my ($md, $dd);                                       # an optional date: "Dec 20, 5pm"
    if ($t =~ /\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?\s+(\d{1,2})\b,?/i) {
      ($md, $dd) = ($mon{lc $1}, $2); $t = $'"'"';
    }
    exit unless $t =~ /\b(\d{1,2})(?::(\d{2}))?\s*([ap]m)?\b/i;
    my ($h, $m, $ap) = ($1, $2, lc($3 // ""));
    exit unless defined $m || $ap;                       # a bare number is not a time
    $m //= 0;
    exit if $h > 23 || $m > 59 || ($ap && ($h < 1 || $h > 12));
    $h = $h % 12 + ($ap eq "pm" ? 12 : 0) if $ap;
    my ($tz) = $ARGV[0] =~ /\(([A-Za-z_]+(?:\/[A-Za-z0-9_+-]+)*)\)/;
    $tz = "UTC" if $tz && $tz =~ /^(UTC|GMT)$/i;
    if ($tz && -e "/usr/share/zoneinfo/$tz") { $ENV{TZ} = $tz; POSIX::tzset(); }
    my @l = localtime($now);
    if (defined $md) {                                   # this year, or next year if it has passed
      my $e = POSIX::mktime(0, $m, $h, $dd, $md, $l[5], 0, 0, -1);
      $e = POSIX::mktime(0, $m, $h, $dd, $md, $l[5] + 1, 0, 0, -1) if $e < $now - 3600;
      print $e; exit;
    }
    for my $d (-1 .. 1) {                               # today, or tomorrow if more than an hour ago
      my $e = POSIX::mktime(0, $m, $h, $l[3] + $d, $l[4], $l[5], 0, 0, -1);   # (calendar days: DST-safe)
      if ($e >= $now - 3600 && $e <= $now + 82800) { print $e; exit; }
    }
  ' "$1" "$2" 2>/dev/null
}

# ac_set_run_state <state-dir> <state> [detail]: working | waiting | limit | idle | finished | stopped | ended | crashed
ac_set_run_state() { printf '%s\t%s\t%s\n' "$2" "$(ac_now)" "${3:-}" > "$1/run-state"; }

# ac_trust_delta: reads a screen with Claude Code's folder trust dialog on stdin and prints how many lines
# its "Yes" answer is below the cursor (negative: above), or x if it shows no such choice. The order of the
# answers is not fixed: older versions list "1. Yes, proceed" first, 2.1.x "No, exit" first.
ac_trust_delta() {
  perl -ne 'BEGIN { $n = 0; $cur = -1; $yes = -1 }
    next unless /^\s*(\x{e2}\x{9d}\x{af}|>)?\s*(?:\d+\.\s*)?(Yes|No)\b/;
    my ($mark, $word) = ($1, $2);
    $cur = $n if defined $mark;
    $yes = $n if $word eq "Yes" && $yes < 0;
    $n++;
    END { print(($cur < 0 || $yes < 0) ? "x\n" : ($yes - $cur) . "\n") }'
}

# ac_trust_accept <tmux-target>: moves the cursor of Claude Code's folder trust dialog to "Yes" (checking
# the screen after every key) and confirms it. Returns 1 without confirming when no Yes is selected.
ac_trust_accept() {
  local t="$1" d _
  for _ in 1 2 3 4 5 6; do
    d="$(tmux capture-pane -p -t "$t" 2>/dev/null | ac_trust_delta)"   # the visible screen only
    case "$d" in
      0) tmux send-keys -t "$t" Enter; return 0 ;;
      ""|x) return 1 ;;
      -*) tmux send-keys -t "$t" Up ;;
      *) tmux send-keys -t "$t" Down ;;
    esac
    sleep 0.5
  done
  return 1
}

# ac_exit_reason <screen-file>: a fixed, short reason for Claude Code's exit taken from its last screen
# (never the screen text itself: it can hold anything), or nothing
ac_exit_reason() {
  [ -f "$1" ] || return 0
  if grep -Eiq "folder isn.t trusted|didn.t start because this folder" "$1"; then echo "the folder is not trusted in Claude Code"
  elif grep -Eiq "not logged in|please run /login|invalid api key" "$1"; then echo "Claude Code is not logged in"
  fi
}

# ---------------------------------------------------------------------------------------------------
# Config validation: every settings file is checked line by line, with the file and line in each error.
# ---------------------------------------------------------------------------------------------------
AC_INT_KEYS="WATCHDOG_INTERVAL STALL_MINUTES MAX_HOOK_BLOCKS MAX_REVIEW_BLOCKS REVIEW_TIMEOUT HOOK_TIMEOUT CI_TIMEOUT"
AC_BOOL_KEYS="AUTO_PUSH AUTO_DISMISS PERMIT_INSTALL PERMIT_NETWORK UPDATE_CHECK"
AC_REGEX_KEYS="ALLOW_REGEX FORBIDDEN_REGEX PROTECTED_REGEX"
AC_TEXT_KEYS="NTFY_TOPIC VERIFY_CMD PERMIT_COMMANDS DENY_PATHS PERMS_ASKED"
AC_PERMISSION_MODES="default acceptEdits plan auto dontAsk bypassPermissions"

# ac_check_value <KEY> <value>: prints the problem with one setting, or nothing
ac_check_value() {
  local k="$1" v="$2" rc
  case " $AC_INT_KEYS " in *" $k "*)
    case "$v" in ''|*[!0-9]*) echo "must be a whole number (seconds/minutes/count), got \"$v\"" ;;
      *) [ "$v" -gt 0 ] 2>/dev/null || echo "must be greater than 0" ;; esac
    return 0 ;; esac
  case " $AC_BOOL_KEYS " in *" $k "*)
    case "$v" in 0|1) ;; *) echo "must be 1 or 0, got \"$v\"" ;; esac; return 0 ;; esac
  case " $AC_REGEX_KEYS " in *" $k "*)
    [ -z "$v" ] && return 0
    rc=0; printf '' | grep -Eq -- "$v" 2>/dev/null || rc=$?
    [ "$rc" -le 1 ] || echo "is not a valid regular expression (grep -E)"
    return 0 ;; esac
  case "$k" in
    REVIEWER) ac_reviewer_canon "$v" >/dev/null 2>&1 || echo "unknown reviewer \"$v\" (use agy, codex, claude, both, none or a list such as agy,codex)" ;;
    PERMISSION_MODE) case " $AC_PERMISSION_MODES " in *" $v "*) ;; *) echo "unknown mode \"$v\" (Claude Code knows: $AC_PERMISSION_MODES)" ;; esac ;;
    PROTECTED_MODE) case "$v" in block|report|off) ;; *) echo "must be block, report or off, got \"$v\"" ;; esac ;;
    *) case " $AC_TEXT_KEYS " in *" $k "*) ;; *) echo "unknown setting (typo?)" ;; esac ;;
  esac
}

# ac_check_config_file <file>: prints "file:line: KEY problem" for each bad line; fails if there was an
# error (an unknown key is only a warning)
ac_check_config_file() {
  local file="$1" line n=0 key val msg bad=0
  [ -f "$file" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    line="${line#"${line%%[![:space:]]*}"}"; line="${line#export }"
    case "$line" in ''|\#*) continue ;; esac
    case "$line" in [A-Z_]*=*) ;; *) continue ;; esac
    key="${line%%=*}"; val="${line#*=}"
    case "$val" in \"*\"*) val="${val#\"}"; val="${val%%\"*}" ;; \'*\'*) val="${val#\'}"; val="${val%%\'*}" ;; *) val="${val%% \#*}" ;; esac
    msg="$(ac_check_value "$key" "$val")"
    case "$msg" in
      '') ;;
      "unknown setting"*) echo "$file:$n: $key $msg, ignored (warning)" ;;  # a warning, not an error
      *) echo "$file:$n: $key $msg"; bad=1 ;;
    esac
  done < "$file"
  [ "$bad" -eq 0 ]
}

# ac_check_config [repo]: checks config.env, ~/.pawl/repos/<folder>.env and <repo>/.pawl.env
ac_check_config() {
  local bad=0
  ac_check_config_file "$AC_HOME/config.env" || bad=1
  if [ -n "${1:-}" ]; then
    ac_check_config_file "$(ac_repo_env_file "$1")" || bad=1
    ac_check_config_file "$(ac_repo_settings_file "$1")" || bad=1
  fi
  [ "$bad" -eq 0 ]
}

# ---------------------------------------------------------------------------------------------------
# Claude Code version: pawl needs /goal (2.1.139), --settings and --permission-mode auto.
# ---------------------------------------------------------------------------------------------------
# shellcheck disable=SC2034  # used by cli/doctor.sh and cli/start.sh
AC_CLAUDE_MIN_VERSION="2.1.139"

# ac_version_ge <a> <b>: true if version a >= b (numeric, dot-separated, a leading "v" ignored)
ac_version_ge() {
  local a="${1#v}" b="${2#v}" i x y
  a="${a%%[!0-9.]*}"; b="${b%%[!0-9.]*}"
  for i in 1 2 3 4; do
    x="$(printf '%s' "$a" | cut -d. -f"$i")"; y="$(printf '%s' "$b" | cut -d. -f"$i")"
    x="${x:-0}"; y="${y:-0}"
    [ "$x" -gt "$y" ] 2>/dev/null && return 0
    [ "$x" -lt "$y" ] 2>/dev/null && return 1
  done
  return 0
}

# ac_claude_version: the installed Claude Code version ("2.1.346"), or nothing
# (AC_CLAUDE_VERSION overrides it, for tests with a fake claude)
ac_claude_version() {
  if [ -n "${AC_CLAUDE_VERSION:-}" ]; then echo "$AC_CLAUDE_VERSION"; return 0; fi
  claude --version </dev/null 2>/dev/null | grep -Eo '[0-9]+\.[0-9]+\.[0-9]+' | head -n 1
}

# ---------------------------------------------------------------------------------------------------
# Housekeeping: logs that grow with every stop are cut back to their newest part.
# ---------------------------------------------------------------------------------------------------
AC_LOG_MAX_BYTES="${AC_LOG_MAX_BYTES:-1048576}"

# ac_cap_log <file> [max-bytes]: keeps the newest half when the file is bigger than max-bytes
ac_cap_log() {
  local f="$1" max="${2:-$AC_LOG_MAX_BYTES}" size
  [ -f "$f" ] || return 0
  size="$(wc -c < "$f" | tr -d ' ')"
  [ "$size" -gt "$max" ] 2>/dev/null || return 0
  { echo "[... older lines removed by pawl, log kept below $max bytes ...]"; tail -c $((max / 2)) "$f" | sed '1d'; } > "$f.cap.$$" \
    && cat "$f.cap.$$" > "$f"; rm -f "$f.cap.$$"
}

# ac_run_for_repo <repo> [except-session]: the running pawl session that works in this repo, if any
ac_run_for_repo() {
  local repo="$1" except="${2:-}" s r
  for s in $(tmux list-sessions -F '#{session_name}' 2>/dev/null | grep -E '^(pawl|ac)-' || true); do
    [ "$s" = "$except" ] && continue
    r="$(cat "$AC_STATE_ROOT/$s/repo" 2>/dev/null || true)"
    if [ -n "$r" ] && [ "$r" = "$repo" ]; then echo "$s"; return 0; fi
  done
  return 1
}

# ---------------------------------------------------------------------------------------------------
# Update notice: at most once a day, ask GitHub for the newest release (UPDATE_CHECK=0 turns it off).
# Only the public releases list is fetched; nothing about you or your runs is sent.
# ---------------------------------------------------------------------------------------------------
AC_GITHUB_REPO="ayhancolakoglu/pawl"
AC_UPDATE_FILE="$AC_HOME/update-check"

# ac_update_refresh [--force]: refreshes $AC_UPDATE_FILE ("<epoch>\t<latest-version>") when older than a day
ac_update_refresh() {
  local now last latest
  [ "${UPDATE_CHECK:-1}" = "1" ] || return 0
  now="$(date +%s)"
  last="$(cut -f1 "$AC_UPDATE_FILE" 2>/dev/null || echo 0)"
  latest="$(cut -f2 "$AC_UPDATE_FILE" 2>/dev/null || true)"
  # A saved result older than the installed version (you just updated) is out of date: ask again
  if [ -n "$latest" ] && [ "$AC_VERSION" != unknown ] && ! ac_version_ge "$latest" "$AC_VERSION"; then last=0; fi
  if [ "${1:-}" != "--force" ] && [ $((now - ${last:-0})) -lt 86400 ] 2>/dev/null; then return 0; fi
  command -v curl >/dev/null 2>&1 || return 0
  latest="$(curl -fsSL --max-time 5 -H 'Accept: application/vnd.github+json' \
      "https://api.github.com/repos/$AC_GITHUB_REPO/releases?per_page=10" 2>/dev/null \
    | perl -MJSON::PP -e 'local $/; my $r = eval { decode_json(<STDIN>) } || []; for (@$r) { next if $_->{draft}; print $_->{tag_name}; last }' 2>/dev/null)" || latest=""
  mkdir -p "$AC_HOME"
  if [ -n "$latest" ]; then printf '%s\t%s\n' "$now" "${latest#v}" > "$AC_UPDATE_FILE"
  else printf '%s\t%s\n' "$now" "$(cut -f2 "$AC_UPDATE_FILE" 2>/dev/null)" > "$AC_UPDATE_FILE"; fi
}

# ac_update_latest: the newest release from the last check, never older than the installed version
ac_update_latest() {
  local latest
  latest="$(cut -f2 "$AC_UPDATE_FILE" 2>/dev/null || true)"
  [ -n "$latest" ] || return 0
  if [ "$AC_VERSION" != unknown ] && ! ac_version_ge "$latest" "$AC_VERSION"; then echo "$AC_VERSION"; else echo "$latest"; fi
}

# ac_update_available: prints the newer version if the last check found one, else nothing
ac_update_available() {
  local latest
  [ "${UPDATE_CHECK:-1}" = "1" ] || return 0
  latest="$(cut -f2 "$AC_UPDATE_FILE" 2>/dev/null || true)"
  [ -n "$latest" ] && [ "$AC_VERSION" != unknown ] || return 0
  if ! ac_version_ge "$AC_VERSION" "$latest"; then echo "$latest"; fi
}
