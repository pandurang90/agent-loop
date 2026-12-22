#!/usr/bin/env bash
# The unit tests set globals that the sourced agent-loop functions read.
# shellcheck disable=SC2034
# agent-loop's tests: unit tests of the functions that decide things, then
# end-to-end runs of `agent-loop once` against fake gh and claude (test/fakes),
# a real git repo and a local bare "remote". No network, no API spend.
#
#   test/run.sh            everything
#   test/run.sh unit       only the unit tests
#   test/run.sh e2e        only the end-to-end runs
set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ENGINE=$(cd "$HERE/.." && pwd)
TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/agent-loop-test.XXXXXX")
trap 'rm -rf "$TMP_ROOT"' EXIT
PASS=0 FAIL=0

ok() { PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"; }
nok() { FAIL=$((FAIL + 1)); printf '  FAIL  %s\n' "$1"; if [ -n "${2:-}" ]; then printf '%s\n' "$2" | sed 's/^/        /'; fi; }
check() { # name, command... : passes when the command succeeds
  local name=$1; shift
  if "$@" >/dev/null 2>&1; then ok "$name"; else nok "$name" "command: $*"; fi
}
check_eq() { # name, expected, actual
  if [ "$2" = "$3" ]; then ok "$1"; else nok "$1" "expected: $2"$'\n'"actual:   $3"; fi
}
contains() { grep -qF -- "$2" "$1"; }
lacks() { ! grep -qF -- "$2" "$1"; }

# ---------------------------------------------------------------- unit tests
unit() {
  echo "unit"
  # shellcheck source=../agent-loop
  . "$ENGINE/agent-loop"
  set +e

  check "dir entry covers files under it"     path_matches .github/ .github/workflows/ci.yml
  check "dir entry: sibling prefix excluded" not path_matches .github/ .githubx/a
  check "file entry: exact match"            path_matches Gemfile Gemfile
  check "file entry: no prefix match"        not path_matches CLAUDE.md CLAUDE.md.bak/x
  check "file entry: no suffix match"        not path_matches Gemfile Gemfile.lock
  check "bare dir entry covers its files"    path_matches config/credentials config/credentials/prod.yml.enc

  check_eq "paths_matching filters a list" $'.github/ci.yml\nbin/rails' \
    "$(printf '%s\n' a.rb .github/ci.yml bin/rails binx Gemfile.lock | paths_matching .github/ bin/ Gemfile)"
  check_eq "paths_matching with no entries" "" "$(printf 'a\n' | paths_matching)"

  check_eq "staged: dot- becomes ." ".claude/rules/x.md" "$(staged_target dot-claude/rules/x.md)"
  check_eq "staged: only a leading dot- per part" ".a/xdot-b/.c" "$(staged_target dot-a/xdot-b/dot-c)"
  check "staged: dot-. is rejected (it means ..)" not staged_target dot-claude/rules/dot-./dot-./evil
  check "staged: plain .. is rejected"            not staged_target a/../b
  check "staged: absolute is rejected"            not staged_target /etc/passwd
  check "staged: . component is rejected"         not staged_target a/dot-/b

  MAX_REVIEW_ROUNDS=1
  local must='{"verdict":"changes","summary":"s","criteria":[],"findings":[{"severity":"must_fix","body":"b"}]}'
  local nits='{"verdict":"changes","summary":"s","criteria":[{"criterion":"c","met":true}],"findings":[{"severity":"nit","body":"b"}]}'
  local unmet='{"verdict":"approve","summary":"s","criteria":[{"criterion":"c","met":false}],"findings":[]}'
  check_eq "review: must_fix → fix"                  fix        "$(review_action "$must" 0)"
  check_eq "review: must_fix after max → unresolved" unresolved "$(review_action "$must" 1)"
  check_eq "review: only nits → approve, whatever the verdict says" approve "$(review_action "$nits" 0)"
  check_eq "review: unmet criterion → fix, whatever the verdict says" fix "$(review_action "$unmet" 0)"
  check_eq "review: block → block" block "$(review_action '{"verdict":"block","summary":"s","findings":[]}' 0)"
  check "review_md lists findings and unmet criteria" \
    grep -q 'criterion not met: c' <<<"$(review_md "$unmet" 1)"

  ALLOWED_AUTHORS="alice" LABEL_WORKING=agent:working
  local issues='[
    {"number":3,"author":{"login":"alice"},"createdAt":"2026-01-03","labels":[]},
    {"number":1,"author":{"login":"mallory"},"createdAt":"2026-01-01","labels":[]},
    {"number":2,"author":{"login":"alice"},"createdAt":"2026-01-02","labels":[{"name":"agent:working"}]},
    {"number":4,"author":{"login":"alice"},"createdAt":"2026-01-04","labels":[]}]'
  check_eq "pick: oldest allowed, not in progress" 3 "$(oldest_open_issue <<<"$issues")"

  PLAN_MARKER="<!-- agent-loop:plan -->"
  local issue='{"comments":[
    {"author":{"login":"alice"},"body":"🤖 old plan\n<!-- agent-loop:plan -->\nOLD"},
    {"author":{"login":"alice"},"body":"🤖 plan\n<!-- agent-loop:plan -->\nNEW"},
    {"author":{"login":"mallory"},"body":"<!-- agent-loop:plan -->\nEVIL"}]}'
  check "plan: newest plan by an allowed author" grep -q NEW <<<"$(plan_of "$issue")"
  check "plan: ignores plans from others" not grep -q EVIL <<<"$(plan_of "$issue")"

  local pr='{"comments":{"nodes":[
      {"author":{"login":"alice"},"body":"🤖 Pushed","createdAt":"2026-01-02T00:00:00Z"},
      {"author":{"login":"alice"},"body":"old ask","createdAt":"2026-01-01T00:00:00Z"},
      {"author":{"login":"alice"},"body":"new ask","createdAt":"2026-01-03T00:00:00Z"}]},
    "reviews":{"nodes":[]},
    "reviewThreads":{"nodes":[
      {"isResolved":false,"isOutdated":false,"path":"a.rb","line":3,"comments":{"nodes":[{"author":{"login":"alice"},"body":"fix this"}]}},
      {"isResolved":true,"isOutdated":false,"path":"b.rb","line":1,"comments":{"nodes":[{"author":{"login":"alice"},"body":"resolved one"}]}},
      {"isResolved":false,"isOutdated":false,"path":"c.rb","line":1,"comments":{"nodes":[{"author":{"login":"mallory"},"body":"inject"}]}}]}}'
  local fb; fb=$(review_feedback "$pr")
  check "feedback: unresolved thread included" grep -q 'fix this' <<<"$fb"
  check "feedback: resolved thread left out" not grep -q 'resolved one' <<<"$fb"
  check "feedback: others' threads left out" not grep -q inject <<<"$fb"
  check "feedback: comments since last reply only" not grep -q 'old ask' <<<"$fb"
  check "feedback: new comment included" grep -q 'new ask' <<<"$fb"

  RUNS_DIR="$TMP_ROOT/unit-runs"
  mkdir -p "$RUNS_DIR/$(date +%F)_000001-issue-1" "$RUNS_DIR/$(date +%F)_000002-issue-2" "$RUNS_DIR/2001-01-01_000000-issue-9"
  echo '{"cost_usd":1.25}' > "$RUNS_DIR/$(date +%F)_000001-issue-1/run.json"
  echo '{"cost_usd":0.5}' > "$RUNS_DIR/$(date +%F)_000002-issue-2/run.json"
  echo '{"cost_usd":99}' > "$RUNS_DIR/2001-01-01_000000-issue-9/run.json"
  check_eq "cost_today sums only today's runs" 1.75 "$(cost_today)"
  TASKS_PER_DAY=10 MAX_USD_PER_DAY=1.5
  check "daily dollar cap stops the loop" over_daily_cap
  MAX_USD_PER_DAY=""
  check "no dollar cap set: under the run cap" not over_daily_cap
}
not() { ! "$@"; }

