# shellcheck shell=bash
# cli/init.sh - pawl init: prepare a new project (folder, Git repo, .gitignore, docs/PLAN.md).
# Sourced by pawl (after lib.sh and the helpers die/onoff/need); defines functions only.

write_plan_template() { # <file> <idea> <project name>
  local file="$1" idea="$2" name="$3"
  [ -n "$idea" ] || idea="TODO: describe in 1-2 sentences what this project should do and for whom."
  cat > "$file" <<EOF
# Project Plan: $name

## Instructions for autonomous execution

Work through milestones in order, check off completed items in \`docs/PLAN.md\`, keep all verification checks green, and log assumptions instead of stalling.

## Overview & Goals

$idea

- TODO: main goal
- TODO: who uses it and how

## Tech Stack & Project Structure

- TODO: language, frameworks, package manager
- TODO: folder layout

## Milestones

- [ ] M1: Project setup
  - Acceptance: project skeleton exists and the verification commands run.
- [ ] M2: Core functionality
  - Acceptance: TODO
- [ ] M3: User interface / CLI and output
  - Acceptance: TODO
- [ ] M4: Tests, edge cases and documentation
  - Acceptance: all verification commands pass and the README explains how to run the project.

## Verification Commands

\`\`\`bash
# TODO: adjust to the chosen stack, for example:
# uv run ruff check . && uv run mypy . && uv run pytest
# npm test
# cargo test
\`\`\`

## Out of Scope

- TODO
EOF
}

# ask_run_settings <repo>: asks for the reviewers and auto-push of the runs in <repo> (Enter keeps the
# value in brackets) and saves them as the repo's defaults in ~/.pawl/repos/<folder>.env.
ask_run_settings() {
  local repo="$1" f a rv push
  f="$(ac_repo_env_file "$repo")"
  rv="$( (ac_load_repo_env "$repo"; ac_reviewer_canon "$REVIEWER" 2>/dev/null || echo none) )"
  push="$( (ac_load_repo_env "$repo"; echo "${AUTO_PUSH:-0}") )"
  echo "Review and push for runs in $(basename "$repo"):"
  echo "  A second reviewer checks the diff after each step: none, agy (Gemini), codex (ChatGPT),"
  echo "  claude (a separate code review by Claude Code), or a list such as claude,codex."
  while :; do
    printf '  Reviewer [%s] ' "$rv"
    IFS= read -r a || a=""
    [ -n "$a" ] || break
    if a="$(ac_reviewer_canon "$a")"; then rv="$a"; break; fi
    echo "  Unknown reviewer. Use none, agy, codex, claude, or a list such as claude,codex."
  done
  printf '  Push after checks and review pass, then wait for CI (never --force, never main)? [%s] ' "$([ "$push" = 1 ] && echo Y/n || echo y/N)"
  IFS= read -r a || a=""
  case "$a" in [yY]*) push=1 ;; [nN]*) push=0 ;; esac
  ac_set_env_value "$f" REVIEWER "$rv"
  ac_set_env_value "$f" AUTO_PUSH "$push"
  echo "Saved in $f: reviewer $rv, auto-push $(onoff "$push")"
}

# init_usage_error <message>: a wrong call of pawl init, with the usage line
init_usage_error() { echo "pawl init: $1" >&2; echo "Usage: pawl init <dir> [\"idea\"] [--template] [--no-commit] [--force] [--start|--no-start]" >&2; exit 64; }

cmd_init() {
  local dir_arg="" idea="" template=0 nocommit=0 force=0 start=""
  # where the dashboard reads the run to open: only for the start below, never for the planning session
  local ui_open="${AC_UI_OPEN:-}"
  unset AC_UI_OPEN
  while [ $# -gt 0 ]; do
    case "$1" in
      --template) template=1 ;;
      --no-commit) nocommit=1 ;;
      --force) force=1 ;;
      --start) start=1 ;;
      --no-start) start=0 ;;
      -h|--help) help_for init; return 0 ;;
      --*) init_usage_error "unknown option: $1" ;;
      *)
        if [ -z "$dir_arg" ]; then dir_arg="$1"
        elif [ -z "$idea" ]; then idea="$1"
        else init_usage_error "unexpected argument: $1"; fi ;;
    esac
    shift
  done
  [ -n "$dir_arg" ] || init_usage_error "please provide a project directory."
  dir_arg="$(ac_tilde "$dir_arg")"
  # /init "a chess game" (only an idea, no folder) would create a folder named after the idea
  if [ -z "$idea" ] && [ ! -e "$dir_arg" ] && grep -q ' ' <<<"$dir_arg" && ! grep -q '/' <<<"$dir_arg"; then
    init_usage_error "\"$dir_arg\" looks like an idea, not a folder. Give the folder first: pawl init <folder> \"$dir_arg\""
  fi
  need git "Install Git."

  mkdir -p "$dir_arg/docs" || die "cannot create $dir_arg/docs"
  local dir plan
  dir="$(cd "$dir_arg" && pwd -P)" || die "directory not found: $dir_arg"
  plan="$dir/docs/PLAN.md"

  if [ -e "$plan" ] && [ "$force" -eq 0 ]; then
    die "$plan already exists. Nothing was changed. Use --force to overwrite it."
  fi

  if git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "Git repo:   $dir (existing)"
  else
    git -C "$dir" init -q -b main || die "git init failed in $dir"
    echo "Git repo:   $dir (initialized, branch main)"
  fi

  if [ -e "$dir/.gitignore" ]; then
    echo ".gitignore: kept existing file"
  else
    cat > "$dir/.gitignore" <<'EOF'
# Secrets and local environment files
.env
.env.*
!.env.example

# OS files
.DS_Store

# Python
__pycache__/
.venv/

# Node
node_modules/

# Build output
target/

# Logs
*.log
EOF
    echo ".gitignore: created"
  fi

  if [ "$template" -eq 1 ]; then
    write_plan_template "$plan" "$idea" "$(basename "$dir")"
    echo "Plan:       docs/PLAN.md (template written, fill in the TODOs)"
  else
    if [ -z "$idea" ]; then
      if [ -t 0 ]; then
        printf 'What do you want to build? (1-2 sentences): '
        IFS= read -r idea || idea=""
      else
        die "no idea given and no terminal to ask. Pass a short idea or use --template."
      fi
    fi
    need claude "Install Claude Code: https://code.claude.com (or use --template for an offline plan)"
    local sys prompt rc=0
    sys="You are a planning assistant for a new software project. This is a planning session only: do not implement anything, do not create application code, and do not commit. Write everything in English."
    prompt="I want to plan a new project in this folder. My idea: ${idea:-(not given yet, please ask me)}

Please follow these steps:
1. First ask me 3-5 concrete, concise questions, for example about the target users and workflow, the preferred tech stack, must-haves versus things that are deliberately out of scope, UI versus CLI, and the desired checks/tests. Ask them together in one message.
2. Wait for my answers. Ask a short follow-up only if something important is still unclear.
3. Then write a clean, directly actionable docs/PLAN.md with these sections:
   - At the top, the autonomous execution instructions: \"Work through milestones in order, check off completed items in \`docs/PLAN.md\`, keep all verification checks green, and log assumptions instead of stalling.\"
   - Overview & Goals
   - Tech Stack & Project Structure
   - Checkable milestones (\`- [ ] M1: ...\`, M2, M3, M4) with concrete acceptance criteria
   - Verification Commands (linter, typecheck, tests)
   - Out of Scope
   Only create or modify docs/PLAN.md.
4. Show me a short summary and ask me to approve docs/PLAN.md. Adjust it if I want changes. Once I approve, tell me that I can leave Claude with /exit."
    echo "Starting an interactive planning session with Claude Code in $dir ..."
    ( cd "$dir" && claude --append-system-prompt "$sys" "$prompt" ) || rc=$?
    [ "$rc" -eq 0 ] || echo "Note: Claude Code exited with status $rc."
  fi

  if [ ! -f "$plan" ]; then
    echo "docs/PLAN.md was not created. Run 'pawl init $dir_arg' again, or use --template." >&2
    return 1
  fi

  if [ "$nocommit" -eq 0 ]; then
    if [ -f "$dir/.gitignore" ] && ! git -C "$dir" ls-files --error-unmatch -- .gitignore >/dev/null 2>&1; then
      git -C "$dir" add -- .gitignore
    fi
    git -C "$dir" add -- docs/PLAN.md
    if git -C "$dir" diff --cached --quiet -- .gitignore docs/PLAN.md; then
      echo "Commit:     nothing new to commit"
    elif git -C "$dir" commit -q -m "Add initial project plan" -- .gitignore docs/PLAN.md; then
      echo "Commit:     $(git -C "$dir" log -1 --format='%h %s')"
    else
      echo "Warning: commit failed (is your Git user.name/user.email configured?). The files are staged." >&2
    fi
  else
    echo "Commit:     skipped (--no-commit)"
  fi

  if [ -t 0 ] && [ -t 1 ]; then echo; ask_permissions "$dir"; echo; ask_run_settings "$dir"; fi
  echo
  # right after planning, the run can start at once (asked in a terminal, --start / --no-start to decide up front)
  if [ "$start" != 0 ]; then
    local rv push
    rv="$( (ac_load_repo_env "$dir"; ac_reviewer_canon "$REVIEWER" 2>/dev/null || echo "$REVIEWER") )"
    push="$( (ac_load_repo_env "$dir"; onoff "$AUTO_PUSH") )"
    echo "Run settings: reviewer $rv, auto-push $push (change them first: pawl set reviewer agy,codex --repo $(printf '%q' "$dir"))"
  fi
  if [ -z "$start" ]; then
    start=0
    if [ -t 0 ] && [ -t 1 ]; then
      local ans=""
      printf 'Start the autonomous run now? [Y/n] '
      IFS= read -r ans || ans="n"
      case "$ans" in ""|y|Y|yes|YES) start=1 ;; esac
    fi
  fi
  if [ "$start" -eq 1 ]; then
    echo
    ( if [ -n "$ui_open" ]; then export AC_UI_OPEN="$ui_open"; fi; cmd_start "$dir" --plan docs/PLAN.md )
    return
  fi
  echo "Done. Start the autonomous run with:"
  echo "  pawl start $(printf '%q' "$dir_arg") --plan docs/PLAN.md --reviewer both"
}
