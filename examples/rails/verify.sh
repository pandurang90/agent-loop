#!/usr/bin/env bash
# agent-loop's gate for a Rails app. It runs in the agent's worktree after the
# agent finishes, with BASE_REF set to the commit the branch started from.
#
# Full CI still runs on the PR. This gate catches the cheap failures before a
# PR exists: tests for the files that changed (one file per command, serial),
# rubocop on the changed Ruby, and commits that carry AI attribution.
set -euo pipefail
: "${BASE_REF:?}"

changed=$(git diff --name-only --diff-filter=ACMR "$BASE_REF"...HEAD)
tests=""
code_changed=0

for f in $changed; do
  case "$f" in
    test/*_test.rb) tests="$tests $f" ;;
    # Map a front-end file to the system test that drives it, for example:
    # app/javascript/editor.js) code_changed=1; tests="$tests test/system/editor_test.rb" ;;
    app/*.rb | lib/*.rb)
      code_changed=1
      case "$f" in
        app/*) t="test/${f#app/}" ;;
        lib/*) t="test/lib/${f#lib/}" ;;
      esac
      t="${t%.rb}_test.rb"
      if [ -f "$t" ]; then tests="$tests $t"; fi ;;
    app/views/*)
      # Views are exercised by their controller's tests.
      code_changed=1
      t=$(printf '%s' "${f#app/views/}" | cut -d/ -f1)
      t="test/controllers/${t}_controller_test.rb"
      if [ -f "$t" ]; then tests="$tests $t"; fi ;;
    app/* | lib/* | config/routes.rb | db/migrate/*) code_changed=1 ;;
  esac
done

tests=$(printf '%s\n' $tests | sed '/^$/d' | sort -u)

if [ "$code_changed" = 1 ] && [ -z "$tests" ]; then
  echo "Application code changed but no test file was added, changed or maps to it:"
  printf '  %s\n' $changed
  exit 1
fi

for t in $tests; do
  echo "== bin/rails test $t"
  bin/rails test "$t"
done

rb=$(printf '%s\n' $changed | grep -E '\.(rb|rake)$|^Gemfile$' || true)
if [ -n "$rb" ]; then
  echo "== bin/rubocop"
  bin/rubocop --force-exclusion $rb
fi

if grep -qiE 'co-authored-by:.*(claude|anthropic)|generated with .*claude' < <(git log --format=%B "$BASE_REF"..HEAD); then
  echo "A commit message carries AI attribution. Delete this check if you want it."
  exit 1
fi

echo "== verify passed"
