# agent-loop

[![test](https://github.com/pandurang90/agent-loop/actions/workflows/test.yml/badge.svg)](https://github.com/pandurang90/agent-loop/actions/workflows/test.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

An unattended loop around [Claude Code](https://claude.com/claude-code). It
picks a GitHub issue you've labelled and works it in an isolated git worktree.
It **reruns verification itself**, has an **independent reviewer** read the
change, and opens a pull request. If you like, a **moderator** first turns a
rough issue into a plan with acceptance criteria for you to approve. Merging
is opt-in per issue.

```
agent:proposed ──► MODERATOR (read-only) ──► plan + acceptance criteria as a comment
               ──► agent:planned ──► you edit the plan if needed, label agent:ready
               (or: questions / a suggested split ──► agent:needs-human)

agent:ready ──► claim (agent:working) ──► fresh worktree from origin/main
            ──► setup.sh ──► IMPLEMENTER: claude -p (scoped tools, budget, timeout)
            ──► checks: commits made? tree clean? protected paths untouched?
            ──► verify.sh (yours, not the agent's word)
            ──► REVIEWER: a fresh session, read-only, checks the diff against the criteria
                 must-fix findings ──► back to the implementer's session ──► checks ──► verify ──► review again
            ──► push ──► PR "Closes #N" (review in the body) ──► agent:pr-open ──► optional auto-merge
any failure ──► agent:needs-human + a comment explaining why; worktree kept

you review the PR, label it agent:revise ──► same branch, new commits
            ──► same checks + verify + review ──► push ──► reply on the PR
```

It's one bash script plus a config directory per project. It has a
read-only dashboard you can run alongside it:

![The agent-loop dashboard: a pipeline board of issues by label, the runs with their status, review outcome, cost and time, cost per day by role, and the reviewer's verdicts next to what became of each PR](docs/images/dashboard.png)

<sub>Screenshots use made-up data from `python3 ui/demo.py`.</sub>

**Full documentation:** [`docs/index.html`](docs/index.html) covers getting
started, every flow, all settings, operating it continuously, and
troubleshooting. Open it in a browser from your clone.

## Requirements

**On your machine**

| Tool | Why | Check |
| --- | --- | --- |
| macOS or Linux, bash 3.2+ | the loop is a bash script (macOS's own bash is fine) | `bash --version` |
| [Claude Code](https://claude.com/claude-code) | runs the agents; needs `claude -p --json-schema` and `--max-budget-usd` (tested with 2.1.350) | `claude --version` |
| [GitHub CLI](https://cli.github.com) (`gh`) | reads issues, labels, comments, opens PRs | `gh --version` |
| `git` 2.31+ | worktrees, one per task | `git --version` |
| `jq` | reads the agents' JSON and GitHub's | `jq --version` |
| `timeout` (GNU coreutils) | the per-role wall-clock limit; on macOS it's installed as `gtimeout` | `timeout --version` or `gtimeout --version` |
| `python3` 3.9+ | only for the dashboard (`agent-loop ui`) | `python3 --version` |

**On GitHub**

- A repository with issues enabled, and a local clone of it whose `origin`
  remote points at it. The loop branches from `main` (set `BASE_BRANCH` if
  yours differs).
- A `gh` login with write access to that repository, so it can push
  branches, label, comment and open PRs. `gh auth login` with the default
  `repo` scope is enough.
- Recommended: branch protection on `main` with your CI required, so even an
  auto-merged PR has to pass CI.

**An account that can run Claude Code headless**: a Claude subscription
or an Anthropic API key. Running the agents uses that account's usage. Each
role has a budget per run, and you can cap the total per day (see *Limits*
below).

### Install

macOS, with [Homebrew](https://brew.sh):

```bash
brew install gh jq coreutils git
curl -fsSL https://claude.ai/install.sh | bash     # Claude Code; see its docs for other ways
```

Debian or Ubuntu:

```bash
sudo apt install git jq coreutils python3
# gh: follow https://github.com/cli/cli/blob/trunk/docs/install_linux.md
curl -fsSL https://claude.ai/install.sh | bash
```

Then log in to both, once:

```bash
claude            # follow the login prompt, then /exit (or set ANTHROPIC_API_KEY)
gh auth login     # GitHub.com, HTTPS or SSH, log in with a browser
```

And get agent-loop itself. Run it from the clone, or link it onto your
`PATH` (it follows the link to find its prompts and dashboard):

```bash
git clone https://github.com/pandurang90/agent-loop.git
cd agent-loop
mkdir -p ~/.local/bin && ln -s "$PWD/agent-loop" ~/.local/bin/agent-loop   # optional; ~/.local/bin must be on PATH
```

Check everything is in place:

```bash
for c in git gh jq claude; do command -v "$c" >/dev/null && echo "ok   $c" || echo "MISSING $c"; done
command -v timeout >/dev/null || command -v gtimeout >/dev/null && echo "ok   timeout" || echo "MISSING timeout"
gh auth status && claude --version
```

`agent-loop` runs the same checks itself before every task, and stops with
a message saying what's missing.

## Quick start

From the agent-loop clone:

```bash
# 1. A config directory for your project, kept outside the repo
mkdir -p ~/.config/agent-loop
cp -r examples/minimal ~/.config/agent-loop/myapp     # or examples/rails
$EDITOR ~/.config/agent-loop/myapp/config.sh          # set REPO and ALLOWED_AUTHORS

# 2. Create the labels on the repo
./agent-loop --config ~/.config/agent-loop/myapp init

# 3. Label an issue `agent:ready` (or `agent:proposed`), then try it with no GitHub writes
./agent-loop --config ~/.config/agent-loop/myapp once --dry-run          # just show the prompt
./agent-loop --config ~/.config/agent-loop/myapp once --issue 12 --local # do the work, don't push
./agent-loop --config ~/.config/agent-loop/myapp once --triage 12 --local # just the moderator

# 4. For real: one task, or forever
./agent-loop --config ~/.config/agent-loop/myapp once
./agent-loop --config ~/.config/agent-loop/myapp run
./agent-loop --config ~/.config/agent-loop/myapp status
./agent-loop --config ~/.config/agent-loop/myapp logs      # follow the current agents live
./agent-loop --config ~/.config/agent-loop/myapp ui        # dashboard at http://127.0.0.1:8765
```

`ALLOWED_AUTHORS` is required. Issue text is input to an agent that writes
code. On a private repo where everyone who can apply labels is trusted, set
`ALLOW_ANY_AUTHOR=1` instead.

## The three roles

Each role is its own `claude -p` session, started by the script with its own
prompt (`prompts/ROLE.md`), tools, budget and model. None of them can push,
comment or relabel; the script does that, after its own checks.

| Role | Runs on | Tools | Answers with |
| --- | --- | --- | --- |
| **Moderator** | issues labelled `agent:proposed` | read-only (`Read`, `Grep`, `git log/show/grep`) | JSON: `ready` with a plan, acceptance criteria, files, risks; or `needs_info` with questions; `too_big` with a suggested split; `reject` |
| **Implementer** | `agent:ready` issues, `agent:revise` PRs | edits accepted, `git add/commit`, your `ALLOWED_TOOLS` | commits, plus a PR description in `.agent-loop-pr.md` |
| **Reviewer** | each implementer pass that passed verify.sh | read-only, plus your `REVIEWER_TOOLS` | JSON: each acceptance criterion met or not, findings as `must_fix` / `should_fix` / `nit` with file and line |

**Why the reviewer is a separate process, not a subagent.** A reviewer
inside the implementer's session shares its permissions, and the
implementer decides whether to call it and whether to listen. Here the
reviewer starts fresh. It sees the issue, the plan and the diff, but not the
implementer's reasoning, and it can't edit anything. The script decides
what happens next from its findings, not from its verdict word. Any
`must_fix` finding or unmet criterion sends the findings back to the
implementer's own session (`--resume`, so it keeps its context), at most
`MAX_REVIEW_ROUNDS` times. Each fix goes through the same checks and
verify.sh again.

What happens at the end:

- **approved**: the PR opens normally. The review rounds are in its body,
  including what was fixed.
- **still must-fix after the last round**: the PR opens as a **draft**, with
  the open findings. With `REVIEW_UNRESOLVED=hand_back` it's handed back
  instead.
- **blocked** (the reviewer thinks the approach is wrong): handed back with
  its reasons.
- **the review itself failed** (budget, timeout): a draft PR that says it
  wasn't reviewed.

Auto-merge is only enabled for approved changes (or with `REVIEW=0`).

**The moderator's plan is the contract.** It goes on the issue as a comment
from you (it's posted with your `gh` login), marked so the loop can find it
again. Edit that comment to change the plan, then label the issue
`agent:ready` (or set `AUTO_APPROVE_PLAN=1`). The implementer gets the plan as
it stands, and the reviewer checks the diff against its acceptance
criteria. Only plans in comments by `ALLOWED_AUTHORS` count.

## Reviewing and updating its PRs

Review the agent's PR on GitHub as you would anyone's: inline comments, a
review summary, or plain PR comments. Then add the label **`agent:revise`** to
the PR. On its next pass the loop (revisions go before new issues):

1. checks out the PR's branch, with the agent's earlier commits on it;
2. gives the agent every **unresolved** review thread, plus any review summary
   or PR comment newer than its last reply (only from `ALLOWED_AUTHORS`), with
   the PR description, the original issue and its plan for context;
3. has it address them in **new commits on top**. A run that rewrites
   existing commits is handed back;
4. reruns the same checks and `verify.sh` over the whole PR, and has the
   reviewer read the new commits;
5. pushes without force, replies on the PR saying what it changed for each
   point, and removes the label.

Resolve the threads you're happy with, and label it again for another round.
It only ever revises its own branches (`agent/issue-*`, same repo). If nothing
is left unresolved, it removes the label and says so. If someone pushed to the
branch meanwhile, the push is rejected and the PR comes back to you.

The automated reviewer's findings only ever go in the PR body and in the
loop's own 🤖 comments, never in review threads. Otherwise, posted under
your login, they would come back on the next `agent:revise` as if you had
written them.

```bash
./agent-loop --config ~/.config/agent-loop/myapp once --pr 49 --dry-run   # show what it would send
```

## The config directory

Keep it outside the repo it drives, and outside this one. It names your
checkout and your GitHub login, and its `runs/` folder collects prompts, agent
transcripts and PR text from your code. Two starting points ship here:

- `examples/minimal`: a repo path, who may trigger it, and `npm test` as the gate
- `examples/rails`: tests mapped from changed files, rubocop, a check for AI
  attribution in commit messages, protected `Gemfile`/credentials/`bin/`, docs
  under `.claude/` via staging, reviewer notes, a desktop notification, and
  the Ruby `PATH` fix for non-interactive shells

| File | Purpose |
| --- | --- |
| `config.sh` | Sourced bash. `REPO=`, `ALLOWED_AUTHORS=`, plus any default from the top of `agent-loop`: labels, `MERGE_POLICY`, per-role `*_MODEL`, `*_BUDGET_USD` and `*_TIMEOUT_MIN`, `REVIEW`, `MAX_REVIEW_ROUNDS`, `REVIEW_UNRESOLVED`, `AUTO_APPROVE_PLAN`, `TASKS_PER_DAY`, `MAX_USD_PER_DAY`, `ALLOWED_TOOLS+=(…)`, `REVIEWER_TOOLS+=(…)`, `PROTECTED_PATHS+=(…)`, env exports the agents need (PATH, etc.), and an optional `notify_hook` function |
| `setup.sh` | Runs in each new worktree before the implementer starts. Use it to build gitignored assets, copy `.env`, and so on. |
| `verify.sh` | The gate. It runs in the worktree with `BASE_REF` set after every implementer pass, and a non-zero exit hands the task back. Keep it fast. CI still runs on the PR. |
| `instructions.md` | Project rules appended to every role's prompt. The reviewer and moderator see them as the rules the implementer works to. |
| `reviewer.md`, `moderator.md` | Optional extra notes for one role only: what counts as must-fix here, what a plan should always cover. |
| `prompts/ROLE.md` | Optional replacement for a role's built-in prompt, if you want to rewrite it entirely. |

## Run logs and the dashboard

Each run gets `<config dir>/runs/<date>-<issue|pr|triage>-N/`:

- `run.json`: the run's state, updated at every step. It records the current
  step and role, the cost and turns per role run, the session ids, each
  review round's verdict and counts, the PR URL, and the outcome. `status`,
  `logs` and the dashboard read it.
- `ROLE-N.prompt.md`, `ROLE-N.jsonl` (the stream, written live),
  `ROLE-N.json` (the final result) for each role run: `implementer-1`,
  `reviewer-1`, `implementer-fix-1`, `reviewer-2`, …
- `reviewer-N.review.json`, `moderator.plan.json`: the structured answers
- `task.md`, `setup.log`, `verify.log`, `pr.md`, `pr-final.md`,
  `handed-back.md`, `plan.md`, `outcome`

`logs [RUN]` prints each role's stream in order, and follows the one being
written.

![A run's detail view: the role runs with their cost and time, the reviewer's findings and criteria, and the implementer's live log as it fixes a must-fix finding](docs/images/dashboard-run.png)

`ui` serves a **read-only** dashboard on `127.0.0.1`. It shows the pipeline
board by label (from GitHub, refreshed every minute) and every run with its
status, review outcome, cost and time. You can open any run to see its role
runs, review findings, hand-back reason and the live agent log. It also
charts cost per day by role, and compares the reviewer's verdicts with what
became of the PRs. That last part tells you whether the reviewer is worth
what it costs: approved PRs you merged without revisions, against approved
PRs you closed. The dashboard can't change anything, and it answers only
requests addressed to `127.0.0.1` or `localhost` on its port.

`gc [--days N]` removes worktrees that hand-backs left behind, once they're
older than N days (`GC_DAYS`, 7 by default). It never removes the one a run
is using.

## Files the agent can't edit

Headless Claude Code refuses edits to some paths, anything containing
`.claude/` among them, and no allow rule overrides that. If your docs live
there, list them in `STAGED_PATHS`. The agent writes the new version to
`.agent-loop-staged/` with each leading dot written as `dot-` (so
`.claude/rules/x.md` becomes `.agent-loop-staged/dot-claude/rules/x.md`), and
the harness copies it into place and commits it. A staged path is handed back
if it falls outside `STAGED_PATHS`, maps outside the worktree (`dot-.` is
`..`), or is a symlink or goes through one.

## Safety model

- **Who can trigger it.** Only issues labelled `agent:ready` or
  `agent:proposed` are picked up, and only from `ALLOWED_AUTHORS`, which must
  be set. Only those authors' comments, reviews and plans are passed to the
  agents.
- **What the agents can do.** The implementer runs headless with
  `--permission-mode acceptEdits` and an explicit `--allowedTools` list. The
  moderator and reviewer run in the default permission mode, with edit and
  commit tools explicitly denied. Anything outside a role's list is denied,
  and there's no one to approve it. `git push`, `gh`, and web access are
  denied to all of them. The **script** pushes, and only after its checks
  pass. If anything the reviewer runs changes the worktree, the change is
  reset before the push.
- **What they can change.** A diff touching `PROTECTED_PATHS` (CI config,
  dependencies, credentials by default) is handed back to you rather than
  opened as a PR. That includes renaming or deleting a protected file. An
  entry ending in `/` covers a directory. Any other entry is that exact path,
  or the directory it names.
- **Limits.** A budget, a wall-clock timeout and a model per role; a daily
  run cap and an optional daily dollar cap (`MAX_USD_PER_DAY`); and a lock so
  only one loop runs per config. A role failure that looks transient
  (overloaded, rate-limited, network) is retried once (`TRANSIENT_RETRIES`).
- **Merging.** `MERGE_POLICY=never` by default. With `label`, an issue that
  also carries `agent:auto-merge` gets `gh pr merge --auto`, which still waits
  for required checks and branch protection, and only if the review approved.
- **The agents can give up.** If the task is unclear, the implementer writes
  `BLOCKED: …` and the moderator asks its questions. Either way the issue
  comes back to you.

This is not a sandbox. The agents' allowed tools run as your user on your
machine. For stronger isolation, run the loop inside a container or VM.

## Running it continuously on macOS

Run `run` in a `tmux` session, or under a `launchd` agent with `KeepAlive`.
Make sure `PATH` includes `gh`, `jq`, `claude` and `timeout`, because launchd
starts with a minimal environment. Define `notify_hook` in `config.sh` to get
a notification when something needs you (the rails example uses `osascript`).

## Contributing

Issues and pull requests are welcome. The code is small:

| Path | What it is |
| --- | --- |
| `agent-loop` | the whole loop: picking, roles, checks, GitHub writes, commands |
| `prompts/` | each role's built-in prompt |
| `schemas/` | the JSON the moderator and reviewer must answer with |
| `ui/serve.py`, `ui/index.html` | the dashboard: a stdlib Python server and one page, no build step |
| `ui/demo.py` | the dashboard on made-up data, for UI work and screenshots |
| `examples/` | starting config directories |
| `test/` | the test runner and the fake `gh` and `claude` it drives |
| `docs/` | the full documentation page and the screenshots |

Before sending a change:

```bash
test/run.sh
shellcheck -S warning agent-loop test/run.sh test/fakes/* examples/*/*.sh
```

Keep the script working on macOS's bash 3.2 (no associative arrays,
`mapfile` or `${var,,}`), and add a scenario to `test/run.sh` for any new
decision the loop makes. To work on the dashboard, run `python3 ui/demo.py`
and open http://127.0.0.1:8765. To refresh the screenshots, run the demo and
capture it at 1280px wide, at 2× scale, in light mode (the full dashboard,
then `#run=<the running run's id>` for the detail view).

## Tests

```bash
test/run.sh          # unit tests, then end-to-end runs
test/run.sh unit
test/run.sh e2e
```

The end-to-end runs drive `agent-loop once` against fake `gh` and `claude`
(`test/fakes/`), a real git repo and a local bare remote, so they need no
network and spend nothing. The scenarios cover review rounds, draft and
blocked outcomes, protected renames, staged-path escapes, transient retries,
triage, and plan injection. CI runs them on Linux and on macOS's bash 3.2,
plus `shellcheck`.

## License

MIT. See [LICENSE](LICENSE).
