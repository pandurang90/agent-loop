#!/usr/bin/env bash
# The gate: anything that exits non-zero hands the task back instead of opening
# a PR. It runs in the agent's worktree, and BASE_REF is the commit the branch
# started from, if you only want to check what changed.
set -euo pipefail
npm test
npm run lint
