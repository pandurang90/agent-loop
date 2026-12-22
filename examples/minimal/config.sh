# shellcheck shell=bash disable=SC2034 # sourced by agent-loop, which reads these
# The smallest useful agent-loop config: a repo, who may trigger it, and the
# commands the agent may run besides editing files and committing.
REPO="$HOME/code/myapp"
ALLOWED_AUTHORS="your-github-login"
ALLOWED_TOOLS+=("Bash(npm test:*)" "Bash(npm run lint:*)")
# The reviewer may run the tests too, to check a claim before it makes it.
REVIEWER_TOOLS+=("Bash(npm test:*)")
