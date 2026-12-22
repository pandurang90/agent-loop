# shellcheck shell=bash disable=SC2034 # sourced by agent-loop, which reads these
# agent-loop settings for a Rails app. The agent-loop script sources this file,
# and every default is listed at the top of that script. Copy this directory
# somewhere outside the repo, such as ~/.config/agent-loop/myapp, edit it, and run:
#   agent-loop --config ~/.config/agent-loop/myapp once --dry-run

REPO="$HOME/code/myapp"              # your checkout
ALLOWED_AUTHORS="your-github-login"  # only these users' issues and comments reach the agent
MERGE_POLICY=label                   # auto-merge only issues that also carry agent:auto-merge
MAX_BUDGET_USD=5
TASK_TIMEOUT_MIN=45
TASKS_PER_DAY=8

ALLOWED_TOOLS+=("Bash(bin/rails test:*)" "Bash(bin/rubocop:*)")

# The reviewer reads the diff against the issue's acceptance criteria. Let it
# run single test files to check a claim; a stronger model is worth it here.
REVIEWER_TOOLS+=("Bash(bin/rails test:*)")
# REVIEWER_MODEL=opus
MAX_REVIEW_ROUNDS=1
MAX_USD_PER_DAY=40

# A desktop notification when something needs you, or a PR is up.
notify_hook() { osascript -e "display notification \"$2\" with title \"$1\"" ; }

# If your architecture notes live in .claude/ (rules, CLAUDE.md alongside
# them), the agent can only update them through the staging handoff.
STAGED_PATHS=(.claude/rules/ CLAUDE.md)

# Dependency, credential and CI changes always need a human: the agent can't
# bundle install, can't see secrets, and mustn't edit the checks that judge it.
PROTECTED_PATHS+=(Gemfile Gemfile.lock config/credentials config/master.key bin/)

# The agent and the hooks run non-interactively, and a version manager's shell
# hooks don't run there. On macOS that leaves `ruby` as the system Ruby, which
# can't load your bundle. Put the right Ruby first on PATH. This is for RVM;
# for rbenv or asdf, prepend their shims directory instead.
_ruby="$(sed 's/^ruby-//' "$REPO/.ruby-version")"
if [ -d "$HOME/.rvm/rubies/ruby-$_ruby" ]; then
  _gems="$HOME/.rvm/gems/ruby-$_ruby"
  export GEM_HOME="$_gems" GEM_PATH="$_gems:$_gems@global"
  export PATH="$_gems/bin:$_gems@global/bin:$HOME/.rvm/rubies/ruby-$_ruby/bin:$PATH"
fi
unset _ruby _gems

# Keep test runs serial. Above 50 tests Rails forks parallel workers, and each
# one reloads the schema.
export PARALLEL_WORKERS=1
