#!/usr/bin/env bash
# Runs in each fresh worktree before the agent starts. A new worktree has no
# node_modules, and the agent needs them to run the tests while it works.
set -euo pipefail
npm ci --silent
