#!/usr/bin/env bash
# Prepare a fresh agent-loop worktree. It runs inside the worktree, with
# MAIN_ROOT pointing at your main checkout.
set -euo pipefail

# Built assets are gitignored, so a new worktree has none. tailwindcss-rails
# apps need the CSS built before system tests render properly.
if [ -f config/tailwind.config.js ] || [ -f app/assets/tailwind/application.css ]; then
  bin/rails tailwindcss:build
fi

# Gitignored config the test environment needs, copied from your checkout.
# Add files here only if your tests can't run without them.
# cp "$MAIN_ROOT/.env.test" .env.test