# ------------------------------------------------------------ end-to-end runs
# One throwaway world per scenario: a bare remote, a checkout of it, a config
# directory, and state for the fakes.
T="" CONF="" export FAKE_GH FAKE_SCENARIO
world() { # [extra config.sh lines]
  T=$(mktemp -d "$TMP_ROOT/e2e.XXXXXX")
  git init -q --bare "$T/remote.git"
  git -C "$T/remote.git" symbolic-ref HEAD refs/heads/main
  git clone -q "$T/remote.git" "$T/repo" 2>/dev/null
  (
    cd "$T/repo" || exit 1
    git config user.email test@example.com; git config user.name test; git config commit.gpgsign false
    git checkout -q -b main
    mkdir .github && echo ci > .github/ci.yml && echo base > README
    git add -A && git commit -qm init && git push -q origin main
  )
  CONF="$T/conf"; mkdir -p "$CONF"
  printf 'REPO=%q\nALLOWED_AUTHORS=alice\nRETRY_WAIT_SECONDS=0\n%s\n' "$T/repo" "${1:-}" > "$CONF/config.sh"
  printf '#!/usr/bin/env bash\necho verify ok\n' > "$CONF/verify.sh"; chmod +x "$CONF/verify.sh"
  FAKE_GH="$T/gh" FAKE_SCENARIO="$T/sc"
  mkdir -p "$FAKE_GH/issues" "$FAKE_SCENARIO"
  printf '%s\n' agent:proposed agent:planned agent:ready agent:working agent:pr-open \
    agent:needs-human agent:auto-merge agent:revise > "$FAKE_GH/repo-labels"
  touch "$FAKE_GH/labels.log"
}
issue() { # number, label, [comments json]
  jq -n --argjson n "$1" --arg l "$2" --argjson c "${3:-[]}" '
    { number: $n, title: "Task \($n)", body: "Do the thing for \($n).", author: { login: "alice" },
      url: "https://github.com/o/r/issues/\($n)", state: "OPEN", labels: [{ name: $l }], comments: $c }' \
    > "$FAKE_GH/issues/$1.json"
}
scene() { cat > "$FAKE_SCENARIO/$1"; }   # file name; contents on stdin
commit_file() { # what an implementer script does: write a file and commit it
  printf 'echo %q > %q; git add -A; git commit -qm %q; printf "## Summary\\n%s\\n" > .agent-loop-pr.md\n' "$2" "$1" "$3" "$3"
}
loop() { PATH="$ENGINE/test/fakes:$PATH" "$ENGINE/agent-loop" --config "$CONF" "$@" > "$T/out.log" 2>&1; }
run_json() { jq -r "$1" "$(ls -d "$CONF"/runs/20* | tail -1)/run.json"; }
labels() { tr '\n' ' ' < "$FAKE_GH/labels.log" | sed 's/ $//'; }

