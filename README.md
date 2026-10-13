# agent-loop

An unattended loop around [Claude Code](https://claude.com/claude-code). It
picks a GitHub issue you've labelled, works it in an isolated git worktree,
**reruns verification itself**, and opens a pull request. Merging is opt-in
per issue.

```
agent:ready ──► claim (agent:working) ──► fresh worktree from origin/main
            ──► setup.sh ──► claude -p (scoped tools, budget, timeout)
            ──► checks: commits made? tree clean? protected paths untouched?
            ──► verify.sh (yours, not the agent's word)
            ──► push ──► PR "Closes #N" ──► agent:pr-open ──► optional auto-merge
any failure ──► agent:needs-human + a comment explaining why; worktree kept

you review the PR, label it agent:revise ──► same branch, new commits
            ──► same checks + verify ──► push ──► reply on the PR
```

It's one bash script with no dependencies beyond `git`, `gh`, `jq`, `claude`
and `timeout`, plus a config directory per project.

## Quick start

```bash
# 1. A config directory for your project, kept outside the repo
mkdir -p ~/.config/agent-loop
cp -r examples/minimal ~/.config/agent-loop/myapp     # or examples/rails
$EDITOR ~/.config/agent-loop/myapp/config.sh          # set REPO and ALLOWED_AUTHORS

# 2. Create the labels on the repo
./agent-loop --config ~/.config/agent-loop/myapp init

# 3. Label an issue `agent:ready`, then try it with no GitHub writes
./agent-loop --config ~/.config/agent-loop/myapp once --dry-run          # just show the prompt
./agent-loop --config ~/.config/agent-loop/myapp once --issue 12 --local # do the work, don't push

# 4. For real: one issue, or forever
./agent-loop --config ~/.config/agent-loop/myapp once
./agent-loop --config ~/.config/agent-loop/myapp run
./agent-loop --config ~/.config/agent-loop/myapp status
./agent-loop --config ~/.config/agent-loop/myapp logs      # follow the current agent live
```

## Reviewing and updating its PRs

Review the agent's PR on GitHub as you would anyone's: inline comments, a
review summary, or plain PR comments. Then add the label **`agent:revise`** to
the PR. On its next pass the loop (revisions go before new issues):

1. checks out the PR's branch, with the agent's earlier commits on it;
2. gives the agent every **unresolved** review thread, plus any review summary
   or PR comment newer than its last reply (only from `ALLOWED_AUTHORS`), with
   the PR description and the original issue for context;
3. has it address them in **new commits on top**. A run that rewrites
   existing commits is handed back;
4. reruns the same checks and `verify.sh` over the whole PR;
5. pushes without force, replies on the PR saying what it changed for each
   point, and removes the label.

Resolve the threads you're happy with, and label it again for another round.
It only ever revises its own branches (`agent/issue-*`, same repo). If nothing
is left unresolved, it removes the label and says so. If someone pushed to the
branch meanwhile, the push is rejected and the PR comes back to you.

```bash
./agent-loop --config ~/.config/agent-loop/myapp once --pr 49 --dry-run   # show what it would send
```

## The config directory

Keep it outside the repo it drives, and outside this one: it names your
checkout and your GitHub login, and its `runs/` folder collects prompts, agent
transcripts and PR text from your code. Two starting points ship here:

- `examples/minimal`: a repo path, who may trigger it, and `npm test` as the gate
- `examples/rails`: tests mapped from changed files, rubocop, a check for AI
  attribution in commit messages, protected `Gemfile`/credentials/`bin/`, docs
  under `.claude/` via staging, and the Ruby `PATH` fix for non-interactive shells


| File | Purpose |
| --- | --- |
| `config.sh` | Sourced bash. `REPO=` plus any default from the top of `agent-loop`: labels, `MERGE_POLICY`, `MAX_BUDGET_USD`, `TASK_TIMEOUT_MIN`, `TASKS_PER_DAY`, `ALLOWED_TOOLS+=(…)`, `PROTECTED_PATHS+=(…)`, and env exports the agent needs (PATH, etc.) |
| `setup.sh` | Runs in each new worktree before the agent starts. Use it to build gitignored assets, copy `.env`, and so on. |
| `verify.sh` | The gate. It runs in the worktree with `BASE_REF` set, and a non-zero exit hands the issue back. Keep it fast. CI still runs on the PR. |
| `instructions.md` | Project rules appended to the agent's prompt. |

Run logs go to `<config dir>/runs/<date>-issue-N/`: the prompt, the agent's
stream (`claude.jsonl`, written live), its final result, setup and verify logs,
the PR body, and the outcome. `logs [RUN]` prints the stream readably and
follows it while the run is going.

## Files the agent can't edit

Headless Claude Code refuses edits to some paths, anything containing
`.claude/` among them, and no allow rule overrides that. If your docs live
there, list them in `STAGED_PATHS`. The agent writes the new version to
`.agent-loop-staged/` with each leading dot written as `dot-` (so
`.claude/rules/x.md` becomes `.agent-loop-staged/dot-claude/rules/x.md`), and
the harness copies it into place and commits it. Staged paths outside
`STAGED_PATHS` hand the issue back.

## Safety model

- **Who can trigger it.** Only issues labelled `agent:ready` are picked up,
  and only from `ALLOWED_AUTHORS` if you set it. Only those authors' comments
  are passed to the agent. Issue text is untrusted input to an agent that can
  write code, so set `ALLOWED_AUTHORS` on any public repo.
- **What the agent can do.** It runs headless with `--permission-mode
  acceptEdits` and an explicit `--allowedTools` list. Anything outside the
  list is denied, and there's no one to approve it. `git push`, `gh`, and web
  access are explicitly disallowed. The **script** pushes, and only after its
  checks pass.
- **What it can change.** A diff touching `PROTECTED_PATHS` (CI config,
  dependencies, credentials by default) is handed back to you rather than
  opened as a PR.
- **Limits.** `--max-budget-usd` per task, a wall-clock timeout, a daily task
  cap, and a lock so only one loop runs per config.
- **Merging.** `MERGE_POLICY=never` by default. With `label`, an issue that
  also carries `agent:auto-merge` gets `gh pr merge --auto`, which still waits
  for required checks and branch protection.
- **The agent can give up.** If the task is unclear, it writes `BLOCKED: …`
  and the issue comes back to you with its question.

This is not a sandbox. The agent's allowed tools run as your user on your
machine. For stronger isolation, run the loop inside a container or VM.

## Running it continuously on macOS

Run `run` in a `tmux` session, or under a `launchd` agent with `KeepAlive`.
Make sure `PATH` includes `gh`, `jq`, `claude` and `timeout`, because launchd
starts with a minimal environment.

## License

MIT. See [LICENSE](LICENSE).
