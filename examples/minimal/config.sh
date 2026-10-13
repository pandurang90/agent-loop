# The smallest useful agent-loop config: a repo, who may trigger it, and the
# commands the agent may run besides editing files and committing.
REPO="$HOME/code/myapp"
ALLOWED_AUTHORS="your-github-login"
ALLOWED_TOOLS+=("Bash(npm test:*)" "Bash(npm run lint:*)")