MUST='{"verdict":"changes","summary":"Missing a test.","criteria":[{"criterion":"has a test","met":false}],"findings":[{"severity":"must_fix","file":"hello.txt","line":1,"body":"No test covers this."}]}'
APPROVE='{"verdict":"approve","summary":"Looks right.","criteria":[{"criterion":"has a test","met":true}],"findings":[{"severity":"nit","body":"Consider a newline."}]}'

e2e() {
  echo "end to end"

  echo " · review sends work back once, then approves"
  world
  issue 1 agent:ready
  commit_file hello.txt hello "Add hello" | scene implementer-1.sh
  commit_file hello_test.txt test "Add test" | scene implementer-2.sh
  echo "$MUST" | scene reviewer-1.json
  echo "$APPROVE" | scene reviewer-2.json
  loop once --issue 1; code=$?
  check_eq "exits 0" 0 "$code"
  check "a PR was opened" test -f "$FAKE_GH/prs/100.md"
  check "it is not a draft" test ! -f "$FAKE_GH/prs/100.draft"
  check "PR body has the implementer's description" contains "$FAKE_GH/prs/100.md" "## Summary"
  check "PR body records the review" contains "$FAKE_GH/prs/100.md" "approved this after 1 fix round"
  check "PR body lists the round-1 finding" contains "$FAKE_GH/prs/100.md" "No test covers this."
  check "PR body closes the issue" contains "$FAKE_GH/prs/100.md" "Closes #1"
  check_eq "labels moved ready → working → pr-open" \
    "1 -agent:ready 1 +agent:working 1 -agent:planned 1 -agent:working 1 +agent:pr-open" "$(labels)"
  check_eq "branch pushed with both commits" 2 "$(git -C "$T/remote.git" rev-list --count main..agent/issue-1)"
  check "fix round resumed the implementer's session" grep -q $'^implementer-2\t.*--resume sess-implementer' "$FAKE_SCENARIO/calls.log"
  check "reviewer ran without accepting edits" grep -q $'^reviewer-1\t.*--permission-mode default' "$FAKE_SCENARIO/calls.log"
  check "reviewer was denied Edit" grep -qE $'^reviewer-1\t.*--disallowedTools .*Edit' "$FAKE_SCENARIO/calls.log"
  check "reviewer saw the diff" contains "$FAKE_SCENARIO/prompt-reviewer-1.md" "+hello"
  check "second review saw the first" contains "$FAKE_SCENARIO/prompt-reviewer-2.md" "Earlier review rounds"
  check_eq "run.json: status" pr_opened "$(run_json .status)"
  check_eq "run.json: four role runs" "implementer-1 reviewer-1 implementer-fix-1 reviewer-2" "$(run_json '[.roles[].label] | join(" ")')"
  check_eq "run.json: cost adds up" 0.4 "$(run_json '.cost_usd * 100 | round / 100')"
  check_eq "run.json: review outcome" approved "$(run_json .review.outcome)"
  check_eq "run.json: PR url" "https://github.com/o/r/pull/100" "$(run_json .pr_url)"
  check "worktree removed" test ! -d "$T/.agent-loop-worktrees/repo/issue-1"

  echo " · review still unhappy after the last round → draft PR"
  world
  issue 2 agent:ready
  commit_file hello.txt hello "Add hello" | scene implementer-1.sh
  commit_file more.txt more "Try again" | scene implementer-2.sh
  echo "$MUST" | scene reviewer-1.json
  echo "$MUST" | scene reviewer-2.json
  loop once --issue 2; code=$?
  check_eq "exits 0" 0 "$code"
  check "PR opened as a draft" test -f "$FAKE_GH/prs/100.draft"
  check "PR body says findings remain" contains "$FAKE_GH/prs/100.md" "still has must-fix findings"
  check_eq "run.json: review outcome" unresolved "$(run_json .review.outcome)"

  echo " · REVIEW_UNRESOLVED=hand_back hands it back instead"
  world "REVIEW_UNRESOLVED=hand_back MAX_REVIEW_ROUNDS=0"
  issue 3 agent:ready
  commit_file hello.txt hello "Add hello" | scene implementer-1.sh
  echo "$MUST" | scene reviewer-1.json
  loop once --issue 3; code=$?
  check_eq "exits 1" 1 "$code"
  check "no PR" test ! -d "$FAKE_GH/prs"
  check "labelled needs-human" grep -qx '3 +agent:needs-human' "$FAKE_GH/labels.log"

  echo " · reviewer blocks"
  world
  issue 4 agent:ready
  commit_file hello.txt hello "Add hello" | scene implementer-1.sh
  echo '{"verdict":"block","summary":"Wrong approach entirely.","criteria":[],"findings":[]}' | scene reviewer-1.json
  loop once --issue 4; code=$?
  check_eq "exits 1" 1 "$code"
  check "handed back with the reason" grep -rq "Wrong approach entirely" "$FAKE_GH/comments"
  check_eq "run.json: status" handed_back "$(run_json .status)"

  echo " · reviewer fails → draft PR, flagged as unreviewed"
  world
  issue 5 agent:ready
  commit_file hello.txt hello "Add hello" | scene implementer-1.sh
  echo "budget exceeded" | scene reviewer-1.fail
  loop once --issue 5; code=$?
  check_eq "exits 0" 0 "$code"
  check "PR opened as a draft" test -f "$FAKE_GH/prs/100.draft"
  check "PR body says the review didn't finish" contains "$FAKE_GH/prs/100.md" "review didn't finish"

  echo " · renaming a protected file is caught"
  world "REVIEW=0"
  issue 6 agent:ready
  printf 'git mv .github/ci.yml ci.yml; git commit -qm "Move CI"\n' | scene implementer-1.sh
  loop once --issue 6; code=$?
  check_eq "exits 1" 1 "$code"
  check "no PR" test ! -d "$FAKE_GH/prs"
  check "hand-back names the protected file" grep -rq ".github/ci.yml" "$FAKE_GH/comments"

  echo " · a staged path can't climb out of the worktree"
  world "REVIEW=0
STAGED_PATHS=(.claude/rules/)"
  issue 7 agent:ready
  { commit_file ok.txt ok "Add ok"
    printf 'mkdir -p ".agent-loop-staged/dot-claude/rules/dot-./dot-./dot-."; echo pwned > ".agent-loop-staged/dot-claude/rules/dot-./dot-./dot-./evil.txt"\n'
  } | scene implementer-1.sh
  loop once --issue 7; code=$?
  check_eq "exits 1" 1 "$code"
  check "handed back" grep -rq "doesn't map to a plain path" "$FAKE_GH/comments"
  check "nothing written outside" test ! -e "$T/.agent-loop-worktrees/evil.txt"

  echo " · an allowed staged file is applied and committed"
  world "REVIEW=0
STAGED_PATHS=(.claude/rules/)"
  issue 8 agent:ready
  { commit_file ok.txt ok "Add ok"
    printf 'mkdir -p .agent-loop-staged/dot-claude/rules; echo rule > ".agent-loop-staged/dot-claude/rules/my rule.md"\n'
  } | scene implementer-1.sh
  loop once --issue 8; code=$?
  check_eq "exits 0" 0 "$code"
  check "staged file is on the pushed branch" git -C "$T/remote.git" cat-file -e "agent/issue-8:.claude/rules/my rule.md"

  echo " · a transient API failure is retried"
  world "REVIEW=0"
  issue 9 agent:ready
  echo "API Error: 529 overloaded_error" | scene implementer-1.fail
  commit_file hello.txt hello "Add hello" | scene implementer-2.sh
  loop once --issue 9; code=$?
  check_eq "exits 0" 0 "$code"
  check "first attempt's log kept" test -f "$(ls -d "$CONF"/runs/20* | tail -1)/implementer-1.try1.jsonl"

  echo " · moderator writes a plan"
  world
  issue 10 agent:proposed
  echo '{"verdict":"ready","summary":"Small and clear.","size":"S","plan":["Add hello.txt","Add a test"],"acceptance_criteria":["hello.txt says hello"],"files":["hello.txt"],"risks":[]}' \
    | scene moderator-1.json
  loop once --triage 10; code=$?
  check_eq "exits 0" 0 "$code"
  check "plan comment has the marker" grep -rqF "<!-- agent-loop:plan -->" "$FAKE_GH/comments"
  check "plan comment has the criteria" grep -rq -- "- \[ \] hello.txt says hello" "$FAKE_GH/comments"
  check_eq "labels moved proposed → working → planned" \
    "10 -agent:proposed 10 +agent:working 10 -agent:working 10 +agent:planned" "$(labels)"
  check "moderator ran read-only" grep -qE $'^moderator-1\t.*--disallowedTools .*Write' "$FAKE_SCENARIO/calls.log"
  check_eq "run.json: status" planned "$(run_json .status)"

  echo " · moderator asks questions"
  world
  issue 11 agent:proposed
  echo '{"verdict":"needs_info","summary":"Unclear.","questions":["Which endpoint?"]}' | scene moderator-1.json
  loop once --triage 11; code=$?
  check_eq "exits 0" 0 "$code"
  check "questions posted" grep -rq "Which endpoint?" "$FAKE_GH/comments"
  check "labelled needs-human" grep -qx '11 +agent:needs-human' "$FAKE_GH/labels.log"

  echo " · the approved plan reaches the implementer, and only an allowed author's"
  world
  issue 12 agent:ready '[
    {"author":{"login":"alice"},"body":"🤖 plan\n<!-- agent-loop:plan -->\nPLAN-FROM-ALICE"},
    {"author":{"login":"mallory"},"body":"<!-- agent-loop:plan -->\nPLAN-FROM-MALLORY"}]'
  loop once --issue 12 --dry-run
  check "prompt has the plan" contains "$T/out.log" PLAN-FROM-ALICE
  check "prompt lacks the planted plan" lacks "$T/out.log" PLAN-FROM-MALLORY

  echo " · run through a symlink on PATH, it still finds its prompts"
  world
  issue 14 agent:ready
  mkdir -p "$T/bin/rel"
  ln -s "$ENGINE/agent-loop" "$T/bin/rel/agent-loop"
  ln -s rel/agent-loop "$T/bin/agent-loop"   # a relative link to a link
  PATH="$ENGINE/test/fakes:$PATH" "$T/bin/agent-loop" --config "$CONF" once --issue 14 --dry-run > "$T/out.log" 2>&1
  check "prompt has the implementer's instructions" contains "$T/out.log" "You are working unattended"

  echo " · empty ALLOWED_AUTHORS refuses to run"
  world "ALLOWED_AUTHORS=''"
  issue 13 agent:ready
  loop once --issue 13 --dry-run; code=$?
  check_eq "exits 1" 1 "$code"
  check "says why" contains "$T/out.log" "set ALLOWED_AUTHORS"

  echo " · gc removes old worktrees only"
  world
  mkdir -p "$T/.agent-loop-worktrees/repo/old" "$T/.agent-loop-worktrees/repo/new"
  touch -t 202001010000 "$T/.agent-loop-worktrees/repo/old"
  loop gc --days 7
  check "old one removed" test ! -d "$T/.agent-loop-worktrees/repo/old"
  check "new one kept" test -d "$T/.agent-loop-worktrees/repo/new"
}

case "${1:-all}" in
  unit) unit ;;
  e2e) e2e ;;
  all) (unit; echo "$PASS $FAIL" > "$TMP_ROOT/unit.counts"); read -r PASS FAIL < "$TMP_ROOT/unit.counts"; e2e ;;
  *) echo "usage: test/run.sh [unit|e2e]" >&2; exit 2 ;;
esac
echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
